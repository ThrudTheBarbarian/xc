#!/bin/bash
# run.sh — FileHandle and Directory on wasm32 (#1042): tests/fixtures/file_handle.xc
# under Node (files under the working directory) and in headless Chrome, in the
# worker run loop (the Origin Private File System), each against the fixture's
# expected output; and on the page's own thread, where OPFS's synchronous handles
# are not allowed, so every open must fail with FILE_ERR_ACCESS; and in the worker
# run loop through a file-system worker (xccConfig.fsWorker: what a browser
# without JSPI gets, #1170). The browser legs
# reuse the threads harness's server and DevTools client; they are skipped where
# there is no Chrome.
#   XC=bin/osx/xcc-xc bash tests/wasm32/file-handle/run.sh
set -u
cd "$(dirname "$0")/../../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
F=tests/fixtures/file_handle.xc
E=tests/fixtures/file_handle.expected.out
T=tests/wasm32/threads
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
NODE=$(command -v node) || { echo "SKIP file-handle wasm32: no node"; exit 0; }
L=$(mktemp -d "${TMPDIR:-/tmp}/fhw.XXXX"); trap 'rm -rf "${L:?}"' EXIT
rc=0
pass() { echo "PASS file-handle $1"; }
fail() { echo "FAIL file-handle $1"; rc=1; }
mkdir -p "$L/site" "$L/cwd"
"$XC" -q -O2 -A wasm32 -H . -o "$L/site/fh.wasm" "$F" > "$L/b1" 2>&1 || { fail "wasm32: build"; head -3 "$L/b1"; echo "--- file-handle wasm32: FAIL ---"; exit 1; }
"$XC" -q -O2 -A wasm32 -H . -o "$L/site/pt.wasm" tests/wasm32/file-handle/page_thread.xc > "$L/b2" 2>&1 || { fail "wasm32: build (page thread)"; head -3 "$L/b2"; }
"$XC" -q -O2 -A wasm32 -H . -o "$L/site/big.wasm" tests/wasm32/file-handle/big.xc > "$L/b3" 2>&1 || { fail "wasm32: build (big)"; head -3 "$L/b3"; }
BIG="wrote 3149827, read 3149827, size 3149834, differing 0"
"$XC" -q -O2 -A wasm32 -H . -o "$L/site/th.wasm" tests/wasm32/file-handle/threads.xc > "$L/b4" 2>&1 || { fail "wasm32: build (threads)"; head -3 "$L/b4"; }
TH="thread read 9, through main's handle 4; main read back 10: from main!"
[ "$(cd "$L/cwd" && timeout 30 "$NODE" "$L/site/th.js" 2>&1)" = "$TH" ] && pass "node (threads)" || fail "node (threads)"
(cd "$L/cwd" && timeout 30 "$NODE" "$L/site/fh.js" > "$L/node.out" 2>&1)
[ "$(cd "$L/cwd" && timeout 30 "$NODE" "$L/site/big.js" 2>&1)" = "$BIG" ] && pass "node (3 MiB)" || fail "node (3 MiB)"
diff -q "$L/node.out" "$E" > /dev/null && pass node || { fail node; diff "$L/node.out" "$E" | head -5; }
if [ -x "$CHROME" ]; then
    page() {   # page <file> <config> [script]
        cat > "$L/site/$1" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>fh</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
console.error = (...a) => put("ERR " + a.map(String).join(" "));
$2
</script><script src="${3:-fh.js}"></script></body></html>
HTML
    }
    page worker.html 'globalThis.xccConfig = { runLoop: "worker" };'
    page fsworker.html 'globalThis.xccConfig = { runLoop: "worker", fsWorker: true };'
    page fsbig.html 'globalThis.xccConfig = { runLoop: "worker", fsWorker: true };' big.js
    page fsth.html 'globalThis.xccConfig = { fsWorker: true };' th.js
    page main.html '' pt.js
    PORT=$((49200 + RANDOM % 300))
    python3 $T/serve.py $PORT 1 "$L/site" & SP=$!
    DP=$((PORT + 1))
    "$CHROME" --headless=new --user-data-dir="$L/profile" --remote-debugging-port=$DP about:blank > /dev/null 2>&1 & CP=$!
    sleep 3
    timeout 60 "$NODE" $T/cdp.js "http://127.0.0.1:$PORT/worker.html" 5 $DP > "$L/chrome" 2>&1
    grep '^OUT ' "$L/chrome" | sed 's/^OUT //' > "$L/chrome.out"
    diff -q "$L/chrome.out" "$E" > /dev/null && pass "chrome (worker run loop, OPFS)" || { fail "chrome (worker run loop, OPFS)"; diff "$L/chrome.out" "$E" | head -6; grep '^ERR' "$L/chrome" | head -3; }
    timeout 60 "$NODE" $T/cdp.js "http://127.0.0.1:$PORT/fsworker.html" 5 $DP > "$L/chrome-fsw" 2>&1
    grep '^OUT ' "$L/chrome-fsw" | sed 's/^OUT //' > "$L/chrome-fsw.out"
    diff -q "$L/chrome-fsw.out" "$E" > /dev/null && pass "chrome (file-system worker, no JSPI)" || { fail "chrome (file-system worker, no JSPI)"; diff "$L/chrome-fsw.out" "$E" | head -6; grep '^ERR' "$L/chrome-fsw" | head -3; }
    timeout 60 "$NODE" $T/cdp.js "http://127.0.0.1:$PORT/fsbig.html" 10 $DP > "$L/chrome-big" 2>&1
    grep -q "^OUT $BIG\$" "$L/chrome-big" && pass "chrome (file-system worker, 3 MiB in 1 MiB pieces)" \
        || { fail "chrome (file-system worker, 3 MiB)"; head -5 "$L/chrome-big"; }
    timeout 60 "$NODE" $T/cdp.js "http://127.0.0.1:$PORT/fsth.html" 10 $DP > "$L/chrome-th" 2>&1
    grep -q "^OUT $TH\$" "$L/chrome-th" && pass "chrome (file-system worker, a program's threads)" \
        || { fail "chrome (file-system worker, threads)"; head -5 "$L/chrome-th"; }
    timeout 60 "$NODE" $T/cdp.js "http://127.0.0.1:$PORT/main.html" 3 $DP > "$L/chrome-main" 2>&1
    grep -q "^OUT open refused, error 5$" "$L/chrome-main" \
        && pass "chrome (page thread: no OPFS handles, FILE_ERR_ACCESS)" \
        || { fail "chrome (page thread)"; head -5 "$L/chrome-main"; }
    kill $CP $SP; wait $CP $SP 2> /dev/null
else
    echo "SKIP file-handle chrome: none at $CHROME"
fi
echo "--- file-handle wasm32: $([ $rc = 0 ] && echo pass || echo FAIL) ---"
exit $rc
