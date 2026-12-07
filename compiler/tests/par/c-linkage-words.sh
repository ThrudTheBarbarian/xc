#!/bin/bash
# c-linkage-words.sh — the C path takes `internal`, `private`, `linkonce_odr`
# and `, comdat` out of a global's or a definition's linkage, and only there:
# never out of a c"..." constant, a !"..." string or a quoted @"..." name
# (#1091: the word "internal " was deleted from inside SQLite's string
# literals, and clang refused the constant for its length). The program in
# tests/par/c-linkage-words/words.c holds each word in strings of static
# (internal) globals and functions; xcc's build must give clang's output.
# Skipped without clang.
#
#   bash tests/par/c-linkage-words.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
if ! clang --version >/dev/null 2>&1; then echo "--- c-linkage-words: skipped (no clang) ---"; exit 0; fi
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/par/c-linkage-words/words.c
clang -O2 -o "$W/ref" "$F" || { echo "FAIL c-linkage-words: clang does not build words.c"; exit 1; }
want=$("$W/ref")
fail=0
for o in -O0 -O2; do
    "$XC" -q $o -H . -o "$W/t$o" "$F" > "$W/b$o" 2>&1 \
        || { echo "FAIL c-linkage-words: does not build ($o)"; grep -v warning "$W/b$o" | head -3; fail=1; continue; }
    got=$(timeout 30 "$W/t$o" 2>&1)
    [ "$got" = "$want" ] || { echo "FAIL c-linkage-words ($o): differs from clang:"; diff <(echo "$want") <(echo "$got") | head -6; fail=1; }
done
[ $fail = 0 ] && echo "--- c-linkage-words: ok ---"
exit $fail
