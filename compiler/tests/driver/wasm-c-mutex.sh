#!/bin/bash
# wasm-c-mutex.sh — every wasm32 module the loader runs exports what the
# loader calls (#2165). The loader allocates a Mutex's word (and a thread's
# stack) from the program's heap through _xtc_alloc / _xtc_free; a module
# that did not export them stopped at its first Mutex.new with
# "_xtc_alloc is not a function". And -Xlinker --export=<name>, which went
# nowhere (wasm32 is written without a linker), exports <name>.
#
# tests/driver/wasm-c-mutex/m.xc locks a Mutex around a call to add.c's
# add2: built with the C file and without it (add2 then an xc function), run
# under node with the loader. Needs node, and clang with the WebAssembly back
# end for the C case; skipped without them.
#
#   bash tests/driver/wasm-c-mutex.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v node >/dev/null || { echo "--- wasm-c-mutex: skipped (no node) ---"; exit 0; }
D=tests/driver/wasm-c-mutex
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
exports() { node -e "const m=new WebAssembly.Module(require('fs').readFileSync('$1'));console.log(WebAssembly.Module.exports(m).map(e=>e.name).join(' '))"; }
run() {   # dir label
    local out; out=$(cd "$1" && perl -e 'alarm 60; exec @ARGV' node m.js 2>&1)
    [ "$out" = "mutex ok, add2 = 42" ] || { echo "FAIL wasm-c-mutex: $2: $out" | head -3; fail=1; }
    for n in _xtc_alloc _xtc_free; do
        exports "$1/m.wasm" | tr ' ' '\n' | grep -qx "$n" || { echo "FAIL wasm-c-mutex: $2: the module does not export $n"; fail=1; }
    done
}
# xc alone: add2 written in xc.
mkdir -p "$W/xc"
sed 's/^extern i32 add2(i32 a, i32 b);/i32 add2(i32 a, i32 b) { return a + b; }/' $D/m.xc > "$W/xc/m.xc"
if perl -e 'alarm 600; exec @ARGV' "$XC" -q -A wasm32 -H . -o "$W/xc/m.wasm" "$W/xc/m.xc" > "$W/b1" 2>&1; then
    run "$W/xc" "xc alone"
else
    echo "FAIL wasm-c-mutex: the xc program does not build"; head -3 "$W/b1"; fail=1
fi
# With the C file, and -Xlinker --export=add2.
mkdir -p "$W/c"
if perl -e 'alarm 600; exec @ARGV' "$XC" -q -A wasm32 -H . -Xlinker --export=add2 -o "$W/c/m.wasm" $D/m.xc $D/add.c > "$W/b2" 2>&1; then
    run "$W/c" "with C"
    exports "$W/c/m.wasm" | tr ' ' '\n' | grep -qx add2 || { echo "FAIL wasm-c-mutex: -Xlinker --export=add2 did not export add2"; fail=1; }
    # An export of nothing is an error, not silence.
    if "$XC" -q -A wasm32 -H . -Wl,--export=no_such_fn -o "$W/c/n.wasm" $D/m.xc $D/add.c > "$W/b3" 2>&1; then
        echo "FAIL wasm-c-mutex: --export=no_such_fn built"; fail=1
    else
        grep -q "no function 'no_such_fn'" "$W/b3" || { echo "FAIL wasm-c-mutex: --export=no_such_fn: unexpected message"; head -2 "$W/b3"; fail=1; }
    fi
elif grep -q "needs a clang with the WebAssembly back end" "$W/b2"; then
    echo "wasm-c-mutex: the C case skipped (no clang with the WebAssembly back end)"
else
    echo "FAIL wasm-c-mutex: the program with C does not build"; head -3 "$W/b2"; fail=1
fi
[ $fail = 0 ] && echo "wasm-c-mutex: ok"
exit $fail
