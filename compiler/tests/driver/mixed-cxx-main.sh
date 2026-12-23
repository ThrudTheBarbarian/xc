#!/bin/bash
# mixed-cxx-main.sh — `xcc a.cpp b.c c.xc -o prog` without a shared
# libRuntime, `main` in the C++ file. One object carries the runtime (the xc
# file's) and the C and C++ files are compiled whole by clang (#1555). Two
# things that build lacked: the xc object, compiled as -c without `main`, left
# the class-name root `_xtc_class_new` to a module that had none; and the C++
# file's object, which says nothing of what it links, got no libc++
# (__gxx_personality_v0), nor on win64 the mingw root's libc++ headers.
# With several xc files (#1766) the root goes to the one carrying the runtime
# unless another defines it (`main` in an xc file): one definition either way.
# Built with --no-runtime-lib here, and each target with and without its
# shared libRuntime in the tree: the object that defines the root follows the
# decision the line's object link makes about the runtime, so a tree that has
# built win64's libRuntime.dll (which that link never imports) no longer leaves
# the root undefined (#1838).
#
#   host    this host's target (arm64 macOS, x86-64 Linux)
#   x86_64  run here on an x86-64 Linux host, else on $XTC_X86_HOST /
#           $XTC_LINUX_HOST
#   win64   run under Wine where it is installed
#
#   bash tests/driver/mixed-cxx-main.sh
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang++ > /dev/null 2>&1 || { echo "mixed-cxx-main: no clang++, skipped"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
ROOT=$PWD; BIN="$ROOT/bin/$PLAT"; TMP=$W
. tests/crossmod/row-home.sh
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
# Several xc files: main in the C file, then main in an xc file.
cat > "$W/m.c" <<'C'
#include <stdio.h>
int csum(int n);
int xadd(int v);
int xmul(int v);
int main(void) { printf("%d %d %d\n", csum(20), xadd(1), xmul(3)); return 0; }
C
cat > "$W/d.xc" <<'XC'
i32 xmul(i32 v) { return v * 7; }
XC
cat > "$W/e.xc" <<'XC'
#import "Stdio.xc"
i32 xadd(i32 v);
i32 csum(i32 n);
i32 main(void) { Stdio.printf("%d %d\n", csum(20), xadd(1)); return 0; }
XC
# A C file first and no xc file: without a shared runtime the C file's xcc
# half carries it and the C++ file is compiled whole, and its throw must
# still find its handler (#1841: its frame table was never registered).
cat > "$W/f.cpp" <<'CPP'
#include <cstdio>
extern "C" int csum(int);
static int check(int v) { if (v < 0) throw v; return v; }
int main()
{
    int r = 0;
    try { check(-3); } catch (int e) { r = e; }
    std::printf("%d %d\n", csum(10), r);
    return 0;
}
CPP
# line <label> <target> <home> <runner> <want> <sources...>: built for the
# target against the home, run by the runner (none: built only).
line() {
    local label=$1 arch=$2 home=$3 run=$4 want=$5 out; shift 5
    local d="$W/$label"; mkdir -p "$d"
    if ! "$XC" -q -A $arch -H "$home" -o "$d/prog" "$@" > "$d/err" 2>&1; then
        if grep -q "needs that target's C headers" "$d/err"; then
            echo "mixed-cxx-main: no $arch C headers on this host, $label skipped"
        else
            echo "FAIL $label build: $(grep -m1 -i error "$d/err")"; fail=1
        fi
        return
    fi
    [ "$run" = none ] && return
    out=$($run "$d" 2>&1 | tr -d '\r')
    [ "$out" = "$want" ] || { echo "FAIL $label: printed '$out'"; fail=1; }
}
run_native() { ( cd "$1" && LD_LIBRARY_PATH=. ./prog ); }
run_wine() { ( cd "$1" && cp prog prog.exe && WINEPREFIX="${WINEPREFIX:-$HOME/.wine-gates}" WINEDLLOVERRIDES="winedbg.exe=d" timeout 120 wine ./prog.exe 2>/dev/null ); }
run_x86() {
    local rd=/tmp/xc-mixedcxx-$$
    ssh "$HOST" "rm -rf $rd && mkdir -p $rd" </dev/null
    scp -q "$1/prog" "$HOST:$rd/"
    # The row's libRuntime and, beside it, libRuntimeSupport, which a program
    # with no xc file links instead (a C file first).
    if [ -n "$X86LIB" ]; then
        scp -q "$X86LIB" "$HOST:$rd/"
        [ -f "$(dirname "$X86LIB")/libRuntimeSupport.so" ] && scp -q "$(dirname "$X86LIB")/libRuntimeSupport.so" "$HOST:$rd/"
    fi
    ssh "$HOST" "cd $rd && LD_LIBRARY_PATH=. ./prog; rm -rf $rd" </dev/null
}
# Each target twice: a tree without its shared libRuntime, then one with it.
for state in without with; do
    case "$(uname -s)-$(uname -m)" in
        Darwin-arm64) host=arm64 ;;
        Linux-x86_64) host=x86_64 ;;
        *) host= ;;
    esac
    if [ -n "$host" ]; then
        if [ $state = with ]; then h=$(homefor $host); else h=$(homewithout $host); fi
        line "host-$state" $host "$h" run_native "$want" "$W/a.cpp" "$W/b.c" "$W/c.xc"
        line "host-two-c-main-$state" $host "$h" run_native "190 42 21" "$W/m.c" "$W/b.c" "$W/c.xc" "$W/d.xc"
        line "host-two-xc-main-$state" $host "$h" run_native "190 42" "$W/c.xc" "$W/e.xc" "$W/b.c"
        line "host-c-first-$state" $host "$h" run_native "45 -3" "$W/b.c" "$W/f.cpp"
    fi
    if [ "$host" != x86_64 ]; then
        HOST=${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}
        if [ -n "$HOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" true 2>/dev/null; then
            if [ $state = with ]; then h=$(homefor x86_64); X86LIB=$(rowlib x86_64); else h=$(homewithout x86_64); X86LIB=; fi
            line "x86_64-$state" x86_64 "$h" run_x86 "$want" "$W/a.cpp" "$W/b.c" "$W/c.xc"
            line "x86_64-c-first-$state" x86_64 "$h" run_x86 "45 -3" "$W/b.c" "$W/f.cpp"
        else
            [ $state = without ] && echo "mixed-cxx-main: no x86-64 host reachable, x86_64 skipped"
        fi
    fi
    if command -v wine > /dev/null 2>&1; then
        if [ $state = with ]; then h=$(homefor win64); else h=$(homewithout win64); fi
        line "win64-$state" win64 "$h" run_wine "$want" "$W/a.cpp" "$W/b.c" "$W/c.xc"
    else
        [ $state = without ] && echo "mixed-cxx-main: no wine, win64 skipped"
    fi
done
if ! "$XC" -q --no-runtime-lib -o "$W/two" "$W/m.c" "$W/b.c" "$W/c.xc" "$W/d.xc" > "$W/err" 2>&1; then
    echo "FAIL two xc files, C main: $(grep -m1 -i error "$W/err")"; fail=1
else
    out=$("$W/two" 2>&1); [ "$out" = "190 42 21" ] || { echo "FAIL two xc files, C main: printed '$out'"; fail=1; }
fi
if ! "$XC" -q --no-runtime-lib -o "$W/xm" "$W/c.xc" "$W/e.xc" "$W/b.c" > "$W/err" 2>&1; then
    echo "FAIL two xc files, xc main: $(grep -m1 -i error "$W/err")"; fail=1
else
    out=$("$W/xm" 2>&1); [ "$out" = "190 42" ] || { echo "FAIL two xc files, xc main: printed '$out'"; fail=1; }
fi
[ $fail = 0 ] && echo "mixed-cxx-main: ok" || exit 1
