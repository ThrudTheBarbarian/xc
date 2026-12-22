#!/bin/bash
# run.sh — a page's script sees a chain's arrays current (#862): app.xc's
# rounds, in headless Chrome with WebGPU (XC_PAR=gpu). When each round's line
# comes, the script reads b[0] and b[N-1] from the module's memory: both must
# be that round's last value (r * 1000 + 3). A timer reads b[0] while the GPU
# works: every value it sees must belong to a round that has begun. A second
# chain binds one array at two lengths; its sums must match a serial copy's.
# Skipped
# without Chrome, node, or a WebGPU adapter.
#
#   bash tests/wasm32/chain-js/run.sh
set -u
cd "$(dirname "$0")/../../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
T=tests/wasm32/threads
. $T/pages.sh
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
NODE=$(command -v node) || { echo "--- chain-js: skipped (no node) ---"; exit 0; }
[ -x "$CHROME" ] || { echo "--- chain-js: skipped (no Chrome) ---"; exit 0; }
L=$(mktemp -d "${TMPDIR:-/tmp}/chainjs.XXXX"); [ -n "${KEEP:-}" ] || trap 'page_stop; rm -rf "${L:?}"' EXIT
mkdir -p "$L/site"
"$XC" -q -O2 -A wasm32 -H . -Wpar-auto -o "$L/site/app.wasm" tests/wasm32/chain-js/app.xc > "$L/b" 2>&1 \
    || { echo "FAIL chain-js: app.xc does not build"; head -3 "$L/b"; exit 1; }
grep -q "next iteration run as a chain" "$L/b" || { echo "FAIL chain-js: the loop is not a chain"; exit 1; }
cat > "$L/site/app.html" <<'HTML'
<!doctype html><html><head><meta charset="utf-8"></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
let bAt = 0, N = 262144, bad = 0, seen = 0, maxRound = 0;
const word = (i) => new Uint32Array(globalThis.xcc.memory.buffer, bAt, N)[i];
globalThis.xccOut = (s) => {
  put("OUT " + s);
  let m = /^b at (\d+)/.exec(s);
  if (m) { bAt = +m[1]; return; }
  m = /^round (\d+):/.exec(s);
  if (m) {
    const r = +m[1], want = r * 1000 + 3;
    maxRound = r + 1;
    if (word(0) !== want || word(N - 1) !== want) { bad++; put("STALE at round " + r + ": " + word(0) + " " + word(N - 1)); }
  }
};
// While the GPU works: what the script reads is a finished block's, of a
// round that has begun (rounds start at 1; round r's values are r*1000+t).
const tick = setInterval(() => {
  if (!bAt || !globalThis.xcc) return;
  const v = word(0);
  if (v === 0) return;
  seen++;
  const r = Math.floor(v / 1000);
  if (r < 1 || r > Math.max(maxRound, 1) + 1 || v % 1000 > 3) { bad++; put("ODD " + v); }
}, 0);
globalThis.xccOnExit = (c) => { clearInterval(tick); put("SEEN " + seen); put("BAD " + bad); put("EXIT " + c); };
console.error = console.warn = console.log = (...a) => put("ERR " + a.map(String).join(" "));
globalThis.xccEnv = { XC_PAR: "gpu", XC_PAR_REPORT: "1" };
</script><script src="app.js"></script></body></html>
HTML
page_server 0 0 "$L/site"; PORT=$PAGE_PORT
page_chrome 0 "$L/profile" --enable-unsafe-webgpu; DP=$PAGE_DPORT
page_read "http://127.0.0.1:$PORT/app.html" 300 $DP "$L/chrome"
page_stop
grep -q 'items on the GPU' "$L/chrome" || { echo "--- chain-js: skipped (no WebGPU adapter ran) ---"; exit 0; }
fail=0
grep -q '^BAD 0$' "$L/chrome" || { echo "FAIL chain-js: the script read stale or odd values"; grep -E 'STALE|ODD' "$L/chrome" | head -5; fail=1; }
[ "$(grep -c '^OUT round ' "$L/chrome")" = 12 ] || { echo "FAIL chain-js: not every round ran"; fail=1; }
grep -q '^OUT lengths: same$' "$L/chrome" || { echo "FAIL chain-js: an array bound at two lengths came back stale"; fail=1; }
grep -q '^EXIT 0' "$L/chrome" || { echo "FAIL chain-js: the program did not exit 0"; fail=1; }
[ $fail = 0 ] && echo "--- chain-js: pass ($(sed -n 's/^SEEN //p' "$L/chrome") timer reads) ---" || echo "--- chain-js: FAIL ---"
exit $fail
