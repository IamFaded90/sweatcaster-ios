// Exercise the actual read-only probe with visible/hidden modal fixtures.
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const source = fs.readFileSync('App/BrowserWork.swift', 'utf8');
const script = source.match(/static let consentProbe = #"""\r?\n([\s\S]*?)\r?\n\s*"""#/)[1];
function element(text, extra = {}) {
  return {
    innerText: text,
    getBoundingClientRect: () => ({ width: 300, height: 250, left: 20, right: 320, top: 20, bottom: 270 }),
    ...extra
  };
}
function check(dialogs, frames, expected) {
  const result = vm.runInNewContext(script, {
    innerWidth: 390,
    innerHeight: 800,
    getComputedStyle: e => ({ display: e.display || 'block', visibility: 'visible', opacity: e.opacity ?? '1' }),
    document: { querySelectorAll: selector => selector === 'iframe' ? frames : dialogs }
  });
  assert.equal(result, expected);
}
check([], [], false);
check([element('Bekræft din bestilling')], [], false);
check([element('Dette website anmoder om samtykke til at bruge dine data')], [], true);
check([element('Accept cookies', { display: 'none' })], [], false);
check([], [element('', { src: 'https://cmp.example/privacy-mgmt/message' })], true);
check([], [element('', { src: 'https://youtube.com/embed/video' })], false);
check([element('Cookies', { opacity: '0' })], [], false);
check([element('Cookies', { getBoundingClientRect: () => ({ width: 300, height: 250, left: 20, right: 320, top: 900, bottom: 1150 }) })], [], false);
check([element('Cookies', { getBoundingClientRect: () => ({ width: 300, height: 250, left: 450, right: 750, top: 20, bottom: 270 }) })], [], false);
console.log('PASS: 9 consent popup visibility and scope checks');
