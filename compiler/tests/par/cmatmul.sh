#!/bin/bash
# cmatmul.sh — a matrix multiply in C or C++ goes to xcc's matrix kernel, as
# one in xc does. tests/par/cmatmul/: mm_f32.c and mm_u32.c over global
# arrays, mm_f32.cpp over std::vector buffers, mm_u32.cpp over std::array
# locals. Each program is built on one thread (--par-style=cpu), where it
# must call the kernel (its name in -S), and lifted (the default), where the
# nest goes to the kernel before the outliner makes functions of the loops
# (#973), so it must call the kernel too; both builds must print clang's
# answer. The f32 programs sum with C's fused multiply-adds (clang's
# llvm.fmuladd), so the kernel is the one that fuses (arm64's `_fast`), and
# mm_f32.cpp's values are not small integers: its sums round, and the bits
# must still be clang++'s. On x86-64 the f32 nests call the kernel's fused
# entry (`_fast`, #993: vfmadd231 at the AVX tiers, multiply then add at the
# base tier, where nothing fuses), and the integer nests stay loops (it has no
# integer kernel); every build still gives clang's answer. mm_alias.cpp's C overlaps A in one new[] buffer: it must stay a
# loop on every host and still print clang++'s answer. mm_new.cpp is its
# control, the same program with C in a new[] buffer of its own: three
# objects, so on arm64 it calls the kernel. Skipped without clang.
#
#   bash tests/par/cmatmul.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
if ! clang++ --version >/dev/null 2>&1; then echo "--- cmatmul: skipped (no clang++) ---"; exit 0; fi
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
D=tests/par/cmatmul
ARCH=$(uname -m)
# clang fuses llvm.fmuladd where the target has FMA, as xcc does: on x86-64
# only with -mfma.
FMA=()
[ "$ARCH" = x86_64 ] && grep -qw fma /proc/cpuinfo 2>/dev/null && FMA=(-mfma)
fail=0
for f in mm_f32.c mm_u32.c mm_f32.cpp mm_u32.cpp mm_new.cpp mm_alias.cpp; do
    case $f in
        *.cpp) CC=clang++; STD=(-std=c++17) ;;
        *) CC=clang; STD=() ;;
    esac
    case $f in
        *f32*|mm_new*|mm_alias*) KF=f32 ;;
        *) KF=i32 ;;
    esac
    # The kernel each host's -S names: arm64's fused f32 entry and its i32
    # one; none on x86-64.
    want_k=""
    [ "$ARCH" = arm64 ] && { [ $KF = f32 ] && want_k="__xt_sme_gemm_f32_fast" || want_k="__xt_sme_gemm_i32"; }
    [ "$ARCH" = x86_64 ] && [ $KF = f32 ] && want_k="__xt_x86_gemm_f32_[a-z0-9]*_fast"
    # One object for A and C: never the kernel.
    [ $f = mm_alias.cpp ] && want_k=
    "$CC" ${STD[@]+"${STD[@]}"} -O2 ${FMA[@]+"${FMA[@]}"} -o "$W/ref" "$D/$f" || { echo "FAIL cmatmul: $CC does not build $f"; fail=1; continue; }
    want=$("$W/ref")
    for style in cpu auto; do
        "$XC" -q -O3 ${STD[@]+"${STD[@]}"} --par-style=$style -H . -S -o "$W/x.s" "$D/$f" > "$W/b" 2>&1 \
            || { echo "FAIL cmatmul: $f ($style) -S does not build"; grep -v warning "$W/b" | head -3; fail=1; continue; }
        if [ -n "$want_k" ]; then
            grep -q "$want_k" "$W/x.s" || { echo "FAIL cmatmul: $f ($style) is not recognised (no $want_k)"; fail=1; }
        else
            [ $f = mm_alias.cpp ] && grep -qE '__xt_(sme|x86)_gemm_' "$W/x.s" && { echo "FAIL cmatmul: $f ($style) calls the kernel though C overlaps A"; fail=1; }
        fi
        "$XC" -q -O3 ${STD[@]+"${STD[@]}"} --par-style=$style -H . -o "$W/x" "$D/$f" > "$W/b" 2>&1 \
            || { echo "FAIL cmatmul: $f ($style) does not build"; grep -v warning "$W/b" | head -3; fail=1; continue; }
        got=$("$W/x")
        [ "$got" = "$want" ] || { echo "FAIL cmatmul: $f ($style) gives '$got', $CC's '$want'"; fail=1; }
    done
done
[ $fail = 0 ] && echo "--- cmatmul: pass ---" || echo "--- cmatmul: FAIL ---"
exit $fail
