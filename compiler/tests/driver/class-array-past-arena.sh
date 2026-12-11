#!/bin/bash
# class-array-past-arena.sh — an array of instances larger than the class-array
# arena (#636). The arena is lowered to 1 MB (XC_CLASS_ARENA_LIMIT), so the gate
# need not allocate gigabytes. Such an array is an ordinary block: it is made,
# used and freed as on any target, and an array that fits keeps working;
# only `&big[i]` on the big one is refused, at run time, with a message (status
# 134). Native host, both compilers.
#
#   bash tests/driver/class-array-past-arena.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
cat > "$W/ok.xc" <<'XC'
#import "Stdio.xc"
u32 freed = 0;
class Cell : Object
    {
    u32 v;
    u32 pad[3];
    void dealloc(void) { freed = freed + (u32)1; }
    }
i32 main(void)
    {
    // 200000 elements of at least 16 bytes: past a 1 MB arena.
    Cell* big = new Cell[200000];
    for (u32 i = (u32)0; i < (u32)200000; i = i + (u32)1)
        big[i].v = i;
    u64 s = (u64)0;
    for (u32 i = (u32)0; i < (u32)200000; i = i + (u32)1)
        s = s + (u64)big[i].v;
    big = nil;
    Stdio.printf("big: sum %lu, freed %u\n", s, freed);
    // A small one still lives in the arena: a pointer to its element holds it.
    Cell* small = new Cell[4];
    small[2].v = (u32)7;
    Cell* keep = &small[2];
    small = nil;
    Stdio.printf("small: freed %u, keep.v %u\n", freed, keep.v);
    keep = nil;
    Stdio.printf("small dropped: freed %u\n", freed);
    return 0;
    }
XC
cat > "$W/refused.xc" <<'XC'
#import "Stdio.xc"
class Cell : Object { u32 v; u32 pad[3]; }
i32 main(void)
    {
    Cell* big = new Cell[200000];
    big[5].v = (u32)5;
    Cell* p = &big[5];
    Stdio.printf("not reached %u\n", p.v);
    return 0;
    }
XC
want_ok=$(printf 'big: sum 19999900000, freed 200000\nsmall: freed 200000, keep.v 7\nsmall dropped: freed 200004\n')
fail=0; n=0
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    n=$((n + 1))
    "$XC" -q -O2 -H . -o "$W/ok.$C" "$W/ok.xc" > "$W/b.$C" 2>&1 || { echo "FAIL $C: ok.xc does not build"; head -3 "$W/b.$C"; fail=1; continue; }
    "$XC" -q -O2 -H . -o "$W/ref.$C" "$W/refused.xc" > "$W/c.$C" 2>&1 || { echo "FAIL $C: refused.xc does not build"; head -3 "$W/c.$C"; fail=1; continue; }
    got=$(XC_CLASS_ARENA_LIMIT=1048576 "$W/ok.$C" 2>&1)
    [ "$got" = "$want_ok" ] || { echo "FAIL $C: past the arena: '$got'"; fail=1; }
    XC_CLASS_ARENA_LIMIT=1048576 "$W/ref.$C" > "$W/r.$C" 2>&1; rc=$?
    [ $rc = 134 ] || { echo "FAIL $C: &big[5] exited $rc, not 134"; fail=1; }
    grep -q 'larger than the class-array arena' "$W/r.$C" || { echo "FAIL $C: no message for &big[5]"; head -3 "$W/r.$C"; fail=1; }
    grep -q 'not reached' "$W/r.$C" && { echo "FAIL $C: &big[5] was not refused"; fail=1; }
done
[ $n -gt 0 ] || { echo "FAIL class-array-past-arena: no compiler"; exit 1; }
[ $fail = 0 ] && echo "--- class-array-past-arena: ok ($n compilers) ---"
exit $fail
