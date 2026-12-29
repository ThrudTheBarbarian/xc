#!/bin/bash
# web-node.sh — IPC on the web transport under Node (#1792, 7a): a worker
# program and a client program, each a wasm32 program in a thread of its
# own, brokered by the Node rig (support/wasm32/runtime/xcipc-node.js) over
# MessagePorts, with SharedBuffers as SharedArrayBuffers or, with --no-sab,
# as transferable ArrayBuffers.
#
#   W1  calls: blocking, one-way, asynchronous after main returns; the
#       worker's own error; the hello's version
#   W2  an older worker: unsupportedMethod, signatureMismatch, the rest work
#   W3  currentPeer: the client's origin (pid and euid are 0 on the web)
#   W4  executableHash: the worker script's SHA-256 accepted, another refused
#   W5  sameOrigin: the default passes; another origin is refused with the
#       reason
#   W6  a requirement the web has not (team) is refused with its reason
#   W7  size limits: the worker's and the client's, and the connection
#       carries on
#   W8  the worker exits in a call: the call fails, then onInterrupted,
#       then nothing serves; with the rig restarting it, the next call
#       reconnects
#   W9  a worker that refuses the client: the client hears it was refused,
#       the worker's log says why
#   W10 onClientGone after a client exits
#   W11 exitWhenIdle: the worker exits once its client has gone
#   W12 SharedBuffer: a large buffer arrives whole and read-only, the
#       sender's is empty; a buffer in a reply; a received buffer forwarded
#       again (in both backing modes: SharedArrayBuffer, transferred
#       ArrayBuffer)
#   W13 a malformed reply: decodeFailed
#
# XC names the compiler (default: $XCC, bin/osx/xcc-xc or bin/linux/xcc).
set -u
cd "$(dirname "$0")/../.." || exit 1
if [ -z "${XC:-}" ]; then
    if [ -n "${XCC:-}" ]; then XC="$XCC"
    elif [ "$(uname -s)" = Darwin ]; then XC=bin/osx/xcc-xc
    else XC=bin/linux/xcc; fi
fi
command -v node >/dev/null 2>&1 || { echo "SKIP ipc-web-node: no node"; exit 0; }
[ -x "$XC" ] || { echo "== ipc-web-node: FAILED: $XC is not built =="; exit 1; }
HOST=$(uname -s)

work=$(mktemp -d /tmp/xc-ipc-web.XXXXXX)
cleanup() { rm -rf "$work"; }
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

"$XC" -q -A wasm32 -H . -o "$work/worker.js" tests/ipc/web-worker.xc || { echo "== ipc-web-node: worker does not build =="; exit 1; }
"$XC" -q -A wasm32 -H . -o "$work/client.js" tests/ipc/web-client.xc || { echo "== ipc-web-node: client does not build =="; exit 1; }
worker="$work/worker.js.js"
client="$work/client.js.js"

name="org.example.webtest"
hash=$(node tests/ipc/web-rig.js --worker "$worker" --case print-hash)
chash=$(node tests/ipc/web-rig.js --worker "$client" --case print-hash)

fail=0
# expect <case> <actual>: the expected text on stdin
expect() {
    local got
    got=$(cat)
    if [ "$got" = "$2" ]; then echo "$1 ok"; else
        echo "$1 FAILED:"
        echo "  expected:"; printf '%s\n' "$got" | sed 's/^/    /'
        echo "  got:"; printf '%s\n' "$2" | sed 's/^/    /'
        fail=1
    fi
}

# run <timeout seconds> <rig options...> -- <client args...>
run() {
    local t=$1; shift
    local all=(node tests/ipc/web-rig.js --worker "$worker" --client "$client" --name "$name" "$@")
    if [ "$HOST" = Darwin ]; then
        perl -e 'alarm shift; exec @ARGV' "$t" "${all[@]}" 2>&1
    else
        timeout "$t" "${all[@]}" 2>&1
    fi
}

expect W1 "$(run 20 -- calls "$name")" <<'EOF'
add 42 (none)
echo hello! (none)
echo error: nothing to echo
notes 2
peer 1.0
async add 42 (none)
EOF

expect W2 "$(run 20 --worker-arg old -- older "$name")" <<'EOF'
older: IPC: the worker's WebCalc is 1.1 and has no 'notes'
older: IPC: 'echo' has a different signature in the worker
older: add 11; peer 1.1
EOF

expect W3 "$(run 20 -- caller "$name")" <<'EOF'
caller: the worker sees origin https://example.test, pid 0, euid 0 (none)
EOF

expect W4a "$(run 20 -- hash "$name" "$hash")" <<'EOF'
hash: add 3 (none)
EOF
zero=0000000000000000000000000000000000000000000000000000000000000000
expect W4b "$(run 20 -- hash "$name" "$zero")" <<EOF
hash: add 0 (IPC: the worker fails the requirement: its script's SHA-256 is $hash, not $zero)
EOF

expect W5a "$(run 20 -- origin "$name")" <<'EOF'
origin: add 3 (none)
EOF
expect W5b "$(run 20 --client-origin https://other.test -- origin "$name")" <<'EOF'
origin: add 0 (IPC: the worker fails the requirement: it is from https://example.test, not https://other.test)
EOF

expect W6 "$(run 20 -- otherreq "$name")" <<'EOF'
otherreq: IPC: the worker fails the requirement: IPCRequirement.team is not available on the web
EOF

expect W7 "$(run 20 --worker-arg small -- limits "$name")" <<'EOF'
limits: worker's tooLarge: IPC: the message is 2000166 bytes, more than the limit of 1048576
limits: client's: IPC: the call is 2000138 bytes, more than the limit of 1000000
limits: then add 3 (none)
EOF

expect W8a "$(run 20 -- events "$name")" <<'EOF'
events: before (2)
events: crash call: IPC: the worker exited or crashed during the call
events: interrupted
events: then add 0 (IPC: nothing serves 'org.example.webtest')
EOF
expect W8b "$(run 20 --restart -- events "$name")" <<'EOF'
events: before (2)
events: crash call: IPC: the worker exited or crashed during the call
events: interrupted
events: then add 5 (none)
EOF

# W9: the worker's log line and the client's arrive in either order.
out=$(run 20 --worker-arg deny -- refused "$name")
if printf '%s\n' "$out" | grep -qF "refused: IPC: the worker refused this program: it does not meet the worker's requirement" \
   && printf '%s\n' "$out" | grep -qF "IPC.serve('$name'): refused a client from https://example.test: its script's SHA-256 is $chash, not $zero"; then
    echo "W9 ok"
else
    echo "W9 FAILED:"; printf '%s\n' "$out" | sed 's/^/    /'; fail=1
fi

expect W10 "$(run 20 --case gonecount -- gonecount "$name")" <<'EOF'
add 7 (none)
gone: the worker saw a client go: yes (none)
EOF

expect W11 "$(run 20 --worker-arg idle --case idle -- add "$name")" <<'EOF'
add 7 (none)
worker exited when idle: yes
EOF

expect W12a "$(run 30 -- shm "$name")" <<'EOF'
shm: sum right, 4194304 bytes, read-only in the worker: yes (none); sender's now 0 bytes
shm: reply buffer 300000 bytes, ends 5 5, read-only yes (none)
EOF
expect W12b "$(run 30 --no-sab -- shm "$name")" <<'EOF'
shm: sum right, 4194304 bytes, read-only in the worker: yes (none); sender's now 0 bytes
shm: reply buffer 300000 bytes, ends 5 5, read-only yes (none)
EOF
expect W12c "$(run 30 -- relay "$name")" <<'EOF'
relay: 200000 bytes of 3s, sum right, read-only in the worker: yes (none)
EOF
expect W12d "$(run 30 --no-sab -- relay "$name")" <<'EOF'
relay: 200000 bytes of 3s, sum right, read-only in the worker: yes (none)
EOF

expect W13 "$(run 20 --corrupt 1 -- badframe "$name")" <<'EOF'
badframe: IPC: not an IPC message, or one past any limit
EOF

if [ $fail = 0 ]; then echo "== ipc-web-node: PASS"; exit 0; fi
echo "== ipc-web-node: FAILED =="
exit 1
