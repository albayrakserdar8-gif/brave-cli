// Run the shipped service worker with fake Brave operations and no sockets.
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const events = new Proxy({}, {get: () => ({addListener() {}})});
let sent = [], attached = [], onDetach = null, hang = '';
let tabs = [{id: 7}], changes = 0, loads = 0, incognito = true, added = [], removed = [];
const chrome = {
  webRequest: events,
  webNavigation: events,
  alarms: {create() {}, onAlarm: events.onAlarm},
  runtime: {
    onStartup: events.onStartup, onInstalled: events.onInstalled, onMessage: events.onMessage, onConnect: events.onConnect,
    connectNative() { throw new Error('no native host in this test'); }
  },
  declarativeNetRequest: {
    getSessionRules: async () => [{id: 41}],
    updateSessionRules: async c => { removed.push(...(c.removeRuleIds || [])); added.push(...(c.addRules || [])); }
  },
  tabs: {
    onCreated: events.onCreated, onRemoved: events.onRemoved,
    query: async () => tabs,
    update: async id => {
      assert.equal(agentTabs.get(1)?.has(id), true);
      loads++;
    }
  },
  debugger: {
    onDetach: {addListener(f) { onDetach = f; }},
    attach: async d => { attached.push(d.tabId); },
    detach: async d => { attached = attached.filter(x => x !== d.tabId); },
    sendCommand: (d, method, p) => method === hang ? new Promise(() => {}) : (sent.push([method, p]), Promise.resolve({}))
  },
  windows: {
    getAll: async () => [{left: 0, top: 30, width: 1920, height: 1050}],
    create: async () => ({id: 2, tabs, incognito}),
    remove: async () => {},
    update: async () => changes++
  }
};
const source = fs.readFileSync('Extension/bridge/background.js', 'utf8');
const {ops, agentTabs, axText} = vm.runInNewContext(source + '\n;({ops,agentTabs,axText})', {chrome, TextEncoder, setInterval() {}, setTimeout, clearTimeout, performance});
(async () => {
  const tree = [
    {nodeId:'a',childIds:['b'],role:{value:'RootWebArea'}},
    {nodeId:'b',role:{value:'button'},name:{value:'Go'},value:{value:'secret'},properties:[{name:'disabled',value:{value:true}}]}
  ];
  assert.equal(axText(tree, {query:'go'}), '  button "Go" disabled=true');
  assert.equal(axText(tree, {max_chars:4}), 'Root\n\x1emore: --offset 4');
  assert.equal(axText(tree, {offset:4,max_chars:0}), 'WebArea\n  button "Go" disabled=true');
  await assert.rejects(ops.group({ids:[7],w:2}, 1), /agent tabs/);
  const request = {x:7, w:2, width:400, height:600};
  await assert.rejects(ops.resize(request,1));
  await ops.newpriv({url:'https://example.test/'},1);
  await ops.resize(request,1);
  await assert.rejects(ops.resize(request,2));
  tabs = [{id:7}, {id:8}];
  await assert.rejects(ops.resize(request,1));
  assert.equal(changes,1);
  incognito = false;
  await ops.newpriv({url:'https://example.test/'},1);
  assert.equal(loads,1);
  // Rules left by an earlier worker go at start; among a daemon's rules the newest redirect wins,
  // the mock server's allow rule beats every redirect, and blocks beat that.
  const redirect = n => ({action: {type: 'redirect', redirect: {url: 'http://127.0.0.1:47421/m/' + n}}, condition: {urlFilter: 'x' + n}});
  await ops.rules({rules: [redirect(1), {action: {type: 'allow'}, condition: {}}, redirect(2), {action: {type: 'block'}, condition: {}}]}, 1);
  assert.deepEqual(removed, [41]);
  assert.deepEqual(added.map(r => r.priority), [1, 3, 2, 4]);
  assert.equal(Math.min(...added.map(r => r.id)), 42);
  // cdp: only listed methods, the expected tab, one attach, focus emulation ended, detach on cdpoff.
  tabs = [{id: 7, index: 0, url: 'http://a/'}];
  const at = {w: 2, i: 1, n: 1, u: '*', x: 7};
  await assert.rejects(ops.cdp({...at, cmds: [{m: 'Runtime.evaluate', p: {}}]}, 1), /not allowed/);
  assert.deepEqual(attached, []);
  assert.equal((await ops.cdp({...at, x: 9, cmds: []}, 1)).stale, 1);
  const press = {m: 'Input.dispatchMouseEvent', p: {type: 'mousePressed'}};
  const r = await ops.cdp({...at, cmds: [{m: 'Emulation.setFocusEmulationEnabled', p: {enabled: true}}, press]}, 1);
  assert.equal(r.ok.length, 2);
  assert.equal(JSON.stringify(sent.at(-1)), '["Emulation.setFocusEmulationEnabled",{"enabled":false}]');
  await ops.cdp({...at, cmds: [press]}, 1);
  assert.deepEqual(attached, [7]);
  hang = 'Input.insertText';
  const f = await ops.cdp({...at, t: 30, cmds: [press, {m: 'Input.insertText', p: {text: 'a'}}, press]}, 1);
  assert.equal(f.ok.length, 1);
  assert.match(f.fail, /insertText was not answered/);
  onDetach({tabId: 7}, 'canceled_by_user');
  attached = [];
  assert.equal((await ops.cdp({...at, cmds: [press]}, 1)).was, 'canceled_by_user');
  assert.deepEqual(attached, [7]);
  await ops.cdpoff({}, 2);
  assert.deepEqual(attached, [7]);
  await ops.cdpoff({}, 1);
  assert.deepEqual(attached, []);
  console.log('Extension ownership, private window, rule order and cdp checks passed');
})().catch(e => { console.error(e); process.exitCode=1; });
