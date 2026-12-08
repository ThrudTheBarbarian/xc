#!/bin/bash
# c-words-lib.sh — a library whose exported function, class, field and method
# names are C reserved words xc does not reserve (#1163) builds with
# --emit-lib, and a client imports and calls it.
#
#   bash tests/driver/c-words-lib.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
EXT=$( [ "$PLAT" = osx ] && echo dylib || echo so )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
cat > "$W/Words.xc" <<'XC'
class Words : Object
{
    i32 signed;
    i32 unsigned(i32 long) { return signed + long; }
}
i32 restrict(i32 short, i32 char) { return short * char; }
XC
cat > "$W/use.xc" <<'XC'
#import "Stdio.xc"
#import <Words>
i32 main(void)
{
    Words* w = new Words();
    w.signed = 40;
    Stdio.printf("%d %d\n", w.unsigned(2), restrict(6, 7));
    return 0;
}
XC
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    mkdir -p "$W/$C"
    "$XC" -q -H . --emit-lib -o "$W/$C/libWords.$EXT" "$W/Words.xc" > "$W/$C.lib.err" 2>&1 \
        || { echo "FAIL c-words-lib ($C): the library does not build: $(head -c 200 "$W/$C.lib.err")"; fail=1; continue; }
    "$XC" -q -H . -L "$W/$C" -o "$W/$C/use" "$W/use.xc" > "$W/$C.use.err" 2>&1 \
        || { echo "FAIL c-words-lib ($C): the client does not build: $(head -c 200 "$W/$C.use.err")"; fail=1; continue; }
    out=$(cd "$W/$C" && DYLD_LIBRARY_PATH=. LD_LIBRARY_PATH=. ./use)
    [ "$out" = "42 42" ] || { echo "FAIL c-words-lib ($C): printed '$out', want '42 42'"; fail=1; }
done
[ "$fail" = 0 ] && echo "c-words-lib: ok"
exit $fail
