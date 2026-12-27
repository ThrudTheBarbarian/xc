#!/bin/bash
# xta-diff.sh — the ported 6502 assembler against xta.
# =================================================================
#
# self-hosting M24. Both assemblers get the same `.asm` — the back end's real
# output, includes and all — and their XEX files are compared byte for byte.
# That covers preprocessing, both passes, the long-branch rewriting, the
# banking and the INITAD preload protocol at once.
#
#   bash selfhost/tools/xta-diff.sh [pattern]

set -u
FAILED=()   # each failure's line; set before any is added, since set -u refuses an unset array
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XC_HOST_ARCH=${XC_HOST_ARCH:-$( case "$(uname -m)" in (arm64|aarch64) echo arm64 ;; (*) echo x86_64 ;; esac )}
cd "$(dirname "$0")/../.." || exit 1
BIN=bin/$XC_PLAT
[ -x "$BIN/xcc" ] || BIN=bin/linux
PATTERN=${1:-}
WORK=${TMPDIR:-/tmp}/xtadiff.$$
mkdir -p "$WORK"
trap 'rm -rf "$WORK"' EXIT

echo "building xta6502 (xtc → native arm64 host binary)…"
"${XC_TOOL_XCC:-$BIN/xcc}" --par-style=cpu -O2 -A $XC_HOST_ARCH -H . -o "$WORK/xta6502" selfhost/tools/xta6502.xc \
    -I selfhost/asm -I selfhost/defs > "$WORK/build.log" 2>&1
if [ ! -x "$WORK/xta6502" ]; then grep -a error "$WORK/build.log" | head -5; exit 1; fi

LAYOUT=support/xt6502/layouts/xt.lnk
BANKARGS=(-b -code-window '$6000-$9FFF' -data-window '$A000-$CFFF'
          -code-reg '$D5C0' -data-reg '$D5C1' -I . -I support)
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
    if ! "$BIN/xcc" -m xt -H . "${RUN_INCS[@]}" -S -o "$WORK/a.asm" "$f" >/dev/null 2>&1 \
       || [ ! -s "$WORK/a.asm" ]; then
        oracle=$((oracle+1)); continue
    fi
    # A library has no main, so the harness's `JSR _xt_main` has nothing to
    # call, and an undefined symbol is an error in both assemblers. The file
    # is still worth assembling: give the name a stand-in address.
    DEFS=()
    grep -q '^_xt_main:' "$WORK/a.asm" || DEFS=(-D '_xt_main=$2000')
    if ! "$BIN/xcc-as" "$WORK/a.asm" -o "$WORK/a.xex" -b -L "$LAYOUT" -I . -I support \
         ${DEFS[@]+"${DEFS[@]}"} >/dev/null 2>&1; then
        oracle=$((oracle+1)); continue
    fi
    if ! "$WORK/xta6502" "$WORK/a.asm" -o "$WORK/b.xex" "${BANKARGS[@]}" \
         ${DEFS[@]+"${DEFS[@]}"} >"$WORK/b.err" 2>&1; then
        fail=$((fail+1)); FAILED+=("$f ($(head -1 "$WORK/b.err"))"); continue
    fi
    if ! cmp -s "$WORK/a.xex" "$WORK/b.xex"; then
        fail=$((fail+1))
        FAILED+=("$f ($(cmp -l "$WORK/a.xex" "$WORK/b.xex" 2>/dev/null | wc -l | tr -d ' ') bytes)")
        continue
    fi
    # The same file through the port's own command line, configured from the
    # layout exactly as the reference was.
    if ! "$WORK/xta6502" "$WORK/a.asm" -o "$WORK/c.xex" -b -L "$LAYOUT" -I . -I support \
         ${DEFS[@]+"${DEFS[@]}"} >"$WORK/c.err" 2>&1 || ! cmp -s "$WORK/a.xex" "$WORK/c.xex"; then
        fail=$((fail+1)); FAILED+=("$f (-L: $(head -1 "$WORK/c.err"))"); continue
    fi
    pass=$((pass+1))
done

if [ "${#FAILED[@]}" -gt 0 ]; then
    echo "--- differing (first 15):"; printf '  %s\n' "${FAILED[@]}" | head -15
fi
echo "--- xta-diff: pass=$pass fail=$fail oracle-failed=$oracle ---"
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

