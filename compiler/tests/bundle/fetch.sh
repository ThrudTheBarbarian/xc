#!/bin/bash
# fetch.sh — Bundle.dataForResourceWithSourceUrl (#1764): builds
# tests/bundle/fetch.xc and runs tests/bundle/fetch_test.py with it, which
# serves the resources from a local server and checks that:
#   - an installed resource answers without a fetch;
#   - a missing one is fetched, kept, and the next run answers from the cache
#     with the server gone;
#   - a 404 answers 404 and keeps nothing; no server answers 0;
#   - a matching SHA-256 (either case) is accepted; a wrong one answers 600,
#     warns and keeps nothing; a damaged cache entry is fetched again;
#   - two requests at once for one resource make one fetch;
#   - no temporary file is left in the cache.
# Here by default; with XTC_LINUX_HOST, built for x86-64 Linux and run on that
# host; with XTC_WIN64_HOST, built for win64 and run there (py -3). With
# XTC_WASM=1, built for wasm32 and run here under Node (the cache is files
# there; tests/bundle/browser.sh runs the IndexedDB cache in a browser).
#
#   bash tests/bundle/fetch.sh
#   XTC_LINUX_HOST=<host> bash tests/bundle/fetch.sh
#   XTC_WIN64_HOST=<host> bash tests/bundle/fetch.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
SSHO="-o BatchMode=yes -o LogLevel=ERROR"
build() { "$XC" -q -O2 -H . "$@" -o "$W/fetch$EXE" tests/bundle/fetch.xc > "$W/b" 2>&1 || { echo "FAIL bundle-fetch: build $*"; head -5 "$W/b"; exit 1; }; }
EXE=
if [ -n "${XTC_LINUX_HOST:-}" ]; then
    H=$XTC_LINUX_HOST; build --no-runtime-lib -A x86_64
    RD=$(ssh $SSHO "$H" 'mktemp -d /tmp/xc-bfetch.XXXXXX') || { echo "FAIL bundle-fetch: no scratch dir on $H"; exit 1; }
    scp $SSHO -q "$W/fetch" tests/bundle/fetch_test.py "$H:$RD/" || exit 1
    ssh $SSHO "$H" "cd $RD && python3 fetch_test.py ./fetch; rc=\$?; cd /; rm -rf $RD; exit \$rc" | sed "s/---\$/on $H (x86-64 Linux) ---/"
    exit "${PIPESTATUS[0]}"
fi
if [ -n "${XTC_WIN64_HOST:-}" ]; then
    H=$XTC_WIN64_HOST; EXE=.exe; build --no-runtime-lib -A win64
    D="xc-bfetch-$$"
    ssh $SSHO "$H" "New-Item -ItemType Directory -Force $D | Out-Null" || exit 1
    scp $SSHO -q "$W/fetch.exe" tests/bundle/fetch_test.py "$H:$D/" || exit 1
    ssh $SSHO "$H" "cd $D; py -3 fetch_test.py .\\fetch.exe; \$rc = \$LASTEXITCODE; cd ..; Remove-Item -Recurse -Force $D; exit \$rc" | tr -d '\r' | sed "s/---\$/on $H (win64) ---/"
    exit "${PIPESTATUS[0]}"
fi
if [ -n "${XTC_WASM:-}" ]; then
    build -A wasm32
    python3 tests/bundle/fetch_test.py "$W/fetch.js" | sed "s/---\$/on wasm32 (Node) ---/"
    exit "${PIPESTATUS[0]}"
fi
build
python3 tests/bundle/fetch_test.py "$W/fetch"
