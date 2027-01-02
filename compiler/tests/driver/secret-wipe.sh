#!/bin/bash
# secret-wipe.sh — the wipes of `secret:` storage survive the optimiser on
# every back end (#1605, #2234). A scalar `secret:` local (an integer, a
# bool, a float or a pointer) is cleared by one volatile zero store, an array
# or a struct by a call to Memory.wipe; a :constantTime function's outermost
# scope is left to its frame scrub at return on every target that scrubs
# frames, and wiped at scope exit on xt6502, which has not. Inner scopes of a
# constant-time function keep their wipes. At -O3 each back end's listing
# must keep the array calls in fill and ctOuter and no Memory.wipe call in
# the functions whose secrets are scalars; the program, run on the host,
# reads back zeroes only if the inline stores and the frame scrub survived.
#
#   bash tests/driver/secret-wipe.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
# arm9's libc comes from its sysroot (build.env), where a compiler has no
# default one.
A9SR=${XTC_ARM9_SYSROOT:-$(sed -n 's/^XTC_ARM9_SYSROOT=//p' ../build.env 2>/dev/null | tr -d "\"'")}
fail=0
FAIL() { echo "FAIL secret-wipe: $*"; fail=1; }
cat > "$W/w.xc" <<'XC'
u8* gKey;
u32* gPin;
u32* gT;
u32* gCt;
u32* gIn;
u32* gH;
u32* gZ;
void fill(void)
{
    secret: u8 key[16];
    for (u32 i = 0; i < 16; i++)
        key[i] = (u8)(i + 1);
    gKey = &key[0];
}
u32 early(secret: u32 pin, u32 n)
{
    gPin = &pin;
    for (u32 i = 0; i < n; i++)
    {
        secret: u32 t = pin + i;
        if (i == 2)
            return declassify(t);
    }
    return 0;
}
u32 brk(u32 n)
{
    u32 seen = 0;
    for (u32 i = 0; i < n; i++)
    {
        secret: u32 t = 1000 + i;
        gT = &t;
        seen = seen + 1;
        if (i == 1)
            break;
    }
    return seen;
}
u32 inner(void)
{
    u32* p = (u32*)0;
    {
        secret: u32 t = 77;
        p = &t;
    }
    return declassify(*p);
}
void ctOuter(secret: u32 k) : constantTime
{
    secret: u8 buf[24];
    secret: u32 pin = k;
    for (u32 i = 0; i < 24; i++)
        buf[i] = (u8)(pin + i);
    gCt = &buf[0];
    gPin = &pin;
}
u32 ctInner(secret: u32 k) : constantTime
{
    u32* p = (u32*)0;
    for (u32 i = 0; i < 3; i++)
    {
        secret: u32 t = k + i;
        p = &t;
        gIn = p;
    }
    return declassify(*p);
}
void ctHelper(secret: u32 k) : constantTime
{
    secret: u32 h = k + (u32)1;
    gH = &h;
}
void ctCaller(secret: u32 k) : constantTime
{
    ctHelper(k);
}
void stored(secret: u32 k)
{
    secret: u32 z = k;
    gZ = &z;
}
i32 main(void)
{
    fill();
    u32 v = (u32)gKey[0];
    early((u32)77, 5);
    brk(5);
    ctOuter((u32)3);
    v = v + (u32)gCt[0];
    v = v + ctInner((u32)4);
    v = v + (u32)gIn[0];
    v = v + inner();
    ctCaller((u32)6);
    v = v + (u32)gH[0];
    stored((u32)7);
    v = v + (u32)gZ[0];
    return (i32)v;
}
XC
body() {  # <target> <name> <listing>: one function's text
    case $1 in
        arm64|xt6502)
            awk -v f="_$2:" '$0 == f {p = 1; next} p && /^_[A-Za-z0-9]+:$/ {exit} p' "$3" ;;
        wasm32)
            awk -v f="  (func \$$2" 'index($0, f) == 1 {p = 1; next} p && index($0, "  (func ") == 1 {exit} p' "$3" ;;
        *)
            awk -v f="$2:" '$0 == f {p = 1; next} p && /^[A-Za-z][A-Za-z0-9]*:$/ {exit} p' "$3" ;;
    esac
}
wcalls() {  # Memory.wipe calls in the text on stdin
    grep -ciE '^[[:space:]]*((bl|call|jsr)[[:space:]]+[_$]*Memory\$wipe|LDA #<_Memory\$wipe)[[:space:]]*$'
}
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    for t in arm64 x86_64 win64 arm9 m68k wasm32 xt6502; do
        out="$W/$C.$t.s"
        sys=(); [ $t = arm9 ] && [ -n "$A9SR" ] && sys=(-L "$A9SR")
        "$XC" -q -O3 -A $t -H . ${sys[@]+"${sys[@]}"} -S -o "$out" "$W/w.xc" > "$W/b" 2>&1 \
            || { FAIL "$C $t: does not build"; head -3 "$W/b"; continue; }
        n=$(body $t fill "$out" | wcalls)
        [ "$n" = 1 ] || FAIL "$C $t: fill has $n calls of Memory.wipe, want 1 (its array)"
        for f in early brk inner ctInner ctHelper ctCaller stored; do
            n=$(body $t $f "$out" | wcalls)
            [ "$n" = 0 ] || FAIL "$C $t: $f has $n calls of Memory.wipe, want 0 (a scalar is one store)"
        done
        # The outermost scope of a constant-time function: left to the frame
        # scrub on every target that has one; xt6502 wipes it at scope exit.
        n=$(body $t ctOuter "$out" | wcalls)
        if [ $t = xt6502 ]; then
            [ "$n" = 1 ] || FAIL "$C $t: ctOuter has $n calls of Memory.wipe, want 1 (xt6502 has no frame scrub)"
        else
            [ "$n" = 0 ] || FAIL "$C $t: ctOuter has $n calls of Memory.wipe, want 0 (the frame scrub clears it)"
        fi
    done
done
# Run at -O3 on the host: the bytes read back after an inner scope ended, and
# after a constant-time function returned, are zero only if the stores and
# the frame scrub survived.
if [ "$(uname -m)" = arm64 ] && [ $PLAT = osx ]; then HOST=arm64
elif [ "$(uname -m)" = x86_64 ] && [ $PLAT = linux ]; then HOST=x86_64
else HOST=; fi
if [ -n "$HOST" ]; then
    for XC in $XCS; do
        [ -x "$XC" ] || continue
        C=$(basename "$XC")
        "$XC" -q -O3 -H . -o "$W/$C.bin" "$W/w.xc" > "$W/b" 2>&1 \
            || { FAIL "$C $HOST: does not build to run"; head -3 "$W/b"; continue; }
        "$W/$C.bin"; rc=$?
        [ "$rc" = 0 ] || FAIL "$C $HOST: read back $rc bytes alive, want 0"
    done
fi
[ $fail = 0 ] && echo "--- secret-wipe: pass ---" || echo "--- secret-wipe: FAIL ---"
exit $fail
