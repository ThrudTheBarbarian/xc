#!/bin/bash
# auto-own-index.sh — a call that writes through a pointer argument only at
# the element its index argument names (#1774): `put(a, i, v)` with
# `void put(u32* a, u32 i, u32 v) { a[i] = v; }`. --par-style=auto lifts a
# loop that passes an outer pointer and the loop's own variable to one, a
# function of the program (L1, and L2 on floats) or of an xc library (P1
# put, P2 putmix, which also reads a[i] and calls a pure function), and the
# library's block keeps the CPU. The lowering places the callee's write and
# read as the block's own, so put(a, 0, v) (S1), put(a, idx[i], v) (S2) and
# put(a, i, a[i + 1]) (S3) stay serial, and so does a callee that writes
# a[i + 1], of the program (S4) or of the library (S5).
#
# The library's interface says `"writes": [[0, 1]]` for put and putmix, and
# it defines __xcc_ownidx_<lib>_<symbol> for each; a program whose block
# relied on one refers to it at load: OiLib rebuilt with put writing a[i + 1]
# (OiLibNext.xc) has no __xcc_ownidx_OiLib_put, and the loader refuses the
# old program rather than letting it race.
#
#   bash tests/par/auto-own-index.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
EXT=$( [ "$PLAT" = osx ] && echo dylib || echo so )
XC=${XC:-bin/$PLAT/xcc-xc}
D=tests/par/auto-own-index
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
L="$W/lib"; mkdir -p "$L"
"$XC" -q -H . -O2 --emit-lib -o "$L/libOiLib.$EXT" "$D/OiLib.xc" > "$W/b" 2>&1 \
    || { echo "FAIL auto-own-index: the library does not build: $(head -c 200 "$W/b")"; exit 1; }
"$XC" -H . -O2 -Wpar-auto -L "$L" -o "$W/use" "$D/use.xc" > "$W/w" 2>&1 \
    || { echo "FAIL auto-own-index: the program does not build: $(head -c 300 "$W/w")"; exit 1; }
line() { grep -n "// $1\$" "$D/use.xc" | cut -d: -f1; }
for v in L1 L2 P1 P2; do
    ln=$(line $v)
    grep -q "use.xc:$ln:[0-9]*:.*became a 'par' block" "$W/w" \
        || { echo "FAIL auto-own-index: $v (line $ln) is not lifted:"; grep "use.xc:$ln:" "$W/w" | sed 's/^.*warning: /    /'; fail=1; }
done
for v in P1 P2; do
    ln=$(line $v)
    grep -q "use.xc:$ln:[0-9]*:.*runs on the CPU only (--par-style), because it calls '.*' from a library" "$W/w" \
        || { echo "FAIL auto-own-index: $v (line $ln) does not keep the CPU"; fail=1; }
done
for v in S1 S2 S3 S4 S5; do
    ln=$(line $v)
    grep -q "use.xc:$ln:[0-9]*:.*runs serially" "$W/w" \
        || { echo "FAIL auto-own-index: $v (line $ln) is not kept serial:"; grep "use.xc:$ln:" "$W/w" | sed 's/^.*warning: /    /'; fail=1; }
done
want="bad=0"
for m in cpu auto; do
    for r in 1 2 3; do
        got=$(DYLD_LIBRARY_PATH="$L" LD_LIBRARY_PATH="$L" XC_PAR=$m "$W/use" 2>&1)
        [ "$got" = "$want" ] || { echo "FAIL auto-own-index: XC_PAR=$m run $r printed '$got'"; fail=1; break; }
    done
done
# The summaries and markers: put and putmix only (mix is pure, putNext
# writes another element); the program refers to put's; the rebuild drops
# it, and the program is refused at load.
grep -aq '"symbol":"put","varargs":false,"writes":\[\[0,1\]\]' "$L/libOiLib.$EXT" \
    || { echo "FAIL auto-own-index: the interface does not give put's pairs"; fail=1; }
! grep -aq '"symbol":"putNext","varargs":false,"writes"' "$L/libOiLib.$EXT" \
    || { echo "FAIL auto-own-index: the interface gives putNext pairs"; fail=1; }
nm -g "$L/libOiLib.$EXT" | grep -q " T _*__xcc_ownidx_OiLib_put$" || { echo "FAIL auto-own-index: the library defines no marker for put"; fail=1; }
nm -g "$L/libOiLib.$EXT" | grep -q " T _*__xcc_ownidx_OiLib_putmix$" || { echo "FAIL auto-own-index: the library defines no marker for putmix"; fail=1; }
! nm -g "$L/libOiLib.$EXT" | grep -Eq "__xcc_ownidx_OiLib_(mix|putNext)$" || { echo "FAIL auto-own-index: mix or putNext has an own-index marker"; fail=1; }
nm -u "$W/use" | grep -q "__xcc_ownidx_OiLib_put$" || { echo "FAIL auto-own-index: the program does not refer to put's marker"; fail=1; }
"$XC" -q -H . -O2 --emit-lib -o "$L/libOiLib.$EXT" "$D/OiLibNext.xc" > "$W/b" 2>&1 \
    || { echo "FAIL auto-own-index: the rebuilt library does not build: $(head -c 200 "$W/b")"; exit 1; }
# (through sh, so the loader's abort is reported there, not here)
if DYLD_LIBRARY_PATH="$L" LD_LIBRARY_PATH="$L" XC_PAR=cpu sh -c '"$0" > "$1" 2>&1' "$W/use" "$W/o" 2> /dev/null; then
    echo "FAIL auto-own-index: the program loaded against the rebuilt library: $(head -c 200 "$W/o")"; fail=1
elif ! grep -q "__xcc_ownidx_OiLib_put" "$W/o"; then
    echo "FAIL auto-own-index: refused, but not for put's marker: $(head -c 200 "$W/o")"; fail=1
fi
# wasm32 honours no summary (no loader checks the markers): P1 stays serial
# there, as before.
mkdir -p "$W/wa"
if "$XC" -q -A wasm32 -O2 --emit-lib -o "$W/wa/libOiLib.wasm" "$D/OiLib.xc" > "$W/al" 2>&1; then
    ln=$(line P1)
    if ! "$XC" -A wasm32 -O2 -Wpar-auto -L "$W/wa" -o "$W/wa/use.html" "$D/use.xc" > "$W/aw" 2>&1; then
        echo "FAIL auto-own-index: the wasm32 program does not build: $(grep -m1 error "$W/aw")"; fail=1
    elif ! grep -q "use.xc:$ln:[0-9]*:.*runs serially" "$W/aw"; then
        echo "FAIL auto-own-index: wasm32 did not keep P1 serial, with no loader to check the marker"; fail=1
    fi
fi
[ $fail = 0 ] && echo "--- auto-own-index: pass ---" || echo "--- auto-own-index: FAIL ---"
exit $fail
