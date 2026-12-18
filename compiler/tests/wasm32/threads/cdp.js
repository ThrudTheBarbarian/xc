// cdp.js <url> <seconds> <debug-port> [<done>]: load a page in a running
// headless Chrome and print the text of #o: after <seconds> of real time, or,
// given <done>, as soon as #o contains it (at most <seconds>).
//
// Chrome is started just before this runs, and under load its debugging port
// can take longer to answer than the caller waited: the connection is tried
// again until it answers, up to 60 s, rather than failing at once (the page
// then printed nothing, and the run looked like the program's failure).
//
// What went wrong, when something did, goes to the file PAGE_DIAG names (set
// by pages.sh's page_read), never into the page's text, which callers compare:
// a navigation error, the page's console errors and warnings, an exception it
// or one of its workers did not catch, a crashed renderer, and whether <done>
// came, after how long.
const [url, secs, port, done] = process.argv.slice(2);
const fs = require("fs");
const diagFile = process.env.PAGE_DIAG;
const t0 = Date.now();
const diag = (s) => { if (diagFile) fs.appendFileSync(diagFile, `[${((Date.now() - t0) / 1000).toFixed(1)}s] ${s}\n`); };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const show = (args) => (args || []).map((a) => a.value !== undefined ? String(a.value) : (a.description || a.type)).join(" ");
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
  diag(`connected to Chrome on port ${port}`);
  const ws = new WebSocket(list.webSocketDebuggerUrl);
  let id = 0; const pending = new Map();
  const send = (method, params = {}, sessionId) => new Promise((res) => {
    const i = ++id; pending.set(i, res);
    ws.send(JSON.stringify(sessionId ? { id: i, method, params, sessionId } : { id: i, method, params }));
  });
  const where = (d) => d.sessionId ? "worker" : "page";
  ws.onmessage = (m) => {
    const d = JSON.parse(m.data);
    if (d.id && pending.has(d.id)) { pending.get(d.id)(d.result || { error: d.error }); pending.delete(d.id); return; }
    const p = d.params || {};
    if (d.method === "Runtime.exceptionThrown") {
      const x = p.exceptionDetails || {};
      diag(`${where(d)} exception: ${(x.exception && x.exception.description) || x.text}`);
    } else if (d.method === "Runtime.consoleAPICalled" && ["error", "warning", "assert"].includes(p.type)) {
      diag(`${where(d)} console.${p.type}: ${show(p.args)}`);
    } else if (d.method === "Log.entryAdded" && ["error", "warning"].includes(p.entry.level)) {
      diag(`browser ${p.entry.level} (${p.entry.source}): ${p.entry.text}${p.entry.url ? " " + p.entry.url : ""}`);
    } else if (d.method === "Inspector.targetCrashed") {
      diag("the page's renderer crashed");
    } else if (d.method === "Target.attachedToTarget") {
      // A worker the page started: its console and exceptions too.
      send("Runtime.enable", {}, p.sessionId);
    }
  };
  await new Promise((r) => ws.onopen = r);
  await send("Runtime.enable");
  await send("Log.enable");
  await send("Inspector.enable");
  await send("Target.setAutoAttach", { autoAttach: true, waitForDebuggerOnStart: false, flatten: true });
  await send("Page.enable");
  const nav = await send("Page.navigate", { url });
  if (nav && nav.errorText) diag(`navigation to ${url} failed: ${nav.errorText}`);
  const text = async () => {
    const r = await send("Runtime.evaluate", { expression: "(document.getElementById('o') || {}).textContent || ''" });
    return (r && r.result && r.result.value) || "";
  };
  if (done) {
    let seen = false;
    for (const until = Date.now() + Number(secs) * 1000; Date.now() < until; await sleep(250))
      if ((await text()).includes(done)) { seen = true; break; }
    diag(seen ? `'${done.trim()}' came` : `'${done.trim()}' did not come within ${secs} s`);
  } else {
    await sleep(Number(secs) * 1000);
  }
  console.log(await text());
  ws.close();
  process.exit(0);
})().catch((e) => { diag(`client error: ${String(e && e.message || e)}`); console.log(String(e && e.message || e)); process.exit(1); });
