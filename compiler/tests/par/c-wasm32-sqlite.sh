#!/bin/bash
# c-wasm32-sqlite.sh — SQLite (the amalgamation) for wasm32 (#1092): an
# in-memory database, a table, a transaction, a sum, a text query and the
# library's version, built as one C program and run under Node and (when
# Chrome is here) in a page, against the same program built natively. The
# amalgamation is not in the tree: point
# XC_SQLITE_DIR at a directory with sqlite3.c and sqlite3.h, or the test is
# skipped. A long build (minutes): the nightly, not the quick leg.
#
#   XC_SQLITE_DIR=<dir> bash tests/par/c-wasm32-sqlite.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
XC=${XC:-bin/osx/xcc-xc}
D=${XC_SQLITE_DIR:-}
[ -n "$D" ] && [ -f "$D/sqlite3.c" ] && [ -f "$D/sqlite3.h" ] || { echo "--- c-wasm32-sqlite: skipped (no XC_SQLITE_DIR) ---"; exit 0; }
command -v node >/dev/null 2>&1 || { echo "--- c-wasm32-sqlite: skipped (no node) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
cp "$D/sqlite3.c" "$D/sqlite3.h" tests/par/c-wasm32-sqlite/main.c "$W/"
printf '#define SQLITE_THREADSAFE 0\n#define SQLITE_OMIT_LOAD_EXTENSION 1\n#include "sqlite3.c"\n#include "main.c"\n' > "$W/all.c"
cc -O2 -w -o "$W/native" "$W/all.c" || { echo "FAIL c-wasm32-sqlite: cc does not build it"; exit 1; }
"$W/native" > "$W/native.out"
timeout 1800 "$XC" -q -O2 -A wasm32 -H . -o "$W/sql.wasm" "$W/all.c" > "$W/b" 2>&1 \
    || { echo "FAIL c-wasm32-sqlite: does not build"; grep -v warning "$W/b" | head -3; exit 1; }
timeout 60 node "$W/sql.js" > "$W/wasm.out" 2> "$W/wasm.err"; rc=$?
[ $rc = 0 ] && cmp -s "$W/native.out" "$W/wasm.out" \
    || { echo "FAIL c-wasm32-sqlite: exit $rc"; diff "$W/native.out" "$W/wasm.out" | head -4; head -3 "$W/wasm.err"; exit 1; }
# The same module in a page, on the page's own thread, served without
# cross-origin isolation (no worker, no shared memory), in headless Chrome
# with a profile of its own, through the threads harness's server and
# DevTools client (which waits in real time; a virtual-time budget left a
# loaded host's page empty): the page's output is native's.
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
command -v google-chrome >/dev/null 2>&1 && CHROME=$(command -v google-chrome)
# page_run <site dir> <page> <isolated 0|1> <raw out>: the page in headless
# Chrome with a profile of its own, served by the threads harness's server.
# The page prints "EXIT <code>" when main returns (xccOnExit), and the
# DevTools client reads the page as soon as it has, or after 120 s: a fixed
# wait read a slow page before it was done. The server answers, and Chrome's
# debugging port is retried by the client, before the page is loaded: under
# load either could still be starting, and the page then printed nothing.
page_run() {
    local site=$1 page=$2 iso=$3 raw=$4 port prof sp cp k
    port=$((49200 + RANDOM % 1200)); prof=$(mktemp -d)
    python3 tests/wasm32/threads/serve.py $port $iso "$site" & sp=$!
    for k in $(seq 1 120); do curl -s -o /dev/null "http://127.0.0.1:$port/$page" && break; sleep 0.25; done
    "$CHROME" --headless=new --user-data-dir="$prof" --remote-debugging-port=$((port + 1)) about:blank > /dev/null 2>&1 & cp=$!
    timeout 200 node tests/wasm32/threads/cdp.js "http://127.0.0.1:$port/$page" 120 $((port + 1)) "EXIT " > "$raw" 2>&1
    kill $cp $sp; wait $cp $sp 2>/dev/null
    rm -rf "${prof:?}"
}
if [ -x "$CHROME" ] && command -v python3 >/dev/null 2>&1; then
    cat > "$W/page.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>c-sqlite</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
globalThis.xccOnExit = (c) => put("EXIT " + c);
console.error = (...a) => put("ERR " + a.map(String).join(" "));
</script><script src="sql.js"></script></body></html>
HTML
    page_run "$W" page.html 0 "$W/page.raw"
    grep '^OUT ' "$W/page.raw" | sed 's/^OUT //' > "$W/page.out"
    cmp -s "$W/native.out" "$W/page.out" || { echo "FAIL c-wasm32-sqlite: in Chrome; the page printed:"; head -20 "$W/page.raw"; exit 1; }
else
    echo "c-wasm32-sqlite: no Chrome; the page is not run"
fi
# A database file: filedb.c creates one, closes it, reopens it read only and
# reads it back, under Node (the working directory) and, when Chrome is here,
# in the worker run loop on the origin's private file system.
# opfs_run <site dir> <program.js> <out file>: the program in headless Chrome,
# in the worker run loop (the origin's private file system), through the
# threads harness's server and DevTools client; its standard output to <out>.
opfs_run() {
    local site=$1 js=$2 out=$3
    cat > "$site/opfs.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>c-opfs</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
globalThis.xccOnExit = (c) => put("EXIT " + c);
console.error = (...a) => put("ERR " + a.map(String).join(" "));
globalThis.xccConfig = { runLoop: "worker" };
</script><script src="$js"></script></body></html>
HTML
    page_run "$site" opfs.html 1 "$out.raw"
    grep '^OUT ' "$out.raw" | sed 's/^OUT //' > "$out"
}
cp tests/par/c-wasm32-sqlite/filedb.c "$W/"
printf '#define SQLITE_THREADSAFE 0\n#define SQLITE_OMIT_LOAD_EXTENSION 1\n#include "sqlite3.c"\n#include "filedb.c"\n' > "$W/fall.c"
mkdir -p "$W/fn" "$W/fw" "$W/fsite"
cc -O2 -w -o "$W/fnative" "$W/fall.c" && ( cd "$W/fn" && "$W/fnative" > "$W/fnative.out" )
timeout 1800 "$XC" -q -O2 -A wasm32 -H . -o "$W/fsite/fs.wasm" "$W/fall.c" > "$W/fb" 2>&1 \
    || { echo "FAIL c-wasm32-sqlite: the file database does not build"; grep -v warning "$W/fb" | head -3; exit 1; }
( cd "$W/fw" && timeout 60 node "$W/fsite/fs.js" > "$W/fnode.out" 2>&1 )
cmp -s "$W/fnative.out" "$W/fnode.out" || { echo "FAIL c-wasm32-sqlite: file database under Node"; diff "$W/fnative.out" "$W/fnode.out" | head -4; exit 1; }
if [ -x "$CHROME" ]; then
    opfs_run "$W/fsite" fs.js "$W/fpage.out"
    cmp -s "$W/fnative.out" "$W/fpage.out" || { echo "FAIL c-wasm32-sqlite: file database in Chrome (OPFS); the page printed:"; head -20 "$W/fpage.out.raw"; exit 1; }
fi
# An xc program calling SQLite (prepare, step, columns) with FTS5, built
# with sqlite3.c in one command (each half against the native build).
F5="-DSQLITE_ENABLE_FTS5 -DSQLITE_THREADSAFE=0 -DSQLITE_OMIT_LOAD_EXTENSION"
mkdir -p "$W/x"
"$XC" -q -O2 -H . $F5 -o "$W/x/native" tests/par/c-wasm32-sqlite/xcmain.xc "$W/sqlite3.c" > "$W/x/bn" 2>&1 \
    || { echo "FAIL c-wasm32-sqlite: xc + sqlite3.c natively"; head -3 "$W/x/bn"; exit 1; }
"$W/x/native" > "$W/x/native.out"
timeout 1800 "$XC" -q -O2 -A wasm32 -H . $F5 -o "$W/x/x.wasm" tests/par/c-wasm32-sqlite/xcmain.xc "$W/sqlite3.c" > "$W/x/bw" 2>&1 \
    || { echo "FAIL c-wasm32-sqlite: xc + sqlite3.c for wasm32"; grep -v warning "$W/x/bw" | head -3; exit 1; }
( cd "$W/x" && timeout 60 node x.js > x.out 2>&1 )
cmp -s "$W/x/native.out" "$W/x/x.out" || { echo "FAIL c-wasm32-sqlite: xc + sqlite3.c (FTS5)"; diff "$W/x/native.out" "$W/x/x.out" | head -4; exit 1; }
echo "--- c-wasm32-sqlite: ok ---"
