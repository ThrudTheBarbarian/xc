#!/bin/bash
# c-user-defines.sh — a C file's -D macros are its own (#1552). xcc compiles
# its own library and runtime sources beside the C file; the user's -D used to
# reach them too, so a name that is also a library identifier (-DX=3 against
# String.xc's `i32 X`) stopped the build inside the library. The macros must
# still reach the C file: it prints what they set, with -c and a separate link,
# and in one step.
#
#   bash tests/driver/c-user-defines.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang > /dev/null 2>&1 || { echo "c-user-defines: no clang, skipped"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/d.c" <<'C'
#include <stdio.h>
#if (FOO & 1) == 1
#error FOO is odd
#endif
int main(void)
{
    printf("%d %d %d %d\n", FOO, X, N, count);
    return 0;
}
C
D="-DFOO=0 -DX=3 -DN=4 -Dcount=5"
fail=0
if ! "$XC" -q -c $D -o "$W/d.o" "$W/d.c" > "$W/err" 2>&1; then
    echo "FAIL -c: $(grep -m1 -i error "$W/err")"; fail=1
elif ! "$XC" -q -o "$W/d" "$W/d.o" > "$W/err" 2>&1; then
    echo "FAIL link: $(grep -m1 -i error "$W/err")"; fail=1
else
    out=$("$W/d"); [ "$out" = "0 3 4 5" ] || { echo "FAIL -c then link: printed '$out'"; fail=1; }
fi
if ! "$XC" -q $D -o "$W/d1" "$W/d.c" > "$W/err" 2>&1; then
    echo "FAIL one step: $(grep -m1 -i error "$W/err")"; fail=1
else
    out=$("$W/d1"); [ "$out" = "0 3 4 5" ] || { echo "FAIL one step: printed '$out'"; fail=1; }
fi
[ $fail = 0 ] && echo "c-user-defines: ok" || exit 1
