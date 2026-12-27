#!/bin/bash
# run.sh — reproducible builds (#1605: a user checks that an installed IPC
# worker is the published source by rebuilding it). The compiler and the IPC
# test worker are each built twice by $XC, from two copies of their sources
# in directories whose paths differ (in length, too), with the same compiler
# and support tree, and the two builds must be the same byte for byte: a
# source path, a timestamp, padding or anything else of the build's own that
# creeps into an output fails here before a release. (What the toolchain's
# own location adds, the runtime library's search path, is the same for both
# builds here; a published binary is rebuilt with the same xcc release at its
# default install path.)
# Prints "--- repro: pass ---", or the first differing file and offset and
# exits non-zero.
#
#   [XC=<xcc>] bash tests/repro/run.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
case "$(uname -m)" in
    arm64|aarch64) ARCHLIB=arm64 ;;
    *) ARCHLIB=x86_64 ;;
esac
[ -x "$XC" ] || { echo "--- repro: skipped (no $XC) ---"; exit 0; }
XC=$(cd "$(dirname "$XC")" && pwd)/$(basename "$XC")
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
A="$W/a"
B="$W/build-copy-with-a-longer-path"
H=$(pwd)
INCS="-I $H/../frameworks/crypto/lib -I $H/support/generic/lib -I $H/support/$ARCHLIB/lib -I selfhost/lexer -I selfhost/defs -I selfhost/preproc
      -I selfhost/parser -I selfhost/sema -I selfhost/ir -I selfhost/opt -I selfhost/codegen -I selfhost/asm
      -I selfhost/link -I selfhost/driver -I selfhost/xcparser -I selfhost/xcparser/internal"
t0=$(date +%s)
for D in "$A" "$B"; do
    mkdir -p "$D/tests" "$D/out"
    cp -R selfhost "$D/"
    cp -R tests/ipc "$D/tests/"
    ( cd "$D" && "$XC" -q -O2 --par-style=cpu -H "$H" -D XCC_VERSION='"repro"' -o out/xcc selfhost/tools/xcc.xc $INCS ) \
        > "$D/xcc.log" 2>&1 || { echo "FAIL repro: the compiler does not build in $(basename "$D")"; head -3 "$D/xcc.log"; exit 1; }
    ( cd "$D" && "$XC" -q -O2 -H "$H" -o out/worker tests/ipc/worker.xc ) \
        > "$D/worker.log" 2>&1 || { echo "FAIL repro: the IPC worker does not build in $(basename "$D")"; head -3 "$D/worker.log"; exit 1; }
done
fail=0
for f in xcc worker; do
    if ! cmp -s "$A/out/$f" "$B/out/$f"; then
        first=$(cmp "$A/out/$f" "$B/out/$f" 2>&1 | head -1)
        echo "FAIL repro: $f differs between the two builds: $first"
        fail=1
    fi
done
t1=$(date +%s)
[ $fail = 0 ] && echo "--- repro: pass (compiler and IPC worker, $((t1 - t0)) s) ---"
exit $fail
