const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

test('hide masks both addresses and preserves the visible change label', async () => {
  const dom = new Map();
  class Element {
    events = {};
    textContent = '';
    setAttribute() {}
    addEventListener(name, fn) { this.events[name] = fn; }
  }
  const get = (id) => {
    if (!dom.has(id)) dom.set(id, new Element());
    return dom.get(id);
  };
  const before = { address: '203.0.113.24', location: { country_code: 'US' }, at: 1 };
  const after = { address: '198.51.100.16', location: { country_code: 'SG', detail: '新加坡' }, at: 2 };
  let preferences = { hidden: false, interval: 60, location_enabled: true };
  let copyCount = 0;
  const invoke = async (command, payload) => {
    if (command === 'update_preferences') preferences = payload.options;
    if (command === 'copy_ip') copyCount++;
    const mask = (sample) => ({ ...sample, address: preferences.hidden ? null : sample.address });
    return { preferences, current: mask(after), change: [mask(before), mask(after)], autostart: false };
  };
  const js = fs.readFileSync(path.join(__dirname, '../desktop/ui/app.js'), 'utf8');
  vm.runInNewContext(js, {
    window: { __TAURI__: { core: { invoke } }, setInterval() {} },
    document: { getElementById: get, addEventListener() {} },
    setTimeout() {}, clearTimeout() {},
  });
  const wait = () => new Promise((resolve) => setImmediate(resolve));
  await wait();
  assert.equal(get('address').textContent, after.address);
  assert.match(get('change-addresses').textContent, /203\.0\.113\.24 → 198\.51\.100\.16/);
  get('visibility').events.click();
  await wait();
  assert.equal(get('address').textContent, 'IP 已隐藏');
  assert.equal(get('change-addresses').textContent, '');
  assert.match(get('change-title').textContent, /US → SG/);
  assert.equal(get('copy').disabled, true);
  assert.equal(copyCount, 0);
});
