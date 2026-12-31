#!/bin/bash
# sinit-relro.sh — a program built as objects with --shared-runtime and
# linked by gcc with its defaults (-z relro, PIE) runs its classes' static
# initialisers (#2155). A class's __sinit_ flag, used by the program and
# defined in libRuntime.so, comes to the program as a copy relocation. The
# linker puts the copy in a section like the one the library's .dynsym says
# holds the symbol, and makes it the size .dynsym gives: index 1 (.dynsym
# itself) and size 0 put it in .data.rel.ro, read-only by the time xt_sinit
# wrote it, and the program died on its first use of such a class.
#
# x86-64 Linux with gcc and the host's libRuntime.so; skipped elsewhere. The
# shipped driver, which has --shared-runtime.
#
#   bash tests/driver/sinit-relro.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != Linux ] || [ "$(uname -m)" != x86_64 ] || ! command -v gcc >/dev/null; then
    echo "--- sinit-relro: skipped (x86-64 Linux with gcc only) ---"; exit 0
fi
RT=support/runtime-lib/x86_64-linux
[ -f $RT/libRuntime.so ] || { echo "--- sinit-relro: skipped (no $RT/libRuntime.so: make runtime-libs) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
F=tests/fixtures/static_init_once
# The library says where the flags are: a writable section, and a size.
line=$(readelf -W --dyn-syms $RT/libRuntime.so | awk '$8 == "__sinit_Stdio"')
ndx=$(echo "$line" | awk '{print $7}'); size=$(echo "$line" | awk '{print $3}')
sec=$(readelf -W -S $RT/libRuntime.so | sed -n "s/^ *\[ *$ndx\] \([^ ]*\) .*/\1/p")
case "$sec" in
    .data|.bss) ;;
    *) echo "FAIL sinit-relro: libRuntime.so's .dynsym puts __sinit_Stdio in section $ndx ($sec), not .data or .bss"; fail=1 ;;
esac
[ "${size:-0}" -gt 0 ] 2>/dev/null || { echo "FAIL sinit-relro: libRuntime.so's .dynsym gives __sinit_Stdio size ${size:-?}"; fail=1; }
for XC in bin/linux/xcc-xc; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    if ! "$XC" -q -O2 -H . -c --shared-runtime -o "$W/p.o" $F.xc > "$W/build" 2>&1; then
        echo "FAIL sinit-relro: $C -c --shared-runtime does not build $F.xc"; head -3 "$W/build"; fail=1; continue
    fi
    if ! gcc -o "$W/p" "$W/p.o" -L$RT -lRuntime -Wl,-rpath,"$PWD/$RT" > "$W/link" 2>&1; then
        echo "FAIL sinit-relro: gcc does not link $C's object"; grep -v "warning" "$W/link" | head -3; fail=1; continue
    fi
    "$W/p" > "$W/out" 2>&1
    rc=$?
    if [ $rc != 0 ] || ! cmp -s "$W/out" $F.expected.out; then
        echo "FAIL sinit-relro: $C's object linked by gcc: exit $rc, output differs from $F.expected.out"; head -5 "$W/out"; fail=1
    fi
done
[ $fail = 0 ] && echo "sinit-relro: ok"
exit $fail
