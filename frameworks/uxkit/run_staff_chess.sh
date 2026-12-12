#!/bin/sh
# run_staff_chess.sh -- UXScore and UXChessBoardView (test_staff_chess.xc): the ABC read and laid out,
# FEN, the board's input, and the drawings as images and SVGs.  Built and run here, for win64 under
# Wine, for wasm32 under node and for x86-64 Linux on UX_LINUX_HOST (or XTC_LINUX_HOST); every
# target's output must be the same bytes as this machine's, the drawings' hashes included.  A target
# whose tool or host is missing is skipped and says so.
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel 2>/dev/null || true)
[ -f "$root/tools/build-env.sh" ] && . "$root/tools/build-env.sh"
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
echo "== staff-chess: here =="
"$xcc" -I "$here" "$here/test_staff_chess.xc" -o "$work/t" -q
"$work/t" > "$work/host.out" || true
grep -E "FAIL|PASS" "$work/host.out" | tail -3
grep -q '^PASS' "$work/host.out" || { echo "== staff-chess: FAILED (here) =="; exit 1; }
same() { # $1 name, $2 file
    if cmp -s "$work/host.out" "$2"; then echo "== staff-chess: $1: the same bytes as here =="
    else echo "== staff-chess: $1: DIFFERS =="; diff "$work/host.out" "$2" | head -10; fail=1; fi
}
if command -v wine >/dev/null 2>&1; then
    "$xcc" -A win64 -I "$here" "$here/test_staff_chess.xc" -o "$work/t.exe" -q
    WINEDLLOVERRIDES="winedbg.exe=d" wine "$work/t.exe" 2>/dev/null | tr -d '\r' > "$work/win64.out" || true
    same "win64 (Wine)" "$work/win64.out"
else
    echo "== staff-chess: win64 skipped (no wine) =="
fi
if command -v node >/dev/null 2>&1; then
    "$xcc" -A wasm32 -I "$here" "$here/test_staff_chess.xc" -o "$work/tw" -q
    node "$work/tw.js" > "$work/wasm.out" 2>/dev/null || true
    same "wasm32 (node)" "$work/wasm.out"
else
    echo "== staff-chess: wasm32 skipped (no node) =="
fi
host=${UX_LINUX_HOST:-${XTC_LINUX_HOST:-}}
if [ -n "$host" ]; then
    load=$(ssh -o ConnectTimeout=8 "$host" 'cut -d" " -f1 /proc/loadavg' 2>/dev/null | cut -d. -f1)
    if [ -n "$load" ] && [ "$load" -lt 10 ]; then
        "$xcc" -A x86_64 -static -I "$here" "$here/test_staff_chess.xc" -o "$work/tl" -q
        scp -q "$work/tl" "$host:/tmp/staff_chess_$$" && ssh "$host" "/tmp/staff_chess_$$; rm -f /tmp/staff_chess_$$" > "$work/linux.out" 2>/dev/null || true
        same "x86-64 Linux" "$work/linux.out"
    else
        echo "== staff-chess: x86-64 Linux skipped (its load is ${load:-unknown}, 10 or more) =="
    fi
else
    echo "== staff-chess: x86-64 Linux skipped (no UX_LINUX_HOST or XTC_LINUX_HOST) =="
fi
[ $fail -eq 0 ] || { echo "== staff-chess: FAILED =="; exit 1; }
echo "== staff-chess: OK =="
