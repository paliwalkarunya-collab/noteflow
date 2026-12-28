import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import {
  encodeJsonForHtmlScript,
  formatDurationMs,
  normalizeAudioManifest,
  normalizeStoragePath,
} from '../src/html-hydrator.js';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT = path.resolve(__dirname, '..');

test('normalizeStoragePath strips leading slashes and bucket prefix', () => {
  assert.equal(normalizeStoragePath('/user-1/nb/page.html'), 'user-1/nb/page.html');
  assert.equal(
    normalizeStoragePath('noteflow-reader/user-1/audio/clip.m4a'),
    'user-1/audio/clip.m4a',
  );
  assert.equal(normalizeStoragePath('  /noteflow-reader/u/a.html '), 'u/a.html');
});

test('normalizeAudioManifest coerces valid defaults cleanly', () => {
  const normalized = normalizeAudioManifest([
    null,
    {
      clipId: 'c1',
      pageIndex: 2,
      storagePath: '/noteflow-reader/uid/c1.m4a',
      mimeType: 'audio/mp4',
      durationMs: 65000,
      title: 'Lecture 1',
    },
    { id: 'c2', pageIndex: -3, durationMs: 'bad' },
  ]);
  assert.equal(normalized.length, 2);
  assert.deepEqual(normalized[0], {
    clipId: 'c1',
    pageIndex: 2,
    storagePath: 'uid/c1.m4a',
    mimeType: 'audio/mp4',
    durationMs: 65000,
    title: 'Lecture 1',
  });
  assert.equal(normalized[1].clipId, 'c2');
  assert.equal(normalized[1].pageIndex, 0);
  assert.equal(normalized[1].durationMs, 0);
  assert.equal(normalized[1].mimeType, 'audio/mp4');
});

test('encodeJsonForHtmlScript escapes script-breaking sequences', () => {
  const encoded = encodeJsonForHtmlScript({ text: '</script><img src=x>&\u2028\u2029' });
  assert.equal(encoded.includes('</script>'), false);
  assert.equal(encoded.includes('<'), false);
  assert.equal(encoded.includes('>'), false);
  assert.equal(encoded.includes('&'), false);
});

test('formatDurationMs formats mm:ss and h:mm:ss', () => {
  assert.equal(formatDurationMs(0), '00:00');
  assert.equal(formatDurationMs(65400), '01:05');
  assert.equal(formatDurationMs(3661000), '1:01:01');
});

test('build artifacts and security headers contain no secret keys and enforce strict sandbox/CSP', () => {
  const distDir = path.join(ROOT, 'dist');
  assert.equal(fs.existsSync(path.join(distDir, 'index.html')), true);
  assert.equal(fs.existsSync(path.join(distDir, 'assets', 'app.js')), true);
  assert.equal(fs.existsSync(path.join(distDir, 'assets', 'app.css')), true);
  assert.equal(fs.existsSync(path.join(distDir, 'reader-frame.js')), true);
  assert.equal(fs.existsSync(path.join(distDir, 'manifest.webmanifest')), true);
  assert.equal(fs.existsSync(path.join(distDir, 'sw.js')), true);
  assert.equal(fs.existsSync(path.join(distDir, '_headers')), true);

  const indexHtml = fs.readFileSync(path.join(distDir, 'index.html'), 'utf8');
  assert.match(indexHtml, /sandbox="allow-scripts"/);
  assert.equal(indexHtml.includes('allow-same-origin'), false);
  assert.equal(indexHtml.toLowerCase().includes('sign up'), false);
  assert.equal(indexHtml.toLowerCase().includes('create account'), false);
  assert.match(indexHtml, /viewport-fit=cover/);
  assert.match(indexHtml, /name="apple-mobile-web-app-capable"\s+content="yes"/);
  assert.match(indexHtml, /name="apple-mobile-web-app-status-bar-style"\s+content="black-translucent"/);
  assert.match(indexHtml, /id="reader-fullscreen-btn"/);
  assert.match(indexHtml, /id="fs-corner-pill"/);
  assert.match(indexHtml, /id="fs-audio-pill"/);
  assert.match(indexHtml, /id="fs-speaker-restore-btn"/);
  assert.match(indexHtml, /id="fs-audio-sheet"/);

  const manifest = JSON.parse(fs.readFileSync(path.join(distDir, 'manifest.webmanifest'), 'utf8'));
  assert.equal(manifest.display, 'standalone');

  const swJs = fs.readFileSync(path.join(distDir, 'sw.js'), 'utf8');
  assert.equal(swJs.includes('noteflow-reader-shell-v1'), false);
  assert.match(swJs, /noteflow-reader-shell-v2/);
  assert.match(swJs, /\/assets\/reader-bridge\.js/);
  assert.match(swJs, /\/assets\/fullscreen-controller\.js/);

  const appJs = fs.readFileSync(path.join(distDir, 'assets', 'app.js'), 'utf8');
  assert.equal(/sb_secret_[A-Za-z0-9_-]{8,}/.test(appJs), false);
  const jwtMatches = appJs.match(/eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/g) || [];
  for (const token of jwtMatches) {
    const payload = JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString('utf8'));
    assert.notEqual(payload.role, 'service_role');
  }

  const headers = fs.readFileSync(path.join(distDir, '_headers'), 'utf8');
  assert.match(headers, /X-Frame-Options:\s*DENY/);
  assert.match(headers, /X-Content-Type-Options:\s*nosniff/);
  assert.match(headers, /Referrer-Policy:\s*no-referrer/);
  assert.match(headers, /Content-Security-Policy:.*script-src 'self'/);
  assert.match(headers, /connect-src 'self' https:\/\/ijzklsflxcwjvwjbpvcn\.supabase\.co/);
  assert.match(headers, /media-src 'self' data: blob: https:\/\/ijzklsflxcwjvwjbpvcn\.supabase\.co/);
  assert.match(headers, /frame-ancestors 'none'/);
});

test('html-hydrator source never leaks Supabase auth tokens into bridge config and collapses clutter in fullscreen CSS', () => {
  const hydratorSrc = fs.readFileSync(path.join(ROOT, 'src', 'html-hydrator.js'), 'utf8');
  assert.match(hydratorSrc, /noteflow-bridge-config/);
  assert.match(hydratorSrc, /html\.nf-fullscreen \.reader-header/);
  assert.match(hydratorSrc, /html\.nf-fullscreen \.page-audio-bar/);
  assert.equal(hydratorSrc.includes('access_token'), false);
  assert.equal(hydratorSrc.includes('refresh_token'), false);
  assert.equal(hydratorSrc.includes('localStorage'), false);
});

test('build script refuses sb_secret_ and service_role keys', () => {
  const header = Buffer.from(JSON.stringify({ alg: 'HS256', typ: 'JWT' })).toString('base64url');
  const payload = Buffer.from(JSON.stringify({ role: 'service_role' })).toString('base64url');
  const fakeServiceJwt = `${header}.${payload}.sig`;

  for (const badKey of ['sb_secret_test1234567890', fakeServiceJwt]) {
    assert.throws(
      () =>
        execFileSync(process.execPath, ['scripts/build.mjs'], {
          cwd: ROOT,
          env: { ...process.env, SUPABASE_ANON_KEY: badKey },
          stdio: 'pipe',
        }),
      /Refusing to bundle/,
    );
  }
});
