#!/bin/sh
# run_gtk_tray.sh — UXStatusItem on the Linux tray (#2115): a StatusNotifierItem
# (org.kde.StatusNotifierItem) and its com.canonical.dbusmenu on a private session bus, under Xvfb
# on a Linux host, with tools/fake_tray.py as the watcher and tray host (test_sni.xc).  The host
# checks the item's properties and picture, reads the menu layout, clicks its items, activates the
# item and watches its signals; the app fires its actions; both sides print PASS.  Skips cleanly
# when the host is unreachable or lacks gtk4, Xvfb, dbus-run-session or python3's gi.
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
host=${UX_LINUX_HOST:-${XTC_LINUX_HOST:-}}
ssh -o ConnectTimeout=8 -o BatchMode=yes "$host" true 2>/dev/null || { echo "== gtk-tray: skipped (no $host) =="; exit 0; }
ssh "$host" 'pkg-config --exists gtk4 && command -v xvfb-run dbus-run-session >/dev/null && python3 -I -c "import gi; from gi.repository import Gio, GLib"' >/dev/null 2>&1 || { echo "== gtk-tray: skipped (no gtk4/xvfb-run/dbus-run-session/gi on $host) =="; exit 0; }

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== gtk-tray: building libUXGtk.so + test_sni for x86_64 =="
sh "$here/tools/build_libuxgtk.sh" "$work/lib" --with-link-inputs >/dev/null
"$xcc" -A x86_64 -I "$here" "$here/test_sni.xc" -L "$work/lib" -lUXGtk -lgtk-4 -o "$work/tray_app" -q
rt=$(dirname "$("$xcc" --print-3p-dir 2>/dev/null)")/lib/xc/runtime-lib/x86_64-linux/libRuntime.so
[ -f "$rt" ] || rt=
cat > "$work/remote.sh" <<'EOF'
#!/bin/sh
python3 -I fake_tray.py > host.log 2>&1 &
hp=$!
./tray_app > app.log 2>&1 &
ap=$!
wait $hp
hrc=$?
n=0
while kill -0 $ap 2>/dev/null && [ $n -lt 40 ]; do sleep 0.25; n=$((n + 1)); done
kill $ap 2>/dev/null
wait $ap 2>/dev/null
echo "== host (exit $hrc) =="
cat host.log
echo "== app =="
cat app.log
exit $hrc
EOF
rdir=$(ssh "$host" 'mktemp -d')
scp -q "$work/tray_app" "$work/lib/libUXGtk.so" "$here/tools/fake_tray.py" "$work/remote.sh" $rt "$host:$rdir/"

echo "== gtk-tray: running under Xvfb on a private session bus =="
out=$(ssh "$host" "cd $rdir || exit 1; LD_LIBRARY_PATH=$rdir GTK_A11Y=none timeout 90 xvfb-run -a dbus-run-session -- sh ./remote.sh 2>&1 | grep -v Warning") || true
ssh "$host" "rm -rf $rdir"
echo "$out"
if echo "$out" | grep -q '^PASS: tray host' && echo "$out" | grep -q '^PASS: tray app' && ! echo "$out" | grep -q '^  FAIL\|^FAIL'; then
  echo "== gtk-tray: OK — the status item and its DBusMenu over the Linux tray =="
else
  echo "== gtk-tray: FAILED =="
  exit 1
fi
