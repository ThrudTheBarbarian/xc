#!/bin/bash
# cpp-oddint.sh — integers of an odd width (i2 to i63 other than i8, i16 and
# i32) in the IR xcc reads: clang's passes make them (a coroutine's state
# index is an i2) and so does C's _BitInt(N). A load masks to the width, a
# store stores the masked value, and an equality or unsigned compare is the
# wide one; anything that must wrap or be signed at the width stays clang's.
# tests/par/c-oddint/bitint.c (count, above and ones taken by xcc) and
# tests/par/cpp/coro.cpp (every function taken) must give clang's answers.
# Skipped without clang.
#
#   bash tests/par/cpp-oddint.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang > /dev/null && command -v clang++ > /dev/null || { echo "--- cpp-oddint: skipped (no clang) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
F=tests/par/c-oddint/bitint.c
clang -std=c2x -O2 -w -o "$W/c.ref" "$F" || { echo "FAIL cpp-oddint: clang does not build bitint.c"; exit 1; }
XC_C_TRACE=1 "$XC" -q -O2 -std=c2x -H . -o "$W/c" "$F" > "$W/c.log" 2>&1 \
    || { echo "FAIL cpp-oddint: bitint.c does not build"; grep -v warning "$W/c.log" | head -3; exit 1; }
cmp -s <("$W/c.ref") <("$W/c") || { echo "FAIL cpp-oddint: bitint.c differs from clang"; diff <("$W/c.ref") <("$W/c") | head -6; fail=1; }
for fn in count above ones; do
    grep -q "left to clang: @$fn\b" "$W/c.log" && { echo "FAIL cpp-oddint: $fn was left to clang"; grep -A1 "left to clang: @$fn" "$W/c.log" | head -2; fail=1; }
done
F=tests/par/cpp/coro.cpp
clang++ -std=c++20 -O2 -w -o "$W/p.ref" "$F" || { echo "FAIL cpp-oddint: clang++ does not build coro.cpp"; exit 1; }
XC_C_TRACE=1 "$XC" -q -O3 -std=c++20 -H . -o "$W/p" "$F" > "$W/p.log" 2>&1 \
    || { echo "FAIL cpp-oddint: coro.cpp does not build"; grep -v warning "$W/p.log" | head -3; exit 1; }
cmp -s <("$W/p.ref") <("$W/p") || { echo "FAIL cpp-oddint: coro.cpp differs from clang++"; fail=1; }
grep -q 'left to clang:' "$W/p.log" && { echo "FAIL cpp-oddint: coro.cpp left a function to clang"; grep -A1 'left to clang:' "$W/p.log" | head -4; fail=1; }
[ $fail -eq 0 ] && echo "--- cpp-oddint: pass ---"
exit $fail
