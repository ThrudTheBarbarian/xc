#!/bin/bash
# 091 — a wasm32 library making a VIRTUAL call on an object the APP created.
#
# The library and the app each compile their own copy of the prelude classes,
# so each has its own `String$vtbl`. The object crossing the boundary carries
# the APP's table and the library indexes it with the LIBRARY's number: before
# the fix those were 110 and "no slot at all", which wasm reports as
# "null function or function signature mismatch" from inside SLib$lenOf.
#
# Not a build test. It has to RUN — the module instantiates fine either way,
# and the whole point of 091 is that the failure is at the call.
set -u
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
cd "$(dirname "$0")" || exit 1
ROOT=$(cd ../.. && pwd)
XCC=${XCC:-$ROOT/bin/$XC_PLAT/xcc-xc}
# ABSOLUTE before the cd below, or a relative $XCC vanishes the moment we move
# into the work dir — and the fallback then reports "library did not build",
# which is a lie about the compiler rather than about the path.
case "$XCC" in /*) ;; *) XCC=$ROOT/$XCC;; esac
[ -x "$XCC" ] || XCC=$ROOT/bin/linux/xcc-xc
command -v node >/dev/null || { echo "091: SKIP (no node)"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cp SLib.xc sapp.xc "$W/" || exit 1
cd "$W" || exit 1
"$XCC" -q -A wasm32 --emit-lib -H "$ROOT" -o libSLib SLib.xc >build.log 2>&1 \
    || { echo "091: FAIL (library did not build)"; sed 's/^/    /' build.log|head -5; exit 1; }
"$XCC" -q -A wasm32 -L . -H "$ROOT" -o sapp sapp.xc >>build.log 2>&1 \
    || { echo "091: FAIL (app did not build)"; sed 's/^/    /' build.log|head -5; exit 1; }
out=$(node sapp.js 2>&1)
echo "$out" | grep -q 'lenOwn 3' || { echo "091: FAIL — library's own object"; echo "$out"|head -3; exit 1; }
echo "$out" | grep -q 'lenOf  6' || { echo "091: FAIL — APP's object across the boundary"; echo "$out"|head -3; exit 1; }
echo "091: PASS (lenOwn 3, lenOf 6 — both vtable directions)"
# A global and a free function the library defines, which the app declares
# itself (`extern`, and a prototype): both are imported from the library's
# package, not from `env`, which no host supplies (#648). The app writes 10,
# the library adds one.
echo "$out" | grep -q 'global 11' || { echo "extern global: FAIL"; echo "$out"|head -3; exit 1; }
echo "extern global: PASS (global 11)"

# A struct-returning library function: the app's import must carry the same
# hidden result pointer the library's export takes, or the arguments arrive
# shifted by one (make 0) and a call inside an `if` leaves two values on the
# stack, which fails validation. Built at -O0 and -O2.
for opt in -O0 -O2; do
    "$XCC" -q -A wasm32 $opt -L . -H "$ROOT" -o sapp$opt sapp.xc >>build.log 2>&1 \
        || { echo "sret: FAIL (app did not build at $opt)"; exit 1; }
    out=$(node sapp$opt.js 2>&1)
    echo "$out" | grep -q 'make   73' || { echo "sret: FAIL at $opt — struct result from the library"; echo "$out"|head -3; exit 1; }
done
echo "sret: PASS (make 73 at -O0 and -O2)"

# #2219: Socket.closeFd calls _socket_closeFd, which is defined only under
# _SOCKET_UNIX. Socket.xc must still compile for wasm32: these three fixtures
# import it.
for f in event_queue event_queue_targets foundation_socket; do
    "$XCC" -q -A wasm32 -O2 -H "$ROOT" -o "$W/$f" "$ROOT/tests/fixtures/$f.xc" > "$W/$f.log" 2>&1 \
        || { echo "socket compile: FAIL ($f)"; sed 's/^/    /' "$W/$f.log" | head -5; exit 1; }
done
echo "socket compile: PASS (event_queue, event_queue_targets, foundation_socket)"
