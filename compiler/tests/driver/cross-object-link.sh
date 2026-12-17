#!/bin/bash
# cross-object-link.sh — an object link for another machine's Linux finds the
# C++ library in that target's sysroot (#1386). A C++ file and a C file (C's
# main calling C++, C++ calling C), each compiled with -c for x86-64 Linux
# and for arm64 Linux, then the objects linked: the link must find libstdc++
# in the sysroot the C++ object was compiled against, without a hand-written
# -L. So must the build of the same sources in one command, which compiles
# each with -c and links their objects too. A target that is this machine's
# own, or whose C++ sysroot is not installed here, is skipped. (An xc object
# in such a link is tests/driver/mixed-object-link.sh.)
#
#   XC=bin/osx/xcc-xc bash tests/driver/cross-object-link.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
cat > "$W/a.cpp" <<'CPP'
#include <vector>
#include <numeric>
extern "C" int c_twice(int);
extern "C" long cpp_sum(int n) {
    std::vector<int> v(n);
    std::iota(v.begin(), v.end(), 1);
    long s = 0;
    for (int x : v) s += c_twice(x);
    return s;
}
CPP
cat > "$W/b.c" <<'C'
#include <stdio.h>
long cpp_sum(int n);
int c_twice(int x) { return 2 * x; }
int main(void) { printf("%ld\n", cpp_sum(10)); return 0; }
C
fail=0
for t in x86_64-linux arm64-linux; do
    o="$W/$t"; mkdir -p "$o"
    if [ "$t" = x86_64-linux ] && [ "$(uname -s)-$(uname -m)" = Linux-x86_64 ]; then echo "cross-object-link ($t): skipped, this machine's own"; continue; fi
    if [ "$t" = arm64-linux ] && [ "$(uname -s)-$(uname -m)" = Linux-aarch64 ]; then echo "cross-object-link ($t): skipped, this machine's own"; continue; fi
    "$XC" -q -O2 -A "$t" -H . -c -o "$o/probe.o" "$W/a.cpp" > "$o/probe.log" 2>&1 \
        || { echo "cross-object-link ($t): skipped, C++ does not compile for it here: $(grep -v 'unused during' "$o/probe.log" | head -1)"; continue; }
    # …nor link without the target's C++ runtime (libstdc++.so.6 in its
    # sysroot), which a host may have its headers but not.
    printf '#include <string>\nint main(int c, char**) { std::string s(c, (char)120); return (int)s.size() - c; }\n' > "$o/probe-link.cpp"
    "$XC" -q -O2 -A "$t" -H . -o "$o/probe-link" "$o/probe-link.cpp" > "$o/probe-link.log" 2>&1 \
        || { echo "cross-object-link ($t): skipped, C++ does not link for it here: $(grep -v 'unused during' "$o/probe-link.log" | head -1)"; continue; }
    "$XC" -q -O2 -A "$t" -H . -o "$o/one" "$W/a.cpp" "$W/b.c" > "$o/one.log" 2>&1 \
        || { echo "FAIL cross-object-link ($t): the one-command build does not link"; grep -v 'unused during' "$o/one.log" | head -3; fail=1; continue; }
    for f in a.cpp b.c; do
        "$XC" -q -O2 -A "$t" -H . -c -o "$o/${f%.*}.o" "$W/$f" > "$o/${f%.*}.log" 2>&1 \
            || { echo "FAIL cross-object-link ($t): $f does not compile with -c"; head -3 "$o/${f%.*}.log"; fail=1; continue 2; }
    done
    "$XC" -q -O2 -A "$t" -H . -o "$o/linked" "$o/a.o" "$o/b.o" > "$o/link.log" 2>&1 \
        || { echo "FAIL cross-object-link ($t): the objects do not link"; head -3 "$o/link.log"; fail=1; continue; }
    echo "cross-object-link ($t): ok"
done
[ $fail = 0 ] && echo "--- cross-object-link: pass ---" || echo "--- cross-object-link: FAIL ---"
exit $fail
