#!/bin/bash
# c-runtime-support.sh — a C program whose loop is lifted links the target's
# libRuntimeSupport (#278): the par runtime and the standard library it uses,
# prebuilt, so the program defines none of the Foundation classes (no String$,
# Array$, Number$ code of its own), loads that one runtime library and not
# libRuntime as well, and gives clang's answer. So does a C object (-c,
# #1782), whose program loads one runtime library linked with C objects or
# with an xc one. Skipped where there is no clang or the host target has no
# libRuntimeSupport built.
#
#   bash tests/driver/c-runtime-support.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
clang --version > /dev/null 2>&1 || { echo "--- c-runtime-support: skipped (no clang) ---"; exit 0; }
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) ROW=arm64-macos; EXT=dylib ;;
    Linux-x86_64) ROW=x86_64-linux; EXT=so ;;
    Linux-aarch64) ROW=arm64-linux; EXT=so ;;
    *) echo "--- c-runtime-support: skipped (host) ---"; exit 0 ;;
esac
[ -f "support/runtime-lib/$ROW/libRuntimeSupport.$EXT" ] || { echo "--- c-runtime-support: skipped (no libRuntimeSupport for $ROW) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
cat > "$W/lift.c" <<'C'
#include <stdio.h>
#define N 1000000
double a[N], b[N];
int main(void)
{
    for (int i = 0; i < N; i++)
        b[i] = i * 0.5;
    for (int i = 0; i < N; i++)
        a[i] = 3.0 * b[i] + 1.0;
    double t = 0;
    for (int i = 0; i < N; i++)
        t += a[i];
    printf("%.1f\n", t);
    return 0;
}
C
clang -O2 -w -o "$W/ref" "$W/lift.c" || { echo "FAIL c-runtime-support: clang does not build lift.c"; exit 1; }
want=$("$W/ref")
"$XC" -q -O2 -H . -o "$W/lift" "$W/lift.c" > "$W/b" 2>&1 || { echo "FAIL c-runtime-support: lift.c does not build"; head -5 "$W/b"; exit 1; }
got=$(XC_PAR=cpu "$W/lift" 2>&1)
[ "$got" = "$want" ] && echo "  ok: lift gives clang's answer ($got)" || { echo "  FAIL: lift gives '$got', clang's '$want'"; fail=1; }
# Foundation code the program defines itself (T/t: text): none.
own=$(nm "$W/lift" 2>/dev/null | grep -E ' [Tt] ' | grep -cE ' _?(String|Array|Number|Map)\$')
[ "$own" = 0 ] && echo "  ok: lift defines no Foundation code" || { echo "  FAIL: lift defines $own Foundation function(s)"; nm "$W/lift" | grep -E ' [Tt] ' | grep -E ' _?(String|Array|Number|Map)\$' | head -3; fail=1; }
if [ "$PLAT" = osx ]; then libs=$(otool -L "$W/lift" | tail -n +2); else libs=$(readelf -d "$W/lift" | grep NEEDED); fi
echo "$libs" | grep -q "libRuntimeSupport\.$EXT" && echo "  ok: lift loads libRuntimeSupport" || { echo "  FAIL: lift does not load libRuntimeSupport"; fail=1; }
echo "$libs" | grep -q "libRuntime\.$EXT" && { echo "  FAIL: lift loads libRuntime as well"; fail=1; } || echo "  ok: lift loads no libRuntime beside it"
n=$(echo "$libs" | grep -c "libRuntimeSupport\.$EXT")
[ "$n" = 1 ] || { echo "  FAIL: lift loads libRuntimeSupport $n times"; fail=1; }
# …and carries no object runtime of its own: the library's is the one
# (two kept apart what each other set: the registry the heap fills and
# Par.spanOf reads, the threads flag). nm reads nothing from an arm64-linux
# image, so there the dynamic symbols say it: _xtc_alloc_object imported.
if nm "$W/lift" 2>/dev/null | grep -q .; then
    nm "$W/lift" | grep -qE ' [Tt] _?_xtc_alloc_object$' && { echo "  FAIL: lift carries its own object runtime"; fail=1; } \
        || echo "  ok: lift carries no object runtime of its own"
elif command -v readelf > /dev/null 2>&1; then
    readelf --use-dynamic -s -W "$W/lift" 2>/dev/null | grep -qE ' UND _xtc_alloc_object$' \
        && echo "  ok: lift carries no object runtime of its own" || { echo "  FAIL: lift carries its own object runtime"; fail=1; }
fi
# Its loops still run as blocks.
"$XC" -q -O2 -H . -Wpar-auto -o "$W/lift2" "$W/lift.c" > "$W/w" 2>&1
grep -q "became a 'par' block" "$W/w" && echo "  ok: lift's loops are lifted" || { echo "  FAIL: lift's loops were not lifted"; head -3 "$W/w"; fail=1; }
# -c (#1782): an object takes it too. It defines its own code and its lifted
# loops, none of the Foundation classes; C objects linked alone load
# libRuntimeSupport, and with an xc object (which takes libRuntime) libRuntime
# alone, which serves both: one object runtime either way.
sed 's/^int main(void)$/double work(void)/; s/^    printf.*$/    return t;/; /^    return 0;$/d' "$W/lift.c" > "$W/work.c"
printf '#include <stdio.h>\ndouble work(void);\nint main(void)\n{\n    printf("%%.1f\\n", work());\n    return 0;\n}\n' > "$W/callmain.c"
cat > "$W/xmain.xc" <<'XC'
#import "Stdio.xc"
f64 work(void);
i32 main(void)
    {
    Stdio.printf("%.1f\n", work());
    return 0;
    }
XC
loads() { if [ "$PLAT" = osx ]; then otool -L "$1" | tail -n +2; else readelf -d "$1" | grep NEEDED; fi; }
if "$XC" -q -O2 -H . -c -o "$W/work.o" "$W/work.c" > "$W/ob" 2>&1 \
   && "$XC" -q -O2 -H . -c -o "$W/callmain.o" "$W/callmain.c" >> "$W/ob" 2>&1 \
   && "$XC" -q -O2 -H . -c -o "$W/xmain.o" "$W/xmain.xc" >> "$W/ob" 2>&1; then
    wo=$(nm "$W/work.o" 2>/dev/null | grep -E ' [Tt] ' | grep -cE ' _?(String|Array|Number|Map)\$')
    [ "$wo" = 0 ] && echo "  ok: work.o defines no Foundation code" || { echo "  FAIL: work.o defines $wo Foundation function(s)"; fail=1; }
    if "$XC" -q -O2 -H . -o "$W/cobj" "$W/callmain.o" "$W/work.o" > "$W/lb" 2>&1; then
        g=$(XC_PAR=cpu "$W/cobj" 2>&1)
        [ "$g" = "$want" ] && echo "  ok: the C objects' program gives clang's answer" || { echo "  FAIL: the C objects' program gives '$g'"; fail=1; }
        cl=$(loads "$W/cobj")
        { echo "$cl" | grep -q "libRuntimeSupport\.$EXT" && ! echo "$cl" | grep -q "libRuntime\.$EXT"; } \
            && echo "  ok: the C objects' program loads libRuntimeSupport alone" || { echo "  FAIL: the C objects' program loads: $(echo $cl)"; fail=1; }
    else
        echo "  FAIL: the C objects do not link"; head -3 "$W/lb"; fail=1
    fi
    if "$XC" -q -O2 -H . -o "$W/xobj" "$W/xmain.o" "$W/work.o" > "$W/lb" 2>&1; then
        g=$(XC_PAR=cpu "$W/xobj" 2>&1)
        [ "$g" = "$want" ] && echo "  ok: xmain.o with work.o gives clang's answer" || { echo "  FAIL: xmain.o with work.o gives '$g'"; fail=1; }
        xl=$(loads "$W/xobj")
        { echo "$xl" | grep -q "libRuntime\.$EXT" && ! echo "$xl" | grep -q "libRuntimeSupport\.$EXT"; } \
            && echo "  ok: xmain.o with work.o loads libRuntime alone" || { echo "  FAIL: xmain.o with work.o loads: $(echo $xl)"; fail=1; }
    else
        echo "  FAIL: xmain.o and work.o do not link"; head -3 "$W/lb"; fail=1
    fi
else
    echo "  FAIL: the objects do not compile"; head -3 "$W/ob"; fail=1
fi
# A C program that links an xc library (which itself links libRuntime) keeps
# libRuntime and does not load libRuntimeSupport: one object runtime.
mkdir -p "$W/lib"
cat > "$W/Adder.xc" <<'XC'
#import "Foundation.xc"
i32 xcAdd(i32 a, i32 b)
    {
    String* s = String.withFormat("%d", a + b);
    return (i32)s.byteLength() + a + b;
    }
XC
cat > "$W/use.c" <<'C'
#include <stdio.h>
int xcAdd(int a, int b);
#define N 1000000
double a[N];
int main(void)
{
    for (int i = 0; i < N; i++) a[i] = i * 2.0;
    double t = 0;
    for (int i = 0; i < N; i++) t += a[i];
    printf("%d %.1f\n", xcAdd(40, 2), t);
    return 0;
}
C
if "$XC" -q -O2 -H . --emit-lib -o "$W/lib/libAdder.$EXT" "$W/Adder.xc" > "$W/lb" 2>&1 \
   && "$XC" -q -O2 -H . -L "$W/lib" -lAdder -o "$W/use" "$W/use.c" > "$W/ub" 2>&1; then
    if [ "$PLAT" = osx ]; then ul=$(otool -L "$W/use" | tail -n +2); else ul=$(readelf -d "$W/use" | grep NEEDED); fi
    echo "$ul" | grep -q "libRuntimeSupport" && { echo "  FAIL: use (links an xc library) loads libRuntimeSupport"; fail=1; } \
        || echo "  ok: use (links an xc library) keeps libRuntime alone"
    ug=$(DYLD_LIBRARY_PATH="$W/lib" LD_LIBRARY_PATH="$W/lib" "$W/use" 2>&1)
    [ "$ug" = "44 999999000000.0" ] && echo "  ok: use gives its answer" || { echo "  FAIL: use gives '$ug'"; fail=1; }
    # …and as an object (#1782), compiled for libRuntimeSupport: the link
    # takes libRuntime alone, which serves it too.
    if "$XC" -q -O2 -H . -c -o "$W/use.o" "$W/use.c" > "$W/ub" 2>&1 \
       && "$XC" -q -O2 -H . -L "$W/lib" -lAdder -o "$W/useo" "$W/use.o" >> "$W/ub" 2>&1; then
        if [ "$PLAT" = osx ]; then ol=$(otool -L "$W/useo" | tail -n +2); else ol=$(readelf -d "$W/useo" | grep NEEDED); fi
        { echo "$ol" | grep -q "libRuntime\.$EXT" && ! echo "$ol" | grep -q "libRuntimeSupport"; } \
            && echo "  ok: use.o (links an xc library) loads libRuntime alone" || { echo "  FAIL: use.o (links an xc library) loads: $(echo $ol)"; fail=1; }
        og=$(DYLD_LIBRARY_PATH="$W/lib" LD_LIBRARY_PATH="$W/lib" "$W/useo" 2>&1)
        [ "$og" = "44 999999000000.0" ] && echo "  ok: use.o gives its answer" || { echo "  FAIL: use.o gives '$og'"; fail=1; }
    else
        echo "  FAIL: use.c as an object does not build or link with the xc library"; head -3 "$W/ub"; fail=1
    fi
else
    echo "  FAIL: the xc library or its C client does not build"; head -3 "$W/lb" "$W/ub"; fail=1
fi
# A C++ program takes the same path.
if clang++ --version > /dev/null 2>&1; then
    sed 's/#include <stdio.h>/#include <cstdio>/' "$W/lift.c" > "$W/lift.cpp"
    clang++ -O2 -w -o "$W/refpp" "$W/lift.cpp"
    if "$XC" -q -O2 -H . -o "$W/liftpp" "$W/lift.cpp" > "$W/pb" 2>&1; then
        pg=$("$W/liftpp" 2>&1); pw=$("$W/refpp")
        [ "$pg" = "$pw" ] && echo "  ok: lift.cpp gives clang++'s answer" || { echo "  FAIL: lift.cpp gives '$pg', clang++'s '$pw'"; fail=1; }
        if [ "$PLAT" = osx ]; then pl=$(otool -L "$W/liftpp" | tail -n +2); else pl=$(readelf -d "$W/liftpp" | grep NEEDED); fi
        echo "$pl" | grep -q "libRuntime\.$EXT" && { echo "  FAIL: lift.cpp loads libRuntime"; fail=1; } || echo "  ok: lift.cpp loads no libRuntime"
        po=$(nm "$W/liftpp" 2>/dev/null | grep -E ' [Tt] ' | grep -cE ' _?(String|Array|Number|Map)\$')
        [ "$po" = 0 ] && echo "  ok: lift.cpp defines no Foundation code" || { echo "  FAIL: lift.cpp defines $po Foundation function(s)"; fail=1; }
    else
        echo "  FAIL: lift.cpp does not build"; head -3 "$W/pb"; fail=1
    fi
fi
echo "--- c-runtime-support: $([ $fail = 0 ] && echo pass || echo FAIL) ---"
exit $fail
