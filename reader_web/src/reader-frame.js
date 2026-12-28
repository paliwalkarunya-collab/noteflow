import {
  PLAYBACK_RATE_LABELS,
  PLAYBACK_RATES,
  buildBridgeMessage,
  formatClockSec,
  parseParentMessage,
  rateIndexForRate,
} from './reader-bridge.js';

(function () {
  var root = document.documentElement;
  var mainEl = document.getElementById('reader-main');
  var pageCards = Array.prototype.slice.call(document.querySelectorAll('.page-card'));
  var jumpSelect = document.getElementById('page-jump-select');
  var prevBtn = document.getElementById('prev-page-btn');
  var nextBtn = document.getElementById('next-page-btn');
  var pageStatus = document.getElementById('page-status');
  var zoomOutBtn = document.getElementById('zoom-out-btn');
  var zoomResetBtn = document.getElementById('zoom-reset-btn');
  var zoomInBtn = document.getElementById('zoom-in-btn');
  var themeBtn = document.getElementById('theme-toggle-btn');
  var themeLabel = document.getElementById('theme-toggle-label');
  var smartPdfBtn = document.getElementById('smart-pdf-btn');
  var audioFilterBtn = document.getElementById('audio-filter-btn');
  var clearFilterBtn = document.getElementById('clear-audio-filter-btn');
  var filterEmptyEl = document.getElementById('audio-filter-empty');

  var bridgeCfgEl = document.getElementById('noteflow-bridge-config');
  var bridgeChannelToken = '';
  var isFullscreen = root.getAttribute('data-nf-fullscreen') === 'true' || root.classList.contains('nf-fullscreen');
  if (bridgeCfgEl && bridgeCfgEl.textContent) {
    try {
      var parsedCfg = JSON.parse(bridgeCfgEl.textContent);
      if (parsedCfg && typeof parsedCfg.channelToken === 'string') {
        bridgeChannelToken = parsedCfg.channelToken;
      }
      if (typeof parsedCfg.fullscreen === 'boolean') {
        isFullscreen = parsedCfg.fullscreen;
      }
    } catch (_) {}
  }

  function postToParent(type, payload) {
    if (!bridgeChannelToken || !window.parent || window.parent === window) return;
    try {
      window.parent.postMessage(buildBridgeMessage(bridgeChannelToken, type, payload || {}), '*');
    } catch (_) {}
  }

  var reducedMotion = false;
  try {
    reducedMotion = Boolean(
      window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches,
    );
  } catch (_) {}

  var currentZoom = 1.0;
  var minZoom = 0.5;
  var maxZoom = 2.6;
  var zoomStep = 0.15;
  var activeVisiblePos = 0;

  function visibleCards() {
    var filterOn = document.body.classList.contains('filter-audio-only');
    return pageCards.filter(function (card) {
      return !filterOn || card.getAttribute('data-has-audio') === 'true';
    });
  }

  function getCurrentPageIndex() {
    var visible = visibleCards();
    if (visible.length === 0) return 0;
    var safePos = Math.max(0, Math.min(activeVisiblePos, visible.length - 1));
    var raw = parseInt(visible[safePos].getAttribute('data-page-index') || String(safePos), 10);
    return isFinite(raw) && raw >= 0 ? raw : safePos;
  }

  function emitPageState() {
    postToParent('noteflow-page-state', {
      pageIndex: getCurrentPageIndex(),
      totalPages: visibleCards().length,
      zoom: currentZoom,
    });
  }

  function updatePageNavigationUI() {
    var visible = visibleCards();
    if (visible.length === 0) {
      if (pageStatus) pageStatus.textContent = 'Page 0 of 0';
      if (prevBtn) prevBtn.disabled = true;
      if (nextBtn) nextBtn.disabled = true;
      emitPageState();
      return;
    }
    if (activeVisiblePos < 0) activeVisiblePos = 0;
    if (activeVisiblePos >= visible.length) activeVisiblePos = visible.length - 1;
    var activeCard = visible[activeVisiblePos];
    var activeIdx = activeCard.getAttribute('data-page-index');
    if (jumpSelect && activeIdx !== null) {
      jumpSelect.value = activeIdx;
    }
    if (pageStatus) {
      pageStatus.textContent = 'Page ' + (activeVisiblePos + 1) + ' of ' + visible.length;
    }
    if (prevBtn) prevBtn.disabled = activeVisiblePos <= 0;
    if (nextBtn) nextBtn.disabled = activeVisiblePos >= visible.length - 1;
    emitPageState();
  }

  function layoutPages() {
    if (!mainEl) return;
    var stages = document.querySelectorAll('.page-stage');
    var horizontalReserve = isFullscreen
      ? (window.innerWidth <= 640 ? 28 : 40)
      : (window.innerWidth <= 640 ? 42 : 72);
    var avail = Math.max(240, mainEl.clientWidth - horizontalReserve);
    for (var i = 0; i < stages.length; i++) {
      var stage = stages[i];
      var baseW = parseFloat(stage.getAttribute('data-base-w') || '595');
      var baseH = parseFloat(stage.getAttribute('data-base-h') || '842');
      var maxCardW = isFullscreen ? avail : Math.min(avail, 880);
      var fitScale = Math.min(maxCardW / baseW, isFullscreen ? 1.8 : 1.28);
      if (!isFinite(fitScale) || fitScale <= 0) fitScale = 1.0;
      var effectiveScale = fitScale * currentZoom;
      stage.style.width = baseW * effectiveScale + 'px';
      stage.style.height = baseH * effectiveScale + 'px';
      var surface = stage.querySelector('.page-surface');
      if (surface) {
        surface.style.transform = 'scale(' + effectiveScale + ')';
      }
    }
    if (zoomResetBtn) {
      zoomResetBtn.textContent = Math.round(currentZoom * 100) + '%';
    }
    if (zoomOutBtn) zoomOutBtn.disabled = currentZoom <= minZoom + 0.001;
    if (zoomInBtn) zoomInBtn.disabled = currentZoom >= maxZoom - 0.001;
  }

  function jumpToCard(card) {
    if (!card) return;
    card.scrollIntoView({ behavior: reducedMotion ? 'auto' : 'smooth', block: 'start' });
    var visible = visibleCards();
    var pos = visible.indexOf(card);
    if (pos >= 0) {
      activeVisiblePos = pos;
      updatePageNavigationUI();
    }
  }

  function jumpToPageIndex(pageIndex) {
    var target = document.getElementById('page-' + String(pageIndex));
    if (!target) {
      target = document.querySelector('.page-card[data-page-index="' + String(pageIndex) + '"]');
    }
    if (target) {
      if (
        document.body.classList.contains('filter-audio-only') &&
        target.getAttribute('data-has-audio') !== 'true'
      ) {
        setAudioFilter(false);
      }
      jumpToCard(target);
    }
  }

  function applyTheme(next) {
    var mode = next === 'dark' ? 'dark' : 'light';
    root.setAttribute('data-theme', mode);
    if (themeBtn) {
      themeBtn.setAttribute('aria-pressed', mode === 'dark' ? 'true' : 'false');
    }
    if (themeLabel) {
      themeLabel.textContent = mode === 'dark' ? 'Dark' : 'Light';
    }
  }

  function setFullscreenMode(enabled) {
    isFullscreen = Boolean(enabled);
    if (isFullscreen) {
      root.classList.add('nf-fullscreen');
      root.setAttribute('data-nf-fullscreen', 'true');
    } else {
      root.classList.remove('nf-fullscreen');
      root.setAttribute('data-nf-fullscreen', 'false');
    }
    layoutPages();
    emitPageState();
  }

  function stepZoom(action) {
    if (action === 'out') {
      currentZoom = Math.max(minZoom, Math.round((currentZoom - zoomStep) * 100) / 100);
    } else if (action === 'in') {
      currentZoom = Math.min(maxZoom, Math.round((currentZoom + zoomStep) * 100) / 100);
    } else if (action === 'reset') {
      currentZoom = 1.0;
    }
    layoutPages();
    emitPageState();
  }

  if (jumpSelect) {
    jumpSelect.addEventListener('change', function () {
      jumpToPageIndex(jumpSelect.value);
    });
  }

  if (prevBtn) {
    prevBtn.addEventListener('click', function () {
      var visible = visibleCards();
      if (activeVisiblePos > 0) {
        jumpToCard(visible[activeVisiblePos - 1]);
      }
    });
  }

  if (nextBtn) {
    nextBtn.addEventListener('click', function () {
      var visible = visibleCards();
      if (activeVisiblePos < visible.length - 1) {
        jumpToCard(visible[activeVisiblePos + 1]);
      }
    });
  }

  if (zoomOutBtn) zoomOutBtn.addEventListener('click', function () { stepZoom('out'); });
  if (zoomInBtn) zoomInBtn.addEventListener('click', function () { stepZoom('in'); });
  if (zoomResetBtn) zoomResetBtn.addEventListener('click', function () { stepZoom('reset'); });

  if (themeBtn) {
    themeBtn.addEventListener('click', function () {
      var next = root.getAttribute('data-theme') === 'dark' ? 'light' : 'dark';
      applyTheme(next);
      postToParent('noteflow-theme-changed', { theme: next });
    });
  }

  if (smartPdfBtn) {
    smartPdfBtn.addEventListener('click', function () {
      var next = root.getAttribute('data-smart-pdf') === 'on' ? 'off' : 'on';
      root.setAttribute('data-smart-pdf', next);
      smartPdfBtn.setAttribute('aria-pressed', next === 'on' ? 'true' : 'false');
    });
  }

  function setAudioFilter(enabled) {
    if (enabled) {
      document.body.classList.add('filter-audio-only');
    } else {
      document.body.classList.remove('filter-audio-only');
    }
    if (audioFilterBtn) {
      audioFilterBtn.setAttribute('aria-pressed', enabled ? 'true' : 'false');
    }
    var visible = visibleCards();
    if (filterEmptyEl) {
      filterEmptyEl.hidden = !(enabled && visible.length === 0);
    }
    activeVisiblePos = 0;
    updatePageNavigationUI();
    layoutPages();
  }

  if (audioFilterBtn) {
    audioFilterBtn.addEventListener('click', function () {
      setAudioFilter(!document.body.classList.contains('filter-audio-only'));
    });
  }

  if (clearFilterBtn) {
    clearFilterBtn.addEventListener('click', function () {
      setAudioFilter(false);
    });
  }

  // Two-finger pinch zoom + single-finger double-tap zoom without breaking smooth 1-finger scroll
  var pinchStartDist = 0;
  var pinchStartZoom = 1.0;
  var pinchRaf = 0;
  var lastTapTime = 0;
  var lastTapX = 0;
  var lastTapY = 0;
  var tapStartX = 0;
  var tapStartY = 0;
  var tapMoved = false;

  function touchDistance(t1, t2) {
    var dx = t2.clientX - t1.clientX;
    var dy = t2.clientY - t1.clientY;
    return Math.sqrt(dx * dx + dy * dy);
  }

  function isInteractiveTarget(target) {
    if (!target || !target.closest) return false;
    return Boolean(target.closest('button, a, input, select, textarea, .study-tape, .page-audio-bar, .reader-header'));
  }

  if (mainEl && pageCards.length > 0) {
    mainEl.addEventListener(
      'touchstart',
      function (ev) {
        if (ev.touches && ev.touches.length === 2) {
          pinchStartDist = touchDistance(ev.touches[0], ev.touches[1]);
          pinchStartZoom = currentZoom;
          tapMoved = true;
          lastTapTime = 0;
        } else if (ev.touches && ev.touches.length === 1) {
          tapStartX = ev.touches[0].clientX;
          tapStartY = ev.touches[0].clientY;
          tapMoved = false;
        }
      },
      { passive: true },
    );
    mainEl.addEventListener(
      'touchmove',
      function (ev) {
        if (ev.touches && ev.touches.length === 1 && !tapMoved) {
          var mdx = ev.touches[0].clientX - tapStartX;
          var mdy = ev.touches[0].clientY - tapStartY;
          if (Math.sqrt(mdx * mdx + mdy * mdy) > 16) {
            tapMoved = true;
          }
          return;
        }
        if (!ev.touches || ev.touches.length !== 2 || pinchStartDist <= 0) return;
        ev.preventDefault();
        var dist = touchDistance(ev.touches[0], ev.touches[1]);
        var nextZoom = Math.min(
          maxZoom,
          Math.max(minZoom, Math.round((pinchStartZoom * (dist / pinchStartDist)) * 100) / 100),
        );
        if (Math.abs(nextZoom - currentZoom) >= 0.02) {
          currentZoom = nextZoom;
          if (!pinchRaf) {
            pinchRaf = window.requestAnimationFrame(function () {
              pinchRaf = 0;
              layoutPages();
              emitPageState();
            });
          }
        }
      },
      { passive: false },
    );
    mainEl.addEventListener(
      'touchend',
      function (ev) {
        if (ev.touches && ev.touches.length < 2) {
          pinchStartDist = 0;
        }
        if (
          ev.touches &&
          ev.touches.length === 0 &&
          ev.changedTouches &&
          ev.changedTouches.length === 1 &&
          !tapMoved &&
          !isInteractiveTarget(ev.target)
        ) {
          var t = ev.changedTouches[0];
          var now = Date.now();
          var dt = now - lastTapTime;
          var dx = t.clientX - lastTapX;
          var dy = t.clientY - lastTapY;
          if (lastTapTime > 0 && dt > 40 && dt < 280 && Math.sqrt(dx * dx + dy * dy) < 28) {
            lastTapTime = 0;
            currentZoom = currentZoom > 1.15 ? 1.0 : 1.65;
            layoutPages();
            emitPageState();
          } else {
            lastTapTime = now;
            lastTapX = t.clientX;
            lastTapY = t.clientY;
          }
        }
      },
      { passive: true },
    );
  }

  // Study Tape Peel-to-Peek
  document.addEventListener('click', function (ev) {
    var tapeBtn = ev.target && ev.target.closest ? ev.target.closest('.study-tape') : null;
    if (!tapeBtn) return;
    var peeled = tapeBtn.classList.toggle('peeled');
    tapeBtn.setAttribute('aria-pressed', peeled ? 'true' : 'false');
  });

  // Track active page on scroll using persistent visibility ratios across all cards
  if ('IntersectionObserver' in window && pageCards.length > 0) {
    var cardRatios = new Array(pageCards.length);
    for (var cr = 0; cr < cardRatios.length; cr++) cardRatios[cr] = 0;
    var observer = new IntersectionObserver(
      function (entries) {
        for (var i = 0; i < entries.length; i++) {
          var cardIdx = pageCards.indexOf(entries[i].target);
          if (cardIdx >= 0) {
            cardRatios[cardIdx] = entries[i].isIntersecting ? entries[i].intersectionRatio : 0;
          }
        }
        var visible = visibleCards();
        var bestPos = -1;
        var bestRatio = 0;
        for (var v = 0; v < visible.length; v++) {
          var origIdx = pageCards.indexOf(visible[v]);
          var r = origIdx >= 0 ? cardRatios[origIdx] : 0;
          if (r > bestRatio + 0.02) {
            bestRatio = r;
            bestPos = v;
          }
        }
        if (bestPos >= 0 && bestPos !== activeVisiblePos) {
          activeVisiblePos = bestPos;
          updatePageNavigationUI();
        }
      },
      { threshold: [0, 0.15, 0.35, 0.55, 0.75, 0.95] },
    );
    for (var j = 0; j < pageCards.length; j++) {
      observer.observe(pageCards[j]);
    }
  }

  // Global auto-pause guarantee for ALL <audio> tags (both NoteFlow bars & standalone <audio>)
  function pauseAllOtherAudio(exceptAudio) {
    var allAudios = document.querySelectorAll('audio');
    for (var i = 0; i < allAudios.length; i++) {
      if (allAudios[i] !== exceptAudio && !allAudios[i].paused) {
        allAudios[i].pause();
      }
    }
  }

  document.addEventListener(
    'play',
    function (ev) {
      if (ev.target && ev.target.tagName === 'AUDIO') {
        pauseAllOtherAudio(ev.target);
      }
    },
    true,
  );

  // Unified Audio Registry across all .page-audio-bar and standalone <audio> elements
  var manifestEl = document.getElementById('noteflow-audio-manifest');
  var audioManifest = {};
  if (manifestEl && manifestEl.textContent) {
    try {
      audioManifest = JSON.parse(manifestEl.textContent);
    } catch (_) {
      audioManifest = {};
    }
  }

  var globalClips = [];
  var activeGlobalClipIndex = 0;

  function findGlobalClipIndex(barApi, clipIdxInBar) {
    for (var i = 0; i < globalClips.length; i++) {
      if (globalClips[i].barApi === barApi && globalClips[i].clipIndexInPage === clipIdxInBar) {
        return i;
      }
    }
    return -1;
  }

  function emitAudioStateFor(globalIdx) {
    if (globalClips.length === 0) return;
    var safeIdx = globalIdx >= 0 && globalIdx < globalClips.length ? globalIdx : 0;
    var entry = globalClips[safeIdx];
    if (!entry || !entry.barApi) return;
    var snap = entry.barApi.getSnapshot(entry.clipIndexInPage);
    postToParent('noteflow-audio-state', {
      state: {
        globalClipIndex: safeIdx,
        clipId: entry.clipId,
        pageId: entry.pageId,
        pageIndex: entry.pageIndex,
        clipIndexInPage: entry.clipIndexInPage,
        totalClips: globalClips.length,
        title: entry.title,
        playing: snap.playing,
        ended: snap.ended,
        currentTimeSec: snap.currentTimeSec,
        durationSec: snap.durationSec,
        rate: snap.rate,
        available: entry.available,
        errorMessage: snap.errorMessage || '',
      },
    });
  }

  var audioBars = document.querySelectorAll('.page-audio-bar');
  for (var b = 0; b < audioBars.length; b++) {
    (function (bar) {
      var pageId = bar.getAttribute('data-page-id') || '';
      var card = bar.closest ? bar.closest('.page-card') : null;
      var barPageIndex = card
        ? parseInt(card.getAttribute('data-page-index') || '0', 10) || 0
        : 0;
      var clips = audioManifest[pageId] || [];
      var audioEl = bar.querySelector('.page-audio-el') || bar.querySelector('audio');
      var playBtn = bar.querySelector('.audio-play-btn');
      var iconPlay = bar.querySelector('.icon-play');
      var iconPause = bar.querySelector('.icon-pause');
      var scrubber = bar.querySelector('.audio-scrubber');
      var timeEl = bar.querySelector('.audio-time');
      var speedBtn = bar.querySelector('.audio-speed-btn');
      var titleEl = bar.querySelector('.audio-clip-title');
      var unavailableEl = bar.querySelector('.audio-unavailable-badge');
      var bookmarksWrap = bar.querySelector('.audio-bookmarks');
      var clipPills = bar.querySelectorAll('.audio-clip-pill');
      var activeIndex = parseInt(bar.getAttribute('data-active-clip') || '0', 10) || 0;
      var rateIndex = 0;
      var isScrubbing = false;
      var pendingSeekSec = null;
      var statusNoteEl = null;
      var lastErrorMsg = '';

      function clearStatusNote() {
        lastErrorMsg = '';
        if (statusNoteEl && statusNoteEl.parentNode) {
          statusNoteEl.parentNode.removeChild(statusNoteEl);
        }
        statusNoteEl = null;
      }

      function showStatusNote(msg) {
        lastErrorMsg = msg;
        if (!statusNoteEl) {
          statusNoteEl = document.createElement('div');
          statusNoteEl.className = 'audio-status-note';
          statusNoteEl.setAttribute('role', 'status');
          bar.appendChild(statusNoteEl);
        }
        statusNoteEl.textContent = msg;
      }

      function currentClip() {
        return clips[activeIndex] || null;
      }

      function currentClipUrl(clip) {
        if (!clip) return '';
        return clip.signedUrl || clip.dataUri || '';
      }

      function fallbackDurSec(clipOverride) {
        var clip = clipOverride || currentClip();
        var ms = clip && clip.durationMs ? clip.durationMs : 0;
        return Math.max(0, ms / 1000);
      }

      function effectiveDurationSec() {
        if (audioEl && isFinite(audioEl.duration) && audioEl.duration > 0) {
          return audioEl.duration;
        }
        return fallbackDurSec();
      }

      function applyRate() {
        var rate = PLAYBACK_RATES[rateIndex] || 1;
        if (speedBtn) {
          speedBtn.setAttribute('data-rate-index', String(rateIndex));
          speedBtn.textContent = PLAYBACK_RATE_LABELS[rateIndex] || '1x';
        }
        if (!audioEl) return;
        try {
          audioEl.defaultPlaybackRate = rate;
          audioEl.playbackRate = rate;
        } catch (_) {}
      }

      function syncPlayIcon(isPlaying) {
        if (iconPlay) iconPlay.hidden = isPlaying;
        if (iconPause) iconPause.hidden = !isPlaying;
        if (playBtn) {
          playBtn.setAttribute('aria-label', isPlaying ? 'Pause audio' : 'Play audio');
        }
      }

      function syncTimeDisplay(overrideCurrentSec) {
        var cur =
          typeof overrideCurrentSec === 'number'
            ? overrideCurrentSec
            : audioEl
              ? audioEl.currentTime
              : 0;
        var dur = effectiveDurationSec();
        if (scrubber && !isScrubbing) {
          scrubber.max = dur > 0 ? String(dur) : '1';
          scrubber.value = String(Math.min(cur, dur > 0 ? dur : 1));
        }
        if (timeEl) {
          timeEl.textContent = formatClockSec(cur) + ' / ' + formatClockSec(dur);
        }
      }

      function notifyIfActive() {
        var gIdx = findGlobalClipIndex(barApi, activeIndex);
        if (gIdx >= 0 && (gIdx === activeGlobalClipIndex || (audioEl && !audioEl.paused))) {
          activeGlobalClipIndex = gIdx;
          emitAudioStateFor(gIdx);
        }
      }

      function seekToSec(targetSec) {
        if (!audioEl || !isFinite(targetSec)) return;
        var dur = effectiveDurationSec();
        var clamped = dur > 0 ? Math.max(0, Math.min(dur, targetSec)) : Math.max(0, targetSec);
        if (audioEl.readyState >= 1) {
          try {
            audioEl.currentTime = clamped;
            pendingSeekSec = null;
          } catch (_) {
            pendingSeekSec = clamped;
          }
        } else {
          pendingSeekSec = clamped;
        }
        syncTimeDisplay(clamped);
        notifyIfActive();
      }

      function renderBookmarksForClip(clip) {
        if (!bookmarksWrap) return;
        while (bookmarksWrap.firstChild) {
          bookmarksWrap.removeChild(bookmarksWrap.firstChild);
        }
        var bms = clip && clip.bookmarks ? clip.bookmarks : [];
        bookmarksWrap.hidden = bms.length === 0;
        var disabled = !currentClipUrl(clip);
        for (var k = 0; k < bms.length; k++) {
          var bm = bms[k];
          var chip = document.createElement('button');
          chip.type = 'button';
          chip.className = 'audio-bookmark-chip';
          chip.setAttribute('data-ms', String(bm.timestampMs || 0));
          if (disabled) chip.disabled = true;

          var tSpan = document.createElement('span');
          tSpan.className = 'bm-time mono';
          tSpan.textContent = formatClockSec((bm.timestampMs || 0) / 1000);
          chip.appendChild(tSpan);

          var lSpan = document.createElement('span');
          lSpan.className = 'bm-label';
          var label =
            bm.label && String(bm.label).trim().length > 0
              ? String(bm.label).trim()
              : 'Page ' + ((bm.pageIndex || 0) + 1);
          lSpan.textContent = label;
          chip.appendChild(lSpan);

          bookmarksWrap.appendChild(chip);
        }
      }

      function selectClip(nextIdx, autoplay) {
        if (nextIdx < 0 || nextIdx >= clips.length) return;
        clearStatusNote();
        activeIndex = nextIdx;
        pendingSeekSec = null;
        isScrubbing = false;
        bar.setAttribute('data-active-clip', String(nextIdx));
        var clip = clips[nextIdx];
        var clipUrl = currentClipUrl(clip);
        if (audioEl) {
          pauseAllOtherAudio(audioEl);
          audioEl.pause();
          audioEl.removeAttribute('src');
          if (clipUrl) {
            audioEl.src = clipUrl;
          }
          audioEl.load();
          applyRate();
        }
        syncPlayIcon(false);
        if (titleEl) titleEl.textContent = clip.title || 'Audio Note';
        if (unavailableEl) unavailableEl.hidden = Boolean(clipUrl);
        var disabled = !clipUrl;
        if (playBtn) playBtn.disabled = disabled;
        if (scrubber) scrubber.disabled = disabled;
        for (var p = 0; p < clipPills.length; p++) {
          var isSel = p === nextIdx;
          clipPills[p].classList.toggle('active', isSel);
          clipPills[p].setAttribute('aria-selected', isSel ? 'true' : 'false');
        }
        renderBookmarksForClip(clip);
        syncTimeDisplay(0);
        var gIdx = findGlobalClipIndex(barApi, nextIdx);
        if (gIdx >= 0) {
          activeGlobalClipIndex = gIdx;
        }
        if (autoplay && clipUrl) {
          startPlayback();
        } else {
          emitAudioStateFor(activeGlobalClipIndex);
        }
      }

      function startPlayback() {
        if (!audioEl) return;
        var clip = currentClip();
        var clipUrl = currentClipUrl(clip) || audioEl.getAttribute('src') || '';
        if (!clipUrl) return;
        clearStatusNote();
        pauseAllOtherAudio(audioEl);
        var gIdx = findGlobalClipIndex(barApi, activeIndex);
        if (gIdx >= 0) activeGlobalClipIndex = gIdx;
        applyRate();
        var playPromise = audioEl.play();
        if (playPromise && typeof playPromise.then === 'function') {
          playPromise
            .then(function () {
              applyRate();
              emitAudioStateFor(activeGlobalClipIndex);
            })
            .catch(function (err) {
              if (err && err.name === 'AbortError') return;
              syncPlayIcon(false);
              showStatusNote('Playback failed. Tap play again or reopen notebook to refresh links.');
              emitAudioStateFor(activeGlobalClipIndex);
            });
        }
      }

      var barApi = {
        selectClip: selectClip,
        play: startPlayback,
        pause: function () {
          if (audioEl) audioEl.pause();
        },
        togglePlay: function () {
          if (!audioEl) return;
          if (audioEl.paused) {
            startPlayback();
          } else {
            audioEl.pause();
          }
        },
        seekToSec: seekToSec,
        skipSec: function (deltaSec) {
          var cur = audioEl ? audioEl.currentTime || 0 : 0;
          seekToSec(cur + deltaSec);
        },
        setRate: function (nextRate) {
          rateIndex = rateIndexForRate(nextRate);
          applyRate();
          emitAudioStateFor(activeGlobalClipIndex);
        },
        getSnapshot: function (clipIdx) {
          var isSame = clipIdx === activeIndex;
          var clipObj = clips[clipIdx] || currentClip();
          return {
            playing: Boolean(isSame && audioEl && !audioEl.paused && !audioEl.ended),
            ended: Boolean(isSame && audioEl && audioEl.ended),
            currentTimeSec: isSame && audioEl ? audioEl.currentTime || 0 : 0,
            durationSec: isSame ? effectiveDurationSec() : fallbackDurSec(clipObj),
            rate: PLAYBACK_RATES[rateIndex] || 1,
            errorMessage: isSame ? lastErrorMsg : '',
          };
        },
      };

      for (var c = 0; c < clips.length; c++) {
        var clipItem = clips[c];
        globalClips.push({
          globalIndex: globalClips.length,
          clipId: String(clipItem.id || clipItem.clipId || ('clip-' + globalClips.length)),
          pageId: pageId,
          pageIndex: barPageIndex,
          clipIndexInPage: c,
          title: clipItem.title || 'Voice Note ' + (c + 1),
          durationMs: Number(clipItem.durationMs) || 0,
          available: Boolean(currentClipUrl(clipItem)),
          barApi: barApi,
        });
      }

      if (playBtn && audioEl) {
        playBtn.addEventListener('click', function () {
          barApi.togglePlay();
        });
      }

      if (speedBtn && audioEl) {
        speedBtn.addEventListener('click', function () {
          rateIndex = (rateIndex + 1) % PLAYBACK_RATES.length;
          applyRate();
          notifyIfActive();
        });
      }

      if (scrubber && audioEl) {
        scrubber.addEventListener(
          'pointerdown',
          function () { isScrubbing = true; },
          { passive: true },
        );
        scrubber.addEventListener(
          'touchstart',
          function () { isScrubbing = true; },
          { passive: true },
        );
        scrubber.addEventListener('input', function () {
          var targetSec = parseFloat(scrubber.value || '0');
          if (isFinite(targetSec)) {
            syncTimeDisplay(targetSec);
            if (!isScrubbing || audioEl.paused) {
              seekToSec(targetSec);
            }
          }
        });
        function commitScrub() {
          if (!isScrubbing) return;
          isScrubbing = false;
          var targetSec = parseFloat(scrubber.value || '0');
          if (isFinite(targetSec)) {
            seekToSec(targetSec);
          }
        }
        scrubber.addEventListener('change', commitScrub);
        scrubber.addEventListener('pointerup', commitScrub);
        scrubber.addEventListener('touchend', commitScrub);
        scrubber.addEventListener('pointercancel', function () {
          isScrubbing = false;
        });
      }

      for (var p = 0; p < clipPills.length; p++) {
        (function (pill, idx) {
          pill.addEventListener('click', function () {
            selectClip(idx, false);
          });
        })(clipPills[p], p);
      }

      if (bookmarksWrap && audioEl) {
        bookmarksWrap.addEventListener('click', function (ev) {
          var chip = ev.target && ev.target.closest ? ev.target.closest('.audio-bookmark-chip') : null;
          if (!chip || chip.disabled) return;
          var clip = currentClip();
          if (!currentClipUrl(clip)) return;
          var ms = parseFloat(chip.getAttribute('data-ms') || '0');
          if (isFinite(ms)) {
            seekToSec(Math.max(0, ms / 1000));
            startPlayback();
          }
        });
      }

      if (audioEl) {
        audioEl.addEventListener('play', function () {
          pauseAllOtherAudio(audioEl);
          var gIdx = findGlobalClipIndex(barApi, activeIndex);
          if (gIdx >= 0) activeGlobalClipIndex = gIdx;
          applyRate();
          syncPlayIcon(true);
          emitAudioStateFor(activeGlobalClipIndex);
        });
        audioEl.addEventListener('pause', function () {
          syncPlayIcon(false);
          notifyIfActive();
        });
        audioEl.addEventListener('ended', function () {
          syncPlayIcon(false);
          notifyIfActive();
        });
        audioEl.addEventListener('timeupdate', function () {
          if (!isScrubbing) {
            syncTimeDisplay();
            notifyIfActive();
          }
        });
        audioEl.addEventListener('loadedmetadata', function () {
          applyRate();
          if (pendingSeekSec !== null) {
            var s = pendingSeekSec;
            pendingSeekSec = null;
            seekToSec(s);
          }
          syncTimeDisplay();
          notifyIfActive();
        });
        audioEl.addEventListener('ratechange', function () {
          var idx = rateIndexForRate(audioEl.playbackRate);
          if (idx !== rateIndex) {
            rateIndex = idx;
            if (speedBtn) {
              speedBtn.setAttribute('data-rate-index', String(rateIndex));
              speedBtn.textContent = PLAYBACK_RATE_LABELS[rateIndex] || '1x';
            }
          }
          notifyIfActive();
        });
        audioEl.addEventListener('canplay', applyRate);
        audioEl.addEventListener('error', function () {
          syncPlayIcon(false);
          if (audioEl.getAttribute('src')) {
            showStatusNote('Unable to stream audio. Signed URL may have expired.');
            notifyIfActive();
          }
        });
      }
    })(audioBars[b]);
  }

  // Register any standalone <audio> elements outside .page-audio-bar
  var allAudioEls = document.querySelectorAll('audio');
  for (var sa = 0; sa < allAudioEls.length; sa++) {
    (function (audioEl) {
      if (audioEl.closest && audioEl.closest('.page-audio-bar')) return;
      var card = audioEl.closest ? audioEl.closest('.page-card') : null;
      var pageId = card ? (card.getAttribute('data-page-id') || '') : '';
      var pageIndex = card ? parseInt(card.getAttribute('data-page-index') || '0', 10) || 0 : 0;
      var clipId = audioEl.getAttribute('data-noteflow-audio-id') || ('standalone-' + globalClips.length);
      var title = audioEl.getAttribute('title') || audioEl.getAttribute('aria-label') || 'Voice Note';
      var rateIndex = 0;
      var standaloneApi = {
        selectClip: function (_idx, autoplay) {
          var gIdx = findGlobalClipIndex(standaloneApi, 0);
          if (gIdx >= 0) activeGlobalClipIndex = gIdx;
          if (autoplay) standaloneApi.play();
          else emitAudioStateFor(activeGlobalClipIndex);
        },
        play: function () {
          if (!audioEl.getAttribute('src')) return;
          pauseAllOtherAudio(audioEl);
          audioEl.playbackRate = PLAYBACK_RATES[rateIndex] || 1;
          var p = audioEl.play();
          if (p && typeof p.catch === 'function') p.catch(function () {});
        },
        pause: function () {
          audioEl.pause();
        },
        togglePlay: function () {
          if (audioEl.paused) standaloneApi.play();
          else audioEl.pause();
        },
        seekToSec: function (t) {
          if (isFinite(t)) {
            audioEl.currentTime = Math.max(0, t);
            emitAudioStateFor(activeGlobalClipIndex);
          }
        },
        skipSec: function (d) {
          standaloneApi.seekToSec((audioEl.currentTime || 0) + d);
        },
        setRate: function (r) {
          rateIndex = rateIndexForRate(r);
          audioEl.playbackRate = PLAYBACK_RATES[rateIndex] || 1;
          emitAudioStateFor(activeGlobalClipIndex);
        },
        getSnapshot: function () {
          var dur = isFinite(audioEl.duration) && audioEl.duration > 0 ? audioEl.duration : 0;
          return {
            playing: !audioEl.paused && !audioEl.ended,
            ended: Boolean(audioEl.ended),
            currentTimeSec: audioEl.currentTime || 0,
            durationSec: dur,
            rate: PLAYBACK_RATES[rateIndex] || 1,
            errorMessage: '',
          };
        },
      };
      globalClips.push({
        globalIndex: globalClips.length,
        clipId: clipId,
        pageId: pageId,
        pageIndex: pageIndex,
        clipIndexInPage: 0,
        title: title,
        durationMs: 0,
        available: Boolean(audioEl.getAttribute('src')),
        barApi: standaloneApi,
      });
      audioEl.addEventListener('play', function () {
        pauseAllOtherAudio(audioEl);
        var gIdx = findGlobalClipIndex(standaloneApi, 0);
        if (gIdx >= 0) activeGlobalClipIndex = gIdx;
        emitAudioStateFor(activeGlobalClipIndex);
      });
      audioEl.addEventListener('pause', function () { emitAudioStateFor(activeGlobalClipIndex); });
      audioEl.addEventListener('ended', function () { emitAudioStateFor(activeGlobalClipIndex); });
      audioEl.addEventListener('timeupdate', function () { emitAudioStateFor(activeGlobalClipIndex); });
    })(allAudioEls[sa]);
  }

  root.setAttribute('data-nf-has-audio', globalClips.length > 0 ? 'true' : 'false');

  // Scroll & Tap activity notifications to parent for subtle pill dimming
  var scrollNotifyTimer = null;
  function handleScrollActivity() {
    if (!isFullscreen) return;
    if (scrollNotifyTimer) return;
    scrollNotifyTimer = window.setTimeout(function () {
      scrollNotifyTimer = null;
      postToParent('noteflow-reader-scroll', {
        pageIndex: getCurrentPageIndex(),
        totalPages: visibleCards().length,
      });
    }, 100);
  }
  window.addEventListener('scroll', handleScrollActivity, { passive: true });
  document.addEventListener('scroll', handleScrollActivity, { passive: true, capture: true });

  var lastTapNotifyMs = 0;
  function handleTapActivity() {
    if (!isFullscreen) return;
    var now = Date.now();
    if (now - lastTapNotifyMs < 250) return;
    lastTapNotifyMs = now;
    postToParent('noteflow-reader-activity', {});
  }
  document.addEventListener('pointerdown', handleTapActivity, { passive: true });
  document.addEventListener('touchstart', handleTapActivity, { passive: true });

  window.addEventListener('keydown', function (ev) {
    if (ev && ev.key === 'Escape') {
      postToParent('noteflow-reader-escape', {});
    }
  });

  // Listen ONLY to validated postMessage commands from parent shell
  window.addEventListener('message', function (ev) {
    var msg = parseParentMessage(ev, {
      expectedSource: window.parent,
      expectedToken: bridgeChannelToken,
    });
    if (!msg) return;

    if (msg.type === 'noteflow-set-theme') {
      applyTheme(msg.theme);
    } else if (msg.type === 'noteflow-set-fullscreen') {
      setFullscreenMode(msg.fullscreen);
    } else if (msg.type === 'noteflow-jump-page') {
      jumpToPageIndex(msg.pageIndex);
    } else if (msg.type === 'noteflow-zoom') {
      stepZoom(msg.action);
    } else if (msg.type === 'noteflow-page-step') {
      var visible = visibleCards();
      var nextPos = activeVisiblePos + msg.delta;
      if (nextPos >= 0 && nextPos < visible.length) {
        jumpToCard(visible[nextPos]);
      }
    } else if (msg.type === 'noteflow-audio-cmd') {
      if (globalClips.length === 0) return;
      if (msg.command === 'select-clip') {
        var targetEntry = globalClips[msg.globalClipIndex];
        if (!targetEntry) return;
        pauseAllOtherAudio(null);
        activeGlobalClipIndex = targetEntry.globalIndex;
        targetEntry.barApi.selectClip(targetEntry.clipIndexInPage, msg.autoplay);
        if (msg.jumpToPage) {
          jumpToPageIndex(targetEntry.pageIndex);
        }
        return;
      }
      var activeEntry = globalClips[activeGlobalClipIndex] || globalClips[0];
      if (!activeEntry) return;
      if (msg.command === 'toggle-play') activeEntry.barApi.togglePlay();
      else if (msg.command === 'play') activeEntry.barApi.play();
      else if (msg.command === 'pause') activeEntry.barApi.pause();
      else if (msg.command === 'seek') activeEntry.barApi.seekToSec(msg.timeSec);
      else if (msg.command === 'skip') activeEntry.barApi.skipSec(msg.deltaSec);
      else if (msg.command === 'set-rate') activeEntry.barApi.setRate(msg.rate);
    }
  });

  applyTheme(root.getAttribute('data-theme') || 'light');
  setFullscreenMode(isFullscreen);
  window.addEventListener('resize', layoutPages);
  updatePageNavigationUI();

  var clipMetas = globalClips.map(function (c) {
    return {
      globalIndex: c.globalIndex,
      clipId: c.clipId,
      pageId: c.pageId,
      pageIndex: c.pageIndex,
      clipIndexInPage: c.clipIndexInPage,
      title: c.title,
      durationMs: c.durationMs,
      available: c.available,
    };
  });
  var initialActive = null;
  if (globalClips.length > 0) {
    var first = globalClips[0];
    var snap = first.barApi.getSnapshot(first.clipIndexInPage);
    initialActive = {
      globalClipIndex: 0,
      clipId: first.clipId,
      pageId: first.pageId,
      pageIndex: first.pageIndex,
      clipIndexInPage: first.clipIndexInPage,
      totalClips: globalClips.length,
      title: first.title,
      playing: snap.playing,
      ended: snap.ended,
      currentTimeSec: snap.currentTimeSec,
      durationSec: snap.durationSec,
      rate: snap.rate,
      available: first.available,
      errorMessage: '',
    };
  }
  postToParent('noteflow-bridge-ready', {
    pageCount: visibleCards().length,
    currentPageIndex: getCurrentPageIndex(),
    hasAudio: globalClips.length > 0,
    clips: clipMetas,
    activeAudio: initialActive,
  });
})();
