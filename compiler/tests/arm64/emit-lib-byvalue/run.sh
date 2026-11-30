#!/bin/bash
# A library's functions and methods that return a class by value, called by a
# client that sees only the library's interface: as a dylib (--emit-lib) and
# as an object (-c), each half built by both compilers.
#
# A bare class return is a reference unless the body returns an instance (a
# local stack instance, a by-value parameter), and the client has no body to
# look at, so the interface records which. Without it the client took the
# returned instance as a reference and read garbage.
#   bash tests/arm64/emit-lib-byvalue/run.sh
set -e
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
BIN="$ROOT/bin/osx"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
DIR="$ROOT/tests/arm64/emit-lib-byvalue"
WANT=$'makeBox n=5 m=6 t=5\nsame n=5 m=6 t=5\nbumped n=6 r.n=5\nof sum=306\ndoubled sum=612\ntags=1\ntags after=0'

for LIBC in xcc xcc-xc; do
  for APPC in xcc xcc-xc; do
    TMP="$(mktemp -d)"
    ( cd "$TMP"
      "$BIN/$LIBC" --emit-lib -A arm64 -H "$ROOT" -q -o libBoxLib.dylib "$DIR/BoxLib.xc"
      "$BIN/$APPC" -A arm64 -H "$ROOT" -q -L . -o app "$DIR/app.xc"
      OUT="$(./app)"
      [ "$OUT" = "$WANT" ] || { echo "FAIL: dylib lib=$LIBC app=$APPC produced:" >&2
                                echo "$OUT" >&2; exit 1; }
      rm -f libBoxLib.dylib app
      mkdir obj && cd obj
      "$BIN/$LIBC" -A arm64 -H "$ROOT" -q -c "$DIR/BoxLib.xc" -o BoxLib.o
      "$BIN/$APPC" -A arm64 -H "$ROOT" -q -L . -c "$DIR/app.xc" -o app.o
      "$BIN/$APPC" -A arm64 -H "$ROOT" -q app.o BoxLib.o -o app
      OUT="$(./app)"
      [ "$OUT" = "$WANT" ] || { echo "FAIL: object lib=$LIBC app=$APPC produced:" >&2
                                echo "$OUT" >&2; exit 1; }
    )
    rm -rf "$TMP"
  done
done
echo "PASS"
