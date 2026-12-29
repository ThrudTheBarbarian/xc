# web-serve.py <port> <isolated 0|1> <dir> <token>: a static server for
# tests/ipc/web-browser.sh. With isolated 1 every answer carries the
# cross-origin-isolation headers (COOP same-origin, COEP require-corp); every
# answer carries Cross-Origin-Resource-Policy: cross-origin and
# Access-Control-Allow-Origin: *, so a page on one origin can embed a worker
# page on another (an iframe) and fetch its script to hash it. <token> comes
# back on every answer, so a caller can tell this server from another that
# already held the port. Port 0 lets the system choose one; it is printed.
import http.server, sys, functools

iso = sys.argv[2] == "1"
token = sys.argv[4] if len(sys.argv) > 4 else ""

class H(http.server.SimpleHTTPRequestHandler):
    def end_headers(self):
        if token:
            self.send_header("X-Page-Server", token)
        if iso:
            self.send_header("Cross-Origin-Opener-Policy", "same-origin")
            self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        self.send_header("Cross-Origin-Resource-Policy", "cross-origin")
        self.send_header("Access-Control-Allow-Origin", "*")
        super().end_headers()
    def log_message(self, *a):
        pass

srv = http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), functools.partial(H, directory=sys.argv[3]))
print("PORT", srv.server_address[1], flush=True)
srv.serve_forever()
