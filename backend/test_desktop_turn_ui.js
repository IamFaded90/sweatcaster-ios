"use strict";
const {test} = require("node:test");
const assert = require("node:assert/strict");
global.window = global;
require("./sweatcaster/desktop_assets/desktop_turn.js");

function call(overrides = {}) {
  const results = [];
  const hooks = {speaking: () => false, canInterrupt: () => true, interrupt() {}, listening() {},
    update: () => false, classify: async () => ({available: true, complete: true}),
    finished: send => { results.push(send); turn.stop(); }, ...overrides};
  const turn = FadedCallTurn.detector(hooks);
  return {results, turn, feed(samples, amplitude) {
    for (let i = 0; i < samples; i++) turn.feed(new Int16Array(640).fill(amplitude));
  }};
}

test("a resumed speaker is not cut off by an earlier acoustic decision", async () => {
  let answer;
  const c = call({classify: () => new Promise(resolve => { answer = resolve; })});
  c.feed(10, 3000); c.feed(12, 0); c.feed(2, 3000);
  answer({available: true, complete: true});
  await Promise.resolve();
  assert.deepEqual(c.results, []);
  c.feed(12, 0); answer({available: true, complete: true});
  await Promise.resolve();
  assert.deepEqual(c.results, []);
  c.feed(13, 0);
  assert.deepEqual(c.results, [true]);
});

test("unfinished thought gets more time, missing model uses the pause fallback", async () => {
  for (const [available, limit] of [[true, 65], [false, 39]]) {
    const c = call({classify: async () => ({available, complete: false})});
    c.feed(3, 3000); c.feed(12, 0);
    await Promise.resolve();
    c.feed(limit - 13, 0);
    assert.deepEqual(c.results, []);
    c.feed(1, 0);
    assert.deepEqual(c.results, [true]);
  }
});

test("barge-in keeps opening syllables, ignores a short noise, and requires echo cancellation", async () => {
  let speaking = true, interrupted = 0;
  const c = call({speaking: () => speaking, interrupt() { interrupted++; speaking = false; }});
  c.feed(12, 0); c.feed(2, 5000); c.feed(1, 0);
  assert.equal(interrupted, 0);
  c.feed(7, 5000);
  assert.equal(interrupted, 1);
  c.feed(12, 0);
  await Promise.resolve();
  c.feed(13, 0);
  assert.deepEqual(c.results, [true]);
  const wav = new DataView(await c.turn.audio().arrayBuffer());
  assert.equal(wav.getUint32(24, true), 16000);
  assert.equal(wav.byteLength, 44 + 35 * 640 * 2);
  assert.equal(wav.getInt16(44 + 3 * 640 * 2, true), 5000);
  const blocked = call({speaking: () => true, canInterrupt: () => false, interrupt() { assert.fail(); }});
  blocked.feed(300, 5000);
  assert.equal(blocked.turn.audio(), null);
});
