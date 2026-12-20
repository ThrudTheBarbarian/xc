#!/bin/bash
# browser.sh — Bundle's cache in a browser, IndexedDB (#1764): builds
# tests/bundle/fetch.xc for wasm32 and runs tests/bundle/browser_test.py with
# it in headless Chrome (skipped without Chrome; $CHROME names another).
#
#   bash tests/bundle/browser.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
"$XC" -q -O2 -H . -A wasm32 -o "$W/fetch" tests/bundle/fetch.xc > "$W/b" 2>&1 || { echo "FAIL bundle-browser: build"; head -5 "$W/b"; exit 1; }
python3 tests/bundle/browser_test.py "$W"
