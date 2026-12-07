#!/bin/bash
# run.sh — RunLoop timers on wasm32 (#1090): tests/fixtures/runloop_timers.xc,
# one program, natively, under Node and in headless Chrome, each against the
# fixture's expected output. The browser leg reuses the threads harness's
# server and DevTools client; it is skipped where there is no Chrome.
#   XC=bin/osx/xcc-xc bash tests/wasm32/runloop/run.sh
set -u
cd "$(dirname "$0")/../../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
F=tests/fixtures/runloop_timers.xc
E=tests/fixtures/runloop_timers.expected.out
T=tests/wasm32/threads
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
NODE=$(command -v node) || { echo "SKIP runloop wasm32: no node"; exit 0; }
L=$(mktemp -d "${TMPDIR:-/tmp}/rlw.XXXX"); trap 'rm -rf "${L:?}"' EXIT
rc=0
pass() { echo "PASS runloop timers $1"; }
fail() { echo "FAIL runloop timers $1"; rc=1; }
"$XC" -q -O2 -H . -o "$L/native" "$F" > "$L/b0" 2>&1 || { fail "native: build"; head -3 "$L/b0"; }
[ -x "$L/native" ] && { timeout 30 "$L/native" > "$L/native.out" 2>&1; diff -q "$L/native.out" "$E" > /dev/null && pass native || { fail native; diff "$L/native.out" "$E" | head -5; }; }
mkdir -p "$L/site"
"$XC" -q -O2 -A wasm32 -H . -o "$L/site/rt.wasm" "$F" > "$L/b1" 2>&1 || { fail "wasm32: build"; head -3 "$L/b1"; echo "--- runloop wasm32: FAIL ---"; exit 1; }
timeout 30 "$NODE" "$L/site/rt.js" > "$L/node.out" 2>&1
diff -q "$L/node.out" "$E" > /dev/null && pass node || { fail node; diff "$L/node.out" "$E" | head -5; }
if [ -x "$CHROME" ]; then
    cat > "$L/site/page.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>runloop</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
console.error = (...a) => put("ERR " + a.map(String).join(" "));
</script><script src="rt.js"></script></body></html>
HTML
    PORT=$((48900 + RANDOM % 300))
    python3 $T/serve.py $PORT 0 "$L/site" & SP=$!
    DP=$((PORT + 1))
    "$CHROME" --headless=new --user-data-dir="$L/profile" --remote-debugging-port=$DP about:blank > /dev/null 2>&1 & CP=$!
    sleep 3
    timeout 60 "$NODE" $T/cdp.js "http://127.0.0.1:$PORT/page.html" 3 $DP > "$L/chrome" 2>&1
    grep '^OUT ' "$L/chrome" | sed 's/^OUT //' > "$L/chrome.out"
    diff -q "$L/chrome.out" "$E" > /dev/null && pass chrome || { fail chrome; head -5 "$L/chrome"; }
    kill $CP $SP; wait $CP $SP 2> /dev/null
else
    echo "SKIP runloop timers chrome: none at $CHROME"
fi
echo "--- runloop wasm32: $([ $rc = 0 ] && echo pass || echo FAIL) ---"
exit $rc
