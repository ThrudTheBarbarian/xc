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
# The same module in a page, headless Chrome on a plain local server (not
# cross-origin isolated), when Chrome is here: the page's output is native's.
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
command -v google-chrome >/dev/null 2>&1 && CHROME=$(command -v google-chrome)
if [ -x "$CHROME" ] && command -v python3 >/dev/null 2>&1; then
    port=$((20000 + $$ % 20000))
    ( cd "$W" && exec python3 -m http.server $port ) >/dev/null 2>&1 &
    srv=$!
    sleep 1
    "$CHROME" --headless=new --virtual-time-budget=10000 --dump-dom "http://localhost:$port/sql.html" 2>/dev/null \
        | sed -n '/<pre id="out">/,/<\/pre>/p' | sed -e 's/<pre id="out">//' -e 's/<\/pre>//' | grep . > "$W/page.out"
    kill $srv; wait $srv 2>/dev/null
    cmp -s "$W/native.out" "$W/page.out" || { echo "FAIL c-wasm32-sqlite: in Chrome"; diff "$W/native.out" "$W/page.out" | head -4; exit 1; }
else
    echo "c-wasm32-sqlite: no Chrome; the page is not run"
fi
echo "--- c-wasm32-sqlite: ok ---"
