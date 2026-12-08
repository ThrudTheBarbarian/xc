#!/bin/sh
# run_win32_label_style.sh -- the `win32-label-style` gate: UXLabel.setWraps and setTextStyle where
# Win32 draws labels itself (GDI), under Wine: the snapshot's ink shows several lines for a wrapping
# label and a taller title.  UX_LABEL_SHOT=<png> keeps the picture.  Skips without wine.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
command -v wine >/dev/null 2>&1 || { echo "== win32-label-style: skipped (wine absent) =="; exit 0; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/test_label_style.exe" "$here/test_win32_label_style.xc" -q
(cd "$work" && WINEPREFIX=${WINEPREFIX:-$HOME/.wine-gates} WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 60 wine test_label_style.exe >"$work/out.txt" 2>/dev/null) || true
cat "$work/out.txt" | tr -d '\r'
grep -aq '^PASS' "$work/out.txt" || { echo "== win32-label-style: FAILED =="; exit 1; }
echo "== win32-label-style: OK =="
