#!/bin/bash
# self-recv-stack.sh — a method called as `self.m()` takes the outer method's
# receiver, which can be an instance held by value on the stack, so it must
# not retain self on entry even when another call reaches it through a heap
# pointer (#2185). A tensor's reshape calls self.copy() on a stack temporary
# (a permute() result); copy() retained self, bumping a word of the caller's
# stack, and its release freed the stack address when that word reached 0
# (x86-64, by layout; every run with -g).
#
# tests/driver/self-recv-stack/box.xc, with each driver: Box$once's IR at -O0
# has no Retain of self, and the program prints 42 2 4.
#
#   bash tests/driver/self-recv-stack.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
for XC in bin/$PLAT/xcc-xc bin/$PLAT/xcc; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    perl -e 'alarm 600; exec @ARGV' "$XC" -q -O0 -H . --emit-ir -o /dev/null tests/driver/self-recv-stack/box.xc 2> "$W/ir" >/dev/null
    awk '/function Box\$once\(/{f=1} f{print} f&&/^  }/{exit}' "$W/ir" > "$W/once"
    [ -s "$W/once" ] || { echo "FAIL self-recv-stack: $C: no Box\$once in the IR"; fail=1; continue; }
    grep -q "= Retain %0" "$W/once" && { echo "FAIL self-recv-stack: $C: Box\$once retains self on entry"; sed -n 1,6p "$W/once"; fail=1; }
    perl -e 'alarm 600; exec @ARGV' "$XC" -q -O2 -H . -o "$W/box" tests/driver/self-recv-stack/box.xc > "$W/build" 2>&1 \
        || { echo "FAIL self-recv-stack: $C does not build box.xc"; head -3 "$W/build"; fail=1; continue; }
    out=$(perl -e 'alarm 60; exec @ARGV' "$W/box" 2>&1)
    [ "$out" = "42 2 4" ] || { echo "FAIL self-recv-stack: $C: printed '$out', not '42 2 4'"; fail=1; }
done
[ $fail = 0 ] && echo "self-recv-stack: ok"
exit $fail
