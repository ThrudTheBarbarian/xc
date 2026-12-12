#!/bin/bash
# varargs-library.sh — xc variadics across a library boundary (#1315): a
# library's variadic free function and variadic method, called from a client
# that imports the library's interface. Both sides take the tail through the
# pack pointer: a client that called the free function the C way (as it did
# for any body-less variadic) handed the library garbage. Native host, both
# compilers, with more than 16 arguments and with a few.
#
#   bash tests/driver/varargs-library.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
EXT=$( [ "$PLAT" = osx ] && echo dylib || echo so )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
cat > "$W/VaLib.xc" <<'XC'
#import "Stdio.xc"
u32 vsum(u32 n, ...)
    {
    u8 ap;
    va_start(ap);
    u32 s = (u32)0;
    for (u32 i = (u32)0; i < n; i = i + (u32)1)
        s = s + va_arg_u32(ap);
    return s;
    }
class VaAdder : Object
    {
    u32 base;
    u32 add(u32 n, ...)
        {
        u8 ap;
        va_start(ap);
        u32 s = base;
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            s = s + va_arg_u32(ap);
        return s;
        }
    }
XC
cat > "$W/use.xc" <<'XC'
#import "Stdio.xc"
#import <VaLib>
i32 main(void)
    {
    VaAdder* a = new VaAdder();
    a.base = (u32)100;
    Stdio.printf("free %u %u method %u %u\n",
                 vsum((u32)20, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20),
                 vsum((u32)3, 1, 2, 3),
                 a.add((u32)20, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20),
                 a.add((u32)3, 1, 2, 3));
    return 0;
    }
XC
want="free 210 6 method 310 106"
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    d="$W/lib-$C"; mkdir -p "$d"
    for o in -O0 -O2; do
        "$XC" -q -H . $o --emit-lib -o "$d/libVaLib.$EXT" "$W/VaLib.xc" > "$W/b" 2>&1 \
            || { echo "FAIL varargs-library ($C $o): the library does not build: $(head -c 200 "$W/b")"; fail=1; continue; }
        "$XC" -q -H . $o -L "$d" -o "$W/use-$C" "$W/use.xc" > "$W/b" 2>&1 \
            || { echo "FAIL varargs-library ($C $o): the client does not build: $(head -c 200 "$W/b")"; fail=1; continue; }
        got=$(DYLD_LIBRARY_PATH="$d" LD_LIBRARY_PATH="$d" "$W/use-$C" 2>&1)
        [ "$got" = "$want" ] || { echo "FAIL varargs-library ($C $o): got '$got', want '$want'"; fail=1; continue; }
        echo "ok: $C $o"
    done
done
[ $fail -eq 0 ] && echo "varargs-library: ok"
exit $fail
