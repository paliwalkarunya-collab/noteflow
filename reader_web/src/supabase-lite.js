function encodeStoragePath(objectPath) {
  return String(objectPath)
    .replace(/^\/+/, '')
    .split('/')
    .map((seg) => encodeURIComponent(seg))
    .join('/');
}

function toSignedUrl(storageBaseUrl, signedPath) {
  if (typeof signedPath !== 'string' || !signedPath) return null;
  if (/^https?:\/\//i.test(signedPath)) return signedPath;
  const qIdx = signedPath.indexOf('?');
  const pathPart = qIdx === -1 ? signedPath : signedPath.slice(0, qIdx);
  const queryPart = qIdx === -1 ? '' : signedPath.slice(qIdx + 1);
  const normalizedPath = pathPart.startsWith('/') ? pathPart : `/${pathPart}`;
  const encodedPath = encodeURI(`${storageBaseUrl}${normalizedPath}`).replace(
    /%25([0-9A-Fa-f]{2})/g,
    '%$1',
  );
  return queryPart ? `${encodedPath}?${queryPart}` : encodedPath;
}

function extractApiError(payload, fallbackStatus, fallbackText) {
  const message =
    payload?.msg ||
    payload?.message ||
    payload?.error_description ||
    (typeof payload?.error === 'string' ? payload.error : payload?.error?.message) ||
    fallbackText ||
    `Request failed (${fallbackStatus})`;
  const err = new Error(message);
  err.status = fallbackStatus;
  err.code = payload?.error_code || payload?.code;
  return err;
}

async function readJsonSafe(res) {
  try {
    const text = await res.text();
    if (!text) return null;
    return JSON.parse(text);
  } catch {
    return null;
  }
}

function isSafeUserJwt(token) {
  return (
    typeof token === 'string' &&
    token.trim().length > 0 &&
    !token.trim().startsWith('sb_publishable_') &&
    !token.trim().startsWith('sb_secret_')
  );
}

export function createClient(supabaseUrl, supabaseKey, options = {}) {
  const baseUrl = String(supabaseUrl).replace(/\/+$/, '');
  const apiKey = String(supabaseKey || '').trim();
  const storageKey = options?.auth?.storageKey || 'noteflow.reader.auth.v1';
  const persistSession = options?.auth?.persistSession !== false;
  const autoRefreshToken = options?.auth?.autoRefreshToken !== false;

  const listeners = new Set();
  let currentSession = null;
  let refreshTimer = null;
  let inFlightRefresh = null;

  function loadStoredSession() {
    if (!persistSession || typeof localStorage === 'undefined') return null;
    try {
      const raw = localStorage.getItem(storageKey);
      if (!raw) return null;
      const parsed = JSON.parse(raw);
      if (!parsed || typeof parsed !== 'object' || !isSafeUserJwt(parsed.access_token)) {
        return null;
      }
      return parsed;
    } catch {
      return null;
    }
  }

  function saveStoredSession(session) {
    if (!persistSession || typeof localStorage === 'undefined') return;
    try {
      if (!session) {
        localStorage.removeItem(storageKey);
      } else {
        localStorage.setItem(storageKey, JSON.stringify(session));
      }
    } catch {}
  }

  function normalizeSessionPayload(data, fallbackSession = null) {
    const nowSec = Math.floor(Date.now() / 1000);
    const expiresIn = Number(data.expires_in) || 3600;
    const expiresAt = Number(data.expires_at) || nowSec + expiresIn;
    return {
      access_token: data.access_token,
      refresh_token: data.refresh_token || fallbackSession?.refresh_token || '',
      token_type: data.token_type || 'bearer',
      expires_in: expiresIn,
      expires_at: expiresAt,
      user: data.user || fallbackSession?.user || null,
    };
  }

  function emitAuth(event, session) {
    for (const cb of listeners) {
      try {
        cb(event, session);
      } catch {}
    }
  }

  function scheduleRefresh(session) {
    if (refreshTimer) {
      clearTimeout(refreshTimer);
      refreshTimer = null;
    }
    if (!autoRefreshToken || !session?.refresh_token || !session?.expires_at) return;
    const delayMs = Math.max(5000, (session.expires_at - 60) * 1000 - Date.now());
    refreshTimer = setTimeout(() => {
      auth.refreshSession().catch(() => {});
    }, Math.min(delayMs, 2147483000));
  }

  function setSession(nextSession, event) {
    currentSession = nextSession;
    saveStoredSession(nextSession);
    scheduleRefresh(nextSession);
    if (event) emitAuth(event, nextSession);
  }

  async function refreshSessionInternal() {
    if (inFlightRefresh) return inFlightRefresh;
    inFlightRefresh = (async () => {
      const seed = currentSession || loadStoredSession();
      if (!seed?.refresh_token) {
        setSession(null, 'SIGNED_OUT');
        return { data: { session: null }, error: new Error('Session expired.') };
      }

      try {
        const res = await fetch(`${baseUrl}/auth/v1/token?grant_type=refresh_token`, {
          method: 'POST',
          headers: {
            apikey: apiKey,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({ refresh_token: seed.refresh_token }),
        });
        const body = await readJsonSafe(res);
        if (!res.ok || !isSafeUserJwt(body?.access_token)) {
          if (res.status === 400 || res.status === 401 || res.status === 403) {
            setSession(null, 'SIGNED_OUT');
          }
          return { data: { session: null }, error: extractApiError(body, res.status, res.statusText) };
        }
        const refreshed = normalizeSessionPayload(body, seed);
        setSession(refreshed, 'TOKEN_REFRESHED');
        return { data: { session: refreshed }, error: null };
      } catch (err) {
        return { data: { session: null }, error: err };
      }
    })();

    try {
      return await inFlightRefresh;
    } finally {
      inFlightRefresh = null;
    }
  }

  async function requireAccessToken() {
    if (!currentSession) {
      currentSession = loadStoredSession();
    }
    if (!isSafeUserJwt(currentSession?.access_token)) {
      currentSession = null;
      throw Object.assign(new Error('Not authenticated.'), { status: 401 });
    }
    const nowSec = Math.floor(Date.now() / 1000);
    if (currentSession.expires_at && currentSession.expires_at - nowSec <= 30 && currentSession.refresh_token) {
      const { data, error } = await refreshSessionInternal();
      if (error || !isSafeUserJwt(data?.session?.access_token)) {
        throw error || Object.assign(new Error('Session expired.'), { status: 401 });
      }
    }
    return currentSession.access_token;
  }

  async function authedFetch(url, init = {}, retryOn401 = true) {
    const token = await requireAccessToken();
    const headers = {
      ...(init.headers || {}),
      apikey: apiKey,
      Authorization: `Bearer ${token}`,
    };
    const res = await fetch(url, { ...init, headers });
    if (res.status === 401 && retryOn401 && currentSession?.refresh_token) {
      const refreshed = await refreshSessionInternal();
      if (isSafeUserJwt(refreshed?.data?.session?.access_token)) {
        return authedFetch(url, init, false);
      }
    }
    return res;
  }

  const auth = {
    async signInWithPassword({ email, password }) {
      const cleanEmail = typeof email === 'string' ? email.trim() : '';
      const rawPassword = typeof password === 'string' ? password : '';
      try {
        const res = await fetch(`${baseUrl}/auth/v1/token?grant_type=password`, {
          method: 'POST',
          headers: {
            apikey: apiKey,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({ email: cleanEmail, password: rawPassword }),
        });
        const body = await readJsonSafe(res);
        if (!res.ok || !isSafeUserJwt(body?.access_token)) {
          return { data: { session: null, user: null }, error: extractApiError(body, res.status, res.statusText) };
        }
        const session = normalizeSessionPayload(body);
        setSession(session, 'SIGNED_IN');
        return { data: { session, user: session.user }, error: null };
      } catch (err) {
        return { data: { session: null, user: null }, error: err };
      }
    },

    async refreshSession() {
      return refreshSessionInternal();
    },

    async getSession() {
      if (!currentSession) {
        currentSession = loadStoredSession();
      }
      if (!currentSession) {
        return { data: { session: null }, error: null };
      }
      const nowSec = Math.floor(Date.now() / 1000);
      if (currentSession.expires_at && currentSession.expires_at - nowSec <= 30 && currentSession.refresh_token) {
        const refreshed = await refreshSessionInternal();
        return { data: { session: refreshed.data.session }, error: refreshed.error };
      }
      scheduleRefresh(currentSession);
      return { data: { session: currentSession }, error: null };
    },

    async signOut() {
      const token = currentSession?.access_token || loadStoredSession()?.access_token;
      setSession(null, 'SIGNED_OUT');
      if (isSafeUserJwt(token)) {
        try {
          await fetch(`${baseUrl}/auth/v1/logout`, {
            method: 'POST',
            headers: {
              apikey: apiKey,
              Authorization: `Bearer ${token}`,
            },
          });
        } catch {}
      }
      return { error: null };
    },

    onAuthStateChange(callback) {
      listeners.add(callback);
      return {
        data: {
          subscription: {
            unsubscribe() {
              listeners.delete(callback);
            },
          },
        },
      };
    },
  };

  function from(table) {
    const query = {
      _select: '*',
      _filters: [],
      _order: null,
      select(cols) {
        query._select = cols || '*';
        return query;
      },
      eq(col, val) {
        query._filters.push([col, `eq.${val}`]);
        return query;
      },
      order(col, opts = {}) {
        query._order = `${col}.${opts.ascending === false ? 'desc' : 'asc'}`;
        return query;
      },
      async then(resolve, reject) {
        try {
          const params = new URLSearchParams();
          params.set('select', query._select);
          for (const [k, v] of query._filters) {
            params.append(k, v);
          }
          if (query._order) {
            params.set('order', query._order);
          }
          const res = await authedFetch(`${baseUrl}/rest/v1/${encodeURIComponent(table)}?${params.toString()}`, {
            method: 'GET',
            headers: { Accept: 'application/json' },
          });
          const payload = await res.json().catch(() => null);
          if (!res.ok) {
            resolve({ data: null, error: extractApiError(payload, res.status, res.statusText) });
            return;
          }
          resolve({ data: payload, error: null });
        } catch (err) {
          resolve({ data: null, error: err });
        }
      },
    };
    return query;
  }

  const storage = {
    from(bucketId) {
      const storageBase = `${baseUrl}/storage/v1`;
      return {
        async download(objectPath) {
          try {
            const cleanPath = String(objectPath).replace(/^\/+/, '');
            const encoded = encodeStoragePath(`${bucketId}/${cleanPath}`);
            const res = await authedFetch(`${storageBase}/object/${encoded}`, {
              method: 'GET',
            });
            if (!res.ok) {
              const errJson = await res.json().catch(() => null);
              return { data: null, error: extractApiError(errJson, res.status, res.statusText) };
            }
            const blob = await res.blob();
            return { data: blob, error: null };
          } catch (err) {
            return { data: null, error: err };
          }
        },

        async createSignedUrls(paths, expiresIn = 3600) {
          try {
            const res = await authedFetch(`${storageBase}/object/sign/${encodeURIComponent(bucketId)}`, {
              method: 'POST',
              headers: { 'Content-Type': 'application/json' },
              body: JSON.stringify({ expiresIn, paths }),
            });
            const payload = await res.json().catch(() => null);
            if (!res.ok) {
              return { data: null, error: extractApiError(payload, res.status, res.statusText) };
            }
            const rows = Array.isArray(payload)
              ? payload.map((item) => ({
                  ...item,
                  signedUrl: item?.signedURL ? toSignedUrl(storageBase, item.signedURL) : null,
                }))
              : [];
            return { data: rows, error: null };
          } catch (err) {
            return { data: null, error: err };
          }
        },
      };
    },
  };

  return { auth, from, storage };
}
