#!/bin/bash
# c-wasm32.sh — a C program for wasm32 (#1092): the functions xcc reads and
# the object clang compiles from the rest are one module. tests/par/c-wasm32/
# tables.c calls through a table of static function pointers, reads static
# and global data from both halves, and returns i64 and floating-point
# results folded into its exit status; variadic.c calls variadic functions
# clang compiles with ints, long longs and doubles. Under Node each must
# return what clang's native build does. Skipped without a clang that targets wasm32
# ($XTC_WASM_CLANG, LLVM's), wasi-libc's sysroot, or Node.
#
#   bash tests/par/c-wasm32.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
XC=${XC:-bin/osx/xcc-xc}
wcc=""
for c in "${XTC_WASM_CLANG:-}" /opt/homebrew/opt/llvm/bin/clang /usr/local/opt/llvm/bin/clang clang; do
    [ -n "$c" ] && "$c" -target wasm32-wasip1 -c -x c /dev/null -o /dev/null >/dev/null 2>&1 && { wcc=$c; break; }
done
[ -n "$wcc" ] || { echo "--- c-wasm32: skipped (no clang for wasm32) ---"; exit 0; }
sysroot=${XTC_WASI_SYSROOT:-}
[ -n "$sysroot" ] || for s in /opt/homebrew/share/wasi-sysroot /usr/share/wasi-sysroot; do [ -d "$s" ] && { sysroot=$s; break; }; done
[ -n "$sysroot" ] || { echo "--- c-wasm32: skipped (no wasi-libc sysroot) ---"; exit 0; }
command -v node >/dev/null 2>&1 || { echo "--- c-wasm32: skipped (no node) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
for F in tests/par/c-wasm32/*.c; do
    n=$(basename "$F" .c)
    cc -O2 -o "$W/$n.ref" "$F" || { echo "FAIL c-wasm32: cc does not build $n.c"; fail=1; continue; }
    "$W/$n.ref"; want=$?
    "$XC" -q -O2 -A wasm32 -H . -o "$W/$n.wasm" "$F" > "$W/$n.b" 2>&1 \
        || { echo "FAIL c-wasm32: $n.c does not build"; grep -v warning "$W/$n.b" | head -3; fail=1; continue; }
    timeout 30 node "$W/$n.js" > "$W/$n.out" 2>&1; got=$?
    [ "$got" = "$want" ] || { echo "FAIL c-wasm32: $n: exit $got, natively $want"; head -3 "$W/$n.out"; fail=1; }
done
[ $fail = 0 ] && echo "--- c-wasm32: ok ---"
exit $fail
