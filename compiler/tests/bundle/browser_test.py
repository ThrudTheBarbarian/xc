# browser_test.py DIR — Bundle's IndexedDB cache in a browser (#1764): DIR
# holds fetch.js and fetch.wasm, tests/bundle/fetch.xc built for wasm32.
# Serves them and the resources from a local server on an OS-chosen port
# (counting the resources' GETs), runs headless Chrome with one profile for
# every page (so IndexedDB lasts from page to page, as for a returning
# visitor), and loads one page per case, reading its output through
# benchmark/par/webgpu-run.js. Checks that a resource is fetched once and then
# answered from IndexedDB, a matching SHA-256 is answered from it, a wrong one
# answers 600 and leaves the good copy, a 404 answers 404, and two requests
# at once make one fetch.
import hashlib, http.server, os, shutil, subprocess, sys, tempfile, threading, time, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
DRIVER = os.path.join(HERE, "..", "..", "..", "benchmark", "par", "webgpu-run.js")
CHROME = os.environ.get("CHROME", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
if not os.path.exists(CHROME):
    print("--- bundle-browser: skipped (no Chrome) ---")
    sys.exit(0)
www = tempfile.mkdtemp(prefix="bundle-browser-")
for f in ("fetch.js", "fetch.wasm"):
    shutil.copy(os.path.join(sys.argv[1], f), www)
WORDS = b"alpha\nbeta\n"
open(os.path.join(www, "words.txt"), "wb").write(WORDS)
open(os.path.join(www, "slow.txt"), "wb").write(b"slowly\n")
hits = []

class H(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=www, **k)
    def do_GET(self):
        if self.path.endswith(".txt"):
            hits.append(self.path)
        if self.path == "/slow.txt":
            time.sleep(1)
        super().do_GET()
    def log_message(self, *a):
        pass

srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
origin = "http://127.0.0.1:%d" % srv.server_address[1]
threading.Thread(target=srv.serve_forever, daemon=True).start()
dt = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)       # a free port for DevTools
devtools = dt.server_address[1]
dt.server_close()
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

def run(case, sha="", want=1):
    global pages
    pages += 1
    page = "p%d.html" % pages
    with open(os.path.join(www, page), "w") as fh:
        fh.write('<!doctype html><html><body><pre id=o></pre><script>\n'
                 'globalThis.xccEnv = { XCC_TEST_BASE: "%s", XCC_TEST_CASE: "%s", XCC_TEST_SHA: "%s" };\n'
                 'const o = document.getElementById("o");\n'
                 'globalThis.xccOut = (s) => { o.textContent += s + "\\n"; };\n'
                 '</script><script src="fetch.js"></script></body></html>\n' % (origin, case, sha))
    r = subprocess.run(["node", DRIVER, str(devtools), "%s/%s" % (origin, page), str(want)],
                       capture_output=True, text=True, timeout=120)
    return ";".join(sorted(l for l in r.stdout.splitlines() if l and not l.startswith(("LOG ", "ERR "))))

def expect(label, want, got):
    if want != got:
        fails.append("%s: want %r, got %r" % (label, want, got))

try:
    sha = hashlib.sha256(WORDS).hexdigest()
    expect("fetch", "fetch: 200 11 alpha", run("fetch"))
    expect("fetch, one GET", 1, hits.count("/words.txt"))
    hits.clear()
    expect("from IndexedDB", "fetch: 200 11 alpha", run("fetch"))
    expect("from IndexedDB, no GET", 0, hits.count("/words.txt"))
    expect("sha-ok from IndexedDB", "sha-ok: 200 11 alpha", run("sha-ok", sha))
    expect("sha-ok, no GET", 0, hits.count("/words.txt"))
    expect("sha-bad", "sha-bad: 600 -", run("sha-bad"))
    expect("sha-bad, one GET", 1, hits.count("/words.txt"))
    hits.clear()
    expect("good copy kept", "fetch: 200 11 alpha", run("fetch"))
    expect("good copy kept, no GET", 0, hits.count("/words.txt"))
    expect("missing", "missing: 404 -", run("missing"))
    expect("twice", "first: 200 7 slowly;second: 200 7 slowly", run("twice", want=2))
    expect("twice, one GET", 1, hits.count("/slow.txt"))
finally:
    chrome.terminate()
    chrome.wait()
    srv.shutdown()
    shutil.rmtree(www, ignore_errors=True)
for f in fails:
    print("FAIL bundle-browser: " + f)
if not fails:
    print("--- bundle-browser: pass ---")
sys.exit(1 if fails else 0)
