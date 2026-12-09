#!/bin/bash
# coff-reloc-overflow.sh — a win64 object whose .text needs more than 65535
# relocations (#1209). COFF holds a section's relocation count in 16 bits; past
# that the count field is $FFFF, the section is flagged
# IMAGE_SCN_LNK_NRELOC_OVFL ($01000000), and the first relocation record holds
# the real count, itself included. The count was truncated instead, and the
# link left the rest of the references unpatched (`lea r, [rip+0]`): a large
# program crashed at its first such load.
#
# The object here has 70 functions that each load a global 1000 times at -O0.
# The check reads the .text header of the object (count $FFFF, the flag set,
# the first record's count), links the object with a second one, and runs the
# program under wine where there is one: it prints the sum, 70000.
#
#   bash tests/driver/coff-reloc-overflow.sh       (XCCS: the compilers to check)
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XCCS=${XCCS:-"$ROOT/bin/$XC_PLAT/xcc $ROOT/bin/$XC_PLAT/xcc-xc"}
fail=0
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cd "$W" || exit 1
{
    echo 'u32 g = (u32)1;'
    for f in $(seq 0 69); do
        echo "u32 f$f(void)"
        echo "{"
        echo "    u32 t = (u32)0;"
        for k in $(seq 1 1000); do echo "    t = t + g;"; done
        echo "    return t;"
        echo "}"
    done
} > many.xc
{
    echo '#import "Stdio.xc"'
    for f in $(seq 0 69); do echo "u32 f$f(void);"; done
    echo 'i32 main(void)'
    echo '{'
    echo '    u32 s = (u32)0;'
    for f in $(seq 0 69); do echo "    s = s + f$f();"; done
    echo '    Stdio.printf("%u\n", s);'
    echo '    return 0;'
    echo '}'
} > main.xc

# The .text section header of a COFF object: "<nreloc> <characteristics>
# <first record's VirtualAddress>", all decimal.
text_header() {
    python3 - "$1" <<'PY'
import struct, sys
d = open(sys.argv[1], 'rb').read()
nsect = struct.unpack_from('<H', d, 2)[0]
for i in range(nsect):
    s = 20 + 40 * i
    if d[s:s + 8].rstrip(b'\0') == b'.text':
        rel, = struct.unpack_from('<I', d, s + 24)
        nrel, = struct.unpack_from('<H', d, s + 32)
        chars, = struct.unpack_from('<I', d, s + 36)
        first, = struct.unpack_from('<I', d, rel) if rel else (0,)
        print(nrel, chars, first)
PY
}

for XCC in $XCCS; do
    [ -x "$XCC" ] || { echo "coff-reloc-overflow: $XCC is not built"; exit 2; }
    X=$(basename "$XCC")
    rm -f many.o main.o big.exe
    "$XCC" -H "$ROOT" -q -A win64 -O0 -c -o many.o many.xc > out.txt 2>&1 || { echo "FAIL [$X]: -c many.xc: $(head -c 300 out.txt)"; fail=1; continue; }
    read -r nrel chars first <<< "$(text_header many.o)"
    [ "$nrel" = 65535 ] || { echo "FAIL [$X]: .text NumberOfRelocations is $nrel, want 65535"; fail=1; }
    [ $(( chars & 0x01000000 )) != 0 ] || { echo "FAIL [$X]: .text lacks IMAGE_SCN_LNK_NRELOC_OVFL ($chars)"; fail=1; }
    [ "${first:-0}" -gt 65536 ] || { echo "FAIL [$X]: the first relocation's count is ${first:-none}"; fail=1; }
    "$XCC" -H "$ROOT" -q -A win64 -O0 -c -o main.o main.xc > out.txt 2>&1 || { echo "FAIL [$X]: -c main.xc: $(head -c 300 out.txt)"; fail=1; continue; }
    "$XCC" -H "$ROOT" -q -A win64 -o big.exe main.o many.o > out.txt 2>&1 || { echo "FAIL [$X]: link: $(head -c 300 out.txt)"; fail=1; continue; }
    if command -v wine > /dev/null 2>&1; then
        got=$(WINEDLLOVERRIDES="winedbg.exe=d;${WINEDLLOVERRIDES:-}" WINEDEBUG=-all wine ./big.exe 2> /dev/null | tr -d '\r')
        [ "$got" = 70000 ] || { echo "FAIL [$X]: the program printed '$got', want 70000"; fail=1; }
    else
        echo "note [$X]: no wine, the program was linked but not run"
    fi
    [ "$fail" = 0 ] && echo "coff-reloc-overflow: $X ok ($(( first - 1 )) relocations in .text)"
done
[ "$fail" = 0 ] && echo "coff-reloc-overflow: ok" || echo "coff-reloc-overflow: FAILED"
exit $fail
