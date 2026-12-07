#!/bin/bash
# c-zext-index.sh — a C/C++ table index that clang zero-extends from 32 to 64
# bits before the getelementptr is read by the x86-64 back end from the
# 32-bit value's own register, whose upper half the write that made it has
# already cleared: no copy into rcx or a second register first (#705,
# perlin.cpp's perm[perm[x] + y], then + 1). In
# tests/par/c-zext-index/perm.cpp, pairs() reads one such index twice and
# many() has eight live at once, some of them in memory. Checked in an
# x86-64 listing (on any host that can build one), and the program gives
# clang++'s output. Skipped without clang++.
#
#   bash tests/par/c-zext-index.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
if ! clang++ --version >/dev/null 2>&1; then echo "--- c-zext-index: skipped (no clang++) ---"; exit 0; fi
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/par/c-zext-index/perm.cpp
fail=0
clang++ -O2 -o "$W/ref" "$F" || { echo "FAIL c-zext-index: clang++ does not build perm.cpp"; exit 1; }
want=$("$W/ref")
if "$XC" -q -A x86_64 -O3 --par-style=cpu -H . -S -o "$W/x.s" "$F" > "$W/xb" 2>&1; then
    for fn in 5pairsv 4manyv; do
        body=$(awk "/^_ZL${fn}(\\\$m[0-9a-f]+)?:\$/{f=1; next} f && /^[A-Za-z_][^ \t.]*:\$/{exit} f" "$W/x.s")
        [ -n "$body" ] || { echo "FAIL c-zext-index: no $fn in the x86-64 listing"; fail=1; continue; }
        n=$(echo "$body" | grep -cE 'mov	rcx, r[a-z0-9]+$')
        [ "$n" -eq 0 ] || { echo "FAIL c-zext-index: $fn copies $n indices into rcx"; fail=1; }
    done
else
    echo "--- c-zext-index: no x86-64 build here (no x86-64 C++ headers); listing not checked ---"
fi
"$XC" -q -O3 --par-style=cpu -H . -o "$W/t" "$F" > "$W/b" 2>&1 \
    || { echo "FAIL c-zext-index: does not build"; grep -v warning "$W/b" | head -3; exit 1; }
got=$("$W/t")
[ "$got" = "$want" ] || { echo "FAIL c-zext-index: differs from clang++: want $want, got $got"; fail=1; }
[ $fail = 0 ] && echo "--- c-zext-index: ok ---"
exit $fail
