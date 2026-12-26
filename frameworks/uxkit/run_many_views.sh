#!/bin/sh
# run_many_views.sh -- the `many-views` gate: a window with more views than 16 bits can number
# (many_views_body.xc), on AppKit (native buttons pressed through their tags; no window shown), on Win32
# under Wine and on the web under node.  Each leg skips when its host tool is missing.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
check() { # name output
    printf '%s\n' "$2"
    printf '%s\n' "$2" | grep -q '^PASS' || { echo "== many-views ($1): FAIL =="; fail=1; }
}

case "$(uname)" in
Darwin)
    . "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
    echo "== many-views: AppKit =="
    mkdir -p "$work/ak"
    cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/ak/libUXAppKit.dylib" "$here/libUXAppKit.m" \
        -framework Cocoa -framework OpenGL -o "$work/ak/libUXAppKit.dylib"
    "$xcc" -A arm64 -I "$here" "$here/test_appkit_many_views.xc" \
        -Xlinker "$work/ak/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/ak/test_appkit_many_views" -q
    check AppKit "$(ux_mac_run -t 300 "$work/ak/test_appkit_many_views" 2>/dev/null || true)" ;;
esac

if command -v wine >/dev/null 2>&1; then
    echo "== many-views: Win32 (Wine) =="
    "$xcc" -A win64 -I "$here" "$here/test_win32_many_views.xc" -o "$work/test_win32_many_views.exe" -q
    check Win32 "$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 300 wine test_win32_many_views.exe 2>/dev/null || true)"
fi

if command -v node >/dev/null 2>&1; then
    echo "== many-views: the web (node) =="
    "$xcc" -A wasm32 -I "$here" "$here/test_web_many_views.xc" -o "$work/test_web_many_views" -q
    check web "$(timeout 300 node --require "$here/ux_web_node.js" "$work/test_web_many_views.js" 2>&1 || true)"
fi

[ "$fail" = 0 ] || exit 1
echo "== many-views: OK =="
