// cdp.js <url> <seconds> <debug-port> [<done>]: load a page in a running
// headless Chrome and print the text of #o: after <seconds> of real time, or,
// given <done>, as soon as #o contains it (at most <seconds>).
//
// Chrome is started just before this runs, and under load its debugging port
// can take longer to answer than the caller waited: the connection is tried
// again until it answers, up to 60 s, rather than failing at once (the page
// then printed nothing, and the run looked like the program's failure).
const [url, secs, port, done] = process.argv.slice(2);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
(async () => {
  let list;
  for (const until = Date.now() + 60000; ; await sleep(250)) {
    try {
      list = await (await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, { method: "PUT" })).json();
      break;
    } catch (e) {
      if (Date.now() > until) throw new Error(`cdp.js: Chrome's debugging port ${port} did not answer: ${e.message}`);
    }
  }
  const ws = new WebSocket(list.webSocketDebuggerUrl);
  let id = 0; const pending = new Map();
  const send = (method, params = {}) => new Promise((res) => { const i = ++id; pending.set(i, res); ws.send(JSON.stringify({ id: i, method, params })); });
  ws.onmessage = (m) => { const d = JSON.parse(m.data); if (d.id && pending.has(d.id)) { pending.get(d.id)(d.result); pending.delete(d.id); } };
  await new Promise((r) => ws.onopen = r);
  await send("Page.enable");
  await send("Page.navigate", { url });
  const text = async () => {
    const r = await send("Runtime.evaluate", { expression: "(document.getElementById('o') || {}).textContent || ''" });
    return (r && r.result && r.result.value) || "";
  };
  if (done) {
    for (const until = Date.now() + Number(secs) * 1000; Date.now() < until; await sleep(250))
      if ((await text()).includes(done)) break;
  } else {
    await sleep(Number(secs) * 1000);
  }
  console.log(await text());
  ws.close();
  process.exit(0);
})().catch((e) => { console.log(String(e && e.message || e)); process.exit(1); });
