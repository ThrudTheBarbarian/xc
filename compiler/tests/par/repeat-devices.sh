#!/bin/bash
# repeat-devices.sh — par blocks split across devices give the same answer
# every time, not just once. Every running par fixture is run once with its
# report on; each whose blocks ran in tiles across two or more workers is then
# run REPEAT more times (default 10), and every run is compared with its
# expected output. A race between devices shows as a run that differs; each
# failing run is reported by fixture and run number.
#
# Here the tiles go to this machine's GPU and its CPU threads (XC_PAR=all:
# Metal on macOS, Vulkan on Linux). With XTC_WIN64_HOST, the fixtures are also
# built for win64 and run there with XC_PAR=gpus, which tiles across every GPU
# the host has (two on the Windows GPU host); residency is off there by
# default (#785). LOCAL=0 leaves out this machine's part. WIN_EXES=<dir>
# takes the win64 programs from there (<fixture>.exe, as a gate leg has
# already built them) instead of building them here.
#
#   [REPEAT=10] [LOCAL=0] [WIN_EXES=<dir>] [XTC_WIN64_HOST=<host>] bash tests/par/repeat-devices.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
REPEAT=${REPEAT:-10}
LOCAL=${LOCAL:-1}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0

# The workers a report names for a tiled block: "... tiles across A, B (n us)".
workers() { sed -n 's/^par: .* tiles across \(.*\) ([0-9]* us)$/\1/p' "$1" | awk -F', ' '{ if (NF > m) m = NF } END { print m + 0 }'; }

fixtures() {   # fixtures <target>: the running par fixtures for it
    for f in tests/fixtures/par_*.xc; do
        b=$(basename "$f" .xc)
        grep -qE "expect=sema-error|xtc-flags: skip|xtc-na:.*$1" "$f" && continue
        [ -f "tests/fixtures/$b.expected.out" ] || continue
        echo "$b"
    done
}

# This machine: the GPU and the CPU together.
if [ "$LOCAL" != 0 ]; then
TARGET=$( [ "$PLAT" = osx ] && echo arm64 || echo x86_64 )
split=""; nsplit=0
for b in $(fixtures $TARGET); do
    "$XC" -q -O2 -H . -o "$W/$b" "tests/fixtures/$b.xc" > "$W/$b.build" 2>&1 || { echo "FAIL repeat-devices: $b does not build"; fail=1; continue; }
    mkdir -p "$W/st.$b"
    XC_PAR=all XC_PAR_REPORT=1 XCC_SETTINGS_DIR="$W/st.$b" timeout 120 "$W/$b" > "$W/$b.r0" 2>&1
    [ "$(workers "$W/$b.r0")" -ge 2 ] && { split="$split $b"; nsplit=$((nsplit + 1)); }
done
[ $nsplit -gt 0 ] || { echo "FAIL repeat-devices: no fixture's blocks ran across two workers with XC_PAR=all"; fail=1; }
for b in $split; do
    for i in $(seq 1 "$REPEAT"); do
        XC_PAR=all XCC_SETTINGS_DIR="$W/st.$b" timeout 120 "$W/$b" > "$W/$b.out" 2> "$W/$b.err"
        rc=$?
        if [ $rc -ne 0 ] || ! grep -v '^par:' "$W/$b.out" | cmp -s - "tests/fixtures/$b.expected.out"; then
            echo "FAIL repeat-devices: $b, run $i of $REPEAT with XC_PAR=all (exit $rc):"
            grep -v '^par:' "$W/$b.out" | diff - "tests/fixtures/$b.expected.out" | head -4 | sed 's/^/    /'
            fail=1
        fi
    done
done
echo "repeat-devices: $nsplit fixtures across the GPU and the CPU, $REPEAT runs each:$split"
fi

# The Windows host: every GPU it has.
WH=${XTC_WIN64_HOST:-}
if [ -n "$WH" ]; then
    SSHO="-o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=10"
    WD="xc-repeat-$$-$RANDOM"
    ssh $SSHO "$WH" "New-Item -ItemType Directory $WD | Out-Null" || { echo "FAIL repeat-devices: no scratch dir on $WH"; exit 1; }
    built=""
    for b in $(fixtures win64); do
        if [ -n "${WIN_EXES:-}" ]; then
            [ -f "$WIN_EXES/$b.exe" ] || continue
            cp "$WIN_EXES/$b.exe" "$W/$b.exe"
        else
            "$XC" -q -A win64 -O2 -H . -o "$W/$b.exe" "tests/fixtures/$b.xc" > "$W/$b.wbuild" 2>&1 || { echo "FAIL repeat-devices: $b win64 build"; fail=1; continue; }
        fi
        scp $SSHO -q "$W/$b.exe" "$WH:$WD/$b.exe" || { echo "FAIL repeat-devices: copy $b to $WH"; fail=1; continue; }
        built="$built $b"
    done
    wsplit=""; nw=0
    for b in $built; do
        ssh $SSHO "$WH" "cd $WD; cmd /c 'set XC_PAR=gpus&& set XC_PAR_REPORT=1&& $b.exe 2>&1'" 2>/dev/null | tr -d '\r' > "$W/$b.w0"
        [ "$(workers "$W/$b.w0")" -ge 2 ] && { wsplit="$wsplit $b"; nw=$((nw + 1)); }
    done
    for b in $wsplit; do
        # Every run in one ssh, each run's output after a line of its own.
        ssh $SSHO "$WH" "cd $WD; \$env:XC_PAR='gpus'; for (\$i = 1; \$i -le $REPEAT; \$i++) { '=== ' + \$i; & .\\$b.exe 2>\$null; '=== rc ' + \$LASTEXITCODE }" 2>/dev/null | tr -d '\r' > "$W/$b.wall"
        for i in $(seq 1 "$REPEAT"); do
            awk -v i="$i" '$0 == "=== " i { on = 1; next } /^=== rc / { if (on) { print > "/dev/stderr"; exit } } on' "$W/$b.wall" > "$W/$b.wout" 2> "$W/$b.wrc"
            rc=$(sed 's/^=== rc //' "$W/$b.wrc")
            if [ "$rc" != 0 ] || ! cmp -s "$W/$b.wout" "tests/fixtures/$b.expected.out"; then
                echo "FAIL repeat-devices: $b, run $i of $REPEAT on $WH (exit ${rc:-none}):"
                diff "$W/$b.wout" "tests/fixtures/$b.expected.out" | head -4 | sed 's/^/    /'
                fail=1
            fi
        done
    done
    ssh $SSHO "$WH" "Remove-Item -Recurse -Force $WD" 2>/dev/null
    [ $nw -gt 0 ] || { echo "FAIL repeat-devices: no fixture's blocks ran across two workers on $WH"; fail=1; }
    echo "repeat-devices: $nw fixtures across the GPUs of $WH, $REPEAT runs each:$wsplit"
fi
[ $fail = 0 ] && echo "--- repeat-devices: ok ---"
exit $fail
