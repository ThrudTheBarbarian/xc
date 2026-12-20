#!/bin/bash
# mixed-cxx-main.sh — `xcc a.cpp b.c c.xc -o prog` without a shared
# libRuntime, `main` in the C++ file. One object carries the runtime (the xc
# file's) and the C and C++ files are compiled whole by clang (#1555). Two
# things that build lacked: the xc object, compiled as -c without `main`, left
# the class-name root `_xtc_class_new` to a module that had none; and the C++
# file's object, which says nothing of what it links, got no libc++
# (__gxx_personality_v0), nor on win64 the mingw root's libc++ headers.
# Built with --no-runtime-lib here, and for win64 (which has no shared
# runtime) run under Wine where it is installed.
#
#   bash tests/driver/mixed-cxx-main.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang++ > /dev/null 2>&1 || { echo "mixed-cxx-main: no clang++, skipped"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/a.cpp" <<'CPP'
#include <cstdio>
extern "C" int csum(int);
extern "C" int xadd(int);
static int check(int v) { if (v < 0) throw v; return v; }
int main()
{
    int r = 0;
    try { check(-2); } catch (int e) { r = e; }
    std::printf("%d %d %d\n", csum(20), xadd(1), r);
    return 0;
}
CPP
cat > "$W/b.c" <<'C'
int csum(int n) { int s = 0; for (int i = 0; i < n; i++) s += i; return s; }
C
cat > "$W/c.xc" <<'XC'
i32 xadd(i32 v) { return v + 41; }
XC
want="190 42 -2"
fail=0
if ! "$XC" -q --no-runtime-lib -o "$W/host" "$W/a.cpp" "$W/b.c" "$W/c.xc" > "$W/err" 2>&1; then
    echo "FAIL host build: $(grep -m1 -i error "$W/err")"; fail=1
else
    out=$("$W/host" 2>&1); [ "$out" = "$want" ] || { echo "FAIL host: printed '$out'"; fail=1; }
fi
if command -v wine > /dev/null 2>&1; then
    if ! "$XC" -q -A win64 -o "$W/w.exe" "$W/a.cpp" "$W/b.c" "$W/c.xc" > "$W/err" 2>&1; then
        if grep -q "needs that target's C headers" "$W/err"; then
            echo "mixed-cxx-main: no win64 C headers on this host, win64 skipped"
        else
            echo "FAIL win64 build: $(grep -m1 -i error "$W/err")"; fail=1
        fi
    else
        out=$(WINEPREFIX="${WINEPREFIX:-$HOME/.wine-gates}" WINEDLLOVERRIDES="winedbg.exe=d" timeout 120 wine "$W/w.exe" 2>/dev/null | tr -d '\r')
        [ "$out" = "$want" ] || { echo "FAIL win64: printed '$out'"; fail=1; }
    fi
else
    echo "mixed-cxx-main: no wine, win64 skipped"
fi
[ $fail = 0 ] && echo "mixed-cxx-main: ok" || exit 1
