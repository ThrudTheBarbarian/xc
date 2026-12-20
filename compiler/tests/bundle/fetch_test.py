# fetch_test.py BIN — (BIN may be a wasm32 build's .js, run with node) the checks of tests/bundle/fetch.sh (#1764), in Python
# so that they run alike on macOS, Linux and Windows: BIN is fetch.xc built
# for this machine. A local HTTP server (an OS-chosen port, on a thread of
# this process) serves words.txt and slow.txt (answered after a second, so two
# requests for it overlap) and counts the GETs; the cache and the installed
# resources are scratch directories. Prints "--- bundle-fetch: pass ---" or
# the failures, and exits 0 or 1.
import hashlib, http.server, os, shutil, subprocess, sys, tempfile, threading, time

BIN = os.path.abspath(sys.argv[1])
CMD = ["node", BIN] if BIN.endswith(".js") else [BIN]     # wasm32 under Node
W = tempfile.mkdtemp(prefix="bundle-fetch-")
www, root, cache = (os.path.join(W, d) for d in ("www", "root", "cache"))
for d in (www, root, cache):
    os.makedirs(d)
WORDS = b"alpha\nbeta\n"
open(os.path.join(www, "words.txt"), "wb").write(WORDS)
open(os.path.join(www, "slow.txt"), "wb").write(b"slowly\n")
open(os.path.join(root, "here.txt"), "wb").write(b"installed\n")
hits = []

class H(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=www, **k)
    def do_GET(self):
        hits.append(self.path)
        if self.path == "/slow.txt":
            time.sleep(1)
        super().do_GET()
    def log_message(self, *a):
        pass

srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
port = srv.server_address[1]
threading.Thread(target=srv.serve_forever, daemon=True).start()
fails = []
warn = []

def run(*args):
    env = dict(os.environ, XCC_CACHE_DIR=cache, XCC_BUNDLE_ROOT=root)
    p = subprocess.run(CMD + ["http://127.0.0.1:%d" % port] + list(args), env=env,
                       capture_output=True, text=True, timeout=60)
    lines = [l.rstrip("\r") for l in p.stdout.splitlines()]
    # natively Log writes "warning: …" to stdout; on wasm32 it is console.warn
    warn[:] = [l for l in lines if l.startswith("warning: ")] + p.stderr.splitlines()
    return ";".join(sorted(l for l in lines if l and not l.startswith("warning: ")))

def expect(label, want, got):
    if want != got:
        fails.append("%s: want %r, got %r" % (label, want, got))

def count(path):
    return hits.count(path)

def kept(prefix):
    return [f for f in os.listdir(cache) if f.startswith(prefix)]

expect("local", "local: 200 10 installed", run("local"))
expect("local, no fetch", 0, count("/words.txt"))
expect("fetch", "fetch: 200 11 alpha", run("fetch"))
expect("fetch, one GET", 1, count("/words.txt"))
names = kept("words-")
expect("fetch, kept", True, len(names) == 1 and len(names[0]) == len("words-") + 16 + len(".txt"))
expect("missing", "missing: 404 -", run("missing"))
expect("missing, nothing kept", [], kept("nothing-"))
sha = hashlib.sha256(WORDS).hexdigest().upper()
expect("sha-ok", "sha-ok: 200 11 alpha", run("sha-ok", sha))
for f in kept("words-"):
    os.remove(os.path.join(cache, f))
hits.clear()
expect("sha-bad", "sha-bad: 600 -", run("sha-bad"))
expect("sha-bad, warned", True, any("do not match the SHA-256" in w for w in warn))
expect("sha-bad, nothing kept", [], kept("words-"))
expect("sha-bad, one GET", 1, count("/words.txt"))
expect("fetch again", "fetch: 200 11 alpha", run("fetch"))
open(os.path.join(cache, kept("words-")[0]), "wb").write(b"damaged\n")
hits.clear()
expect("damaged, sha fetches again", "sha-ok: 200 11 alpha", run("sha-ok", sha))
expect("damaged, one GET", 1, count("/words.txt"))
hits.clear()
expect("twice", "first: 200 7 slowly;second: 200 7 slowly", run("twice"))
expect("twice, one GET", 1, count("/slow.txt"))
srv.shutdown()
srv.server_close()
expect("cache, server gone", "fetch: 200 11 alpha", run("fetch"))
expect("no server", "missing: 0 -", run("missing"))
expect("no temporary files", [], [f for f in os.listdir(cache) if "tmp" in f])
shutil.rmtree(W, ignore_errors=True)
for f in fails:
    print("FAIL bundle-fetch: " + f)
if not fails:
    print("--- bundle-fetch: pass ---")
sys.exit(1 if fails else 0)
