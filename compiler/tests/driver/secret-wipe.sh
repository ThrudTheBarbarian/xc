#!/bin/bash
# secret-wipe.sh — the wipes of `secret:` storage survive the optimiser on
# every back end (#1605). tests/fixtures/secret_wipe.xc leaves its secrets
# seven ways (falling off the end of a function, a return from inside a loop
# and the loop body's end, a parameter at each of two returns, a break and
# the loop body's end): at -O3 each back end's listing must keep all seven
# calls of Memory.wipe, with both compilers. The fixture's own output, run
# by the sweeps, checks that the bytes are zero.
#
#   bash tests/driver/secret-wipe.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
F=tests/fixtures/secret_wipe.xc
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
# arm9's libc comes from its sysroot (build.env), where a compiler has no
# default one.
A9SR=${XTC_ARM9_SYSROOT:-$(sed -n 's/^XTC_ARM9_SYSROOT=//p' ../build.env 2>/dev/null | tr -d "\"'")}
fail=0
FAIL() { echo "FAIL secret-wipe: $*"; fail=1; }
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    for t in arm64 x86_64 win64 arm9 m68k wasm32 xt6502; do
        out="$W/$C.$t.s"
        sys=(); [ $t = arm9 ] && [ -n "$A9SR" ] && sys=(-L "$A9SR")
        "$XC" -q -O3 -A $t -H . ${sys[@]+"${sys[@]}"} -S -o "$out" $F > "$W/b" 2>&1 || { FAIL "$C $t: does not build"; head -3 "$W/b"; continue; }
        # bl (arm64, arm9), call (x86-64, win64, wasm32), jsr (m68k), JSR (xt6502).
        # On xt6502 a call into another code bank loads the target's address
        # for the trampoline instead: `LDA #<_Memory$wipe`, once per call.
        n=$(grep -ciE '^[[:space:]]*((bl|call|jsr)[[:space:]]+[_$]*Memory\$wipe|LDA #<_Memory\$wipe)[[:space:]]*$' "$out")
        [ "$n" = 7 ] || FAIL "$C $t: $n calls of Memory.wipe at -O3, not 7"
    done
done
[ $fail = 0 ] && echo "--- secret-wipe: pass ---" || echo "--- secret-wipe: FAIL ---"
exit $fail
