#!/bin/bash
# run.sh — Files on wasm32 in a browser (#1808). app.xc (a directory, text
# written, appended and read, 300 KB of bytes both ways, sizes, exists) under
# node, then in headless Chrome: in the worker run loop over the Origin
# Private File System (opening waits, through JSPI), and through a page's
# file-system worker; each must print what node prints. On the page's own
# thread there are no files: every write answers no, and nothing breaks.
# Then inference_qwen35, which writes its checkpoint with Tensor.save and
# Files and loads it with Qwen35.load, in both browser modes: the fixture's
# output. Skipped without node; the browser legs without Chrome.
#
#   bash tests/wasm32/files/run.sh
set -u
cd "$(dirname "$0")/../../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
T=tests/wasm32/threads
NODE=$(command -v node) || { echo "--- wasm32-files: skipped (no node) ---"; exit 0; }
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
L=$(mktemp -d "${TMPDIR:-/tmp}/wfiles.XXXX"); [ -n "${KEEP:-}" ] || trap 'rm -rf "${L:?}"' EXIT
mkdir -p "$L/site" "$L/cwd"
fail=0
pass() { echo "PASS wasm32-files $*"; }
FAIL() { echo "FAIL wasm32-files $*"; fail=1; }
"$XC" -q -O2 -A wasm32 -H . -o "$L/site/app.wasm" tests/wasm32/files/app.xc > "$L/b1" 2>&1 || { FAIL "app.xc does not build"; head -3 "$L/b1"; exit 1; }
"$XC" -q -O2 -A wasm32 -H . -o "$L/site/q.wasm" tests/fixtures/inference_qwen35.xc > "$L/b2" 2>&1 || { FAIL "inference_qwen35 does not build"; head -3 "$L/b2"; exit 1; }
(cd "$L/cwd" && timeout 300 "$NODE" "$L/site/app.js" > "$L/node.out" 2>&1)
E="$L/node.out"
grep -q '^read bytes back: yes$' "$E" && grep -q '^read text: alpha$' "$E" && pass "node" || { FAIL "node"; cat "$E"; }
(cd "$L/cwd" && timeout 900 "$NODE" "$L/site/q.js" > "$L/qnode.out" 2>&1)
cmp -s "$L/qnode.out" tests/fixtures/inference_qwen35.expected.out && pass "node (inference_qwen35)" || FAIL "node (inference_qwen35)"
if [ -x "$CHROME" ]; then
    page() {   # page <file> <config> <script>
        cat > "$L/site/$1" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>files</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
globalThis.xccOnExit = (c) => put("EXIT " + c);
console.error = (...a) => put("ERR " + a.map(String).join(" "));
$2
</script><script src="$3"></script></body></html>
HTML
    }
    page opfs.html 'globalThis.xccConfig = { runLoop: "worker" };' app.js
    page fsw.html 'globalThis.xccConfig = { runLoop: "worker", fsWorker: true };' app.js
    page plain.html '' app.js
    page qopfs.html 'globalThis.xccConfig = { runLoop: "worker" };' q.js
    page qfsw.html 'globalThis.xccConfig = { runLoop: "worker", fsWorker: true };' q.js
    . $T/pages.sh
    page_server 0 1 "$L/site"; PORT=$PAGE_PORT
    page_chrome 0 "$L/profile"; DP=$PAGE_DPORT
    for p in opfs fsw; do
        page_read "http://127.0.0.1:$PORT/$p.html" 120 $DP "$L/c-$p"
        grep '^OUT ' "$L/c-$p" | sed 's/^OUT //' > "$L/$p.out"
        cmp -s "$L/$p.out" "$E" && pass "chrome ($p)" || { FAIL "chrome ($p)"; diff "$L/$p.out" "$E" | head -6; grep '^ERR' "$L/c-$p" | head -3; }
    done
    page_read "http://127.0.0.1:$PORT/plain.html" 120 $DP "$L/c-plain"
    grep -q '^OUT write text: no$' "$L/c-plain" && grep -q '^EXIT 0' "$L/c-plain" && pass "chrome (the page's thread: no files)" \
        || { FAIL "chrome (the page's thread)"; head -8 "$L/c-plain"; }
    for p in qopfs qfsw; do
        page_read "http://127.0.0.1:$PORT/$p.html" 900 $DP "$L/c-$p"
        grep '^OUT ' "$L/c-$p" | sed 's/^OUT //' > "$L/$p.out"
        cmp -s "$L/$p.out" tests/fixtures/inference_qwen35.expected.out && pass "chrome ($p: inference_qwen35)" \
            || { FAIL "chrome ($p: inference_qwen35)"; diff "$L/$p.out" tests/fixtures/inference_qwen35.expected.out | head -6; grep '^ERR' "$L/c-$p" | head -3; }
    done
    page_stop
else
    echo "wasm32-files: browser legs skipped (no Chrome)"
fi
[ $fail = 0 ] && echo "--- wasm32-files: pass ---" || echo "--- wasm32-files: FAIL ---"
exit $fail
