#!/bin/bash
# secret-par.sh — a par block that holds a secret runs on the CPU only, and
# naming a device for it is refused (#1605). tests/driver/secret-par/par.xc
# has two blocks: `mix` reads a secret array, `open` does not. It must build
# with one -Wpar-gpu warning, at `mix`, saying it holds a secret; on a
# machine with a GPU, run with XC_PAR=gpu, `open` must run on the GPU and
# `mix` must not; and both must print the right sum. device.xc, the same with
# :device(gpu) on `mix`, must fail with the error that names it.
#
#   bash tests/driver/secret-par.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
D=tests/driver/secret-par
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
FAIL() { echo "FAIL secret-par: $*"; fail=1; }
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    "$XC" -q -O2 -H . -o "$W/par" $D/par.xc 2>&1 | sed $'s/\x1b\\[[0-9;]*m//g' > "$W/out"; [ -x "$W/par" ] || { FAIL "$C: par.xc does not build"; head -3 "$W/out"; continue; }
    got=$(grep -c "par.xc:11:5: warning: this 'par' block runs on the CPU only, because it holds a secret" "$W/out")
    all=$(grep -c "runs on the CPU only" "$W/out")
    [ "$got" = 1 ] && [ "$all" = 1 ] || { FAIL "$C: want one CPU-only warning at mix, got $got (of $all)"; cat "$W/out"; }
    XCC_SETTINGS_DIR="$W/set" XC_PAR=gpu XC_PAR_REPORT=1 "$W/par" > "$W/rep" 2>&1
    out=$(grep -v "^par: " "$W/rep")
    [ "$out" = "sum 195840" ] || FAIL "$C: printed '$out'"
    if grep -q "on the GPU" "$W/rep"; then
        grep -q "^par: open: .* on the GPU" "$W/rep" || FAIL "$C: open did not run on the GPU"
        ! grep -q "^par: mix: .* on the GPU" "$W/rep" || FAIL "$C: mix ran on the GPU"
    fi
    if "$XC" -q -O2 -H . -o "$W/dev" $D/device.xc > "$W/raw" 2>&1; then
        FAIL "$C: device.xc built"
    else
        sed $'s/\x1b\\[[0-9;]*m//g' "$W/raw" > "$W/out"
        grep -q "device.xc:11:5: error: this 'par' block holds a secret, which is never copied to a device" "$W/out" \
            || { FAIL "$C: device.xc's error"; cat "$W/out"; }
    fi
done
[ $fail = 0 ] && echo "secret-par: ok"
exit $fail
