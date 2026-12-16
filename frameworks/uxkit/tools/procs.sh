# procs.sh -- sourced by UXKit's test runners: start and stop only the processes a runner started
# itself.  The machines that run these are shared, so a runner never kills by name or command-line
# pattern (pkill, killall, pgrep piped to kill): that would stop another job's browser, server or
# build.  check_runner_kills.sh enforces it.
#
#   port=$(ux_free_port 8981)        the port if nothing listens on it, else one the system picks
#   "$CHROME" ... & CHR="$CHR $!"    record each browser the runner starts
#   ux_kill_tree $SRV $CHR           stop those processes and everything they started

# ux_free_port P: P when nothing is bound to it, otherwise a free port.  A server left behind by an
# earlier run (or another job's) keeps its port; this run simply uses another one.
ux_free_port() {
  python3 -I - "$1" <<'EOF'
import socket, sys
def free(p):
    for host in ("", "127.0.0.1"):
        s = socket.socket()
        try:
            s.bind((host, p))
        except OSError:
            return False
        finally:
            s.close()
    return True
p = int(sys.argv[1])
if not free(p):
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
print(p)
EOF
}

# ux_tree PID...: those PIDs that are still running, and all their descendants (found by parent
# PID, never by name).
ux_tree() {
  ps -A -o pid= -o ppid= | awk -v roots=" $* " '
    { par[$1] = $2; seen[$1] = 1 }
    END {
      n = split(roots, r, " ")
      for (i = 1; i <= n; i++) if (r[i] in seen) keep[r[i]] = 1
      grew = 1
      while (grew) {
        grew = 0
        for (p in seen) if (!(p in keep) && (par[p] in keep)) { keep[p] = 1; grew = 1 }
      }
      for (p in keep) print p
    }'
}

# ux_kill_tree PID...: TERM each PID and its descendants, collected before any is signalled (a child
# whose parent has gone is re-parented and could no longer be found); KILL what is left after 2 s.
ux_kill_tree() {
  _ux_pids=$(ux_tree "$@")
  [ -n "$_ux_pids" ] || return 0
  kill $_ux_pids 2>/dev/null
  _ux_i=0
  while [ $_ux_i -lt 8 ]; do
    _ux_left=""
    for _ux_p in $_ux_pids; do kill -0 "$_ux_p" 2>/dev/null && _ux_left="$_ux_left $_ux_p"; done
    [ -n "$_ux_left" ] || return 0
    sleep 0.25
    _ux_i=$((_ux_i + 1))
  done
  kill -9 $_ux_left 2>/dev/null
  return 0
}
