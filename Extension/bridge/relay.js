// Brave CLI Bridge: carries a routed page's question for a mock answer (main.js, the page's
// world) to the extension's worker and the answer back, and timer wake-ups for armed pages.
'use strict';
document.addEventListener('__smcp_mq', (e) => {
  let q;
  try { q = JSON.parse(e.detail); } catch (x) { return; }
  if (!q || typeof q.i !== 'string' || typeof q.u !== 'string' || !/^http:\/\/127\.0\.0\.1:474\d\d\/m\/[\w-]+\/p$/.test(q.u)) return;
  const reply = (r) => document.dispatchEvent(new CustomEvent('__smcp_mr', { detail: JSON.stringify(Object.assign({}, r, { i: q.i })) }));
  // After the extension was reloaded this copy can no longer reach it.
  try { chrome.runtime.sendMessage({ mock: q.u }).then((r) => reply(r || { e: 'no answer' }), () => reply({ e: 'no answer' })); } catch (x) { reply({ e: 'reload the page' }); }
});

// Timers for an armed page in a tab that is not showing: the worker keeps the time (main.js
// `fastTimers` asks with "id,ms" and hears the id back).
let tport = null;
document.addEventListener('__smcp_tq', (e) => {
  const [id, ms] = String(e.detail).split(',');
  try {
    if (!tport) {
      tport = chrome.runtime.connect({ name: 'smcp-timer' });
      tport.onMessage.addListener((i) => document.dispatchEvent(new CustomEvent('__smcp_tr', { detail: String(i) })));
      tport.onDisconnect.addListener(() => { tport = null; });
    }
    tport.postMessage([id, +ms]);
  } catch (x) { tport = null; } // the extension was reloaded: the page's own timer still fires
});
