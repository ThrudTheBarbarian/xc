#!/bin/sh
# run_workspace.sh -- UXWorkspace.openFile: the plumbing headless (a recording driver), then AppKit for
# real (ux_mac_run: a .txt opens in its default app, quit again by pid; a type nothing handles and a
# missing file are false).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== workspace: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== workspace: building the shim + the tests =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_workspace.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_workspace" -q
"$xcc" -A arm64 -I "$here" "$here/test_appkit_workspace.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_workspace" -q

echo "== workspace: the plumbing (headless) =="
got=$("$work/test_workspace" 2>&1) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== workspace: FAIL (plumbing) =="; exit 1; }
echo "== workspace: AppKit =="
got=$(ux_mac_run -t 30 "$work/test_appkit_workspace" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== workspace: FAIL (AppKit) =="; exit 1; }
if command -v wine >/dev/null 2>&1; then
    echo "== workspace: Win32 (Wine) =="
    "$xcc" -A win64 -I "$here" "$here/test_win32_workspace.xc" -o "$work/test_win32_workspace.exe" -q
    got=$(cd "$work" && WINEPREFIX=${WINEPREFIX:-$HOME/.wine-gates} WINEDLLOVERRIDES="winedbg.exe=d" WINEDEBUG=-all \
        timeout 60 wine test_win32_workspace.exe 2>/dev/null | tr -d '\r') || true
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS' || { echo "== workspace: FAIL (Win32) =="; exit 1; }
fi
echo "== workspace: OK =="
