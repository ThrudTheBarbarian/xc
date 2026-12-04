#!/bin/bash
# bounds-auto.sh — under -fbounds-check (full or light), --par-style=auto keeps
# a loop that checks its subscripts a loop. A failed check stops the loop on
# its own iteration, with every one before it done, which threads cannot
# promise; and lifting would hide where an interior pointer came from, which
# the light checks need. 1.0.4 lifted such a loop: under =light the sum
# through `q = a + k` read past the array and exited 0.
#
# The loop must stop at index 10 with the checked build's report (status
# 134), in both compilers and both modes, and -Wpar-auto must say why it
# stayed a loop. Without -fbounds-check the same loop still becomes a block.
#
#   bash tests/driver/bounds-auto.sh
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
cat > "$W/t.xc" <<'XC'
#import "Stdio.xc"
u32 sumFrom(u32* a, u32 k, u32 n)
{
    u32* q = a + k;
    u32 s = (u32)0;
    for (u32 i = (u32)0; i < n; i++)
        s = s + q[i];
    return s;
}
i32 main(i32 argc, u8** argv)
{
    u32* a = new u32[10];
    for (u32 i = (u32)0; i < (u32)10; i++) : serial
        a[i] = i;
    Stdio.printf("before\n");
    Stdio.printf("sum %u\n", sumFrom(a, (u32)4, (u32)argc + (u32)5));
    Stdio.printf("after\n");
    return 0;
}
XC
for XC in ${XC:-bin/$PLAT/xcc-xc bin/$PLAT/xcc}; do
    [ -x "$XC" ] || continue
    for m in -fbounds-check=light -fbounds-check; do
        "$XC" -q -O2 $m -Wpar-auto -H . -o "$W/t" "$W/t.xc" > "$W/o" 2>&1 || { echo "FAIL $XC $m: build"; head -3 "$W/o"; fail=1; continue; }
        if grep -q "became a 'par' block" "$W/o"; then
            echo "FAIL $XC $m: the checked loop became a block"; fail=1
        fi
        grep -q 'checks its subscripts (a -fbounds-check build), and a failed check must stop the loop on its own iteration' "$W/o" ||
            { echo "FAIL $XC $m: -Wpar-auto does not say why the loop stayed a loop"; sed 's/^/    /' "$W/o" | head -4; fail=1; }
        "$W/t" x > "$W/r" 2>&1; rc=$?
        if [ $rc != 134 ] || ! grep -q 'index 10, but the' "$W/r"; then
            echo "FAIL $XC $m: status $rc, wanted the trap at index 10"; head -4 "$W/r"; fail=1
        elif [ "$(head -1 "$W/r")" != before ] || grep -q '^after' "$W/r"; then
            echo "FAIL $XC $m: the trap did not stop the program where the loop failed"; head -3 "$W/r"; fail=1
        fi
        # In bounds: the loop's sum.
        got=$("$W/t" 2>&1)
        [ "$got" = "$(printf 'before\nsum 39\nafter')" ] || { echo "FAIL $XC $m: in-bounds run gives '$got'"; fail=1; }
    done
    # Unchecked, the loop is still a block.
    "$XC" -q -O2 -Wpar-auto -H . -o "$W/u" "$W/t.xc" > "$W/o" 2>&1 || { echo "FAIL $XC: unchecked build"; fail=1; continue; }
    grep -q "became a 'par' block" "$W/o" || { echo "FAIL $XC: the unchecked loop did not become a block"; fail=1; }
done
[ $fail = 0 ] && echo "--- bounds-auto: pass ---"
exit $fail
