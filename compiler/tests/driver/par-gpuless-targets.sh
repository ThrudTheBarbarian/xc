#!/bin/bash
# par-gpuless-targets.sh — a par program compiles for every target without a
# GPU runtime: arm9, iOS and m68k (2026-12-22). ParDevice asks Par for the
# GPU's identity (its hardware key, #1740), which the full Par defined only
# where a GPU runtime is, so a plain par block did not compile for arm9 or
# iOS. No sweep runs par fixtures there (asm-arm32 skips a fixture that does
# not compile), so this checks it directly, with -S (no sysroot needed).
#
#   bash tests/driver/par-gpuless-targets.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
for t in arm9 ios m68k; do
    for f in tests/fixtures/par_fuse.xc tests/fixtures/par_alternate_blocks.xc; do
        [ -f "$f" ] || { echo "FAIL par-gpuless-targets: no $f"; fail=1; continue; }
        if "$XC" -q -O2 -A $t -H . -S -o "$W/$t.s" "$f" > "$W/b" 2>&1; then
            echo "PASS par-gpuless-targets: $(basename "$f") for $t"
        else
            echo "FAIL par-gpuless-targets: $(basename "$f") does not compile for $t"; sed 's/^/    /' "$W/b" | head -3; fail=1
        fi
    done
done
[ $fail = 0 ] && echo "--- par-gpuless-targets: pass ---" || echo "--- par-gpuless-targets: FAIL ---"
exit $fail
