#!/bin/bash
# bounds-view.sh — -fbounds-check counts a block in bytes when it is reached
# through a pointer of another element size (#1058). A u64[1024] block written
# through a u8* view, all 8192 bytes, must pass: the check compared the byte
# index with the block's 1024 elements and stopped at byte 1024. And a 20-byte
# u8 block read through a u64* view must give its two whole words and stop at
# the third (bytes 16..23 end past byte 20), which the element compare let
# through. Both in the full (-fbounds-check) and the light mode; the second
# case also through a loop, whose check the light mode hoists.
#
#   bash tests/driver/bounds-view.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/u8view.xc" <<'XC'
#import "Foundation.xc"
#import "Stdio.xc"
void wipe(u8* p, u32 n) { for (u32 i = (u32)0; i < n; i = i + (u32)1) p[i] = (u8)0; }
i32 main(void)
    {
    u64* block = new u64[1024];
    for (u32 i = (u32)0; i < (u32)1024; i = i + (u32)1) block[i] = (u64)i + (u64)1;
    wipe((u8*)block, (u32)8192);
    Stdio.printf("ok %u\n", (u32)block[1023]);
    return (i32)0;
    }
XC
cat > "$W/u64view.xc" <<'XC'
#import "Foundation.xc"
#import "Stdio.xc"
u64 sumWords(u64* p, u32 n) { u64 s = 0; for (u32 i = (u32)0; i < n; i = i + (u32)1) s = s + p[i]; return s; }
i32 main(i32 argc, u8** argv)
    {
    u8* bytes = new u8[20];
    for (u32 i = (u32)0; i < (u32)20; i = i + (u32)1) bytes[i] = (u8)1;
    u64* w = (u64*)bytes;
    Stdio.printf("two words: %lu\n", (u64)sumWords(w, (u32)2));
    Stdio.printf("after %lu\n", (u64)sumWords(w, (u32)argc + (u32)2));
    return (i32)0;
    }
XC
fail=0
for XC in ${XC:-bin/$PLAT/xcc-xc bin/$PLAT/xcc}; do
    [ -x "$XC" ] || continue
    for m in -fbounds-check -fbounds-check=light; do
        # A program of its own per compiler and mode: a signed Mach-O rebuilt
        # at a path that has run can be killed at launch (status 137).
        t="$W/$(basename "$XC")${m#-fbounds-check}"
        "$XC" -q -O2 $m -H . -o "$t-a" "$W/u8view.xc" > "$W/o" 2>&1 || { echo "FAIL $XC $m: u8view does not build"; head -3 "$W/o"; fail=1; continue; }
        got=$("$t-a" 2>&1 < /dev/null); rc=$?
        [ $rc = 0 ] && [ "$got" = "ok 0" ] || { echo "FAIL $XC $m: a u8 view of a u64 block (status $rc): $(echo "$got" | head -3 | tr '\n' ' ')"; fail=1; }
        "$XC" -q -O2 $m -H . -o "$t-b" "$W/u64view.xc" > "$W/o" 2>&1 || { echo "FAIL $XC $m: u64view does not build"; head -3 "$W/o"; fail=1; continue; }
        "$t-b" > "$W/r" 2>&1 < /dev/null; rc=$?
        if [ $rc != 134 ] || ! grep -q 'out-of-bounds' "$W/r" || [ "$(head -1 "$W/r")" != "two words: 144680345676153346" ] || grep -q '^after' "$W/r"; then
            echo "FAIL $XC $m: a u64 view of a 20-byte block (status $rc): $(head -3 "$W/r" | tr '\n' ' ')"; fail=1
        fi
    done
done
[ $fail = 0 ] && echo "bounds-view: ok"
exit $fail
