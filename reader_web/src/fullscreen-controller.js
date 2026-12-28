function safeCatchPromise(maybePromise) {
  if (maybePromise && typeof maybePromise.catch === 'function') {
    maybePromise.catch(() => {});
  }
}

export function getNativeFullscreenElement(doc) {
  if (!doc) return null;
  return doc.fullscreenElement || doc.webkitFullscreenElement || null;
}

export function requestElementFullscreenSync(container) {
  if (!container) return false;
  const fn = container.requestFullscreen || container.webkitRequestFullscreen;
  if (typeof fn !== 'function') return false;
  try {
    safeCatchPromise(fn.call(container));
    return true;
  } catch {
    return false;
  }
}

export function exitDocumentFullscreenSync(doc) {
  if (!doc || !getNativeFullscreenElement(doc)) return false;
  const fn = doc.exitFullscreen || doc.webkitExitFullscreen;
  if (typeof fn !== 'function') return false;
  try {
    safeCatchPromise(fn.call(doc));
    return true;
  } catch {
    return false;
  }
}

export function createFullscreenController({
  container,
  doc = globalThis.document,
  win = globalThis.window,
  fullscreenClass = 'is-fullscreen',
  rootActiveClass = 'reader-fullscreen-active',
  onChange = () => {},
} = {}) {
  let isFullscreen = false;
  let nativeSessionActive = false;

  function applyCssState(active) {
    if (container && container.classList) {
      container.classList.toggle(fullscreenClass, active);
    }
    if (doc && doc.documentElement && doc.documentElement.classList) {
      doc.documentElement.classList.toggle(rootActiveClass, active);
    }
  }

  function setFullscreenState(active) {
    const changed = isFullscreen !== active;
    isFullscreen = active;
    applyCssState(active);
    if (changed) {
      onChange(active);
    }
  }

  function enter() {
    // Synchronous: invoke native Fullscreen API (where supported) AND CSS fullscreen immediately
    // with zero await before requestFullscreen so user-activation gesture is preserved.
    requestElementFullscreenSync(container);
    setFullscreenState(true);
  }

  function exit() {
    nativeSessionActive = false;
    exitDocumentFullscreenSync(doc);
    setFullscreenState(false);
  }

  function toggle() {
    if (isFullscreen) {
      exit();
    } else {
      enter();
    }
    return isFullscreen;
  }

  function handleFullscreenChange() {
    const fsEl = getNativeFullscreenElement(doc);
    if (fsEl) {
      nativeSessionActive = fsEl === container;
      if (fsEl === container && !isFullscreen) {
        setFullscreenState(true);
      }
    } else if (nativeSessionActive) {
      nativeSessionActive = false;
      setFullscreenState(false);
    }
  }

  function handleKeyDown(ev) {
    if (!isFullscreen) return;
    if (ev && ev.key === 'Escape') {
      exit();
    }
  }

  if (doc && typeof doc.addEventListener === 'function') {
    doc.addEventListener('fullscreenchange', handleFullscreenChange);
    doc.addEventListener('webkitfullscreenchange', handleFullscreenChange);
  }
  if (win && typeof win.addEventListener === 'function') {
    win.addEventListener('keydown', handleKeyDown);
  }

  function destroy() {
    if (doc && typeof doc.removeEventListener === 'function') {
      doc.removeEventListener('fullscreenchange', handleFullscreenChange);
      doc.removeEventListener('webkitfullscreenchange', handleFullscreenChange);
    }
    if (win && typeof win.removeEventListener === 'function') {
      win.removeEventListener('keydown', handleKeyDown);
    }
  }

  return {
    enter,
    exit,
    toggle,
    isActive: () => isFullscreen,
    destroy,
  };
}
