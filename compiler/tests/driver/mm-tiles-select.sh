#!/bin/bash
# mm-tiles-select.sh — on arm64 macOS ___xt_mm_tiles answers through the
# matrix kernel selection in every object, also one that calls no kernel
# (libRuntime's blocking driver, which is handed the kernel by address).
# Such an object carries a quiet copy of the selection: the same choice, no
# notes (the program's own copy says them). On arm64 Linux there is nothing to
# choose and the tiles are NEON's. Both compilers, the same assembly.
#     bash tests/driver/mm-tiles-select.sh
cd "$(dirname "$0")/../.."
W=$(mktemp -d /tmp/mm-tiles.XXXX)
trap 'rm -rf "$W"' EXIT
printf 'u64 __xt_mm_tiles(u32 t);\nu64 tq(u32 t) { return __xt_mm_tiles(t); }\n' > "$W/t.xc"
printf 'u64 __xt_mm_tiles(u32 t);\ni32 main(void) { return (i32)(__xt_mm_tiles((u32)1) & (u64)255); }\n' > "$W/m.xc"
rc=0
for c in xcc xcc-xc; do
    B=bin/osx/$c; [ -x "$B" ] || B=bin/linux/$c; [ -x "$B" ] || continue
    "$B" -q -H . -A arm64-macos -c -S -o "$W/$c.mac.s" "$W/t.xc" || { echo "FAIL mm-tiles-select: $c arm64-macos does not build"; rc=1; continue; }
    grep -q '^___xt_mm_select:' "$W/$c.mac.s" || { echo "FAIL mm-tiles-select: $c arm64-macos: no selection behind ___xt_mm_tiles"; rc=1; }
    grep -q '___xt_mm_note_' "$W/$c.mac.s" && grep -q 'adrp x1, ___xt_mm_note_' "$W/$c.mac.s" && { echo "FAIL mm-tiles-select: $c arm64-macos: the quiet selection says notes"; rc=1; }
    "$B" -q -H . -A arm64-linux -S -o "$W/$c.linux.s" "$W/m.xc" || { echo "FAIL mm-tiles-select: $c arm64-linux does not build"; rc=1; continue; }
    grep -q 'xt_mm_select' "$W/$c.linux.s" && { echo "FAIL mm-tiles-select: $c arm64-linux has a selection"; rc=1; }
done
if [ -f "$W/xcc.mac.s" ] && [ -f "$W/xcc-xc.mac.s" ]; then
    cmp -s "$W/xcc.mac.s" "$W/xcc-xc.mac.s" || { echo "FAIL mm-tiles-select: the two compilers' arm64-macos assembly differs"; rc=1; }
fi
[ $rc = 0 ] && echo "mm-tiles-select: ok"
exit $rc
