#!/bin/bash
# auto-opaque.sh — --par-style=auto leaves serial a loop that calls into
# another image, whose body it cannot see: the call may write the object
# every item passes it. tests/par/auto-opaque/PenLib.xc is built with
# --emit-lib, and use.xc imports it (#import <PenLib>) and loops over calls
# into it: through a visible helper one level down (V1, V2), a static method
# (V3), a method (V4) and a free function (V5). -Wpar-auto must say each runs
# serially, with no par form on the CPU or a GPU, and the shared count must
# come out exact on every run under XC_PAR=cpu.
#
#   bash tests/par/auto-opaque.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
EXT=$( [ "$PLAT" = osx ] && echo dylib || echo so )
D=tests/par/auto-opaque
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    L="$W/lib-$C"; mkdir -p "$L"
    "$XC" -q -H . -O2 --emit-lib -o "$L/libPenLib.$EXT" "$D/PenLib.xc" > "$W/b" 2>&1 \
        || { echo "FAIL auto-opaque ($C): the library does not build: $(head -c 200 "$W/b")"; fail=1; continue; }
    "$XC" -H . -O2 -Wpar-auto -L "$L" -o "$W/use-$C" "$D/use.xc" > "$W/w-$C" 2>&1 \
        || { echo "FAIL auto-opaque ($C): the program does not build: $(head -c 200 "$W/w-$C")"; fail=1; continue; }
    for v in 1 2 3 4 5; do
        ln=$(grep -n "// V$v\$" "$D/use.xc" | cut -d: -f1)
        grep -q "use.xc:$ln:[0-9]*:.*runs serially, not as a 'par' block (--par-style): no par form can run it, on the CPU or a GPU, since" "$W/w-$C" \
            || { echo "FAIL auto-opaque ($C): V$v (line $ln) is not kept serial:"; grep "use.xc:$ln:" "$W/w-$C" | sed 's/^.*warning: /    /'; fail=1; }
        ! grep -q "use.xc:$ln:[0-9]*:.*runs on the CPU only" "$W/w-$C" \
            || { echo "FAIL auto-opaque ($C): V$v (line $ln) became a CPU block"; fail=1; }
    done
    for r in $(seq 1 20); do
        got=$(DYLD_LIBRARY_PATH="$L" LD_LIBRARY_PATH="$L" XC_PAR=cpu "$W/use-$C" 2>&1)
        [ "$got" = "bad=0 of 10" ] || { echo "FAIL auto-opaque ($C): run $r printed '$got'"; fail=1; break; }
    done
done
[ $fail = 0 ] && echo "--- auto-opaque: pass ---" || echo "--- auto-opaque: FAIL ---"
exit $fail
