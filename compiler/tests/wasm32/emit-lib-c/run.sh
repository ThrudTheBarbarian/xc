#!/bin/bash
# emit-lib-c — a wasm32 library with C code in it (#1234): CLib.xc and clib.c
# built in one command with --emit-lib, then an app that #imports <CLib> and
# runs under Node. The C code has static data, a table of function pointers
# (called through the table), a pointer stored in its data (relocated when the
# library loads), a counter it writes, and a loop clang turns into strlen,
# which the library takes from wasi-libc (a member without state of its own);
# then a library whose C uses stdio and the heap, which the app supplies.
# Skipped without a clang for wasm32, wasi-libc or Node.
#
#   XC=bin/osx/xcc-xc bash tests/wasm32/emit-lib-c/run.sh
set -u
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
XC=${XC:-$ROOT/bin/osx/xcc-xc}
case "$XC" in /*) ;; *) XC="$ROOT/$XC" ;; esac
wcc=""
for c in "${XTC_WASM_CLANG:-}" /opt/homebrew/opt/llvm/bin/clang /usr/local/opt/llvm/bin/clang clang; do
    [ -n "$c" ] && "$c" -target wasm32-wasip1 -c -x c /dev/null -o /dev/null >/dev/null 2>&1 && { wcc=$c; break; }
done
[ -n "$wcc" ] || { echo "--- emit-lib-c: skipped (no clang for wasm32) ---"; exit 0; }
command -v node >/dev/null 2>&1 || { echo "--- emit-lib-c: skipped (no node) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
cp "$ROOT"/tests/wasm32/emit-lib-c/*.c "$ROOT"/tests/wasm32/emit-lib-c/*.xc "$W/"
cd "$W" || exit 1
"$XC" --emit-lib -A wasm32 -O2 -H "$ROOT" -q -o libCLib CLib.xc clib.c > b1 2>&1 || { echo "FAIL emit-lib-c: the library does not build"; head -3 b1; exit 1; }
"$XC" -A wasm32 -O2 -H "$ROOT" -q -L . -o app app.xc > b2 2>&1 || { echo "FAIL emit-lib-c: the app does not build"; head -3 b2; exit 1; }
got=$(timeout 30 node app.js 2>&1)
want="apply 5625 namelen 4 3 third 5 calls 4"
[ "$got" = "$want" ] || { echo "FAIL emit-lib-c: '$got', want '$want'"; exit 1; }
# One C library for the app and its libraries: CLib2's C calls malloc,
# snprintf, printf and free, which an app with no C of its own supplies and
# exports (app2), or an app with C code of its own (app3, appc.c), so every
# module has one stdout and one heap and the lines come out in order.
"$XC" --emit-lib -A wasm32 -O2 -H "$ROOT" -q -o libCLib2 CLib2.xc clib2.c > b3 2>&1 || { echo "FAIL emit-lib-c: libCLib2 does not build"; head -3 b3; exit 1; }
"$XC" -A wasm32 -O2 -H "$ROOT" -q -L . -o app2 app2.xc > b4 2>&1 || { echo "FAIL emit-lib-c: app2 does not build"; head -3 b4; exit 1; }
got=$(timeout 30 node app2.js 2>&1 | tr '\n' '|')
want="app before|lib says v=41|app after 42|lib says v=7|app end 8|"
[ "$got" = "$want" ] || { echo "FAIL emit-lib-c: app2 '$got', want '$want'"; exit 1; }
"$XC" -A wasm32 -O2 -H "$ROOT" -q -L . -o app3 app3.xc appc.c > b5 2>&1 || { echo "FAIL emit-lib-c: app3 does not build"; head -3 b5; exit 1; }
got=$(timeout 30 node app3.js 2>&1 | tr '\n' '|')
want="app3 before|app C 10|lib says v=10|app3 end 11|"
[ "$got" = "$want" ] || { echo "FAIL emit-lib-c: app3 '$got', want '$want'"; exit 1; }
echo "--- emit-lib-c: ok ---"
