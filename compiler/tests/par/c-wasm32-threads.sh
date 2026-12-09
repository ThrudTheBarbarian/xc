#!/bin/bash
# c-wasm32-threads.sh — C code in a wasm32 program that starts threads
# (#1235): C thread-locals and errno per thread, libc's thread identity, a
# recursive mutex, under Node and (when Chrome is here) in a page. With
# XC_SQLITE_DIR (a directory with sqlite3.c), also SQLite built thread-safe
# and used by two xc threads at once (a long build: the nightly).
#
#   bash tests/par/c-wasm32-threads.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
XC=${XC:-bin/osx/xcc-xc}
command -v node >/dev/null 2>&1 || { echo "--- c-wasm32-threads: skipped (no node) ---"; exit 0; }
S=tests/par/c-wasm32-threads
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
for O in 0 2; do
    timeout 900 "$XC" -q -O$O -A wasm32 -H . -o "$W/t$O.wasm" $S/main.xc $S/lib.c > "$W/b" 2>&1 \
        || { echo "FAIL c-wasm32-threads: -O$O does not build"; grep -v warning "$W/b" | head -3; exit 1; }
    timeout 60 node "$W/t$O.js" > "$W/t$O.out" 2> "$W/t$O.err"; rc=$?
    [ $rc = 0 ] && cmp -s $S/expected "$W/t$O.out" \
        || { echo "FAIL c-wasm32-threads: -O$O exit $rc"; diff $S/expected "$W/t$O.out" | head -4; head -3 "$W/t$O.err"; exit 1; }
done
# In a page: headless Chrome on the threads harness's cross-origin-isolated
# server, the program in the worker run loop.
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
command -v google-chrome >/dev/null 2>&1 && CHROME=$(command -v google-chrome)
if [ -x "$CHROME" ]; then
    mkdir "$W/site"
    cp "$W/t2.js" "$W/t2.wasm" "$W/site/"
    cat > "$W/site/t.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>c-threads</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
console.error = (...a) => put("ERR " + a.map(String).join(" "));
globalThis.xccConfig = { runLoop: "worker" };
</script><script src="t2.js"></script></body></html>
HTML
    port=$((49800 + RANDOM % 600)); prof=$(mktemp -d)
    python3 tests/wasm32/threads/serve.py $port 1 "$W/site" & sp=$!
    "$CHROME" --headless=new --user-data-dir="$prof" --remote-debugging-port=$((port + 1)) about:blank > /dev/null 2>&1 & cp=$!
    sleep 3
    timeout 90 node tests/wasm32/threads/cdp.js "http://127.0.0.1:$port/t.html" 15 $((port + 1)) 2>&1 | grep '^OUT ' | sed 's/^OUT //' > "$W/page.out"
    kill $cp $sp; wait $cp $sp 2>/dev/null
    rm -rf "${prof:?}"
    cmp -s $S/expected "$W/page.out" || { echo "FAIL c-wasm32-threads: in Chrome"; diff $S/expected "$W/page.out" | head -4; exit 1; }
else
    echo "c-wasm32-threads: no Chrome; the page is not run"
fi
D=${XC_SQLITE_DIR:-}
if [ -n "$D" ] && [ -f "$D/sqlite3.c" ]; then
    timeout 1800 "$XC" -q -O2 -A wasm32 -H . -DSQLITE_THREADSAFE=1 -DSQLITE_OMIT_LOAD_EXTENSION \
        -o "$W/sq.wasm" $S/sqlite.xc "$D/sqlite3.c" > "$W/b" 2>&1 \
        || { echo "FAIL c-wasm32-threads: SQLite does not build"; grep -v warning "$W/b" | head -3; exit 1; }
    want="threadsafe 1 rows 400 sum 239800 own 500500 500500"
    got=$(timeout 120 node "$W/sq.js" 2>&1)
    [ "$got" = "$want" ] || { echo "FAIL c-wasm32-threads: SQLite from two threads: $got" | head -3; exit 1; }
else
    echo "c-wasm32-threads: no XC_SQLITE_DIR; SQLite is not run"
fi
echo "--- c-wasm32-threads: ok ---"
