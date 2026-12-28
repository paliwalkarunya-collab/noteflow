import { createClient } from './supabase-lite.js';
import {
  formatDurationMs,
  hydrateNotebookHtml,
  normalizeAudioManifest,
  normalizeStoragePath,
} from './html-hydrator.js';
import {
  PLAYBACK_RATE_LABELS,
  PLAYBACK_RATES,
  buildBridgeMessage,
  createAudioPillUiState,
  formatClockSec,
  formatCompactPillLabel,
  generateChannelToken,
  parseIframeMessage,
  rateIndexForRate,
} from './reader-bridge.js';
import { createFullscreenController } from './fullscreen-controller.js';

const SUPABASE_URL = __NOTEFLOW_SUPABASE_URL__;
const SUPABASE_ANON_KEY = __NOTEFLOW_SUPABASE_ANON_KEY__;
const BUCKET_NAME = 'noteflow-reader';
const SIGNED_URL_TTL_SECONDS = 3600;
const THEME_STORAGE_KEY = 'noteflow.reader.theme.v1';

const supabase = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, {
  auth: {
    persistSession: true,
    autoRefreshToken: true,
    detectSessionInUrl: false,
    storageKey: 'noteflow.reader.auth.v1',
  },
});

const els = {
  boot: document.getElementById('app-boot'),
  authView: document.getElementById('auth-view'),
  authForm: document.getElementById('auth-form'),
  authEmail: document.getElementById('auth-email'),
  authPassword: document.getElementById('auth-password'),
  togglePasswordBtn: document.getElementById('toggle-password-btn'),
  authSubmitBtn: document.getElementById('auth-submit-btn'),
  authError: document.getElementById('auth-error'),

  libraryView: document.getElementById('library-view'),
  userEmailLabel: document.getElementById('user-email-label'),
  libraryThemeBtn: document.getElementById('library-theme-btn'),
  refreshLibraryBtn: document.getElementById('refresh-library-btn'),
  signOutBtn: document.getElementById('sign-out-btn'),
  pullIndicator: document.getElementById('pull-indicator'),
  pullIndicatorText: document.getElementById('pull-indicator-text'),
  searchInput: document.getElementById('library-search-input'),
  clearSearchBtn: document.getElementById('clear-search-btn'),
  hasAudioFilterBtn: document.getElementById('has-audio-filter-btn'),
  audioNotebooksCount: document.getElementById('audio-notebooks-count'),
  folderPillsRow: document.getElementById('folder-pills-row'),
  libraryCountLabel: document.getElementById('library-count-label'),
  lastSyncedLabel: document.getElementById('last-synced-label'),
  libraryError: document.getElementById('library-error'),
  libraryErrorText: document.getElementById('library-error-text'),
  retryLibraryBtn: document.getElementById('retry-library-btn'),
  libraryGrid: document.getElementById('library-grid'),
  libraryEmpty: document.getElementById('library-empty'),
  emptyTitle: document.getElementById('empty-title'),
  emptyBody: document.getElementById('empty-body'),
  clearFiltersBtn: document.getElementById('clear-filters-btn'),

  readerView: document.getElementById('reader-view'),
  backToLibraryBtn: document.getElementById('back-to-library-btn'),
  readerTitle: document.getElementById('reader-notebook-title'),
  readerMeta: document.getElementById('reader-notebook-meta'),
  readerClipsToggleBtn: document.getElementById('reader-clips-toggle-btn'),
  readerClipsLabel: document.getElementById('reader-clips-label'),
  readerClipsCount: document.getElementById('reader-clips-count'),
  downloadOfflineBtn: document.getElementById('download-offline-btn'),
  readerFullscreenBtn: document.getElementById('reader-fullscreen-btn'),
  readerClipsDrawer: document.getElementById('reader-clips-drawer'),
  closeClipsDrawerBtn: document.getElementById('close-clips-drawer-btn'),
  readerClipsList: document.getElementById('reader-clips-list'),
  readerLoading: document.getElementById('reader-loading'),
  readerLoadingText: document.getElementById('reader-loading-text'),
  readerError: document.getElementById('reader-error'),
  readerErrorText: document.getElementById('reader-error-text'),
  readerRetryBtn: document.getElementById('reader-retry-btn'),
  readerStage: document.getElementById('reader-stage'),
  readerIframe: document.getElementById('reader-iframe'),

  fsCornerPill: document.getElementById('fs-corner-pill'),
  fsControlsBtn: document.getElementById('fs-controls-btn'),
  fsPageChip: document.getElementById('fs-page-chip'),
  fsExitBtn: document.getElementById('fs-exit-btn'),
  fsControlsPopover: document.getElementById('fs-controls-popover'),
  fsPrevPageBtn: document.getElementById('fs-prev-page-btn'),
  fsPopoverPageLabel: document.getElementById('fs-popover-page-label'),
  fsNextPageBtn: document.getElementById('fs-next-page-btn'),
  fsZoomOutBtn: document.getElementById('fs-zoom-out-btn'),
  fsZoomResetBtn: document.getElementById('fs-zoom-reset-btn'),
  fsZoomInBtn: document.getElementById('fs-zoom-in-btn'),
  fsThemeBtn: document.getElementById('fs-theme-btn'),
  fsThemeLabel: document.getElementById('fs-theme-label'),
  fsSaveBtn: document.getElementById('fs-save-btn'),

  fsAudioPill: document.getElementById('fs-audio-pill'),
  fsPillPlayBtn: document.getElementById('fs-pill-play-btn'),
  fsPillIconPlay: document.getElementById('fs-pill-icon-play'),
  fsPillIconPause: document.getElementById('fs-pill-icon-pause'),
  fsPillExpandArea: document.getElementById('fs-pill-expand-area'),
  fsPillLabel: document.getElementById('fs-pill-label'),
  fsPillProgressFill: document.getElementById('fs-pill-progress-fill'),
  fsPillSpeedBtn: document.getElementById('fs-pill-speed-btn'),
  fsPillExpandBtn: document.getElementById('fs-pill-expand-btn'),
  fsPillTuckBtn: document.getElementById('fs-pill-tuck-btn'),

  fsSpeakerRestoreBtn: document.getElementById('fs-speaker-restore-btn'),
  fsSpeakerActiveDot: document.getElementById('fs-speaker-active-dot'),

  fsAudioSheet: document.getElementById('fs-audio-sheet'),
  fsSheetTitle: document.getElementById('fs-sheet-title'),
  fsSheetMeta: document.getElementById('fs-sheet-meta'),
  fsSheetJumpBtn: document.getElementById('fs-sheet-jump-btn'),
  fsSheetJumpLabel: document.getElementById('fs-sheet-jump-label'),
  fsSheetCollapseBtn: document.getElementById('fs-sheet-collapse-btn'),
  fsSheetScrubber: document.getElementById('fs-sheet-scrubber'),
  fsSheetTime: document.getElementById('fs-sheet-time'),
  fsSheetBack10Btn: document.getElementById('fs-sheet-back10-btn'),
  fsSheetPlayBtn: document.getElementById('fs-sheet-play-btn'),
  fsSheetIconPlay: document.getElementById('fs-sheet-icon-play'),
  fsSheetIconPause: document.getElementById('fs-sheet-icon-pause'),
  fsSheetFwd10Btn: document.getElementById('fs-sheet-fwd10-btn'),
  fsSheetSpeedGroup: document.getElementById('fs-sheet-speed-group'),
  fsSheetClipsList: document.getElementById('fs-sheet-clips-list'),

  fallbackDock: document.getElementById('fallback-audio-dock'),
  fallbackClipTitle: document.getElementById('fallback-clip-title'),
  fallbackSpeedBtn: document.getElementById('fallback-speed-btn'),
  fallbackClipPills: document.getElementById('fallback-clip-pills'),
  fallbackPlayBtn: document.getElementById('fallback-play-btn'),
  fallbackIconPlay: document.getElementById('fallback-icon-play'),
  fallbackIconPause: document.getElementById('fallback-icon-pause'),
  fallbackScrubber: document.getElementById('fallback-scrubber'),
  fallbackTimeLabel: document.getElementById('fallback-time-label'),
  fallbackAudioEl: document.getElementById('fallback-audio-el'),
};

const state = {
  session: null,
  theme: 'light',
  notebooks: [],
  loadingLibrary: false,
  lastSyncedAt: null,
  searchQuery: '',
  hasAudioOnly: false,
  selectedFolder: '__ALL__',
  openNotebook: null,
  openRawHtml: '',
  openManifest: [],
  openSignedUrlByPath: new Map(),
  openHasInlineAudio: true,
  channelToken: '',
  isFullscreen: false,
  currentPageIndex: 0,
  totalPages: 0,
  currentZoom: 1,
  bridgeClips: [],
  audioState: {
    globalClipIndex: 0,
    pageIndex: 0,
    totalClips: 0,
    title: 'Voice Note',
    playing: false,
    ended: false,
    currentTimeSec: 0,
    durationSec: 0,
    rate: 1,
    available: false,
  },
  sheetScrubbing: false,
  audioPillUi: createAudioPillUiState(),
  fallbackClips: [],
  fallbackClipIndex: 0,
  fallbackRateIndex: 0,
  fallbackScrubbing: false,
  fallbackPendingSeek: null,
};

const RATES = PLAYBACK_RATES;
const RATE_LABELS = PLAYBACK_RATE_LABELS;

function postToIframe(type, payload = {}) {
  if (els.readerView.hidden || !state.channelToken || !els.readerIframe.contentWindow) return;
  try {
    els.readerIframe.contentWindow.postMessage(
      buildBridgeMessage(state.channelToken, type, payload),
      '*',
    );
  } catch {}
}

// --- Theme Management ---
function detectInitialTheme() {
  try {
    const saved = localStorage.getItem(THEME_STORAGE_KEY);
    if (saved === 'dark' || saved === 'light') return saved;
  } catch {}
  if (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches) {
    return 'dark';
  }
  return 'light';
}

function applyTheme(mode) {
  state.theme = mode === 'dark' ? 'dark' : 'light';
  document.documentElement.setAttribute('data-theme', state.theme);
  els.libraryThemeBtn.setAttribute('aria-pressed', state.theme === 'dark' ? 'true' : 'false');
  if (els.fsThemeBtn) {
    els.fsThemeBtn.setAttribute('aria-pressed', state.theme === 'dark' ? 'true' : 'false');
  }
  if (els.fsThemeLabel) {
    els.fsThemeLabel.textContent = state.theme === 'dark' ? 'Dark' : 'Light';
  }
  try {
    localStorage.setItem(THEME_STORAGE_KEY, state.theme);
  } catch {}
  postToIframe('noteflow-set-theme', { theme: state.theme });
}

// --- View Routing ---
function showView(name) {
  els.boot.hidden = name !== 'boot';
  els.authView.hidden = name !== 'auth';
  els.libraryView.hidden = name !== 'library';
  els.readerView.hidden = name !== 'reader';
}

// --- Service Worker ---
function registerServiceWorker() {
  if (!('serviceWorker' in navigator)) return;
  window.addEventListener('load', () => {
    navigator.serviceWorker.register('/sw.js').catch(() => {});
  });
}

function clearSwPrivateCaches() {
  if (!('serviceWorker' in navigator)) return;
  navigator.serviceWorker.ready
    .then((reg) => {
      if (reg.active) {
        reg.active.postMessage({ type: 'CLEAR_PRIVATE_CACHES' });
      }
    })
    .catch(() => {});
}

// --- Formatting Helpers ---
function formatTimestamp(isoString) {
  if (!isoString) return 'Unknown date';
  const dt = new Date(isoString);
  if (Number.isNaN(dt.getTime())) return 'Unknown date';
  const now = new Date();
  const sameDay =
    dt.getFullYear() === now.getFullYear() &&
    dt.getMonth() === now.getMonth() &&
    dt.getDate() === now.getDate();
  if (sameDay) {
    return `Today, ${dt.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}`;
  }
  return dt.toLocaleDateString([], { month: 'short', day: 'numeric', year: 'numeric' });
}

function formatSyncTime(date) {
  if (!date) return 'Not synced yet';
  return `Synced ${date.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' })}`;
}

function sanitizeFileName(title) {
  const cleaned = String(title || 'NoteFlow_Notebook')
    .trim()
    .replace(/[<>:"/\\|?*\x00-\x1F]+/g, '_')
    .replace(/\s+/g, ' ');
  const base = cleaned || 'NoteFlow_Notebook';
  return base.toLowerCase().endsWith('.html') ? base : `${base}.html`;
}

function formatAuthError(error) {
  const code = String(error?.code || '').toLowerCase();
  const msg = String(error?.message || '').toLowerCase();
  if (code === 'invalid_credentials' || msg.includes('invalid login credentials') || msg.includes('invalid_grant')) {
    return 'Incorrect email or password. Check your credentials and try again.';
  }
  if (code === 'email_not_confirmed' || msg.includes('email not confirmed')) {
    return 'This account email has not been confirmed yet.';
  }
  if (code === 'over_request_rate_limit' || msg.includes('rate limit') || msg.includes('too many requests')) {
    return 'Too many sign-in attempts. Wait a moment before retrying.';
  }
  if (msg.includes('fetch') || msg.includes('network')) {
    return 'Network error reaching Supabase. Check your connection and retry.';
  }
  return error?.message || 'Sign-in failed. Please try again.';
}

// --- Auth Handlers ---
function setAuthError(message) {
  if (!message) {
    els.authError.hidden = true;
    els.authError.textContent = '';
    return;
  }
  els.authError.textContent = message;
  els.authError.hidden = false;
}

els.togglePasswordBtn.addEventListener('click', () => {
  const reveal = els.authPassword.type === 'password';
  els.authPassword.type = reveal ? 'text' : 'password';
  els.togglePasswordBtn.setAttribute('aria-pressed', reveal ? 'true' : 'false');
  els.togglePasswordBtn.setAttribute('aria-label', reveal ? 'Hide password' : 'Show password');
  els.togglePasswordBtn.querySelector('.eye-open').hidden = reveal;
  els.togglePasswordBtn.querySelector('.eye-closed').hidden = !reveal;
});

els.authForm.addEventListener('submit', async (ev) => {
  ev.preventDefault();
  setAuthError('');

  const email = els.authEmail.value.trim();
  const password = els.authPassword.value;
  if (!email) {
    setAuthError('Enter your account email.');
    els.authEmail.focus();
    return;
  }
  if (!email.includes('@')) {
    setAuthError('Enter a valid email address.');
    els.authEmail.focus();
    return;
  }
  if (!password) {
    setAuthError('Enter your password.');
    els.authPassword.focus();
    return;
  }

  els.authSubmitBtn.disabled = true;
  els.authSubmitBtn.textContent = 'Signing in...';

  try {
    const { data, error } = await supabase.auth.signInWithPassword({ email, password });
    if (error) {
      setAuthError(formatAuthError(error));
      return;
    }
    els.authPassword.value = '';
    state.session = data.session;
    if (els.libraryView.hidden && els.readerView.hidden) {
      onAuthenticated();
    }
  } catch (err) {
    setAuthError(formatAuthError(err));
  } finally {
    els.authSubmitBtn.disabled = false;
    els.authSubmitBtn.textContent = 'Sign in';
  }
});

async function handleSignOut() {
  closeNotebookReader();
  state.notebooks = [];
  state.lastSyncedAt = null;
  state.session = null;
  clearSwPrivateCaches();
  try {
    await supabase.auth.signOut();
  } catch {}
  els.libraryGrid.innerHTML = '';
  els.authPassword.value = '';
  setAuthError('');
  showView('auth');
}

els.signOutBtn.addEventListener('click', handleSignOut);

// --- Library Loading & Rendering ---
function renderLibrarySkeletons() {
  els.libraryEmpty.hidden = true;
  els.libraryError.hidden = true;
  const frag = document.createDocumentFragment();
  for (let i = 0; i < 6; i++) {
    const card = document.createElement('div');
    card.className = 'skeleton-card';
    card.setAttribute('aria-hidden', 'true');
    card.innerHTML =
      '<div class="skeleton-line short"></div><div class="skeleton-line title"></div><div class="skeleton-line"></div>';
    frag.appendChild(card);
  }
  els.libraryGrid.innerHTML = '';
  els.libraryGrid.appendChild(frag);
}

function effectiveAudioCount(notebook) {
  const manifestCount = Array.isArray(notebook.audio_manifest)
    ? notebook.audio_manifest.length
    : 0;
  return Math.max(Number(notebook.audio_count) || 0, manifestCount);
}

function renderFolderPills() {
  const folders = [];
  const seen = new Set();
  let hasUnfiled = false;

  for (const nb of state.notebooks) {
    const f = typeof nb.folder_name === 'string' ? nb.folder_name.trim() : '';
    if (f) {
      if (!seen.has(f)) {
        seen.add(f);
        folders.push(f);
      }
    } else {
      hasUnfiled = true;
    }
  }
  folders.sort((a, b) => a.localeCompare(b));

  if (folders.length === 0) {
    els.folderPillsRow.hidden = true;
    els.folderPillsRow.innerHTML = '';
    state.selectedFolder = '__ALL__';
    return;
  }

  if (
    state.selectedFolder !== '__ALL__' &&
    state.selectedFolder !== '__UNFILED__' &&
    !seen.has(state.selectedFolder)
  ) {
    state.selectedFolder = '__ALL__';
  }

  const options = [{ key: '__ALL__', label: 'All folders' }];
  for (const folder of folders) {
    options.push({ key: folder, label: folder });
  }
  if (hasUnfiled) {
    options.push({ key: '__UNFILED__', label: 'Unfiled' });
  }

  els.folderPillsRow.innerHTML = '';
  for (const opt of options) {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.role = 'tab';
    btn.className = 'folder-pill';
    btn.textContent = opt.label;
    btn.setAttribute('aria-pressed', state.selectedFolder === opt.key ? 'true' : 'false');
    btn.addEventListener('click', () => {
      state.selectedFolder = opt.key;
      renderFolderPills();
      renderNotebookGrid();
    });
    els.folderPillsRow.appendChild(btn);
  }
  els.folderPillsRow.hidden = false;
}

function getFilteredNotebooks() {
  const q = state.searchQuery.trim().toLowerCase();
  return state.notebooks.filter((nb) => {
    if (nb.is_trashed) return false;
    const audioCnt = effectiveAudioCount(nb);
    if (state.hasAudioOnly && audioCnt <= 0) return false;

    const folder = typeof nb.folder_name === 'string' ? nb.folder_name.trim() : '';
    if (state.selectedFolder === '__UNFILED__' && folder !== '') return false;
    if (
      state.selectedFolder !== '__ALL__' &&
      state.selectedFolder !== '__UNFILED__' &&
      folder !== state.selectedFolder
    ) {
      return false;
    }

    if (q) {
      const title = String(nb.title || '').toLowerCase();
      if (!title.includes(q) && !folder.toLowerCase().includes(q)) {
        return false;
      }
    }
    return true;
  });
}

function renderNotebookGrid() {
  const audioNotebooksTotal = state.notebooks.filter((nb) => effectiveAudioCount(nb) > 0).length;
  els.audioNotebooksCount.textContent = String(audioNotebooksTotal);
  els.hasAudioFilterBtn.setAttribute('aria-pressed', state.hasAudioOnly ? 'true' : 'false');

  const filtered = getFilteredNotebooks();
  const totalWord = filtered.length === 1 ? 'notebook' : 'notebooks';
  els.libraryCountLabel.textContent = `${filtered.length} ${totalWord}`;
  els.lastSyncedLabel.textContent = formatSyncTime(state.lastSyncedAt);

  els.libraryGrid.innerHTML = '';

  if (filtered.length === 0) {
    const hasFilters =
      Boolean(state.searchQuery.trim()) ||
      state.hasAudioOnly ||
      state.selectedFolder !== '__ALL__';
    els.emptyTitle.textContent = hasFilters ? 'No matching notebooks' : 'No synced notebooks yet';
    els.emptyBody.textContent = hasFilters
      ? 'Try clearing your search or filter selection.'
      : 'Sync a notebook from NoteFlow to read pages and stream voice recordings here.';
    els.clearFiltersBtn.hidden = !hasFilters;
    els.libraryEmpty.hidden = false;
    return;
  }

  els.libraryEmpty.hidden = true;
  const frag = document.createDocumentFragment();

  for (const nb of filtered) {
    const card = document.createElement('button');
    card.type = 'button';
    card.className = 'notebook-card';

    const top = document.createElement('div');
    top.className = 'card-badges-row';

    const folderText = typeof nb.folder_name === 'string' ? nb.folder_name.trim() : '';
    const folderTag = document.createElement('span');
    folderTag.className = `tag-badge ${folderText ? 'tag-folder' : 'tag-neutral'}`;
    folderTag.textContent = folderText || 'Unfiled';
    top.appendChild(folderTag);

    const audioCnt = effectiveAudioCount(nb);
    if (audioCnt > 0) {
      const audioTag = document.createElement('span');
      audioTag.className = 'tag-badge tag-audio mono';
      audioTag.innerHTML =
        '<svg viewBox="0 0 20 20" width="13" height="13" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" aria-hidden="true"><path d="M3.5 8.5v3M6.75 5.5v9M10 3.5v13M13.25 6.5v7M16.5 8.5v3"/></svg>';
      const countText = document.createElement('span');
      countText.textContent = `${audioCnt} audio`;
      audioTag.appendChild(countText);
      top.appendChild(audioTag);
    }

    const titleEl = document.createElement('h2');
    titleEl.className = 'card-title';
    titleEl.textContent = (nb.title || '').trim() || 'Untitled Notebook';

    const footer = document.createElement('div');
    footer.className = 'card-footer mono';

    const pageCnt = Math.max(0, Number(nb.page_count) || 0);
    const pagesSpan = document.createElement('span');
    pagesSpan.textContent = `${pageCnt} ${pageCnt === 1 ? 'page' : 'pages'}`;

    const updatedSpan = document.createElement('span');
    updatedSpan.textContent = formatTimestamp(nb.updated_at);

    footer.appendChild(pagesSpan);
    footer.appendChild(updatedSpan);

    card.appendChild(top);
    card.appendChild(titleEl);
    card.appendChild(footer);

    card.addEventListener('click', () => openNotebook(nb));
    frag.appendChild(card);
  }

  els.libraryGrid.appendChild(frag);
}

async function loadLibrary({ silent = false } = {}) {
  if (state.loadingLibrary) return;
  state.loadingLibrary = true;
  els.refreshLibraryBtn.classList.add('is-spinning');
  els.libraryError.hidden = true;
  if (!silent && state.notebooks.length === 0) {
    renderLibrarySkeletons();
  }

  try {
    const { data, error } = await supabase
      .from('noteflow_cloud_notebooks')
      .select(
        'user_id, notebook_id, title, folder_name, page_count, audio_count, content_hash, html_path, audio_manifest, is_trashed, updated_at',
      )
      .eq('is_trashed', false)
      .order('updated_at', { ascending: false });

    if (error) {
      throw error;
    }

    state.notebooks = Array.isArray(data) ? data.filter((nb) => !nb.is_trashed) : [];
    state.lastSyncedAt = new Date();
    renderFolderPills();
    renderNotebookGrid();
  } catch (err) {
    const msgLower = String(err?.message || '').toLowerCase();
    if (
      err?.status === 401 ||
      err?.code === 'PGRST301' ||
      err?.code === 'PGRST302' ||
      msgLower.includes('jwt')
    ) {
      await handleSignOut();
      return;
    }
    els.libraryGrid.innerHTML = '';
    els.libraryErrorText.textContent =
      err?.message || 'Unable to load your cloud notebooks right now.';
    els.libraryError.hidden = false;
  } finally {
    state.loadingLibrary = false;
    els.refreshLibraryBtn.classList.remove('is-spinning');
  }
}

// Library Filter Events
els.searchInput.addEventListener('input', () => {
  state.searchQuery = els.searchInput.value;
  els.clearSearchBtn.hidden = state.searchQuery.length === 0;
  renderNotebookGrid();
});

els.clearSearchBtn.addEventListener('click', () => {
  state.searchQuery = '';
  els.searchInput.value = '';
  els.clearSearchBtn.hidden = true;
  renderNotebookGrid();
  els.searchInput.focus();
});

els.hasAudioFilterBtn.addEventListener('click', () => {
  state.hasAudioOnly = !state.hasAudioOnly;
  renderNotebookGrid();
});

els.clearFiltersBtn.addEventListener('click', () => {
  state.searchQuery = '';
  state.hasAudioOnly = false;
  state.selectedFolder = '__ALL__';
  els.searchInput.value = '';
  els.clearSearchBtn.hidden = true;
  renderFolderPills();
  renderNotebookGrid();
});

els.refreshLibraryBtn.addEventListener('click', () => loadLibrary());
els.retryLibraryBtn.addEventListener('click', () => loadLibrary());
els.libraryThemeBtn.addEventListener('click', () => {
  applyTheme(state.theme === 'dark' ? 'light' : 'dark');
});

// Mobile Pull-to-Refresh inside Library View
let pullStartY = 0;
let pullReady = false;
let pullActive = false;

els.libraryView.addEventListener(
  'touchstart',
  (ev) => {
    if (els.libraryView.hidden || state.loadingLibrary) return;
    if ((window.scrollY || document.documentElement.scrollTop || 0) <= 0 && ev.touches.length === 1) {
      pullStartY = ev.touches[0].clientY;
      pullActive = true;
      pullReady = false;
    } else {
      pullActive = false;
    }
  },
  { passive: true },
);

els.libraryView.addEventListener(
  'touchmove',
  (ev) => {
    if (!pullActive || ev.touches.length !== 1) return;
    const deltaY = ev.touches[0].clientY - pullStartY;
    if (deltaY > 18 && (window.scrollY || document.documentElement.scrollTop || 0) <= 0) {
      els.pullIndicator.hidden = false;
      pullReady = deltaY > 68;
      els.pullIndicatorText.textContent = pullReady
        ? 'Release to refresh notebooks'
        : 'Pull to refresh';
    } else if (deltaY <= 0) {
      els.pullIndicator.hidden = true;
      pullReady = false;
    }
  },
  { passive: true },
);

els.libraryView.addEventListener(
  'touchend',
  () => {
    if (!pullActive) return;
    pullActive = false;
    els.pullIndicator.hidden = true;
    if (pullReady) {
      pullReady = false;
      loadLibrary({ silent: true });
    }
  },
  { passive: true },
);

// --- Fallback Streaming Audio Dock (for bare HTML notebooks without inline audio bars) ---
function applyFallbackRate() {
  const rate = RATES[state.fallbackRateIndex];
  try {
    els.fallbackAudioEl.defaultPlaybackRate = rate;
    els.fallbackAudioEl.playbackRate = rate;
  } catch {}
}

function syncFallbackPlayIcon(playing) {
  els.fallbackIconPlay.hidden = playing;
  els.fallbackIconPause.hidden = !playing;
  els.fallbackPlayBtn.setAttribute('aria-label', playing ? 'Pause audio' : 'Play audio');
}

function syncFallbackTime(overrideSec) {
  const cur = typeof overrideSec === 'number' ? overrideSec : els.fallbackAudioEl.currentTime || 0;
  const clip = state.fallbackClips[state.fallbackClipIndex];
  const fallbackDur = clip ? Math.max(0, (clip.durationMs || 0) / 1000) : 0;
  const dur =
    Number.isFinite(els.fallbackAudioEl.duration) && els.fallbackAudioEl.duration > 0
      ? els.fallbackAudioEl.duration
      : fallbackDur;
  if (!state.fallbackScrubbing) {
    els.fallbackScrubber.max = String(dur > 0 ? dur : 1);
    els.fallbackScrubber.value = String(Math.min(cur, dur > 0 ? dur : 1));
  }
  els.fallbackTimeLabel.textContent =
    `${formatDurationMs(cur * 1000)} / ${formatDurationMs(dur * 1000)}`;
}

function selectFallbackClip(index, autoplay = false) {
  if (index < 0 || index >= state.fallbackClips.length) return;
  state.fallbackClipIndex = index;
  state.fallbackPendingSeek = null;
  const clip = state.fallbackClips[index];
  els.fallbackAudioEl.pause();
  els.fallbackAudioEl.removeAttribute('src');
  if (clip.signedUrl) {
    els.fallbackAudioEl.src = clip.signedUrl;
  }
  els.fallbackAudioEl.load();
  applyFallbackRate();
  syncFallbackPlayIcon(false);
  els.fallbackClipTitle.textContent = clip.title || `Voice Note ${index + 1}`;
  els.fallbackPlayBtn.disabled = !clip.signedUrl;
  els.fallbackScrubber.disabled = !clip.signedUrl;

  const pills = els.fallbackClipPills.querySelectorAll('.fallback-clip-pill');
  pills.forEach((p, idx) => {
    p.classList.toggle('active', idx === index);
  });
  syncFallbackTime(0);
  if (autoplay && clip.signedUrl) {
    applyFallbackRate();
    els.fallbackAudioEl.play().catch(() => {});
  }
  syncFallbackAudioToPill();
}

function syncFallbackAudioToPill() {
  if (state.openHasInlineAudio || !state.fallbackClips.length) return;
  const idx = Math.max(0, Math.min(state.fallbackClipIndex, state.fallbackClips.length - 1));
  const clip = state.fallbackClips[idx];
  const fallbackDur = clip ? Math.max(0, (clip.durationMs || 0) / 1000) : 0;
  const dur =
    Number.isFinite(els.fallbackAudioEl.duration) && els.fallbackAudioEl.duration > 0
      ? els.fallbackAudioEl.duration
      : fallbackDur;
  state.audioState = {
    globalClipIndex: idx,
    clipId: clip?.clipId || '',
    pageId: '',
    pageIndex: clip?.pageIndex || 0,
    clipIndexInPage: 0,
    totalClips: state.fallbackClips.length,
    title: clip?.title || `Voice Note ${idx + 1}`,
    playing: !els.fallbackAudioEl.paused && !els.fallbackAudioEl.ended,
    ended: Boolean(els.fallbackAudioEl.ended),
    currentTimeSec: els.fallbackAudioEl.currentTime || 0,
    durationSec: dur,
    rate: RATES[state.fallbackRateIndex] || 1,
    available: Boolean(clip?.signedUrl),
    errorMessage: '',
  };
  state.audioPillUi.syncRate(state.audioState.rate);
  renderAudioOverlayUI();
}

function configureFallbackDock(clips) {
  state.fallbackClips = clips;
  state.fallbackClipIndex = 0;
  if (!clips.length) {
    els.fallbackDock.hidden = true;
    els.fallbackAudioEl.pause();
    els.fallbackAudioEl.removeAttribute('src');
    return;
  }
  els.fallbackDock.hidden = false;
  els.fallbackClipPills.innerHTML = '';
  if (clips.length > 1) {
    clips.forEach((clip, idx) => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = `fallback-clip-pill${idx === 0 ? ' active' : ''}`;
      btn.textContent = `${idx + 1} \u00b7 ${clip.title}`;
      btn.addEventListener('click', () => selectFallbackClip(idx, false));
      els.fallbackClipPills.appendChild(btn);
    });
    els.fallbackClipPills.hidden = false;
  } else {
    els.fallbackClipPills.hidden = true;
  }
  state.bridgeClips = clips.map((clip, idx) => ({
    globalIndex: idx,
    clipId: clip.clipId,
    pageId: '',
    pageIndex: clip.pageIndex || 0,
    clipIndexInPage: 0,
    title: clip.title,
    durationMs: clip.durationMs || 0,
    available: Boolean(clip.signedUrl),
  }));
  selectFallbackClip(0, false);
}

els.fallbackPlayBtn.addEventListener('click', () => {
  const clip = state.fallbackClips[state.fallbackClipIndex];
  if (!clip || !clip.signedUrl) return;
  if (els.fallbackAudioEl.paused) {
    applyFallbackRate();
    els.fallbackAudioEl.play().catch(() => {});
  } else {
    els.fallbackAudioEl.pause();
  }
});

els.fallbackSpeedBtn.addEventListener('click', () => {
  state.fallbackRateIndex = (state.fallbackRateIndex + 1) % RATES.length;
  applyFallbackRate();
  els.fallbackSpeedBtn.textContent = RATE_LABELS[state.fallbackRateIndex];
  syncFallbackAudioToPill();
});

els.fallbackScrubber.addEventListener('pointerdown', () => {
  state.fallbackScrubbing = true;
});
els.fallbackScrubber.addEventListener('touchstart', () => {
  state.fallbackScrubbing = true;
}, { passive: true });
els.fallbackScrubber.addEventListener('input', () => {
  const sec = parseFloat(els.fallbackScrubber.value || '0');
  if (Number.isFinite(sec)) {
    syncFallbackTime(sec);
    if (els.fallbackAudioEl.paused) {
      if (els.fallbackAudioEl.readyState >= 1) {
        els.fallbackAudioEl.currentTime = sec;
      } else {
        state.fallbackPendingSeek = sec;
      }
    }
  }
});
function commitFallbackScrub() {
  if (!state.fallbackScrubbing) return;
  state.fallbackScrubbing = false;
  const sec = parseFloat(els.fallbackScrubber.value || '0');
  if (Number.isFinite(sec)) {
    if (els.fallbackAudioEl.readyState >= 1) {
      els.fallbackAudioEl.currentTime = sec;
    } else {
      state.fallbackPendingSeek = sec;
    }
  }
}
els.fallbackScrubber.addEventListener('change', commitFallbackScrub);
els.fallbackScrubber.addEventListener('pointerup', commitFallbackScrub);
els.fallbackScrubber.addEventListener('touchend', commitFallbackScrub);

els.fallbackAudioEl.addEventListener('play', () => {
  applyFallbackRate();
  syncFallbackPlayIcon(true);
  syncFallbackAudioToPill();
});
els.fallbackAudioEl.addEventListener('pause', () => {
  syncFallbackPlayIcon(false);
  syncFallbackAudioToPill();
});
els.fallbackAudioEl.addEventListener('ended', () => {
  syncFallbackPlayIcon(false);
  syncFallbackAudioToPill();
});
els.fallbackAudioEl.addEventListener('timeupdate', () => {
  if (!state.fallbackScrubbing) syncFallbackTime();
  syncFallbackAudioToPill();
});
els.fallbackAudioEl.addEventListener('loadedmetadata', () => {
  applyFallbackRate();
  if (state.fallbackPendingSeek !== null) {
    els.fallbackAudioEl.currentTime = state.fallbackPendingSeek;
    state.fallbackPendingSeek = null;
  }
  syncFallbackTime();
  syncFallbackAudioToPill();
});

// --- Full-Screen & Floating Audio Pill / Sheet Coordination ---
let cornerDimTimer = null;
let lastRenderedClipKey = '';

function wakeCornerPill() {
  if (cornerDimTimer) {
    clearTimeout(cornerDimTimer);
    cornerDimTimer = null;
  }
  els.fsCornerPill.classList.remove('is-scrolling-dim');
}

function dimCornerPillOnScroll() {
  if (!state.isFullscreen || !els.fsControlsPopover.hidden) return;
  els.fsCornerPill.classList.add('is-scrolling-dim');
  if (cornerDimTimer) clearTimeout(cornerDimTimer);
  cornerDimTimer = setTimeout(() => {
    cornerDimTimer = null;
    els.fsCornerPill.classList.remove('is-scrolling-dim');
  }, 1400);
}

function setControlsPopoverOpen(open) {
  els.fsControlsPopover.hidden = !open;
  els.fsControlsBtn.setAttribute('aria-expanded', open ? 'true' : 'false');
  if (open) wakeCornerPill();
}

function renderFullscreenControlsMeta() {
  const total = Math.max(1, state.totalPages || 1);
  const current = Math.max(1, Math.min(total, state.currentPageIndex + 1));
  els.fsPageChip.textContent = `${current}/${total}`;
  els.fsPopoverPageLabel.textContent = `Page ${current} of ${total}`;
  els.fsPrevPageBtn.disabled = state.currentPageIndex <= 0;
  els.fsNextPageBtn.disabled = state.currentPageIndex >= total - 1;
  els.fsZoomResetBtn.textContent = `${Math.round((state.currentZoom || 1) * 100)}%`;
}

function renderSheetClipRows(clips, activeIdx) {
  const sig = `${clips.map((c) => `${c.globalIndex}:${c.title}:${c.pageIndex}:${c.durationMs}`).join('|')}@${activeIdx}`;
  if (sig === lastRenderedClipKey) return;
  lastRenderedClipKey = sig;

  els.fsSheetClipsList.innerHTML = '';
  const frag = document.createDocumentFragment();
  for (let i = 0; i < clips.length; i++) {
    const clip = clips[i];
    const row = document.createElement('button');
    row.type = 'button';
    row.className = `fs-sheet-clip-row${i === activeIdx ? ' is-active' : ''}`;
    if (i === activeIdx) row.setAttribute('aria-current', 'true');
    if (!clip.available) row.disabled = true;

    const titleSpan = document.createElement('span');
    titleSpan.className = 'fs-sheet-clip-title';
    titleSpan.textContent = `${i + 1}. ${clip.title}`;

    const metaSpan = document.createElement('span');
    metaSpan.className = 'fs-sheet-clip-meta mono';
    metaSpan.textContent =
      `P.${clip.pageIndex + 1} \u00b7 ${formatDurationMs(clip.durationMs)}` +
      (clip.available ? '' : ' (Unavailable)');

    row.appendChild(titleSpan);
    row.appendChild(metaSpan);
    row.addEventListener('click', () => {
      wakeCornerPill();
      dispatchAudioCommand('select-clip', {
        globalClipIndex: clip.globalIndex,
        autoplay: true,
        jumpToPage: true,
      });
    });
    frag.appendChild(row);
  }
  els.fsSheetClipsList.appendChild(frag);
}

function renderAudioOverlayUI() {
  const clips = state.bridgeClips;
  const totalClips = Math.max(state.audioState.totalClips || 0, clips.length);
  state.audioPillUi.setHasClips(totalClips > 0);

  const shouldShow = state.isFullscreen && totalClips > 0 && !els.readerStage.hidden;
  if (!shouldShow) {
    els.fsAudioPill.hidden = true;
    els.fsAudioSheet.hidden = true;
    els.fsSpeakerRestoreBtn.hidden = true;
    return;
  }

  const a = state.audioState;
  const mode = state.audioPillUi.getMode();
  els.fsAudioPill.hidden = mode !== 'pill';
  els.fsAudioSheet.hidden = mode !== 'sheet';
  els.fsSpeakerRestoreBtn.hidden = mode !== 'tucked';
  els.fsPillExpandBtn.setAttribute('aria-expanded', mode === 'sheet' ? 'true' : 'false');

  const compactLabel = formatCompactPillLabel({
    pageIndex: a.pageIndex,
    globalClipIndex: a.globalClipIndex,
    totalClips,
  });
  els.fsPillLabel.textContent = compactLabel;

  const dur = Number.isFinite(a.durationSec) && a.durationSec > 0 ? a.durationSec : 0;
  const cur = Number.isFinite(a.currentTimeSec) && a.currentTimeSec > 0 ? a.currentTimeSec : 0;
  const pct = dur > 0 ? Math.max(0, Math.min(100, (cur / dur) * 100)) : 0;
  els.fsPillProgressFill.style.width = `${pct.toFixed(1)}%`;

  const speedLabel = state.audioPillUi.getRateLabel();
  els.fsPillSpeedBtn.textContent = speedLabel;
  els.fsPillSpeedBtn.setAttribute('aria-label', `Playback speed ${speedLabel}`);

  const playing = Boolean(a.playing);
  const available = Boolean(a.available);
  els.fsPillIconPlay.hidden = playing;
  els.fsPillIconPause.hidden = !playing;
  els.fsPillPlayBtn.setAttribute('aria-label', playing ? 'Pause audio' : 'Play audio');
  els.fsPillPlayBtn.disabled = !available;

  els.fsSpeakerActiveDot.hidden = !playing;

  els.fsSheetIconPlay.hidden = playing;
  els.fsSheetIconPause.hidden = !playing;
  els.fsSheetPlayBtn.setAttribute('aria-label', playing ? 'Pause audio' : 'Play audio');
  els.fsSheetPlayBtn.disabled = !available;
  els.fsSheetBack10Btn.disabled = !available;
  els.fsSheetFwd10Btn.disabled = !available;

  els.fsSheetTitle.textContent = a.title || 'Voice Note';
  els.fsSheetMeta.textContent = `Page ${a.pageIndex + 1} \u00b7 Clip ${a.globalClipIndex + 1} of ${totalClips}`;
  els.fsSheetJumpLabel.textContent = `Page ${a.pageIndex + 1}`;
  els.fsSheetJumpBtn.setAttribute('aria-label', `Jump to page ${a.pageIndex + 1}`);

  if (!state.sheetScrubbing) {
    els.fsSheetScrubber.max = dur > 0 ? String(dur) : '1';
    els.fsSheetScrubber.value = String(Math.min(cur, dur > 0 ? dur : 1));
    els.fsSheetScrubber.disabled = !available;
    els.fsSheetTime.textContent = `${formatClockSec(cur)} / ${formatClockSec(dur)}`;
  }

  const speedButtons = els.fsSheetSpeedGroup.querySelectorAll('.fs-speed-option');
  const activeRate = state.audioPillUi.getRate();
  speedButtons.forEach((btn) => {
    const r = Number(btn.getAttribute('data-rate'));
    btn.setAttribute('aria-pressed', Math.abs(r - activeRate) < 0.01 ? 'true' : 'false');
  });

  renderSheetClipRows(clips, a.globalClipIndex);
}

function renderFullscreenChrome() {
  const showOverlay = state.isFullscreen && !els.readerView.hidden && !els.readerStage.hidden;
  els.fsCornerPill.hidden = !showOverlay;
  if (!showOverlay) {
    setControlsPopoverOpen(false);
    wakeCornerPill();
  }
  renderFullscreenControlsMeta();
  renderAudioOverlayUI();
}

function dispatchAudioCommand(command, payload = {}) {
  if (state.openHasInlineAudio) {
    postToIframe('noteflow-audio-cmd', { command, ...payload });
    return;
  }
  if (!state.fallbackClips.length) return;
  if (command === 'select-clip') {
    selectFallbackClip(payload.globalClipIndex ?? 0, Boolean(payload.autoplay));
    if (payload.jumpToPage) {
      const target = state.fallbackClips[state.fallbackClipIndex];
      if (target) postToIframe('noteflow-jump-page', { pageIndex: target.pageIndex });
    }
    return;
  }
  const clip = state.fallbackClips[state.fallbackClipIndex];
  if (!clip || !clip.signedUrl) return;
  if (command === 'toggle-play') {
    if (els.fallbackAudioEl.paused) {
      applyFallbackRate();
      els.fallbackAudioEl.play().catch(() => {});
    } else {
      els.fallbackAudioEl.pause();
    }
  } else if (command === 'play') {
    applyFallbackRate();
    els.fallbackAudioEl.play().catch(() => {});
  } else if (command === 'pause') {
    els.fallbackAudioEl.pause();
  } else if (command === 'seek') {
    const targetSec = Math.max(0, Number(payload.timeSec) || 0);
    if (els.fallbackAudioEl.readyState >= 1) {
      els.fallbackAudioEl.currentTime = targetSec;
    } else {
      state.fallbackPendingSeek = targetSec;
    }
    syncFallbackAudioToPill();
  } else if (command === 'skip') {
    const delta = Number(payload.deltaSec) || 0;
    const dur = Number.isFinite(els.fallbackAudioEl.duration) ? els.fallbackAudioEl.duration : 0;
    const cur = els.fallbackAudioEl.currentTime || 0;
    const next = dur > 0 ? Math.max(0, Math.min(dur, cur + delta)) : Math.max(0, cur + delta);
    if (els.fallbackAudioEl.readyState >= 1) {
      els.fallbackAudioEl.currentTime = next;
    } else {
      state.fallbackPendingSeek = next;
    }
    syncFallbackAudioToPill();
  } else if (command === 'set-rate') {
    state.fallbackRateIndex = rateIndexForRate(payload.rate);
    applyFallbackRate();
    els.fallbackSpeedBtn.textContent = RATE_LABELS[state.fallbackRateIndex];
    syncFallbackAudioToPill();
  }
}

const fullscreenCtrl = createFullscreenController({
  container: els.readerView,
  doc: document,
  win: window,
  onChange(active) {
    state.isFullscreen = active;
    els.readerFullscreenBtn.setAttribute('aria-pressed', active ? 'true' : 'false');
    els.readerFullscreenBtn.setAttribute(
      'aria-label',
      active ? 'Exit full screen' : 'Enter full screen',
    );
    if (!active) {
      setControlsPopoverOpen(false);
      state.audioPillUi.collapseToPill();
      wakeCornerPill();
    }
    postToIframe('noteflow-set-fullscreen', { fullscreen: active });
    renderFullscreenChrome();
  },
});

// Synchronous click handler: ZERO await before requestFullscreen / CSS fullscreen toggle
els.readerFullscreenBtn.addEventListener('click', () => {
  fullscreenCtrl.toggle();
});

els.fsExitBtn.addEventListener('click', () => {
  fullscreenCtrl.exit();
});

els.fsControlsBtn.addEventListener('click', () => {
  setControlsPopoverOpen(els.fsControlsPopover.hidden);
});

els.fsPrevPageBtn.addEventListener('click', () => {
  wakeCornerPill();
  postToIframe('noteflow-page-step', { delta: -1 });
});
els.fsNextPageBtn.addEventListener('click', () => {
  wakeCornerPill();
  postToIframe('noteflow-page-step', { delta: 1 });
});
els.fsZoomOutBtn.addEventListener('click', () => {
  wakeCornerPill();
  postToIframe('noteflow-zoom', { action: 'out' });
});
els.fsZoomResetBtn.addEventListener('click', () => {
  wakeCornerPill();
  postToIframe('noteflow-zoom', { action: 'reset' });
});
els.fsZoomInBtn.addEventListener('click', () => {
  wakeCornerPill();
  postToIframe('noteflow-zoom', { action: 'in' });
});
els.fsThemeBtn.addEventListener('click', () => {
  wakeCornerPill();
  applyTheme(state.theme === 'dark' ? 'light' : 'dark');
});
els.fsSaveBtn.addEventListener('click', () => {
  setControlsPopoverOpen(false);
  els.downloadOfflineBtn.click();
});

// Floating Audio Pill & Sheet interactions
els.fsPillPlayBtn.addEventListener('click', () => {
  wakeCornerPill();
  dispatchAudioCommand('toggle-play');
});
els.fsPillExpandArea.addEventListener('click', () => {
  wakeCornerPill();
  setControlsPopoverOpen(false);
  state.audioPillUi.expand();
  renderAudioOverlayUI();
});
els.fsPillExpandBtn.addEventListener('click', () => {
  wakeCornerPill();
  setControlsPopoverOpen(false);
  state.audioPillUi.expand();
  renderAudioOverlayUI();
});
els.fsPillSpeedBtn.addEventListener('click', () => {
  wakeCornerPill();
  const next = state.audioPillUi.cycleSpeed();
  dispatchAudioCommand('set-rate', { rate: next.rate });
  renderAudioOverlayUI();
});
els.fsPillTuckBtn.addEventListener('click', () => {
  wakeCornerPill();
  state.audioPillUi.tuckToSpeaker();
  renderAudioOverlayUI();
});
els.fsSpeakerRestoreBtn.addEventListener('click', () => {
  wakeCornerPill();
  state.audioPillUi.restoreFromSpeaker();
  renderAudioOverlayUI();
});

els.fsSheetCollapseBtn.addEventListener('click', () => {
  wakeCornerPill();
  state.audioPillUi.collapseToPill();
  renderAudioOverlayUI();
});
els.fsSheetJumpBtn.addEventListener('click', () => {
  wakeCornerPill();
  postToIframe('noteflow-jump-page', { pageIndex: state.audioState.pageIndex || 0 });
});
els.fsSheetPlayBtn.addEventListener('click', () => {
  wakeCornerPill();
  dispatchAudioCommand('toggle-play');
});
els.fsSheetBack10Btn.addEventListener('click', () => {
  wakeCornerPill();
  dispatchAudioCommand('skip', { deltaSec: -10 });
});
els.fsSheetFwd10Btn.addEventListener('click', () => {
  wakeCornerPill();
  dispatchAudioCommand('skip', { deltaSec: 10 });
});
els.fsSheetSpeedGroup.addEventListener('click', (ev) => {
  const btn = ev.target && ev.target.closest ? ev.target.closest('.fs-speed-option') : null;
  if (!btn) return;
  wakeCornerPill();
  const rate = Number(btn.getAttribute('data-rate'));
  if (Number.isFinite(rate)) {
    state.audioPillUi.syncRate(rate);
    dispatchAudioCommand('set-rate', { rate });
    renderAudioOverlayUI();
  }
});

els.fsSheetScrubber.addEventListener('pointerdown', () => {
  state.sheetScrubbing = true;
});
els.fsSheetScrubber.addEventListener('touchstart', () => {
  state.sheetScrubbing = true;
}, { passive: true });
els.fsSheetScrubber.addEventListener('input', () => {
  const sec = parseFloat(els.fsSheetScrubber.value || '0');
  if (Number.isFinite(sec)) {
    const dur = Number(state.audioState.durationSec) || 0;
    els.fsSheetTime.textContent = `${formatClockSec(sec)} / ${formatClockSec(dur)}`;
  }
});
function commitSheetScrub() {
  if (!state.sheetScrubbing) return;
  state.sheetScrubbing = false;
  const sec = parseFloat(els.fsSheetScrubber.value || '0');
  if (Number.isFinite(sec)) {
    dispatchAudioCommand('seek', { timeSec: sec });
  }
}
els.fsSheetScrubber.addEventListener('change', commitSheetScrub);
els.fsSheetScrubber.addEventListener('pointerup', commitSheetScrub);
els.fsSheetScrubber.addEventListener('touchend', commitSheetScrub);
els.fsSheetScrubber.addEventListener('pointercancel', () => {
  state.sheetScrubbing = false;
});

for (const overlayEl of [els.fsCornerPill, els.fsAudioPill, els.fsAudioSheet, els.fsSpeakerRestoreBtn]) {
  overlayEl.addEventListener('pointerdown', wakeCornerPill, { passive: true });
  overlayEl.addEventListener('touchstart', wakeCornerPill, { passive: true });
  overlayEl.addEventListener('mouseenter', wakeCornerPill);
  overlayEl.addEventListener('focusin', wakeCornerPill);
}

document.addEventListener('pointerdown', (ev) => {
  if (
    !els.fsControlsPopover.hidden &&
    !els.fsControlsPopover.contains(ev.target) &&
    !els.fsCornerPill.contains(ev.target)
  ) {
    setControlsPopoverOpen(false);
  }
});

// Strict validated postMessage listener for sandboxed iframe ('null' origin + channelToken)
window.addEventListener('message', (ev) => {
  const msg = parseIframeMessage(ev, {
    expectedSource: els.readerIframe.contentWindow,
    expectedOrigin: 'null',
    expectedToken: state.channelToken,
  });
  if (!msg) return;

  if (msg.type === 'noteflow-bridge-ready') {
    state.totalPages = msg.pageCount;
    state.currentPageIndex = msg.currentPageIndex;
    if (state.openHasInlineAudio) {
      state.bridgeClips = msg.clips;
      if (msg.activeAudio) {
        state.audioState = msg.activeAudio;
        state.audioPillUi.syncRate(msg.activeAudio.rate);
      }
    }
    renderFullscreenChrome();
  } else if (msg.type === 'noteflow-audio-state') {
    if (state.openHasInlineAudio) {
      state.audioState = msg.state;
      state.audioPillUi.syncRate(msg.state.rate);
      renderAudioOverlayUI();
    }
  } else if (msg.type === 'noteflow-reader-scroll') {
    state.currentPageIndex = msg.pageIndex;
    state.totalPages = msg.totalPages;
    renderFullscreenControlsMeta();
    dimCornerPillOnScroll();
  } else if (msg.type === 'noteflow-page-state') {
    state.currentPageIndex = msg.pageIndex;
    state.totalPages = msg.totalPages;
    state.currentZoom = msg.zoom;
    renderFullscreenControlsMeta();
  } else if (msg.type === 'noteflow-reader-activity') {
    wakeCornerPill();
  } else if (msg.type === 'noteflow-reader-escape') {
    if (fullscreenCtrl.isActive()) {
      fullscreenCtrl.exit();
    }
  } else if (msg.type === 'noteflow-theme-changed') {
    state.theme = msg.theme;
    document.documentElement.setAttribute('data-theme', state.theme);
    els.libraryThemeBtn.setAttribute('aria-pressed', state.theme === 'dark' ? 'true' : 'false');
    els.fsThemeBtn.setAttribute('aria-pressed', state.theme === 'dark' ? 'true' : 'false');
    els.fsThemeLabel.textContent = state.theme === 'dark' ? 'Dark' : 'Light';
    try {
      localStorage.setItem(THEME_STORAGE_KEY, state.theme);
    } catch {}
  }
});

// --- Sandboxed Notebook Reader ---
function renderClipsDrawer(manifest, signedUrlByPath) {
  els.readerClipsList.innerHTML = '';
  if (!manifest.length) {
    els.readerClipsToggleBtn.hidden = true;
    els.readerClipsDrawer.hidden = true;
    return;
  }

  els.readerClipsToggleBtn.hidden = false;
  els.readerClipsLabel.textContent = 'Clips';
  if (els.readerClipsCount) {
    els.readerClipsCount.textContent = String(manifest.length);
  }
  els.readerClipsToggleBtn.setAttribute('aria-label', `Clips (${manifest.length})`);

  manifest.forEach((entry, idx) => {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'clip-row-btn';

    const left = document.createElement('span');
    left.textContent = `${idx + 1}. ${entry.title}`;

    const right = document.createElement('span');
    right.className = 'clip-row-meta mono';
    const hasUrl = Boolean(signedUrlByPath.get(entry.storagePath));
    right.textContent =
      `Page ${entry.pageIndex + 1} \u00b7 ${formatDurationMs(entry.durationMs)}` +
      (hasUrl ? '' : ' (Unavailable)');

    btn.appendChild(left);
    btn.appendChild(right);
    btn.addEventListener('click', () => {
      els.readerClipsDrawer.hidden = true;
      els.readerClipsToggleBtn.setAttribute('aria-expanded', 'false');
      if (!state.openHasInlineAudio) {
        selectFallbackClip(idx, true);
      } else {
        postToIframe('noteflow-jump-page', { pageIndex: entry.pageIndex });
      }
    });
    els.readerClipsList.appendChild(btn);
  });
}

function closeNotebookReader() {
  if (fullscreenCtrl.isActive()) {
    fullscreenCtrl.exit();
  }
  els.readerIframe.srcdoc = '';
  els.readerClipsDrawer.hidden = true;
  els.readerClipsToggleBtn.setAttribute('aria-expanded', 'false');
  configureFallbackDock([]);
  state.openNotebook = null;
  state.openRawHtml = '';
  state.openManifest = [];
  state.openSignedUrlByPath = new Map();
  state.channelToken = '';
  state.bridgeClips = [];
  state.currentPageIndex = 0;
  state.totalPages = 0;
  state.currentZoom = 1;
  state.audioPillUi.reset();
  lastRenderedClipKey = '';
  renderFullscreenChrome();
}

async function openNotebook(notebook) {
  state.openNotebook = notebook;
  state.openRawHtml = '';
  state.openManifest = normalizeAudioManifest(notebook.audio_manifest);
  state.openSignedUrlByPath = new Map();
  state.channelToken = generateChannelToken();
  state.bridgeClips = [];
  state.currentPageIndex = 0;
  state.totalPages = Math.max(0, Number(notebook.page_count) || 0);
  state.currentZoom = 1;
  state.audioPillUi.reset();
  lastRenderedClipKey = '';
  state.audioState = {
    globalClipIndex: 0,
    clipId: '',
    pageId: '',
    pageIndex: 0,
    clipIndexInPage: 0,
    totalClips: state.openManifest.length,
    title: 'Voice Note',
    playing: false,
    ended: false,
    currentTimeSec: 0,
    durationSec: 0,
    rate: 1,
    available: false,
    errorMessage: '',
  };

  els.readerTitle.textContent = (notebook.title || '').trim() || 'Untitled Notebook';
  const pageCnt = Math.max(0, Number(notebook.page_count) || 0);
  const clipCnt = state.openManifest.length;
  els.readerMeta.textContent =
    `${pageCnt} ${pageCnt === 1 ? 'page' : 'pages'}` +
    (clipCnt > 0 ? ` \u00b7 ${clipCnt} audio` : '');

  els.readerIframe.srcdoc = '';
  els.readerStage.hidden = true;
  els.readerError.hidden = true;
  els.readerClipsDrawer.hidden = true;
  els.readerClipsToggleBtn.hidden = true;
  els.downloadOfflineBtn.disabled = true;
  configureFallbackDock([]);
  renderFullscreenChrome();

  els.readerLoadingText.textContent = 'Downloading private notebook...';
  els.readerLoading.hidden = false;
  showView('reader');

  try {
    const htmlPath = normalizeStoragePath(notebook.html_path);
    if (!htmlPath) {
      throw new Error('Notebook HTML storage path is missing.');
    }

    const { data: htmlBlob, error: htmlError } = await supabase.storage
      .from(BUCKET_NAME)
      .download(htmlPath);

    if (htmlError || !htmlBlob) {
      throw htmlError || new Error('Failed to download notebook HTML.');
    }

    const rawHtml = await htmlBlob.text();
    state.openRawHtml = rawHtml;

    const uniqueAudioPaths = Array.from(
      new Set(state.openManifest.map((m) => m.storagePath).filter(Boolean)),
    );

    const signedUrlByPath = new Map();
    if (uniqueAudioPaths.length > 0) {
      els.readerLoadingText.textContent = 'Generating private audio stream URLs...';
      const { data: signedList, error: signError } = await supabase.storage
        .from(BUCKET_NAME)
        .createSignedUrls(uniqueAudioPaths, SIGNED_URL_TTL_SECONDS);

      if (signError) {
        throw signError;
      }

      if (Array.isArray(signedList)) {
        for (const item of signedList) {
          if (item && item.path && item.signedUrl && !item.error) {
            signedUrlByPath.set(normalizeStoragePath(item.path), item.signedUrl);
          }
        }
      }
    }

    state.openSignedUrlByPath = signedUrlByPath;
    els.readerLoadingText.textContent = 'Rendering isolated reader...';

    const readerScriptUrl = new URL('/reader-frame.js', window.location.origin).href;
    const hydrated = hydrateNotebookHtml(rawHtml, state.openManifest, signedUrlByPath, {
      readerScriptUrl,
      theme: state.theme,
      channelToken: state.channelToken,
      fullscreen: state.isFullscreen,
    });

    state.openHasInlineAudio = hydrated.hasInlineAudio;
    els.readerIframe.title = `${els.readerTitle.textContent} \u2014 NoteFlow`;
    els.readerIframe.srcdoc = hydrated.html;

    els.readerLoading.hidden = true;
    els.readerStage.hidden = false;
    els.downloadOfflineBtn.disabled = false;

    renderClipsDrawer(state.openManifest, signedUrlByPath);

    if (!hydrated.hasInlineAudio && state.openManifest.length > 0) {
      const dockClips = state.openManifest.map((entry) => ({
        ...entry,
        signedUrl: signedUrlByPath.get(entry.storagePath) || null,
      }));
      configureFallbackDock(dockClips);
    }
    renderFullscreenChrome();
  } catch (err) {
    els.readerLoading.hidden = true;
    els.readerStage.hidden = true;
    els.readerErrorText.textContent =
      err?.message || 'Unable to open this notebook. Please check your session and try again.';
    els.readerError.hidden = false;
    renderFullscreenChrome();
  }
}

els.backToLibraryBtn.addEventListener('click', () => {
  closeNotebookReader();
  showView('library');
});

els.readerRetryBtn.addEventListener('click', () => {
  if (state.openNotebook) {
    openNotebook(state.openNotebook);
  }
});

els.readerClipsToggleBtn.addEventListener('click', () => {
  const nextHidden = !els.readerClipsDrawer.hidden;
  els.readerClipsDrawer.hidden = nextHidden;
  els.readerClipsToggleBtn.setAttribute('aria-expanded', nextHidden ? 'false' : 'true');
});

els.closeClipsDrawerBtn.addEventListener('click', () => {
  els.readerClipsDrawer.hidden = true;
  els.readerClipsToggleBtn.setAttribute('aria-expanded', 'false');
});

// Download standalone offline HTML copy (inlines reader-frame.js and audio clips when available)
async function blobToDataUri(blob, fallbackMime) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result || ''));
    reader.onerror = () => reject(reader.error || new Error('Failed reading audio blob.'));
    const typed = blob.type ? blob : new Blob([blob], { type: fallbackMime || 'audio/mp4' });
    reader.readAsDataURL(typed);
  });
}

els.downloadOfflineBtn.addEventListener('click', async () => {
  if (!state.openNotebook || !state.openRawHtml) return;
  const labelEl = els.downloadOfflineBtn.querySelector('.btn-label-text');
  const prevLabel = labelEl ? labelEl.textContent : '';
  els.downloadOfflineBtn.disabled = true;
  if (labelEl) labelEl.textContent = 'Saving...';

  try {
    let inlineReaderScript = '';
    try {
      const scriptRes = await fetch('/reader-frame.js');
      if (scriptRes.ok) {
        inlineReaderScript = await scriptRes.text();
      }
    } catch {}

    const offlineAudioMap = new Map(state.openSignedUrlByPath);
    for (const entry of state.openManifest) {
      const signedUrl = state.openSignedUrlByPath.get(entry.storagePath);
      if (!signedUrl) continue;
      try {
        const res = await fetch(signedUrl);
        if (!res.ok) continue;
        const blob = await res.blob();
        if (blob.size > 0 && blob.size <= 25 * 1024 * 1024) {
          const dataUri = await blobToDataUri(blob, entry.mimeType);
          if (dataUri) {
            offlineAudioMap.set(entry.storagePath, dataUri);
          }
        }
      } catch {}
    }

    const exportDoc = hydrateNotebookHtml(state.openRawHtml, state.openManifest, offlineAudioMap, {
      inlineReaderScript,
      readerScriptUrl: inlineReaderScript ? '' : new URL('/reader-frame.js', window.location.origin).href,
      theme: state.theme,
    });

    const blob = new Blob([exportDoc.html], { type: 'text/html;charset=utf-8' });
    const objectUrl = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = objectUrl;
    link.download = sanitizeFileName(state.openNotebook.title);
    document.body.appendChild(link);
    link.click();
    link.remove();
    setTimeout(() => URL.revokeObjectURL(objectUrl), 10000);
  } finally {
    els.downloadOfflineBtn.disabled = false;
    if (labelEl) labelEl.textContent = prevLabel || 'Save copy';
  }
});

// --- Session Initialization ---
function onAuthenticated() {
  const email = state.session?.user?.email || '';
  els.userEmailLabel.textContent = email;
  showView('library');
  loadLibrary();
}

async function initApp() {
  applyTheme(detectInitialTheme());
  registerServiceWorker();

  const { data } = await supabase.auth.getSession();
  state.session = data?.session || null;

  if (state.session) {
    onAuthenticated();
  } else {
    showView('auth');
  }

  supabase.auth.onAuthStateChange((event, session) => {
    state.session = session;
    if (event === 'SIGNED_OUT' || !session) {
      closeNotebookReader();
      state.notebooks = [];
      els.userEmailLabel.textContent = '';
      clearSwPrivateCaches();
      showView('auth');
    } else if (event === 'SIGNED_IN' && els.libraryView.hidden && els.readerView.hidden) {
      onAuthenticated();
    }
  });
}

initApp();
