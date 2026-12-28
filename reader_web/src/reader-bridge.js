export const BRIDGE_PROTOCOL_VERSION = 1;

export const PLAYBACK_RATES = [1, 1.25, 1.5, 2];
export const PLAYBACK_RATE_LABELS = ['1x', '1.25x', '1.5x', '2x'];

const ALLOWED_THEMES = new Set(['light', 'dark']);
const ALLOWED_ZOOM_ACTIONS = new Set(['in', 'out', 'reset']);
const ALLOWED_AUDIO_COMMANDS = new Set([
  'toggle-play',
  'play',
  'pause',
  'seek',
  'skip',
  'set-rate',
  'select-clip',
]);

function isPlainObject(value) {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value);
}

function toSafeInt(value, min = 0) {
  if (typeof value !== 'number' || !Number.isFinite(value)) return null;
  const floored = Math.floor(value);
  return floored >= min ? floored : null;
}

function toSafeFiniteNumber(value, min = -Infinity, max = Infinity) {
  if (typeof value !== 'number' || !Number.isFinite(value)) return null;
  if (value < min || value > max) return null;
  return value;
}

export function generateChannelToken() {
  const bytes = new Uint8Array(16);
  if (globalThis.crypto && typeof globalThis.crypto.getRandomValues === 'function') {
    globalThis.crypto.getRandomValues(bytes);
  } else {
    for (let i = 0; i < bytes.length; i++) {
      bytes[i] = Math.floor(Math.random() * 256);
    }
  }
  return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
}

export function formatClockSec(sec) {
  const safe = Number.isFinite(sec) && sec > 0 ? Math.floor(sec) : 0;
  const hours = Math.floor(safe / 3600);
  const mins = Math.floor((safe % 3600) / 60);
  const rem = safe % 60;
  const mm = String(mins).padStart(2, '0');
  const ss = String(rem).padStart(2, '0');
  return hours > 0 ? `${hours}:${mm}:${ss}` : `${mm}:${ss}`;
}

export function nextRateIndex(currentIndex) {
  const safeIdx = Number.isInteger(currentIndex) && currentIndex >= 0
    ? currentIndex % PLAYBACK_RATES.length
    : 0;
  return (safeIdx + 1) % PLAYBACK_RATES.length;
}

export function rateIndexForRate(rate) {
  const target = Number(rate);
  if (!Number.isFinite(target)) return 0;
  let bestIdx = 0;
  let bestDiff = Infinity;
  for (let i = 0; i < PLAYBACK_RATES.length; i++) {
    const diff = Math.abs(PLAYBACK_RATES[i] - target);
    if (diff < bestDiff) {
      bestDiff = diff;
      bestIdx = i;
    }
  }
  return bestIdx;
}

export function formatCompactPillLabel({ pageIndex = 0, globalClipIndex = 0, totalClips = 0 } = {}) {
  const safePage = Number.isFinite(pageIndex) && pageIndex >= 0 ? Math.floor(pageIndex) + 1 : 1;
  const safeTotal = Number.isFinite(totalClips) && totalClips > 0 ? Math.floor(totalClips) : 1;
  const safeClip = Number.isFinite(globalClipIndex) && globalClipIndex >= 0
    ? Math.min(safeTotal, Math.floor(globalClipIndex) + 1)
    : 1;
  return `P.${safePage} \u00b7 ${safeClip}/${safeTotal}`;
}

export function createAudioPillUiState() {
  let mode = 'pill'; // 'pill' | 'sheet' | 'tucked'
  let rateIndex = 0;
  let hasClips = false;

  return {
    getMode: () => mode,
    getRateIndex: () => rateIndex,
    getRate: () => PLAYBACK_RATES[rateIndex],
    getRateLabel: () => PLAYBACK_RATE_LABELS[rateIndex],
    hasClips: () => hasClips,
    setHasClips(next) {
      hasClips = Boolean(next);
      if (!hasClips && mode === 'sheet') mode = 'pill';
    },
    expand() {
      if (hasClips) mode = 'sheet';
      return mode;
    },
    collapseToPill() {
      mode = 'pill';
      return mode;
    },
    tuckToSpeaker() {
      if (hasClips) mode = 'tucked';
      return mode;
    },
    restoreFromSpeaker() {
      mode = 'pill';
      return mode;
    },
    cycleSpeed() {
      rateIndex = nextRateIndex(rateIndex);
      return {
        rateIndex,
        rate: PLAYBACK_RATES[rateIndex],
        label: PLAYBACK_RATE_LABELS[rateIndex],
      };
    },
    syncRate(rate) {
      rateIndex = rateIndexForRate(rate);
      return {
        rateIndex,
        rate: PLAYBACK_RATES[rateIndex],
        label: PLAYBACK_RATE_LABELS[rateIndex],
      };
    },
    reset() {
      mode = 'pill';
      rateIndex = 0;
      hasClips = false;
    },
  };
}

export function buildBridgeMessage(channelToken, type, payload = {}) {
  if (typeof channelToken !== 'string' || !channelToken) {
    throw new Error('channelToken is required to build a bridge message.');
  }
  if (typeof type !== 'string' || !type) {
    throw new Error('type is required to build a bridge message.');
  }
  return {
    ...payload,
    v: BRIDGE_PROTOCOL_VERSION,
    channelToken,
    type,
  };
}

export function validateBridgeEnvelope(event, options = {}) {
  if (!event || !isPlainObject(event.data)) return null;
  const { expectedSource, expectedOrigin, expectedToken } = options;
  if (expectedSource && event.source !== expectedSource) return null;
  if (typeof expectedOrigin === 'string' && event.origin !== expectedOrigin) return null;
  if (typeof expectedToken !== 'string' || !expectedToken) return null;

  const data = event.data;
  if (data.v !== BRIDGE_PROTOCOL_VERSION) return null;
  if (typeof data.channelToken !== 'string' || data.channelToken !== expectedToken) return null;
  if (typeof data.type !== 'string' || !data.type) return null;
  return data;
}

function sanitizeClipMeta(raw, fallbackIdx) {
  if (!isPlainObject(raw)) return null;
  const globalIndex = toSafeInt(raw.globalIndex, 0);
  const pageIndex = toSafeInt(raw.pageIndex, 0);
  const clipIndexInPage = toSafeInt(raw.clipIndexInPage, 0);
  const durationMs = toSafeFiniteNumber(raw.durationMs, 0, 864000000);
  if (globalIndex === null || pageIndex === null || clipIndexInPage === null || durationMs === null) {
    return null;
  }
  const clipId = typeof raw.clipId === 'string' ? raw.clipId.slice(0, 128) : `clip-${fallbackIdx}`;
  const pageId = typeof raw.pageId === 'string' ? raw.pageId.slice(0, 128) : `page-${pageIndex}`;
  const title = typeof raw.title === 'string' && raw.title.trim()
    ? raw.title.trim().slice(0, 200)
    : `Voice Note ${fallbackIdx + 1}`;
  return {
    globalIndex,
    clipId,
    pageId,
    pageIndex,
    clipIndexInPage,
    title,
    durationMs: Math.round(durationMs),
    available: Boolean(raw.available),
  };
}

function sanitizeAudioState(raw) {
  if (!isPlainObject(raw)) return null;
  const globalClipIndex = toSafeInt(raw.globalClipIndex, 0);
  const pageIndex = toSafeInt(raw.pageIndex, 0);
  const clipIndexInPage = toSafeInt(raw.clipIndexInPage, 0);
  const totalClips = toSafeInt(raw.totalClips, 0);
  const currentTimeSec = toSafeFiniteNumber(raw.currentTimeSec, 0, 864000);
  const durationSec = toSafeFiniteNumber(raw.durationSec, 0, 864000);
  const rate = toSafeFiniteNumber(raw.rate, 0.25, 4);
  if (
    globalClipIndex === null ||
    pageIndex === null ||
    clipIndexInPage === null ||
    totalClips === null ||
    currentTimeSec === null ||
    durationSec === null ||
    rate === null
  ) {
    return null;
  }
  return {
    globalClipIndex,
    clipId: typeof raw.clipId === 'string' ? raw.clipId.slice(0, 128) : '',
    pageId: typeof raw.pageId === 'string' ? raw.pageId.slice(0, 128) : '',
    pageIndex,
    clipIndexInPage,
    totalClips,
    title: typeof raw.title === 'string' && raw.title.trim()
      ? raw.title.trim().slice(0, 200)
      : 'Voice Note',
    playing: Boolean(raw.playing),
    ended: Boolean(raw.ended),
    currentTimeSec,
    durationSec,
    rate,
    available: Boolean(raw.available),
    errorMessage: typeof raw.errorMessage === 'string' ? raw.errorMessage.slice(0, 240) : '',
  };
}

export function parseIframeMessage(event, options = {}) {
  const data = validateBridgeEnvelope(event, options);
  if (!data) return null;

  switch (data.type) {
    case 'noteflow-bridge-ready': {
      const pageCount = toSafeInt(data.pageCount, 0);
      const currentPageIndex = toSafeInt(data.currentPageIndex, 0);
      if (pageCount === null || currentPageIndex === null || !Array.isArray(data.clips)) {
        return null;
      }
      const clips = [];
      for (let i = 0; i < data.clips.length; i++) {
        const clean = sanitizeClipMeta(data.clips[i], i);
        if (!clean) return null;
        clips.push(clean);
      }
      return {
        type: data.type,
        pageCount,
        currentPageIndex,
        hasAudio: Boolean(data.hasAudio),
        clips,
        activeAudio: data.activeAudio ? sanitizeAudioState(data.activeAudio) : null,
      };
    }
    case 'noteflow-audio-state': {
      const state = sanitizeAudioState(data.state);
      if (!state) return null;
      return { type: data.type, state };
    }
    case 'noteflow-reader-scroll':
    case 'noteflow-page-state': {
      const pageIndex = toSafeInt(data.pageIndex, 0);
      const totalPages = toSafeInt(data.totalPages, 0);
      if (pageIndex === null || totalPages === null) return null;
      const zoom = data.zoom === undefined
        ? 1
        : toSafeFiniteNumber(data.zoom, 0.25, 5);
      if (zoom === null) return null;
      return { type: data.type, pageIndex, totalPages, zoom };
    }
    case 'noteflow-reader-activity':
    case 'noteflow-reader-escape':
      return { type: data.type };
    case 'noteflow-theme-changed': {
      if (!ALLOWED_THEMES.has(data.theme)) return null;
      return { type: data.type, theme: data.theme };
    }
    default:
      return null;
  }
}

export function parseParentMessage(event, options = {}) {
  const data = validateBridgeEnvelope(event, options);
  if (!data) return null;

  switch (data.type) {
    case 'noteflow-set-theme': {
      if (!ALLOWED_THEMES.has(data.theme)) return null;
      return { type: data.type, theme: data.theme };
    }
    case 'noteflow-set-fullscreen': {
      if (typeof data.fullscreen !== 'boolean') return null;
      return { type: data.type, fullscreen: data.fullscreen };
    }
    case 'noteflow-jump-page': {
      const pageIndex = toSafeInt(data.pageIndex, 0);
      if (pageIndex === null) return null;
      return { type: data.type, pageIndex };
    }
    case 'noteflow-zoom': {
      if (!ALLOWED_ZOOM_ACTIONS.has(data.action)) return null;
      return { type: data.type, action: data.action };
    }
    case 'noteflow-page-step': {
      if (data.delta !== -1 && data.delta !== 1) return null;
      return { type: data.type, delta: data.delta };
    }
    case 'noteflow-audio-cmd': {
      if (!ALLOWED_AUDIO_COMMANDS.has(data.command)) return null;
      const cmd = { type: data.type, command: data.command };
      if (data.command === 'seek') {
        const timeSec = toSafeFiniteNumber(data.timeSec, 0, 864000);
        if (timeSec === null) return null;
        cmd.timeSec = timeSec;
      } else if (data.command === 'skip') {
        const deltaSec = toSafeFiniteNumber(data.deltaSec, -3600, 3600);
        if (deltaSec === null) return null;
        cmd.deltaSec = deltaSec;
      } else if (data.command === 'set-rate') {
        const rate = toSafeFiniteNumber(data.rate, 0.25, 4);
        if (rate === null) return null;
        cmd.rate = rate;
      } else if (data.command === 'select-clip') {
        const globalClipIndex = toSafeInt(data.globalClipIndex, 0);
        if (globalClipIndex === null) return null;
        cmd.globalClipIndex = globalClipIndex;
        cmd.autoplay = Boolean(data.autoplay);
        cmd.jumpToPage = Boolean(data.jumpToPage);
      }
      return cmd;
    }
    default:
      return null;
  }
}
