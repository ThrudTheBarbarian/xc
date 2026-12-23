#!/bin/bash
# amx-native.sh — the int8 and bf16 matrix kernels' AMX tiers (#154) on a real AMX
# machine, over ssh, as the CUDA tests run on their host. matmul_int8 is
# built here for x86-64 Linux, static (the AMX machine has no xcc runtime
# library and may have another glibc), and only the binary goes to a scratch directory
# on XTC_AMX_HOST (user@host). There it must print its expected output three
# ways, each kernel naming its tier on stderr (XC_MATMUL_NOTE):
#   - as built: every kernel chooses AMX;
#   - XC_MATMUL_KERNEL=vnni: every kernel uses VNNI;
#   - XC_SIMD=avx2: the AVX2 tier.
# Then matmul_bf16 (the exact kernel, bit for bit with the loop) and
# matmul_bf16_speed (:goal(speed): AMX as built, then AVX512-BF16 with
# XC_MATMUL_KERNEL=vnni). The scratch directory is removed afterwards. The AMX host is a temporary
# cloud machine: when it cannot be reached this prints "amx: host
# unreachable, skipped" and passes; tests/x86_64/amx-sde.sh is the check that
# always runs.
#
#   XTC_AMX_HOST=user@host bash tests/x86_64/amx-native.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
H=${XTC_AMX_HOST:?XTC_AMX_HOST=user@host names the AMX machine}
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XC=${XC:-bin/$XC_PLAT/xcc-xc}
SSH="ssh -o BatchMode=yes -o ConnectTimeout=15"
$SSH "$H" true 2>/dev/null || { echo "amx: host unreachable, skipped"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
for f in matmul_int8 matmul_bf16 matmul_bf16_speed; do
    "$XC" -q -O2 -A x86_64 -static -o "$W/$f" tests/fixtures/$f.xc 2> "$W/build.log" \
        || { echo "amx-native: $f does not build: $(head -3 "$W/build.log")"; exit 1; }
done
R=$($SSH "$H" 'mktemp -d "$HOME/xc-amx.XXXXXX"') || { echo "amx-native: no scratch directory on the host"; exit 1; }
case "$R" in */xc-amx.??????) ;; *) echo "amx-native: unexpected scratch directory '$R'"; exit 1 ;; esac
cleanup() { $SSH "$H" "rm -rf '$R'" 2>/dev/null; rm -rf "$W"; }
trap cleanup EXIT
scp -q -o BatchMode=yes "$W/matmul_int8" "$W/matmul_bf16" "$W/matmul_bf16_speed" "$H:$R/" \
    || { echo "amx-native: copy to the host failed"; exit 1; }
fail=0
one() {  # <fixture> <label> <env> <kind: int8|bf16> <tier every kernel must name>
    $SSH "$H" "cd '$R' && env XC_MATMUL_NOTE=1 $3 ./$1" > "$W/out" 2> "$W/err"
    cmp -s "$W/out" tests/fixtures/$1.expected.out \
        || { echo "FAIL $1 $2: $(diff "$W/out" tests/fixtures/$1.expected.out | head -3 | tr '\n' ' ') | $(grep -v '^xc: ' "$W/err" | tail -2 | tr '\n' ' ')"; fail=1; }
    if [ -n "$5" ]; then
        n=$(grep -c "^xc: $4 matmul: $5\$" "$W/err"); o=$(grep -c "^xc: $4 matmul:" "$W/err")
        [ "$n" -ge 1 ] && [ "$n" = "$o" ] || { echo "FAIL $1 $2: tiers chosen: $(grep '^xc: ' "$W/err" | sort | uniq -c | tr '\n' ' ')"; fail=1; }
    fi
}
one matmul_int8 "as built (AMX)" "" int8 amx
one matmul_int8 "XC_MATMUL_KERNEL=vnni" "XC_MATMUL_KERNEL=vnni" int8 vnni
one matmul_int8 "XC_SIMD=avx2" "XC_SIMD=avx2" int8 ""
one matmul_bf16 "exact" "" bf16 ""
one matmul_bf16_speed "as built (AMX)" "" bf16 amx
one matmul_bf16_speed "XC_MATMUL_KERNEL=vnni" "XC_MATMUL_KERNEL=vnni" bf16 vnni
[ "$fail" = 0 ] && echo "amx-native: ok" || echo "amx-native: FAILED"
exit $fail
