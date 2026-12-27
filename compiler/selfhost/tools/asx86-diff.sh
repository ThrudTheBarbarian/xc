#!/bin/bash
# asx86-diff.sh — the ported x86_64 assembler against XAX86_64Assembler.
# =================================================================
#
# self-hosting M20. The oracle is `xcc-ln-x86_64 --dump`, which prints everything
# the reference assembler produced — section bytes, symbol offsets, fixups — in
# a canonical order. Both sides run over the SAME `.s`, so any difference is in
# the encoding and nowhere else.
#
# The `.s` files come from compiling the corpus with `-S`; the runtime crt the
# driver normally prepends is not needed, because nothing here links.
#
#   bash selfhost/tools/asx86-diff.sh [pattern]

set -u
FAILED=()   # each failure's line; set before any is added, since set -u refuses an unset array
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XC_HOST_ARCH=${XC_HOST_ARCH:-$( case "$(uname -m)" in (arm64|aarch64) echo arm64 ;; (*) echo x86_64 ;; esac )}
cd "$(dirname "$0")/../.." || exit 1
BIN=bin/$XC_PLAT
[ -x "$BIN/xcc" ] || BIN=bin/linux
PATTERN=${1:-}
WORK=${TMPDIR:-/tmp}/as64diff.$$
mkdir -p "$WORK"
trap 'rm -rf "$WORK"' EXIT

echo "building xtasx86 (xtc → native arm64 host binary)…"
"${XC_TOOL_XCC:-$BIN/xcc}" --par-style=cpu -O2 -A $XC_HOST_ARCH -H . -o "$WORK/xtasx86" selfhost/tools/xtasx86.xc \
    -I selfhost/asm -I selfhost/defs > "$WORK/build.log" 2>&1
if [ ! -x "$WORK/xtasx86" ]; then
    grep -a error "$WORK/build.log" | head -5
    exit 1
fi

RUN_INCS=(-I selfhost/lexer -I selfhost/link -I selfhost/driver -I selfhost/xcparser -I selfhost/xcparser/internal -I selfhost/defs -I selfhost/preproc -I selfhost/parser
          -I selfhost/sema -I selfhost/defs -I selfhost/ir -I selfhost/opt -I selfhost/codegen
          -I selfhost/asm -I selfhost/defs)

# ASX86_FLAGS: extra flags for the compile that makes each file's assembly,
# e.g. -mavx2, so the VEX and F16C forms that level emits are compared too.
XF=()
[ -n "${ASX86_FLAGS:-}" ] && read -r -a XF <<< "$ASX86_FLAGS"

pass=0; fail=0; oracle=0
declare -a FAILED

# SHARD_I/SHARD_N: run only every Nth file, so one harness can be split
# across several parallel slots. all-diff uses it on the long ones; the
# default 0/1 is every file, which is what a direct run gets.
FILES=$(find tests support selfhost -name '*.xc' -not -path 'tests/fuzz/findings/*' | sort | awk -v i="${SHARD_I:-0}" -v n="${SHARD_N:-1}" 'NR % n == i')
for f in $FILES; do
    [ -n "$PATTERN" ] && [[ "$f" != *"$PATTERN"* ]] && continue
    if ! "$BIN/xcc" -A x86_64 ${XF[@]+"${XF[@]}"} -H . "${RUN_INCS[@]}" -S -o "$WORK/a.s" "$f" \
         >/dev/null 2>&1 || [ ! -s "$WORK/a.s" ]; then
        oracle=$((oracle+1)); continue
    fi
    if ! "$BIN/xcc-ln-x86_64" --dump "$WORK/a.s" > "$WORK/a.txt" 2>/dev/null; then
        oracle=$((oracle+1)); continue
    fi
    if ! "$WORK/xtasx86" "$WORK/a.s" > "$WORK/b.txt" 2>"$WORK/b.err"; then
        fail=$((fail+1)); FAILED+=("$f ($(head -1 "$WORK/b.err"))"); continue
    fi
    if diff -q "$WORK/a.txt" "$WORK/b.txt" >/dev/null; then
        pass=$((pass+1))
    else
        fail=$((fail+1))
        FAILED+=("$f ($(diff "$WORK/a.txt" "$WORK/b.txt" | grep -c '^[<>]') lines)")
    fi
done

if [ "${#FAILED[@]}" -gt 0 ]; then
    echo "--- differing (first 15):"
    printf '  %s\n' "${FAILED[@]}" | head -15
fi
echo "--- asx86-diff: pass=$pass fail=$fail oracle-failed=$oracle ---"
# A harness that REPORTS failures must also SIGNAL them. These printed the
# summary and fell off the end with status 0, which is fine for a human
# reading the table and useless to CI, to `&&` chains, and to anything else
# that checks status instead of stdout.  FAILS -> non-zero.
[ "$fail" -eq 0 ] || exit 1
# NOTHING COMPARED is not a pass. Every one of these harnesses counts an oracle
# failure — a file the REFERENCE could not build — and skips it, so a broken
# oracle turns the whole sweep into skips and the summary reads pass=0 fail=0.
# Only `fail` was ever checked, so that exited 0 and showed as a clean row in
# all-diff's table. It has now happened twice on ldx86-diff alone, the second
# time hiding 961 uncompared files. private:docs/bugs/239.
if [ "$pass" -eq 0 ]; then
    echo "--- $(basename "$0"): NOTHING WAS COMPARED — this is not a pass"
    exit 1
fi

