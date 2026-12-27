#!/bin/bash
# ldx86-diff.sh — the ported x86-64 assembler + ELF writer against the originals.
# =================================================================
#
# self-hosting M20/M21. Both linkers get the SAME inputs — the program's `.s`
# plus the four runtime `.s` files the driver prepends — and their OUTPUT FILES
# are compared byte for byte. That covers the assembler, the fixup resolution,
# the program headers and the section table in one comparison.
#
#   bash selfhost/tools/ldx86-diff.sh [pattern]

set -u
FAILED=()   # each failure's line; set before any is added, since set -u refuses an unset array
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XC_HOST_ARCH=${XC_HOST_ARCH:-$( case "$(uname -m)" in (arm64|aarch64) echo arm64 ;; (*) echo x86_64 ;; esac )}
cd "$(dirname "$0")/../.." || exit 1
BIN=bin/$XC_PLAT
[ -x "$BIN/xcc" ] || BIN=bin/linux
PATTERN=${1:-}
WORK=${TMPDIR:-/tmp}/ldx86.$$
mkdir -p "$WORK"
trap 'rm -rf "$WORK"' EXIT

echo "building xtldx86 (xtc → native arm64 host binary)…"
"${XC_TOOL_XCC:-$BIN/xcc}" --par-style=cpu -O2 -A $XC_HOST_ARCH -H . -o "$WORK/xtldx86" selfhost/tools/xtldx86.xc \
    -I selfhost/asm -I selfhost/defs > "$WORK/build.log" 2>&1
if [ ! -x "$WORK/xtldx86" ]; then grep -a error "$WORK/build.log" | head -5; exit 1; fi

# The rt shim is LAST: the runtime's heap delegates to calloc/free (satisfied
# by the musl pool in a real link, which the ported linker cannot read).
RT=(support/x86_64/runtime/crt-linux.s support/x86_64/runtime/sys-linux.s
    support/x86_64/runtime/rtgen-linux.s support/x86_64/runtime/rtfiles-linux.s support/x86_64/runtime/libmgen-linux.s
    selfhost/tools/ldx86-rt-shim.s)
RUN_INCS=(-I selfhost/lexer -I selfhost/link -I selfhost/driver -I selfhost/xcparser -I selfhost/xcparser/internal -I selfhost/defs -I selfhost/preproc -I selfhost/parser
          -I selfhost/sema -I selfhost/defs -I selfhost/ir -I selfhost/opt -I selfhost/codegen
          -I selfhost/asm -I selfhost/defs)

pass=0; fail=0; oracle=0
declare -a FAILED

# SHARD_I/SHARD_N: run only every Nth file, so one harness can be split
# across several parallel slots. all-diff uses it on the long ones; the
# default 0/1 is every file, which is what a direct run gets.
FILES=$(find tests support selfhost -name '*.xc' -not -path 'tests/fuzz/findings/*' | sort | awk -v i="${SHARD_I:-0}" -v n="${SHARD_N:-1}" 'NR % n == i')
for f in $FILES; do
    [ -n "$PATTERN" ] && [[ "$f" != *"$PATTERN"* ]] && continue
    if ! "$BIN/xcc" -A x86_64 -H . "${RUN_INCS[@]}" -S -o "$WORK/a.s" "$f" \
         >/dev/null 2>&1 || [ ! -s "$WORK/a.s" ]; then
        oracle=$((oracle+1)); continue
    fi
    if ! "$BIN/xcc-ln-x86_64" "$WORK/a.s" "${RT[@]}" -o "$WORK/a.elf" >/dev/null 2>&1; then
        oracle=$((oracle+1)); continue
    fi
    if ! "$WORK/xtldx86" "$WORK/a.s" "${RT[@]}" -o "$WORK/b.elf" >"$WORK/b.err" 2>&1; then
        fail=$((fail+1)); FAILED+=("$f ($(head -1 "$WORK/b.err"))"); continue
    fi
    if cmp -s "$WORK/a.elf" "$WORK/b.elf"; then pass=$((pass+1))
    else
        fail=$((fail+1))
        FAILED+=("$f ($(cmp -l "$WORK/a.elf" "$WORK/b.elf" 2>/dev/null | wc -l | tr -d ' ') bytes)")
    fi
done

if [ "${#FAILED[@]}" -gt 0 ]; then
    echo "--- differing (first 15):"; printf '  %s\n' "${FAILED[@]}" | head -15
fi
echo "--- ldx86-diff: pass=$pass fail=$fail oracle-failed=$oracle ---"
# A harness that REPORTS failures must also SIGNAL them. These printed the
# summary and fell off the end with status 0, which is fine for a human
# reading the table and useless to CI, to `&&` chains, and to anything else
# that checks status instead of stdout.  FAILS -> non-zero.
[ "$fail" -eq 0 ] || exit 1
# NOTHING COMPARED is not a pass either. A missing stand-in in the rt shim sent
# every file down the oracle path twice now, and both times the harness printed
# pass=0 fail=0 and exited 0 — green to anything reading status. If the oracle
# failed on everything, say so and fail.
if [ "$pass" -eq 0 ]; then
    echo "--- ldx86-diff: NOTHING WAS COMPARED ($oracle oracle failures) — this is not a pass"
    exit 1
fi
