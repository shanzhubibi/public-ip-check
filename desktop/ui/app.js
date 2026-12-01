'use strict';

const invoke = window.__TAURI__.core.invoke;
const element = (id) => document.getElementById(id);
const clock = new Intl.DateTimeFormat('zh-CN', {
  hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23'
});
const time = (ms) => clock.format(new Date(ms));
let snapshot = null;
let working = false;
let revision = 0;
let feedbackTimer;

function feedback(message) {
  clearTimeout(feedbackTimer);
  element('feedback').textContent = message;
  feedbackTimer = setTimeout(() => { element('feedback').textContent = ''; }, 2800);
}

function render(data) {
  snapshot = data;
  const { current, change, searching, locating, stale, preferences, autostart } = data;
  const hidden = preferences.hidden;
  element('address').textContent = hidden ? 'IP 已隐藏' : (current?.address ?? '—');
  element('visibility').textContent = hidden ? '显示 IP' : '隐藏 IP';
  element('visibility').setAttribute('aria-pressed', String(hidden));
  element('copy').disabled = hidden || !current?.address;
  element('location').hidden = !preferences.location_enabled || !current;
  element('location').textContent = current?.location?.detail ?? (locating ? '正在查询归属地…' : '归属地暂不可用');
  if (searching) {
    element('status').textContent = current ? `正在查询… · 显示 ${time(current.at)} 的地址` : '正在查询…';
  } else if (stale) {
    element('status').textContent = current ? `更新失败 · 显示 ${time(current.at)} 的地址` : '更新失败，请重试';
  } else {
    element('status').textContent = current ? `更新于 ${time(current.at)}` : '正在查询…';
  }
  element('refresh').disabled = searching;
  element('refresh').textContent = searching ? '刷新中…' : '刷新';
  element('interval').value = String(preferences.interval);
  element('geolocation').checked = preferences.location_enabled;
  element('autostart').disabled = autostart === null;
  element('autostart').checked = autostart === true;
  element('change').hidden = !change;
  if (change) {
    const [before, after] = change;
    const route = preferences.location_enabled
      ? ` · ${before.location?.country_code ?? '—'} → ${after.location?.country_code ?? '—'}` : '';
    element('change-title').textContent = `最近变化 ${time(after.at)}${route}`;
    element('change-addresses').textContent = hidden ? '' : `${before.address} → ${after.address}`;
  }
}

async function read(force = false) {
  if (working && !force) return;
  const request = ++revision;
  try {
    const data = await invoke('snapshot');
    if (request === revision) render(data);
  } catch {
    if (request === revision) feedback('无法读取应用状态');
  }
}

async function action(command, options = {}, confirmation) {
  if (working) return;
  working = true;
  revision += 1;
  try {
    await invoke(command, options);
    if (confirmation) feedback(confirmation);
  } catch (error) {
    feedback(typeof error === 'string' ? error : '操作失败，请重试');
  } finally {
    await read(true);
    working = false;
  }
}

function changePreferences(change) {
  if (snapshot) void action('update_preferences', { options: { ...snapshot.preferences, ...change } });
}

element('visibility').addEventListener('click', () => {
  if (snapshot) changePreferences({ hidden: !snapshot.preferences.hidden });
});
element('copy').addEventListener('click', () => { void action('copy_ip', {}, '已复制'); });
element('refresh').addEventListener('click', () => {
  element('refresh').disabled = true;
  element('refresh').textContent = '刷新中…';
  void action('refresh_now');
});
element('interval').addEventListener('change', (event) => changePreferences({ interval: Number(event.target.value) }));
element('geolocation').addEventListener('change', (event) => changePreferences({ location_enabled: event.target.checked }));
element('autostart').addEventListener('change', (event) => { void action('set_autostart', { enabled: event.target.checked }); });
element('quit').addEventListener('click', () => { void invoke('quit').catch(() => feedback('退出失败，请重试')); });

void read();
window.setInterval(() => { if (!document.hidden) void read(); }, 1000);
document.addEventListener('visibilitychange', () => { if (!document.hidden) void read(); });
