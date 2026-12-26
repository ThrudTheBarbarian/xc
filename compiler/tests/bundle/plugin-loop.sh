#!/bin/bash
# plugin-loop.sh — a plugin host and the plugin it loads share libRuntime's
# NotificationCenter.shared(), RunLoop.main() and OperationQueue.main()
# (#1853): a notification the plugin posts reaches the host's observer, and
# work the plugin schedules on the main loop and the main queue runs when the
# host runs its loop.
#
# libRuntime carries NotificationCenter.xc, RunLoop.xc and OperationQueue.xc
# for plugin hosts and their plugins (support/generic/lib/RuntimeShared.list).
# The host (plugloop-host.xc) imports Plugin.xc and the plugin's shared build
# binds each one it compiles to libRuntime's copy. A plugin's plain build, an
# older xcc's host, and a host whose libRuntime's copies differ keep their own
# copies: the plugin's notification and work go to its own center and loop.
#
#   arm64   built and run here (macOS arm64 host)
#   win64   built here, run under Wine
#   x86_64  built here, run on $XTC_X86_HOST / $XTC_LINUX_HOST
#
#     XC=bin/osx/xcc-xc bash tests/bundle/plugin-loop.sh
#   (OLDXCC=/opt/xcc/1.1/bin/xcc by default: the older compiler, if present)
cd "$(dirname "$0")/../.." || exit 1
_root=$(git rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC="${XC:-bin/$PLAT/xcc-xc}"
OLDXCC="${OLDXCC:-/opt/xcc/1.1/bin/xcc}"
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) ;;
    *) echo "plugin-loop: SKIP (needs a macOS arm64 host)"; exit 0 ;;
esac
L=$(mktemp -d /tmp/plugloop.XXXX)
trap 'rm -rf "$L"' EXIT
# The win64 and x86-64 Linux legs' libRuntime: this tree's, or one built for
# the test when the tree holds only the host's row, as a gate tree does.
ROOT=$PWD; BIN="$ROOT/bin/$PLAT"; TMP=$L
. tests/crossmod/row-home.sh
T=tests/bundle
fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
v=$(basename "$(dirname "$(dirname "$OLDXCC")")")

# plugin <dir> <xcc> [flags]; host <dir> <xcc> [flags]
plugin() {
    local d=$1 cc=$2; shift 2
    local h=(); [ "$cc" = "$XC" ] && h=(-H .)
    "$cc" "${h[@]}" "$@" --bundle "$d/p" --bundle-key "$L/key" --bundle-version 1.0 --publisher Example \
        -o "$d/p.dylib" "$T/plugloop-plugin.xc" > "$d/p.err" 2>&1 \
        || { bad "$(basename "$d"): the plugin did not build"; sed 's/^/        /' "$d/p.err" | head -3; return 1; }
}
host() {
    local d=$1 cc=$2; shift 2
    local h=(); [ "$cc" = "$XC" ] && h=(-H .)
    "$cc" -q "${h[@]}" "$@" -o "$d/host" "$T/plugloop-host.xc" 2> "$d/host.err" \
        || { bad "$(basename "$d"): the host did not build"; sed 's/^/        /' "$d/host.err" | head -3; return 1; }
}
check() {  # <name> <want>
    local got
    got=$( cd "$L/$1" && XCC_PLUGIN_STORE="$L/$1/store" perl -e 'alarm 60; exec @ARGV' ./host "$L/$1/p" 2>&1 )
    [ "$got" = "$2" ] || { bad "$1:"; echo "$got" | sed 's/^/        /'; }
}
SHARED=$'one center 1, loop 1, queue 1\nnotified 1\nloop: from the plugin\nqueue: from the plugin'
OWN=$'one center 0, loop 0, queue 0\nnotified 0'

before=$fail; d="$L/new"; mkdir -p "$d"
if plugin "$d" "$XC" && host "$d" "$XC"; then
    check new "$SHARED"
fi
[ $fail = $before ] && echo "PASS  a plugin's notification and main-loop work reach its host"

# …and with the host built by the other compiler of this tree, if there is one.
OTHER=bin/$PLAT/xcc
if [ -x "$OTHER" ] && [ "$OTHER" != "$XC" ]; then
    before=$fail; d="$L/other"; mkdir -p "$d"
    if plugin "$d" "$XC" && "$OTHER" -q -H . -o "$d/host" "$T/plugloop-host.xc" 2> "$d/host.err"; then
        check other "$SHARED"
    else
        bad "other: did not build"; sed 's/^/        /' "$d/host.err" "$d/p.err" 2>/dev/null | head -3
    fi
    [ $fail = $before ] && echo "PASS  $OTHER's host shares them too"
fi

before=$fail; d="$L/plain"; mkdir -p "$d"
if plugin "$d" "$XC" --bundle-plain && host "$d" "$XC"; then
    check plain "$OWN"
fi
[ $fail = $before ] && echo "PASS  a --bundle-plain plugin keeps its own center and loop"

# A host whose libRuntime's RunLoop.xc differs (a comment): its libRuntime is
# not the one the plugin was built against, so the plugin runs its plain
# build, never bound to copies it was not built with.
before=$fail; d="$L/differs"; mkdir -p "$d"
H="$L/home"; mkdir -p "$H"
cp -R support "$H/support"
mkdir -p "$H/support/crypto" && cp -R ../frameworks/crypto/lib "$H/support/crypto/lib"
rm -rf "$H/support/runtime-lib"
ln -s "$PWD/bin" "$H/bin"
printf '\n// differs\n' >> "$H/support/generic/lib/RunLoop.xc"
mkdir -p "$H/support/runtime-lib/arm64-macos"
if "$XC" -q -O2 -H "$H" --par-style=cpu --emit-runtime "$H/support/generic/lib/Par.xc" \
        -o "$H/support/runtime-lib/arm64-macos/libRuntime.dylib" > "$d/rt.err" 2>&1; then
    if plugin "$d" "$XC" && host "$d" "$XC" -H "$H"; then
        check differs "$OWN"
    fi
else
    bad "differs: the other libRuntime did not build"; sed 's/^/        /' "$d/rt.err" | head -3
fi
[ $fail = $before ] && echo "PASS  a host whose libRuntime's RunLoop differs loads the plugin's plain build"

if [ -x "$OLDXCC" ]; then
    before=$fail; d="$L/oldhost"; mkdir -p "$d"
    if plugin "$d" "$XC" && host "$d" "$OLDXCC"; then
        check oldhost "$OWN"
    fi
    [ $fail = $before ] && echo "PASS  a host built by $v loads the plugin, which keeps its own center and loop"
else
    echo "SKIP  older xcc: no $OLDXCC"
fi

# win64 and x86-64 Linux: the same with a DLL and a shared object, each host
# beside the libRuntime of the xcc that built it.
xbuild() {  # <dir> <arch> <ext> <host xcc> [plugin flags]
    local d=$1 a=$2 e=$3 hc=$4 rt; shift 4
    mkdir -p "$d"
    "$XC" -H "$(homefor $a)" "$@" -A $a --bundle "$d/p" --bundle-key "$L/key" --bundle-version 1.0 --publisher Example \
        -o "$d/p.$e" "$T/plugloop-plugin.xc" > "$d/p.err" 2>&1 \
        || { bad "$a $(basename "$d"): the plugin did not build"; sed 's/^/        /' "$d/p.err" | head -3; return 1; }
    local h=(); [ "$hc" = "$XC" ] && h=(-H "$(homefor $a)")
    "$hc" -q "${h[@]}" -A $a -o "$d/host" "$T/plugloop-host.xc" 2> "$d/host.err" \
        || { bad "$a $(basename "$d"): the host did not build"; sed 's/^/        /' "$d/host.err" | head -3; return 1; }
    if [ "$hc" = "$XC" ]; then rt=$(dirname "$(rowlib $a)")
    else rt="$(dirname "$(dirname "$hc")")/lib/xc/runtime-lib/$ROW"; fi
    cp "$rt"/libRuntime*.$e "$d/" 2>/dev/null
    return 0
}
run_wine() {
    ( cd "$1" && cp host host.exe && XCC_PLUGIN_STORE="Z:$1/store" perl -e 'alarm 120; exec @ARGV' \
      wine ./host.exe "Z:$1/p" 2>/dev/null | tr -d '\r' )
}
run_x86() {
    local rd=/tmp/xc-plugloop-$$-$(basename "$1")
    ssh "$HOST" "rm -rf $rd && mkdir -p $rd" </dev/null
    scp -qr "$1/p" "$1/host" "$1"/libRuntime*.so "$HOST:$rd/" 2>/dev/null
    ssh "$HOST" "cd $rd && XCC_PLUGIN_STORE=$rd/store LD_LIBRARY_PATH=. timeout 60 ./host $rd/p 2>&1; rm -rf $rd" </dev/null
}
xcheck() {  # <dir> <runner> <want> <label>
    local got; got=$($2 "$1")
    [ "$got" = "$3" ] || { bad "$4:"; echo "$got" | sed 's/^/        /'; }
}
xleg() {  # <arch> <ext> <runner> <where>
    local a=$1 e=$2 r=$3 w=$4 before
    if ! rowok $a; then
        echo "SKIP  $a: this host cannot build the $ROW libRuntime"; return
    fi
    before=$fail
    xbuild "$L/$a-new" $a $e "$XC" && xcheck "$L/$a-new" $r "$SHARED" "$a new"
    [ $fail = $before ] && echo "PASS  $a: a plugin's notification and main-loop work reach its host$w"
    before=$fail
    xbuild "$L/$a-plain" $a $e "$XC" --bundle-plain && xcheck "$L/$a-plain" $r "$OWN" "$a plain"
    [ $fail = $before ] && echo "PASS  $a: a --bundle-plain plugin keeps its own center and loop"
    if [ -x "$OLDXCC" ]; then
        before=$fail
        xbuild "$L/$a-oldhost" $a $e "$OLDXCC" && xcheck "$L/$a-oldhost" $r "$OWN" "$a oldhost"
        [ $fail = $before ] && echo "PASS  $a: a host built by $v loads the plugin, which keeps its own center and loop"
    fi
}
if command -v wine > /dev/null 2>&1; then
    export WINEPREFIX="${WINEPREFIX:-$HOME/.wine-gates}" WINEDLLOVERRIDES="winedbg.exe=d"
    ROW=x86_64-windows xleg win64 dll run_wine ""
else
    echo "SKIP  win64: no wine"
fi
HOST=${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}
if [ -n "$HOST" ] && ssh -o BatchMode=yes -o ConnectTimeout=5 "$HOST" true </dev/null 2>/dev/null; then
    ROW=x86_64-linux xleg x86_64 so run_x86 " (run on $HOST)"
else
    echo "SKIP  x86_64: no x86-64 host reachable — built nothing, ran nothing"
fi

[ $fail = 0 ] && echo "plugin-loop: ok" || echo "plugin-loop: $fail failed"
[ $fail = 0 ]
