#!/bin/bash
# par-noform.sh — a par block with no GPU form still runs in parallel on the
# CPU when its arrays are apart (#1875). tests/driver/par-noform/apart.xc has
# `apart`, which has no GPU form on arm64 macOS (it uses double, which Apple
# GPUs lack) nor in a static x86-64 program (which loads no GPU), with two
# arrays, one written; and `shift`, whose arrays are one buffer offset by an
# element. Built for the host (arm64 macOS as it is, x86-64 Linux with
# -static) and run with XC_PAR_REPORT=1: `apart` must report its items on the
# CPU, `shift` must still run serially, and the sum must be right. Elsewhere,
# skipped.
#
#   bash tests/driver/par-noform.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
F=tests/driver/par-noform/apart.xc
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
case "$(uname -s)/$(uname -m)" in
    Darwin/arm64) flags=() ;;
    Linux/x86_64) flags=(-static) ;;
    *) echo "par-noform: not arm64 macOS or x86-64 Linux, skipped"; exit 0 ;;
esac
fail=0
FAIL() { echo "FAIL par-noform: $*"; fail=1; }
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    "$XC" -q -O2 ${flags[@]+"${flags[@]}"} -H . -o "$W/ap" $F > "$W/b" 2>&1 || { FAIL "$C: does not build"; head -3 "$W/b"; continue; }
    XCC_SETTINGS_DIR="$W/set" XC_PAR_REPORT=1 "$W/ap" > "$W/out" 2>&1
    grep -q "^par: apart: 4096 items on the CPU" "$W/out" || { FAIL "$C: apart did not run in parallel on the CPU"; grep "apart" "$W/out"; }
    grep -q "^par: shift: two of its arrays overlap and one is written, so it runs serially" "$W/out" \
        || { FAIL "$C: shift did not run serially"; grep "shift" "$W/out"; }
    s=$(grep -v "^par: " "$W/out")
    [ "$s" = 25163776 ] || FAIL "$C: printed '$s'"
done
[ $fail = 0 ] && echo "par-noform: ok"
exit $fail
