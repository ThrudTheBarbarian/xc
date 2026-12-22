#!/usr/bin/env bash
# asm-arm32/run.sh — the in-house ARM32 assembler against arm-none-eabi-as.
#
# `xcc -A arm9 -c` assembles with XAArm32Assembler and writes the object with
# XTElf32Writer, so that no host needs a cross-toolchain to produce arm9 code —
# not a Windows box, and not the Cortex-A9 itself, which has no gcc. This is the
# check that the bytes are the SAME bytes gcc's assembler would have produced.
#
# Two corpora, and the second is the one that matters:
#
#   1. tests/asm-arm32/*.s — hand-written, one file per instruction family.
#      Cheap, and it pins each encoding to a form a human chose.
#   2. Every fixture, compiled to `.s` and assembled both ways. This is what
#      found the real gaps: `vld1.8`/`vst1.8` (every struct copy), the NEON
#      integer set (the whole auto-vectoriser) and the atomics
#      (`dmb`/`ldrexh`/`strexh`, every threaded program) were all missing from
#      the subset while corpus 1 read 4/4 — green because nothing exercised
#      them, which is this project's most persistent trap.
#
# The oracle's absence is reported LOUDLY and exits non-zero: an assembler
# compared against nothing is not an assembler that agrees with anything.
#
#   bash tests/asm-arm32/run.sh [n-fixtures]     (default: all)
#
# SHARD_I/SHARD_N: compare only the fixtures whose index mod N is I, so hosts
# can split the sweep (the hand-written encodings run in shard 0 only). The
# fixtures of a shard run ASM32_JOBS at a time (default: half the CPUs); nearly
# all the time is the compile to arm9.
#
# The fixtures are compiled by both drivers, bin/<plat>/xcc-xc and
# bin/<plat>/xcc (XC= names others, space-separated), and each one's code is
# compared. Every fixture that applies to arm9 must compile in each (#1829):
# one that
# does not apply says so with `//xtc-na: arm9 — <why>` (tests/corpus/
# fixture-applies.sh has the rules), and any other that fails to compile fails
# the section, by name. It used to count as a skip, and the section failed
# only when none compiled, so a change that broke a whole family of programs
# for arm9 passed.
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$ROOT"
XCS="${XC:-bin/$XC_PLAT/xcc-xc bin/$XC_PLAT/xcc}"; LN="bin/$XC_PLAT/xcc-ln-arm9"
[ -x "$LN" ] || LN="bin/linux/xcc-ln-arm9"
for x in $XCS; do
    [ -x "$x" ] || { echo "!!! $x is not built — build it, or set XC="; exit 1; }
done
SR="${XTC_ARM9_SYSROOT:-}"
LIMIT="${1:-0}"
SI=${SHARD_I:-0}; SN=${SHARD_N:-1}
JOBS=${ASM32_JOBS:-$(( ( $(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 2) + 1 ) / 2 ))}

command -v arm-none-eabi-as >/dev/null || {
    echo "!!! arm-none-eabi-as is not on PATH — the oracle is absent, NOTHING was checked"
    exit 1
}
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
fail=0

# Compare one .s file, assembled both ways, by its .text bytes, in a
# directory of its own (so several can run at once).
cmp_one() {   # <file> <label> <extra-as-flags…>
    local f="$1" label="$2" d r; shift 2
    d=$(mktemp -d "$W/c.XXXXXX")
    arm-none-eabi-as -mcpu=cortex-a9 -mfpu=neon "$@" -o "$d/a.o" "$f" 2>/dev/null || { rm -rf "$d"; return 2; }
    arm-none-eabi-objcopy -O binary --only-section=.text "$d/a.o" "$d/a.bin"
    "$LN" --object "$f" "$d/b.o" 2>"$d/err" || {
        echo "  UNSUPPORTED $label: $(sed 's/.*assembly: //' "$d/err" | head -1)"; rm -rf "$d"; return 3
    }
    arm-none-eabi-objcopy -O binary --only-section=.text "$d/b.o" "$d/b.bin"
    if cmp -s "$d/a.bin" "$d/b.bin"; then r=0
    else echo "  DIFFERS $label at $(cmp "$d/a.bin" "$d/b.bin" 2>&1 | head -1)"; r=1; fi
    rm -rf "$d"; return $r
}

hp=0; hf=0
if [ "$SI" -eq 0 ]; then
    echo "--- hand-written encodings ---"
    for f in tests/asm-arm32/*.s; do
        cmp_one "$f" "$(basename "$f")" && hp=$((hp+1)) || { hf=$((hf+1)); fail=1; }
    done
    echo "    identical=$hp not-identical=$hf"
fi

echo "--- every fixture, as the back end actually emits it ---"
. tests/corpus/fixture-applies.sh
# One fixture: compiles it for arm9 with each driver and compares; prints a
# result word per driver (NA once when it does not apply to arm9, CFAIL when
# it does and does not compile) after any detail lines.
one() {
    local src=$1 td t s x label
    fixture_applies arm9 "$src" || { echo NA; return; }
    td=$(mktemp -d "$W/t.XXXXXX"); t="$td/t.s"
    s=$(fixture_source "$src" "$td")
    for x in $XCS; do
        label="$(basename "$src" .xc) ($(basename "$x"))"
        if ! "$x" -q -A arm9 -L "$SR" $(fixture_flags "$src") -S -o "$t" "$s" 2>"$td/err"; then
            echo "  CFAIL $label: $(sed 's/\x1b\[[0-9;]*m//g' "$td/err" | grep -m1 'error' | cut -c1-200)"
            echo CFAIL; continue
        fi
        cmp_one "$t" "$label" -mfloat-abi=softfp
        case $? in
            0) echo PASS ;;
            1) echo DIFF ;;
            2) echo ORACLE ;;             # the ORACLE could not assemble it
            3) echo UNSUP ;;              # outside our subset — a gap, not a pass
        esac
    done
    rm -rf "$td"
}
export -f one cmp_one fixture_applies fixture_flags fixture_source
export XCS SR LN W
ls tests/fixtures/*.xc | awk -v i="$SI" -v n="$SN" 'NR % n == i' \
    | { if [ "$LIMIT" != 0 ]; then head -n "$LIMIT"; else cat; fi; } \
    | xargs -P "$JOBS" -n 1 bash -c 'one "$0"' > "$W/results"
grep -v -E '^(PASS|DIFF|ORACLE|UNSUP|NA|CFAIL)$' "$W/results"
p=$(grep -c '^PASS$' "$W/results"); d=$(grep -c '^DIFF$' "$W/results")
u=$(grep -c '^UNSUP$' "$W/results"); o=$(grep -c '^ORACLE$' "$W/results")
c=$(grep -c '^CFAIL$' "$W/results"); na=$(grep -c '^NA$' "$W/results")
n=$((p + d + u + o))
[ "$d" -gt 0 ] || [ "$u" -gt 0 ] || [ "$c" -gt 0 ] && fail=1
echo "    identical=$p differs=$d unsupported=$u oracle-failed=$o compile-failed=$c not-applicable=$na"
# Zero fixtures compiled is not a pass: without an arm9 sysroot (XTC_ARM9_SYSROOT
# or -L, the loader build with libc.so) the standard library does not compile,
# every `-S` fails, and this half used to compare nothing and still report
# ALL IDENTICAL.
if [ "$n" -eq 0 ]; then
    echo "!!! no fixture compiled for arm9 — set XTC_ARM9_SYSROOT to the loader build; the corpus was NOT checked"
    fail=1
fi
sh=""; [ "$SN" -gt 1 ] && sh=" shard=$((SI+1))of$SN"
echo "--- asm-arm32: $([ $fail -eq 0 ] && echo ALL IDENTICAL || echo FAILURES)$sh ---"
exit $fail
