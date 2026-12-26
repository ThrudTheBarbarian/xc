# row-home.sh — sourced by the tests that build an xc library and its client
# for another target than the host's (#1642).
#
# A program that links an xc library shares the library's runtime, libRuntime,
# so a cross-built library and client need the target row's libRuntime. A
# gate tree builds only the host's row, on purpose: a cross-built gate program
# keeps its runtime its own, so it still runs on the host it is copied to.
# Such a test builds the row it needs into a home of its own instead, and
# hands that to -H:
#
#   . "$T/row-home.sh"            (after ROOT, BIN and TMP are set)
#   "$BIN/xcc" -A x86_64 -H "$(homefor x86_64)" ...
#
# homefor <arch> names the tree itself when the row's libRuntime is built
# there, or for a target that does not share one (its programs keep their
# own), and otherwise a home under $TMP whose support/ is the tree's (by
# symlink) plus that row's libRuntime, built once by this tree's xcc-xc.

# The row a library-sharing -A names, and its library's extension; nothing for
# a target whose programs keep their runtime their own.
_row_of() {
    case "$1" in
        x86_64|x86_64-linux) echo "x86_64-linux so" ;;
        arm64-linux)         echo "arm64-linux so" ;;
        android|arm64-android) echo "arm64-android so" ;;
        arm64|arm64-macos)   echo "arm64-macos dylib" ;;
        win64|x86_64-windows) echo "x86_64-windows dll" ;;
    esac
}

homefor() {
    local re row ext home
    re=$(_row_of "$1")
    [ -n "$re" ] || { echo "$ROOT"; return; }
    row=${re% *}; ext=${re#* }
    [ -f "$ROOT/support/runtime-lib/$row/libRuntime.$ext" ] && { echo "$ROOT"; return; }
    home="$TMP/home-$row"
    # A row this host cannot build (the macOS one needs the macOS SDK): said
    # once, and the tree named, whose build of a library's client is refused.
    [ -f "$home.cannot" ] && { echo "$ROOT"; return 1; }
    if [ ! -f "$home/support/runtime-lib/$row/libRuntime.$ext" ]; then
        mkdir -p "$home/support/runtime-lib/$row"
        local e
        for e in "$ROOT"/support/*; do
            [ "$(basename "$e")" = runtime-lib ] || ln -sfn "$e" "$home/support/$(basename "$e")"
        done
        # The Crypto framework's files the standard library compiles in, where an
        # install has them (#1794).
        ln -sfn "$ROOT/../frameworks/crypto" "$home/support/crypto"
        for e in "$ROOT"/support/runtime-lib/*; do
            [ -e "$e" ] && ln -sfn "$e" "$home/support/runtime-lib/$(basename "$e")"
        done
        "$BIN/xcc-xc" -q -O2 -A "$row" -H "$ROOT" --par-style=cpu --emit-runtime \
            "$ROOT/support/generic/lib/Par.xc" -o "$home/support/runtime-lib/$row/libRuntime.$ext" \
            >"$home.err" 2>&1 || { echo "row-home: this host cannot build libRuntime for $row" >&2; : > "$home.cannot"; rm -f "$home/support/runtime-lib/$row/libRuntime.$ext"; echo "$ROOT"; return 1; }
    fi
    echo "$home"
}

# homewithout <arch>: a home whose support/ is the tree's (by symlink) but
# without the row's libRuntime: the tree before that row's runtime is built,
# so a test can cover both states whatever this tree holds (#1838).
homewithout() {
    local re row home e
    re=$(_row_of "$1")
    [ -n "$re" ] || { echo "$ROOT"; return; }
    row=${re% *}
    home="$TMP/bare-$row"
    if [ ! -d "$home/support" ]; then
        mkdir -p "$home/support/runtime-lib"
        for e in "$ROOT"/support/*; do
            [ "$(basename "$e")" = runtime-lib ] || ln -sfn "$e" "$home/support/$(basename "$e")"
        done
        # The Crypto framework's files the standard library compiles in, where an
        # install has them (#1794).
        ln -sfn "$ROOT/../frameworks/crypto" "$home/support/crypto"
        for e in "$ROOT"/support/runtime-lib/*; do
            [ -e "$e" ] && [ "$(basename "$e")" != "$row" ] && ln -sfn "$e" "$home/support/runtime-lib/$(basename "$e")"
        done
    fi
    echo "$home"
}

# rowlib <arch>: the row's libRuntime that a program homefor built links, to
# copy beside it on the host that runs it; nothing for a target without one.
rowlib() {
    local re row ext
    re=$(_row_of "$1")
    [ -n "$re" ] || return 0
    row=${re% *}; ext=${re#* }
    echo "$(homefor "$1")/support/runtime-lib/$row/libRuntime.$ext"
}

# rowok <arch>: whether a program that links an xc library can be built for
# <arch> here: the row's libRuntime is in the tree, or this host can build it
# (a Linux host cannot build the macOS one). A test skips, saying so, what it
# cannot build.
rowok() {
    local re row ext h
    re=$(_row_of "$1")
    [ -n "$re" ] || return 0
    row=${re% *}; ext=${re#* }
    h=$(homefor "$1")
    [ -f "$h/support/runtime-lib/$row/libRuntime.$ext" ]
}
