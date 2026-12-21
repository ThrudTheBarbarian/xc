#!/bin/bash
# auto-lib-effects.sh — a library's interface says which of its functions
# and static methods are pure (#1589): the result depends on the arguments'
# values alone, no memory touched. --par-style=auto then lifts a loop that
# calls one (P1 a function, P2 a static method) as it would a visible callee,
# and the block keeps the CPU (the library's code has no GPU version). A
# callee that writes through its argument only at the element the loop owns
# (W1, put(a, i, v) writing a[i]) is lifted too (#1774). A callee that writes a
# global (G1) or reads through its argument (R1) keeps its loop serial.
#
# The library defines __xcc_pure_<lib>_<symbol> for each pure one, and a
# program whose block relied on it refers to it at load: FxLib rebuilt with
# mix writing a global (FxLibImpure.xc) has no __xcc_pure_FxLib_mix, and the
# loader refuses the old program rather than letting it race. arm64 and
# x86-64 targets, whose loaders check.
#
#   bash tests/par/auto-lib-effects.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
EXT=$( [ "$PLAT" = osx ] && echo dylib || echo so )
XC=${XC:-bin/$PLAT/xcc-xc}
D=tests/par/auto-lib-effects
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
L="$W/lib"; mkdir -p "$L"
"$XC" -q -H . -O2 --emit-lib -o "$L/libFxLib.$EXT" "$D/FxLib.xc" > "$W/b" 2>&1 \
    || { echo "FAIL auto-lib-effects: the library does not build: $(head -c 200 "$W/b")"; exit 1; }
"$XC" -H . -O2 -Wpar-auto -L "$L" -o "$W/use" "$D/use.xc" > "$W/w" 2>&1 \
    || { echo "FAIL auto-lib-effects: the program does not build: $(head -c 300 "$W/w")"; exit 1; }
line() { grep -n "// $1\$" "$D/use.xc" | cut -d: -f1; }
for v in P1 P2 W1; do
    ln=$(line $v)
    grep -q "use.xc:$ln:[0-9]*:.*became a 'par' block" "$W/w" \
        || { echo "FAIL auto-lib-effects: $v (line $ln) is not lifted:"; grep "use.xc:$ln:" "$W/w" | sed 's/^.*warning: /    /'; fail=1; }
    grep -q "use.xc:$ln:[0-9]*:.*runs on the CPU only (--par-style), because it calls '.*' from a library" "$W/w" \
        || { echo "FAIL auto-lib-effects: $v (line $ln) does not keep the CPU"; fail=1; }
done
for v in G1 R1; do
    ln=$(line $v)
    grep -q "use.xc:$ln:[0-9]*:.*runs serially" "$W/w" \
        || { echo "FAIL auto-lib-effects: $v (line $ln) is not kept serial:"; grep "use.xc:$ln:" "$W/w" | sed 's/^.*warning: /    /'; fail=1; }
done
want="bad=0"
for m in cpu auto; do
    for r in 1 2 3; do
        got=$(DYLD_LIBRARY_PATH="$L" LD_LIBRARY_PATH="$L" XC_PAR=$m "$W/use" 2>&1)
        [ "$got" = "$want" ] || { echo "FAIL auto-lib-effects: XC_PAR=$m run $r printed '$got'"; fail=1; break; }
    done
done
# The markers: defined by the library for mix and Fx.spread only, referred
# to by the program; the impure rebuild drops mix's, and the program is
# refused at load.
nm -g "$L/libFxLib.$EXT" | grep -q " T _*__xcc_pure_FxLib_mix$" || { echo "FAIL auto-lib-effects: the library defines no marker for mix"; fail=1; }
nm -g "$L/libFxLib.$EXT" | grep -q " T _*__xcc_pure_FxLib_Fx\$spread$" || { echo "FAIL auto-lib-effects: the library defines no marker for Fx.spread"; fail=1; }
! nm -g "$L/libFxLib.$EXT" | grep -Eq "__xcc_pure_FxLib_(put|count|next)$" || { echo "FAIL auto-lib-effects: an impure function has a marker"; fail=1; }
nm -u "$W/use" | grep -q "__xcc_pure_FxLib_mix$" || { echo "FAIL auto-lib-effects: the program does not refer to mix's marker"; fail=1; }
"$XC" -q -H . -O2 --emit-lib -o "$L/libFxLib.$EXT" "$D/FxLibImpure.xc" > "$W/b" 2>&1 \
    || { echo "FAIL auto-lib-effects: the impure library does not build: $(head -c 200 "$W/b")"; exit 1; }
# (through sh, so the loader's abort is reported there, not here)
if DYLD_LIBRARY_PATH="$L" LD_LIBRARY_PATH="$L" XC_PAR=cpu sh -c '"$0" > "$1" 2>&1' "$W/use" "$W/o" 2> /dev/null; then
    echo "FAIL auto-lib-effects: the program loaded against the impure library: $(head -c 200 "$W/o")"; fail=1
elif ! grep -q "__xcc_pure_FxLib_mix" "$W/o"; then
    echo "FAIL auto-lib-effects: refused, but not for mix's marker: $(head -c 200 "$W/o")"; fail=1
fi
# Another row's loader: win64 imports the marker from the DLL by name (a
# Windows loader refuses the program when the DLL does not export it,
# STATUS_ENTRYPOINT_NOT_FOUND; Wine binds a missing import to a stub, so only
# the import is checked here), and the impure DLL does not export it. ELF rows
# (Linux, Android) refer to it by a load-time GLOB_DAT relocation, as the
# host's ELF build above does. wasm32 honours no summary: the loop stays
# serial there, as before.
ROOT=$(pwd); BIN=$(cd "$(dirname "$XC")" && pwd); TMP=$W
. tests/crossmod/row-home.sh
mkdir -p "$W/win" "$W/wini"
if "$XC" -q -A win64 -H "$(homefor win64)" -O2 --emit-lib -o "$W/win/libFxLib.dll" "$D/FxLib.xc" > "$W/wl" 2>&1; then
    "$XC" -q -A win64 -H "$(homefor win64)" -O2 -L "$W/win" -o "$W/win/use.exe" "$D/use.xc" > "$W/wu" 2>&1 \
        || { echo "FAIL auto-lib-effects: the win64 program does not build: $(head -c 200 "$W/wu")"; fail=1; }
    [ -f "$W/win/use.exe" ] && { grep -aq "__xcc_pure_FxLib_mix" "$W/win/use.exe" \
        || { echo "FAIL auto-lib-effects: the win64 program does not import mix's marker"; fail=1; }; }
    grep -aq "__xcc_pure_FxLib_mix" "$W/win/libFxLib.dll" \
        || { echo "FAIL auto-lib-effects: the win64 library does not export mix's marker"; fail=1; }
    "$XC" -q -A win64 -H "$(homefor win64)" -O2 --emit-lib -o "$W/wini/libFxLib.dll" "$D/FxLibImpure.xc" > "$W/wl" 2>&1 \
        && { ! grep -aq "__xcc_pure_FxLib_mix" "$W/wini/libFxLib.dll" \
        || { echo "FAIL auto-lib-effects: the impure win64 library exports mix's marker"; fail=1; }; }
fi
mkdir -p "$W/wa"
if "$XC" -q -A wasm32 -O2 --emit-lib -o "$W/wa/libFxLib.wasm" "$D/FxLib.xc" > "$W/al" 2>&1; then
    ln=$(line P1)
    if ! "$XC" -A wasm32 -O2 -Wpar-auto -L "$W/wa" -o "$W/wa/use.html" "$D/use.xc" > "$W/aw" 2>&1; then
        echo "FAIL auto-lib-effects: the wasm32 program does not build: $(grep -m1 error "$W/aw")"; fail=1
    elif ! grep -q "use.xc:$ln:[0-9]*:.*runs serially" "$W/aw"; then
        echo "FAIL auto-lib-effects: wasm32 did not keep P1 serial, with no loader to check the marker"; fail=1
    fi
fi
[ $fail = 0 ] && echo "--- auto-lib-effects: pass ---" || echo "--- auto-lib-effects: FAIL ---"
exit $fail
