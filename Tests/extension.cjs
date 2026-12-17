// Run the shipped service worker with fake Brave operations and no sockets.
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const events = new Proxy({}, {get: () => ({addListener() {}})});
let tabs = [{id: 7}], changes = 0, loads = 0, incognito = true, added = [], removed = [];
const chrome = {
  webRequest: events,
  webNavigation: events,
  alarms: {create() {}, onAlarm: events.onAlarm},
  runtime: {
    onStartup: events.onStartup, onInstalled: events.onInstalled, onMessage: events.onMessage,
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
  windows: {
    getAll: async () => [{left: 0, top: 30, width: 1920, height: 1050}],
    create: async () => ({id: 2, tabs, incognito}),
    remove: async () => {},
    update: async () => changes++
  }
};
const source = fs.readFileSync('Extension/bridge/background.js', 'utf8');
const {ops, agentTabs} = vm.runInNewContext(source + '\n;({ops,agentTabs})', {chrome, TextEncoder, setInterval() {}, setTimeout});
(async () => {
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
  console.log('Extension ownership, private window and rule order checks passed');
})().catch(e => { console.error(e); process.exitCode=1; });
