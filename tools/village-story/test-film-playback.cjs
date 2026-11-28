const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const swift = fs.readFileSync(path.join(__dirname, '../../Dependencies/CastBrowser/Sources/CastBrowserFeature/CastBrowserWebView.swift'), 'utf8');
const code = swift.split('const videos = ')[1].split('"""')[0];
assert(code, 'The real playback script must be present');
function video(mode = 'playing') {
  return { duration: 3600, currentTime: 42, paused: true, ended: false, currentSrc: 'https://media.example/film.m3u8', src: '',
    mediaKeys: mode === 'encrypted' ? {} : null, querySelectorAll: () => [],
    play() {
      if (mode === 'rejected') return Promise.reject(new Error('User gesture required'));
      if (mode === 'playing') { this.paused = false; this.currentTime += 0.5; }
      return Promise.resolve();
    }
  };
}
async function run(videos, source = null) {
  return vm.runInNewContext(`(async () => { const videos = ${code} })()`, {
    document: { querySelectorAll: () => videos }, source,
    setTimeout: cb => setTimeout(cb, 15), clearTimeout,
    setInterval: cb => setInterval(cb, 2), clearInterval
  });
}
(async () => {
  assert.equal(await run([video()]), true);
  assert.equal(await run([video('stalled')]), false, 'Resolved play() alone must not claim playback');
  assert.equal(await run([video('rejected')]), false);
  assert.equal(await run([video(), video()]), false, 'Do not guess between two players');
  assert.equal(await run([video('encrypted')]), false);
  assert.equal(await run([video()], 'https://media.example/different.m3u8'), false);
  assert.equal(await run([video()], 'https://media.example/film.m3u8'), true);
  assert.equal(await run([{...video(), duration: 30}]), false, 'Do not automatically start an advert');
  console.log('Film playback script: progression, rejection, ambiguity and source checks passed.');
})().catch(error => { console.error(error); process.exitCode = 1; });
