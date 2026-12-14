#!/bin/bash
# &a[i] of xc arrays handed to C (#1557): addrlib.c (built by clang) writes
# through each pointer, and the program checks that the writes landed in the
# array, for a `T[]` from new, a `T name[]` from new, a fixed local, a field
# and a global. With each compiler built here: arm64 on macOS, x86-64 on
# Linux.
#
#   bash tests/interop/addr-elem/run.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
command -v clang > /dev/null || { echo "--- addr-elem interop: skipped (no clang) ---"; exit 0; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
if [ "$PLAT" = osx ]; then
    tgt=arm64
    clang -O2 -g -shared -install_name "$work/libaddrlib.dylib" -o "$work/libaddrlib.dylib" "$here/addrlib.c" || exit 1
else
    tgt=x86_64
    clang -O2 -g -shared -fPIC -o "$work/libaddrlib.so" "$here/addrlib.c" || exit 1
fi
want=$(printf '23 -4 23 23\n7 -9000000000 1 2\n0 11 0.5 2.5 0 99')
ran=0
for c in xcc-xc xcc; do
    xc="$root/bin/$PLAT/$c"
    [ -x "$xc" ] || continue
    ran=1
    if "$xc" -q -H "$root" -A $tgt -O2 -L "$work" -o "$work/addr-$c" "$here/addr.xc"; then
        got=$(LD_LIBRARY_PATH="$work" "$work/addr-$c")
        if [ "$got" = "$want" ]; then echo "addr-elem interop ($c, $tgt): ok"
        else echo "FAIL addr-elem interop ($c, $tgt):"; diff <(echo "$want") <(echo "$got"); fail=1; fi
    else
        echo "FAIL addr-elem interop ($c, $tgt): does not build"; fail=1
    fi
done
[ $ran = 1 ] || { echo "FAIL addr-elem interop: no compiler in bin/$PLAT"; fail=1; }
exit $fail
