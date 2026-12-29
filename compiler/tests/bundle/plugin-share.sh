#!/bin/bash
# plugin-share.sh — a host that loads plugins and the plugins it loads share
# one copy of the state of the standard-library files they carry when they
# were built against the same libRuntime, and keep their own copies otherwise
# (#1696): never refused for their runtime, never run against state they were
# not built for. That includes NotificationCenter.shared(), which libRuntime
# carries for plugin hosts and their plugins (#1853).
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
#   win64   built here, run under Wine
#   x86_64  built here, run on $XTC_X86_HOST / $XTC_LINUX_HOST
#   arm64-linux  built here, run on $XTC_LINUX_ARM64_HOST
#
#     XC=bin/osx/xcc-xc bash tests/bundle/plugin-share.sh
#   (OLDXCC=/opt/xcc/1.1/bin/xcc by default: the older compiler, if present)
cd "$(dirname "$0")/../.." || exit 1
_root=$(git rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC="${XC:-bin/$PLAT/xcc-xc}"
OLDXCC="${OLDXCC:-/opt/xcc/1.1/bin/xcc}"
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) ;;
    *) echo "plugin-share: SKIP (needs a macOS arm64 host)"; exit 0 ;;
esac
L=$(mktemp -d /tmp/plugshare.XXXX)
trap 'rm -rf "$L"' EXIT
# The win64 and x86-64 Linux legs' libRuntime: this tree's, or one built for
# the test when the tree holds only the host's row, as a gate tree does.
ROOT=$PWD; BIN="$ROOT/bin/$PLAT"; TMP=$L
. tests/crossmod/row-home.sh
T=tests/bundle
fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
home() { [ "$1" = "$XC" ] && echo -H .; }
homeA() { [ "$1" = "$XC" ] && echo -H "$(homefor "$2")"; }  # <xcc> <arch>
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
SHARED=$'casts 111 111\ncenters 11'   # all three on libRuntime's copy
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
    # Neither build names a directory of the build machine's xcc (#1919):
    # the shared build binds to the host's libRuntime, already loaded.
    for img in $lib $plain; do
        otool -l "$img" | awk '/cmd LC_RPATH/ {r = 1; next} r && /path / {print $2; r = 0}' | grep -q '^/' \
            && bad "new: $(basename "$(dirname "$(dirname "$img")")")/$(basename "$img") keeps an absolute run path"
    done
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
        check oldplugin $'casts 010 001\ncenters 01'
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

# win64, under Wine: the same with DLLs. Each host runs beside the
# libRuntime.dll of the xcc that built it.
if command -v wine > /dev/null 2>&1; then
    export WINEPREFIX="${WINEPREFIX:-$HOME/.wine-gates}" WINEDLLOVERRIDES="winedbg.exe=d"
    wplugin() {
        local d=$1 p=$2 cc=$3; shift 3
        "$cc" $(homeA "$cc" win64) "$@" -A win64 --bundle "$d/p$p" --bundle-key "$L/key" --bundle-version 1.0 \
            --publisher Example -o "$d/p$p.dll" "$T/plugshare-$p.xc" > "$d/p$p.err" 2>&1 \
            || { bad "win64 $(basename "$d"): plugin $p did not build"; sed 's/^/        /' "$d/p$p.err" | head -3; return 1; }
    }
    whost() {
        local d=$1 cc=$2 rt
        "$cc" -q $(homeA "$cc" win64) -A win64 -o "$d/host.exe" "$T/plugshare-host.xc" 2> "$d/host.err" \
            || { bad "win64 $(basename "$d"): the host did not build"; sed 's/^/        /' "$d/host.err" | head -3; return 1; }
        if [ "$cc" = "$XC" ]; then rt=$(rowlib win64)
        else rt="$(dirname "$(dirname "$cc")")/lib/xc/runtime-lib/x86_64-windows/libRuntime.dll"; fi
        [ -f "$rt" ] && cp "$rt" "$d/"
        return 0
    }
    wcheck() {
        local got
        got=$( cd "$L/$1" && XCC_PLUGIN_STORE="Z:$L/$1/store" perl -e 'alarm 120; exec @ARGV' \
               wine ./host.exe "Z:$L/$1/pa" "Z:$L/$1/pb" 2>/dev/null | tr -d '\r' )
        [ "$got" = "$2" ] || { bad "win64 $1:"; echo "$got" | sed 's/^/        /'; }
    }
    if ! rowok win64; then
        echo "SKIP  win64: this host cannot build the win64 libRuntime"
    else
        before=$fail; d="$L/w-new"; mkdir -p "$d"
        if wplugin "$d" a "$XC" && wplugin "$d" b "$XC" && whost "$d" "$XC"; then
            wcheck w-new "$SHARED"
            [ -f "$d/pa/Shared/windows-x86_64/plugshare-a.dll" ] || bad "win64 new: the bundle has no shared build"
        fi
        [ $fail = $before ] && echo "PASS  win64: a host and the plugins built against its libRuntime share its copy"
        before=$fail; d="$L/w-plain"; mkdir -p "$d"
        if wplugin "$d" a "$XC" --bundle-plain && wplugin "$d" b "$XC" --bundle-plain && whost "$d" "$XC"; then
            wcheck w-plain "$OWN"
        fi
        [ $fail = $before ] && echo "PASS  win64: --bundle-plain plugins keep their own copies"
        # A plugin the host does not import, carrying a file the host takes
        # from a library it links (not from libRuntime): the plugin binds to
        # that library's copy when it loads.
        before=$fail; d="$L/w-lib"; mkdir -p "$d"
        if wplugin "$d" d "$XC" \
            && ( cd "$d" && "$ROOT/$XC" -q $(homeA "$XC" win64) -A win64 --emit-lib -o libLibD.dll "$ROOT/$T/plugshare-lib.xc" \
                 && "$ROOT/$XC" -q $(homeA "$XC" win64) -A win64 -L . -o host.exe "$ROOT/$T/plugshare-libhost.xc" ) > "$d/host.err" 2>&1; then
            got=$( cd "$d" && XCC_PLUGIN_STORE="Z:$d/store" perl -e 'alarm 120; exec @ARGV' \
                   wine ./host.exe "Z:$d/pd" 2>/dev/null | tr -d '\r' )
            [ "$got" = "casts 11 11 11" ] || { bad "win64 w-lib:"; echo "$got" | sed 's/^/        /'; }
        else
            bad "win64 w-lib: the library or host did not build"; sed 's/^/        /' "$d/host.err" | head -3
        fi
        [ $fail = $before ] && echo "PASS  win64: a plugin binds to the copy of a library its host links"
        if [ -x "$OLDXCC" ]; then
            before=$fail; d="$L/w-oldhost"; mkdir -p "$d"
            if wplugin "$d" a "$XC" && wplugin "$d" b "$XC" && whost "$d" "$OLDXCC"; then
                wcheck w-oldhost "$OWN"
            fi
            [ $fail = $before ] && echo "PASS  win64: a host built by $v loads new plugins, which keep their own copies"
        fi
    fi
else
    echo "SKIP  win64: no wine"
fi

# x86-64 and arm64 Linux, each run on a host of its own: the same with shared
# objects. Each host runs beside the libRuntime of the xcc that built it.
# linux_leg <arch> <runtime-lib row> <bundle platform> <ssh host>
linux_leg() {
    local A=$1 ROW=$2 PLAT=$3 H=$4
    if [ -z "$H" ] || ! ssh -o BatchMode=yes -o ConnectTimeout=5 "$H" true </dev/null 2>/dev/null; then
        echo "SKIP  $A: no $A host reachable — built nothing, ran nothing"
        return
    fi
    xplugin() {
        local d=$1 p=$2 cc=$3; shift 3
        "$cc" $(homeA "$cc" $A) "$@" -A $A --bundle "$d/p$p" --bundle-key "$L/key" --bundle-version 1.0 \
            --publisher Example -o "$d/p$p.so" "$T/plugshare-$p.xc" > "$d/p$p.err" 2>&1 \
            || { bad "$A $(basename "$d"): plugin $p did not build"; sed 's/^/        /' "$d/p$p.err" | head -3; return 1; }
    }
    xhost() {
        local d=$1 cc=$2 rt
        "$cc" -q $(homeA "$cc" $A) -A $A -o "$d/host" "$T/plugshare-host.xc" 2> "$d/host.err" \
            || { bad "$A $(basename "$d"): the host did not build"; sed 's/^/        /' "$d/host.err" | head -3; return 1; }
        if [ "$cc" = "$XC" ]; then rt=$(dirname "$(rowlib $A)")
        else rt="$(dirname "$(dirname "$cc")")/lib/xc/runtime-lib/$ROW"; fi
        cp "$rt"/libRuntime*.so "$d/" 2>/dev/null
        return 0
    }
    xcheck() {
        local got rd=/tmp/xc-plugshare-$$-$1
        ssh "$H" "rm -rf $rd && mkdir -p $rd" </dev/null
        scp -qr "$L/$1/pa" "$L/$1/pb" "$L/$1/host" "$L/$1"/libRuntime*.so "$H:$rd/" 2>/dev/null
        got=$(ssh "$H" "cd $rd && XCC_PLUGIN_STORE=$rd/store LD_LIBRARY_PATH=. ./host $rd/pa $rd/pb 2>&1; rm -rf $rd" </dev/null)
        [ "$got" = "$2" ] || { bad "$A $1:"; echo "$got" | sed 's/^/        /'; }
    }
    if ! rowok $A; then
        echo "SKIP  $A: this host cannot build the $ROW libRuntime"
        return
    fi
    before=$fail; d="$L/$A-new"; mkdir -p "$d"
    if xplugin "$d" a "$XC" && xplugin "$d" b "$XC" && xhost "$d" "$XC"; then
        xcheck $A-new "$SHARED"
        [ -f "$d/pa/Shared/$PLAT/plugshare-a.so" ] || bad "$A new: the bundle has no shared build"
    fi
    [ $fail = $before ] && echo "PASS  $A: a host and the plugins built against its libRuntime share its copy (run on $H)"
    before=$fail; d="$L/$A-plain"; mkdir -p "$d"
    if xplugin "$d" a "$XC" --bundle-plain && xplugin "$d" b "$XC" --bundle-plain && xhost "$d" "$XC"; then
        xcheck $A-plain "$OWN"
    fi
    [ $fail = $before ] && echo "PASS  $A: --bundle-plain plugins keep their own copies"
    if [ -x "$OLDXCC" ] && [ -d "$(dirname "$(dirname "$OLDXCC")")/lib/xc/runtime-lib/$ROW" ]; then
        before=$fail; d="$L/$A-oldhost"; mkdir -p "$d"
        if xplugin "$d" a "$XC" && xplugin "$d" b "$XC" && xhost "$d" "$OLDXCC"; then
            xcheck $A-oldhost "$OWN"
        fi
        [ $fail = $before ] && echo "PASS  $A: a host built by $v loads new plugins, which keep their own copies"
    fi
}
linux_leg x86_64 x86_64-linux linux-x86_64 "${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}"
linux_leg arm64-linux arm64-linux linux-arm64 "${XTC_LINUX_ARM64_HOST:-}"

[ $fail = 0 ] && echo "plugin-share: ok" || echo "plugin-share: $fail failed"
[ $fail = 0 ]
