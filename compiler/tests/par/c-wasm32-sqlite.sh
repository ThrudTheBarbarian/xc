#!/bin/bash
# c-wasm32-sqlite.sh — SQLite (the amalgamation) for wasm32 (#1092): an
# in-memory database, a table, a transaction, a sum, a text query and the
# library's version, built as one C program and run under Node, against the
# same program built natively. The amalgamation is not in the tree: point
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
echo "--- c-wasm32-sqlite: ok ---"
