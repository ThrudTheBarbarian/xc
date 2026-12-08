#!/bin/bash
# run.sh — FileHandle and Directory on wasm32 (#1042): tests/fixtures/file_handle.xc
# under Node (files under the working directory) and in headless Chrome, in the
# worker run loop (the Origin Private File System), each against the fixture's
# expected output; and on the page's own thread, where OPFS's synchronous handles
# are not allowed, so every open must fail with FILE_ERR_ACCESS. The browser legs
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
(cd "$L/cwd" && timeout 30 "$NODE" "$L/site/fh.js" > "$L/node.out" 2>&1)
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
    page main.html '' pt.js
    PORT=$((49200 + RANDOM % 300))
    python3 $T/serve.py $PORT 1 "$L/site" & SP=$!
    DP=$((PORT + 1))
    "$CHROME" --headless=new --user-data-dir="$L/profile" --remote-debugging-port=$DP about:blank > /dev/null 2>&1 & CP=$!
    sleep 3
    timeout 60 "$NODE" $T/cdp.js "http://127.0.0.1:$PORT/worker.html" 5 $DP > "$L/chrome" 2>&1
    grep '^OUT ' "$L/chrome" | sed 's/^OUT //' > "$L/chrome.out"
    diff -q "$L/chrome.out" "$E" > /dev/null && pass "chrome (worker run loop, OPFS)" || { fail "chrome (worker run loop, OPFS)"; diff "$L/chrome.out" "$E" | head -6; grep '^ERR' "$L/chrome" | head -3; }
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
