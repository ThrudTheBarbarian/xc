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
# A block that divides binds the flag word in the slot after its arrays; a
# later block reading an array the GPU already holds at that slot must find it
# whole (#1427: Vulkan skipped the upload and read the array with its first
# word zeroed). pslot.xc checks it against its own XC_PAR=cpu answer.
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
cat > "$W/pslot.xc" <<'EOF'
#import "Stdio.xc"
#import "Par.xc"
#define SIZE 131072
u32 hsh(u32* a)
{
    u32 h = (u32)2166136261;
    for (u32 i = 0; i < SIZE; i++) : serial
        h = (h ^ a[i]) * (u32)16777619;
    return h;
}
void later(u32* a0, u32* a2, u32* a3)
{
    par slot_mul { for (u32 i in 0..SIZE) { a0[i] = a3[i] * a2[i]; } }
    par slot_mix { for (u32 i in 0..SIZE) { a2[i] = a0[i] * (u32)0x9e3779b1 + i; } }
}
i32 main(void)
{
    u32* a0 = new u32[SIZE]; u32* a1 = new u32[SIZE];
    u32* a2 = new u32[SIZE]; u32* a3 = new u32[SIZE];
    for (u32 i = 0; i < SIZE; i++) : serial
    {
        a0[i] = i * (u32)2654435761 + (u32)4857; a1[i] = i * (u32)2654435763 + (u32)41850;
        a2[i] = i * (u32)2654435765 + (u32)29141; a3[i] = i * (u32)2654435767 + (u32)38875;
    }
    par slot_add { for (u32 i in 0..SIZE) { a1[i] = a3[i] + a2[i]; } }
    par slot_div { for (u32 i in 0..SIZE / 2) { a0[i] = a1[i] / ((a1[i] & (u32)7) | (u32)1); } }
    later(a0, a2, a3);
    Stdio.printf("hash %08x\n", hsh(a2));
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
    if ! "$c" -q -O2 -H . -o "$W/pslot" "$W/pslot.xc" > "$W/e" 2>&1; then
        echo "FAIL $n: pslot.xc does not build"; head -5 "$W/e"; fail=1; continue
    fi
    XC_PAR=cpu "$W/pslot" > "$W/slot.cpu" 2>/dev/null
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
        env XC_PAR=gpu ${sel:+XC_PAR_GPU=$sel} XC_PAR_REPORT=1 ${TO:+$TO 120} "$W/pslot" > "$W/sall" 2>&1
        if grep -q 'par: slot_mul: [0-9]* items on the GPU' "$W/sall"; then
            if grep -v '^par:' "$W/sall" | cmp -s - "$W/slot.cpu"; then
                echo "PASS $n $api: a block after a dividing one reads its arrays whole"
            else
                echo "FAIL $n $api: a block after a dividing one read a stale array (#1427)"; fail=1
            fi
        else
            echo "skip $n $api: pslot's blocks did not reach a GPU here"
        fi
    done
done
[ $ran = 1 ] || echo "div-zero-gpu: no GPU took the block here, nothing checked"
exit $fail
