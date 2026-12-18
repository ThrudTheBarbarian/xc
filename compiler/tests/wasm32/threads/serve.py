import http.server, sys, functools
iso = sys.argv[2] == "1"
# The caller's token, returned in every answer, so it can tell this server
# from another that already held the port (this one then failed to bind).
token = sys.argv[4] if len(sys.argv) > 4 else ""
class H(http.server.SimpleHTTPRequestHandler):
    def end_headers(self):
        if token:
            self.send_header("X-Page-Server", token)
        if iso:
            self.send_header("Cross-Origin-Opener-Policy", "same-origin")
            self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        super().end_headers()
    def log_message(self, *a): pass
# Port 0 lets the system choose a free one; it is printed, for pages.sh.
srv = http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), functools.partial(H, directory=sys.argv[3]))
print("PORT", srv.server_address[1], flush=True)
srv.serve_forever()
