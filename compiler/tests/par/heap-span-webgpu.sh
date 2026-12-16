#!/bin/bash
# heap-span-webgpu.sh — par blocks over heap arrays on wasm32 know each
# array's size and that the arrays are separate (#1541, #1544): the wasm32
# allocator records every block of 64 KB or more, as the native runtimes
# do, and _xtc_simd_span answers from that table. tests/par/heap-span/*.xc
# built for wasm32: under node, then in headless Chrome with WebGPU (and
# JSPI, which the GPU's wait needs), where the blocks run on the GPU and
# print what node prints. threads.xc starts threads, so its table updates
# take the heap's lock; it runs in the page's worker run loop. The Chrome
# half is skipped without Chrome or a WebGPU adapter.
#
#   XC=bin/osx/xcc-xc bash tests/par/heap-span-webgpu.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
S=tests/par/heap-span
T=tests/wasm32/threads
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
NODE=$(command -v node) || { echo "--- heap-span-webgpu: skipped (no node) ---"; exit 0; }
L=$(mktemp -d "${TMPDIR:-/tmp}/hsw.XXXX"); [ -n "${KEEP:-}" ] || trap 'rm -rf "${L:?}"' EXIT
mkdir -p "$L/site"
fail=0
for p in webgpu threads; do
    "$XC" -q -O2 -A wasm32 -H . -o "$L/site/$p.wasm" $S/$p.xc > "$L/b.$p" 2>&1 \
        || { echo "FAIL heap-span-webgpu: $p does not build"; head -3 "$L/b.$p"; exit 1; }
    perl -e 'alarm 300; exec @ARGV' "$NODE" "$L/site/$p.js" > "$L/node-$p" 2>&1
    cmp -s $S/$p.expected "$L/node-$p" || { echo "FAIL heap-span-webgpu: $p under node"; diff $S/$p.expected "$L/node-$p" | head -4; fail=1; }
    loop=""; [ $p = threads ] && loop='globalThis.xccConfig = { runLoop: "worker" };'
    cat > "$L/site/$p.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>$p</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
console.error = console.warn = console.log = (...a) => put("ERR " + a.map(String).join(" "));
globalThis.xccEnv = { XC_PAR: "gpu", XC_PAR_REPORT: "1" };
$loop
</script><script src="$p.js"></script></body></html>
HTML
done
[ -x "$CHROME" ] || { [ $fail = 0 ] && echo "--- heap-span-webgpu: node ok; skipped in Chrome (no Chrome) ---"; exit $fail; }
PORT=$((49600 + RANDOM % 300))
python3 $T/serve.py $PORT 1 "$L/site" & SP=$!
DP=$((PORT + 1))
"$CHROME" --headless=new --enable-unsafe-webgpu --user-data-dir="$L/profile" --remote-debugging-port=$DP about:blank > /dev/null 2>&1 & CP=$!
sleep 3
for p in webgpu threads; do
    perl -e 'alarm 300; exec @ARGV' "$NODE" $T/cdp.js "http://127.0.0.1:$PORT/$p.html" 200 $DP > "$L/chrome-$p" 2>&1
    grep '^OUT ' "$L/chrome-$p" | sed 's/^OUT //' > "$L/$p.out"
done
kill $CP $SP; wait $CP $SP 2> /dev/null
if ! grep -q 'items on the GPU' "$L/chrome-webgpu"; then
    [ $fail = 0 ] && echo "--- heap-span-webgpu: node ok; skipped in Chrome (no WebGPU adapter ran) ---"; exit $fail
fi
for p in webgpu threads; do
    cmp -s $S/$p.expected "$L/$p.out" || { echo "FAIL heap-span-webgpu: $p in Chrome"; diff $S/$p.expected "$L/$p.out" | head -4; grep ERR "$L/chrome-$p" | head -3; fail=1; }
    if grep -E 'size is not known|arrays overlap' "$L/chrome-$p" > "$L/cpu-$p"; then
        echo "FAIL heap-span-webgpu: $p: a block did not size its arrays"; head -3 "$L/cpu-$p"; fail=1
    fi
done
for b in webgpu:structs webgpu:floats threads:floats; do
    grep -qE "${b#*:}: [0-9]+ items on the GPU" "$L/chrome-${b%%:*}" \
        || { echo "FAIL heap-span-webgpu: ${b%%:*}'s block ${b#*:} did not run on the GPU"; grep -E "par:|ERR" "$L/chrome-${b%%:*}" | head -6; fail=1; }
done
[ $fail = 0 ] && echo "--- heap-span-webgpu: pass (the blocks ran on the GPU) ---" || echo "--- heap-span-webgpu: FAIL ---"
exit $fail
