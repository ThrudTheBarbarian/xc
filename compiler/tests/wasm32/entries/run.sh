#!/bin/bash
# run.sh — entries from the event loop under JSPI (#1811), in headless Chrome
# with WebGPU: app.xc's main never stops running par blocks on the GPU until a
# timer's and a fetch's answers have come. Each answer must run between two
# of main's blocks (never inside one), and its own par block must run on the
# GPU. Skipped without Chrome, node, or a WebGPU adapter.
#
#   bash tests/wasm32/entries/run.sh
set -u
cd "$(dirname "$0")/../../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
T=tests/wasm32/threads
. $T/pages.sh
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
NODE=$(command -v node) || { echo "--- wasm32-entries: skipped (no node) ---"; exit 0; }
[ -x "$CHROME" ] || { echo "--- wasm32-entries: skipped (no Chrome) ---"; exit 0; }
L=$(mktemp -d "${TMPDIR:-/tmp}/ent.XXXX"); [ -n "${KEEP:-}" ] || trap 'page_stop; rm -rf "${L:?}"' EXIT
mkdir -p "$L/site"
"$XC" -q -O2 -A wasm32 -H . -o "$L/site/app.wasm" tests/wasm32/entries/app.xc > "$L/b" 2>&1 \
    || { echo "FAIL wasm32-entries: app.xc does not build"; head -3 "$L/b"; exit 1; }
printf 'alpha' > "$L/site/words.txt"
page_server 0 0 "$L/site" || { echo "FAIL wasm32-entries: the page server did not start"; exit 1; }
PORT=$PAGE_PORT
cat > "$L/site/app.html" <<HTML
<!doctype html><html><head><meta charset="utf-8"><title>entries</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
globalThis.xccOnExit = (c) => put("EXIT " + c);
console.error = console.warn = console.log = (...a) => put("ERR " + a.map(String).join(" "));
globalThis.xccEnv = { XC_PAR: "gpu", XC_PAR_REPORT: "1", XCC_TEST_BASE: "http://127.0.0.1:$PORT/words.txt" };
</script><script src="app.js"></script></body></html>
HTML
page_chrome 0 "$L/profile" --enable-unsafe-webgpu; DP=$PAGE_DPORT
page_read "http://127.0.0.1:$PORT/app.html" 300 $DP "$L/chrome"
page_stop
grep -q 'in_main: .*items on the GPU' "$L/chrome" || { echo "--- wasm32-entries: skipped (no WebGPU adapter ran main's block) ---"; exit 0; }
fail=0
FAIL() { echo "FAIL wasm32-entries: $*"; fail=1; }
grep -q '^EXIT 0' "$L/chrome" || FAIL "main did not return 0"
grep -q "^OUT timer: 131070, main's block whole: yes$" "$L/chrome" || FAIL "the timer's answer is missing or wrong, or came inside main's block"
grep -q "^OUT fetch: 200 alpha 196605, main's block whole: yes$" "$L/chrome" || FAIL "the fetch's answer is missing or wrong, or came inside main's block"
grep -q '^OUT both answered while main ran: yes$' "$L/chrome" || FAIL "the answers did not come while main ran"
grep -q 'main: block .* wrong' "$L/chrome" && FAIL "main's block went wrong"
nc=$(grep -c 'in_callback: .*items on the GPU' "$L/chrome")
[ "$nc" = 2 ] || FAIL "the answers' blocks ran on the GPU $nc times, not 2"
if [ $fail != 0 ]; then grep -v 'items on the GPU\|par: ' "$L/chrome" | head -12; fi
[ $fail = 0 ] && echo "--- wasm32-entries: pass ($(grep -c 'in_main: .*items on the GPU' "$L/chrome") main blocks on the GPU) ---" || echo "--- wasm32-entries: FAIL ---"
exit $fail
