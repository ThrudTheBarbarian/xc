#!/bin/bash
# mixed-object-link.sh — separately compiled C++, C and xc objects link with
# nothing extra named (#1385). The C++ object shares libRuntime; the xc one,
# compiled by plain `xcc -c`, reads the runtime in its own image, so the link
# compiles it again from the IR -c left beside it, with the shared runtime.
# Without that IR (a stripped object) the link still succeeds: the program
# keeps a runtime of its own and says so once. On arm64 macOS each program
# must print what the one-command build prints; for x86-64 and arm64 Linux
# (cross, where their sysroots are installed) the objects must link. A row
# without its prebuilt libRuntime (make runtime-libs) has no shared runtime
# to mix, and is skipped.
#
#   XC=bin/osx/xcc-xc bash tests/driver/mixed-object-link.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
[ "$PLAT" = osx ] && [ "$(uname -m)" = arm64 ] || { echo "--- mixed-object-link: skipped (arm64 macOS) ---"; exit 0; }
[ -f support/runtime-lib/arm64-macos/libRuntime.dylib ] || { echo "--- mixed-object-link: skipped (no prebuilt libRuntime: make runtime-libs) ---"; exit 0; }
W=$(mktemp -d); [ -n "${KEEP:-}" ] || trap 'rm -rf "${W:?}"' EXIT
cat > "$W/a.cpp" <<'CPP'
#include <vector>
#include <numeric>
extern "C" int c_twice(int);
extern "C" int xc_add(int, int);
extern "C" long cpp_sum(int n) {
    std::vector<int> v(n);
    std::iota(v.begin(), v.end(), 1);
    long s = 0;
    for (int x : v) s += c_twice(x);
    return s + xc_add(1, 2);
}
CPP
echo 'int c_twice(int x) { return 2 * x; }' > "$W/b.c"
cat > "$W/c.xc" <<'XC'
#import "Stdio.xc"
extern i64 cpp_sum(i32 n);
i32 xc_add(i32 a, i32 b) { return a + b; }
i32 main(void)
    {
    Stdio.printf("%ld\n", cpp_sum((i32)10));
    return 0;
    }
XC
fail=0
"$XC" -q -O2 -H . -o "$W/one" "$W/a.cpp" "$W/b.c" "$W/c.xc" > "$W/one.log" 2>&1 \
    || { echo "FAIL mixed-object-link: the one-command build fails"; head -3 "$W/one.log"; exit 1; }
want=$(timeout 20 "$W/one")
for f in a.cpp b.c c.xc; do
    "$XC" -q -O2 -H . -c -o "$W/${f%.*}.o" "$W/$f" > "$W/${f%.*}.log" 2>&1 \
        || { echo "FAIL mixed-object-link: $f does not compile with -c"; head -3 "$W/${f%.*}.log"; exit 1; }
done
"$XC" -q -O2 -H . -o "$W/linked" "$W/a.o" "$W/b.o" "$W/c.o" > "$W/link.log" 2>&1 \
    || { echo "FAIL mixed-object-link: the objects do not link"; head -3 "$W/link.log"; fail=1; }
[ $fail = 0 ] && { got=$(timeout 20 "$W/linked"); [ "$got" = "$want" ] || { echo "FAIL mixed-object-link: prints '$got', not '$want'"; fail=1; }; }
# Stripped: no IR beside the xc object.
rm -f "$W/c.xtc.ir"
"$XC" -q -O2 -H . -o "$W/linked2" "$W/a.o" "$W/b.o" "$W/c.o" > "$W/link2.log" 2>&1 \
    || { echo "FAIL mixed-object-link: without the IR the objects do not link"; head -3 "$W/link2.log"; fail=1; }
if [ -x "$W/linked2" ]; then
    got=$(timeout 20 "$W/linked2"); [ "$got" = "$want" ] || { echo "FAIL mixed-object-link: without the IR it prints '$got', not '$want'"; fail=1; }
    [ "$(grep -c 'keeps a runtime of its own' "$W/link2.log")" = 1 ] || { echo "FAIL mixed-object-link: without the IR the link does not say so once"; fail=1; }
fi
# The Linux rows, cross: the same objects must link.
for t in x86_64-linux arm64-linux; do
    [ -f "support/runtime-lib/$t/libRuntime.so" ] || { echo "mixed-object-link ($t): skipped, no prebuilt libRuntime"; continue; }
    o="$W/$t"; mkdir -p "$o"
    "$XC" -q -O2 -A "$t" -H . -c -o "$o/a.o" "$W/a.cpp" > "$o/a.log" 2>&1 \
        || { echo "mixed-object-link ($t): skipped, C++ does not compile for it here"; continue; }
    for f in b.c c.xc; do
        "$XC" -q -O2 -A "$t" -H . -c -o "$o/${f%.*}.o" "$W/$f" > "$o/${f%.*}.log" 2>&1 \
            || { echo "FAIL mixed-object-link ($t): $f does not compile with -c"; head -3 "$o/${f%.*}.log"; fail=1; continue 2; }
    done
    "$XC" -q -O2 -A "$t" -H . -o "$o/linked" "$o/a.o" "$o/b.o" "$o/c.o" > "$o/link.log" 2>&1 \
        || { echo "FAIL mixed-object-link ($t): the objects do not link"; head -3 "$o/link.log"; fail=1; continue; }
    echo "mixed-object-link ($t): ok"
done
[ $fail = 0 ] && echo "--- mixed-object-link: pass ---" || echo "--- mixed-object-link: FAIL ---"
exit $fail
