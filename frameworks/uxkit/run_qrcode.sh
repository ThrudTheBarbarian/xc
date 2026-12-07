#!/bin/sh
# run_qrcode.sh -- UXQRCode and UXQRView: their own checks (the view drawn on AppKit headless), then every
# code the test printed -- the codes, and the view's pixels read back -- written as a PNG and decoded by a
# reader that is not ours, Core Image's QR detector, which must give back the text.  macOS only.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== qrcode: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== qrcode: building =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" \
    "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" "$here/test_qrcode.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL \
    -o "$work/test_qrcode" -q
out=$(ux_mac_run -t 60 "$work/test_qrcode")
printf '%s\n' "$out" | grep -E '^(  ok|  FAIL|PASS|FAIL)'
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== qrcode: FAIL =="; exit 1; }
cc -fobjc-arc "$here/tools/qr/qr_read.m" -framework Foundation -framework CoreImage -o "$work/qr_read"
printf '%s\n' "$out" | python3 -I "$here/tools/qr/qr_png.py" "$work" > "$work/list"
fails=0
while IFS="$(printf '\t')" read -r f want; do
    got=$("$work/qr_read" "$f")
    if [ "$got" = "$want" ]; then echo "  ok   read back: $(printf '%s' "$want" | cut -c1-40)"; else echo "  FAIL read back: got '$got'"; fails=$((fails + 1)); fi
done < "$work/list"
[ "$fails" -eq 0 ] || { echo "== qrcode: FAIL =="; exit 1; }
echo "== qrcode: OK =="
