#!/bin/bash
# msl-rotate.sh — rotates in a par block reach the GPU on Metal (#1497).
# Metal's shader compiler stopped with an internal error on a 16-bit rotate
# written as two shifts and an or (x >> s | x << ((16 - s) & 15)) of a value
# masked by a constant, and the block ran on the CPU. The MSL printer now
# writes such a rotate as rotate(); this checks the masked 16-bit case, the
# other widths and the rotate written the other way round: each block runs on
# the GPU (no fallback) and gives the CPU's answer. Skipped off macOS or with
# no Metal device.
#
#   bash tests/par/msl-rotate.sh
set -u
export XC_PAR_REMOTE=none
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
cd "$(dirname "$0")/../.." || exit 2
[ "$XC_PLAT" = osx ] || { echo "msl-rotate: skipped (Metal is macOS only)"; exit 0; }
W=$(mktemp -d "${TMPDIR:-/tmp}/par-rot.XXXXXX")
trap 'rm -rf "${W:?}"' EXIT
cat > "$W/prot.xc" <<'EOF'
#import "Stdio.xc"
#import "Par.xc"
#define N 65536
u32 hsh8(u8* a)  { u32 h = 0; for (u32 i = 0; i < N; i++) : serial h = h * (u32)31 + (u32)a[i]; return h; }
u32 hsh16(u16* a) { u32 h = 0; for (u32 i = 0; i < N; i++) : serial h = h * (u32)31 + (u32)a[i]; return h; }
u32 hsh32(u32* a) { u32 h = 0; for (u32 i = 0; i < N; i++) : serial h = h * (u32)31 + a[i]; return h; }
u32 hsh64(u64* a) { u32 h = 0; for (u32 i = 0; i < N; i++) : serial h = h * (u32)31 + (u32)(a[i] ^ (a[i] >> (u64)32)); return h; }
i32 main(void)
{
    u8* a = new u8[N];
    u8* o8 = new u8[N]; u16* o16 = new u16[N]; u16* l16 = new u16[N];
    u32* o32 = new u32[N]; u64* o64 = new u64[N];
    i32 m = 0x7f;
    for (u32 i = 0; i < N; i++) : serial
        a[i] = (u8)(i * 7);
    // The case Metal's compiler stopped on: a 16-bit value masked by a constant.
    par rot_masked16 { for (u32 i in 0..N) { u16 x = (u16)(m & 48); u8 s = a[i] & (u8)15; u8 t = ((u8)16 - s) & (u8)15;
                                             o16[i] = (u16)((u16)(x >> s) | (u16)(x << t)); } }
    // The same rotate written the other way round.
    par rot_left16 { for (u32 i in 0..N) { u16 x = (u16)(m & 48); u8 s = a[i] & (u8)15; u8 t = ((u8)16 - s) & (u8)15;
                                           l16[i] = (u16)((u16)(x << s) | (u16)(x >> t)); } }
    par rot_8 { for (u32 i in 0..N) { u8 x = a[i]; u8 s = (a[i] >> (u8)3) & (u8)7; u8 t = ((u8)8 - s) & (u8)7;
                                      o8[i] = (u8)((u8)(x >> s) | (u8)(x << t)); } }
    par rot_32 { for (u32 i in 0..N) { u32 x = (u32)a[i] * (u32)2654435761; u32 s = (u32)a[i] & (u32)31; u32 t = ((u32)32 - s) & (u32)31;
                                       o32[i] = (x >> s) | (x << t); } }
    par rot_64 { for (u32 i in 0..N) { u64 x = (u64)a[i] * (u64)0x9e3779b97f4a7c15; u64 s = (u64)a[i] & (u64)63; u64 t = ((u64)64 - s) & (u64)63;
                                       o64[i] = (x >> s) | (x << t); } }
    Stdio.printf("%08x %08x %08x %08x %08x\n", hsh16(o16), hsh16(l16), hsh8(o8), hsh32(o32), hsh64(o64));
    return 0;
}
EOF
fail=0; ran=0
for c in bin/$XC_PLAT/xcc bin/$XC_PLAT/xcc-xc; do
    [ -x "$c" ] || continue
    n=$(basename "$c")
    if ! "$c" -q -O2 -H . -o "$W/prot" "$W/prot.xc" > "$W/e" 2>&1; then
        echo "FAIL $n: does not build"; head -5 "$W/e"; fail=1; continue
    fi
    XC_PAR=cpu "$W/prot" > "$W/cpu" 2>/dev/null
    XC_PAR=gpu XC_PAR_REPORT=1 "$W/prot" > "$W/all" 2>&1
    if ! grep -q "par: opened metal:" "$W/all"; then
        echo "skip $n: no Metal device here"; continue
    fi
    ran=1
    if grep -q "did not compile" "$W/all"; then
        echo "FAIL $n: a rotate block fell back to the CPU: $(grep -m1 'did not compile' "$W/all" | cut -c1-120)"; fail=1; continue
    fi
    for b in rot_masked16 rot_left16 rot_8 rot_32 rot_64; do
        grep -q "par: $b: [0-9]* items on the GPU" "$W/all" || { echo "FAIL $n: $b did not run on the GPU"; fail=1; }
    done
    if grep -v '^par:' "$W/all" | cmp -s - "$W/cpu"; then
        echo "PASS $n: every rotate ran on the GPU and matches the CPU"
    else
        echo "FAIL $n: GPU answers differ from the CPU's"; fail=1
    fi
done
[ $ran = 1 ] || echo "msl-rotate: no Metal device took the blocks here, nothing checked"
exit $fail
