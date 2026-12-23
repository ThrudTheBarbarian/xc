#!/bin/bash
# plugin-share.sh — a host that loads plugins and the plugins it loads share
# one copy of the state of the standard-library files they carry when they
# were built against the same libRuntime, and keep their own copies otherwise
# (#1696): never refused for their runtime, never run against state they were
# not built for. (NotificationCenter is not shared yet: libRuntime does not
# carry it, so each image keeps its own center until it does, #1853.)
#
# A plugin's bundle holds two builds of it: a plain one with its own copies of
# everything, its runtime included, which any host loads, and one that takes
# libRuntime and binds its state to libRuntime's copy, with the state of the
# libRuntime it was built against beside it. A host (plugshare-host.xc imports
# Plugin.xc, so it binds that state to libRuntime's copy too) takes the shared
# build when its libRuntime is that one, and the plain one otherwise.
# --bundle-plain lays out the plain build alone.
#
# A plugin built by an older xcc that took that xcc's libRuntime (every one
# since 2026-11-03) has no plain build: a host loads it when its libRuntime is
# that xcc's, as before, and refuses it otherwise. The case below passes while
# this tree's version is the older xcc's.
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
v=$(basename "$(dirname "$(dirname "$OLDXCC")")")

# plugin <dir> <a|b> <xcc> [flags]; host <dir> <xcc> [flags]
plugin() {
    local d=$1 p=$2 cc=$3; shift 3
    "$cc" $(home "$cc") "$@" --bundle "$d/p$p" --bundle-key "$L/key" --bundle-version 1.0 --publisher Example \
        -o "$d/p$p.dylib" "$T/plugshare-$p.xc" > "$d/p$p.err" 2>&1 \
        || { bad "$(basename "$d"): plugin $p did not build"; sed 's/^/        /' "$d/p$p.err" | head -3; return 1; }
}
host() {
    local d=$1 cc=$2; shift 2
    "$cc" -q $(home "$cc") "$@" -o "$d/host" "$T/plugshare-host.xc" 2> "$d/host.err" \
        || { bad "$(basename "$d"): the host did not build"; sed 's/^/        /' "$d/host.err" | head -3; return 1; }
}
run() { ( cd "$1" && XCC_PLUGIN_STORE="$1/store" ./host "$1/pa" "$1/pb" 2>&1 ); }
# check <name> <want>: run the host built in $L/<name> with its two plugins.
check() {
    local got
    got=$(run "$L/$1")
    [ "$got" = "$2" ] || { bad "$1:"; echo "$got" | sed 's/^/        /'; }
}
SHARED=$'casts 111 111\ncenters 00'   # all three on libRuntime's copy
OWN=$'casts 000 000\ncenters 00'      # each on its own

# casts: plugin a, plugin b of the host's object; a of b's; b of a's; the
# host of a's and of b's. centers: a's and b's are the host's.

# Built against the host's libRuntime: the shared builds, on its copy.
before=$fail; d="$L/new"; mkdir -p "$d"
if plugin "$d" a "$XC" && plugin "$d" b "$XC" && host "$d" "$XC"; then
    check new "$SHARED"
    lib=$(ls "$d"/pa/Shared/*/*.dylib 2>/dev/null | head -1)
    [ -n "$lib" ] || bad "new: the bundle has no shared build"
    grep -q '"shared": {"macos-arm64": "' "$d/pa/bundle.json" || bad "new: the manifest does not record the shared build's libRuntime"
    grep -qE '"abi": \{"macos-arm64": "[0-9]+"' "$d/pa/bundle.json" || bad "new: the plain build's ABI is not its own"
    n='Map$vtbl'
    dyld_info -fixups "$d/host" 2>/dev/null | grep -q "libRuntime.*_$n\$" || bad "new: the host does not bind libRuntime's $n"
    [ -n "$lib" ] && { dyld_info -fixups "$lib" 2>/dev/null | grep -q "libRuntime.*_$n\$" || bad "new: the shared build does not bind libRuntime's $n"; }
    plain=$(ls "$d"/pa/Exec/*/*.dylib 2>/dev/null | head -1)
    otool -L "$plain" 2>/dev/null | grep -q libRuntime && bad "new: the plain build needs libRuntime"
    # …and keeps its state to itself: as a weak definition, dyld would bind
    # its uses to another image's copy.
    nm -m "$plain" 2>/dev/null | grep -q "weak external _$n\$" && bad "new: the plain build's $n is a weak definition"
fi
[ $fail = $before ] && echo "PASS  a host and the plugins built against its libRuntime share its copy of their standard-library state"

# --bundle-plain: the plain build alone, on its own copies.
before=$fail; d="$L/plain"; mkdir -p "$d"
if plugin "$d" a "$XC" --bundle-plain && plugin "$d" b "$XC" --bundle-plain && host "$d" "$XC"; then
    check plain "$OWN"
    [ -d "$d/pa/Shared" ] && bad "plain: --bundle-plain laid out a shared build"
fi
[ $fail = $before ] && echo "PASS  --bundle-plain plugins keep their own copies"

# A host without libRuntime: the plain builds.
before=$fail; d="$L/nort"; mkdir -p "$d"
if plugin "$d" a "$XC" && plugin "$d" b "$XC" && host "$d" "$XC" --no-runtime-lib; then
    check nort "$OWN"
fi
[ $fail = $before ] && echo "PASS  a host without libRuntime loads the plain builds"

if [ -x "$OLDXCC" ]; then
    # A plugin built by the older xcc keeps its own copy: its objects fail
    # the others' casts, and theirs fail its; the new plugin shares the host's.
    before=$fail; d="$L/oldplugin"; mkdir -p "$d"
    if plugin "$d" a "$OLDXCC" && plugin "$d" b "$XC" && host "$d" "$XC"; then
        check oldplugin $'casts 010 001\ncenters 00'
    fi
    [ $fail = $before ] && echo "PASS  a plugin built by $v keeps its own copy and still runs in a new host"
    # A host built by the older xcc loads the new plugins' plain builds.
    before=$fail; d="$L/oldhost"; mkdir -p "$d"
    if plugin "$d" a "$XC" && plugin "$d" b "$XC" && host "$d" "$OLDXCC"; then
        check oldhost "$OWN"
    fi
    [ $fail = $before ] && echo "PASS  a host built by $v loads new plugins, which keep their own copies"
else
    echo "SKIP  older xcc: no $OLDXCC"
fi

[ $fail = 0 ] && echo "plugin-share: ok" || echo "plugin-share: $fail failed"
[ $fail = 0 ]
