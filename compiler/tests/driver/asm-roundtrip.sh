#!/bin/bash
# asm-roundtrip.sh — xcc assembles its own -S output (#1356). A program with
# classes and methods (mangled names with `$`, local labels inside methods)
# is built from source, and through -S and then the .s, for each native
# target: arm64 macOS, arm64 Linux, x86-64 Linux and win64. The two images
# must be the same bytes, since the .s takes the same assembler and linker
# path the source build does. On arm64 macOS the image also runs.
#
#   XC=bin/osx/xcc-xc bash tests/driver/asm-roundtrip.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); [ -n "${KEEP:-}" ] || trap 'rm -rf "${W:?}"' EXIT
cat > "$W/rt.xc" <<'XC'
#import "Stdio.xc"
#import "Foundation.xc"
class Box : Object
    {
    u32 v;
    u32 get(void) { return v; }
    u32 sum(u32 n) { u32 s = (u32)0; for (u32 i = (u32)0; i < n; i = i + (u32)1) s = s + v * i; return s; }
    }
class Big : Box
    {
    u32 get(void) { return v * (u32)10; }
    }
i32 main(void)
    {
    Box* b = new Box();
    b.v = (u32)7;
    Box* g = new Big();
    g.v = (u32)3;
    String* s = String.withFormat("%u %u %u", b.get(), g.get(), b.sum((u32)5));
    Stdio.printf("%s\n", s.cString());
    return 0;
    }
XC
fail=0
for t in arm64-macos arm64-linux x86_64-linux win64; do
    o="$W/$t"
    if ! "$XC" -q -O2 -A "$t" -H . -o "$o.from-source" "$W/rt.xc" > "$o.b1" 2>&1; then
        echo "asm-roundtrip ($t): skipped, the source does not build here: $(head -1 "$o.b1")"; continue
    fi
    "$XC" -q -O2 -A "$t" -H . -S -o "$o.s" "$W/rt.xc" > "$o.b2" 2>&1 \
        || { echo "FAIL asm-roundtrip ($t): -S does not build"; head -3 "$o.b2"; fail=1; continue; }
    "$XC" -q -O2 -A "$t" -H . -o "$o.from-s" "$o.s" > "$o.b3" 2>&1 \
        || { echo "FAIL asm-roundtrip ($t): its own .s does not build"; head -3 "$o.b3"; fail=1; continue; }
    cmp -s "$o.from-source" "$o.from-s" || { echo "FAIL asm-roundtrip ($t): the image from the .s is not the image from the source"; fail=1; continue; }
    if [ "$t" = arm64-macos ] && [ "$PLAT" = osx ] && [ "$(uname -m)" = arm64 ]; then
        got=$(timeout 20 "$o.from-s")
        [ "$got" = "7 30 70" ] || { echo "FAIL asm-roundtrip ($t): runs as '$got', not '7 30 70'"; fail=1; continue; }
    fi
    echo "asm-roundtrip ($t): ok"
done
[ $fail = 0 ] && echo "--- asm-roundtrip: pass ---" || echo "--- asm-roundtrip: FAIL ---"
exit $fail
