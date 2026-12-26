# run_appkit_htmlview.sh -- UXHTMLView on AppKit: the sandboxed WKWebView.  A local listener
# (tools/net_canary.py, on this Mac's address on the route to the GUI Mac) stands in for the network;
# the page names it in an image, a style sheet, a frame, a refresh, a preconnect and a link that is
# clicked, and it must see no connection at all.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-htmlview: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d)
srv=
trap '[ -n "$srv" ] && kill "$srv" 2>/dev/null; rm -rf "$work"' EXIT
echo "== appkit-htmlview: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_appkit_htmlview.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_htmlview" -q

# The server is on this Mac.  When the test runs on another (UX_MAC_GUI_HOST), the page names this
# Mac's address on the route to it, so a leak there still lands in this log.
addr=127.0.0.1
if [ -n "${UX_MAC_GUI_HOST:-}" ] && [ "$UX_MAC_GUI_HOST" != local ]; then
    ifc=$(route -n get "$(echo "$UX_MAC_GUI_HOST" | sed 's/.*@//')" 2>/dev/null | awk '/interface:/ { print $2 }')
    addr=$(ipconfig getifaddr "$ifc" 2>/dev/null || echo 127.0.0.1)
fi
port=$(python3 -I -c 'import socket; s=socket.socket(); s.bind(("0.0.0.0", 0)); print(s.getsockname()[1])')
python3 -I "$here/tools/net_canary.py" "$addr" "$port" >"$work/net.log" 2>&1 &
srv=$!
sleep 1

echo "== appkit-htmlview: running =="
got=$(UX_HTML_NET=http://$addr:$port/ ux_mac_run -t 30 "$work/test_appkit_htmlview" 2>/dev/null) || true
printf '%s\n' "$got"
fail=0
printf '%s\n' "$got" | grep -q '^PASS' || fail=1
if grep -q '^connect\|^request' "$work/net.log"; then
    echo "  FAIL the page reached the network:"; sed 's/^/    /' "$work/net.log"; fail=1
else
    echo "  ok   nothing reached the network"
fi
[ $fail = 0 ] || { echo "== appkit-htmlview: FAIL =="; exit 1; }
echo "== appkit-htmlview: OK =="
