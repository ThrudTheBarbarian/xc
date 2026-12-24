#!/bin/bash
# amx-native.sh — the int8 matrix kernels' AMX tier (#154) on a real AMX
# machine, over ssh, as the CUDA tests run on their host. matmul_int8 is
# built here for x86-64 Linux, static (the AMX machine has no xcc runtime
# library and may have another glibc), and only the binary goes to a scratch directory
# on XTC_AMX_HOST (user@host). There it must print its expected output three
# ways, each kernel naming its tier on stderr (XC_MATMUL_NOTE):
#   - as built: every kernel chooses AMX;
#   - XC_MATMUL_KERNEL=vnni: every kernel uses VNNI;
#   - XC_SIMD=avx2: the AVX2 tier.
# The scratch directory is removed afterwards. The AMX host is a temporary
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
"$XC" -q -O2 -A x86_64 -static -o "$W/mi8" tests/fixtures/matmul_int8.xc 2> "$W/build.log" \
    || { echo "amx-native: matmul_int8 does not build: $(head -3 "$W/build.log")"; exit 1; }
R=$($SSH "$H" 'mktemp -d "$HOME/xc-amx.XXXXXX"') || { echo "amx-native: no scratch directory on the host"; exit 1; }
case "$R" in */xc-amx.??????) ;; *) echo "amx-native: unexpected scratch directory '$R'"; exit 1 ;; esac
cleanup() { $SSH "$H" "rm -rf '$R'" 2>/dev/null; rm -rf "$W"; }
trap cleanup EXIT
scp -q -o BatchMode=yes "$W/mi8" "$H:$R/mi8" || { echo "amx-native: copy to the host failed"; exit 1; }
fail=0
one() {  # <label> <env> <tier every kernel must name>
    $SSH "$H" "cd '$R' && env XC_MATMUL_NOTE=1 $2 ./mi8" > "$W/out" 2> "$W/err"
    cmp -s "$W/out" tests/fixtures/matmul_int8.expected.out \
        || { echo "FAIL $1: $(diff "$W/out" tests/fixtures/matmul_int8.expected.out | head -3 | tr '\n' ' ') | $(grep -v '^xc: ' "$W/err" | tail -2 | tr '\n' ' ')"; fail=1; }
    if [ -n "$3" ]; then
        n=$(grep -c "^xc: int8 matmul: $3\$" "$W/err"); o=$(grep -c '^xc: int8 matmul:' "$W/err")
        [ "$n" -ge 1 ] && [ "$n" = "$o" ] || { echo "FAIL $1: tiers chosen: $(grep '^xc: int8' "$W/err" | sort | uniq -c | tr '\n' ' ')"; fail=1; }
    fi
}
one "as built (AMX)" "" amx
one "XC_MATMUL_KERNEL=vnni" "XC_MATMUL_KERNEL=vnni" vnni
one "XC_SIMD=avx2" "XC_SIMD=avx2" ""
[ "$fail" = 0 ] && echo "amx-native: ok" || echo "amx-native: FAILED"
exit $fail
