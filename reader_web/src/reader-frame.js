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

  function updatePageNavigationUI() {
    var visible = visibleCards();
    if (visible.length === 0) {
      if (pageStatus) pageStatus.textContent = 'Page 0 of 0';
      if (prevBtn) prevBtn.disabled = true;
      if (nextBtn) nextBtn.disabled = true;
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
  }

  function layoutPages() {
    if (!mainEl) return;
    var stages = document.querySelectorAll('.page-stage');
    var horizontalReserve = window.innerWidth <= 640 ? 42 : 72;
    var avail = Math.max(240, mainEl.clientWidth - horizontalReserve);
    for (var i = 0; i < stages.length; i++) {
      var stage = stages[i];
      var baseW = parseFloat(stage.getAttribute('data-base-w') || '595');
      var baseH = parseFloat(stage.getAttribute('data-base-h') || '842');
      var maxCardW = Math.min(avail, 880);
      var fitScale = Math.min(maxCardW / baseW, 1.28);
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

  if (jumpSelect) {
    jumpSelect.addEventListener('change', function () {
      var target = document.getElementById('page-' + jumpSelect.value);
      if (target) {
        if (
          document.body.classList.contains('filter-audio-only') &&
          target.getAttribute('data-has-audio') !== 'true'
        ) {
          setAudioFilter(false);
        }
        jumpToCard(target);
      }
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

  if (zoomOutBtn) {
    zoomOutBtn.addEventListener('click', function () {
      currentZoom = Math.max(minZoom, Math.round((currentZoom - zoomStep) * 100) / 100);
      layoutPages();
    });
  }

  if (zoomInBtn) {
    zoomInBtn.addEventListener('click', function () {
      currentZoom = Math.min(maxZoom, Math.round((currentZoom + zoomStep) * 100) / 100);
      layoutPages();
    });
  }

  if (zoomResetBtn) {
    zoomResetBtn.addEventListener('click', function () {
      currentZoom = 1.0;
      layoutPages();
    });
  }

  if (themeBtn) {
    themeBtn.addEventListener('click', function () {
      var next = root.getAttribute('data-theme') === 'dark' ? 'light' : 'dark';
      applyTheme(next);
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

  // Two-finger pinch zoom inside page container without breaking 1-finger scroll
  var pinchStartDist = 0;
  var pinchStartZoom = 1.0;
  var pinchRaf = 0;
  function touchDistance(t1, t2) {
    var dx = t2.clientX - t1.clientX;
    var dy = t2.clientY - t1.clientY;
    return Math.sqrt(dx * dx + dy * dy);
  }
  if (mainEl && pageCards.length > 0) {
    mainEl.addEventListener(
      'touchstart',
      function (ev) {
        if (ev.touches && ev.touches.length === 2) {
          pinchStartDist = touchDistance(ev.touches[0], ev.touches[1]);
          pinchStartZoom = currentZoom;
        }
      },
      { passive: true },
    );
    mainEl.addEventListener(
      'touchmove',
      function (ev) {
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
            });
          }
        }
      },
      { passive: false },
    );
    mainEl.addEventListener(
      'touchend',
      function (ev) {
        if (!ev.touches || ev.touches.length < 2) {
          pinchStartDist = 0;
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

  // Track active page on scroll
  if ('IntersectionObserver' in window && pageCards.length > 0) {
    var observer = new IntersectionObserver(
      function (entries) {
        var bestEntry = null;
        for (var i = 0; i < entries.length; i++) {
          if (entries[i].isIntersecting) {
            if (!bestEntry || entries[i].intersectionRatio > bestEntry.intersectionRatio) {
              bestEntry = entries[i];
            }
          }
        }
        if (bestEntry) {
          var visible = visibleCards();
          var pos = visible.indexOf(bestEntry.target);
          if (pos >= 0 && pos !== activeVisiblePos) {
            activeVisiblePos = pos;
            updatePageNavigationUI();
          }
        }
      },
      { threshold: [0.15, 0.45, 0.75] },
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

  // Mobile-hardened Audio Transport for NoteFlow .page-audio-bar
  var RATES = [1, 1.25, 1.5, 2];
  var RATE_LABELS = ['1x', '1.25x', '1.5x', '2x'];
  var manifestEl = document.getElementById('noteflow-audio-manifest');
  var audioManifest = {};
  if (manifestEl && manifestEl.textContent) {
    try {
      audioManifest = JSON.parse(manifestEl.textContent);
    } catch (_) {
      audioManifest = {};
    }
  }

  function formatSec(sec) {
    if (!isFinite(sec) || sec < 0) sec = 0;
    var total = Math.floor(sec);
    var hours = Math.floor(total / 3600);
    var mins = Math.floor((total % 3600) / 60);
    var secs = total % 60;
    var mm = mins < 10 ? '0' + mins : '' + mins;
    var ss = secs < 10 ? '0' + secs : '' + secs;
    return hours > 0 ? hours + ':' + mm + ':' + ss : mm + ':' + ss;
  }

  var audioBars = document.querySelectorAll('.page-audio-bar');
  for (var b = 0; b < audioBars.length; b++) {
    (function (bar) {
      var pageId = bar.getAttribute('data-page-id') || '';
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

      function clearStatusNote() {
        if (statusNoteEl && statusNoteEl.parentNode) {
          statusNoteEl.parentNode.removeChild(statusNoteEl);
        }
        statusNoteEl = null;
      }

      function showStatusNote(msg) {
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

      function fallbackDurSec() {
        var clip = currentClip();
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
        if (!audioEl) return;
        var rate = RATES[rateIndex];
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
          timeEl.textContent = formatSec(cur) + ' / ' + formatSec(dur);
        }
      }

      function seekToSec(targetSec) {
        if (!audioEl || !isFinite(targetSec)) return;
        var clamped = Math.max(0, targetSec);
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
          tSpan.textContent = formatSec((bm.timestampMs || 0) / 1000);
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

      function selectClip(nextIdx) {
        if (nextIdx < 0 || nextIdx >= clips.length) return;
        clearStatusNote();
        activeIndex = nextIdx;
        pendingSeekSec = null;
        isScrubbing = false;
        bar.setAttribute('data-active-clip', String(nextIdx));
        var clip = clips[nextIdx];
        var clipUrl = currentClipUrl(clip);
        if (audioEl) {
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
      }

      function startPlayback() {
        if (!audioEl) return;
        clearStatusNote();
        pauseAllOtherAudio(audioEl);
        applyRate();
        var playPromise = audioEl.play();
        if (playPromise && typeof playPromise.then === 'function') {
          playPromise
            .then(function () {
              applyRate();
            })
            .catch(function (err) {
              if (err && err.name === 'AbortError') return;
              syncPlayIcon(false);
              showStatusNote('Playback failed. Tap play again or reopen notebook to refresh links.');
            });
        }
      }

      if (playBtn && audioEl) {
        playBtn.addEventListener('click', function () {
          var clip = currentClip();
          var clipUrl = currentClipUrl(clip) || audioEl.getAttribute('src') || '';
          if (!clipUrl) return;
          if (audioEl.paused) {
            startPlayback();
          } else {
            audioEl.pause();
          }
        });
      }

      if (speedBtn && audioEl) {
        speedBtn.addEventListener('click', function () {
          rateIndex = (rateIndex + 1) % RATES.length;
          applyRate();
          speedBtn.setAttribute('data-rate-index', String(rateIndex));
          speedBtn.textContent = RATE_LABELS[rateIndex];
        });
      }

      if (scrubber && audioEl) {
        scrubber.addEventListener(
          'pointerdown',
          function () {
            isScrubbing = true;
          },
          { passive: true },
        );
        scrubber.addEventListener(
          'touchstart',
          function () {
            isScrubbing = true;
          },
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
            selectClip(idx);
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
          applyRate();
          syncPlayIcon(true);
        });
        audioEl.addEventListener('pause', function () {
          syncPlayIcon(false);
        });
        audioEl.addEventListener('ended', function () {
          syncPlayIcon(false);
        });
        audioEl.addEventListener('timeupdate', function () {
          if (!isScrubbing) syncTimeDisplay();
        });
        audioEl.addEventListener('loadedmetadata', function () {
          applyRate();
          if (pendingSeekSec !== null) {
            var s = pendingSeekSec;
            pendingSeekSec = null;
            seekToSec(s);
          }
          syncTimeDisplay();
        });
        audioEl.addEventListener('canplay', applyRate);
        audioEl.addEventListener('error', function () {
          syncPlayIcon(false);
          if (audioEl.getAttribute('src')) {
            showStatusNote('Unable to stream audio. Signed URL may have expired.');
          }
        });
      }
    })(audioBars[b]);
  }

  // Listen to safe postMessage commands from parent shell (theme sync & page jump)
  window.addEventListener('message', function (ev) {
    var msg = ev && ev.data;
    if (!msg || typeof msg !== 'object') return;
    if (msg.type === 'noteflow-set-theme') {
      applyTheme(msg.theme);
    } else if (msg.type === 'noteflow-jump-page') {
      var target = document.getElementById('page-' + String(msg.pageIndex));
      if (!target) {
        target = document.querySelector('.page-card[data-page-index="' + String(msg.pageIndex) + '"]');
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
  });

  applyTheme(root.getAttribute('data-theme') || 'light');
  window.addEventListener('resize', layoutPages);
  layoutPages();
  updatePageNavigationUI();
})();
