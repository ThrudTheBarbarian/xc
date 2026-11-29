#!/bin/bash
# resident-reassign.sh — a result kept on a CUDA card and then replaced stays
# on the card until something reads it (#846). tests/fixtures/
# par_resident_reassign.xc computes `e = a * k` four times, holding the first
# value as `keep`, then reads `keep` and the last `e`. With XC_PAR_RESIDENT=1
# the report shows exactly those two copied back, and the answer is the
# CPU's. On the Windows host (XTC_WIN64_HOST) and a Linux host with an
# NVIDIA card (XTC_LINUX_CUDA_HOST); skipped without either.
#
#   [XTC_WIN64_HOST=<host>] [XTC_LINUX_CUDA_HOST=<host>] bash tests/par/resident-reassign.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
WH=${XTC_WIN64_HOST:-}
LH=${XTC_LINUX_CUDA_HOST:-}
[ -n "$WH" ] || [ -n "$LH" ] || { echo "resident-reassign: no XTC_WIN64_HOST or XTC_LINUX_CUDA_HOST, skipped"; exit 0; }
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
SSHO="-o BatchMode=yes -o LogLevel=ERROR"
F=tests/fixtures/par_resident_reassign.xc
WANT=$(cat tests/fixtures/par_resident_reassign.expected.out)
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
ran=""
check() {  # label, output file
    if ! grep -q 'par: CUDA device' "$2"; then
        echo "resident-reassign: no CUDA device on $1, skipped there"; return
    fi
    got=$(grep -v '^par:' "$2" | grep -v '^error:')
    [ "$got" = "$WANT" ] || { echo "FAIL resident-reassign ($1): '$got', wanted '$WANT'"; fail=1; }
    n=$(grep -c 'fetched from the GPU' "$2")
    [ "$n" = 2 ] || { echo "FAIL resident-reassign ($1): $n arrays copied back, wanted 2 (keep and the last e)"; fail=1; }
    ran="$ran $1"
}
if [ -n "$WH" ]; then
    "$XC" -q -A win64 -O2 -H . -o "$W/rr.exe" "$F" || { echo "FAIL resident-reassign: win64 build"; exit 1; }
    WD="xc-resreassign-$$-$RANDOM"
    ssh $SSHO "$WH" "New-Item -ItemType Directory $WD | Out-Null" || { echo "FAIL resident-reassign: no scratch dir on $WH"; exit 1; }
    scp $SSHO -q "$W/rr.exe" "$WH:$WD/rr.exe" || { echo "FAIL resident-reassign: copy"; exit 1; }
    ssh $SSHO "$WH" "cd $WD; cmd /c 'set XC_PAR=gpu&& set XC_PAR_RESIDENT=1&& set XC_PAR_REPORT=1&& rr.exe 2>&1'; cd ..; Remove-Item -Recurse -Force $WD" \
        | tr -d '\r' > "$W/out" 2>&1
    check "$WH" "$W/out"
fi
if [ -n "$LH" ]; then
    "$XC" -q --no-runtime-lib -A x86_64 -dynamic -O2 -H . -o "$W/rr" "$F" || { echo "FAIL resident-reassign: x86-64 build"; exit 1; }
    RD=$(ssh $SSHO "$LH" 'mktemp -d /tmp/xc-resreassign.XXXXXX') || { echo "FAIL resident-reassign: no scratch dir on $LH"; exit 1; }
    scp $SSHO -q "$W/rr" "$LH:$RD/rr" || { echo "FAIL resident-reassign: copy to $LH"; exit 1; }
    ssh $SSHO "$LH" "cd $RD && XC_PAR=gpu XC_PAR_RESIDENT=1 XC_PAR_REPORT=1 ./rr 2>&1; cd / && rm -rf $RD" > "$W/lout" 2>&1
    check "$LH" "$W/lout"
fi
[ $fail = 0 ] && echo "resident-reassign: ok (${ran# })"
exit $fail
