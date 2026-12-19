#!/bin/bash
# arm9-data-reach.sh — an arm9 image past its 32-bit address space is refused
# (#1739). The commons' offsets wrapped past 4 GB, and a size over 2 GB was
# written negative, so the assembler gave the global no room, and the link
# went through. Not a negative fixture: bin/<plat>/xcc needs the arm9 sysroot
# to reach the link (passed as -L), so it is run here only when
# XTC_ARM9_SYSROOT is set; bin/<plat>/xcc-xc always.
#
#   bash tests/driver/arm9-data-reach.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
REF=bin/$PLAT/xcc; XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/big.xc" <<'XC'
u8 first[3000000000];
u8 second[3000000000];
u64 after[4];
i32 main(void)
{
    first[0] = (u8)1;
    second[0] = (u8)3;
    after[3] = (u64)5;
    return (i32)first[0] + (i32)second[0] + (i32)after[3];
}
XC
want="arm9 code reaches 4 GB, so its code and data must stay under 3.75 GB"
fail=0
cs="$XC"
[ -n "${XTC_ARM9_SYSROOT:-}" ] && [ -x "$REF" ] && cs="$cs $REF"
sys=(); [ -n "${XTC_ARM9_SYSROOT:-}" ] && sys=(-L "$XTC_ARM9_SYSROOT")
for c in $cs; do
    "$c" -q -A arm9 -O2 -H . ${sys[@]+"${sys[@]}"} -o "$W/big" "$W/big.xc" > "$W/out" 2>&1
    rc=$?
    if [ $rc = 0 ] || ! grep -qF "$want" "$W/out"; then
        echo "FAIL $c: want the refusal '$want', got status $rc:"; head -3 "$W/out"; fail=1
    fi
done
[ $fail = 0 ] && echo "arm9-data-reach: ok"
exit $fail
