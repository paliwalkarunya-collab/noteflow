import assert from 'node:assert/strict';
import test from 'node:test';
import { createClient } from '../src/supabase-lite.js';

function makeMockStorage() {
  const map = new Map();
  return {
    getItem: (k) => (map.has(k) ? map.get(k) : null),
    setItem: (k, v) => map.set(k, String(v)),
    removeItem: (k) => map.delete(k),
  };
}

test('supabase-lite handles signInWithPassword, PostgREST select/eq/order, download, and createSignedUrls', async () => {
  const origLocalStorage = globalThis.localStorage;
  const origFetch = globalThis.fetch;
  globalThis.localStorage = makeMockStorage();

  const calls = [];
  globalThis.fetch = async (url, init) => {
    calls.push({ url: String(url), init });
    if (String(url).includes('/auth/v1/token?grant_type=password')) {
      return new Response(
        JSON.stringify({
          access_token: 'jwt-access-1',
          refresh_token: 'jwt-refresh-1',
          expires_in: 3600,
          user: { id: 'u-1', email: 'user@example.com' },
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }
    if (String(url).includes('/rest/v1/noteflow_cloud_notebooks')) {
      return new Response(
        JSON.stringify([{ notebook_id: 'nb-1', title: 'Biology' }]),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }
    if (String(url).includes('/storage/v1/object/noteflow-reader/u-1/nb-1.html')) {
      return new Response('<html><body>Note</body></html>', {
        status: 200,
        headers: { 'Content-Type': 'text/html' },
      });
    }
    if (String(url).includes('/storage/v1/object/sign/noteflow-reader')) {
      return new Response(
        JSON.stringify([
          {
            error: null,
            path: 'u-1/audio/c1.m4a',
            signedURL: '/object/sign/noteflow-reader/u-1/audio/c1.m4a?token=tok1',
          },
        ]),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }
    if (String(url).includes('/auth/v1/logout')) {
      return new Response('', { status: 204 });
    }
    throw new Error(`Unexpected fetch: ${url}`);
  };

  try {
    const sb = createClient('https://proj.supabase.co', 'sb_publishable_test', {
      auth: { autoRefreshToken: false },
    });

    const signIn = await sb.auth.signInWithPassword({
      email: '  user@example.com  ',
      password: 'secret',
    });
    assert.equal(signIn.error, null);
    assert.equal(signIn.data.session.access_token, 'jwt-access-1');
    assert.equal(calls[0].init.headers.apikey, 'sb_publishable_test');
    assert.equal(calls[0].init.headers.Authorization, undefined);
    assert.equal(JSON.parse(calls[0].init.body).email, 'user@example.com');

    const queryRes = await sb
      .from('noteflow_cloud_notebooks')
      .select('notebook_id,title')
      .eq('is_trashed', false)
      .order('updated_at', { ascending: false });
    assert.equal(queryRes.error, null);
    assert.equal(queryRes.data.length, 1);
    assert.match(calls[1].url, /is_trashed=eq\.false/);
    assert.match(calls[1].url, /order=updated_at\.desc/);
    assert.equal(calls[1].init.headers.Authorization, 'Bearer jwt-access-1');

    const dlRes = await sb.storage.from('noteflow-reader').download('u-1/nb-1.html');
    assert.equal(dlRes.error, null);
    assert.equal(await dlRes.data.text(), '<html><body>Note</body></html>');

    const signedRes = await sb.storage
      .from('noteflow-reader')
      .createSignedUrls(['u-1/audio/c1.m4a'], 3600);
    assert.equal(signedRes.error, null);
    assert.equal(
      signedRes.data[0].signedUrl,
      'https://proj.supabase.co/storage/v1/object/sign/noteflow-reader/u-1/audio/c1.m4a?token=tok1',
    );

    await sb.auth.signOut();
    const afterOut = await sb.auth.getSession();
    assert.equal(afterOut.data.session, null);
  } finally {
    globalThis.localStorage = origLocalStorage;
    globalThis.fetch = origFetch;
  }
});

test('supabase-lite never puts sb_publishable_ in Authorization header and parses auth errors cleanly', async () => {
  const origLocalStorage = globalThis.localStorage;
  const origFetch = globalThis.fetch;
  globalThis.localStorage = makeMockStorage();

  const authCalls = [];
  globalThis.fetch = async (url, init) => {
    authCalls.push({ url: String(url), init });
    if (String(url).includes('grant_type=refresh_token')) {
      return new Response(
        JSON.stringify({
          access_token: 'jwt-refreshed-2',
          expires_in: 3600,
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }
    return new Response(
      JSON.stringify({
        code: 400,
        error_code: 'invalid_credentials',
        msg: 'Invalid login credentials',
      }),
      { status: 400, headers: { 'Content-Type': 'application/json' } },
    );
  };

  try {
    // Corrupted localStorage containing sb_publishable_ as access_token must be rejected
    globalThis.localStorage.setItem(
      'noteflow.reader.auth.v1',
      JSON.stringify({ access_token: 'sb_publishable_should_never_be_bearer', refresh_token: 'r1' }),
    );
    const sb = createClient('https://proj.supabase.co', 'sb_publishable_kXa9', {
      auth: { autoRefreshToken: false },
    });
    const sessionCheck = await sb.auth.getSession();
    assert.equal(sessionCheck.data.session, null);

    // Failed password sign-in parses error_code + msg and sends apikey only
    const badLogin = await sb.auth.signInWithPassword({ email: 'a@b.com', password: 'wrong' });
    assert.equal(badLogin.data.session, null);
    assert.equal(badLogin.error.message, 'Invalid login credentials');
    assert.equal(badLogin.error.code, 'invalid_credentials');
    assert.equal(authCalls[0].init.headers.apikey, 'sb_publishable_kXa9');
    assert.equal(authCalls[0].init.headers.Authorization, undefined);

    // Refresh token request sends apikey only (no sb_publishable_ in Authorization)
    globalThis.localStorage.setItem(
      'noteflow.reader.auth.v1',
      JSON.stringify({
        access_token: 'jwt-old',
        refresh_token: 'jwt-refresh-valid',
        expires_at: Math.floor(Date.now() / 1000) - 10,
        user: { id: 'u1', email: 'a@b.com' },
      }),
    );
    const refreshed = await sb.auth.getSession();
    assert.equal(refreshed.error, null);
    assert.equal(refreshed.data.session.access_token, 'jwt-refreshed-2');
    assert.equal(refreshed.data.session.refresh_token, 'jwt-refresh-valid');
    assert.equal(refreshed.data.session.user.email, 'a@b.com');
    assert.equal(authCalls[1].init.headers.apikey, 'sb_publishable_kXa9');
    assert.equal(authCalls[1].init.headers.Authorization, undefined);
  } finally {
    globalThis.localStorage = origLocalStorage;
    globalThis.fetch = origFetch;
  }
});
