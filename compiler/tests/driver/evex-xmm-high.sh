#!/bin/bash
# evex-xmm-high.sh — the AVX-512 registers beyond the first 16 (#24). Each
# assembler (the driver's, via xcc-ln-x86_64 --dump, and the ported one, via
# xtasx86) assembles tests/asm-x86_64/evex_high.s (zmm16-31) and
# evex_xmm_high.s (xmm16-31 in the scalar and 128-bit forms) and must print
# the checked-in dump, whose bytes agree with clang's integrated assembler
# (selfhost/tools/vocab-diff.py, 63 and 35 forms). A legacy instruction that
# names xmm16 must be refused by both. amx.s is the same check for the AMX
# tile instructions and the VNNI and BF16 dot products (#154), whose bytes
# agree with llvm-mc's; a tile load with no index register (the row stride)
# and a tile dot product on vector registers must be refused. crypto.s is the
# same check for the Crypto framework's kernels (#1794): PSHUFB, AESENC,
# AESENCLAST, PCLMULQDQ and PSLLDQ/PSRLDQ, whose bytes agree with llvm-mc's.
#
#   bash tests/driver/evex-xmm-high.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XC_HOST_ARCH=${XC_HOST_ARCH:-$( case "$(uname -m)" in (arm64|aarch64) echo arm64 ;; (*) echo x86_64 ;; esac )}
BIN=bin/$XC_PLAT
LN=$BIN/xcc-ln-x86_64
[ -x "$LN" ] || { echo "evex-xmm-high: $LN is not built"; exit 2; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
"$BIN/xcc" --par-style=cpu -O2 -A "$XC_HOST_ARCH" -H . -o "$W/xtasx86" selfhost/tools/xtasx86.xc \
    -I selfhost/asm -I selfhost/defs > "$W/build.log" 2>&1 \
    || { echo "evex-xmm-high: xtasx86 does not build: $(grep -a error "$W/build.log" | head -2)"; exit 1; }
fail=0
for f in evex_high evex_xmm_high amx crypto; do
    "$LN" --dump "tests/asm-x86_64/$f.s" > "$W/a.txt" 2>&1
    cmp -s "$W/a.txt" "tests/asm-x86_64/$f.dump" \
        || { echo "FAIL $f: the driver's assembler: $(diff "$W/a.txt" "tests/asm-x86_64/$f.dump" | head -3 | tr '\n' ' ')"; fail=1; }
    "$W/xtasx86" "tests/asm-x86_64/$f.s" > "$W/b.txt" 2>&1
    cmp -s "$W/b.txt" "tests/asm-x86_64/$f.dump" \
        || { echo "FAIL $f: the ported assembler: $(diff "$W/b.txt" "tests/asm-x86_64/$f.dump" | head -3 | tr '\n' ' ')"; fail=1; }
done
printf '\t.intel_syntax noprefix\n\t.text\nf:\n\taddss xmm16, xmm1\n' > "$W/bad.s"
"$LN" --dump "$W/bad.s" > "$W/c.txt" 2>&1 && { echo "FAIL: the driver's assembler took a legacy addss xmm16"; fail=1; }
"$W/xtasx86" "$W/bad.s" > "$W/d.txt" 2>&1 && { echo "FAIL: the ported assembler took a legacy addss xmm16"; fail=1; }
for bad in 'tileloadd tmm1, [rsi]' 'tdpbssd xmm0, xmm4, xmm6' 'tilezero tmm8'; do
    printf '\t.intel_syntax noprefix\n\t.text\nf:\n\t%s\n' "$bad" > "$W/bad.s"
    "$LN" --dump "$W/bad.s" > "$W/c.txt" 2>&1 && { echo "FAIL: the driver's assembler took '$bad'"; fail=1; }
    "$W/xtasx86" "$W/bad.s" > "$W/d.txt" 2>&1 && { echo "FAIL: the ported assembler took '$bad'"; fail=1; }
done
[ "$fail" = 0 ] && echo "evex-xmm-high: ok" || echo "evex-xmm-high: FAILED"
exit $fail
