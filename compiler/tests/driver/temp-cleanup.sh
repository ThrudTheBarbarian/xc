#!/bin/bash
# temp-cleanup.sh — a compile leaves nothing in $TMPDIR, however it ends: a
# build, -S, -c, --emit-lib, a compile error, and a run stopped by SIGTERM or
# SIGINT part-way (a job's timeout, Ctrl-C, a gate's kill). A stopped run used
# to leave its scratch directory behind, a compile of the compiler 300 MB of
# it, and a host's temporary directory filled up with them.
#
#   bash tests/driver/temp-cleanup.sh
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
T="$W/tmp"; mkdir -p "$T"
fail=0
printf 'i32 main(void) { return 0; }\n' > "$W/ok.xc"
printf 'i32 main(void) { return nope; }\n' > "$W/bad.xc"
# Job control: a background job of a script otherwise starts with SIGINT
# ignored, and a run that ignores it is left alone.
set -m
left() { ls -A "$T"; }
clear() { find "$T" -mindepth 1 -delete; }
for XC in ${XC:-bin/$PLAT/xcc-xc bin/$PLAT/xcc}; do
    [ -x "$XC" ] || continue
    for mode in build -S -c --emit-lib error; do
        case $mode in
            build)  args=(-o "$W/ok" "$W/ok.xc") ;;
            -S)     args=(-S -o "$W/ok.s" "$W/ok.xc") ;;
            -c)     args=(-c -o "$W/ok.o" "$W/ok.xc") ;;
            --emit-lib) args=(--emit-lib -o "$W/libOk" "$W/ok.xc") ;;
            error)  args=(-o "$W/bad" "$W/bad.xc") ;;
        esac
        TMPDIR="$T" "$XC" -q -H . "${args[@]}" > /dev/null 2>&1
        [ -z "$(left)" ] || { echo "FAIL $XC $mode: left $(left)"; fail=1; }
        clear
    done
    # Stopped part-way. A par program takes long enough to catch: the signal
    # goes once the run has made its scratch directory (if it makes one), or
    # after a second.
    for sig in TERM INT; do
        TMPDIR="$T" "$XC" -q -H . -O2 -o "$W/par" tests/fixtures/par_basic.xc > /dev/null 2>&1 &
        pid=$!
        for i in $(seq 1 20); do
            [ -n "$(left)" ] && break
            kill -0 $pid 2>/dev/null || break
            sleep 0.05
        done
        kill -$sig $pid 2>/dev/null
        wait $pid 2>/dev/null
        sleep 0.2
        [ -z "$(left)" ] || { echo "FAIL $XC SIG$sig: left $(left)"; fail=1; }
        clear
    done
done
[ $fail = 0 ] && echo "--- temp-cleanup: pass ---" || echo "--- temp-cleanup: FAIL ---"
exit $fail
