import { createClient } from './supabase-lite.js';
import {
  formatDurationMs,
  hydrateNotebookHtml,
  normalizeAudioManifest,
  normalizeStoragePath,
} from './html-hydrator.js';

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
  downloadOfflineBtn: document.getElementById('download-offline-btn'),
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
  fallbackClips: [],
  fallbackClipIndex: 0,
  fallbackRateIndex: 0,
  fallbackScrubbing: false,
  fallbackPendingSeek: null,
};

const RATES = [1, 1.25, 1.5, 2];
const RATE_LABELS = ['1x', '1.25x', '1.5x', '2x'];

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
  try {
    localStorage.setItem(THEME_STORAGE_KEY, state.theme);
  } catch {}
  if (!els.readerView.hidden && els.readerIframe.contentWindow) {
    els.readerIframe.contentWindow.postMessage(
      { type: 'noteflow-set-theme', theme: state.theme },
      '*',
    );
  }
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
  const msg = String(error?.message || '').toLowerCase();
  if (msg.includes('invalid login credentials')) {
    return 'Incorrect email or password. Check your credentials and try again.';
  }
  if (msg.includes('email not confirmed')) {
    return 'This account email has not been confirmed yet.';
  }
  if (msg.includes('rate limit') || msg.includes('too many requests')) {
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
    onAuthenticated();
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
    if (err?.status === 401 || String(err?.message || '').toLowerCase().includes('jwt')) {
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
});
els.fallbackAudioEl.addEventListener('pause', () => syncFallbackPlayIcon(false));
els.fallbackAudioEl.addEventListener('ended', () => syncFallbackPlayIcon(false));
els.fallbackAudioEl.addEventListener('timeupdate', () => {
  if (!state.fallbackScrubbing) syncFallbackTime();
});
els.fallbackAudioEl.addEventListener('loadedmetadata', () => {
  applyFallbackRate();
  if (state.fallbackPendingSeek !== null) {
    els.fallbackAudioEl.currentTime = state.fallbackPendingSeek;
    state.fallbackPendingSeek = null;
  }
  syncFallbackTime();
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
  els.readerClipsLabel.textContent = `Clips (${manifest.length})`;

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
      } else if (els.readerIframe.contentWindow) {
        els.readerIframe.contentWindow.postMessage(
          { type: 'noteflow-jump-page', pageIndex: entry.pageIndex },
          '*',
        );
      }
    });
    els.readerClipsList.appendChild(btn);
  });
}

function closeNotebookReader() {
  els.readerIframe.srcdoc = '';
  els.readerClipsDrawer.hidden = true;
  els.readerClipsToggleBtn.setAttribute('aria-expanded', 'false');
  configureFallbackDock([]);
  state.openNotebook = null;
  state.openRawHtml = '';
  state.openManifest = [];
  state.openSignedUrlByPath = new Map();
}

async function openNotebook(notebook) {
  state.openNotebook = notebook;
  state.openRawHtml = '';
  state.openManifest = normalizeAudioManifest(notebook.audio_manifest);
  state.openSignedUrlByPath = new Map();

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
  } catch (err) {
    els.readerLoading.hidden = true;
    els.readerStage.hidden = true;
    els.readerErrorText.textContent =
      err?.message || 'Unable to open this notebook. Please check your session and try again.';
    els.readerError.hidden = false;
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
      clearSwPrivateCaches();
      showView('auth');
    } else if (event === 'SIGNED_IN' && els.libraryView.hidden && els.readerView.hidden) {
      onAuthenticated();
    }
  });
}

initApp();
