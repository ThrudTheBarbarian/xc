#!/bin/bash
# warmup-settings.sh — the GPU warm-up decided from the program's settings
# (#230, #1709). Par.warmUp opens the GPU in the background when the settings
# ask for one (here `par.q = gpu`), not only when XC_PAR=gpu does. On macOS
# the settings are read on the warm-up thread rather than in main, and the
# process may end before that thread has decided, or at any instruction of
# it: so the thread only reads the settings, and a record of another compiler
# version is purged by the first use of the store, on the thread that uses
# it. tests/par/warmup-exit.xc, built by both compilers:
#   - settings asking for a GPU, 300 ms run, the block never runs: the device
#     is opened in the background, and the settings file is left as it was;
#   - the same with the block run: the other version's record is purged and
#     the setting kept;
#   - no settings: nothing is opened;
#   - settings asking for a GPU, ending at once, 20 runs each way: returning
#     from main, Process.exit, a division by zero (status 70, which waits for
#     nothing), and main writing and reading a file of its own while the
#     thread reads the settings. Every run ends with its status, and the
#     settings file is never left empty or cut short.
#
#   bash tests/par/warmup-settings.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/par/warmup-exit.xc
ulimit -c 0
fail=0
STORE='par.q = gpu
par.learned.v0old.x = 1,2,3,4'
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    P="$W/warmup-exit"
    "$XC" -q -O2 -H . -o "$P" "$F" > "$W/b" 2>&1 || { echo "FAIL warmup-settings ($C): no build: $(head -c 300 "$W/b")"; fail=1; continue; }
    S="$W/st.$C"; mkdir -p "$S"
    printf '%s\n' "$STORE" > "$S/warmup-exit.conf"
    XCC_SETTINGS_DIR="$S" XC_PAR_REPORT=1 timeout -s KILL 30 "$P" 300 > "$W/o" 2>&1
    grep -q 'in the background' "$W/o" || { echo "FAIL warmup-settings ($C): par.q = gpu did not open the device in the background: $(head -c 300 "$W/o")"; fail=1; }
    [ "$(cat "$S/warmup-exit.conf")" = "$STORE" ] || { echo "FAIL warmup-settings ($C): the warm-up changed the settings: '$(cat "$S/warmup-exit.conf")'"; fail=1; }
    XCC_SETTINGS_DIR="$S" timeout -s KILL 30 "$P" 0 r a b c d > "$W/o" 2>&1 || { echo "FAIL warmup-settings ($C): the run with the block failed: $(head -c 300 "$W/o")"; fail=1; }
    grep -qx 'par.q = gpu' "$S/warmup-exit.conf" || { echo "FAIL warmup-settings ($C): the setting was lost: '$(cat "$S/warmup-exit.conf")'"; fail=1; }
    grep -q 'v0old' "$S/warmup-exit.conf" && { echo "FAIL warmup-settings ($C): another version's record was not purged when the store was used"; fail=1; }
    E="$W/empty.$C"; mkdir -p "$E"
    XCC_SETTINGS_DIR="$E" XC_PAR_REPORT=1 timeout -s KILL 30 "$P" 50 > "$W/o" 2>&1
    grep -q 'in the background' "$W/o" && { echo "FAIL warmup-settings ($C): no settings, yet a device was opened"; fail=1; }
    for how in return exit zero files; do
        bad=0
        case $how in return) arg=""; want=0 ;; exit) arg=x; want=0 ;; zero) arg=z; want=70 ;; files) arg=f; want=0 ;; esac
        for i in $(seq 1 20); do
            printf '%s\n' "$STORE" > "$S/warmup-exit.conf"
            (cd "$W" && XCC_SETTINGS_DIR="$S" timeout -s KILL 10 "$P" 0 $arg > /dev/null 2>&1)
            rc=$?
            [ $rc = $want ] || { bad=$((bad + 1)); echo "  status $rc, not $want: $C $how, run $i"; }
            grep -qx 'par.q = gpu' "$S/warmup-exit.conf" || { bad=$((bad + 1)); echo "  settings cut short: $C $how, run $i: '$(cat "$S/warmup-exit.conf")'"; }
        done
        [ $bad = 0 ] || { echo "FAIL warmup-settings ($C, $how): $bad failures in 20 runs"; fail=1; }
    done
done
[ $fail = 0 ] && echo "--- warmup-settings: ok ---"
exit $fail
