#!/bin/sh
# run_gtk_htmlview.sh — the `gtk-htmlview` gate: UXHTMLView as a sandboxed WebKitGTK view on a Linux
# host under Xvfb.  A listener on that host (tools/net_canary.py) is named by the page in an image, a
# style sheet, a frame, a refresh, a preconnect and a link that is clicked, and it must see no connection.  Skips cleanly when the host is unreachable;
# the test itself says SKIP where WebKitGTK 6 is not installed.
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
host=${UX_LINUX_HOST:-${XTC_LINUX_HOST:-}}
ssh -o ConnectTimeout=8 -o BatchMode=yes "$host" true 2>/dev/null || { echo "== gtk-htmlview: skipped (no $host) =="; exit 0; }
ssh "$host" 'pkg-config --exists gtk4 && which xvfb-run' >/dev/null 2>&1 || { echo "== gtk-htmlview: skipped (no gtk4/xvfb on $host) =="; exit 0; }

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== gtk-htmlview: building test_gtk_htmlview for x86_64 =="
sh "$here/tools/build_libuxgtk.sh" "$work/lib" --with-link-inputs >/dev/null
"$xcc" -A x86_64 -I "$here" "$here/test_gtk_htmlview.xc" -L "$work/lib" -lUXGtk -lgtk-4 -o "$work/gtk_html" -q
rt=$(dirname "$("$xcc" --print-3p-dir 2>/dev/null)")/lib/xc/runtime-lib/x86_64-linux/libRuntime.so
[ -f "$rt" ] || rt=
rdir=$(ssh "$host" 'mktemp -d')
scp -q "$work/gtk_html" "$work/lib/libUXGtk.so" "$here/tools/net_canary.py" $rt "$host:$rdir/"

# Its own session bus: over ssh the WebKit web process otherwise waits out D-Bus timeouts (some 40 s)
# before the first page loads.  A desktop session has one.
echo "== gtk-htmlview: running under Xvfb =="
out=$(ssh "$host" "cd $rdir || exit 1;
    port=\$(python3 -I -c 'import socket; s=socket.socket(); s.bind((\"127.0.0.1\", 0)); print(s.getsockname()[1])');
    python3 -I net_canary.py 127.0.0.1 \$port >net.log 2>&1 &
    srv=\$!; sleep 1;
    UX_HTML_NET=http://127.0.0.1:\$port/ GTK_A11Y=none LD_LIBRARY_PATH=$rdir timeout 60 dbus-run-session -- xvfb-run -a ./gtk_html 2>&1 | grep -v Warning;
    kill \$srv 2>/dev/null;
    if grep -q '^connect\|^request' net.log; then echo '  FAIL the page reached the network:'; sed 's/^/    /' net.log; else echo '  ok   nothing reached the network'; fi") || true
ssh "$host" "rm -rf $rdir"
echo "$out"
echo "$out" | grep -q "^SKIP" && { echo "== gtk-htmlview: skipped =="; exit 0; }
{ echo "$out" | grep -q "^PASS" && ! echo "$out" | grep -q "reached the network:"; } || { echo "== gtk-htmlview: FAILED =="; exit 1; }
echo "== gtk-htmlview: OK =="
