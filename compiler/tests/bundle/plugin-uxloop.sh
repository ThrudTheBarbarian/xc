#!/bin/bash
# plugin-uxloop.sh — a UXKit app that loads a plugin shares RunLoop.main(),
# NotificationCenter.shared() and OperationQueue.main() with it (#1908): the
# work the plugin posts runs in the app's UI loop, and the app's observer sees
# the plugin's notification.
#
# libUXKit provides RunLoop.xc and NotificationCenter.xc, and binds their
# state to libRuntime's copy (libRuntime carries them for plugin hosts and
# their plugins, #1853); a plugin's shared build binds there too. Built here:
# libUXKit from this tree (as frameworks/uxkit/install.sh builds it), the
# plugin (plugloop-plugin.xc), and the app (plugux-host.xc, #use <UXKit>),
# which opens a window and so runs through frameworks/uxkit/tools/mac_run.sh:
# on $UX_MAC_GUI_HOST when build.env names one.
#
#   arm64   macOS only
#
#     XC=bin/osx/xcc-xc bash tests/bundle/plugin-uxloop.sh
cd "$(dirname "$0")/../.." || exit 1
_root=$(git rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
[ -f "$_root/build.env" ] && . "$_root/build.env"
XC="${XC:-bin/osx/xcc-xc}"
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) ;;
    *) echo "plugin-uxloop: SKIP (needs a macOS arm64 host)"; exit 0 ;;
esac
U="$_root/frameworks/uxkit"
L=$(mktemp -d /tmp/plugux.XXXX)
trap 'rm -rf "$L"' EXIT
fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }

# libUXKit, as install.sh builds it, into a third-party tree of its own.
mkdir -p "$L/3p/uxkit/arm64" "$L/run"
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -O2 -w -c "$U/libUXAppKit.m" -o "$L/uxappkit.o" \
    && ar rcs "$L/libUXAppKitShim.a" "$L/uxappkit.o" \
    || { echo "FAIL  the AppKit shim did not build"; exit 1; }
"$XC" -q -A arm64 -H . --emit-lib -I "$U" "$U/UXKit.xc" -o "$L/3p/uxkit/arm64/libUXKit-1-1.dylib" \
    -Wl,"$L/libUXAppKitShim.a" > "$L/ux.err" 2>&1 \
    || { echo "FAIL  libUXKit did not build"; grep -m3 error "$L/ux.err"; exit 1; }
# Its RunLoop and NotificationCenter state is libRuntime's: bound there, not its own.
fx=$(dyld_info -fixups "$L/3p/uxkit/arm64/libUXKit-1-1.dylib" 2>/dev/null)
for n in _runloop_main _gNotificationCenter; do
    grep -q "libRuntime/_$n\$" <<< "$fx" || bad "libUXKit does not bind libRuntime's _$n"
done
dyld_info -exports "$L/3p/uxkit/arm64/libUXKit-1-1.dylib" 2>/dev/null | grep -q " __runloop_main$" \
    && bad "libUXKit still exports its own _runloop_main"

# The plugin, and the app.
"$XC" -H . --bundle "$L/run/p" --bundle-key "$L/key" --bundle-version 1.0 --publisher Example \
    -o "$L/p.dylib" tests/bundle/plugloop-plugin.xc > "$L/p.err" 2>&1 \
    || { echo "FAIL  the plugin did not build"; head -3 "$L/p.err"; exit 1; }
XCC_3P="$L/3p" "$XC" -q -H . -o "$L/run/host" tests/bundle/plugux-host.xc 2> "$L/host.err" \
    || { echo "FAIL  the app did not build"; head -3 "$L/host.err"; exit 1; }
# What it loads, beside it: the run copies the binary's directory.
cp support/runtime-lib/arm64-macos/libRuntime.dylib "$L/3p/uxkit/arm64/libUXKit-1-1.dylib" "$L/run/"

. "$U/tools/mac_run.sh"
got=$(ux_mac_run -t 60 PLUGIN="$L/run/p" XCC_PLUGIN_STORE="$L/run/store" DYLD_LIBRARY_PATH="$L/run" \
      "$L/run/host" 2>/dev/null)
want=$'one center 1, loop 1, queue 1\nnotified 1\nloop: from the plugin\nqueue: from the plugin'
[ "$got" = "$want" ] || { bad "the app and its plugin:"; echo "$got" | sed 's/^/        /'; }
[ $fail = 0 ] && echo "PASS  a UXKit app's UI loop runs its plugin's work, and sees its notification"

[ $fail = 0 ] && echo "plugin-uxloop: ok" || echo "plugin-uxloop: $fail failed"
[ $fail = 0 ]
