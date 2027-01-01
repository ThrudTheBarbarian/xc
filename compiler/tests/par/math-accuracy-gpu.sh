#!/bin/bash
# math-accuracy-gpu.sh — Math.exp, Math.ln, Math.pow, Math.tanh, Math.sin,
# Math.cos, Math.atan and Math.atan2 in :goal(accuracy) par blocks give the
# CPU's bits on every GPU (#2107, #2145): tests/fixtures/par_gpu_math_accuracy.xc
# run with XC_PAR=gpu must print its expected output, and every one of its
# eight blocks must report its items on the GPU (Metal on macOS arm64; Vulkan
# and CUDA on Linux; WebGPU in headless Chrome on wasm32). A host without a
# GPU interface skips that leg.
#
#   bash tests/par/math-accuracy-gpu.sh                       # this host
#   REMOTE=<ssh host> ARCH=x86_64 GPU=cuda bash tests/par/math-accuracy-gpu.sh
#   REMOTE=<ssh host> ARCH=x86_64 GPU=vulkan bash tests/par/math-accuracy-gpu.sh
#   XCS="bin/osx/xcc-xc bin/osx/xcc" bash tests/par/math-accuracy-gpu.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
case "$(uname -s)" in Darwin) PLAT=osx ;; *) PLAT=linux ;; esac
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
REMOTE=${REMOTE:-}
ARCH=${ARCH:-}
GPU=${GPU:-}
SRC=tests/fixtures/par_gpu_math_accuracy.xc
EXP=tests/fixtures/par_gpu_math_accuracy.expected.out
W=$(mktemp -d "${TMPDIR:-/tmp}/mathgpu.XXXXXX")
trap 'rm -rf "${W:?}"' EXIT
fail=0
BLOCKS="pexp_k pln_k ptanh_k ppow_k psin_k pcos_k patan_k patan2_k"

check() {   # check <leg> <out> <all>: the four blocks on the GPU and the output
    local leg=$1 out=$2 all=$3 b
    for b in $BLOCKS; do
        grep -q "par: $b: [0-9]* items on the GPU" "$all" \
            || { echo "FAIL $leg: block $b did not run on the GPU"; grep "par: $b:" "$all" | head -2; fail=1; }
    done
    cmp -s "$out" "$EXP" \
        || { echo "FAIL $leg: output differs from the expected one"; diff "$out" "$EXP" | head -8 | sed 's/^/    /'; fail=1; }
}

metal=0
[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] && metal=1
linux=0
[ "$(uname -s)" = Linux ] && linux=1

if [ -n "$REMOTE" ]; then
    for XC in $XCS; do
        [ -x "$XC" ] || continue
        C=$(basename "$XC")
        if ! "$XC" -q --no-runtime-lib ${ARCH:+-A "$ARCH"} -O2 -H . -o "$W/m$C" "$SRC" > "$W/b.$C" 2>&1; then
            echo "FAIL remote $C: does not build"; head -5 "$W/b.$C"; fail=1; continue
        fi
        RD=$(ssh "$REMOTE" 'mktemp -d /tmp/xc-mathgpu.XXXXXX') || { echo "FAIL remote: no scratch dir"; exit 1; }
        scp -q "$W/m$C" "$REMOTE:$RD/m" && \
            ssh "$REMOTE" "cd $RD && XC_PAR=gpu XC_PAR_GPU=$GPU XC_PAR_REPORT=1 timeout 120 ./m > all 2>&1; rc=\$?; cat all; exit \$rc" > "$W/all.$C" 2>&1
        rc=$?
        ssh "$REMOTE" "rm -rf $RD"
        grep -v '^par: ' "$W/all.$C" > "$W/out.$C"
        [ $rc = 0 ] || { echo "FAIL remote $GPU $C: exit $rc"; head -5 "$W/all.$C"; fail=1; continue; }
        check "remote $GPU $C" "$W/out.$C" "$W/all.$C"
    done
    [ $fail = 0 ] && echo "--- math-accuracy-gpu (remote $GPU, $ARCH): ok ---"
    exit $fail
fi

if [ $metal = 1 ]; then
    for XC in $XCS; do
        [ -x "$XC" ] || continue
        C=$(basename "$XC")
        "$XC" -q -O2 -H . -o "$W/m$C" "$SRC" > "$W/b.$C" 2>&1 \
            || { echo "FAIL metal $C: does not build"; head -5 "$W/b.$C"; fail=1; continue; }
        mkdir -p "$W/st$C"
        XCC_SETTINGS_DIR="$W/st$C" XC_PAR=gpu XC_PAR_REPORT=1 timeout 120 "$W/m$C" > "$W/all.$C" 2>&1
        grep -v '^par: ' "$W/all.$C" > "$W/out.$C"
        check "metal $C" "$W/out.$C" "$W/all.$C"
    done
fi

if [ $linux = 1 ]; then
    built=""
    for XC in $XCS; do
        [ -x "$XC" ] || continue
        C=$(basename "$XC")
        "$XC" -q -O2 -H . -o "$W/m$C" "$SRC" > "$W/b.$C" 2>&1 \
            || { echo "FAIL linux $C: does not build"; head -5 "$W/b.$C"; fail=1; continue; }
        built="$built $C"
    done
    for api in vulkan cuda; do
        any=0
        for C in $built; do
            XC_PAR=gpu XC_PAR_GPU=$api XC_PAR_REPORT=1 timeout 120 "$W/m$C" > "$W/all.$C.$api" 2>&1
            grep -v '^par: ' "$W/all.$C.$api" > "$W/out.$C.$api"
            grep -q 'items on the GPU' "$W/all.$C.$api" || continue
            any=1
            check "$api $C" "$W/out.$C.$api" "$W/all.$C.$api"
        done
        [ $any = 1 ] || echo "math-accuracy-gpu: no $api GPU here, $api not checked"
    done
fi

# WebGPU: wasm32 in headless Chrome, where node and Chrome are present.
NODE=$(command -v node 2>/dev/null) || NODE=""
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
if [ -n "$NODE" ] && [ -x "$CHROME" ]; then
    T=tests/wasm32/threads
    . $T/pages.sh
    mkdir -p "$W/site"
    pages=""
    for XC in $XCS; do
        [ -x "$XC" ] || continue
        C=$(basename "$XC")
        p=par_gpu_math_accuracy.$C
        "$XC" -q -O2 -A wasm32 -H . -o "$W/site/$p.wasm" "$SRC" > "$W/bw.$C" 2>&1 \
            || { echo "FAIL webgpu $C: does not build"; head -3 "$W/bw.$C"; fail=1; continue; }
        timeout 300 "$NODE" "$W/site/$p.js" > "$W/exp.$p" 2>&1 \
            || { echo "FAIL webgpu $C: node run failed"; head -3 "$W/exp.$p"; fail=1; continue; }
        cmp -s "$W/exp.$p" "$EXP" || { echo "FAIL webgpu $C: node output differs from expected"; fail=1; }
        cat > "$W/site/$p.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>$p</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
globalThis.xccOnExit = (c) => put("EXIT " + c);
console.error = console.warn = console.log = (...a) => put("ERR " + a.map(String).join(" "));
globalThis.xccEnv = { XC_PAR: "gpu", XC_PAR_REPORT: "1" };
</script><script src="$p.js"></script></body></html>
HTML
        pages="$pages $p"
        PROBEXC=$XC
    done
    if [ -n "$pages" ]; then
        cat > "$W/site/probe.xc" <<'XC'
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
        "$PROBEXC" -q -O2 -A wasm32 -H . -o "$W/site/probe.wasm" "$W/site/probe.xc" > "$W/bp" 2>&1
        cat > "$W/site/probe.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>probe</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
globalThis.xccOnExit = (c) => put("EXIT " + c);
console.error = console.warn = console.log = (...a) => put("ERR " + a.join(" "));
globalThis.xccEnv = { XC_PAR: "gpu", XC_PAR_REPORT: "1" };
</script><script src="probe.js"></script></body></html>
HTML
        page_server 0 0 "$W/site"; PORT=$PAGE_PORT
        page_chrome 0 "$W/profile" --enable-unsafe-webgpu; DP=$PAGE_DPORT
        page_read "http://127.0.0.1:$PORT/probe.html" 300 $DP "$W/chrome-probe"
        if grep -q 'items on the GPU' "$W/chrome-probe"; then
            for p in $pages; do
                page_read "http://127.0.0.1:$PORT/$p.html" 600 $DP "$W/chrome-$p"
                grep '^OUT ' "$W/chrome-$p" | sed 's/^OUT //' > "$W/out.$p"
                grep '^ERR ' "$W/chrome-$p" > "$W/err.$p"
                grep -q '^EXIT 0' "$W/chrome-$p" || { echo "FAIL webgpu $p: did not exit 0"; fail=1; }
                check "webgpu $p" "$W/out.$p" "$W/err.$p"
            done
        else
            echo "math-accuracy-gpu: no WebGPU adapter ran, WebGPU not checked"
        fi
        page_stop
    fi
fi

[ $fail = 0 ] && echo "--- math-accuracy-gpu: ok ---"
exit $fail
