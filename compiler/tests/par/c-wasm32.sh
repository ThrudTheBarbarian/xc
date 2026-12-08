#!/bin/bash
# c-wasm32.sh — a C program for wasm32 (#1092): the functions xcc reads and
# the object clang compiles from the rest are one module. tests/par/c-wasm32/
# tables.c calls through a table of static function pointers, reads static
# and global data from both halves, and returns i64 and floating-point
# results folded into its exit status; variadic.c calls variadic functions
# clang compiles with ints, long longs and doubles; libc.c and stdio.c use
# wasi-libc (its members taken by need, the allocator xc's): formatting,
# sorting, strings, the heap, stdout and stderr, the environment, argv and
# atexit; fileio.c writes, reads, seeks, renames and removes files (each
# program runs in a directory of its own). Under Node each must return, print to standard output and print
# to standard error what clang's native build does. Skipped without a clang that targets wasm32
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
    mkdir -p "$W/$n.rd" "$W/$n.wd"
    ( cd "$W/$n.rd" && XCC_C_WASM32_TEST=yes "$W/$n.ref" > "$W/$n.ref.out" 2> "$W/$n.ref.err" ); want=$?
    "$XC" -q -O2 -A wasm32 -H . -o "$W/$n.wasm" "$F" > "$W/$n.b" 2>&1 \
        || { echo "FAIL c-wasm32: $n.c does not build"; grep -v warning "$W/$n.b" | head -3; fail=1; continue; }
    ( cd "$W/$n.wd" && XCC_C_WASM32_TEST=yes timeout 30 node "$W/$n.js" > "$W/$n.out" 2> "$W/$n.err" ); got=$?
    [ "$got" = "$want" ] || { echo "FAIL c-wasm32: $n: exit $got, natively $want"; head -3 "$W/$n.err"; fail=1; }
    cmp -s "$W/$n.out" "$W/$n.ref.out" || { echo "FAIL c-wasm32: $n: standard output differs"; diff "$W/$n.ref.out" "$W/$n.out" | head -4; fail=1; }
    cmp -s "$W/$n.err" "$W/$n.ref.err" || { echo "FAIL c-wasm32: $n: standard error differs"; diff "$W/$n.ref.err" "$W/$n.err" | head -4; fail=1; }
done
[ $fail = 0 ] && echo "--- c-wasm32: ok ---"
exit $fail
