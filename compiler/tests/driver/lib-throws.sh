#!/bin/bash
# lib-throws.sh — a `throws` function or method exported from an xc library
# keeps its error channel in the client (#1438). The interface records
# `throws`, so the client passes the hidden error slot and tests it: the
# error reaches the client's `catch` instead of being lost, with an
# indeterminate value read in its place.
#
#   bash tests/driver/lib-throws.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
REF=${REF:-bin/$PLAT/xcc}
XC=${XC:-bin/$PLAT/xcc-xc}
EXT=$( [ "$PLAT" = osx ] && echo dylib || echo so )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
cat > "$W/Digits.xc" <<'XC'
#import "Foundation.xc"
#import "Error.xc"
class ParseError <Error>
{
    String* msg;
    void init(String* m)  { msg = m; }
    String* message(void) { return msg; }
}
i32 parseDigit(u8 ch) throws
{
    if (ch < '0' || ch > '9')
        throw new ParseError(String.withCString("not a digit"));
    return ch - '0';
}
class Parser
{
    i32 digit(u8 ch) throws { return parseDigit(ch); }
    static i32 first(String* s) throws { return parseDigit(s.byteAt((u32)0)); }
}
XC
cat > "$W/main.xc" <<'XC'
#import "Stdio.xc"
#import <Digits>
i32 main(void)
{
    Parser* p = new Parser();
    try { Stdio.printf("ok %d\n", parseDigit('7')); Stdio.printf("bad %d\n", parseDigit('x')); }
    catch (ParseError e) { Stdio.printf("caught function: %s\n", e.message().cString()); }
    try { Stdio.printf("ok %d\n", p.digit('4')); Stdio.printf("bad %d\n", p.digit('y')); }
    catch (e) { Stdio.printf("caught method\n"); }
    try { Stdio.printf("bad %d\n", Parser.first(String.withCString("z9"))); }
    catch (ParseError e) { Stdio.printf("caught static: %s\n", e.message().cString()); }
    return 0;
}
XC
want='ok 7
caught function: not a digit
ok 4
caught method
caught static: not a digit'
fail=0
for lc in "$REF" "$XC"; do
    L=$(basename "$lc")
    mkdir -p "$W/$L"
    "$lc" -q -O2 --emit-lib -o "$W/$L/libDigits.$EXT" "$W/Digits.xc" > "$W/err" 2>&1 \
        || { echo "FAIL lib-throws: $L does not build the library: $(head -c 200 "$W/err")"; fail=1; continue; }
    for cc in "$REF" "$XC"; do
        C=$(basename "$cc")
        "$cc" -q -O2 -L "$W/$L" -o "$W/$L/main-$C" "$W/main.xc" > "$W/err" 2>&1 \
            || { echo "FAIL lib-throws: $C does not build the client of $L's library: $(head -c 200 "$W/err")"; fail=1; continue; }
        got=$("$W/$L/main-$C" 2>&1)
        [ "$got" = "$want" ] || { echo "FAIL lib-throws: $L library, $C client:"; echo "$got" | sed 's/^/    /'; fail=1; }
    done
done
[ $fail = 0 ] && echo "lib-throws: ok"
exit $fail
