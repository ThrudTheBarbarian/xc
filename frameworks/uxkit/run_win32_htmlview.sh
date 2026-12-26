#!/bin/sh
# run_win32_htmlview.sh — the `win32-htmlview` gate: UXHTMLView as a sandboxed WebView2 on real
# Windows (UX_WIN_HOST, in its desktop session: tools/win_desktop_run.sh); Wine has no WebView2.  A
# listener on this Mac (tools/net_canary.py), at its address on the route to that machine, is named by
# the page in an image, a style sheet, a frame, a refresh, a preconnect and a link that is clicked, and
# it must see no connection at all.  Skips cleanly when the
# host is unreachable.
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
host=${UX_WIN_HOST:-}
[ -n "$host" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$host" 'echo ok' >/dev/null 2>&1 || { echo "== win32-htmlview: skipped (no Windows host) =="; exit 0; }

work=$(mktemp -d)
srv=
trap '[ -n "$srv" ] && kill "$srv" 2>/dev/null; rm -rf "$work"' EXIT
ifc=$(route -n get "$(echo "$host" | sed 's/.*@//')" 2>/dev/null | awk '/interface:/ { print $2 }')
addr=$(ipconfig getifaddr "$ifc" 2>/dev/null || true)
[ -n "$addr" ] || { echo "== win32-htmlview: skipped (no route to $host) =="; exit 0; }
port=$(python3 -I -c 'import socket; s=socket.socket(); s.bind(("0.0.0.0", 0)); print(s.getsockname()[1])')
python3 -I "$here/tools/net_canary.py" "$addr" "$port" >"$work/net.log" 2>&1 &
srv=$!
echo "#define UX_HTML_HOSTPORT \"$addr:$port\"" > "$work/htmlnet.h.xc"

echo "== win32-htmlview: compiling test_win32_htmlview for win64 =="
"$xcc" -A win64 -I "$here" -I "$work" -o "$work/test_win32_htmlview.exe" "$here/test_win32_htmlview.xc" -q
echo "== win32-htmlview: running on the Windows desktop =="
got=$(sh "$here/tools/win_desktop_run.sh" "$work/test_win32_htmlview.exe" 120 2>&1 | tr -d '\r')
printf '%s\n' "$got"
fail=0
printf '%s\n' "$got" | grep -q '^PASS' || fail=1
if grep -q '^connect\|^request' "$work/net.log"; then
    echo "  FAIL the page reached the network:"; sed 's/^/    /' "$work/net.log"; fail=1
else
    echo "  ok   nothing reached the network"
fi
[ $fail = 0 ] || { echo "== win32-htmlview: FAILED =="; exit 1; }
echo "== win32-htmlview: OK =="
