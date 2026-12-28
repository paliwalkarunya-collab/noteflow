import assert from 'node:assert/strict';
import test from 'node:test';
import { createFullscreenController } from '../src/fullscreen-controller.js';
import {
  BRIDGE_PROTOCOL_VERSION,
  buildBridgeMessage,
  createAudioPillUiState,
  formatClockSec,
  formatCompactPillLabel,
  generateChannelToken,
  parseIframeMessage,
  parseParentMessage,
} from '../src/reader-bridge.js';

function createMockElement() {
  const classes = new Set();
  return {
    classList: {
      add: (c) => classes.add(c),
      remove: (c) => classes.delete(c),
      toggle: (c, force) => {
        if (force === undefined) {
          if (classes.has(c)) {
            classes.delete(c);
            return false;
          }
          classes.add(c);
          return true;
        }
        if (force) classes.add(c);
        else classes.delete(c);
        return Boolean(force);
      },
      contains: (c) => classes.has(c),
    },
  };
}

function createMockEnv() {
  const docListeners = new Map();
  const winListeners = new Map();
  const rootEl = createMockElement();
  const doc = {
    documentElement: rootEl,
    fullscreenElement: null,
    webkitFullscreenElement: null,
    addEventListener(type, fn) {
      if (!docListeners.has(type)) docListeners.set(type, new Set());
      docListeners.get(type).add(fn);
    },
    removeEventListener(type, fn) {
      docListeners.get(type)?.delete(fn);
    },
    dispatch(type) {
      for (const fn of docListeners.get(type) || []) fn();
    },
  };
  const win = {
    addEventListener(type, fn) {
      if (!winListeners.has(type)) winListeners.set(type, new Set());
      winListeners.get(type).add(fn);
    },
    removeEventListener(type, fn) {
      winListeners.get(type)?.delete(fn);
    },
    dispatch(type, ev) {
      for (const fn of winListeners.get(type) || []) fn(ev);
    },
  };
  return { doc, win, rootEl };
}

test('fullscreen controller calls requestFullscreen synchronously before returning and toggles CSS class', async () => {
  const { doc, win, rootEl } = createMockEnv();
  const container = createMockElement();
  let syncCalls = 0;
  let exitCalls = 0;
  container.requestFullscreen = () => {
    syncCalls += 1;
    // Simulate rejected native fullscreen promise (should not throw unhandled rejection)
    return Promise.reject(new Error('Not allowed'));
  };
  doc.exitFullscreen = () => {
    exitCalls += 1;
    doc.fullscreenElement = null;
    return Promise.resolve();
  };

  const events = [];
  const ctrl = createFullscreenController({
    container,
    doc,
    win,
    onChange: (active) => events.push(active),
  });

  ctrl.toggle();
  // Synchronous check immediately after toggle() with zero await
  assert.equal(syncCalls, 1);
  assert.equal(ctrl.isActive(), true);
  assert.equal(container.classList.contains('is-fullscreen'), true);
  assert.equal(rootEl.classList.contains('reader-fullscreen-active'), true);
  assert.deepEqual(events, [true]);

  // Allow rejected promise microtask to settle safely
  await Promise.resolve();
  assert.equal(ctrl.isActive(), true);

  // Escape exits fullscreen cleanly
  win.dispatch('keydown', { key: 'Escape' });
  assert.equal(ctrl.isActive(), false);
  assert.equal(container.classList.contains('is-fullscreen'), false);
  assert.deepEqual(events, [true, false]);
  assert.equal(exitCalls, 0);

  ctrl.destroy();
});

test('fullscreen controller supports webkitRequestFullscreen and syncs fullscreenchange exit', () => {
  const { doc, win } = createMockEnv();
  const container = createMockElement();
  let webkitCalls = 0;
  let webkitExitCalls = 0;

  container.webkitRequestFullscreen = () => {
    webkitCalls += 1;
    // Safari returns undefined instead of a Promise
    doc.webkitFullscreenElement = container;
    doc.dispatch('webkitfullscreenchange');
  };
  doc.webkitExitFullscreen = () => {
    webkitExitCalls += 1;
    doc.webkitFullscreenElement = null;
    doc.dispatch('webkitfullscreenchange');
  };

  const ctrl = createFullscreenController({ container, doc, win });
  ctrl.enter();
  assert.equal(webkitCalls, 1);
  assert.equal(ctrl.isActive(), true);

  // Browser native exit (e.g. OS Escape) fires webkitfullscreenchange with null element
  doc.webkitFullscreenElement = null;
  doc.dispatch('webkitfullscreenchange');
  assert.equal(ctrl.isActive(), false);
  assert.equal(container.classList.contains('is-fullscreen'), false);

  // Re-enter and exit via controller
  ctrl.enter();
  assert.equal(ctrl.isActive(), true);
  ctrl.exit();
  assert.equal(webkitExitCalls, 1);
  assert.equal(ctrl.isActive(), false);

  ctrl.destroy();
});

test('fullscreen controller works cleanly in CSS-only mode (iPhone Safari without native Fullscreen API)', () => {
  const { doc, win } = createMockEnv();
  const container = createMockElement();
  const ctrl = createFullscreenController({ container, doc, win });

  ctrl.toggle();
  assert.equal(ctrl.isActive(), true);
  assert.equal(container.classList.contains('is-fullscreen'), true);

  // Unrelated fullscreenchange when no native session was active does not break CSS fullscreen
  doc.dispatch('fullscreenchange');
  assert.equal(ctrl.isActive(), true);

  ctrl.toggle();
  assert.equal(ctrl.isActive(), false);
  assert.equal(container.classList.contains('is-fullscreen'), false);
  ctrl.destroy();
});

test('postMessage bridge validates channelToken, source, origin, and schema strictly', () => {
  const tokenA = generateChannelToken();
  const tokenB = generateChannelToken();
  assert.equal(tokenA.length >= 32, true);
  assert.notEqual(tokenA, tokenB);

  const iframeWin = { id: 'iframe' };
  const otherWin = { id: 'other' };

  const validAudioMsg = buildBridgeMessage(tokenA, 'noteflow-audio-state', {
    state: {
      globalClipIndex: 0,
      clipId: 'c1',
      pageId: 'p1',
      pageIndex: 3,
      clipIndexInPage: 0,
      totalClips: 2,
      title: 'Lecture Clip',
      playing: true,
      ended: false,
      currentTimeSec: 12.5,
      durationSec: 65,
      rate: 1.5,
      available: true,
    },
  });

  const accepted = parseIframeMessage(
    { source: iframeWin, origin: 'null', data: validAudioMsg },
    { expectedSource: iframeWin, expectedOrigin: 'null', expectedToken: tokenA },
  );
  assert.equal(accepted?.type, 'noteflow-audio-state');
  assert.equal(accepted?.state.pageIndex, 3);
  assert.equal(accepted?.state.rate, 1.5);

  // Reject wrong source, wrong origin, wrong token, missing version, malformed schema
  assert.equal(
    parseIframeMessage(
      { source: otherWin, origin: 'null', data: validAudioMsg },
      { expectedSource: iframeWin, expectedOrigin: 'null', expectedToken: tokenA },
    ),
    null,
  );
  assert.equal(
    parseIframeMessage(
      { source: iframeWin, origin: 'https://evil.example', data: validAudioMsg },
      { expectedSource: iframeWin, expectedOrigin: 'null', expectedToken: tokenA },
    ),
    null,
  );
  assert.equal(
    parseIframeMessage(
      { source: iframeWin, origin: 'null', data: { ...validAudioMsg, channelToken: tokenB } },
      { expectedSource: iframeWin, expectedOrigin: 'null', expectedToken: tokenA },
    ),
    null,
  );
  assert.equal(
    parseIframeMessage(
      { source: iframeWin, origin: 'null', data: { ...validAudioMsg, v: 99 } },
      { expectedSource: iframeWin, expectedOrigin: 'null', expectedToken: tokenA },
    ),
    null,
  );
  assert.equal(
    parseIframeMessage(
      {
        source: iframeWin,
        origin: 'null',
        data: {
          ...validAudioMsg,
          state: { ...validAudioMsg.state, rate: 99 },
        },
      },
      { expectedSource: iframeWin, expectedOrigin: 'null', expectedToken: tokenA },
    ),
    null,
  );
  assert.equal(
    parseIframeMessage(
      {
        source: iframeWin,
        origin: 'null',
        data: { v: BRIDGE_PROTOCOL_VERSION, channelToken: tokenA, type: 'noteflow-unknown' },
      },
      { expectedSource: iframeWin, expectedOrigin: 'null', expectedToken: tokenA },
    ),
    null,
  );

  // Parent -> Iframe command validation
  const parentWin = { id: 'parent' };
  const validSeek = buildBridgeMessage(tokenA, 'noteflow-audio-cmd', {
    command: 'seek',
    timeSec: 42.5,
  });
  assert.deepEqual(
    parseParentMessage(
      { source: parentWin, data: validSeek },
      { expectedSource: parentWin, expectedToken: tokenA },
    ),
    { type: 'noteflow-audio-cmd', command: 'seek', timeSec: 42.5 },
  );

  assert.equal(
    parseParentMessage(
      { source: parentWin, data: { v: 1, channelToken: tokenA, type: 'noteflow-audio-cmd', command: 'seek', timeSec: -5 } },
      { expectedSource: parentWin, expectedToken: tokenA },
    ),
    null,
  );
  assert.equal(
    parseParentMessage(
      { source: parentWin, data: { v: 1, channelToken: tokenA, type: 'noteflow-set-fullscreen', fullscreen: 'yes' } },
      { expectedSource: parentWin, expectedToken: tokenA },
    ),
    null,
  );
  assert.equal(
    parseParentMessage(
      { source: otherWin, data: validSeek },
      { expectedSource: parentWin, expectedToken: tokenA },
    ),
    null,
  );
});

test('audio pill UI state handles speed cycling, expand/collapse/tuck, and compact label formatting', () => {
  assert.equal(
    formatCompactPillLabel({ pageIndex: 3, globalClipIndex: 0, totalClips: 2 }),
    'P.4 \u00b7 1/2',
  );
  assert.equal(formatClockSec(0), '00:00');
  assert.equal(formatClockSec(125), '02:05');

  const ui = createAudioPillUiState();
  assert.equal(ui.getMode(), 'pill');
  assert.equal(ui.getRateLabel(), '1x');

  assert.equal(ui.cycleSpeed().label, '1.25x');
  assert.equal(ui.cycleSpeed().label, '1.5x');
  assert.equal(ui.cycleSpeed().label, '2x');
  assert.equal(ui.cycleSpeed().label, '1x');

  ui.setHasClips(true);
  assert.equal(ui.expand(), 'sheet');
  assert.equal(ui.collapseToPill(), 'pill');
  assert.equal(ui.tuckToSpeaker(), 'tucked');
  assert.equal(ui.restoreFromSpeaker(), 'pill');
});
