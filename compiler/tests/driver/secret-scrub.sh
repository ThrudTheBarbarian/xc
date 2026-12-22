#!/bin/bash
# secret-scrub.sh — a function holding a `secret:` zeroes its frame before it
# returns, on every back end that has a frame to zero (#1605). Builds
# tests/fixtures/secret_scrub.xc with -S at -O3, and the same program without
# `secret:`, for arm64, x86-64, win64, arm9, m68k and wasm32: the listing of
# the secret one must hold the scrub (its loop, for big()'s frame of more than
# 1 KB; on wasm32, the extra memory.fill of each frame) and the plain one must
# not. The fixture's own output, run by the sweeps, checks the frames are
# clear. xt6502 keeps its locals in zero page and has no frame scrub.
#
#   bash tests/driver/secret-scrub.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
F=tests/fixtures/secret_scrub.xc
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
A9SR=${XTC_ARM9_SYSROOT:-$(sed -n 's/^XTC_ARM9_SYSROOT=//p' ../build.env 2>/dev/null | tr -d "\"'")}
sed 's/secret: u32 k/u32 k/' $F > "$W/plain.xc"
fail=0
FAIL() { echo "FAIL secret-scrub: $*"; fail=1; }
count() {  # <target> <listing>: scrub marks in it
    case $1 in
        m68k)   grep -c '^\.Lscr[0-9]*:' "$2" ;;
        wasm32) grep -c 'memory\.fill' "$2" ;;
        *)      grep -c '_scrub_[0-9]*:' "$2" ;;
    esac
}
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    for t in arm64 x86_64 win64 arm9 m68k wasm32; do
        sys=(); [ $t = arm9 ] && [ -n "$A9SR" ] && sys=(-L "$A9SR")
        for v in secret plain; do
            src=$F; [ $v = plain ] && src="$W/plain.xc"
            "$XC" -q -O3 -A $t -H . ${sys[@]+"${sys[@]}"} -S -o "$W/$v.s" "$src" > "$W/b" 2>&1 \
                || { FAIL "$C $t $v: does not build"; head -3 "$W/b"; continue 2; }
        done
        s=$(count $t "$W/secret.s"); p=$(count $t "$W/plain.s")
        if [ $t = wasm32 ]; then
            [ "$s" -gt "$p" ] || FAIL "$C $t: $s memory.fill with secret:, $p without"
        else
            [ "$s" -ge 1 ] && [ "$p" = 0 ] || FAIL "$C $t: $s scrub loops with secret:, $p without"
        fi
    done
done
[ $fail = 0 ] && echo "--- secret-scrub: pass ---" || echo "--- secret-scrub: FAIL ---"
exit $fail
