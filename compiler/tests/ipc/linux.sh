#!/bin/bash
# linux.sh — IPC between two processes on Linux, over a Unix-domain socket:
# a worker started by this script (XC_IPC_SERVE names its service) and a
# client that connects to it.
#
#   L1  calls: sync and async, a remote error, one-way notes, the hello's version
#   L2  the worker sees the client's process and user (IPC.currentPeer)
#   L3  executableHash: the worker's own SHA-256 is accepted, another refused
#   L4  installedAt: a path the worker is not refuses it
#   L5  a requirement Linux has not (team) refuses with the reason
#   L6  onClientGone after a client exits
#   L7  size limits: the worker's and the client's, and the connection carries on
#   L8  a crash mid-call: the call fails, then onInterrupted, then nothing serves
#   L9  an older worker: unsupported and changed methods, the rest still work
#   L10 a worker that refuses the client: the client hears it was refused,
#       the worker's log says why
#   L11 exitWhenIdle: the worker exits once its client has gone
#   L12 a worker started on demand for a socket another process listens on
#       (systemd-socket-activate, as systemd does it): the client checks the
#       process that answers, not the one that listened
#   L13 IPC.install as a systemd user service (where there is a user session):
#       installed, the first call starts the worker (the recorded SHA-256 is
#       the client's default requirement), a crash and the next call reaches
#       a new worker, exitWhenIdle and a new start, uninstall
#   L14 SharedBuffer: a large buffer arrives whole and read-only, the sender's
#       is empty after the send; a sender that kept a writable alias cannot
#       change what the worker sees; a buffer in the reply
#   L15 secret SharedBuffer: a secret buffer arrives in the worker's secret
#       storage, read-only; the reply's is secret storage too, a copy is
#       secret and writable; a plain buffer stays plain
#
# XC names the compiler (default bin/linux/xcc). XC_IPC_PREBUILT names a
# directory holding worker and linux-client built elsewhere, for a host
# without the compiler.
set -u
cd "$(dirname "$0")/../.." || exit 1
XC=${XC:-bin/linux/xcc}
PRE=${XC_IPC_PREBUILT:-}
[ "$(uname -s)" = Linux ] || { echo "SKIP ipc-linux: not Linux"; exit 0; }
[ -n "$PRE" ] || [ -x "$XC" ] || { echo "== ipc-linux: FAILED: $XC is not built =="; exit 1; }

work=$(mktemp -d /tmp/xc-ipc-linux.XXXXXX)
# Where a worker listens, as IPCUnix.socketDir says: <runtime dir>/xc-ipc,
# the runtime dir being $XDG_RUNTIME_DIR, else /run/user/<uid> when it is
# there and ours (a process cron started has no XDG_RUNTIME_DIR), else
# /tmp/xc-ipc-<uid>.
rundir="${XDG_RUNTIME_DIR:-}"
if [ -z "$rundir" ] && [ -d "/run/user/$(id -u)" ] && [ -O "/run/user/$(id -u)" ]; then rundir="/run/user/$(id -u)"; fi
if [ -n "$rundir" ]; then sockdir="$rundir/xc-ipc"; else sockdir="/tmp/xc-ipc-$(id -u)"; fi
name="org.compile-xc.test.ipc$$-$RANDOM"
wpid=""
stopworker() {
    [ -n "$wpid" ] && kill "$wpid" 2>/dev/null && wait "$wpid" 2>/dev/null
    wpid=""
}
installed=no
cleanup() {
    [ $installed = yes ] && "$work/client" uninstall "$name" > /dev/null 2>&1
    stopworker
    rm -f "$sockdir/$name.sock"
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

# Waits, up to 30 s, for the socket at $1 and, when $2 is given, for that
# line in the listener's output: a fixed or short wait lost the race under a
# loaded gate host, where the client found nothing serving the name. Stops
# the run with what it saw when the time is up.
waitsock() {
    local s=$1 line=${2:-}
    for i in $(seq 1 300); do
        if [ -S "$s" ] && { [ -z "$line" ] || grep -q "$line" "$work/w.log" 2>/dev/null; }; then return 0; fi
        sleep 0.1
    done
    local alive=no; kill -0 "$wpid" 2>/dev/null && alive=yes
    echo "== ipc-linux: FAILED: no socket listening at $s after 30 s (process running: $alive; its output: $(head -c 300 "$work/w.log")) =="; exit 1
}

# Starts the worker with these arguments and waits for its socket.
startworker() {
    stopworker
    XC_IPC_SERVE="$name" "$work/worker" "$name" "$@" > "$work/w.log" 2>&1 &
    wpid=$!
    sock="$sockdir/$name.sock"
    waitsock "$sock"
}
run() {     # run <timeout seconds> <client args...>
    local t=$1; shift
    timeout "$t" "$work/client" "$@" 2>&1
}
fail=0
expect() {  # expect <case> <expected> <actual>
    if [ "$2" = "$3" ]; then echo "$1 ok"; else
        local e g n=1
        while IFS= read -r e && IFS= read -r g <&3; do [ "$e" = "$g" ] || break; n=$((n+1)); done < <(printf '%s\n' "$2") 3< <(printf '%s\n' "$3")
        echo "$1 FAILED: line $n: expected \"$(printf '%s\n' "$2" | sed -n "${n}p")\", got \"$(printf '%s\n' "$3" | sed -n "${n}p")\""
        echo "  expected:"; printf '%s\n' "$2" | sed 's/^/    /'
        echo "  got:"; printf '%s\n' "$3" | sed 's/^/    /'
        fail=1
    fi
}

ns="$work/client.ns"
if [ -n "$PRE" ]; then
    cp "$PRE/worker" "$work/worker" && cp "$PRE/linux-client" "$work/client" || { echo "== ipc-linux: no programs in $PRE =="; exit 1; }
    [ -f "$PRE/client.ns" ] && cp "$PRE/client.ns" "$ns" || ns=""
else
    "$XC" -q -o "$work/worker" tests/ipc/worker.xc || { echo "== ipc-linux: worker does not build =="; exit 1; }
    "$XC" -q -o "$work/client" tests/ipc/linux-client.xc || { echo "== ipc-linux: client does not build =="; exit 1; }
    "$XC" -q -D SEAL_PLAIN -o "$ns" tests/ipc/linux-client.xc || { echo "== ipc-linux: client.ns does not build =="; exit 1; }
fi

startworker
expect L1 "add 42 (none)
echo hello! (none)
echo error: nothing to echo
notes 2
async add 42 (none)
peer 1.4" "$(run 30 calls "$name")"
expect L2 "caller: the worker sees this process: yes, this user: yes (none)" "$(run 30 caller "$name")"
h=$(sha256sum "$work/worker" | cut -d' ' -f1)
expect L3 "hash: add 3 (none)" "$(run 30 hash "$name" "$h")"
expect L3 "hash: add 0 (IPC: the worker fails the requirement: its executable's SHA-256 is $h, not 1111111111111111111111111111111111111111111111111111111111111111)" \
    "$(run 30 hash "$name" 1111111111111111111111111111111111111111111111111111111111111111)"
expect L4 "at: add 0 (IPC: the worker fails the requirement: it is not the program at /bin/sh)" "$(run 30 at "$name" /bin/sh)"
expect L5 "none: IPC: the worker fails the requirement: IPCRequirement.team is not available on Linux" "$(run 30 none "$name")"
expect L6 "gone: the worker saw a client go: yes (none)" "$(run 30 gonecount "$name")"
expect L7 "limits: worker's tooLarge: IPC: the message is 2000135 bytes, more than the limit of 1048576
limits: client's: IPC: the call is 2000135 bytes, more than the limit of 1000000
limits: then add 3 (none)" "$(run 60 limits "$name")"
expect L8 "events: crash call: IPC: the worker exited or crashed during the call
events: interrupted
events: then add (IPC: nothing serves '$name')" "$(run 60 events "$name")"
wait "$wpid" 2>/dev/null; wpid=""

startworker old
expect L9 "older: IPC: the worker's Calc is 1.1 and has no 'notes'
older: IPC: 'echo' has a different signature in the worker
older: add 11; peer 1.1" "$(run 30 older "$name")"

startworker deny
expect L10 "refused: IPC: the worker refused this program: it does not meet the worker's requirement" "$(run 30 refused "$name")"
if grep -q "refused a client (pid [0-9]*): its executable's SHA-256 is " "$work/w.log"; then echo "L10 ok"
else echo "L10 FAILED: the worker's log does not say why: $(head -c 300 "$work/w.log")"; fail=1; fi

startworker idle
expect L11 "caller: the worker sees this process: yes, this user: yes (none)" "$(run 30 caller "$name")"
gone=no
for i in $(seq 1 120); do kill -0 "$wpid" 2>/dev/null || { gone=yes; break; }; sleep 0.25; done
if [ $gone = yes ]; then echo "L11 ok"; wpid=""; else echo "L11 FAILED: the idle worker still runs 30 s after its client left"; fail=1; fi

startworker
expect L14 "shm: sum right, 67108864 bytes, read-only in the worker: yes (none); sender's now 0 bytes
shm: alias made; kept 1048576 bytes; after the sender wrote through it the worker sees 1 and 1
shm: reply buffer 300000 bytes, ends 5 5, read-only yes (none)" "$(run 60 shm "$name")"
l15="seal: worker's argument secret 1, read-only 1; reply secret 1, read-only 1 (none)
seal: reply 4 bytes, plaintext ABC!
seal: sender's now 0 bytes, bytes null
seal: copy secret 1, writable 1
seal: plain parameter stays plain: worker secret 0, sender's now 0 bytes, bytes null (none)"
if [ -n "$ns" ]; then
    l15="$l15
sealsig: IPC: 'seal' has a different signature in the worker"
    expect L15 "$l15" "$(run 60 seal "$name"; timeout 30 "$ns" sealsig "$name" 2>&1)"
else
    expect L15 "$l15" "$(run 60 seal "$name")"
fi
# the worker's copy of a held secret buffer is locked in memory, and let go
"$work/client" lock "$name" > "$work/lock.out" 2>&1 &
lpid=$!
held=no
for i in $(seq 1 100); do grep -q "lock: held" "$work/lock.out" && { held=yes; break; }; sleep 0.05; done
vlck=$(awk '/^VmLck:/ {print $2}' /proc/$wpid/status 2>/dev/null || echo 0)
wait "$lpid"
vlck2=$vlck
for i in $(seq 1 100); do vlck2=$(awk '/^VmLck:/ {print $2}' /proc/$wpid/status 2>/dev/null || echo 0); [ "${vlck2:-0}" -lt 100 ] && break; sleep 0.05; done
if [ $held = yes ] && [ "${vlck:-0}" -ge 2048 ] && [ "${vlck2:-0}" -lt 100 ] && grep -q "lock: released 2097152 (none)" "$work/lock.out"; then
    echo "L15 ok (worker's locked pages: ${vlck} kB while held, ${vlck2} kB after)"
else
    echo "L15 FAILED: worker's VmLck ${vlck:-?} kB while held, ${vlck2:-?} kB after; $(head -3 "$work/lock.out" 2>/dev/null)"; fail=1
fi

if command -v systemd-socket-activate > /dev/null 2>&1; then
    stopworker
    sock="$sockdir/$name.sock"
    rm -f "$sock"
    systemd-socket-activate -l "$sock" "$work/worker" "$name" > "$work/w.log" 2>&1 &
    wpid=$!
    # The socket, and systemd-socket-activate saying it listens on it: the
    # worker starts on the first connection.
    waitsock "$sock" "Listening on"
    expect L12 "hash: add 3 (none)" "$(run 30 hash "$name" "$h")"
    expect L12 "caller: the worker sees this process: yes, this user: yes (none)" "$(run 30 caller "$name")"
else
    echo "SKIP-IPC-LINUX L12: no systemd-socket-activate"
fi

stopworker
if [ -n "$rundir" ] && XDG_RUNTIME_DIR="$rundir" systemctl --user show-environment > /dev/null 2>&1; then
    rm -f "$sockdir/$name.sock"
    installed=yes
    expect L13 "installed" "$(run 60 install "$name" "$work/worker" "$name")"
    expect L13 "status installed" "$(run 30 status "$name")"
    expect L13 "add 42 (none)
echo hello! (none)
echo error: nothing to echo
notes 2
async add 42 (none)
peer 1.4" "$(run 60 calls "$name")"
    expect L13 "status running" "$(run 30 status "$name")"
    expect L13 "crash: IPC: the worker exited or crashed during the call
after: add 7 (none), new process yes" "$(run 60 restarted "$name")"
    expect L13 "installed" "$(run 60 install "$name" "$work/worker" "$name" idle)"
    p1=$(run 30 pid "$name" | cut -d' ' -f1)
    st=""
    for i in $(seq 1 120); do st=$(run 30 status "$name"); [ "$st" = "status installed" ] && break; sleep 0.25; done
    expect L13 "status installed" "$st"
    p2=$(run 30 pid "$name" | cut -d' ' -f1)
    if [ -n "$p1" ] && [ -n "$p2" ] && [ "$p1" != "$p2" ] && [ "$p2" -gt 0 ] 2>/dev/null; then echo "L13 ok"
    else echo "L13 FAILED: after its idle exit the worker did not start again ($p1, then $p2)"; fail=1; fi
    expect L13 "uninstalled" "$(run 60 uninstall "$name")"
    installed=no
    expect L13 "status notInstalled" "$(run 30 status "$name")"
    u="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
    if [ ! -e "$u/$name.socket" ] && [ ! -e "$u/$name.service" ]; then echo "L13 ok"
    else echo "L13 FAILED: uninstall left its units in $u"; fail=1; fi
else
    echo "SKIP-IPC-LINUX L13: no systemd user session (loginctl enable-linger)"
fi

if [ $fail = 0 ]; then echo "== ipc-linux: all passed =="; else echo "== ipc-linux: FAILED =="; fi
exit $fail
