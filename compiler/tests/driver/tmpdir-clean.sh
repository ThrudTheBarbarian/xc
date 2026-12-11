#!/bin/bash
# tmpdir-clean.sh — a compile leaves nothing behind in $TMPDIR: each case runs
# with a private, empty $TMPDIR, and any entry left there afterwards is a leak.
# The cases: a good compile, one that fails in the front end, -S, -c,
# --emit-lib and --emit-iface, and the split build's two steps (an interface
# and an object made against a directory of interfaces, -L), for each driver
# given (default: the shipped compiler, bin/<plat>/xcc-xc).
#
#   bash tests/driver/tmpdir-clean.sh [driver ...]     (or XC=<driver>)
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
[ $# -gt 0 ] || set -- "${XC:-$ROOT/bin/$XC_PLAT/xcc-xc}"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/tmpdir-clean.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/good.xc" <<'XC'
#import "Stdio.xc"
i32 twice(i32 x) { return x * 2; }
i32 main(void) { Stdio.printf("%d\n", twice(21)); return 0; }
XC
cat > "$WORK/lib.xc" <<'XC'
i32 twice(i32 x) { return x * 2; }
XC
cat > "$WORK/bad.xc" <<'XC'
i32 main(void) { return undefined_name; }
XC
fail=0
for XCC in "$@"; do
    name=$(basename "$XCC")
    run() {   # run <case> <args...>: in a fresh $TMPDIR, then count what is left
        local c=$1; shift
        local T="$WORK/tmp.$name.$c"; mkdir -p "$T"
        local O="$WORK/out.$name.$c"; mkdir -p "$O"
        ( cd "$O" && TMPDIR="$T" "$XCC" -q -H "$ROOT" "$@" > "$O/log" 2>&1 )
        local left; left=$(ls -A "$T" | wc -l | tr -d ' ')
        if [ "$left" = 0 ]; then echo "ok   $name $c"
        else echo "FAIL $name $c: $left left in \$TMPDIR: $(ls -A "$T" | head -5 | tr '\n' ' ')"; fail=1; fi
    }
    run good   "$WORK/good.xc" -o "$WORK/out.$name.good.bin"
    run bad    "$WORK/bad.xc"  -o "$WORK/out.$name.bad.bin"
    run S      -S "$WORK/good.xc" -o "$WORK/out.$name.S.s"
    run c      -c "$WORK/lib.xc" -o "$WORK/out.$name.c.o"
    run lib    --emit-lib "$WORK/lib.xc" -o "$WORK/out.$name.lib.dylib"
    run iface  --emit-iface "$WORK/lib.xc" -o "$WORK/out.$name.iface"
    run badif  --emit-iface "$WORK/bad.xc" -o "$WORK/out.$name.badif.iface"
    # The split build's shapes (selfhost/tools/split-build.sh).
    mkdir -p "$WORK/if.$name"
    run splitif --par-style=cpu -L "$WORK/if.$name" --emit-iface -o "$WORK/if.$name/lib.xtc.iface" "$WORK/lib.xc"
    run splitc  -O2 --par-style=cpu -L "$WORK/if.$name" -c -o "$WORK/out.$name.split.o" "$WORK/lib.xc"
done
exit $fail
