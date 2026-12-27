#!/bin/sh
# run_peers_go.sh -- the `peers-go` gate: native-backed views (text views, tables, buttons, check boxes,
# fields, scroll views) shown 200 times and taken out are freed, their native widgets taken down, and a
# press where one stood reaches nothing (peers_go_body.xc).  AppKit (no window shown), Win32 under Wine and
# the web under node; each leg skips when its host tool is missing.  PEERS_ONLY=appkit, win32 or web runs
# one leg.  GEM runs it in run_gem_tests.sh, iOS in run_ios_peers_go.sh, Android in
# run_android_peers_go.sh, and GTK through run_gtk_linux.sh test_gtk_peers_go.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
check() { # name output
    printf '%s\n' "$2"
    printf '%s\n' "$2" | grep -q '^PASS' || { echo "== peers-go ($1): FAIL =="; fail=1; }
}

case "$(uname):${PEERS_ONLY:-appkit}" in
Darwin:appkit)
    . "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
    echo "== peers-go: AppKit =="
    mkdir -p "$work/ak"
    cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/ak/libUXAppKit.dylib" "$here/libUXAppKit.m" \
        -framework Cocoa -framework OpenGL -o "$work/ak/libUXAppKit.dylib"
    "$xcc" -A arm64 -I "$here" "$here/test_appkit_peers_go.xc" \
        -Xlinker "$work/ak/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/ak/test_appkit_peers_go" -q
    check AppKit "$(ux_mac_run -t 300 "$work/ak/test_appkit_peers_go" 2>/dev/null || true)" ;;
esac

if [ -z "${PEERS_ONLY:-}" ] || [ "$PEERS_ONLY" = win32 ]; then
if command -v wine >/dev/null 2>&1; then
    echo "== peers-go: Win32 (Wine) =="
    "$xcc" -A win64 -I "$here" "$here/test_win32_peers_go.xc" -o "$work/test_win32_peers_go.exe" -q
    check Win32 "$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 300 wine test_win32_peers_go.exe 2>/dev/null || true)"
fi
fi

if [ -z "${PEERS_ONLY:-}" ] || [ "$PEERS_ONLY" = web ]; then
if command -v node >/dev/null 2>&1; then
    echo "== peers-go: the web (node) =="
    "$xcc" -A wasm32 -I "$here" "$here/test_web_peers_go.xc" -o "$work/test_web_peers_go" -q
    check web "$(timeout 300 node --require "$here/ux_web_node.js" "$work/test_web_peers_go.js" 2>&1 || true)"
fi
fi

[ "$fail" = 0 ] || exit 1
echo "== peers-go: OK =="
