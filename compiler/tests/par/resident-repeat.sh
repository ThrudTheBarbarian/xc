#!/bin/bash
# resident-repeat.sh — outputs kept on a CUDA card between runs, repeated, on
# the Windows host (#784, #798). There a page-aligned block is a section
# mapped twice, and the driver registers it and copies to and from it through
# the second view while the runtime parks the program's (no-access). Before,
# the driver saw the program's view, and a park of pages it had locked left
# CUDA failing with out of memory in most runs of these fixtures. Each runs
# REPEAT times (default 20) with residency at its default (on, for a program
# of xc alone) under XC_PAR=gpu, and again under XC_PAR=gpus (every GPU the
# host has); every run gives its expected output, and the report shows blocks
# kept on the card. Skipped without XTC_WIN64_HOST. WIN_EXES=<dir> takes the
# win64 programs from there (<fixture>.exe) instead of building them.
#
#   XTC_WIN64_HOST=<host> [REPEAT=20] [WIN_EXES=<dir>] bash tests/par/resident-repeat.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
WH=${XTC_WIN64_HOST:-}
[ -n "$WH" ] || { echo "--- resident-repeat: skipped (no XTC_WIN64_HOST) ---"; exit 0; }
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
REPEAT=${REPEAT:-20}
FX="par_alternate_blocks par_auto_simd par_guard_offset par_guard_two par_heap_structs par_pin_free par_pin_free_mixed par_simd_buffers par_writes_own"
SSHO="-o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=10"
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
WD="xc-resrep-$$-$RANDOM"
fail=0
ssh $SSHO "$WH" 'nvidia-smi -L' 2>/dev/null | grep -q '^GPU ' || { echo "--- resident-repeat: skipped (no NVIDIA card on $WH) ---"; exit 0; }
ssh $SSHO "$WH" "New-Item -ItemType Directory $WD | Out-Null" || { echo "FAIL resident-repeat: no scratch dir on $WH"; exit 1; }
for b in $FX; do
    if [ -n "${WIN_EXES:-}" ]; then
        cp "$WIN_EXES/$b.exe" "$W/$b.exe" || { echo "FAIL resident-repeat: no $b.exe in $WIN_EXES"; fail=1; continue; }
    else
        "$XC" -q -A win64 -O2 -H . -o "$W/$b.exe" "tests/fixtures/$b.xc" > "$W/$b.build" 2>&1 || { echo "FAIL resident-repeat: $b win64 build"; fail=1; continue; }
    fi
    scp $SSHO -q "$W/$b.exe" "$WH:$WD/$b.exe" || { echo "FAIL resident-repeat: copy $b to $WH"; fail=1; }
done
# Residency must be in use, not merely harmless: one run with the report.
ssh $SSHO "$WH" "cd $WD; cmd /c 'set XC_PAR=gpu&& set XC_PAR_REPORT=1&& par_pin_free.exe 2>&1'" 2>/dev/null | tr -d '\r' > "$W/report"
grep -q 'kept on the GPU' "$W/report" || { echo "FAIL resident-repeat: nothing was kept on the GPU by default"; grep '^par:' "$W/report" | head -5; fail=1; }
for mode in gpu gpus; do
    for b in $FX; do
        [ -f "$W/$b.exe" ] || continue
        ssh $SSHO "$WH" "cd $WD; \$env:XC_PAR='$mode'; for (\$i = 1; \$i -le $REPEAT; \$i++) { '=== ' + \$i; & .\\$b.exe 2>\$null }" 2>/dev/null | tr -d '\r' > "$W/$b.$mode"
        bad=""
        for i in $(seq 1 "$REPEAT"); do
            awk -v i="$i" '$0 == "=== " i { on = 1; next } /^=== / { if (on) exit } on' "$W/$b.$mode" | cmp -s - "tests/fixtures/$b.expected.out" || bad="$bad $i"
        done
        [ -z "$bad" ] || { echo "FAIL resident-repeat: $b with XC_PAR=$mode, runs$bad of $REPEAT"; fail=1; }
    done
done
ssh $SSHO "$WH" "Remove-Item -Recurse -Force $WD" 2>/dev/null
[ $fail = 0 ] && echo "--- resident-repeat: ok ($REPEAT runs of each, gpu and gpus, on $WH) ---"
exit $fail
