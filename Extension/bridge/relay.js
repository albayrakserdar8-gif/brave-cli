// Brave CLI Bridge: carries a routed page's question for a mock answer (main.js, the page's
// world) to the extension's worker and the answer back. It handles nothing else.
'use strict';
document.addEventListener('__smcp_mq', (e) => {
  let q;
  try { q = JSON.parse(e.detail); } catch (x) { return; }
  if (!q || typeof q.i !== 'string' || typeof q.u !== 'string' || !/^http:\/\/127\.0\.0\.1:474\d\d\/m\/[\w-]+\/p$/.test(q.u)) return;
  const reply = (r) => document.dispatchEvent(new CustomEvent('__smcp_mr', { detail: JSON.stringify(Object.assign({}, r, { i: q.i })) }));
  // After the extension was reloaded this copy can no longer reach it.
  try { chrome.runtime.sendMessage({ mock: q.u }).then((r) => reply(r || { e: 'no answer' }), () => reply({ e: 'no answer' })); } catch (x) { reply({ e: 'reload the page' }); }
});
