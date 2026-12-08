#!/bin/bash
# run.sh — a par block on a plain browser page (#1178). lifted.xc's loop
# becomes a block with a WebGPU kernel under --par-style=auto; the page is
# served without cross-origin isolation (no SharedArrayBuffer, no worker
# threads). Under node, and in headless Chrome on a page whose GPU request
# never answers and on a plain one: every leg must print both sums, the same
# as --par-style=cpu. The block's first run used to wait on a GPU request that
# never answered (a headless page on virtual time, as UXKit's web tests run),
# and the page never finished.
#   XC=bin/osx/xcc-xc bash tests/wasm32/par-page/run.sh
set -u
cd "$(dirname "$0")/../../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
F=tests/wasm32/par-page/lifted.xc
T=tests/wasm32/threads
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
NODE=$(command -v node) || { echo "SKIP par-page: no node"; exit 0; }
L=$(mktemp -d "${TMPDIR:-/tmp}/ppg.XXXX"); [ -n "${KEEP:-}" ] || trap 'rm -rf "${L:?}"' EXIT
rc=0
pass() { echo "PASS par-page $1"; }
fail() { echo "FAIL par-page $1"; rc=1; }
mkdir -p "$L/site" "$L/cpu"
"$XC" -q -O2 -A wasm32 -H . -Wpar-auto -o "$L/site/pp.wasm" "$F" > "$L/b1" 2>&1 || { fail "build"; head -3 "$L/b1"; echo "--- par-page: FAIL ---"; exit 1; }
grep -q "became a 'par' block" "$L/b1" || { fail "auto made no block of the nest (nothing to check)"; }
"$XC" -q -O2 -A wasm32 -H . --par-style=cpu -o "$L/cpu/pp.wasm" "$F" > "$L/b2" 2>&1 || { fail "build (cpu)"; head -3 "$L/b2"; }
timeout 30 "$NODE" "$L/cpu/pp.js" > "$L/expected" 2>&1
[ "$(grep -c '^first \|^second ' "$L/expected")" = 2 ] || { fail "the cpu build printed no sums"; cat "$L/expected" | head -3; }
timeout 30 "$NODE" "$L/site/pp.js" > "$L/node.out" 2>&1
diff -q "$L/node.out" "$L/expected" > /dev/null && pass node || { fail node; diff "$L/node.out" "$L/expected" | head -5; }
if [ -x "$CHROME" ]; then
    # Two pages. "silent" replaces navigator.gpu.requestAdapter with a request
    # that never answers (a GPU process gone, a headless page on virtual
    # time): the block's first run used to wait on it for good. "plain" keeps
    # the browser's own. Real time, through the threads harness's server and
    # DevTools client; WebGPU enabled, so navigator.gpu exists.
    for page in silent plain; do
        stub=""; [ $page = silent ] && stub='if (navigator.gpu) navigator.gpu.requestAdapter = () => new Promise(() => {});'
        cat > "$L/site/$page.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>par-page</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
console.error = (...a) => put("ERR " + a.map(String).join(" "));
$stub
</script><script src="pp.js"></script></body></html>
HTML
    done
    PORT=$((49300 + RANDOM % 300))
    python3 $T/serve.py $PORT 0 "$L/site" & SP=$!
    DP=$((PORT + 1))
    "$CHROME" --headless=new --enable-unsafe-webgpu --user-data-dir="$L/profile" --remote-debugging-port=$DP about:blank > /dev/null 2>&1 & CP=$!
    sleep 3
    for page in silent plain; do
        timeout 60 "$NODE" $T/cdp.js "http://127.0.0.1:$PORT/$page.html" 8 $DP > "$L/chrome-$page" 2>&1
        grep '^OUT ' "$L/chrome-$page" | sed 's/^OUT //' > "$L/chrome-$page.out"
        diff -q "$L/chrome-$page.out" "$L/expected" > /dev/null && pass "chrome ($page)" || { fail "chrome ($page)"; head -5 "$L/chrome-$page"; }
    done
    kill $CP $SP; wait $CP $SP 2> /dev/null
else
    echo "SKIP par-page chrome: none at $CHROME"
fi
echo "--- par-page: $([ $rc = 0 ] && echo pass || echo FAIL) ---"
exit $rc
