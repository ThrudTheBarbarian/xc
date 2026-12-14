#!/bin/bash
# c-long-lines.sh — positions in a C file past line 65,535 (#1556). The C
# route read each !DILocation into one 32-bit word, line << 16 | column, so a
# line kept only its low 16 bits: SQLite's amalgamation reported a loop at
# line 134,199 as line 3,127. A C file with its lifted loop at line 70,004:
# -Wpar-auto names that line, and with -g the line table has it.
#
#   bash tests/driver/c-long-lines.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang > /dev/null 2>&1 || { echo "c-long-lines: no clang, skipped"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
{
    echo '#include <stdio.h>'
    i=0; while [ $i -lt 70000 ]; do echo "/* line $i */"; i=$((i + 1)); done
    echo 'void fillrow(short *a, int n)'
    echo '{'
    echo '    for (int i = 0; i < n; i++) { a[i] = 23; }'
    echo '}'
    echo 'int main(void) { static short a[100000]; fillrow(a, 100000); printf("%d\n", a[99999]); return 0; }'
} > "$W/long.c"
want=$(grep -n 'for (int i' "$W/long.c" | cut -d: -f1)
fail=0
got=$("$XC" -Wpar-auto -o "$W/a" "$W/long.c" 2>&1 | grep -o 'long\.c:[0-9]*' | head -1)
[ "$got" = "long.c:$want" ] || { echo "FAIL -Wpar-auto: '$got', want 'long.c:$want'"; fail=1; }
out=$("$W/a"); [ "$out" = 23 ] || { echo "FAIL run: '$out'"; fail=1; }
if command -v dwarfdump > /dev/null 2>&1 || command -v llvm-dwarfdump > /dev/null 2>&1; then
    DD=$(command -v dwarfdump || command -v llvm-dwarfdump)
    "$XC" -g -O0 --par-style=cpu -o "$W/g" "$W/long.c" > /dev/null 2>&1
    "$DD" --debug-line "$W/g" 2>/dev/null | awk -v L=$want '$2+0 == L {f=1} END {exit !f}' \
        || { echo "FAIL -g: no line $want in the line table"; fail=1; }
fi
[ $fail = 0 ] && echo "c-long-lines: ok" || exit 1
