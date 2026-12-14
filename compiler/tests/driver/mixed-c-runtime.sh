#!/bin/bash
# mixed-c-runtime.sh — an xc file and a C file built in one command, linked
# without a shared libRuntime, have one runtime (#1555). Each object a
# several-source build made (the xc file, and the C file's xcc half with its
# lifted loop) used to carry a runtime of its own, pruned to what it used;
# the link kept one of each class table, and the C file's par block called
# through the xc file's slots (Log.warning with its own name), then crashed.
# Without a shared runtime the C file is now compiled whole by clang. Built
# with --no-runtime-lib here, and for win64 (which has no shared runtime) run
# under Wine where it is installed.
#
#   bash tests/driver/mixed-c-runtime.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang > /dev/null 2>&1 || { echo "mixed-c-runtime: no clang, skipped"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/fill.c" <<'C'
/* a loop xcc lifts to a par block: every element set, nothing read */
void fillrow(short *a, int from, int to)
{
    int i;
    for (i = from; i <= to; i++) { a[i] = 23; }
}
C
cat > "$W/main.xc" <<'XC'
#import "Stdio.xc"
void fillrow(i16* a, i32 from, i32 to);
pointer calloc(u64 n, u64 size);
i32 main(void)
{
    i16* a = (i16*)calloc((u64)100000, (u64)2);
    fillrow(a, 1, 99999);
    i32 s = 0;
    for (i32 i = 0; i < 100000; i++) : serial
        s = s + (i32)a[i];
    Stdio.printf("%d\n", s);
    return 0;
}
XC
want=2299977
fail=0
if ! "$XC" -q -O2 --no-runtime-lib -o "$W/host" "$W/main.xc" "$W/fill.c" > "$W/err" 2>&1; then
    echo "FAIL host build: $(grep -m1 -i error "$W/err")"; fail=1
else
    out=$("$W/host" 2>&1); [ "$out" = "$want" ] || { echo "FAIL host: printed '$out'"; fail=1; }
fi
if command -v wine > /dev/null 2>&1; then
    if ! "$XC" -q -O2 -A win64 -o "$W/w.exe" "$W/main.xc" "$W/fill.c" > "$W/err" 2>&1; then
        # A host without win64's C headers cannot build the C file for it.
        if grep -q "needs that target's C headers" "$W/err"; then
            echo "mixed-c-runtime: no win64 C headers on this host, win64 skipped"
        else
            echo "FAIL win64 build: $(grep -m1 -i error "$W/err")"; fail=1
        fi
    else
        out=$(WINEPREFIX="${WINEPREFIX:-$HOME/.wine-gates}" WINEDLLOVERRIDES="winedbg.exe=d" timeout 120 wine "$W/w.exe" 2>/dev/null | tr -d '\r')
        [ "$out" = "$want" ] || { echo "FAIL win64: printed '$out'"; fail=1; }
    fi
else
    echo "mixed-c-runtime: no wine, win64 skipped"
fi
[ $fail = 0 ] && echo "mixed-c-runtime: ok" || exit 1
