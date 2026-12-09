#!/bin/bash
# arm9-libc-asm.sh — the arm9 libc functions written in assembly (memcpy,
# memchr, strcmp, strlen) take their C prototypes. Their DWARF has no type and
# no parameters, which read as `void f(void)`, and a call with arguments was
# refused ("'memcpy' takes 0 arguments; 3 given"); UXKit's labels call
# memcpy on arm9. Each compiler in XCCS builds a program calling all four.
#
#   bash tests/driver/arm9-libc-asm.sh       (needs XTC_ARM9_SYSROOT)
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
_root=$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XCCS=${XCCS:-"$ROOT/bin/$XC_PLAT/xcc $ROOT/bin/$XC_PLAT/xcc-xc"}
[ -d "${XTC_ARM9_SYSROOT:-}" ] || { echo "arm9-libc-asm: skipped (no XTC_ARM9_SYSROOT)"; exit 0; }
fail=0
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/str.xc" <<'XC'
#import "Stdio.xc"
i32 main(void)
{
    u8 buf[16];
    u8* s = (u8*)"hello";
    memcpy((pointer)buf, (pointer)s, (u32)6);
    u32 n = strlen(buf);
    i32 c = strcmp(buf, s);
    pointer at = memchr((pointer)buf, (i32)'l', n);
    Stdio.printf("%u %d %d\n", n, c, (i32)((u8*)at - buf));
    return 0;
}
XC
for XCC in $XCCS; do
    [ -x "$XCC" ] || { echo "arm9-libc-asm: $XCC is not built"; exit 2; }
    X=$(basename "$XCC")
    if "$XCC" -H "$ROOT" -q -A arm9 -L "$XTC_ARM9_SYSROOT" -o "$W/str-$X" "$W/str.xc" > "$W/out.txt" 2>&1; then
        echo "arm9-libc-asm: $X ok"
    else
        echo "FAIL [$X]: $(head -c 300 "$W/out.txt")"; fail=1
    fi
done
[ "$fail" = 0 ] && echo "arm9-libc-asm: ok" || echo "arm9-libc-asm: FAILED"
exit $fail
