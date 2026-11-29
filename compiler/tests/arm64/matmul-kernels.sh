#!/bin/bash
# matmul-kernels.sh — every matrix kernel an arm64 Mac can run gives the same
# result (#799). The matmul fixtures are built once and run with
# XC_MATMUL_KERNEL forced to sme, amx and neon: each run's output must be the
# fixture's expected output. A kernel the CPU lacks falls back with a note on
# stderr (checked present when that happens), never a different answer.
# Meant for the macOS legs: an M4 runs SME and NEON (AMX falls back to SME),
# an M1-M3 runs AMX and NEON (SME falls back).
#
#   bash tests/arm64/matmul-kernels.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] || { echo "matmul-kernels: arm64 macOS only, skipped"; exit 0; }
XC=${XC:-bin/osx/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0; runs=0
for f in sme_matmul_exact matmul_k_blocks matmul_fused_or_iso matmul_nan_blocks; do
    "$XC" -q -H . -o "$W/$f" "tests/fixtures/$f.xc" > "$W/$f.build" 2>&1 || { echo "FAIL build $f"; fail=$((fail+1)); continue; }
    for k in sme amx neon; do
        XC_MATMUL_KERNEL=$k "$W/$f" > "$W/out" 2> "$W/err"
        runs=$((runs+1))
        if ! cmp -s "$W/out" "tests/fixtures/$f.expected.out"; then
            echo "FAIL $f XC_MATMUL_KERNEL=$k: output differs"; fail=$((fail+1))
        elif [ -s "$W/err" ] && ! grep -q "^xc: XC_MATMUL_KERNEL=$k, but" "$W/err"; then
            echo "FAIL $f XC_MATMUL_KERNEL=$k: unexpected stderr: $(head -1 "$W/err")"; fail=$((fail+1))
        fi
    done
done
echo "matmul-kernels: $runs runs, $fail failed"
[ "$fail" -eq 0 ]
