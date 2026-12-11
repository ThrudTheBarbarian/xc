#!/bin/bash
# select-mask.sh — a select on a masked bit is one bit test (2026-10-25,
# perlin's grad()). `(h & 7) < 4` is `(h & 4) == 0` and `(h & 7) & 1` is
# `h & 1`, so `h & 7` is dead; on x86-64 a select whose condition is
# `(x & m) == 0` or `!= 0` is `test x, m` and a branch or cmov, the And not
# emitted, and a compare read by two selects is fused into both. Before:
# `and; cmp 4; setb` and a `test` per select, and `mov; and; test` for each
# bit; C perlin 30.2 -> 25.8 G instructions, 107 -> 101 ms on one thread.
# float_select_homes.xc's grad() has no `and` and tests bits 4, 1 and 2;
# select_sink.xc's true values are made after the branch;
# the three fixtures give their answers on Linux x86-64
# (here, or on XC_LINUX_HOST); the two compilers print the same code.
#
#   bash tests/driver/select-mask.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
REF=bin/$PLAT/xcc; XC=${XC:-bin/$PLAT/xcc-xc}
fail=0
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
for f in float_select_homes select_mask select_sink; do
    for c in "$REF" "$XC"; do
        [ -x "$c" ] || continue
        "$c" -q --par-style=cpu -A x86_64 -O2 -H . -S -o "$W/$f.$(basename "$c").s" tests/fixtures/$f.xc \
            || { echo "FAIL $c: no assembly for $f"; fail=1; }
    done
    if [ -s "$W/$f.xcc.s" ] && [ -s "$W/$f.xcc-xc.s" ] && ! cmp -s "$W/$f.xcc.s" "$W/$f.xcc-xc.s"; then
        echo "FAIL: the two compilers' code for $f differs"; fail=1
    fi
done
S="$W/float_select_homes.$(basename "$XC").s"
# grad() is inlined into main twice: no `and r, 7` is left, and each of
# bits 4, 1 and 2 is tested in place at both copies.
if grep -qE '^[[:space:]]*and[[:space:]]+[a-z0-9]+, 7$' "$S"; then
    echo "FAIL: grad still masks its hash with 7:"; grep -E '^[[:space:]]*and[[:space:]]+[a-z0-9]+, 7$' "$S"; fail=1
fi
for m in 4 1 2; do
    n=$(grep -cE "^[[:space:]]*test[[:space:]]+[a-z0-9]+, $m\$" "$S")
    [ "$n" -ge 2 ] || { echo "FAIL: 'test reg, $m' $n times, want 2 or more"; fail=1; }
done
# Two selects on one condition share the branch: one `test r, 4` and its
# jump, then each path writes the pair once, the first jumping to the join
# (2026-10-25: perlin 97.0 -> 94.8 ms; #24: no pair written twice).
pairs=$(awk '{ gsub(/^[ \t]+/, ""); l[NR] = $0 }
    END { for (i = 1; i + 8 <= NR; i++)
            if (l[i] ~ /^test\t[a-z0-9]+, 4$/ && l[i+1] ~ /^j[a-z]+\t\.L_fsel_[0-9]+$/ &&
                l[i+2] ~ /^v?movaps\t/ && l[i+3] ~ /^v?movaps\t/ && l[i+4] ~ /^jmp\t\.L_fsel_[0-9]+_j$/ &&
                l[i+5] ~ /^\.L_fsel_[0-9]+:$/ && l[i+6] ~ /^v?movaps\t/ && l[i+7] ~ /^v?movaps\t/ &&
                l[i+8] ~ /^\.L_fsel_[0-9]+_j:$/) n++
          print n + 0 }' "$S")
[ "$pairs" -ge 1 ] || { echo "FAIL: no two selects share a branch in float_select_homes"; fail=1; }
# A true value used only by its select is computed after the branch (the
# arithmetic between the jump and the label: perlin 94.9 -> 87.4 ms).
sunk=$(grep -A2 -E '^[[:space:]]*j[a-z]+[[:space:]]+\.L_fsel' "$W/select_sink.$(basename "$XC").s" \
       | grep -cE '^[[:space:]]*(sub|add|mul|div)s[sd][[:space:]]')
[ "$sunk" -ge 4 ] || { echo "FAIL: $sunk true values computed after a select's branch in select_sink, want 4 or more"; fail=1; }
H=${XC_LINUX_HOST:-}
native=$( [ "$(uname -s)-$(uname -m)" = Linux-x86_64 ] && echo 1 || echo 0 )
if [ -n "$H" ] || [ $native = 1 ]; then
    [ $native = 1 ] && H=$(uname -n)
    for f in select_mask float_select_homes select_sink; do
        "$XC" -q --par-style=cpu -A x86_64 -O2 -H . -o "$W/$f" tests/fixtures/$f.xc || { echo "FAIL: no x86-64 $f"; fail=1; continue; }
        got=
        if [ $native = 1 ]; then
            got=$("$W/$f")
        else
            # A private directory on the host (a binary run from /tmp itself
            # loads whatever libRuntime another run left there).
            RD=$(ssh "$H" 'mktemp -d /tmp/xc-selmask.XXXXXX') &&
            scp -q "$W/$f" "$H:$RD/p" &&
                got=$(ssh "$H" "$RD/p; rm -rf $RD")
        fi
        [ "$got" = "$(cat tests/fixtures/$f.expected.out)" ] || { echo "FAIL: $f on $H printed '$got'"; fail=1; }
    done
fi
[ $fail = 0 ] && echo "select-mask: ok"
exit $fail
