#!/bin/bash
# walk-webgpu.sh — a par block whose work items walk runs of elements behind
# a test of the index against the array's length, on WebGPU (#1445):
# tests/par/walk/webgpu.xc built for wasm32, in headless Chrome with WebGPU
# on (and JSPI, which the GPU's wait needs). The block runs on the GPU, not
# serially, and the program prints what it prints under node, which has no
# GPU. Skipped without Chrome, node, or a WebGPU adapter.
#
#   XC=bin/osx/xcc-xc bash tests/par/walk-webgpu.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
T=tests/wasm32/threads
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
NODE=$(command -v node) || { echo "--- walk-webgpu: skipped (no node) ---"; exit 0; }
[ -x "$CHROME" ] || { echo "--- walk-webgpu: skipped (no Chrome) ---"; exit 0; }
L=$(mktemp -d "${TMPDIR:-/tmp}/wkw.XXXX"); [ -n "${KEEP:-}" ] || trap 'rm -rf "${L:?}"' EXIT
mkdir -p "$L/site"
fail=0
for p in webgpu; do
    "$XC" -q -O2 -A wasm32 -H . -o "$L/site/$p.wasm" tests/par/walk/$p.xc > "$L/b.$p" 2>&1 \
        || { echo "FAIL walk-webgpu: $p does not build"; head -3 "$L/b.$p"; exit 1; }
    cat > "$L/site/$p.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>$p</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
console.error = console.warn = console.log = (...a) => put("ERR " + a.map(String).join(" "));
globalThis.xccEnv = { XC_PAR: "gpu", XC_PAR_REPORT: "1" };
</script><script src="$p.js"></script></body></html>
HTML
done
timeout 300 "$NODE" "$L/site/webgpu.js" > "$L/expected" 2>&1 || { echo "FAIL walk-webgpu: webgpu under node"; head -3 "$L/expected"; exit 1; }
PORT=$((49600 + RANDOM % 300))
python3 $T/serve.py $PORT 0 "$L/site" & SP=$!
DP=$((PORT + 1))
"$CHROME" --headless=new --enable-unsafe-webgpu --user-data-dir="$L/profile" --remote-debugging-port=$DP about:blank > /dev/null 2>&1 & CP=$!
sleep 3
for p in webgpu; do
    timeout 300 "$NODE" $T/cdp.js "http://127.0.0.1:$PORT/$p.html" 200 $DP > "$L/chrome-$p" 2>&1
    grep '^OUT ' "$L/chrome-$p" | sed 's/^OUT //' > "$L/$p.out"
done
kill $CP $SP; wait $CP $SP 2> /dev/null
if ! grep -q 'items on the GPU' "$L/chrome-webgpu"; then
    echo "--- walk-webgpu: skipped (no WebGPU adapter ran) ---"; exit 0
fi
cmp -s "$L/webgpu.out" "$L/expected" || { echo "FAIL walk-webgpu: the GPU's answer differs from node's"; diff "$L/webgpu.out" "$L/expected" | head -6; fail=1; }
grep -q '^bad=0$' "$L/webgpu.out" || { echo "FAIL walk-webgpu: wrong totals"; head -3 "$L/webgpu.out"; fail=1; }
ng=$(grep -cE 'walk: [0-9]+ items on the GPU' "$L/chrome-webgpu")
[ "$ng" -ge 1 ] || { echo "FAIL walk-webgpu: $ng runs of the walking block ran on the GPU"; grep -E "walk|ERR" "$L/chrome-webgpu" | head -6; fail=1; }
[ $fail = 0 ] && echo "--- walk-webgpu: pass (the block ran on the GPU) ---" || echo "--- walk-webgpu: FAIL ---"
exit $fail
