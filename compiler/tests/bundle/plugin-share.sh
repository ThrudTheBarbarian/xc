#!/bin/bash
# plugin-share.sh — a host that loads plugins and the plugins it loads share
# one copy of the state of the standard-library files they carry (#1696): one
# class table, so an object made in the host or either plugin passes a cast in
# the others. (NotificationCenter is not shared yet: libRuntime does not
# carry it, so each image keeps its own center until it does, #1853.)
#
# The host (plugshare-host.xc) imports Plugin.xc, so it takes libRuntime as an
# import and binds that state to libRuntime's copy; each plugin
# (plugshare-a.xc, plugshare-b.xc, both carrying Map and NotificationCenter)
# takes libRuntime first and does the same. A plugin built by an older xcc
# keeps its own copy and still loads and runs in a new host. A new plugin is
# refused by a host built by an older xcc: it binds that xcc's libRuntime,
# which it was not built against (Plugin._checkAbi names both xccs when their
# versions differ; the system's loader refuses it when they do not).
#
#   arm64   built and run here (macOS arm64 host)
#
#     XC=bin/osx/xcc-xc bash tests/bundle/plugin-share.sh
#   (OLDXCC=/opt/xcc/1.1/bin/xcc by default: the older compiler, if present)
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC="${XC:-bin/$PLAT/xcc-xc}"
OLDXCC="${OLDXCC:-/opt/xcc/1.1/bin/xcc}"
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) ;;
    *) echo "plugin-share: SKIP (needs a macOS arm64 host)"; exit 0 ;;
esac
L=$(mktemp -d /tmp/plugshare.XXXX)
trap 'rm -rf "$L"' EXIT
T=tests/bundle
fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
home() { [ "$1" = "$XC" ] && echo -H .; }

# plugin <dir> <a|b> <xcc>; host <dir> <xcc>
plugin() {
    "$3" $(home "$3") --bundle "$1/p$2" --bundle-key "$L/key" --bundle-version 1.0 --publisher Example \
        -o "$1/p$2.dylib" "$T/plugshare-$2.xc" > "$1/p$2.err" 2>&1 \
        || { bad "$(basename "$1"): plugin $2 did not build"; sed 's/^/        /' "$1/p$2.err" | head -3; return 1; }
}
host() {
    "$2" -q $(home "$2") -o "$1/host" "$T/plugshare-host.xc" 2> "$1/host.err" \
        || { bad "$(basename "$1"): the host did not build"; sed 's/^/        /' "$1/host.err" | head -3; return 1; }
}
run() { ( cd "$1" && XCC_PLUGIN_STORE="$1/store" ./host "$1/pa" "$1/pb" 2>&1 ); }
# check <name> <host xcc> <plugin a xcc> <plugin b xcc> <want>
check() {
    local d="$L/$1" got
    mkdir -p "$d"
    plugin "$d" a "$3" && plugin "$d" b "$4" && host "$d" "$2" || return
    got=$(run "$d")
    [ "$got" = "$5" ] || { bad "$1:"; echo "$got" | sed 's/^/        /'; }
}

# casts: plugin a, plugin b of the host's object; a of b's; b of a's; the
# host of a's and of b's. centers: a's and b's are the host's.
before=$fail
check new "$XC" "$XC" "$XC" $'casts 111 111\ncenters 00'
# The host and the plugins bind libRuntime's copies.
lib=$(ls "$L"/new/pa/Exec/*/*.dylib 2>/dev/null | head -1)
n='Map$vtbl'
dyld_info -fixups "$L/new/host" 2>/dev/null | grep -q "libRuntime.*_$n\$" || bad "the host does not bind libRuntime's $n"
[ -n "$lib" ] && { dyld_info -fixups "$lib" 2>/dev/null | grep -q "libRuntime.*_$n\$" || bad "a plugin does not bind libRuntime's $n"; }
[ $fail = $before ] && echo "PASS  a host and its plugins share libRuntime's copy of their standard-library state"

if [ -x "$OLDXCC" ]; then
    v=$(basename "$(dirname "$(dirname "$OLDXCC")")")
    # A plugin built by the older xcc keeps its own copy: its objects fail
    # the others' casts, and theirs fail its; the new plugin shares the host's.
    before=$fail
    check oldplugin "$XC" "$OLDXCC" "$XC" $'casts 010 001\ncenters 00'
    [ $fail = $before ] && echo "PASS  a plugin built by $v keeps its own copy and still runs in a new host"
    # A host built by the older xcc refuses the new plugins, with a reason,
    # and runs on.
    before=$fail; d="$L/oldhost"; mkdir -p "$d"
    if plugin "$d" a "$XC" && plugin "$d" b "$XC" && host "$d" "$OLDXCC"; then
        got=$(run "$d")
        case "$got" in "refused: plugshare-"*) ;; *) bad "oldhost: not refused:"; echo "$got" | sed 's/^/        /' ;; esac
    fi
    [ $fail = $before ] && echo "PASS  a host built by $v refuses new plugins, saying why"
else
    echo "SKIP  older xcc: no $OLDXCC"
fi

[ $fail = 0 ] && echo "plugin-share: ok" || echo "plugin-share: $fail failed"
[ $fail = 0 ]
