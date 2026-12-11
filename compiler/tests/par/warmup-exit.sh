#!/bin/bash
# warmup-exit.sh — a program may exit while par is still opening the GPU in
# the background (#230). exit() then runs the atexit handlers with the
# warm-up thread inside the driver; Mesa's Vulkan driver frees its process
# name in one, and the instance creation crashed on it (#1283), or hung.
# The runtime now waits for the opening before exit() runs: at main's
# return and in Process.exit. This exits a few milliseconds into the
# opening, both ways, with the GPU wanted; a crash or a hang (10 s) fails.
# Both compilers' builds are checked natively; on Linux the win64 build
# runs under Wine and the static x86-64 link too.
#
#   bash tests/par/warmup-exit.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/par/warmup-exit.xc
ulimit -c 0
fail=0
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    "$XC" -q -O2 -H . -o "$W/w.$C" "$F" > "$W/b.$C" 2>&1 || { echo "FAIL warmup-exit ($C): no build: $(head -c 300 "$W/b.$C")"; fail=1; continue; }
    for how in return exit; do
        bad=0
        for d in 0 2 3 4 5 6 7 8 10 12; do
            for i in 1 2 3; do
                arg=""; [ $how = exit ] && arg=x
                mkdir -p "$W/st"
                XC_PAR=gpu XCC_SETTINGS_DIR="$W/st" timeout -s KILL 10 "$W/w.$C" $d $arg > /dev/null 2>&1
                rc=$?
                [ $rc = 0 ] || { bad=$((bad + 1)); [ $rc = 137 ] && echo "  hung: $C $how, ${d} ms" || echo "  status $rc: $C $how, ${d} ms"; }
            done
        done
        [ $bad = 0 ] || { echo "FAIL warmup-exit ($C, $how): $bad of 30 runs failed"; fail=1; }
    done
done
# win64 (under Wine) and the static x86-64 link wait the same way (#1376):
# their start code went from main straight to exit.
run_leg() {     # run_leg NAME BINARY-AND-PREFIX...
    local name=$1; shift
    for how in return exit; do
        bad=0
        for d in 0 2 3 5 8 12; do
            for i in 1 2 3; do
                arg=""; [ $how = exit ] && arg=x
                mkdir -p "$W/st"
                XC_PAR=gpu XCC_SETTINGS_DIR="$W/st" timeout -s KILL 30 "$@" $d $arg > "$W/o" 2>&1
                rc=$?
                grep -q "page fault\|Unhandled exception" "$W/o" && rc=99
                [ $rc = 0 ] || { bad=$((bad + 1)); echo "  status $rc: $name $how, ${d} ms"; }
            done
        done
        [ $bad = 0 ] || { echo "FAIL warmup-exit ($name, $how): $bad of 18 runs failed"; fail=1; }
    done
}
if [ "$PLAT" = linux ] && [ -x bin/linux/xcc-xc ]; then
    if command -v wine > /dev/null 2>&1; then
        if bin/linux/xcc-xc -q -O2 -H . -A win64 -o "$W/w.exe" "$F" > "$W/b.w" 2>&1; then
            export WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;"
            run_leg win64 wine "$W/w.exe"
        else
            echo "FAIL warmup-exit (win64): no build: $(head -c 300 "$W/b.w")"; fail=1
        fi
    fi
    if bin/linux/xcc-xc -q -O2 -H . -A x86_64 -static -o "$W/w.static" "$F" > "$W/b.s" 2>&1; then
        run_leg x86_64-static "$W/w.static"
    elif ! grep -q "musl" "$W/b.s"; then
        echo "FAIL warmup-exit (x86_64 -static): no build: $(head -c 300 "$W/b.s")"; fail=1
    fi
fi
[ $fail = 0 ] && echo "--- warmup-exit: ok ---"
exit $fail
