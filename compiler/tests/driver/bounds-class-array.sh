#!/bin/bash
# bounds-class-array.sh — -fbounds-check and pointers into a heap array of
# instances (#636).
#
# An element pointer has no header of its own (and carries a tag on arm64),
# so a checked build finds its array through the class-array arena: a cast
# of it back from a raw pointer is an object, a subscript of it inside the
# array works, and one past the array's end stops the program. Both
# compilers' builds, at -O0 and -O2.
#
#   bash tests/driver/bounds-class-array.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/t.xc" <<'XC'
#import "Stdio.xc"

u32 freed = 0;

class Cell : Object
    {
    u32 v;
    void dealloc(void) { freed = freed + (u32)1; }
    }

i32 main(i32 argc, u8** argv)
{
    Cell* cs = new Cell[5];
    for (u32 i = (u32)0; i < (u32)5; i = i + (u32)1)
        cs[i].v = i * (u32)10;
    Cell* keep = &cs[3];
    pointer raw = (pointer)keep;
    Cell* back = (Cell*)raw;
    cs = nil;
    Stdio.printf("%u %u %u %u\n", keep.v, keep[(u32)1].v, back.v, freed);
    // argc is 1: index 2 from element 3 is past the array's five.
    Stdio.printf("%u\n", keep[(u32)argc + (u32)1].v);
    return 0;
}
XC
fail=0
n=0
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    for o in -O0 -O2; do
        n=$((n + 1))
        "$XC" -q $o -fbounds-check -H . -o "$W/t$n" "$W/t.xc" 2> "$W/err" || { echo "FAIL $C $o: no build"; head -3 "$W/err"; fail=1; continue; }
        "$W/t$n" > "$W/out" 2>&1; rc=$?
        [ "$(head -1 "$W/out")" = "30 40 30 0" ] || { echo "FAIL $C $o in bounds: $(head -1 "$W/out")"; fail=1; }
        [ $rc = 134 ] || { echo "FAIL $C $o exit $rc, not 134"; fail=1; }
        grep -q 'out-of-bounds access' "$W/out" || { echo "FAIL $C $o no trap message"; head -4 "$W/out"; fail=1; }
    done
done
[ $n -gt 0 ] || { echo "FAIL bounds-class-array: no compiler"; exit 1; }
[ $fail = 0 ] && echo "--- bounds-class-array: ok ($n builds) ---"
exit $fail
