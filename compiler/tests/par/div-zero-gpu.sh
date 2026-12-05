#!/bin/bash
# div-zero-gpu.sh — an integer divide by zero in a par block on the GPU stops
# the program as it does on the CPU: the block that divides by nonzero values
# runs on the GPU and gives its result, and the one that meets a zero divisor
# stops with "xcc: <file>:<line>:<col>: integer division by zero" and status
# 70, the site rebuilt from the kernel's flag word. Both compilers; each GPU
# API this host has (Metal on macOS, Vulkan and CUDA elsewhere). An API with
# no device here is skipped. WebGPU runs in a browser: benchmark/par's Chrome
# leg drives it.
#
#   bash tests/par/div-zero-gpu.sh
set -u
export XC_PAR_REMOTE=none
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
cd "$(dirname "$0")/../.." || exit 2
W=$(mktemp -d "${TMPDIR:-/tmp}/par-dz.XXXXXX")
trap 'rm -rf "${W:?}"' EXIT
cat > "$W/pdz.xc" <<'EOF'
#import "Stdio.xc"
#import "Par.xc"
#define N 64
i32 a[N]; i32 b[N];
i32 main(void)
{
    for (u32 i = 0; i < N; i++) : serial { a[i] = (i32)i * 10; b[i] = (i32)(i % 7) + 1; }
    par okdiv { for (u32 i in 0..N) { a[i] = a[i] / b[i]; } }
    i32 s = 0;
    for (u32 i = 0; i < N; i++) : serial { s = s + a[i]; }
    Stdio.printf("sum %d\n", s);
    b[5] = 0;
    par zdiv { for (u32 i in 0..N) { a[i] = a[i] / b[i]; } }
    Stdio.printf("not reached\n");
    return 0;
}
EOF
apis=metal
# macOS has no timeout(1); GNU coreutils' gtimeout if it is there, else none.
TO=$(command -v timeout || command -v gtimeout || true)
[ "$XC_PLAT" = linux ] && apis="vulkan cuda"
fail=0; ran=0
for c in bin/$XC_PLAT/xcc bin/$XC_PLAT/xcc-xc; do
    [ -x "$c" ] || continue
    n=$(basename "$c")
    if ! "$c" -q -O2 -H . -o "$W/pdz" "$W/pdz.xc" > "$W/e" 2>&1; then
        echo "FAIL $n: does not build"; head -5 "$W/e"; fail=1; continue
    fi
    for api in $apis; do
        # Metal is the macOS default; elsewhere the API is asked for by name.
        if [ $api = metal ]; then sel=; else sel=$api; fi
        env XC_PAR=gpu ${sel:+XC_PAR_GPU=$sel} XC_PAR_REPORT=1 ${TO:+$TO 120} "$W/pdz" > "$W/all" 2>&1; rc=$?
        if ! grep -q "par: opened $api:" "$W/all"; then
            echo "skip $n $api: no $api device here"
            continue
        fi
        if ! grep -q 'par: okdiv: [0-9]* items on the GPU' "$W/all"; then
            echo "skip $n $api: the block did not reach a GPU here ($(grep -m1 'stays on the CPU\|no .* device\|could not' "$W/all" | cut -c1-80))"
            continue
        fi
        ran=1
        want='xcc: pdz.xc:13:51: integer division by zero'
        if [ $rc = 70 ] && grep -qx 'sum 7547' "$W/all" && grep -qxF "$want" "$W/all" && ! grep -q 'not reached' "$W/all"; then
            echo "PASS $n $api"
        else
            echo "FAIL $n $api: status $rc"; grep -v '^par:' "$W/all" | head -5 | sed 's/^/    /'; fail=1
        fi
    done
done
[ $ran = 1 ] || echo "div-zero-gpu: no GPU took the block here, nothing checked"
exit $fail
