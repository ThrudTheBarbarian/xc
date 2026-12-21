#!/bin/bash
# gpu-matvec-webgpu.sh — decode's products on WebGPU (#1363): Inference.linear
# through ParGemm.matVec on wasm32, in headless Chrome with WebGPU on (and
# JSPI, which the GPU's wait needs). gpu-matvec's shapes (f32, bf16 and f16
# weights, m = 1..8, both orders) give the CPU's bits, the expected output
# from node (no GPU); every product runs WebGPU's skinny kernel, a 16-bit
# weight widened in the kernel, the 64-lane order as its lanes form. edges.xc: f16 weights at the format's edges (subnormals,
# signed zeros, the largest), in both orders, with the CPU's bits. inference_qwen35, the decoder end to end
# (its checkpoint written and loaded, every position's logits, greedy
# decoding), runs on wasm32 under node, through ParGemm on the CPU: its
# output must be the fixture's. (Not in Chrome yet: a page's Files calls
# answer as for a missing file.) Both drivers. Skipped without Chrome, node,
# or a WebGPU adapter.
#
#   bash tests/par/gpu-matvec-webgpu.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
T=tests/wasm32/threads
. $T/pages.sh
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
NODE=$(command -v node) || { echo "--- gpu-matvec-webgpu: skipped (no node) ---"; exit 0; }
[ -x "$CHROME" ] || { echo "--- gpu-matvec-webgpu: skipped (no Chrome) ---"; exit 0; }
L=$(mktemp -d "${TMPDIR:-/tmp}/mvw.XXXX"); [ -n "${KEEP:-}" ] || trap 'rm -rf "${L:?}"' EXIT
mkdir -p "$L/site"
fail=0
pages=""
# The control: a plain block, which any WebGPU adapter runs. Where it ran on
# the GPU and the products did not, they stayed on the CPU: a failure, not a
# skip.
cat > "$L/probe.xc" <<'XC'
#import "Stdio.xc"
#import "Par.xc"
i32 main(void)
    {
    u32 n = 4096;
    f32* c = new f32[n];
    par probe
        {
        for (u32 i in 0..n)
            c[i] = (f32)i * 0.5;
        }
    Stdio.printf("%d\n", (i32)c[4095]);
    return 0;
    }
XC
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    for src in "$L/probe.xc" tests/par/gpu-matvec/linear.xc tests/par/gpu-matvec/edges.xc tests/fixtures/inference_qwen35.xc; do
        p=$(basename "$src" .xc).$C
        "$XC" -q -O2 -A wasm32 -H . -o "$L/site/$p.wasm" "$src" > "$L/b.$p" 2>&1 \
            || { echo "FAIL gpu-matvec-webgpu: $p does not build"; head -3 "$L/b.$p"; exit 1; }
        timeout 900 "$NODE" "$L/site/$p.js" > "$L/expected.$p" 2>&1 \
            || { echo "FAIL gpu-matvec-webgpu: $p under node"; head -3 "$L/expected.$p"; exit 1; }
        cat > "$L/site/$p.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>$p</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
globalThis.xccOnExit = (c) => put("EXIT " + c);
console.error = console.warn = console.log = (...a) => put("ERR " + a.map(String).join(" "));
globalThis.xccEnv = { XC_PAR: "gpu", XC_PAR_REPORT: "1" };
</script><script src="$p.js"></script></body></html>
HTML
        case $p in inference_*) ;; *) pages="$pages $p" ;; esac
    done
    cmp -s "$L/expected.inference_qwen35.$C" tests/fixtures/inference_qwen35.expected.out \
        || { echo "FAIL gpu-matvec-webgpu: inference_qwen35 ($C) under node differs from the fixture's output"; fail=1; }
done
[ -n "$pages" ] || { echo "--- gpu-matvec-webgpu: skipped (no compiler) ---"; exit 0; }
page_server 0 0 "$L/site"; PORT=$PAGE_PORT
page_chrome 0 "$L/profile" --enable-unsafe-webgpu; DP=$PAGE_DPORT
for p in $pages; do
    page_read "http://127.0.0.1:$PORT/$p.html" 900 $DP "$L/chrome-$p"
    grep '^OUT ' "$L/chrome-$p" | sed 's/^OUT //' > "$L/$p.out"
done
page_stop
gpu=0
for p in $pages; do
    case $p in probe.*) grep -q 'items on the GPU' "$L/chrome-$p" && gpu=1 ;; esac
done
[ $gpu = 1 ] || { echo "--- gpu-matvec-webgpu: skipped (no WebGPU adapter ran) ---"; exit 0; }
for p in $pages; do
    case $p in probe.*) continue ;; esac
    grep -q 'items on the GPU' "$L/chrome-$p" \
        || { echo "FAIL gpu-matvec-webgpu: $p: no product ran on the GPU (the control did)"; grep -m3 'ERR' "$L/chrome-$p"; fail=1; continue; }
    grep -q '^EXIT 0' "$L/chrome-$p" || { echo "FAIL gpu-matvec-webgpu: $p did not exit 0"; grep -m3 'ERR\|EXIT' "$L/chrome-$p"; fail=1; }
    cmp -s "$L/$p.out" "$L/expected.$p" \
        || { echo "FAIL gpu-matvec-webgpu: $p: the GPU's output differs from the CPU's"; diff "$L/$p.out" "$L/expected.$p" | head -6; fail=1; continue; }
    ng=$(grep -c 'items on the GPU' "$L/chrome-$p")
    nk=$(grep -c 'run skinny' "$L/chrome-$p")
    # Every product runs WebGPU's skinny kernel: f32, bf16 and f16 weights
    # (widened in the kernel), in k order and in 64 lanes.
    [ "$nk" = "$ng" ] || { echo "FAIL gpu-matvec-webgpu: $p: $nk of $ng products ran skinny, not all"; fail=1; }
    nl=$(grep -c 'run skinny.*in 64 lanes' "$L/chrome-$p")
    [ $((nl * 2)) = "$ng" ] || { echo "FAIL gpu-matvec-webgpu: $p: $nl of $ng products ran in 64 lanes, not half"; fail=1; }
    echo "gpu-matvec-webgpu: $p: ok ($ng GPU runs, $nk skinny)"
done
[ $fail = 0 ] && echo "--- gpu-matvec-webgpu: pass ---" || echo "--- gpu-matvec-webgpu: FAIL ---"
exit $fail
