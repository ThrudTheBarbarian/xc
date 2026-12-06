// run_web_htmlview_click.mjs — the clicking half of the `web-htmlview` gate.  Nothing in a sandboxed
// frame without allow-scripts takes a scripted click (Chrome dispatches no event into it at all), so
// the page cannot click its links itself.  It sets globalThis.uxClickAt = {x, y, name} instead, and
// this sends a real left click there through the DevTools protocol, then sets globalThis.uxClicked.
//
// Usage: node run_web_htmlview_click.mjs <devtools port>
const port = +process.argv[2];
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const end = Date.now() + 40000;
let target = null;
while (!target && Date.now() < end) {
  try {
    const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
    target = list.find((t) => t.type === 'page' && /web_htmlview\.html/.test(t.url));
  } catch (e) {}
  if (!target) await sleep(200);
}
if (!target) { console.error('click: no page'); process.exit(1); }
const ws = new WebSocket(target.webSocketDebuggerUrl);
await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
let seq = 0;
const waiting = new Map();
ws.onmessage = (m) => {
  const d = JSON.parse(m.data);
  if (d.id && waiting.has(d.id)) { waiting.get(d.id)(d); waiting.delete(d.id); }
};
const send = (method, params = {}) => new Promise((r) => { const id = ++seq; waiting.set(id, r); ws.send(JSON.stringify({ id, method, params })); });
const evaluate = async (expression) => {
  const r = await send('Runtime.evaluate', { expression, returnByValue: true });
  return r.result && r.result.result ? r.result.result.value : undefined;
};
while (Date.now() < end) {
  const at = await evaluate('JSON.stringify(globalThis.uxClickAt || null)');
  if (at && at !== 'null') {
    const c = JSON.parse(at);
    await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: c.x, y: c.y });
    await send('Input.dispatchMouseEvent', { type: 'mousePressed', x: c.x, y: c.y, button: 'left', clickCount: 1 });
    await send('Input.dispatchMouseEvent', { type: 'mouseReleased', x: c.x, y: c.y, button: 'left', clickCount: 1 });
    await evaluate(`globalThis.uxClickAt = null; globalThis.uxClicked = ${JSON.stringify(c.name)};`);
  }
  if (await evaluate('globalThis.uxDone === true')) break;
  await sleep(100);
}
ws.close();
process.exit(0);
