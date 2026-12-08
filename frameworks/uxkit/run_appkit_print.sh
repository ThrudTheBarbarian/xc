#!/bin/sh
# run_appkit_print.sh -- UXPrint on AppKit: an HTML page and a drawn view through the system's print
# operation, saved as PDFs (no dialog), read back (PDFKit); a canary port the page names must hear
# nothing.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-print: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d)
canary=8975
mkdir "$work/canary"
( cd "$work/canary" && exec python3 -I -m http.server $canary --bind 127.0.0.1 ) >"$work/canary.log" 2>&1 &
CAN=$!
trap 'kill $CAN 2>/dev/null; rm -rf "$work"' EXIT
echo "== appkit-print: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_appkit_print.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_print" -q
echo "== appkit-print: running =="
got=$(UX_PRINT_DIR="$work" timeout 60 "$work/test_appkit_print" 2>/dev/null) || true
printf '%s\n' "$got"
fail=0
printf '%s\n' "$got" | grep -q '^PASS' || fail=1
if grep -q 'GET\|POST\|HEAD' "$work/canary.log"; then
    echo "  FAIL printing reached the network:"; sed 's/^/    /' "$work/canary.log"; fail=1
else
    echo "  ok   nothing reached the network"
fi
[ $fail = 0 ] || { echo "== appkit-print: FAIL =="; exit 1; }
echo "== appkit-print: OK =="
