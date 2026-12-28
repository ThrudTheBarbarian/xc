#!/bin/bash
# static-field-lib.sh — a library's public static field, used by a client as
# Class.field (#1991): the client reads it, assigns it, steps it and takes its
# address, and the library's own methods see the same variable. An internal
# static stays the library's. The host row.
#
#   bash tests/driver/static-field-lib.sh        (XC= another driver)
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) ARCH=arm64; EXT=dylib ;;
    Linux-x86_64) ARCH=x86_64; EXT=so ;;
    Linux-aarch64) ARCH=linux-arm64; EXT=so ;;
    *) echo "static-field-lib: skipped (no host row)"; exit 0 ;;
esac
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
mkdir -p "$W/3p/hits/$ARCH"
cat > "$W/hits.xc" <<'XC'
class Hits
{
    public static u32 count;
    internal static u32 secret;
    static void bump(void) { count = count + (u32)1; secret = secret + (u32)1; }
    static u32 get(void) { return count; }
}
XC
"$XC" -q --emit-lib -o "$W/3p/hits/$ARCH/libhits.$EXT" "$W/hits.xc" > "$W/lib.log" 2>&1 \
    || { echo "FAIL static-field-lib: the library does not build"; head -3 "$W/lib.log"; exit 1; }
cat > "$W/main.xc" <<'XC'
#import <hits>
#import "Stdio.xc"
i32 main(void)
{
    Hits.count = (u32)5;
    Hits.bump();
    Hits.count += (u32)8;
    Hits.count++;
    u32* p = &Hits.count;
    *p = *p + (u32)1;
    Stdio.printf("%u %u\n", Hits.count, Hits.get());
    return 0;
}
XC
XCC_3P="$W/3p" "$XC" -q -o "$W/a" "$W/main.xc" > "$W/a.log" 2>&1 \
    || { echo "FAIL static-field-lib: the client does not build"; head -3 "$W/a.log"; exit 1; }
out=$("$W/a" 2>&1); [ "$out" = "16 16" ] || { echo "FAIL static-field-lib: printed '$out', want '16 16'"; fail=1; }
printf '#import <hits>\ni32 main(void) { return (i32)Hits.secret; }\n' > "$W/bad.xc"
if XCC_3P="$W/3p" "$XC" -q -o "$W/b" "$W/bad.xc" > "$W/b.log" 2>&1; then
    echo "FAIL static-field-lib: a client used the library's internal static"; fail=1
fi
[ $fail = 0 ] && echo "static-field-lib: ok" || exit 1
