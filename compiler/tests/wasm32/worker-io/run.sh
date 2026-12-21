#!/bin/bash
# run.sh — a wasm32 program in worker mode that waits on the loader's ring
# with a Url.fetch and a Bundle fetch in flight (#1769 follow-up): builds
# tests/wasm32/worker-io/app.xc and runs tests/wasm32/worker-io/run_test.py
# with it in headless Chrome (skipped without Chrome; $CHROME names another).
#
#   bash tests/wasm32/worker-io/run.sh
set -u
cd "$(dirname "$0")/../../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
"$XC" -q -O2 -H . -A wasm32 -o "$W/app" tests/wasm32/worker-io/app.xc > "$W/b" 2>&1 || { echo "FAIL worker-io: build"; head -5 "$W/b"; exit 1; }
python3 tests/wasm32/worker-io/run_test.py "$W"
