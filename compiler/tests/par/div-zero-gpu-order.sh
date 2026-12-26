#!/bin/bash
# div-zero-gpu-order.sh — a par block on the GPU that divides by zero in more
# than one place reports the trap a serial run of the block meets first
# (#1926), as on the CPU's threads (div-zero-order.sh). Item `lo` divides by
# zero at both of the block's divisions: the first is the one a serial run
# meets. Every item from `lo + 4096` on divides by zero at the second alone,
# and there are many more of them, on many more threads. A block of the same
# body with no zero divisor runs first, which shows the GPU takes it.
#
# The report names the first division's site, as the block on one CPU thread
# reports it, with status 70, on each GPU API this host has, at a low `lo`
# (item 0) and a later one (N/3), five runs each; and with WebGPU in headless
# Chrome, against the site node reports, when Chrome and node are here. An API
# with no device here is skipped.
#
#   bash tests/par/div-zero-gpu-order.sh
set -u
export XC_PAR_REMOTE=none
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
cd "$(dirname "$0")/../.." || exit 2
W=$(mktemp -d "${TMPDIR:-/tmp}/par-dzgo.XXXXXX")
trap 'rm -rf "${W:?}"' EXIT
cat > "$W/dzgo.xc" <<'EOF'
#import "Stdio.xc"
#import "Platform.xc"
#import "Par.xc"
#define N 1048576
i32 a[N]; i32 b[N]; i32 c[N];
i32 main(void)
{
    u32 lo = (u32)0;
    if (Platform.env(String.withCString("DZO_MID")).byteLength() > (u32)0)
        lo = (u32)(N / 3);
    u32 hi = lo + (u32)4096;
    for (u32 i = 0; i < N; i++) : serial { a[i] = (i32)i + 7; b[i] = 1; c[i] = 1; }
    // The same body with no zero divisor, which shows the GPU takes it.
    par okgo { for (u32 i in 0..N) { a[i] = a[i] / b[i] + a[i] / c[i]; } }
    for (u32 i = 0; i < N; i++) : serial { c[i] = i >= hi ? 0 : 1; }
    b[lo] = 0;
    c[lo] = 0;
    par dzgo { for (u32 i in 0..N) { a[i] = a[i] / b[i] + a[i] / c[i]; } }
    Stdio.printf("not reached\n");
    return 0;
}
EOF
apis=metal
[ "$XC_PLAT" = linux ] && apis="vulkan cuda"
TO=$(command -v timeout || command -v gtimeout || true)
fail=0; ran=0
for cc in bin/$XC_PLAT/xcc bin/$XC_PLAT/xcc-xc; do
    [ -x "$cc" ] || continue
    n=$(basename "$cc")
    if ! "$cc" -q -O2 -H . -o "$W/dzgo" "$W/dzgo.xc" > "$W/e" 2>&1; then
        echo "FAIL $n: does not build"; head -5 "$W/e"; fail=1; continue
    fi
    for api in $apis; do
        if [ $api = metal ]; then sel=; else sel=$api; fi
        env XC_PAR=gpu ${sel:+XC_PAR_GPU=$sel} XC_PAR_REPORT=1 ${TO:+$TO 120} "$W/dzgo" > "$W/all" 2>&1
        if ! grep -q "par: opened $api:" "$W/all"; then
            echo "skip $n $api: no $api device here"; continue
        fi
        # The block that divides by nonzero values on the GPU: waited for, or
        # committed and drained later (#1322).
        if ! grep -qE 'par: okgo: ([0-9]* items on the GPU|committed, not waited for)' "$W/all"; then
            echo "skip $n $api: the block did not reach a GPU here"; continue
        fi
        ran=1
        for mid in "" 1; do
            case=${mid:+midtrap}; case=${case:-lowtrap}
            # The first a serial run meets: the block on one CPU thread.
            want=$(env ${mid:+DZO_MID=1} XC_PAR=cpu XC_PAR_THREADS=1 ${TO:+$TO 120} "$W/dzgo" 2>&1 \
                   | grep -o 'xcc: dzgo.xc:[0-9]*:[0-9]*: integer division by zero')
            [ -n "$want" ] || { echo "FAIL $n $case: the serial run reported nothing"; fail=1; continue; }
            bad=0
            for rep in 1 2 3 4 5; do
                env ${mid:+DZO_MID=1} XC_PAR=gpu ${sel:+XC_PAR_GPU=$sel} ${TO:+$TO 120} "$W/dzgo" > "$W/out" 2>&1; rc=$?
                got=$(grep -o 'xcc: dzgo.xc:[0-9]*:[0-9]*: integer division by zero' "$W/out")
                if [ $rc != 70 ] || [ "$got" != "$want" ]; then
                    echo "FAIL $n $api $case (run $rep): status $rc"; head -3 "$W/out" | sed 's/^/    /'; fail=1; bad=1; break
                fi
            done
            [ $bad = 0 ] && echo "PASS $n $api $case: the first site, five runs"
        done
    done
done
# WebGPU: the wasm32 build in headless Chrome, its page's exit status and
# message against node's (where a block runs on one thread).
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
NODE=$(command -v node || true)
if [ -x "$CHROME" ] && [ -n "$NODE" ]; then
    mkdir -p "$W/site"
    pages=""
    for cc in bin/$XC_PLAT/xcc bin/$XC_PLAT/xcc-xc; do
        [ -x "$cc" ] || continue
        n=$(basename "$cc")
        "$cc" -q -O2 -A wasm32 -H . -o "$W/site/$n.wasm" "$W/dzgo.xc" > "$W/e" 2>&1 \
            || { echo "FAIL $n webgpu: does not build"; head -3 "$W/e"; fail=1; continue; }
        for mid in "" 1; do
            case=${mid:+midtrap}; case=${case:-lowtrap}
            env=${mid:+, DZO_MID: \"1\"}
            cat > "$W/site/$n-$case.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>dzgo</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
globalThis.xccOnExit = (c) => put("EXIT " + c);
console.error = console.warn = console.log = (...a) => put("ERR " + a.map(String).join(" "));
globalThis.xccEnv = { XC_PAR: "gpu", XC_PAR_REPORT: "1"$env };
</script><script src="$n.js"></script></body></html>
HTML
            pages="$pages $n-$case"
        done
    done
    T=tests/wasm32/threads
    . $T/pages.sh
    page_server 0 1 "$W/site"; PORT=$PAGE_PORT
    page_chrome 0 "$W/profile" --enable-unsafe-webgpu; DP=$PAGE_DPORT
    for p in $pages; do
        page_read "http://127.0.0.1:$PORT/$p.html" 200 $DP "$W/chrome-$p"
    done
    page_stop
    for p in $pages; do
        n=${p%-*}; case=${p##*-}; mid=; [ $case = midtrap ] && mid=1
        if ! grep -qE 'okgo: [0-9]* items on the GPU|okgo: committed' "$W/chrome-$p"; then
            echo "skip $n webgpu $case: the block did not reach a GPU here"; continue
        fi
        ran=1
        want=$(env ${mid:+DZO_MID=1} perl -e 'alarm 300; exec @ARGV' "$NODE" "$W/site/$n.js" 2>&1 \
               | grep -o 'xcc: dzgo.xc:[0-9]*:[0-9]*: integer division by zero')
        got=$(grep -o 'xcc: dzgo.xc:[0-9]*:[0-9]*: integer division by zero' "$W/chrome-$p" | head -1)
        # A page has no exit status: the run stops with the message as an
        # error, and nothing after the block runs.
        if [ -n "$want" ] && [ "$got" = "$want" ] && grep -q '^ERR Error: xcc: dzgo.xc:.*integer division by zero' "$W/chrome-$p" \
           && ! grep -q '^OUT not reached' "$W/chrome-$p"; then
            echo "PASS $n webgpu $case: the first site"
        else
            echo "FAIL $n webgpu $case: got '$got', want '$want'"; grep -E 'ERR|EXIT' "$W/chrome-$p" | head -3 | sed 's/^/    /'; fail=1
        fi
    done
fi
[ $ran = 1 ] || echo "div-zero-gpu-order: no GPU took the block here, nothing checked"
exit $fail
