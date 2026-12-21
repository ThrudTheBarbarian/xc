# run_test.py DIR — tests/wasm32/worker-io/app.xc (built to DIR/app.js and
# DIR/app.wasm) in headless Chrome, in worker mode (xccConfig.runLoop =
# "worker"), served with the isolation headers SharedArrayBuffer needs. The
# program waits on the loader's ring with a Url.fetch and a Bundle fetch in
# flight. Twice in one profile: the first fetches both from the server, the
# second has the Bundle resource from IndexedDB (no GET); a third sets the
# page's cap on what it hands the worker (xccConfig.asyncCap) below the
# resources' sizes, and both fail without hanging. Reads each page's
# output through benchmark/par/webgpu-run.js.
import http.server, os, shutil, subprocess, sys, tempfile, threading, time, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
DRIVER = os.path.join(HERE, "..", "..", "..", "..", "benchmark", "par", "webgpu-run.js")
CHROME = os.environ.get("CHROME", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
if not os.path.exists(CHROME):
    print("--- worker-io: skipped (no Chrome) ---")
    sys.exit(0)
www = tempfile.mkdtemp(prefix="worker-io-")
for f in ("app.js", "app.wasm"):
    shutil.copy(os.path.join(sys.argv[1], f), www)
open(os.path.join(www, "words.txt"), "wb").write(b"alpha\nbeta\n")
open(os.path.join(www, "hello.txt"), "wb").write(b"hello from the page\n")
hits = []

class H(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=www, **k)
    def end_headers(self):
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        super().end_headers()
    def do_GET(self):
        if self.path.endswith(".txt"):
            hits.append(self.path)
        super().do_GET()
    def log_message(self, *a):
        pass

srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
origin = "http://127.0.0.1:%d" % srv.server_address[1]
threading.Thread(target=srv.serve_forever, daemon=True).start()
probe = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
devtools = probe.server_address[1]
probe.server_close()
chrome = subprocess.Popen([CHROME, "--headless=new", "--remote-debugging-port=%d" % devtools,
                           "--user-data-dir=" + os.path.join(www, "profile"), "about:blank"],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
for _ in range(60):
    try:
        urllib.request.urlopen("http://127.0.0.1:%d/json/version" % devtools, timeout=1).read()
        break
    except OSError:
        time.sleep(0.5)
pages = 0
fails = []

def run(cap=0):
    global pages
    pages += 1
    page = "p%d.html" % pages
    with open(os.path.join(www, page), "w") as fh:
        fh.write('<!doctype html><html><body><pre id=o></pre><script>\n'
                 'globalThis.xccConfig = { runLoop: "worker"%s };\n'
                 'const o = document.getElementById("o");\n'
                 'globalThis.xccOut = (s) => { o.textContent += s + "\\n"; };\n'
                 '</script><script src="app.js"></script></body></html>\n'
                 % (", asyncCap: %d" % cap if cap else ""))
    r = subprocess.run(["node", DRIVER, str(devtools), "%s/%s" % (origin, page), "3"],
                       capture_output=True, text=True, timeout=120)
    return ";".join(sorted(l for l in r.stdout.splitlines() if l and not l.startswith(("LOG ", "ERR "))))

def expect(label, want, got):
    if want != got:
        fails.append("%s: want %r, got %r" % (label, want, got))

try:
    expect("first", "bundle: 200 11;done;fetch: 200 20;missing: 404", run())
    expect("first, GETs", ["/hello.txt", "/missing.txt", "/words.txt"], sorted(hits))
    hits.clear()
    expect("second", "bundle: 200 11;done;fetch: 200 20;missing: 404", run())
    expect("second, words.txt from IndexedDB", 0, hits.count("/words.txt"))
    # Over the cap (8 bytes): every answer has more bytes than that (the 404
    # has its page), so each fails (0); the Bundle resource, cached at 11
    # bytes, is not handed over, and its fetch fails too. Nothing hangs.
    expect("over the cap", "bundle: 0 0;done;fetch: 0 0;missing: 0", run(cap=8))
finally:
    chrome.terminate()
    chrome.wait()
    srv.shutdown()
    shutil.rmtree(www, ignore_errors=True)
for f in fails:
    print("FAIL worker-io: " + f)
if not fails:
    print("--- worker-io: pass ---")
sys.exit(1 if fails else 0)
