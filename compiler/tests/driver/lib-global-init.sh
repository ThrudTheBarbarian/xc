#!/bin/bash
# lib-global-init.sh — a global whose initialiser is not a compile-time
# constant (a string literal, an expression, an array of addresses) is set up
# in a module with no main too (#1455): an xc library, whose load-time
# constructor now runs those initialisers as main's prologue does in a
# program. Before, they stayed zero and the first read was null. Also a -c
# object linked into a program.
#
#   bash tests/driver/lib-global-init.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
REF=${REF:-bin/$PLAT/xcc}
XC=${XC:-bin/$PLAT/xcc-xc}
EXT=$( [ "$PLAT" = osx ] && echo dylib || echo so )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
cat > "$W/Glob.xc" <<'XC'
u8* gTbl = "hello";
u32 gNum = 41;
u32 twice(u32 v) { return v * (u32)2; }
u32 gExpr = twice((u32)21);
u32 one(void) { return (u32)1; }
u32 two(void) { return (u32)2; }
pointer gFns[2] = {&one, &two};
u8 tblAt(u32 i) { return gTbl[i]; }
u32 num(void) { return gNum + (u32)1; }
u32 expr(void) { return gExpr; }
bool fnsSet(void) { return gFns[0] != (pointer)0 && gFns[1] != (pointer)0 && gFns[0] != gFns[1]; }
XC
cat > "$W/main.xc" <<'XC'
#import "Stdio.xc"
#import <Glob>
i32 main(void)
{
    Stdio.printf("num %u tbl %c expr %u fns %d\n", num(), (i32)tblAt((u32)1), expr(), (i32)(fnsSet() ? 1 : 0));
    return 0;
}
XC
want='num 42 tbl e expr 42 fns 1'
fail=0
for lc in "$REF" "$XC"; do
    L=$(basename "$lc")
    mkdir -p "$W/$L"
    "$lc" -q -O2 --emit-lib -o "$W/$L/libGlob.$EXT" "$W/Glob.xc" > "$W/err" 2>&1 \
        || { echo "FAIL lib-global-init: $L does not build the library: $(head -c 200 "$W/err")"; fail=1; continue; }
    for cc in "$REF" "$XC"; do
        C=$(basename "$cc")
        "$cc" -q -O2 -L "$W/$L" -o "$W/$L/main-$C" "$W/main.xc" > "$W/err" 2>&1 \
            || { echo "FAIL lib-global-init: $C does not build the client of $L's library: $(head -c 200 "$W/err")"; fail=1; continue; }
        got=$("$W/$L/main-$C" 2>&1)
        [ "$got" = "$want" ] || { echo "FAIL lib-global-init: $L library, $C client: '$got', want '$want'"; fail=1; }
    done
done
# a -c object without main, linked into a program
sed 's/#import <Glob>/u8 tblAt(u32 i); u32 num(void); u32 expr(void); bool fnsSet(void);/' "$W/main.xc" > "$W/main2.xc"
if "$XC" -q -O2 -c -o "$W/glob.o" "$W/Glob.xc" > "$W/err" 2>&1 \
   && "$XC" -q -O2 -c -o "$W/main2.o" "$W/main2.xc" >> "$W/err" 2>&1 \
   && "$XC" -q -O2 -o "$W/objprog" "$W/main2.o" "$W/glob.o" >> "$W/err" 2>&1; then
    got=$("$W/objprog" 2>&1)
    [ "$got" = "$want" ] || { echo "FAIL lib-global-init: a -c object: '$got', want '$want'"; fail=1; }
else
    echo "FAIL lib-global-init: the -c object link fails: $(head -c 200 "$W/err")"; fail=1
fi
[ $fail = 0 ] && echo "lib-global-init: ok"
exit $fail
