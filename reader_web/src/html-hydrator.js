const SAFE_HTTP_PROTOCOLS = new Set(['http:', 'https:']);

export function normalizeStoragePath(rawPath) {
  if (typeof rawPath !== 'string') return '';
  let cleaned = rawPath.trim().replace(/^\/+/, '');
  if (cleaned.startsWith('noteflow-reader/')) {
    cleaned = cleaned.slice('noteflow-reader/'.length);
  }
  return cleaned;
}

export function normalizeAudioManifest(rawManifest) {
  if (!Array.isArray(rawManifest)) return [];
  return rawManifest
    .filter((item) => item && typeof item === 'object')
    .map((item, idx) => {
      const clipId = String(item.clipId ?? item.id ?? `clip-${idx}`).trim();
      const pageIndexRaw = Number(item.pageIndex ?? 0);
      const pageIndex = Number.isFinite(pageIndexRaw) && pageIndexRaw >= 0
        ? Math.floor(pageIndexRaw)
        : 0;
      const storagePath = normalizeStoragePath(item.storagePath ?? '');
      const mimeType = typeof item.mimeType === 'string' && item.mimeType.trim()
        ? item.mimeType.trim()
        : 'audio/mp4';
      const durationRaw = Number(item.durationMs ?? 0);
      const durationMs = Number.isFinite(durationRaw) && durationRaw >= 0
        ? Math.round(durationRaw)
        : 0;
      const title = typeof item.title === 'string' && item.title.trim()
        ? item.title.trim()
        : `Voice Note ${idx + 1}`;
      return {
        clipId,
        pageIndex,
        storagePath,
        mimeType,
        durationMs,
        title,
      };
    });
}

export function encodeJsonForHtmlScript(value) {
  return JSON.stringify(value)
    .replace(/</g, '\\u003c')
    .replace(/>/g, '\\u003e')
    .replace(/&/g, '\\u0026')
    .replace(/\u2028/g, '\\u2028')
    .replace(/\u2029/g, '\\u2029');
}

export function formatDurationMs(durationMs) {
  const safeSec = Math.max(0, Math.floor((Number(durationMs) || 0) / 1000));
  const hours = Math.floor(safeSec / 3600);
  const mins = Math.floor((safeSec % 3600) / 60);
  const secs = safeSec % 60;
  const mm = String(mins).padStart(2, '0');
  const ss = String(secs).padStart(2, '0');
  return hours > 0 ? `${hours}:${mm}:${ss}` : `${mm}:${ss}`;
}

function isPlaceholderUrl(rawUrl) {
  if (!rawUrl) return true;
  const val = rawUrl.trim().toLowerCase();
  if (!val || val === '#' || val === 'about:blank') return true;
  if (val.startsWith('noteflow-audio://')) return true;
  if (val.startsWith('placeholder')) return true;
  if (val.startsWith('data:') || val.startsWith('blob:')) return false;
  try {
    const parsed = new URL(val);
    return !SAFE_HTTP_PROTOCOLS.has(parsed.protocol);
  } catch {
    return true;
  }
}

function isUnsafeUri(value) {
  if (typeof value !== 'string') return false;
  const compact = value.replace(/[\u0000-\u0020]+/g, '').toLowerCase();
  return compact.startsWith('javascript:') || compact.startsWith('vbscript:');
}

function extractClipIdFromSrc(rawSrc) {
  if (typeof rawSrc !== 'string') return '';
  const trimmed = rawSrc.trim();
  if (trimmed.toLowerCase().startsWith('noteflow-audio://')) {
    return trimmed.slice('noteflow-audio://'.length).split(/[?#]/)[0].trim();
  }
  return '';
}

function sanitizeDocument(doc) {
  const scripts = Array.from(doc.querySelectorAll('script'));
  for (const script of scripts) {
    const type = (script.getAttribute('type') || '').trim().toLowerCase();
    if (script.id === 'noteflow-audio-manifest' && type === 'application/json') {
      continue;
    }
    script.remove();
  }

  const spoofedBridge = doc.querySelectorAll('#noteflow-bridge-config, style[data-noteflow-reader-patch]');
  for (const el of spoofedBridge) {
    el.remove();
  }

  const dangerousMeta = doc.querySelectorAll(
    'meta[http-equiv="refresh" i], meta[http-equiv="content-security-policy" i], base',
  );
  for (const el of dangerousMeta) {
    el.remove();
  }

  const uriAttrs = ['href', 'src', 'xlink:href', 'action', 'formaction', 'poster', 'data'];
  const allElements = doc.querySelectorAll('*');
  for (const el of allElements) {
    const attrs = Array.from(el.attributes || []);
    for (const attr of attrs) {
      const nameLower = attr.name.toLowerCase();
      if (nameLower.startsWith('on')) {
        el.removeAttribute(attr.name);
        continue;
      }
      if (uriAttrs.includes(nameLower) && isUnsafeUri(attr.value)) {
        el.removeAttribute(attr.name);
      }
    }
  }
}

function buildInlineAudioBarElement(doc, pageId, clips) {
  const active = clips[0];
  const durSec = Math.max(0, (active.durationMs || 0) / 1000);
  const formattedDur = formatDurationMs(active.durationMs || 0);
  const hasUrl = Boolean(active.signedUrl);

  const section = doc.createElement('section');
  section.className = 'page-audio-bar noteflow-injected-audio-bar';
  section.setAttribute('data-page-id', pageId);
  section.setAttribute('data-active-clip', '0');

  const top = doc.createElement('div');
  top.className = 'audio-bar-top';

  const titleWrap = doc.createElement('div');
  titleWrap.className = 'audio-title-wrap';

  const titleSpan = doc.createElement('span');
  titleSpan.className = 'audio-clip-title';
  titleSpan.textContent = active.title || 'Voice Note';
  titleWrap.appendChild(titleSpan);

  const unavailableBadge = doc.createElement('span');
  unavailableBadge.className = 'audio-unavailable-badge';
  unavailableBadge.textContent = 'Audio recording unavailable';
  unavailableBadge.hidden = hasUrl;
  titleWrap.appendChild(unavailableBadge);

  const speedBtn = doc.createElement('button');
  speedBtn.type = 'button';
  speedBtn.className = 'audio-speed-btn mono';
  speedBtn.setAttribute('data-rate-index', '0');
  speedBtn.setAttribute('data-rates', '1x,1.25x,1.5x,2x');
  speedBtn.setAttribute('aria-label', 'Playback speed');
  speedBtn.textContent = '1x';

  top.appendChild(titleWrap);
  top.appendChild(speedBtn);
  section.appendChild(top);

  if (clips.length > 1) {
    const pillsWrap = doc.createElement('div');
    pillsWrap.className = 'audio-clip-pills';
    pillsWrap.setAttribute('role', 'tablist');
    pillsWrap.setAttribute('aria-label', 'Audio recordings');
    clips.forEach((clip, idx) => {
      const pill = doc.createElement('button');
      pill.type = 'button';
      pill.setAttribute('role', 'tab');
      pill.setAttribute('aria-selected', idx === 0 ? 'true' : 'false');
      pill.className = `audio-clip-pill${idx === 0 ? ' active' : ''}${clip.signedUrl ? '' : ' unavailable'}`;
      pill.setAttribute('data-clip-index', String(idx));
      pill.textContent = `${idx + 1} \u00b7 ${clip.title || 'Voice Note'}`;
      pillsWrap.appendChild(pill);
    });
    section.appendChild(pillsWrap);
  }

  const transport = doc.createElement('div');
  transport.className = 'audio-transport';

  const playBtn = doc.createElement('button');
  playBtn.type = 'button';
  playBtn.className = 'audio-play-btn';
  playBtn.setAttribute('aria-label', 'Play audio');
  if (!hasUrl) playBtn.disabled = true;

  const iconPlay = doc.createElement('span');
  iconPlay.className = 'icon-play';
  iconPlay.innerHTML =
    '<svg viewBox="0 0 20 20" width="16" height="16" fill="currentColor" aria-hidden="true"><path d="M6.5 4.75a.75.75 0 0 1 1.14-.64l8.25 5.25a.75.75 0 0 1 0 1.28l-8.25 5.25A.75.75 0 0 1 6.5 15.25V4.75z"/></svg>';

  const iconPause = doc.createElement('span');
  iconPause.className = 'icon-pause';
  iconPause.hidden = true;
  iconPause.innerHTML =
    '<svg viewBox="0 0 20 20" width="16" height="16" fill="currentColor" aria-hidden="true"><rect x="5.5" y="4.5" width="3.2" height="11" rx="0.8"/><rect x="11.3" y="4.5" width="3.2" height="11" rx="0.8"/></svg>';

  playBtn.appendChild(iconPlay);
  playBtn.appendChild(iconPause);

  const scrubber = doc.createElement('input');
  scrubber.type = 'range';
  scrubber.className = 'audio-scrubber';
  scrubber.min = '0';
  scrubber.max = String(durSec > 0 ? durSec : 1);
  scrubber.value = '0';
  scrubber.step = '0.05';
  scrubber.setAttribute('aria-label', 'Audio timeline');
  if (!hasUrl) scrubber.disabled = true;

  const timeEl = doc.createElement('span');
  timeEl.className = 'audio-time mono';
  timeEl.textContent = `00:00 / ${formattedDur}`;

  transport.appendChild(playBtn);
  transport.appendChild(scrubber);
  transport.appendChild(timeEl);
  section.appendChild(transport);

  const bookmarksWrap = doc.createElement('div');
  bookmarksWrap.className = 'audio-bookmarks';
  bookmarksWrap.hidden = true;
  section.appendChild(bookmarksWrap);

  const audioEl = doc.createElement('audio');
  audioEl.className = 'page-audio-el';
  audioEl.setAttribute('preload', 'metadata');
  audioEl.setAttribute('playsinline', '');
  if (hasUrl) {
    audioEl.setAttribute('src', active.signedUrl);
  }
  section.appendChild(audioEl);

  return section;
}

const READER_PATCH_CSS = `
[hidden] {
  display: none !important;
}
html, body {
  -webkit-text-size-adjust: 100%;
  touch-action: pan-x pan-y pinch-zoom;
}
.reader-main, .page-scroll-frame {
  -webkit-overflow-scrolling: touch;
  touch-action: pan-x pan-y pinch-zoom;
}
.page-audio-bar .audio-play-btn,
.page-audio-bar .audio-speed-btn {
  min-width: 44px;
  min-height: 44px;
}
.page-audio-bar .audio-clip-pill,
.page-audio-bar .audio-bookmark-chip {
  min-height: 44px;
  padding: 6px 12px;
}
.page-audio-bar .audio-scrubber {
  min-height: 44px;
  height: 44px;
  touch-action: none;
}
.audio-status-note {
  font-size: 0.75rem;
  color: var(--danger-text, #9F2F2D);
  background: var(--danger-bg, #FDEBEC);
  border-radius: 6px;
  padding: 6px 10px;
}
.noteflow-injected-audio-bar {
  padding: 12px 16px 14px;
  border-bottom: 1px solid var(--border, #EAEAEA);
  background-color: var(--bg-subtle, #F2F1ED);
  display: flex;
  flex-direction: column;
  gap: 10px;
}
@media (max-width: 640px) {
  .reader-header {
    position: relative !important;
  }
  .header-inner {
    padding: 10px 12px !important;
    gap: 8px 12px !important;
  }
}

/* Immersive Full-Screen Mode inside sandboxed reader */
html.nf-fullscreen .reader-header,
html[data-nf-fullscreen="true"] .reader-header {
  display: none !important;
}
html.nf-fullscreen .page-audio-bar,
html[data-nf-fullscreen="true"] .page-audio-bar,
html.nf-fullscreen audio,
html[data-nf-fullscreen="true"] audio {
  display: none !important;
}
html.nf-fullscreen .reader-main,
html[data-nf-fullscreen="true"] .reader-main {
  max-width: 100% !important;
  padding: 8px 6px 104px !important;
  gap: 12px !important;
}
html.nf-fullscreen[data-nf-has-audio="false"] .reader-main,
html[data-nf-fullscreen="true"][data-nf-has-audio="false"] .reader-main {
  padding-bottom: 28px !important;
}
html.nf-fullscreen .page-scroll-frame,
html[data-nf-fullscreen="true"] .page-scroll-frame {
  padding: 4px !important;
}
`;

export function hydrateNotebookHtml(rawHtml, rawAudioManifest, signedUrlByPath, options = {}) {
  const ParserClass = options.DOMParser || globalThis.DOMParser;
  if (!ParserClass) {
    throw new Error('DOMParser is required to hydrate notebook HTML.');
  }

  const entries = normalizeAudioManifest(rawAudioManifest).map((entry) => ({
    ...entry,
    signedUrl: entry.storagePath ? signedUrlByPath.get(entry.storagePath) || null : null,
  }));

  const byClipId = new Map();
  const byStoragePath = new Map();
  const byPageIndex = new Map();
  for (const entry of entries) {
    if (entry.clipId) byClipId.set(entry.clipId, entry);
    if (entry.storagePath) byStoragePath.set(entry.storagePath, entry);
    if (!byPageIndex.has(entry.pageIndex)) byPageIndex.set(entry.pageIndex, []);
    byPageIndex.get(entry.pageIndex).push(entry);
  }

  const parser = new ParserClass();
  const doc = parser.parseFromString(String(rawHtml || ''), 'text/html');

  sanitizeDocument(doc);

  const htmlEl = doc.documentElement;
  if (options.theme === 'dark' || options.theme === 'light') {
    htmlEl.setAttribute('data-theme', options.theme);
  }

  let head = doc.head;
  if (!head) {
    head = doc.createElement('head');
    htmlEl.insertBefore(head, htmlEl.firstChild);
  }
  let body = doc.body;
  if (!body) {
    body = doc.createElement('body');
    htmlEl.appendChild(body);
  }

  // Ensure pinch-friendly viewport inside sandboxed frame
  let viewport = head.querySelector('meta[name="viewport"]');
  if (!viewport) {
    viewport = doc.createElement('meta');
    viewport.setAttribute('name', 'viewport');
    head.appendChild(viewport);
  }
  viewport.setAttribute(
    'content',
    'width=device-width, initial-scale=1.0, maximum-scale=5.0, user-scalable=yes',
  );

  // Hydrate NoteFlow inline audio manifest JSON if present
  let manifestEl = doc.getElementById('noteflow-audio-manifest');
  let manifestByPage = {};
  if (manifestEl && manifestEl.textContent) {
    try {
      const parsed = JSON.parse(manifestEl.textContent);
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
        manifestByPage = parsed;
      }
    } catch {
      manifestByPage = {};
    }
  }

  const matchedEntryIds = new Set();

  for (const [pageId, rawList] of Object.entries(manifestByPage)) {
    if (!Array.isArray(rawList)) continue;
    for (const clip of rawList) {
      if (!clip || typeof clip !== 'object') continue;
      const cid = String(clip.id ?? clip.clipId ?? '').trim();
      const spath = normalizeStoragePath(clip.storagePath ?? '');
      const match = (cid && byClipId.get(cid)) || (spath && byStoragePath.get(spath)) || null;
      if (match && match.signedUrl) {
        clip.dataUri = match.signedUrl;
        clip.signedUrl = match.signedUrl;
        if (!clip.mimeType && match.mimeType) clip.mimeType = match.mimeType;
        if (!clip.durationMs && match.durationMs) clip.durationMs = match.durationMs;
        if (!clip.title && match.title) clip.title = match.title;
        matchedEntryIds.add(match.clipId);
      }
    }
  }

  // Replace [data-noteflow-audio-id] placeholders
  const taggedAudioNodes = Array.from(doc.querySelectorAll('[data-noteflow-audio-id]'));
  for (const el of taggedAudioNodes) {
    const clipId = (el.getAttribute('data-noteflow-audio-id') || '').trim();
    const entry = byClipId.get(clipId);
    if (!entry || !entry.signedUrl) continue;
    matchedEntryIds.add(entry.clipId);

    const tag = el.tagName.toUpperCase();
    if (tag === 'AUDIO') {
      el.setAttribute('src', entry.signedUrl);
      el.setAttribute('preload', 'metadata');
      el.setAttribute('playsinline', '');
      if (entry.mimeType && !el.getAttribute('data-mime-type')) {
        el.setAttribute('data-mime-type', entry.mimeType);
      }
    } else if (tag === 'SOURCE') {
      el.setAttribute('src', entry.signedUrl);
      if (entry.mimeType) el.setAttribute('type', entry.mimeType);
      const parentAudio = el.closest('audio');
      if (parentAudio) {
        if (isPlaceholderUrl(parentAudio.getAttribute('src'))) {
          parentAudio.removeAttribute('src');
        }
        parentAudio.setAttribute('preload', 'metadata');
        parentAudio.setAttribute('playsinline', '');
      }
    } else {
      const childAudio = el.querySelector('audio');
      const childSource = el.querySelector('source');
      if (childSource) {
        childSource.setAttribute('src', entry.signedUrl);
        if (entry.mimeType) childSource.setAttribute('type', entry.mimeType);
      }
      if (childAudio) {
        if (!childSource || childAudio.hasAttribute('src')) {
          childAudio.setAttribute('src', entry.signedUrl);
        }
        childAudio.setAttribute('preload', 'metadata');
        childAudio.setAttribute('playsinline', '');
      } else if (!childSource && !el.querySelector('.page-audio-bar')) {
        const pageCard = el.closest('.page-card');
        const pid = pageCard?.getAttribute('data-page-id') || `clip-${entry.clipId}`;
        if (!Array.isArray(manifestByPage[pid])) {
          manifestByPage[pid] = [{
            id: entry.clipId,
            title: entry.title,
            durationMs: entry.durationMs,
            mimeType: entry.mimeType,
            dataUri: entry.signedUrl,
            signedUrl: entry.signedUrl,
            bookmarks: [],
          }];
        }
        el.innerHTML = '';
        el.appendChild(buildInlineAudioBarElement(doc, pid, [entry]));
      }
    }
  }

  // Hydrate existing NoteFlow .page-audio-bar containers
  const audioBars = Array.from(doc.querySelectorAll('.page-audio-bar'));
  for (const bar of audioBars) {
    const pageId = bar.getAttribute('data-page-id') || '';
    const clips = Array.isArray(manifestByPage[pageId]) ? manifestByPage[pageId] : [];
    if (clips.length === 0) continue;

    const activeIdxRaw = Number(bar.getAttribute('data-active-clip') || '0');
    const activeIdx = Number.isFinite(activeIdxRaw) && activeIdxRaw >= 0 && activeIdxRaw < clips.length
      ? activeIdxRaw
      : 0;
    const activeClip = clips[activeIdx] || clips[0];
    const activeUrl = activeClip?.signedUrl || activeClip?.dataUri || '';

    const audioEl = bar.querySelector('audio.page-audio-el, audio');
    if (audioEl && activeUrl) {
      audioEl.setAttribute('src', activeUrl);
      audioEl.setAttribute('preload', 'metadata');
      audioEl.setAttribute('playsinline', '');
    }

    if (activeUrl) {
      const playBtn = bar.querySelector('.audio-play-btn');
      const scrubber = bar.querySelector('.audio-scrubber');
      const unavail = bar.querySelector('.audio-unavailable-badge');
      if (playBtn) playBtn.removeAttribute('disabled');
      if (scrubber) scrubber.removeAttribute('disabled');
      if (unavail) unavail.hidden = true;
      for (const bm of bar.querySelectorAll('.audio-bookmark-chip')) {
        bm.removeAttribute('disabled');
      }
    }

    const pills = bar.querySelectorAll('.audio-clip-pill');
    pills.forEach((pill, idx) => {
      const c = clips[idx];
      if (c && (c.signedUrl || c.dataUri)) {
        pill.classList.remove('unavailable');
        if (pill.textContent && pill.textContent.endsWith(' (Unavailable)')) {
          pill.textContent = pill.textContent.slice(0, -' (Unavailable)'.length);
        }
      }
    });
  }

  // Hydrate any remaining placeholder <audio> / <source> elements without data-noteflow-audio-id
  const remainingUnmatched = entries.filter((e) => e.signedUrl && !matchedEntryIds.has(e.clipId));
  let fallbackCursor = 0;

  const audioElements = Array.from(doc.querySelectorAll('audio'));
  for (const audioEl of audioElements) {
    audioEl.setAttribute('playsinline', '');
    if (!audioEl.getAttribute('preload')) {
      audioEl.setAttribute('preload', 'metadata');
    }

    const existingSrc = audioEl.getAttribute('src') || '';
    const hasValidSourceChild = Array.from(audioEl.querySelectorAll('source')).some(
      (s) => !isPlaceholderUrl(s.getAttribute('src') || ''),
    );
    if (!isPlaceholderUrl(existingSrc) || hasValidSourceChild) {
      continue;
    }

    const candidateId =
      audioEl.getAttribute('data-clip-id') ||
      audioEl.getAttribute('data-audio-id') ||
      extractClipIdFromSrc(existingSrc) ||
      extractClipIdFromSrc(audioEl.getAttribute('data-src') || '');
    const candidatePath = normalizeStoragePath(
      audioEl.getAttribute('data-storage-path') || existingSrc,
    );

    let entry =
      (candidateId && byClipId.get(candidateId)) ||
      (candidatePath && byStoragePath.get(candidatePath)) ||
      null;

    if (!entry && !audioEl.closest('.page-audio-bar') && fallbackCursor < remainingUnmatched.length) {
      entry = remainingUnmatched[fallbackCursor++];
    }

    if (entry && entry.signedUrl) {
      audioEl.setAttribute('src', entry.signedUrl);
      matchedEntryIds.add(entry.clipId);
    }
  }

  // If HTML contains NoteFlow .page-card elements without any audio bars yet, inject per-page bars
  let hasInlineAudio = doc.querySelectorAll('.page-audio-bar, audio[src]').length > 0;
  if (!hasInlineAudio && entries.some((e) => e.signedUrl)) {
    const pageCards = Array.from(doc.querySelectorAll('.page-card'));
    if (pageCards.length > 0) {
      for (const card of pageCards) {
        const idxRaw = Number(card.getAttribute('data-page-index'));
        const pageId = card.getAttribute('data-page-id') || `page-${idxRaw}`;
        const pageClips = byPageIndex.get(idxRaw) || [];
        if (pageClips.length === 0) continue;

        card.setAttribute('data-has-audio', 'true');
        manifestByPage[pageId] = pageClips.map((c) => ({
          id: c.clipId,
          title: c.title,
          durationMs: c.durationMs,
          mimeType: c.mimeType,
          dataUri: c.signedUrl,
          signedUrl: c.signedUrl,
          bookmarks: [],
        }));

        const bar = buildInlineAudioBarElement(doc, pageId, pageClips);
        const cardHeader = card.querySelector('.page-card-header');
        if (cardHeader && cardHeader.nextSibling) {
          card.insertBefore(bar, cardHeader.nextSibling);
        } else {
          card.insertBefore(bar, card.firstChild);
        }
      }
      hasInlineAudio = doc.querySelectorAll('.page-audio-bar, audio[src]').length > 0;
    }
  }

  // Persist updated #noteflow-audio-manifest so reader-frame.js drives every clip cleanly
  if (Object.keys(manifestByPage).length > 0) {
    if (!manifestEl) {
      manifestEl = doc.createElement('script');
      manifestEl.id = 'noteflow-audio-manifest';
      manifestEl.setAttribute('type', 'application/json');
      body.appendChild(manifestEl);
    }
    manifestEl.textContent = encodeJsonForHtmlScript(manifestByPage);
  }

  const initialFullscreen = Boolean(options.fullscreen);
  if (initialFullscreen) {
    htmlEl.classList.add('nf-fullscreen');
  } else {
    htmlEl.classList.remove('nf-fullscreen');
  }
  htmlEl.setAttribute('data-nf-fullscreen', initialFullscreen ? 'true' : 'false');
  htmlEl.setAttribute('data-nf-has-audio', hasInlineAudio ? 'true' : 'false');

  // Inject ephemeral per-load bridge channel token (never auth tokens, cookies, or storage keys)
  if (typeof options.channelToken === 'string' && options.channelToken.trim()) {
    const bridgeCfg = doc.createElement('script');
    bridgeCfg.id = 'noteflow-bridge-config';
    bridgeCfg.setAttribute('type', 'application/json');
    bridgeCfg.textContent = encodeJsonForHtmlScript({
      v: 1,
      channelToken: options.channelToken.trim(),
      fullscreen: initialFullscreen,
    });
    body.appendChild(bridgeCfg);
  }

  // Inject mobile-friendly CSS overrides
  const patchStyle = doc.createElement('style');
  patchStyle.setAttribute('data-noteflow-reader-patch', '1');
  patchStyle.textContent = READER_PATCH_CSS;
  head.appendChild(patchStyle);

  // Attach trusted reader script ('self' URL for live iframe, or inlined for offline export)
  if (options.inlineReaderScript) {
    const scriptEl = doc.createElement('script');
    scriptEl.textContent = options.inlineReaderScript;
    body.appendChild(scriptEl);
  } else if (options.readerScriptUrl) {
    const scriptEl = doc.createElement('script');
    scriptEl.setAttribute('src', options.readerScriptUrl);
    body.appendChild(scriptEl);
  }

  return {
    html: '<!DOCTYPE html>\n' + htmlEl.outerHTML,
    hasInlineAudio,
    matchedClipCount: matchedEntryIds.size,
  };
}
