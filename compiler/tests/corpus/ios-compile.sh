#!/usr/bin/env bash
# ios-compile.sh — every fixture compiles for iOS (#1829).
#
# Nothing else compiles the fixtures for iOS on every change: ios-run.sh needs
# a booted simulator, and the arm64 sweeps build for macOS. So a library
# change that stopped a plain `par` program compiling for iOS (#1828) went
# unseen. This is a compile-only pass (`-A ios -S`, no link, no device), by
# the compiler that ships, xcc-xc (XC= names another).
#
# Every fixture that applies to iOS must compile. One that does not apply says
# so with `//xtc-na: ios — <why>` (or arm64, whose back end iOS is); the rules
# are in fixture-applies.sh. Any other compile failure fails the pass, by
# name.
#
#   bash tests/corpus/ios-compile.sh [name-filter]
#
# IOS_JOBS fixtures compile at a time (default: half the CPUs).
set -u
cd "$(dirname "$0")/../.." || exit 1
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XCC="${XC:-bin/$XC_PLAT/xcc-xc}"
[ -x "$XCC" ] || { echo "!!! $XCC is not built — make bin/$XC_PLAT/xcc-xc, or set XC="; exit 1; }
ONLY="${1:-}"
JOBS=${IOS_JOBS:-$(( ( $(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 2) + 1 ) / 2 ))}
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
. tests/corpus/fixture-applies.sh

# One fixture: its result word (NA, OK or CFAIL), after a detail line for a
# failure.
one() {
    local src=$1 td s
    fixture_applies ios "$src" || { echo NA; return; }
    td=$(mktemp -d "$W/t.XXXXXX")
    s=$(fixture_source "$src" "$td")
    if "$XCC" -q -A ios -H . $(fixture_flags "$src") -S -o "$td/t.s" "$s" 2>"$td/err"; then
        echo OK
    else
        echo "  CFAIL $(basename "$src" .xc): $(sed 's/\x1b\[[0-9;]*m//g' "$td/err" | grep -m1 'error' | cut -c1-200)"
        echo CFAIL
    fi
    rm -rf "$td"
}
export -f one fixture_applies fixture_flags fixture_source
export XCC W
ls tests/fixtures/*.xc | { if [ -n "$ONLY" ]; then grep -- "$ONLY"; else cat; fi; } \
    | xargs -P "$JOBS" -n 1 bash -c 'one "$0"' > "$W/results"
grep -v -E '^(OK|NA|CFAIL)$' "$W/results" | sort
ok=$(grep -c '^OK$' "$W/results"); c=$(grep -c '^CFAIL$' "$W/results"); na=$(grep -c '^NA$' "$W/results")
echo "    compiled=$ok compile-failed=$c not-applicable=$na"
if [ "$ok" -eq 0 ]; then
    echo "!!! no fixture compiled for iOS; the corpus was NOT checked"
    c=1
fi
echo "--- ios-compile: $([ "$c" -eq 0 ] && echo pass || echo FAIL) ---"
[ "$c" -eq 0 ]
