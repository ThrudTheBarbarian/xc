#!/bin/sh
# run_model.sh — UXMesh and the software model renderer (test_model.xc), headless: STL read and
# refused, bounds, normals, and the renderer's pictures by hash.  The hashes are the same on every
# target, so this runs the test on this Mac, win64 under Wine, wasm32 under node and, where
# XTC_LINUX_HOST names a host (build.env), x86-64 Linux there, and requires the same output from
# each.  Each leg skips when its platform is absent.
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
[ -f "$root/tools/build-env.sh" ] && . "$root/tools/build-env.sh"
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fails=0
"$xcc" -I "$here" "$here/test_model.xc" -o "$work/m" -q || { echo "== model: FAILED (build) =="; exit 1; }
"$work/m" > "$work/host.txt" 2>&1
grep -a "FAIL\|PASS" "$work/host.txt" | tail -3
grep -aq '^PASS' "$work/host.txt" && echo "== model (host): OK ==" || { echo "== model (host): FAILED =="; fails=1; }
same() { # leg name, output file
  if cmp -s "$work/host.txt" "$2"; then echo "== model ($1): OK, identical to the host =="
  else echo "== model ($1): FAILED, differs from the host =="; diff "$work/host.txt" "$2" | head -6; fails=1; fi
}
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" "$here/test_model.xc" -o "$work/m.exe" -q &&
    WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d" timeout 120 wine "$work/m.exe" 2>/dev/null | tr -d '\r' > "$work/win64.txt"
  same win64 "$work/win64.txt"
fi
if command -v node >/dev/null 2>&1; then
  "$xcc" -A wasm32 -I "$here" "$here/test_model.xc" -o "$work/m.wasm" -q && timeout 120 node "$work/m.js" > "$work/wasm32.txt" 2>&1
  same wasm32 "$work/wasm32.txt"
fi
host=${XTC_LINUX_HOST:-}
load=""
[ -n "$host" ] && load=$(ssh -o ConnectTimeout=8 "$host" "cut -d' ' -f1 /proc/loadavg" 2>/dev/null)
if [ -n "$host" ] && [ -n "$load" ] && [ "${load%.*}" -ge 10 ]; then
  echo "== model (x86-64 Linux): skipped (its load is $load) =="
elif [ -n "$host" ]; then
  # --no-runtime-lib: the runtime compiled in, so the program runs on a host without xcc's libRuntime.so
  "$xcc" -A x86_64 --no-runtime-lib -I "$here" "$here/test_model.xc" -o "$work/m_x86" -q &&
    scp -q "$work/m_x86" "$host:/tmp/xc-model-$$" && ssh "$host" "/tmp/xc-model-$$; rm -f /tmp/xc-model-$$" > "$work/x86_64.txt" 2>&1
  same x86_64 "$work/x86_64.txt"
else
  echo "== model (x86-64 Linux): skipped (no XTC_LINUX_HOST) =="
fi
exit $fails
