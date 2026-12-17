// bidi.js <url> <seconds> <port> [<done>]: Firefox over WebDriver BiDi; print
// #o: after <seconds> of real time, or, given <done>, as soon as #o contains
// it (at most <seconds>).
//
// Firefox is started just before this runs, and under load its BiDi socket
// can take longer to open than the caller waited: the connection is tried
// again until it opens, up to 60 s, as cdp.js does Chrome's.
const [url, secs, port, done] = process.argv.slice(2);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const open = () => new Promise((res, rej) => {
  const ws = new WebSocket(`ws://127.0.0.1:${port}/session`);
  ws.onopen = () => res(ws);
  ws.onerror = () => rej(new Error(`Firefox's BiDi port ${port} did not answer`));
});
(async () => {
  let ws;
  for (const until = Date.now() + 60000; ; await sleep(250)) {
    try { ws = await open(); break; } catch (e) { if (Date.now() > until) throw e; }
  }
  let id = 0; const pending = new Map();
  const send = (method, params = {}) => new Promise((res, rej) => { const i = ++id; pending.set(i, [res, rej]); ws.send(JSON.stringify({ id: i, method, params })); });
  ws.onmessage = (m) => { const d = JSON.parse(m.data); if (d.id && pending.has(d.id)) { const [res, rej] = pending.get(d.id); pending.delete(d.id); d.type === "error" ? rej(new Error(d.error + ": " + d.message)) : res(d.result); } };
  await send("session.new", { capabilities: {} });
  const tree = await send("browsingContext.getTree", {});
  const ctx = tree.contexts[0].context;
  await send("browsingContext.navigate", { context: ctx, url, wait: "complete" });
  const text = async () => {
    const r = await send("script.evaluate", { expression: "(document.getElementById('o') || {}).textContent || ''", target: { context: ctx }, awaitPromise: false });
    return (r && r.result && r.result.value) || "";
  };
  if (done) {
    for (const until = Date.now() + Number(secs) * 1000; Date.now() < until; await sleep(250))
      if ((await text()).includes(done)) break;
  } else {
    await sleep(Number(secs) * 1000);
  }
  console.log(await text());
  process.exit(0);
})().catch((e) => { console.log("BIDI ERROR " + e.message); process.exit(1); });
