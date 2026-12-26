# run_test.py DIR — tests/wasm32/worker-ws/app.xc (built to DIR/app.js and
# DIR/app.wasm) in headless Chrome, in worker mode (xccConfig.runLoop =
# "worker"), served with the isolation headers SharedArrayBuffer needs. The
# same server answers a WebSocket on /echo, echoing each text and binary
# message. The program waits on the loader's ring with the socket and a
# Url.fetch in flight, and must see both echoes, the closing echo, and the
# fetch's answer. Reads the page's output through benchmark/par/webgpu-run.js.
import base64, hashlib, http.server, os, shutil, struct, subprocess, sys, tempfile, threading, time, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
DRIVER = os.path.join(HERE, "..", "..", "..", "..", "benchmark", "par", "webgpu-run.js")
CHROME = os.environ.get("CHROME", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
if not os.path.exists(CHROME):
    print("--- worker-ws: skipped (no Chrome) ---")
    sys.exit(0)
www = tempfile.mkdtemp(prefix="worker-ws-")
for f in ("app.js", "app.wasm"):
    shutil.copy(os.path.join(sys.argv[1], f), www)
open(os.path.join(www, "hello.txt"), "wb").write(b"hello from the page\n")
open(os.path.join(www, "p.html"), "w").write(
    '<!doctype html><html><body><pre id=o></pre><script>\n'
    'globalThis.xccConfig = { runLoop: "worker" };\n'
    'const o = document.getElementById("o");\n'
    'globalThis.xccOut = (s) => { o.textContent += s + "\\n"; };\n'
    '</script><script src="app.js"></script></body></html>\n')

def recv_exact(f, n):
    b = b""
    while len(b) < n:
        c = f.read(n - len(b))
        if not c:
            raise EOFError
        b += c
    return b

def ws_echo(rfile, wfile):
    while True:
        h = recv_exact(rfile, 2)
        op, ln = h[0] & 15, h[1] & 127
        if ln == 126:
            ln = struct.unpack(">H", recv_exact(rfile, 2))[0]
        elif ln == 127:
            ln = struct.unpack(">Q", recv_exact(rfile, 8))[0]
        mask = recv_exact(rfile, 4) if h[1] & 128 else b"\0\0\0\0"
        data = bytes(b ^ mask[i % 4] for i, b in enumerate(recv_exact(rfile, ln)))
        if op == 8:                      # close: answer it, then stop
            wfile.write(bytes([0x88, len(data)]) + data)
            wfile.flush()
            return
        if op in (1, 2):
            hdr = bytes([0x80 | op]) + (bytes([len(data)]) if len(data) < 126 else bytes([126]) + struct.pack(">H", len(data)))
            wfile.write(hdr + data)
            wfile.flush()

class H(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=www, **k)
    def end_headers(self):
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        super().end_headers()
    def do_GET(self):
        if self.path == "/echo" and self.headers.get("Upgrade", "").lower() == "websocket":
            key = self.headers["Sec-WebSocket-Key"]
            acc = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
            self.send_response_only(101)
            self.send_header("Upgrade", "websocket")
            self.send_header("Connection", "Upgrade")
            self.send_header("Sec-WebSocket-Accept", acc)
            http.server.BaseHTTPRequestHandler.end_headers(self)
            try:
                ws_echo(self.rfile, self.wfile)
            except (EOFError, ConnectionError):
                pass
            self.close_connection = True
            return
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
fails = []
try:
    r = subprocess.run(["node", DRIVER, str(devtools), "%s/p.html" % origin, "4"],
                       capture_output=True, text=True, timeout=120)
    got = ";".join(sorted(l for l in r.stdout.splitlines() if l and not l.startswith(("LOG ", "ERR "))))
    want = "done;fetch: 200 20;ws binary: 3 bytes;ws closed: 1000;ws text: bye;ws text: hello"
    if got != want:
        fails.append("want %r, got %r" % (want, got))
finally:
    chrome.terminate()
    chrome.wait()
    srv.shutdown()
    shutil.rmtree(www, ignore_errors=True)
for f in fails:
    print("FAIL worker-ws: " + f)
if not fails:
    print("--- worker-ws: pass ---")
sys.exit(1 if fails else 0)
