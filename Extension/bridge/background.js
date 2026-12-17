// Brave CLI Bridge: connects to the local brave daemon (brave-cli) and carries out its
// requests. The daemon and this worker each prove they know the token in
// ~/.config/brave-cli/token before any request runs.
'use strict';
const PORTS = [47411, 47412, 47413, 47414, 47415, 47416, 47417, 47418, 47419];
const HOST = 'com.brave_cli.bridge';
const WORLD = 'smcp';
const enc = new TextEncoder();
let token = null;

// The native host (`brave`, started by Brave for this port) answers with the token. The open
// port also keeps this service worker alive, and the host reports which ports have a daemon, so
// one that starts is found at once.
let native = null;
let nativeErr = '';
let live = null; // ports with a daemon, as the native host reports them; null: not known, try all
let tokenWait = [];
function openNative() {
  if (native) return;
  let p;
  try { p = chrome.runtime.connectNative(HOST); } catch (e) { nativeErr = String((e && e.message) || e); return; }
  native = p;
  p.onMessage.addListener((m) => {
    // The ports that have a daemon, sent whenever that changes: connect to a new one at once.
    if (m && m.ports) { live = m.ports; live.forEach(connect); return; }
    if (m && m.token) { token = m.token; nativeErr = ''; } else nativeErr = (m && m.err) || 'no token';
    tokenWait.splice(0).forEach((f) => f());
  });
  p.onDisconnect.addListener(() => {
    nativeErr = (chrome.runtime.lastError && chrome.runtime.lastError.message) || 'native host exited';
    if (native === p) { native = null; live = null; }
    tokenWait.splice(0).forEach((f) => f());
  });
}
async function getToken() {
  if (token) return token;
  openNative();
  if (!native) return null;
  try { native.postMessage({ op: 'token' }); } catch (e) { return null; }
  await new Promise((res) => { tokenWait.push(res); setTimeout(res, 3000); });
  return token;
}
const hex = (buf) => [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, '0')).join('');
const nonce = () => hex(crypto.getRandomValues(new Uint8Array(16)));
async function hmac(msg) {
  const k = await crypto.subtle.importKey('raw', enc.encode(token), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return hex(await crypto.subtle.sign('HMAC', k, enc.encode(msg)));
}

// The worker can outlive every tab: a map keyed by request id must not grow without end.
function cap(map, max) {
  while (map.size > max) map.delete(map.keys().next().value);
}

// Per-tab facts the page cannot report itself.
const status = new Map();   // tab id -> HTTP status of the last top-level load
const reqs = new Map();     // tab id -> recent requests, as log lines
const started = new Map();  // request id -> start time
chrome.webRequest.onBeforeRequest.addListener((d) => {
  if (d.tabId < 0) return;
  if (d.type === 'main_frame' && d.frameId === 0) reqs.set(d.tabId, []);
  started.set(d.requestId, d.timeStamp);
  cap(started, 2000);
}, { urls: ['<all_urls>'] });
// Requests that brave route sent to its mock server, by request id: the URL the page asked for.
const MOCK = /^http:\/\/127\.0\.0\.1:474\d\d\/m\//;
const mocked = new Map();
chrome.webRequest.onBeforeRedirect.addListener((d) => {
  if (d.tabId >= 0 && MOCK.test(d.redirectUrl || '') && !mocked.has(d.requestId)) {
    mocked.set(d.requestId, d.url);
    cap(mocked, 500);
  }
}, { urls: ['<all_urls>'] });
const authed = new Set();
// The daemon refuses a copy of the extension with another protocol (Bridge.protocolVersion), so
// neither side keeps fallbacks for older ops. Bump both together when an op or reply changes.
const PROTOCOL = 3;
function done(d, st) {
  if (d.tabId < 0) return;
  if (d.type === 'main_frame' && d.frameId === 0) status.set(d.tabId, st);
  const t0 = started.get(d.requestId); started.delete(d.requestId);
  const list = reqs.get(d.tabId) || []; reqs.set(d.tabId, list);
  let url = d.url, note = '';
  if (mocked.has(d.requestId)) { url = mocked.get(d.requestId); mocked.delete(d.requestId); note = ' (mocked)'; } else if (MOCK.test(url)) note = ' (mocked)';
  list.push(`${d.type} ${st || 'ERR'} ${url} ${t0 ? Math.round(d.timeStamp - t0) : 0}ms${note}`);
  if (list.length > 300) list.shift();
}
chrome.webRequest.onCompleted.addListener((d) => done(d, d.statusCode), { urls: ['<all_urls>'] });
chrome.webRequest.onErrorOccurred.addListener((d) => done(d, 0), { urls: ['<all_urls>'] });
// Top-level responses Brave saves instead of showing (downloads), counted per tab, so a click
// that started one can say so (brave's act reads the count before and after).
const dls = new Map();
chrome.webRequest.onHeadersReceived.addListener((d) => {
  if (d.tabId < 0 || d.type !== 'main_frame' || d.frameId !== 0) return;
  const h = (n) => ((d.responseHeaders || []).find((x) => x.name.toLowerCase() === n) || {}).value || '';
  if (/^\s*attachment/i.test(h('content-disposition')) || /^application\/(octet-stream|zip|gzip|x-[\w.+-]+)/i.test(h('content-type'))) {
    dls.set(d.tabId, (dls.get(d.tabId) || 0) + 1);
  }
}, { urls: ['<all_urls>'] }, ['responseHeaders']);
const portRules = new Map(); // daemon port -> its session rule ids (brave route)
let nextRule = 1;
// Session rules outlive this worker, but the list of whose they are does not. At start no
// daemon is connected yet, and each sends its rules again once it is: start clean.
const cleared = chrome.declarativeNetRequest.getSessionRules()
  .then((rs) => {
    nextRule = Math.max(0, ...rs.map((r) => r.id)) + 1;
    return rs.length ? chrome.declarativeNetRequest.updateSessionRules({ removeRuleIds: rs.map((r) => r.id) }) : null;
  }).catch(() => {});
chrome.tabs.onRemoved.addListener((id) => {
  status.delete(id); reqs.delete(id); dls.delete(id);
});
// Tabs opened lately (brave adopts the popups its own tabs open): Brave's tab id, window,
// opener (-1 when Brave does not say), first known URL, and a counter the daemon reads before
// an action, so only tabs born after it count.
const born = [];
let bornN = 0;
chrome.tabs.onCreated.addListener((t) => {
  born.push({ k: ++bornN, x: t.id, w: t.windowId, o: t.openerTabId == null ? -1 : t.openerTabId, u: t.pendingUrl || t.url || '' });
  if (born.length > 50) born.shift();
});
// Tabs each daemon works in (brave open): their console capture and dialog answers start as
// each page commits, not when brave first touches it. Dropped with the daemon's connection.
const agentTabs = new Map(); // daemon port -> Set of tab ids
// Any main.js op arms the page. Right at commit the script can still land in the document being
// left (or before main.js), so it is retried until the new document's main.js answers (true).
function arm() {
  if (location.href === 'about:blank') return false;
  let ok = false;
  const h = () => { ok = true; };
  document.addEventListener('__smcp_r', h);
  document.dispatchEvent(new CustomEvent('__smcp_q', { detail: '{"op":"ncount"}' }));
  document.removeEventListener('__smcp_r', h);
  return ok;
}
async function armTab(tab) {
  for (let n = 0; n < 40; n++) {
    const r = await chrome.scripting.executeScript({ target: { tabId: tab }, func: arm, injectImmediately: true }).catch(() => null);
    if (r && r[0] && r[0].result === true) return;
    await new Promise((res) => setTimeout(res, 15));
  }
}
chrome.webNavigation.onCommitted.addListener((d) => {
  if (d.frameId !== 0) return;
  for (const s of agentTabs.values()) if (s.has(d.tabId)) { armTab(d.tabId); return; }
});

// Tabs are addressed by window id + 1-based index, plus what the daemon expects there (tab
// count of the window, URL). A mismatch answers "stale" and nothing runs.
async function tabAt(m) {
  const ts = (await chrome.tabs.query({ windowId: m.w }).catch(() => [])).sort((a, b) => a.index - b.index);
  if (m.n >= 0 && ts.length !== m.n) return null;
  const t = ts[m.i - 1];
  if (!t) return null;
  if (m.x != null && t.id !== m.x) return null; // the position now holds another tab
  if (m.u && m.u !== '*' && (t.url || '') !== m.u) return null;
  return t;
}

function markAgent(port, id) {
  if (id == null) return;
  const s = agentTabs.get(port) || new Set();
  s.add(id);
  agentTabs.set(port, s);
}

// Page scripts run in a user-script world of their own (`userScripts.execute`): the one way an
// MV3 extension may run code it was sent. The world is exempt from the page's CSP, and its
// globals (the page agent) last as long as the document.
const NO_US = 'Brave CLI Bridge may not run scripts yet: open brave://extensions, click Details on Brave CLI Bridge and turn on "Allow User Scripts".';
let worldReady = null;
function world() {
  if (!chrome.userScripts || !chrome.userScripts.execute) return Promise.reject(new Error(NO_US));
  if (!worldReady) {
    worldReady = chrome.userScripts.configureWorld({ worldId: WORLD, csp: "script-src 'self' 'unsafe-eval'" })
      .catch((e) => { worldReady = null; throw e; });
  }
  return worldReady;
}

// Where a window brave opens goes: a size and place of its own. Brave would give it the bounds
// of the last window (all of the screen when that one is maximized), and brave could then not
// tell the two apart in the window server's list, which is how it finds a window to capture.
async function ownBounds() {
  const all = await chrome.windows.getAll({ windowTypes: ['normal'] }).catch(() => []);
  const big = all.reduce((a, w) => (w.width * w.height > a.width * a.height ? w : a), { left: 0, top: 30, width: 1440, height: 900 });
  const width = Math.max(500, Math.min(1280, big.width - 160)), height = Math.max(400, Math.min(900, big.height - 160));
  for (let n = 0; n < 20; n++) {
    const left = big.left + 20 + Math.floor(Math.random() * 12) * 10, top = big.top + 20 + Math.floor(Math.random() * 12) * 10;
    if (!all.some((w) => Math.abs(w.left - left) < 3 && Math.abs(w.top - top) < 3)) return { left, top, width, height };
  }
  return { left: big.left + 15, top: big.top + 15, width, height };
}

// Trusted input and capture through chrome.debugger (brave's --cdp path). Attaching shows Brave's
// "started debugging this browser" bar in every window unless Brave was started with
// --silent-debugger-extension-api; the daemon checks that before it sends this op. Only the
// methods below are passed on, so a page has little to notice. The only domains enabled are DOM
// and Overlay, on the first Overlay command: the pointer drawn in a tab that is showing lives in
// the inspector's overlay, not in the page.
const CDP_OK = /^(Accessibility\.getFullAXTree|Performance\.getMetrics|Input\.(dispatchMouseEvent|dispatchKeyEvent|insertText)|Emulation\.setFocusEmulationEnabled|Page\.(captureScreenshot|handleJavaScriptDialog|getLayoutMetrics)|Overlay\.(highlightQuad|hideHighlight))$/;
const dbg = new Map();     // tab id -> { port, timer }: tabs the debugger is attached to
const dbgGone = new Map(); // tab id -> why Brave detached it (canceled_by_user, target_closed)
async function dbgOff(id) {
  const d = dbg.get(id);
  if (!d) return;
  clearTimeout(d.timer);
  dbg.delete(id);
  await chrome.debugger.detach({ tabId: id }).catch(() => {});
}
if (chrome.debugger) chrome.debugger.onDetach.addListener((src, reason) => {
  const d = dbg.get(src.tabId);
  if (!d) return;
  clearTimeout(d.timer);
  dbg.delete(src.tabId);
  dbgGone.set(src.tabId, reason);
  cap(dbgGone, 50);
});

// Flatten only useful AX fields. Avoid returning raw node attributes, field values,
// or backend ids that could be mistaken for the page agent's clickable references.
function axText(nodes, m) {
  const query = (m.query || '').toLowerCase(), lines = [], depth = new Map();
  for (const node of nodes) {
    const level = depth.get(node.nodeId) || 0;
    const role = node.role?.value, name = node.name?.value || '';
    const show = !node.ignored && role && !['none', 'InlineTextBox'].includes(role) && (role !== 'generic' || name);
    for (const child of node.childIds || []) depth.set(child, Math.min(24, level + (show ? 1 : 0)));
    if (!show) continue;
    const states = (node.properties || []).filter(p => ['checked', 'selected', 'expanded', 'disabled', 'required', 'level'].includes(p.name))
      .map(p => ' ' + p.name + '=' + p.value?.value).join('');
    const line = role + (name ? ' ' + JSON.stringify(name) : '') + states;
    if (line.toLowerCase().includes(query)) lines.push('  '.repeat(level) + line);
  }
  const chars = Array.from(lines.join('\n')), start = m.offset || 0;
  const end = start + (m.max_chars ?? 6000);
  if (m.max_chars !== 0 && end < chars.length)
    return chars.slice(start, end).join('') + '\n\x1emore: --offset ' + end;
  return chars.slice(start).join('');
}

const ops = {
  async group(m, port) {
    const ids = m.ids;
    if (!ids.length || !ids.every(id => agentTabs.get(port)?.has(id))) throw new Error('Expected agent tabs');
    const tabs = await Promise.all(ids.map(id => chrome.tabs.get(id)));
    if (tabs.some(t => t.windowId !== m.w || t.pinned)) throw new Error('Only unpinned agent tabs in one window can be grouped');
    if (m.remove) await chrome.tabs.ungroup(ids);
    else await chrome.tabs.group({tabIds: ids, createProperties: {windowId: m.w}});
    return {ok: 1};
  },
  async inspect(m, port) {
    if (m.kind !== 'ax' && m.kind !== 'metrics') throw new Error('Unknown probe');
    const ax = m.kind === 'ax';
    const r = await ops.cdp({...m, cmds: [{m: ax ? 'Accessibility.getFullAXTree' : 'Performance.getMetrics'}], ms: false}, port);
    if (r.stale) return r;
    if (r.noattach) throw new Error(r.noattach);
    if (r.fail) throw new Error(r.fail);
    if (ax) return {ok: axText(r.ok[0].nodes, m)};
    const metrics = r.ok[0].metrics;
    if (!metrics?.length) throw new Error('No performance counters available');
    return {ok: JSON.stringify(Object.fromEntries(metrics.map(v => [v.name, v.value])))};
  },
  async tabs() {
    // Popup windows too: a tab brave made narrower than Brave's 500 px minimum lives in one.
    const wins = await chrome.windows.getAll({ populate: true, windowTypes: ['normal', 'popup'] });
    wins.sort((a, b) => (b.focused ? 1 : 0) - (a.focused ? 1 : 0));
    const out = [];
    for (const w of wins) for (const t of w.tabs.sort((a, b) => a.index - b.index)) {
      out.push({ id: t.id, w: w.id, i: t.index + 1, cur: t.active, ...(w.incognito ? { p: 1 } : {}), title: t.title || '', url: t.url || t.pendingUrl || '' });
    }
    return { ok: out };
  },
  async run(m) {
    const t = await tabAt(m);
    if (!t) return { stale: 1 };
    try { await world(); } catch (e) { return { err: e.message === NO_US ? NO_US : 'user-script world: ' + e.message }; }
    let v = null;
    try {
      const r = await chrome.userScripts.execute({
        target: { tabId: t.id, frameIds: [m.frame || 0] }, js: [{ code: m.code }], world: 'USER_SCRIPT', worldId: WORLD, injectImmediately: true,
      });
      v = r && r[0] ? r[0].result : null; // a script that fails gives no value
    } catch (e) {
      const msg = String((e && e.message) || e);
      if (/incognito|private/i.test(msg)) return { err: 'Brave CLI Bridge is not allowed in private windows: turn on "Allow in Private" in its details at brave://extensions.' };
      v = null; // not a web page (brave://, the web store), or the frame is gone
    }
    const after = await chrome.tabs.get(t.id).catch(() => t);
    return { ok: v == null ? '' : typeof v === 'string' ? v : JSON.stringify(v), url: after.url || after.pendingUrl || '' };
  },
  async seturl(m) { const t = await tabAt(m); if (!t) return { stale: 1 }; await chrome.tabs.update(t.id, { url: m.url }); return { ok: 1 }; },
  async close(m) { const t = await tabAt(m); if (!t) return { stale: 1 }; await chrome.tabs.remove(t.id); return { ok: 1 }; },
  async select(m) { const t = await tabAt(m); if (!t) return { stale: 1 }; await chrome.tabs.update(t.id, { active: true }); return { ok: 1 }; },
  async raise(m) {
    const t = await tabAt(m); if (!t) return { stale: 1 };
    await chrome.tabs.update(t.id, { active: true });
    await chrome.windows.update(t.windowId, { focused: true });
    return { ok: 1 };
  },
  // A tab brave opens is its agent tab from its first load on (see agentTabs): the tab is
  // created blank, marked, and only then sent to the URL.
  async newtab(m, port) {
    const mark = (id) => markAgent(port, id);
    if (m.w != null) {
      try {
        const t = await chrome.tabs.create({ windowId: m.w, active: false, url: 'about:blank' });
        mark(t.id);
        if (m.url) await chrome.tabs.update(t.id, { url: m.url });
        return { tab: t.id, w: t.windowId, i: t.index + 1 };
      } catch (e) { /* window gone */ }
    }
    const w = await chrome.windows.create({ focused: false, url: 'about:blank', ...(await ownBounds()) });
    const t = w.tabs && w.tabs[0];
    if (t) { mark(t.id); if (m.url) await chrome.tabs.update(t.id, { url: m.url }); }
    return { tab: t && t.id, w: w.id, i: 1 };
  },
  // Open blank, check that the window is private, and only then load the URL, so a normal
  // window never sends the page the user's cookies.
  async newpriv(m, port) {
    let w;
    try { w = await chrome.windows.create({ incognito: true, focused: false, url: 'about:blank', ...(await ownBounds()) }); } catch (e) { return { no: 1, why: String((e && e.message) || e) }; }
    const t = w && w.tabs && w.tabs[0];
    if (!w || !w.incognito || !t) { if (w) await chrome.windows.remove(w.id).catch(() => {}); return { no: 1 }; }
    markAgent(port, t.id);
    if (m.url) await chrome.tabs.update(t.id, { url: m.url });
    return { tab: t.id, w: w.id };
  },
  async status(m) { const t = await tabAt({ w: m.w, i: m.i, n: -1, x: m.x }); return { ok: (t && status.get(t.id)) || 0 }; },
  async dls(m) { const t = await tabAt({ w: m.w, i: m.i, n: -1, x: m.x }); return { ok: (t && dls.get(t.id)) || 0 }; },
  async reqs(m) { const t = await tabAt({ w: m.w, i: m.i, n: -1, x: m.x }); return { ok: (t && reqs.get(t.id)) || [] }; },
  async frames(m) {
    const t = await tabAt(m); if (!t) return { stale: 1 };
    const fs = (await chrome.webNavigation.getAllFrames({ tabId: t.id })) || [];
    return { ok: fs.filter((f) => f.frameId !== 0).map((f) => ({ id: f.frameId, parent: f.parentFrameId, url: f.url })) };
  },
  async win(m) { const w = await chrome.windows.get(m.w); return { x: w.left, y: w.top, width: w.width, height: w.height, focused: w.focused, state: w.state }; },
  // Network rules of one daemon (brave route --global): the full list, replacing that daemon's
  // earlier rules. The higher priority wins: redirects first, the newest highest; then the allow
  // rule for the mock server (beats every redirect); then blocks and header rules, newest highest.
  async rules(m, port) {
    await cleared;
    const dnr = chrome.declarativeNetRequest;
    const old = portRules.get(port) || [];
    const list = m.rules || [];
    const redirs = list.filter((r) => r.action.type === 'redirect').length;
    let nr = 0, na = redirs + 1, nh = redirs + 1;
    const add = list.map((r) => ({ id: nextRule++, priority: r.action.type === 'redirect' ? ++nr : r.action.type === 'allow' ? na : ++nh, action: r.action, condition: r.condition }));
    await dnr.updateSessionRules({ removeRuleIds: old, addRules: add });
    if (add.length) portRules.set(port, add.map((r) => r.id)); else portRules.delete(port);
    return { ok: list.length };
  },
  // Debugging (brave --ext): the session rules, and raw rule changes.
  async sessionrules() { return { ok: await chrome.declarativeNetRequest.getSessionRules() }; },
  async rawrules(m) { await chrome.declarativeNetRequest.updateSessionRules({ removeRuleIds: m.remove || [], addRules: m.add || [] }); return { ok: 1 }; },
  // Cookies of the tab's site (brave cookies, brave state). Reply items: name, value, domain,
  // path, secure, httpOnly, sameSite, exp (seconds; absent for session cookies).
  async cookies(m) {
    const api = chrome.cookies;
    const t = await tabAt(m); if (!t) return { stale: 1 };
    if (!/^https?:/.test(t.url || '')) return { err: 'cookies need an http(s) page' };
    // A private tab has its own cookie store.
    let store = {};
    const s = (await api.getAllCookieStores()).find((x) => (x.tabIds || []).includes(t.id));
    if (s) store = { storeId: s.id };
    // Without the store of a private tab we would read and write the normal one: let the page do it.
    if (t.incognito && !store.storeId) return { no: 1 };
    const all = async () => {
      const q = m.domain ? { domain: m.domain } : { url: t.url };
      return (await api.getAll(Object.assign(q, store))).filter((c) => !m.name || c.name === m.name);
    };
    const out = (c) => ({ name: c.name, value: c.value, domain: c.domain, path: c.path, secure: c.secure, httpOnly: c.httpOnly, sameSite: c.sameSite, ...(c.session || c.expirationDate == null ? {} : { exp: c.expirationDate }) });
    const urlOf = (c) => (c.secure ? 'https://' : 'http://') + String(c.domain || new URL(t.url).hostname).replace(/^\./, '') + (c.path || '/');
    const put = (c) => {
      const d = { url: c.domain ? urlOf(c) : t.url, name: c.name, value: String(c.value), path: c.path || '/', ...store };
      if (c.domain && c.domain.startsWith('.')) d.domain = c.domain;
      for (const k of ['secure', 'httpOnly', 'sameSite']) if (c[k] != null) d[k] = c[k];
      if (c.exp != null) d.expirationDate = c.exp;
      return api.set(d);
    };
    if (m.act === 'set') {
      const old = (await all())[0];
      const c = await put(Object.assign(old ? out(old) : {}, { name: m.name, value: m.value }));
      return { ok: c ? [out(c)] : [] };
    }
    if (m.act === 'load') {
      let n = 0;
      for (const c of m.list || []) { try { if (await put(c)) n++; } catch (e) { /* skip */ } }
      return { ok: n };
    }
    const list = await all();
    if (m.act === 'del' || m.act === 'clear') {
      for (const c of list) await api.remove({ url: urlOf(c), name: c.name, ...store });
    }
    return { ok: list.map(out) };
  },
  // Tabs created after counter `after`, with their current URL. `n` is the counter now.
  async born(m) {
    const out = [];
    for (const b of born) {
      if (b.k <= (m.after || 0)) continue;
      const t = await chrome.tabs.get(b.x).catch(() => null);
      if (t) out.push({ x: b.x, w: t.windowId, o: b.o, u: t.url || t.pendingUrl || b.u, i: t.index + 1 });
    }
    return { ok: out, n: bornN };
  },
  async agents(m, port) { if (m.x && m.x.length) agentTabs.set(port, new Set(m.x)); else agentTabs.delete(port); return { ok: 1 }; },
  // A tab moved into a new window of its own (brave resize, which must not resize the user's
  // windows). `pop`: a popup window, which has no tab strip and may be narrower than 500 px.
  async movewin(m) {
    const t = await tabAt(m); if (!t) return { stale: 1 };
    const cur = await chrome.windows.get(t.windowId, { populate: true });
    if (m.pop && cur.type === 'popup' && cur.tabs.length === 1) return { w: cur.id, i: 1 };
    await chrome.windows.create({ tabId: t.id, focused: false, ...(m.pop ? { type: 'popup' } : {}), ...(await ownBounds()) });
    const now = await chrome.tabs.get(t.id);
    return { w: now.windowId, i: now.index + 1 };
  },
  async resize(m, port) {
    const tabs = await chrome.tabs.query({ windowId: m.w });
    if (tabs.length !== 1 || tabs[0].id !== m.x || !agentTabs.get(port)?.has(m.x))
      throw new Error("Cannot resize a shared or unowned window.");
    await chrome.windows.update(m.w, { state: 'normal', width: m.width, height: m.height });
    return { ok: 1 };
  },
  async shot(m) { return { ok: await chrome.tabs.captureVisibleTab(m.w, { format: 'jpeg', quality: 85 }) }; },
  // Brave's own download list, newest first (brave downloads). Times are ms since 1970.
  async downloads(m) {
    const ms = (s) => (s ? Date.parse(s) : 0);
    const list = await chrome.downloads.search({ orderBy: ['-startTime'], limit: m.limit || 20 });
    return { ok: list.map((d) => ({ k: d.id, url: d.finalUrl || d.url, path: d.filename, state: d.state, got: d.bytesReceived, total: d.totalBytes, start: ms(d.startTime), end: ms(d.endTime), ...(d.error ? { error: d.error } : {}), ...(d.exists === false ? { gone: 1 } : {}), ...(d.incognito ? { p: 1 } : {}) })) };
  },
  // Cancels a download that has not ended (one still waiting for the user to pick a place, say).
  async dlcancel(m) { await chrome.downloads.cancel(m.k); return { ok: 1 }; },
  // One gesture: the commands run in order on the tab's debugger session (attached on first use,
  // detached 20 s after the last). `w` waits before a command, `ms` adds each command's time.
  // A failed or unanswered command ends the list; `fail` says which. Focus emulation never
  // outlives the call.
  async cdp(m, port) {
    if (!chrome.debugger) throw new Error('The Brave CLI Bridge extension has no debugger permission yet; update it with `make install`.');
    const cmds = m.cmds || [];
    for (const c of cmds) if (!CDP_OK.test(c.m)) throw new Error('cdp method not allowed: ' + c.m);
    const t = await tabAt(m); if (!t) return { stale: 1 };
    let d = dbg.get(t.id);
    const was = dbgGone.get(t.id);
    if (!d) {
      // Brave refuses to attach while another extension's frame is in the page (seen: Proton
      // Pass's, added to a page with a form once the tab shows). The daemon falls back to the page.
      try { await chrome.debugger.attach({ tabId: t.id }, '1.3'); }
      catch (e) { return { noattach: String((e && e.message) || e) }; }
      d = { port };
      dbg.set(t.id, d);
      dbgGone.delete(t.id);
    }
    clearTimeout(d.timer);
    const send = (method, p) => new Promise((res, rej) => {
      const timer = setTimeout(() => rej(new Error(method + ' was not answered')), m.t || 6000);
      chrome.debugger.sendCommand({ tabId: t.id }, method, p || {}).then((r) => { clearTimeout(timer); res(r || {}); }, (e) => { clearTimeout(timer); rej(e); });
    });
    const out = [];
    let fail = null, focus = false;
    try {
      for (const c of cmds) {
        if (c.w) await new Promise((r) => setTimeout(r, Math.min(+c.w || 0, 2000)));
        if (c.m === 'Emulation.setFocusEmulationEnabled') focus = !!(c.p && c.p.enabled);
        const t0 = performance.now();
        const metrics = c.m === 'Performance.getMetrics';
        if (metrics) await send('Performance.enable');
        if (c.m.startsWith('Overlay.') && !d.overlay) { await send('DOM.enable'); await send('Overlay.enable'); d.overlay = true; }
        let r;
        try { r = await send(c.m, c.p); }
        finally { if (metrics) await send('Performance.disable'); }
        out.push(m.ms ? { ms: Math.round(performance.now() - t0), r } : r);
      }
    } catch (e) { fail = String((e && e.message) || e); }
    if (focus) await send('Emulation.setFocusEmulationEnabled', { enabled: false }).catch(() => {});
    if (dbg.has(t.id)) d.timer = setTimeout(() => dbgOff(t.id), 20000);
    return { ok: out, ...(fail ? { fail } : {}), ...(was ? { was } : {}) };
  },
  // Detaches the debugger from this daemon's tabs (daemon shutdown).
  async cdpoff(m, port) {
    for (const [id, d] of [...dbg]) if (d.port === port) await dbgOff(id);
    return { ok: 1 };
  },
  // What this copy can do (brave status).
  async info() {
    const self = await chrome.management?.getSelf?.().catch(() => null);
    return { ok: { version: chrome.runtime.getManifest().version, userScripts: !!(chrome.userScripts && chrome.userScripts.execute), private: await chrome.extension.isAllowedIncognitoAccess(), debugger: !!chrome.debugger, ...(self ? { install: self.installType } : {}) } };
  },
  // Loads the extension's files again from disk (after `make install` changed them).
  async reload() { setTimeout(() => chrome.runtime.reload(), 100); return { ok: 1 }; },
};

// A page that brave route gave a mock asks for its answer here (main.js, through relay.js): Brave
// keeps pages from asking a server on this Mac, the extension may. Only mock addresses, whose
// path is a secret the page was given.
const MOCKURL = /^http:\/\/127\.0\.0\.1:474\d\d\/m\/[\w-]+\/p$/;
chrome.runtime.onMessage.addListener((m, sender, send) => {
  if (!m || typeof m.mock !== 'string' || !MOCKURL.test(m.mock) || !sender.tab) return false;
  fetch(m.mock, { cache: 'no-store' }).then(async (r) => {
    const a = new Uint8Array(await r.arrayBuffer());
    let s = '';
    for (let i = 0; i < a.length; i += 0x8000) s += String.fromCharCode.apply(null, a.subarray(i, i + 0x8000));
    send({ s: r.status, h: [...r.headers].filter((h) => !/^access-control-|^content-length$/i.test(h[0])), b: btoa(s) });
  }).catch((e) => send({ e: String((e && e.message) || e) }));
  return true;
});

// Timers for armed pages in tabs that are not showing (main.js `fastTimers`, through relay.js):
// Brave runs a hidden page's own timers at most once a second; this worker's are on time.
chrome.runtime.onConnect.addListener((port) => {
  if (port.name !== 'smcp-timer') return;
  port.onMessage.addListener((m) => {
    if (!Array.isArray(m)) return;
    setTimeout(() => { try { port.postMessage(m[0]); } catch (e) { /* the page is gone */ } }, Math.min(Math.max(+m[1] || 0, 0), 0x7fffffff));
  });
});

const socks = new Map();
function connect(port) {
  if (socks.has(port)) return;
  let ws;
  try { ws = new WebSocket(`ws://127.0.0.1:${port}`); } catch (e) { return; }
  const st = { ok: false, expect: null };
  socks.set(port, ws);
  let dropped = false;
  const drop = () => {
    if (dropped) return;
    dropped = true;
    authed.delete(ws);
    if (socks.get(port) === ws) socks.delete(port);
    agentTabs.delete(port);
    for (const [id, d] of [...dbg]) if (d.port === port) dbgOff(id);
    // A daemon that went away leaves rules pointing at its dead mock server, which would break
    // matching requests in every tab: drop them unless it is back within a few seconds.
    if (st.ok) setTimeout(() => {
      const w = socks.get(port);
      if ((!w || !authed.has(w)) && portRules.has(port)) {
        chrome.declarativeNetRequest.updateSessionRules({ removeRuleIds: portRules.get(port) }).catch(() => {});
        portRules.delete(port);
      }
    }, 5000);
  };
  ws.onclose = drop;
  ws.onerror = drop;
  ws.onmessage = async (ev) => {
    let m;
    try { m = JSON.parse(ev.data); } catch (e) { return; }
    if (!st.ok) {
      if (m.hello) {
        const config = await chrome.storage.local.get('profile').catch(() => null);
        if (!config || (config.profile || '') !== (m.profile || '')) { ws.close(); return; }
        const scope = config.profile ? config.profile + ':' : '';
        if (!(await getToken())) { ws.close(); return; }
        const mine = nonce();
        st.expect = await hmac('srv:' + scope + mine);
        ws.send(JSON.stringify({ auth: await hmac('ext:' + scope + m.n), n: mine, p: PROTOCOL }));
      } else if (m.auth && st.expect) {
        if (m.auth === st.expect) { st.ok = true; authed.add(ws); }
        else { token = null; ws.close(); }
      }
      return;
    }
    const reply = (o) => { try { ws.send(JSON.stringify(Object.assign({}, o, { id: m.id }))); } catch (e) { /* closed */ } };
    const f = ops[m.op];
    if (!f) { reply({ err: 'unknown op ' + m.op }); return; }
    try { reply(await f(m, port)); } catch (e) { reply({ err: String((e && e.message) || e) }); }
  };
}
// Brave delays an extension's new WebSockets after a few failed attempts, so ports nobody
// listens on are left alone whenever the native host can say which those are.
function tick() { openNative(); (live || PORTS).forEach(connect); }
setInterval(tick, 2000);
// Should the worker be stopped anyway (the native host missing or gone), an alarm starts it again.
chrome.alarms.create('tick', { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener(tick);
chrome.runtime.onStartup.addListener(tick);
chrome.runtime.onInstalled.addListener(tick);
tick();
