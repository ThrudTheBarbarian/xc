#!/bin/bash
# gpu-skinny-webgpu.sh — WebGPU's skinny kernel (#927): gpu-skinny.sh's
# shapes built for wasm32, in headless Chrome with WebGPU on (and JSPI, which
# the GPU's wait needs). A product of at most 8 rows with a transposed weight
# runs the row form in WGSL and gives the CPU's bits (the expected output
# from node, which has no GPU). The fused chain is not checked here: WGSL's
# fma may be computed unfused, and wasm32 has no fmaf for fused.xc's
# reference. Skipped without Chrome, node, or a WebGPU adapter.
#
#   XC=bin/osx/xcc-xc bash tests/par/gpu-skinny-webgpu.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
T=tests/wasm32/threads
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
NODE=$(command -v node) || { echo "--- gpu-skinny-webgpu: skipped (no node) ---"; exit 0; }
[ -x "$CHROME" ] || { echo "--- gpu-skinny-webgpu: skipped (no Chrome) ---"; exit 0; }
L=$(mktemp -d "${TMPDIR:-/tmp}/skw.XXXX"); [ -n "${KEEP:-}" ] || trap 'rm -rf "${L:?}"' EXIT
mkdir -p "$L/site"
fail=0
for p in shapes; do
    "$XC" -q -O2 -A wasm32 -H . -o "$L/site/$p.wasm" tests/par/gpu-skinny/$p.xc > "$L/b.$p" 2>&1 \
        || { echo "FAIL gpu-skinny-webgpu: $p does not build"; head -3 "$L/b.$p"; exit 1; }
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
timeout 300 "$NODE" "$L/site/shapes.js" > "$L/expected" 2>&1 || { echo "FAIL gpu-skinny-webgpu: shapes under node"; head -3 "$L/expected"; exit 1; }
PORT=$((49600 + RANDOM % 300))
python3 $T/serve.py $PORT 0 "$L/site" & SP=$!
DP=$((PORT + 1))
"$CHROME" --headless=new --enable-unsafe-webgpu --user-data-dir="$L/profile" --remote-debugging-port=$DP about:blank > /dev/null 2>&1 & CP=$!
sleep 3
for p in shapes; do
    timeout 300 "$NODE" $T/cdp.js "http://127.0.0.1:$PORT/$p.html" 200 $DP > "$L/chrome-$p" 2>&1
    grep '^OUT ' "$L/chrome-$p" | sed 's/^OUT //' > "$L/$p.out"
done
kill $CP $SP; wait $CP $SP 2> /dev/null
if ! grep -q 'items on the GPU' "$L/chrome-shapes"; then
    echo "--- gpu-skinny-webgpu: skipped (no WebGPU adapter ran) ---"; exit 0
fi
cmp -s "$L/shapes.out" "$L/expected" || { echo "FAIL gpu-skinny-webgpu: the GPU's bits differ from the CPU's"; diff "$L/shapes.out" "$L/expected" | head -6; fail=1; }
nr=$(grep -c 'by rows of B' "$L/chrome-shapes")
[ "$nr" -gt 0 ] || { echo "FAIL gpu-skinny-webgpu: no product ran skinny by rows of B"; grep -m3 'ERR' "$L/chrome-shapes"; fail=1; }
[ $fail = 0 ] && echo "--- gpu-skinny-webgpu: pass ($nr products by rows of B) ---" || echo "--- gpu-skinny-webgpu: FAIL ---"
exit $fail
