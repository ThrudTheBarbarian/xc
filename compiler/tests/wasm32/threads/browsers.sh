#!/bin/bash
# browsers.sh — the threads_*.xc fixtures as wasm32 in real browsers: headless
# Chrome (over the DevTools protocol) and headless Firefox (over WebDriver
# BiDi), each page served cross-origin isolated (COOP + COEP) by serve.py,
# its output read back from the page. Then once WITHOUT the headers, where the
# loader must refuse with the message naming them. Not in the gate (it needs
# the two browsers); run by hand after a loader or back-end change:
#
#   XC=bin/osx/xcc-xc bash tests/wasm32/threads/browsers.sh
#
# Safari has no headless mode and its driver needs "Allow Remote Automation",
# so it is checked by hand: serve a page with serve.py and open it.
set -u
cd "$(dirname "$0")/../../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
D=tests/wasm32/threads
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
FIREFOX=${FIREFOX:-/Applications/Firefox.app/Contents/MacOS/firefox}
NODE=$(command -v node) || { echo "SKIP browsers: no node"; exit 0; }
L=$(mktemp -d "${TMPDIR:-/tmp}/wthr.XXXX"); trap 'rm -rf "$L"' EXIT
mkdir -p "$L/site"
page() {   # page <base>: stdout into #o, errors too
    cat > "$L/site/$1.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>$1</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
globalThis.xccOnExit = (c) => put("EXIT " + c);
const ce = console.error.bind(console);
console.error = (...a) => { put("ERR " + a.map(String).join(" ")); ce(...a); };
</script><script src="$1.js"></script></body></html>
HTML
}
FIX=$(ls tests/fixtures/threads_*.xc)
for f in $FIX; do
    b=$(basename "$f" .xc)
    "$XC" -q -A wasm32 -H . -o "$L/site/$b.wasm" "$f" > "$L/$b.build" 2>&1 || { echo "FAIL $b: build"; continue; }
    page "$b"
done
rc=0
. $D/pages.sh
page_server 0 1 "$L/site" || { echo "FAIL browsers: the isolated page server did not start"; rc=1; }
PORT=$PAGE_PORT
page_server 0 0 "$L/site" || { echo "FAIL browsers: the plain page server did not start"; rc=1; }
PORT0=$PAGE_PORT
# why <raw>: one line saying why a page's run failed, from what page_read and
# the client recorded in <raw>.diag and what the page printed.
why() {
    local raw=$1 e
    if grep -q "is not on port" "$raw.diag" 2>/dev/null; then grep -m1 "is not on port" "$raw.diag" | sed 's/^\[[^]]*\] //'
    elif grep -q "client exited\|client error" "$raw.diag" 2>/dev/null; then grep -m1 "client exited\|client error" "$raw.diag" | sed 's/^\[[^]]*\] //'
    elif grep -q "did not come" "$raw.diag" 2>/dev/null; then grep -m1 "did not come" "$raw.diag" | sed 's/^\[[^]]*\] //'
    elif e=$(grep -m1 '^EXIT ' "$raw") && [ "$e" != "EXIT 0" ]; then echo "the program ended with ${e#EXIT }"
    else echo "its output is not the expected output"; fi
}
check() {   # check <browser> <base> <output file>
    grep '^OUT ' "$3" | sed 's/^OUT //' > "$3.out"
    if diff -q "$3.out" "tests/fixtures/$2.expected.out" > /dev/null; then echo "PASS $1 $2"
    else
        echo "FAIL $1 $2: $(why "$3")"
        [ -s "$3.diag" ] && sed 's/^/    diag: /' "$3.diag" | head -20
        grep -E '^(ERR|EXIT) ' "$3" | head -10 | sed 's/^/    page: /'
        diff "tests/fixtures/$2.expected.out" "$3.out" | head -10 | sed 's/^/    diff: /'
        rc=1
    fi
}
if [ -x "$CHROME" ]; then
    page_chrome 0 "$L/chrome"; DP=$PAGE_DPORT
    for f in $FIX; do
        b=$(basename "$f" .xc)
        page_read "http://127.0.0.1:$PORT/$b.html" 60 $DP "$L/chrome_$b"
        check chrome "$b" "$L/chrome_$b"
    done
    # Not isolated: refused, with an error that names the header it needs.
    page_read "http://127.0.0.1:$PORT0/threads_spawn_join.html" 30 $DP "$L/chrome_noiso" "require-corp"
    if grep -q 'Cross-Origin-Embedder-Policy: require-corp' "$L/chrome_noiso"; then echo "PASS chrome refuses without isolation"
    else
        echo "FAIL chrome refuses without isolation: the page does not name the header it needs"
        [ -s "$L/chrome_noiso.diag" ] && sed 's/^/    diag: /' "$L/chrome_noiso.diag" | head -20
        sed 's/^/    page: /' "$L/chrome_noiso" | head -10
        rc=1
    fi
else
    echo "SKIP chrome: none at $CHROME"
fi
if [ -x "$FIREFOX" ]; then
    n=0
    for f in $FIX; do
        b=$(basename "$f" .xc)
        n=$((n + 1))
        page_firefox 0 "$L/ff$n"; FP=$PAGE_DPORT
        page_read "http://127.0.0.1:$PORT/$b.html" 60 $FP "$L/firefox_$b"
        check firefox "$b" "$L/firefox_$b"
        page_close
    done
else
    echo "SKIP firefox: none at $FIREFOX"
fi
page_stop
echo "--- wasm32 threads in browsers: $([ $rc = 0 ] && echo pass || echo FAIL) ---"
exit $rc
