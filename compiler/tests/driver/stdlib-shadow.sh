#!/bin/bash
# stdlib-shadow.sh — a standard-library file's quoted import finds the
# library's file, not a user's of the same name on -I (#1155): RunLoop.xc's
# #import "MonotonicClock.xc" with a directory on -I that holds a user's own
# MonotonicClock.xc (one that stops the build if it is read). The program
# also has its own `protocol Clock` (Clock.xc on that path), the name the
# library's class had before. Both compilers build it natively and for
# wasm32 and write the same assembly; the native program runs a timer.
#
#   bash tests/driver/stdlib-shadow.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$([ "$(uname -s)" = Darwin ] && echo osx || echo linux)
REF=${REF:-bin/$PLAT/xcc}; XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d /tmp/stdshadow.XXXX)
trap 'rm -rf "$W"' EXIT
fail=0
mkdir -p "$W/inc"
cat > "$W/inc/MonotonicClock.xc" <<'XEOF'
#error "the user's MonotonicClock.xc was read in place of the library's"
XEOF
cat > "$W/inc/Clock.xc" <<'XEOF'
protocol Clock
    {
    i64 now();
    }
XEOF
cat > "$W/c.xc" <<'XEOF'
#use Stdio
#import "RunLoop.xc"
#import "Clock.xc"

class Fixed <Clock>
    {
    i64 now() { return (i64)42; }
    }

i32 main(void)
    {
    Clock* c = new Fixed();
    RunLoop.main().after((u32)5, block void(void) {
        Stdio.printf("timer, clock %ld\n", c.now());
        RunLoop.main().stop();
    });
    RunLoop.main().run();
    return 0;
    }
XEOF
for A in host wasm32; do
    AF=""; [ $A = wasm32 ] && AF="-A wasm32"
    for C in "$REF" "$XC"; do
        "$C" -q -O2 $AF -H . -I "$W/inc" -S -o "$W/c.$A.$(basename "$C").s" "$W/c.xc" 2> "$W/err" \
            || { echo "FAIL $(basename "$C") $A: build"; head -3 "$W/err"; fail=1; }
    done
    cmp -s "$W/c.$A.xcc.s" "$W/c.$A.xcc-xc.s" || { echo "FAIL $A: the two compilers write different assembly"; fail=1; }
done
"$XC" -q -O2 -H . -I "$W/inc" -o "$W/c" "$W/c.xc" 2> "$W/err" || { echo "FAIL build"; head -3 "$W/err"; fail=1; }
if [ -x "$W/c" ]; then
    got=$(timeout 20 "$W/c")
    [ "$got" = "timer, clock 42" ] || { echo "FAIL run: '$got'"; fail=1; }
fi
[ $fail = 0 ] && echo "--- stdlib-shadow: ok ---"
exit $fail
