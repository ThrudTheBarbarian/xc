#!/bin/bash
# simd-watch-threads.sh — many CPU lanes write a watched block at once
# (2026-10-26). The first fault made the pages writable; every later one,
# already in flight, was taken for a real access violation (SIGBUS, SIGSEGV,
# 0xC0000005). fixtures/simd_watch_threads.xc watches a 4 MB block and has a
# par block on the CPU lanes write it, 200 times; it must finish with its sum.
# fixtures/simd_park_threads.xc is the same for a PARKED block (a GPU's
# resident output): 16 threads read it at once, 400 times, and a lane whose
# handler ran after another lane had fetched the block was taken for a real
# access violation on Windows. On the Windows host too, with XTC_WIN64_HOST,
# where the parked fixture runs several times (SWT_PARK_RUNS, default 5).
#
#   [XTC_WIN64_HOST=<host>] bash tests/driver/simd-watch-threads.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
F=tests/fixtures/simd_watch_threads.xc
WANT=$(cat tests/fixtures/simd_watch_threads.expected.out)
"$XC" -q -O2 -H . -o "$W/p" "$F" || { echo "FAIL simd-watch-threads: does not build"; exit 1; }
got=$(XC_PAR=cpu "$W/p" 2>&1); rc=$?
[ "$rc" = 0 ] && [ "$got" = "$WANT" ] || { echo "FAIL simd-watch-threads: rc $rc, '$got'"; fail=1; }
FP=tests/fixtures/simd_park_threads.xc
WANTP=$(cat tests/fixtures/simd_park_threads.expected.out)
"$XC" -q -O2 -H . -o "$W/pp" "$FP" || { echo "FAIL simd-watch-threads: the parked fixture does not build"; exit 1; }
got=$("$W/pp" 2>&1); rc=$?
[ "$rc" = 0 ] && [ "$got" = "$WANTP" ] || { echo "FAIL simd-watch-threads (parked): rc $rc, '$got'"; fail=1; }
WH=${XTC_WIN64_HOST:-}
if [ -n "$WH" ]; then
    SSHO="-o BatchMode=yes -o LogLevel=ERROR"
    "$XC" -q -A win64 -O2 -H . -o "$W/p.exe" "$F" || { echo "FAIL simd-watch-threads: win64 build"; exit 1; }
    "$XC" -q -A win64 -O2 -H . -o "$W/pp.exe" "$FP" || { echo "FAIL simd-watch-threads: win64 build of the parked fixture"; exit 1; }
    # A directory of its own on the host, removed after: fixed names in the
    # home directory collide between gate legs that share the host.
    WD="xc-swt-$$-$RANDOM"
    ssh $SSHO "$WH" "New-Item -ItemType Directory $WD | Out-Null" || { echo "FAIL simd-watch-threads: no scratch dir"; exit 1; }
    scp $SSHO -q "$W/p.exe" "$W/pp.exe" "$WH:$WD/" || { echo "FAIL simd-watch-threads: copy"; exit 1; }
    got=$(ssh $SSHO "$WH" "cd $WD; "'$env:XC_PAR="cpu"; .\p.exe; "rc=$LASTEXITCODE"' | tr -d '\r' | tr '\n' ' ')
    [ "$got" = "$WANT rc=0 " ] || { echo "FAIL simd-watch-threads: win64 gives '$got'"; fail=1; }
    RUNS=${SWT_PARK_RUNS:-5}
    got=$(ssh $SSHO "$WH" "cd $WD; "'$bad = 0; for ($i = 0; $i -lt '"$RUNS"'; $i++) { $o = (.\pp.exe 2>&1 | Out-String).Trim(); if ($LASTEXITCODE -ne 0 -or $o -ne "'"$WANTP"'") { $bad++; "run $i rc=$LASTEXITCODE $o" } }; "bad=$bad"' | tr -d '\r' | tr '\n' ' ')
    [ "$got" = "bad=0 " ] || { echo "FAIL simd-watch-threads: win64 parked runs: $got"; fail=1; }
    ssh $SSHO "$WH" "Remove-Item -Recurse -Force $WD" 2>/dev/null
fi
[ $fail = 0 ] && echo "simd-watch-threads: ok"
exit $fail
