#!/bin/bash
# run.sh — Qwen35.loadResources (#1363): inference_qwen35's checkpoint (written
# by the fixture, natively) loaded as Bundle resources from a local server,
# then decoded (decode.xc). Natively: the same lines as Qwen35.load from the
# files, and again from the cache with the server gone. wasm32 under node:
# the same as wasm32's Qwen35.load. In headless Chrome with WebGPU (XC_PAR=gpu):
# the page fetches the files, decodes in the answer's block (an entry from
# the event loop, #1811), and its products run on the GPU with node's bits.
# Skipped without node; the Chrome leg without Chrome or a WebGPU adapter.
#
#   bash tests/models/resource/run.sh
set -u
cd "$(dirname "$0")/../../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
NODE=$(command -v node) || { echo "--- model-resource: skipped (no node) ---"; exit 0; }
T=tests/wasm32/threads
. $T/pages.sh
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
L=$(mktemp -d "${TMPDIR:-/tmp}/mres.XXXX"); [ -n "${KEEP:-}" ] || trap 'page_stop; rm -rf "${L:?}"' EXIT
fail=0
FAIL() { echo "FAIL model-resource: $*"; fail=1; }

# The checkpoint: the fixture writes it under tmp/qwen35 of its directory.
"$XC" -q -O2 -H . -o "$L/q" tests/fixtures/inference_qwen35.xc > "$L/b.q" 2>&1 || { FAIL "the fixture does not build"; head -3 "$L/b.q"; exit 1; }
(cd "$L" && ./q > q.out 2>&1) || { FAIL "the fixture did not write its checkpoint"; head -3 "$L/q.out"; exit 1; }
M="$L/tmp/qwen35"
mkdir -p "$L/site/m"; cp "$M"/* "$L/site/m/"

"$XC" -q -O2 -H . -o "$L/decode" tests/models/resource/decode.xc > "$L/b.n" 2>&1 || { FAIL "decode.xc does not build"; head -3 "$L/b.n"; exit 1; }
"$XC" -q -O2 -A wasm32 -H . -o "$L/site/decode.wasm" tests/models/resource/decode.xc > "$L/b.w" 2>&1 \
    || { FAIL "decode.xc does not build for wasm32"; head -3 "$L/b.w"; exit 1; }
page_server 0 0 "$L/site" || { FAIL "the page server did not start"; exit 1; }
PORT=$PAGE_PORT
U="http://127.0.0.1:$PORT/m"

# Natively: the resources against the files, then from the cache alone.
(cd "$L" && ./decode x "$M" > ref.out 2>&1) || FAIL "Qwen35.load from the files"
grep -q '^loaded:' "$L/ref.out" || { FAIL "the reference did not load"; head -3 "$L/ref.out"; }
(cd "$L" && XCC_CACHE_DIR="$L/cache" perl -e 'alarm 300; exec @ARGV' ./decode "$U" > res.out 2>&1)
cmp -s "$L/res.out" "$L/ref.out" && echo "model-resource: native resources = files" \
    || { FAIL "native: the resources' decode differs from the files'"; diff "$L/res.out" "$L/ref.out" | head -4; }
mv "$L/site/m" "$L/site/m.away"
(cd "$L" && XCC_CACHE_DIR="$L/cache" perl -e 'alarm 300; exec @ARGV' ./decode "$U" > cached.out 2>&1)
mv "$L/site/m.away" "$L/site/m"
cmp -s "$L/cached.out" "$L/ref.out" && echo "model-resource: native from the cache = files" \
    || { FAIL "native: the cached decode differs"; diff "$L/cached.out" "$L/ref.out" | head -4; }

# wasm32 under node: the resources against wasm32's own Qwen35.load.
(cd "$L" && timeout 600 "$NODE" site/decode.js x "$M" > wref.out 2>&1) || FAIL "wasm32: Qwen35.load from the files"
(cd "$L" && XCC_CACHE_DIR="$L/wcache" timeout 600 "$NODE" site/decode.js "$U" > w.out 2>&1)
cmp -s "$L/w.out" "$L/wref.out" && echo "model-resource: wasm32 (node) resources = files" \
    || { FAIL "wasm32 (node): the resources' decode differs from the files'"; diff "$L/w.out" "$L/wref.out" | head -4; }

# Chrome: fetched by the page, decoded in the answer's block on WebGPU.
if [ -x "$CHROME" ]; then
    cat > "$L/site/decode.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>decode</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
globalThis.xccOnExit = (c) => put("EXIT " + c);
console.error = console.warn = console.log = (...a) => put("ERR " + a.map(String).join(" "));
globalThis.xccEnv = { XC_PAR: "gpu", XC_PAR_REPORT: "1", XCC_TEST_BASE: "$U" };
</script><script src="decode.js"></script></body></html>
HTML
    page_chrome 0 "$L/profile" --enable-unsafe-webgpu; DP=$PAGE_DPORT
    # main returns before the answer comes: wait for the last position's line.
    page_read "http://127.0.0.1:$PORT/decode.html" 600 $DP "$L/chrome" "OUT 7: "
    sleep 2
    grep '^OUT ' "$L/chrome" | sed 's/^OUT //' > "$L/c.out"
    if grep -q 'items on the GPU' "$L/chrome"; then
        cmp -s "$L/c.out" "$L/wref.out" && echo "model-resource: Chrome (WebGPU, $(grep -c 'items on the GPU' "$L/chrome") GPU runs) = node" \
            || { FAIL "Chrome: the decode differs from node's"; diff "$L/c.out" "$L/wref.out" | head -4; grep -m3 '^ERR' "$L/chrome"; }
    elif grep -q '^OUT loaded' "$L/chrome"; then
        FAIL "Chrome: the decode ran, but nothing on the GPU (the answer's block outside JSPI?)"
        grep -m3 '^ERR' "$L/chrome"
    else
        FAIL "Chrome: the model did not load"; head -5 "$L/chrome"
    fi
else
    echo "model-resource: Chrome leg skipped (no Chrome)"
fi
[ $fail = 0 ] && echo "--- model-resource: pass ---" || echo "--- model-resource: FAIL ---"
exit $fail
