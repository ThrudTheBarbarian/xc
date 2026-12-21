#!/bin/bash
# fuse-inline.sh — par blocks next to each other only once small methods and
# functions are inlined, run as one block (#147). tests/fixtures/
# par_fuse_inline.xc: a Vec chain (`a.mul(2.0).add(b)`), two array functions,
# and a pair that stays apart (a neighbour read); -Wpar-auto says which
# (fuse-inline.expected), and the program prints the same fused and with
# -fno-par-fuse, on the CPU and on the GPU. par_fuse_inline_overlap.xc: the
# check before such a pair, whose second block's range is read from an object
# the first may write. Over another array, one block runs; over the array the
# first block writes, the two run as written; the output is the same.
# XC_PAR_FUSE_INLINE=0 at compile time leaves such pairs apart. Where xcc can
# prove the arrays apart (par_fuse_prove.xc) there is no check at all; where it
# cannot (par_fuse_unproven.xc) the check stays (#731).
#
#   bash tests/par/fuse-inline.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=bin/$PLAT/xcc-xc
[ -x "$XC" ] || { echo "SKIP fuse-inline: $XC not built"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0

F=tests/fixtures/par_fuse_inline.xc
want=$(cat "${F%.xc}.expected.out")
"$XC" -q -O2 -H . -Wpar-auto -o "$W/f" "$F" > "$W/w" 2>&1 || { echo "FAIL fuse-inline: no build: $(head -c 300 "$W/w")"; exit 1; }
grep -E "run as one block|run apart" "$W/w" | sed 's/.*warning:[^ ]* //' > "$W/r"
diff "$W/r" tests/par/fuse-inline.expected > "$W/d" || { echo "FAIL fuse-inline: -Wpar-auto says otherwise:"; cat "$W/d"; fail=1; }
"$XC" -q -O2 -H . -fno-par-fuse -Wpar-auto -o "$W/n" "$F" > "$W/nw" 2>&1 || { echo "FAIL fuse-inline: no -fno-par-fuse build"; exit 1; }
grep -q "run as one block" "$W/nw" && { echo "FAIL fuse-inline: -fno-par-fuse fused blocks"; fail=1; }
# XC_PAR_FUSE_INLINE=0 leaves these pairs apart and keeps the rest: the same
# code as -fno-par-fuse here, where no blocks are side by side. A par block's
# name carries the par settings (#1795), which differ, so the names' tags are
# left out of the comparison, in the code and in the data (a run of .byte
# lines is read as the text it spells first).
untag() {
    perl -ne 'if (/^\s*\.byte\s+((?:0x[0-9a-fA-F]+|\d+)(?:\s*,\s*(?:0x[0-9a-fA-F]+|\d+))*)\s*$/) {
                  $b .= join "", map { chr(/^0x/i ? hex $_ : $_) } split /\s*,\s*/, $1; next }
              if (length $b) { print ".bytes $b\n"; $b = "" } print;
              END { print ".bytes $b\n" if length $b }' "$1" | sed -E 's/u[0-9a-f]{12}\$/T$/g'
}
XC_PAR_FUSE_INLINE=0 "$XC" -q -O2 -H . -S -o "$W/e.s" "$F" > /dev/null 2>&1 \
    && "$XC" -q -O2 -H . -fno-par-fuse -S -o "$W/n.s" "$F" > /dev/null 2>&1 \
    && cmp -s <(untag "$W/e.s") <(untag "$W/n.s") || { echo "FAIL fuse-inline: XC_PAR_FUSE_INLINE=0 did not leave the pairs apart"; fail=1; }
for m in cpu gpu; do
    for b in f n; do
        got=$( (cd "$W" && XC_PAR=$m "./$b") 2>/dev/null)
        [ "$got" = "$want" ] || { echo "FAIL fuse-inline ($b, $m): '$(echo "$got" | head -3)'"; fail=1; }
    done
done
# The fused blocks are the ones that ran.
ran=$( (cd "$W" && XC_PAR=cpu XC_PAR_REPORT=1 ./f) 2>&1 | grep -oE "par: [^:]+:[0-9]+(\+[^:]+:[0-9]+)*:" | sort -u | tr '\n' ' ')
for nm in "par_fuse_inline.xc:12+par_fuse_inline.xc:13:" "par_fuse_inline.xc:15+par_fuse_inline.xc:16:"; do
    case "$ran" in *"$nm"*) ;; *) echo "FAIL fuse-inline: no block '$nm' ran ($ran)"; fail=1 ;; esac
done
# The pair inside a loop of the program's runs fused each time round too.
k=$( (cd "$W" && XC_PAR=cpu XC_PAR_REPORT=1 ./f) 2>&1 | grep -c "par: par_fuse_inline.xc:15+par_fuse_inline.xc:16#2:")
[ "$k" = 3 ] || { echo "FAIL fuse-inline: the pair in a loop did not run fused each time ($k runs)"; fail=1; }

F=tests/fixtures/par_fuse_inline_overlap.xc
"$XC" -q -O2 -H . -o "$W/o" "$F" > "$W/ow" 2>&1 || { echo "FAIL fuse-inline (overlap): no build: $(head -c 300 "$W/ow")"; exit 1; }
"$XC" -q -O2 -H . -fno-par-fuse -o "$W/on" "$F" > /dev/null 2>&1 || { echo "FAIL fuse-inline (overlap): no -fno-par-fuse build"; exit 1; }
for arg in "" over; do
    for m in cpu gpu; do
        got=$( (cd "$W" && XC_PAR=$m ./o $arg) 2>/dev/null)
        exp=$( (cd "$W" && XC_PAR=$m ./on $arg) 2>/dev/null)
        [ -n "$got" ] && [ "$got" = "$exp" ] || { echo "FAIL fuse-inline (overlap '$arg', $m): '$got', apart '$exp'"; fail=1; }
    done
    ran=$( (cd "$W" && XC_PAR=cpu XC_PAR_REPORT=1 ./o $arg) 2>&1 | grep -oE "par: [^:]+:[0-9]+(\+[^:]+:[0-9]+)*:" | sort -u | tr '\n' ' ')
    if [ -z "$arg" ]; then
        case "$ran" in *"+"*) ;; *) echo "FAIL fuse-inline (overlap): apart arrays did not run as one block ($ran)"; fail=1 ;; esac
    else
        case "$ran" in *"+"*) echo "FAIL fuse-inline (overlap): the fused block ran over an overlap ($ran)"; fail=1 ;; esac
    fi
done
# Proven apart (#731): par_fuse_prove's pairs write only arrays the function
# allocated and read new objects or parameters, so the fused blocks have no
# check before them and no copy as written (none of the check's blocks in
# -S); par_fuse_unproven's arrays are reached through objects that may be one
# array, so its checks stay, and par_fuse_inline_overlap's too. Every answer
# is the unfused one, on the CPU and on the GPU.
for t in prove:0 unproven:1 inline_overlap:1; do
    n=par_fuse_${t%%:*}; want_check=${t##*:}
    F=tests/fixtures/$n.xc
    "$XC" -q -O2 -H . -S -o "$W/$n.s" "$F" > /dev/null 2>&1 || { echo "FAIL fuse-inline ($n): no -S"; fail=1; continue; }
    k=$(grep -c '_cpr[0-9]' "$W/$n.s")
    if [ "$want_check" = 0 ] && [ "$k" != 0 ]; then echo "FAIL fuse-inline ($n): a check is left before a pair proven apart ($k)"; fail=1; fi
    if [ "$want_check" = 1 ] && [ "$k" = 0 ]; then echo "FAIL fuse-inline ($n): no check before a pair that could not be proven apart"; fail=1; fi
    [ -f "${F%.xc}.expected.out" ] || continue
    "$XC" -q -O2 -H . -o "$W/$n" "$F" > /dev/null 2>&1 && "$XC" -q -O2 -H . -fno-par-fuse -o "$W/$n.apart" "$F" > /dev/null 2>&1 \
        || { echo "FAIL fuse-inline ($n): no build"; fail=1; continue; }
    for m in cpu gpu; do
        for b in "$n" "$n.apart"; do
            got=$( (cd "$W" && XC_PAR=$m "./$b") 2>/dev/null)
            [ "$got" = "$(cat "${F%.xc}.expected.out")" ] || { echo "FAIL fuse-inline ($b, $m): '$(echo "$got" | head -2 | tr '\n' ' ')'"; fail=1; }
        done
    done
done
[ $fail = 0 ] && echo "--- fuse-inline: pass ---"
exit $fail
