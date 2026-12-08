#!/bin/sh
# run_uxrsc_preview.sh -- uxrsc-preview: a JSON form rendered to a PNG on AppKit in capture mode (no
# window shown): the pairing form as the desktop's at its own size and as the phone's at 390 x 700,
# each a PNG of the size asked for.  macOS only, and run here: capture mode shows nothing, so it needs
# no GUI Mac (UX_MAC_GUI_HOST is not used).  The tree's Foundation
# (JSONSource) is used: XCC_HOME points at this tree's compiler unless set.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
export XCC_HOME=${XCC_HOME:-"$(cd "$here/../../compiler" && pwd)"}
case "$(uname)" in Darwin) ;; *) echo "== uxrsc-preview: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== uxrsc-preview: building =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" \
    "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" "$here/tools/uxrsc_preview.xc" -Xlinker "$work/libUXAppKit.dylib" \
    -framework Cocoa -framework OpenGL -o "$work/uxrsc-preview" -q
cp "$here/tests/uxrsc/pairing.rsc.json" "$work/"
fail=0
# (the PNG's width and height, from its IHDR)
pngsize() { python3 -I -c 'import struct,sys; b=open(sys.argv[1],"rb").read(24); print("%dx%d" % struct.unpack(">II", b[16:24]) if b[:8]==b"\x89PNG\r\n\x1a\n" else "not-a-png")' "$1"; }
for spec in "desktop - - 400x600" "phone 390 700 390x700"; do
    set -- $spec
    args="--theme $1"
    [ "$2" != - ] && args="$args --width $2 --height $3"
    timeout 60 "$work/uxrsc-preview" "$work/pairing.rsc.json" -o "$work/p-$1.png" $args >/dev/null 2>&1 || true
    got=$([ -f "$work/p-$1.png" ] && pngsize "$work/p-$1.png" || echo none)
    if [ "$got" = "$4" ]; then echo "  ok   $1: a $got PNG"; else echo "  FAIL $1: got $got, wanted $4"; fail=1; fi
done
[ $fail = 0 ] || { echo "== uxrsc-preview: FAIL =="; exit 1; }
echo "== uxrsc-preview: OK =="
