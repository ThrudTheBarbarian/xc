#!/bin/sh
# run_graphlayout.sh -- UXGraphLayout and UXSequenceLayout (test_graphlayout.xc), headless: built for
# this machine, for wasm32 (under node) and for win64 (under Wine), when those are present.  Each must
# pass, and their DUMP lines (every position, route and box) must be the same byte for byte.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
legs=""

echo "== graphlayout: this machine =="
"$xcc" -I "$here" "$here/test_graphlayout.xc" -o "$work/tg" -q
"$work/tg" > "$work/host.txt" || true
grep -v '^DUMP' "$work/host.txt" | tail -3
grep -q '^PASS' "$work/host.txt" || { echo "== graphlayout: FAIL (this machine) =="; fail=1; }
grep '^DUMP' "$work/host.txt" > "$work/host.dump"
legs="host"

if command -v node >/dev/null 2>&1; then
    echo "== graphlayout: wasm32 =="
    "$xcc" -A wasm32 -I "$here" "$here/test_graphlayout.xc" -o "$work/tg_w" -q
    node "$work/tg_w.js" > "$work/wasm.txt" || true
    grep -q '^PASS' "$work/wasm.txt" || { echo "== graphlayout: FAIL (wasm32) =="; grep FAIL "$work/wasm.txt" | head -5; fail=1; }
    grep '^DUMP' "$work/wasm.txt" > "$work/wasm.dump"
    if cmp -s "$work/host.dump" "$work/wasm.dump"; then legs="$legs wasm32"; else echo "== graphlayout: wasm32 differs =="; diff "$work/host.dump" "$work/wasm.dump" | head -5; fail=1; fi
fi

if command -v wine >/dev/null 2>&1; then
    echo "== graphlayout: win64 (Wine) =="
    "$xcc" -A win64 -I "$here" "$here/test_graphlayout.xc" -o "$work/tg.exe" -q
    WINEDLLOVERRIDES="winedbg.exe=d" wine "$work/tg.exe" 2>/dev/null | tr -d '\r' > "$work/win.txt" || true
    grep -q '^PASS' "$work/win.txt" || { echo "== graphlayout: FAIL (win64) =="; grep FAIL "$work/win.txt" | head -5; fail=1; }
    grep '^DUMP' "$work/win.txt" > "$work/win.dump"
    if cmp -s "$work/host.dump" "$work/win.dump"; then legs="$legs win64"; else echo "== graphlayout: win64 differs =="; diff "$work/host.dump" "$work/win.dump" | head -5; fail=1; fi
fi

echo "== graphlayout: $(wc -l < "$work/host.dump" | tr -d ' ') DUMP lines, identical on: $legs =="
[ $fail -eq 0 ] || { echo "== graphlayout: FAILED =="; exit 1; }
echo "== graphlayout: OK =="
