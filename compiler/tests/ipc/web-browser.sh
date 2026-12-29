#!/bin/bash
# web-browser.sh — IPC on the web in a browser (#1792, 7b): the page's
# broker (support/wasm32/runtime/xcipc-page.js) with a worker program in a
# Web Worker on the same origin, and in an iframe served from another origin
# (its own page, headers and loader), driven in headless Chrome. The client
# program is tests/ipc/web-client.xc on a page's own worker; the worker
# program is tests/ipc/web-worker.xc.
#
#   B1  calls: blocking, one-way, asynchronous after main returns; the
#       worker's own error; the hello's version
#   B2  an older worker: unsupportedMethod, signatureMismatch, the rest work
#   B3  currentPeer: the client's origin (pid and euid are 0 on the web)
#   B4  executableHash: the worker script's SHA-256 accepted, an SRI
#       integrity value accepted, another hash refused
#   B5  sameOrigin: the default passes on the same origin
#   B6  a worker in an iframe on another origin: calls
#   B7  the iframe worker's script hashed (fetched across origins) and
#       checked
#   B8  SharedBuffer across origins: 4 MiB read-only in the worker, a buffer
#       in the reply
#   B9  the iframe worker refused by sameOrigin: the reason names both origins
#   B10 a worker that refuses the client: the client hears it was refused,
#       the worker's log says why
#   B11 the worker crashes in a call: the call fails, onInterrupted, the
#       next call starts the worker again
#   B12 with restarts off: the next call says nothing serves
#   B13 onClientGone after a client closes its connection
#   B14 exitWhenIdle: the worker exits once its client has gone
#   B15 a page that is not cross-origin isolated: the refusal names the two
#       headers and the ipc page's web section
#
# XC names the compiler (default: $XCC, bin/osx/xcc-xc or bin/linux/xcc).
# CHROME names the browser (skipped when absent or when there is no node).
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
if [ -z "${XC:-}" ]; then
    if [ -n "${XCC:-}" ]; then XC="$XCC"; else XC="bin/$PLAT/xcc-xc"; fi
fi
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
command -v node >/dev/null 2>&1 || { echo "SKIP ipc-web-browser: no node"; exit 0; }
[ -x "$CHROME" ] || { echo "SKIP ipc-web-browser: no Chrome"; exit 0; }
[ -x "$XC" ] || { echo "== ipc-web-browser: FAILED: $XC is not built =="; exit 1; }
export CHROME
. tests/wasm32/threads/pages.sh

WORK=$(mktemp -d "${TMPDIR:-/tmp}/ipcweb.XXXXXX")
fail=0
finish() { page_stop; rm -rf "$WORK"; }
trap finish EXIT
trap 'exit 1' INT TERM HUP

mkdir -p "$WORK/site" "$WORK/far"
"$XC" -q -A wasm32 -H . -o "$WORK/site/worker.js" tests/ipc/web-worker.xc || { echo "== ipc-web-browser: worker does not build =="; exit 1; }
"$XC" -q -A wasm32 -H . -o "$WORK/site/client.js" tests/ipc/web-client.xc || { echo "== ipc-web-browser: client does not build =="; exit 1; }
cp "$WORK/site/worker.js.js" "$WORK/site/worker.js.wasm" "$WORK/far/"
cp tests/ipc/web-iframe-worker.html "$WORK/far/iframe-worker.html"
cp tests/ipc/web-client.html "$WORK/site/client.html"
cp support/wasm32/runtime/xcipc-page.js "$WORK/site/"
cp support/wasm32/runtime/xcipc-page.js "$WORK/far/"

# start_server <iso 0|1> <dir> <log>: a server on a free port; SERVER_PORT.
start_server() {
    local iso=$1 dir=$2 log=$3 tok="web-$$-$RANDOM-$RANDOM" pid k p
    python3 tests/ipc/web-serve.py 0 "$iso" "$dir" "$tok" > "$log" 2>&1 &
    pid=$!
    PAGE_PIDS="$PAGE_PIDS $pid"
    for k in $(seq 1 120); do
        p=$(sed -n 's/^PORT //p' "$log" | head -1)
        if [ -n "$p" ] && curl -s -D - -o /dev/null "http://127.0.0.1:$p/" 2>/dev/null | grep -q "X-Page-Server: $tok"; then
            SERVER_PORT=$p; return 0
        fi
        kill -0 "$pid" 2>/dev/null || { echo "web-browser.sh: a server for $dir exited" >&2; return 1; }
        sleep 0.25
    done
    echo "web-browser.sh: a server for $dir did not answer" >&2
    return 1
}
start_server 1 "$WORK/site" "$WORK/s1.log" && SITE=$SERVER_PORT || exit 1
start_server 1 "$WORK/far" "$WORK/s2.log" && FAR=$SERVER_PORT || exit 1
start_server 0 "$WORK/site" "$WORK/s3.log" && PLAIN=$SERVER_PORT || exit 1
O_SITE="http://127.0.0.1:$SITE"
O_FAR="http://127.0.0.1:$FAR"

hash=$(node -e 'const c=require("crypto"),f=require("fs");console.log(c.createHash("sha256").update(f.readFileSync(process.argv[1])).digest("hex"))' "$WORK/site/worker.js.js")
chash=$(node -e 'const c=require("crypto"),f=require("fs");console.log(c.createHash("sha256").update(f.readFileSync(process.argv[1])).digest("hex"))' "$WORK/site/client.js.js")
sri=$(node -e 'console.log("sha256-"+Buffer.from(process.argv[1],"hex").toString("base64"))' "$hash")
zero=0000000000000000000000000000000000000000000000000000000000000000

page_chrome 0 "$WORK/profile" || exit 1
DP=$PAGE_DPORT

enc() { node -e 'console.log(encodeURIComponent(process.argv[1]))' "$1"; }
IFRAME_URL=$(enc "$O_FAR/iframe-worker.html")

# run <url> <secs> [done]: the page's text in $WORK/out
run() {
    rm -f "$WORK/out" "$WORK/out.diag"
    page_read "$1" "$2" "$DP" "$WORK/out" "${3:-EXIT }" >/dev/null 2>&1
}
# expect_out <case>: expected on stdin, against $WORK/out
expect_out() {
    local got want
    got=$(sed -e 's/[[:space:]]*$//' "$WORK/out" | sed -e '/^$/d')
    want=$(cat | sed -e 's/[[:space:]]*$//' | sed -e '/^$/d')
    if [ "$got" = "$want" ]; then echo "$1 ok"; else
        echo "$1 FAILED:"
        echo "  expected:"; printf '%s\n' "$want" | sed 's/^/    /'
        echo "  got:"; printf '%s\n' "$got" | sed 's/^/    /'
        fail=1
    fi
}
url() { printf '%s/client.html?%s' "$O_SITE" "$1"; }

run "$(url "mode=calls")" 40
expect_out B1 <<'EOF'
add 42 (none)
echo hello! (none)
echo error: nothing to echo
notes 2
peer 1.0
async add 42 (none)
EXIT 0
EOF

run "$(url "mode=older&warg=old")" 40
expect_out B2 <<'EOF'
older: IPC: the worker's WebCalc is 1.1 and has no 'notes'
older: IPC: 'echo' has a different signature in the worker
older: add 11; peer 1.1
EXIT 0
EOF

run "$(url "mode=caller")" 40
expect_out B3 <<EOF
caller: the worker sees origin $O_SITE, pid 0, euid 0 (none)
EXIT 0
EOF

run "$(url "mode=hash&extra=$hash")" 40
expect_out B4a <<'EOF'
hash: add 3 (none)
EXIT 0
EOF
run "$(url "mode=hash&extra=$hash&whash=$(enc "$sri")")" 40
expect_out B4b <<'EOF'
hash: add 3 (none)
EXIT 0
EOF
run "$(url "mode=hash&extra=$zero")" 40
expect_out B4c <<EOF
hash: add 0 (IPC: the worker fails the requirement: its script's SHA-256 is $hash, not $zero)
EXIT 0
EOF

run "$(url "mode=origin")" 40
expect_out B5 <<'EOF'
origin: add 3 (none)
EXIT 0
EOF

IFR="wk=iframe&wurl=$IFRAME_URL&warg=open"
run "$(url "$IFR&mode=none")" 40
expect_out B6 <<'EOF'
none: add 3 (none)
EXIT 0
EOF

run "$(url "$IFR&mode=hash&extra=$hash")" 40
expect_out B7 <<'EOF'
hash: add 3 (none)
EXIT 0
EOF

run "$(url "$IFR&mode=shm&extra=any")" 60
expect_out B8 <<'EOF'
shm: sum right, 4194304 bytes, read-only in the worker: yes (none); sender's now 0 bytes
shm: reply buffer 300000 bytes, ends 5 5, read-only yes (none)
EXIT 0
EOF

run "$(url "$IFR&mode=origin")" 40
expect_out B9 <<EOF
origin: add 0 (IPC: the worker fails the requirement: it is from $O_FAR, not $O_SITE)
EXIT 0
EOF

# B10: the worker's log line and the client's arrive in either order.
run "$(url "mode=refused&warg=deny")" 40
if grep -qF "refused: IPC: the worker refused this program: it does not meet the worker's requirement" "$WORK/out" \
   && grep -qF "IPC.serve('org.example.webtest'): refused a client from $O_SITE: its script's SHA-256 is $chash, not $zero" "$WORK/out" \
   && grep -qF "EXIT 0" "$WORK/out"; then
    echo "B10 ok"
else
    echo "B10 FAILED:"; sed 's/^/    /' "$WORK/out"; fail=1
fi

run "$(url "mode=events")" 40
expect_out B11 <<'EOF'
events: before (2)
events: crash call: IPC: the worker exited or crashed during the call
events: interrupted
events: then add 5 (none)
EXIT 0
EOF

run "$(url "mode=events&restart=0")" 40
expect_out B12 <<'EOF'
events: before (2)
events: crash call: IPC: the worker exited or crashed during the call
events: interrupted
events: then add 0 (IPC: nothing serves 'org.example.webtest')
EXIT 0
EOF

run "$(url "mode=gone")" 40
expect_out B13 <<'EOF'
add 7 (none)
gone: the worker saw a client go: yes (none)
EXIT 0
EOF

run "$(url "mode=idle&warg=idle&hook=exit")" 40
expect_out B14 <<'EOF'
add 7 (none)
worker exited when idle: yes
EXIT 0
EOF

# B15: not cross-origin isolated: no EXIT comes; the refusal is the page's
# console error (the page prints those).
rm -f "$WORK/out" "$WORK/out.diag"
page_read "http://127.0.0.1:$PLAIN/client.html?mode=calls" 40 "$DP" "$WORK/out" "a-worker-on-the-web" >/dev/null 2>&1
if grep -qF "Cross-Origin-Opener-Policy: same-origin" "$WORK/out" \
   && grep -qF "Cross-Origin-Embedder-Policy: require-corp" "$WORK/out" \
   && grep -qF "https://compile-xc.org/compiler/api/ipc/#a-worker-on-the-web" "$WORK/out"; then
    echo "B15 ok"
else
    echo "B15 FAILED:"; sed 's/^/    /' "$WORK/out"; fail=1
fi

if [ $fail = 0 ]; then echo "== ipc-web-browser: PASS"; exit 0; fi
echo "== ipc-web-browser: FAILED =="
exit 1
