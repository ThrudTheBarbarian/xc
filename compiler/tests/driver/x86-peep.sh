#!/bin/bash
# x86-peep.sh — three x86-64 peepholes over finished text (2026-10-25, C
# perlin 101.2 -> 97.0 ms on one thread of a Zen 5):
#   a float conversion reads and writes the value's own xmm home, not a copy
#     through xmm0;
#   (an AVX `movss d, [m]` then `addss`/`mulss d, b` stays two instructions:
#     merged as `vaddss d, b, [m]` it reversed the NaN operand order, #767);
#   `mov a, b; add a, c|k` is `lea a, [b+c|k]` when no instruction reads the
#     add's flags first, and a `mov r, r` straight after a 32-bit write of r
#     is dropped;
#   a loop-carried integer is copied from GPR home to GPR home on the back
#     edge, not through eax;
#   a signed 32-bit index known non-negative (a mask, plus a constant) is its
#     own 64-bit register, with no movsxd (C indices are all signed).
# perlin's avx2 block has none of the float shapes and the whole program none
# of the integer ones, the two compilers print the same code, and lea_peep.xc (its edge cases) gives its answer on Linux
# x86-64 (here, or on XC_LINUX_HOST).
#
#   bash tests/driver/x86-peep.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
SRC=tests/fixtures/par_perlin.xc
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
REF=bin/$PLAT/xcc; XC=${XC:-bin/$PLAT/xcc-xc}
fail=0
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
if [ -f "$SRC" ]; then
    for c in "$REF" "$XC"; do
        [ -x "$c" ] || continue
        "$c" -q --par-style=cpu -A x86_64 -O2 -H . -S -o "$W/$(basename "$c").s" "$SRC" || { echo "FAIL $c: no assembly"; fail=1; }
    done
    if [ -s "$W/xcc.s" ] && [ -s "$W/xcc-xc.s" ] && ! cmp -s "$W/xcc.s" "$W/xcc-xc.s"; then
        echo "FAIL: the two compilers' code differs"; fail=1
    fi
    S="$W/$(basename "$XC").s"
    # A generated class's name carries its unit's tag (#1795): read with it left out.
    sed -E 's/(BlkImpl|ParImpl)\$u[0-9a-f]{12}\$/\1$/g' "$S" | awk '$0 == "ParImpl$0$run$avx2:" {p=1; next} p && /^[A-Za-z_][A-Za-z0-9_$]*:$/ {p=0} p' > "$W/body.s"
    [ -s "$W/body.s" ] || { echo "FAIL: perlin's block has no avx2 clone"; fail=1; }
    # (A scalar load then `addss`/`mulss d, b` is no longer merged into
    # `vaddss d, b, [m]`: the three-operand form takes memory only as its
    # second source, so the merge computed b + m, and with two NaNs that
    # gives b's where the loop's m + b gives m's (#767). perlin measured
    # the same or faster without it, so nothing is asserted about it here.)
    bad=$(awk '
        { gsub(/^[ \t]+/, ""); l[NR] = $0 }
        END {
            for (i = 1; i + 2 <= NR; i++) {
                if (l[i] !~ /^mov\t(e[a-z]+|r[0-9]+d), (e[a-z]+|r[0-9]+d)$/) continue
                split(l[i], a, /[\t ,]+/)
                # foldable: add of a register, or add/sub of a nonzero constant
                if (a[2] == a[3]) continue
                if (l[i+1] !~ "^add\t" a[2] ", (e[a-z]+|r[0-9]+d)$" && l[i+1] !~ "^(add|sub)\t" a[2] ", -?[1-9][0-9]*$") continue
                if (l[i+2] ~ /^(cmp|test|add|sub|and|or|xor|imul)\t/) n++
            }
            print n + 0 }' "$S")
    [ "$bad" = 0 ] || { echo "FAIL: $bad mov/add pairs before a flag-setting instruction"; fail=1; }
    bad=$(awk '
        { gsub(/^[ \t]+/, ""); line = $0 }
        line ~ /^mov\t(e[a-z]+|r[0-9]+d), (e[a-z]+|r[0-9]+d)$/ {
            split(line, a, /[\t ,]+/)
            if (a[2] == a[3] && prev ~ "^(mov|add|sub|and|or|xor|lea|imul)\t" a[2] ", ") n++ }
        { prev = line }
        END { print n + 0 }' "$S")
    [ "$bad" = 0 ] || { echo "FAIL: $bad zero-extending mov r, r after a 32-bit write"; fail=1; }
    # A loop-carried integer is copied home to home on the back edge, not
    # through eax (2026-10-25).
    bad=$(awk '{ gsub(/^[ \t]+/, ""); l[NR] = $0 }
        END { for (i = 1; i + 2 <= NR; i++)
                if (l[i] ~ /^mov\t(eax|rax), (e[a-z]+|r[0-9]+d?|r[a-z]+)$/ && l[i] !~ /, (eax|rax)$/ &&
                    l[i+1] ~ /^mov\t(e[a-z]+|r[0-9]+d?|r[a-z]+), (eax|rax)$/ && l[i+2] ~ /^jmp\t/) {
                    split(l[i], a, /[\t ,]+/); split(l[i+1], b, /[\t ,]+/)
                    if (a[3] != b[2]) n++
                }
              print n + 0 }' "$S")
    [ "$bad" = 0 ] || { echo "FAIL: $bad back-edge copies through eax"; fail=1; }
    # Two selects on one condition write their pair once on each path (#24):
    # no pair of moves before the branch that the same two destinations
    # take again after it.
    bad=$(awk '{ gsub(/^[ \t]+/, ""); l[NR] = $0 }
        END { for (i = 1; i + 5 <= NR; i++)
                if (l[i] ~ /^v?movaps\t/ && l[i+1] ~ /^v?movaps\t/ && l[i+2] ~ /^test\t/ && l[i+3] ~ /^j[a-z]+\t\.L_fsel_/ &&
                    l[i+4] ~ /^v?movaps\t/ && l[i+5] ~ /^v?movaps\t/) {
                    split(l[i], a, /[\t ,]+/); split(l[i+1], b, /[\t ,]+/); split(l[i+4], c, /[\t ,]+/); split(l[i+5], d, /[\t ,]+/)
                    if (a[2] == c[2] && b[2] == d[2]) n++
                }
              print n + 0 }' "$S")
    [ "$bad" = 0 ] || { echo "FAIL: $bad select pairs write their destinations twice"; fail=1; }
    grep -qE '^[[:space:]]*vcvttss2si[[:space:]]+rax, xmm([1-9]|1[0-5])$' "$W/body.s" \
        || { echo "FAIL: no float conversion reads its own register"; fail=1; }
else
    echo "x86-peep: no benchmark/par/perlin.xc, the code shapes skipped"
fi
# A ternary arm that is a cast of a loaded value reaches the join home to home
# too (#1292): ternary_cast_join.xc has no `mov eax, X; mov Y, eax; jmp`.
"$XC" -q --par-style=cpu -A x86_64 -O2 -H . -S -o "$W/tj.s" tests/fixtures/ternary_cast_join.xc || { echo "FAIL: no assembly for ternary_cast_join"; fail=1; }
bad=$(awk '{ gsub(/^[ \t]+/, ""); l[NR] = $0 }
    END { for (i = 1; i + 2 <= NR; i++)
            if (l[i] ~ /^mov\t(eax|rax), (e[a-z]+|r[0-9]+d?|r[a-z]+)$/ && l[i] !~ /, (eax|rax)$/ &&
                l[i+1] ~ /^mov\t(e[a-z]+|r[0-9]+d?|r[a-z]+), (eax|rax)$/ && l[i+2] ~ /^jmp\t/) {
                split(l[i], a, /[\t ,]+/); split(l[i+1], b, /[\t ,]+/)
                if (a[3] != b[2]) n++
            }
          print n + 0 }' "$W/tj.s")
[ "$bad" = 0 ] || { echo "FAIL: $bad join copies through eax in ternary_cast_join"; fail=1; }
# A signed index known non-negative (`t[h & 255]`, `t[(h & 255) + 1]`) is
# its own 64-bit register: index_nonneg.xc's main (lookups inlined) had 7
# movsxd and has 4, the top-bit mask and the negative index among them.
"$XC" -q --par-style=cpu -A x86_64 -O2 -H . -S -o "$W/in.s" tests/fixtures/index_nonneg.xc || { echo "FAIL: no assembly for index_nonneg"; fail=1; }
n=$(awk '$0 == "main:" {p=1; next} p && /^[A-Za-z_][A-Za-z0-9_$]*:$/ {p=0} p' "$W/in.s" | grep -c movsxd)
[ "$n" -le 4 ] || { echo "FAIL: index_nonneg's main sign-extends $n indices, want 4 or fewer"; fail=1; }
H=${XC_LINUX_HOST:-}
native=$( [ "$(uname -s)-$(uname -m)" = Linux-x86_64 ] && echo 1 || echo 0 )
if [ -n "$H" ] || [ $native = 1 ]; then
    "$XC" -q --par-style=cpu -A x86_64 -O2 -H . -o "$W/lp" tests/fixtures/lea_peep.xc || { echo "FAIL: no x86-64 lea_peep"; fail=1; }
    got=
    if [ -f "$W/lp" ] && [ $native = 1 ]; then
        got=$("$W/lp"); H=$(uname -n)
    elif [ -f "$W/lp" ]; then
        RD=$(ssh "$H" 'mktemp -d /tmp/xc-peep.XXXXXX') && scp -q "$W/lp" "$H:$RD/p" && got=$(ssh "$H" "$RD/p; rm -rf $RD")
    fi
    [ "$got" = "$(cat tests/fixtures/lea_peep.expected.out)" ] || { echo "FAIL: lea_peep on $H printed '$got'"; fail=1; }
    "$XC" -q --par-style=cpu -A x86_64 -O2 -H . -o "$W/ix" tests/fixtures/index_nonneg.xc || { echo "FAIL: no x86-64 index_nonneg"; fail=1; }
    got=
    if [ -f "$W/ix" ] && [ $native = 1 ]; then
        got=$("$W/ix")
    elif [ -f "$W/ix" ]; then
        RD=$(ssh "$H" 'mktemp -d /tmp/xc-peep.XXXXXX') && scp -q "$W/ix" "$H:$RD/p" && got=$(ssh "$H" "$RD/p; rm -rf $RD")
    fi
    [ "$got" = "$(cat tests/fixtures/index_nonneg.expected.out)" ] || { echo "FAIL: index_nonneg on $H printed '$got'"; fail=1; }
fi
[ $fail = 0 ] && echo "x86-peep: ok"
exit $fail
