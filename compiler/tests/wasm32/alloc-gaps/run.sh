#!/bin/bash
# #1997: on wasm32 an allocation does not walk past free blocks too small for
# it. prog.xc times 2,000 allocations after 64,000 small gaps against none,
# checks a freed block is reused by its size, and that Heap counts the blocks
# on the small blocks' lists; threads.xc shares those lists between two
# threads; growth.xc frees 64 MB of small blocks and then allocates 32 MB,
# which must fit in them instead of growing the heap; gaps.xc times 2,000
# allocations after 64,000 gaps against 4,000 gaps and checks blocks over
# 1024 bytes and small blocks are reused by size (#2166); regrow.xc grows the
# heap in 1 MB blocks after 128,000 small gaps and checks the gaps are not
# sorted again for every growth (#2196). All run under node, at -O0 and -O2.
# Usage: bash tests/wasm32/alloc-gaps/run.sh   (from compiler/; XC=... to choose the compiler)
set -e
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
BIN="$ROOT/bin/osx"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
XC="${XC:-$BIN/xcc-xc}"
case "$XC" in /*) ;; *) XC="$PWD/$XC" ;; esac
command -v node > /dev/null || { echo "alloc-gaps: skipped (no node)"; exit 0; }
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
D="$ROOT/tests/wasm32/alloc-gaps"
cd "$TMP"
fail=0
for O in 0 2; do
    if "$XC" -A wasm32 -H "$ROOT" -q -O$O -o g$O "$D/prog.xc" > b.log 2>&1; then
        out="$(node g$O.js 2>&1)"
        [ "$out" = "alloc-gaps: ok" ] && echo "PASS alloc-gaps -O$O" || { echo "FAIL alloc-gaps -O$O: $out"; fail=1; }
    else
        echo "FAIL alloc-gaps -O$O: does not build"; sed 's/^/  /' b.log | head -10; fail=1
    fi
    if "$XC" -A wasm32 -H "$ROOT" -q -O$O -o r$O "$D/growth.xc" > b.log 2>&1; then
        out="$(node r$O.js 2>&1)"
        [ "$out" = "growth: ok" ] && echo "PASS alloc-gaps growth -O$O" || { echo "FAIL alloc-gaps growth -O$O: $out"; fail=1; }
    else
        echo "FAIL alloc-gaps growth -O$O: does not build"; sed 's/^/  /' b.log | head -10; fail=1
    fi
    if "$XC" -A wasm32 -H "$ROOT" -q -O$O -o t$O "$D/threads.xc" > b.log 2>&1; then
        out="$(node t$O.js 2>&1)"
        [ "$out" = "bad 0 0" ] && echo "PASS alloc-gaps threads -O$O" || { echo "FAIL alloc-gaps threads -O$O: $out"; fail=1; }
    else
        echo "FAIL alloc-gaps threads -O$O: does not build"; sed 's/^/  /' b.log | head -10; fail=1
    fi
    if "$XC" -A wasm32 -H "$ROOT" -q -O$O -o p$O "$D/gaps.xc" > b.log 2>&1; then
        out="$(node p$O.js 2>&1)"
        [ "$out" = "gaps: ok" ] && echo "PASS alloc-gaps gaps -O$O" || { echo "FAIL alloc-gaps gaps -O$O: $out"; fail=1; }
    else
        echo "FAIL alloc-gaps gaps -O$O: does not build"; sed 's/^/  /' b.log | head -10; fail=1
    fi
    if "$XC" -A wasm32 -H "$ROOT" -q -O$O -o q$O "$D/regrow.xc" > b.log 2>&1; then
        out="$(node q$O.js 2>&1)"
        [ "$out" = "regrow: ok" ] && echo "PASS alloc-gaps regrow -O$O" || { echo "FAIL alloc-gaps regrow -O$O: $out"; fail=1; }
    else
        echo "FAIL alloc-gaps regrow -O$O: does not build"; sed 's/^/  /' b.log | head -10; fail=1
    fi
done
exit $fail
