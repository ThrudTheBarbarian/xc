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
# Files in a page: fileio.c in headless Chrome's worker run loop, on the
# origin's private file system, when Chrome is here.
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
# opfs_run <site dir> <program.js> <out file> [config]: the program in headless Chrome,
# in the worker run loop (the origin's private file system), through the
# threads harness's server and DevTools client; its standard output to <out>.
opfs_run() {
    local site=$1 js=$2 out=$3 conf=${4:-}
    cat > "$site/opfs.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>c-opfs</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
console.error = (...a) => put("ERR " + a.map(String).join(" "));
globalThis.xccConfig = { runLoop: "worker"$conf };
</script><script src="$js"></script></body></html>
HTML
    local port=$((49200 + RANDOM % 600)) prof
    prof=$(mktemp -d)
    python3 tests/wasm32/threads/serve.py $port 1 "$site" & local sp=$!
    "$CHROME" --headless=new --user-data-dir="$prof" --remote-debugging-port=$((port + 1)) about:blank > /dev/null 2>&1 & local cp=$!
    sleep 3
    timeout 90 node tests/wasm32/threads/cdp.js "http://127.0.0.1:$port/opfs.html" 15 $((port + 1)) 2>&1 | grep '^OUT ' | sed 's/^OUT //' > "$out"
    kill $cp $sp; wait $cp $sp 2>/dev/null
    rm -rf "${prof:?}"
}
if [ -x "$CHROME" ] && [ -f "$W/fileio.js" ]; then
    opfs_run "$W" fileio.js "$W/fileio.page.out"
    cmp -s "$W/fileio.page.out" "$W/fileio.ref.out" || { echo "FAIL c-wasm32: fileio in Chrome (OPFS)"; diff "$W/fileio.ref.out" "$W/fileio.page.out" | head -4; fail=1; }
    # Through a file-system worker, as a browser without JSPI runs it (#1170).
    opfs_run "$W" fileio.js "$W/fileio.fsw.out" ", fsWorker: true"
    cmp -s "$W/fileio.fsw.out" "$W/fileio.ref.out" || { echo "FAIL c-wasm32: fileio in Chrome through a file-system worker"; diff "$W/fileio.ref.out" "$W/fileio.fsw.out" | head -4; fail=1; }
else
    echo "c-wasm32: no Chrome; files on OPFS are not run"
fi
[ $fail = 0 ] && echo "--- c-wasm32: ok ---"
exit $fail
