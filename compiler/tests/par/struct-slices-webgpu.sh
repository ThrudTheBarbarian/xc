#!/bin/bash
# struct-slices-webgpu.sh — sliced device copies of arrays of structs (#146) on
# WebGPU: tests/par/struct-slices/wide.xc built for wasm32 prints under node (the
# CPU), and in Chrome on the GPU in the plain form (XC_PAR_SLICE=0) and the
# sliced one (XC_PAR_SLICE=1), the same; the sliced page's report says each
# block moved only its fields. Skipped without node or Chrome, and in Chrome
# where no WebGPU adapter runs the blocks.
#
#   bash tests/par/struct-slices-webgpu.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
F=tests/par/struct-slices/wide.xc
T=tests/wasm32/threads
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
NODE=$(command -v node) || { echo "--- struct-slices-webgpu: skipped (no node) ---"; exit 0; }
L=$(mktemp -d "${TMPDIR:-/tmp}/slw.XXXX"); [ -n "${KEEP:-}" ] || trap 'rm -rf "${L:?}"' EXIT
mkdir -p "$L/site"
fail=0
"$XC" -q -O2 -A wasm32 -H . -o "$L/site/wide.wasm" $F > "$L/b" 2>&1 || { echo "FAIL struct-slices-webgpu: does not build"; head -3 "$L/b"; exit 1; }
perl -e 'alarm 300; exec @ARGV' "$NODE" "$L/site/wide.js" > "$L/want" 2>&1
for v in 0 1; do
    cat > "$L/site/s$v.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>s$v</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
globalThis.xccOnExit = (c) => put("EXIT " + c);
console.error = console.warn = console.log = (...a) => put("ERR " + a.map(String).join(" "));
globalThis.xccEnv = { XC_PAR: "gpu", XC_PAR_SLICE: "$v", XC_PAR_REPORT: "1" };
</script><script src="wide.js"></script></body></html>
HTML
done
[ -x "$CHROME" ] || { echo "--- struct-slices-webgpu: skipped in Chrome (no Chrome) ---"; exit 0; }
. $T/pages.sh
page_server 0 1 "$L/site"; PORT=$PAGE_PORT
page_chrome 0 "$L/profile" --enable-unsafe-webgpu; DP=$PAGE_DPORT
for v in 0 1; do
    page_read "http://127.0.0.1:$PORT/s$v.html" 200 $DP "$L/chrome-$v"
    grep '^OUT ' "$L/chrome-$v" | sed 's/^OUT //' > "$L/out$v"
done
page_stop
if ! grep -q 'items on the GPU' "$L/chrome-1"; then
    echo "--- struct-slices-webgpu: skipped in Chrome (no WebGPU adapter ran) ---"; exit 0
fi
for v in 0 1; do
    cmp -s "$L/want" "$L/out$v" || { echo "FAIL struct-slices-webgpu: XC_PAR_SLICE=$v"; diff "$L/want" "$L/out$v" | head -4; grep ERR "$L/chrome-$v" | head -3; fail=1; }
done
for line in "twofields: sliced: 8 bytes an element up, 4 back, of 32" \
            "narrowreads: sliced: 7 bytes an element up, 4 back, of 32" \
            "narrowwrite: sliced: 5 bytes an element up, 1 back, of 32" \
            "condwrite: sliced: 12 bytes an element up, 4 back, of 32"; do
    grep -q "$line" "$L/chrome-1" || { echo "FAIL struct-slices-webgpu: no '$line'"; fail=1; }
done
[ $fail = 0 ] && echo "--- struct-slices-webgpu: pass ---" || echo "--- struct-slices-webgpu: FAIL ---"
exit $fail
