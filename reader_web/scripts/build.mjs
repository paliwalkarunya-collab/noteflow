import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import esbuild from 'esbuild';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT = path.resolve(__dirname, '..');
const SRC = path.join(ROOT, 'src');
const DIST = path.join(ROOT, 'dist');

function readJsonIfExists(filePath) {
  if (!fs.existsSync(filePath)) return {};
  return JSON.parse(fs.readFileSync(filePath, 'utf8'));
}

function assertPublicSupabaseKey(key) {
  if (!key || typeof key !== 'string') {
    throw new Error('Missing Supabase anon/publishable key.');
  }
  const trimmed = key.trim();
  if (trimmed.startsWith('sb_secret_')) {
    throw new Error('Refusing to bundle a Supabase secret key (sb_secret_*).');
  }
  const parts = trimmed.split('.');
  if (parts.length === 3) {
    try {
      const payload = JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
      if (payload?.role === 'service_role') {
        throw new Error('Refusing to bundle a Supabase service_role JWT.');
      }
    } catch (err) {
      if (err.message.includes('service_role')) throw err;
    }
  }
  return trimmed;
}

function resolveBuildConfig() {
  const fileConfig = readJsonIfExists(path.join(ROOT, 'config.json'));
  const rawUrl = (
    process.env.SUPABASE_URL ||
    process.env.VITE_SUPABASE_URL ||
    fileConfig.supabaseUrl ||
    ''
  ).trim();
  const rawKey = (
    process.env.SUPABASE_ANON_KEY ||
    process.env.SUPABASE_PUBLISHABLE_KEY ||
    process.env.VITE_SUPABASE_ANON_KEY ||
    process.env.VITE_SUPABASE_PUBLISHABLE_KEY ||
    fileConfig.supabaseAnonKey ||
    ''
  ).trim();

  if (!rawUrl) {
    throw new Error('Missing SUPABASE_URL (or config.json supabaseUrl).');
  }
  const parsedUrl = new URL(rawUrl);
  if (parsedUrl.protocol !== 'https:') {
    throw new Error(`SUPABASE_URL must use https://, got ${rawUrl}`);
  }
  const publicKey = assertPublicSupabaseKey(rawKey);
  return {
    supabaseUrl: parsedUrl.origin,
    supabaseAnonKey: publicKey,
  };
}

function copyDirRecursive(srcDir, dstDir) {
  fs.mkdirSync(dstDir, { recursive: true });
  for (const entry of fs.readdirSync(srcDir, { withFileTypes: true })) {
    const srcPath = path.join(srcDir, entry.name);
    const dstPath = path.join(dstDir, entry.name);
    if (entry.isDirectory()) {
      copyDirRecursive(srcPath, dstPath);
    } else {
      fs.copyFileSync(srcPath, dstPath);
    }
  }
}

async function main() {
  const config = resolveBuildConfig();

  fs.rmSync(DIST, { recursive: true, force: true });
  fs.mkdirSync(path.join(DIST, 'assets'), { recursive: true });

  await esbuild.build({
    entryPoints: [
      path.join(SRC, 'main.js'),
      path.join(SRC, 'supabase-lite.js'),
      path.join(SRC, 'html-hydrator.js'),
      path.join(SRC, 'reader-bridge.js'),
      path.join(SRC, 'fullscreen-controller.js'),
    ],
    outdir: path.join(DIST, 'assets'),
    entryNames: '[name]',
    bundle: false,
    minify: true,
    format: 'esm',
    target: ['es2020', 'safari15', 'chrome100'],
    define: {
      __NOTEFLOW_SUPABASE_URL__: JSON.stringify(config.supabaseUrl),
      __NOTEFLOW_SUPABASE_ANON_KEY__: JSON.stringify(config.supabaseAnonKey),
    },
  });
  fs.renameSync(path.join(DIST, 'assets', 'main.js'), path.join(DIST, 'assets', 'app.js'));

  await esbuild.build({
    entryPoints: [path.join(SRC, 'reader-frame.js')],
    outfile: path.join(DIST, 'reader-frame.js'),
    bundle: true,
    minify: true,
    format: 'iife',
    target: ['es2020', 'safari15', 'chrome100'],
  });

  await esbuild.build({
    entryPoints: [path.join(SRC, 'styles.css')],
    outfile: path.join(DIST, 'assets', 'app.css'),
    bundle: false,
    minify: true,
  });

  fs.copyFileSync(path.join(SRC, 'index.html'), path.join(DIST, 'index.html'));
  fs.copyFileSync(path.join(ROOT, 'manifest.webmanifest'), path.join(DIST, 'manifest.webmanifest'));
  fs.copyFileSync(path.join(ROOT, 'sw.js'), path.join(DIST, 'sw.js'));
  if (fs.existsSync(path.join(ROOT, 'favicon.ico'))) {
    fs.copyFileSync(path.join(ROOT, 'favicon.ico'), path.join(DIST, 'favicon.ico'));
  }

  const headersContent = fs
    .readFileSync(path.join(ROOT, '_headers'), 'utf8')
    .replaceAll('https://ijzklsflxcwjvwjbpvcn.supabase.co', config.supabaseUrl);
  fs.writeFileSync(path.join(DIST, '_headers'), headersContent, 'utf8');

  copyDirRecursive(path.join(ROOT, 'icons'), path.join(DIST, 'icons'));

  console.log(`Built NoteFlow Web Reader into ${DIST} for ${config.supabaseUrl}`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
