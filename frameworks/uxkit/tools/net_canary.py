# net_canary.py -- stands in for the network in the HTML view gates: listens on ADDR PORT and writes
# one line per connection to stdout ("connect"), then the request line if one comes, and answers 404.
# A connection with no request (a preconnect) is logged as well, which an HTTP server's log is not.
#   python3 -I tools/net_canary.py ADDR PORT
import socket, sys, threading
addr, port = sys.argv[1], int(sys.argv[2])
s = socket.socket(socket.AF_INET6 if ":" in addr else socket.AF_INET)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind((addr, port))
s.listen(16)
def serve(c):
    try:
        c.settimeout(3)
        line = c.recv(4096).split(b"\r\n", 1)[0]
        if line:
            print("request " + line.decode("latin-1"), flush=True)
            c.sendall(b"HTTP/1.0 404 Not Found\r\nContent-Length: 0\r\n\r\n")
    except OSError:
        pass
    finally:
        c.close()
while True:
    c, _ = s.accept()
    print("connect", flush=True)
    threading.Thread(target=serve, args=(c,), daemon=True).start()
