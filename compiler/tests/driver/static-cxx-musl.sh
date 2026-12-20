#!/bin/bash
# static-cxx-musl.sh — `xcc -A x86_64 -static prog.cpp` from another host
# (#1767). -static is the musl row; C++ for x86-64 Linux links glibc's
# libstdc++, which has no musl form. Without a musl libc++ the build failed
# deep inside clang (glibc's headers under a musl target: stddef.h not
# found). It now says what is missing from which root. On an x86-64 Linux
# host -static is the host's own build, and this is skipped.
#
#   bash tests/driver/static-cxx-musl.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
if [ "$(uname -s)" = Linux ] && [ "$(uname -m)" = x86_64 ]; then
    echo "static-cxx-musl: x86-64 Linux host, skipped"; exit 0
fi
command -v clang++ > /dev/null 2>&1 || { echo "static-cxx-musl: no clang++, skipped"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
printf '#include <cstdio>\nint main() { std::printf("hi\\n"); return 0; }\n' > "$W/s.cpp"
mkdir -p "$W/root/include"; : > "$W/root/include/stdio.h"   # a musl root without libc++
fail=0
if XTC_MUSL_ROOT="$W/root" "$XC" -q -A x86_64 -static -o "$W/s" "$W/s.cpp" > "$W/err" 2>&1; then
    echo "FAIL: built without a musl libc++"; fail=1
elif ! grep -q "needs a musl C++ standard library" "$W/err"; then
    echo "FAIL: no plain message: $(head -3 "$W/err")"; fail=1
elif grep -q "file not found" "$W/err"; then
    echo "FAIL: clang ran: $(grep -m1 'not found' "$W/err")"; fail=1
fi
[ $fail = 0 ] && echo "static-cxx-musl: ok" || exit 1
