#!/bin/bash
# irwide-diff.sh — the ported IR lowering against xcc-fe, over the WHOLE tree.
# =================================================================
#
# self-hosting M6b. `ir-diff.sh` runs the 53 hand-written fixtures in
# tests/ir-lowering; this runs the same comparison over every `.xc` the sema
# harness sweeps — the fixture corpus, every platform's standard library, and
# the self-hosted compiler's own sources.
#
# The 53 fixtures were WRITTEN to pin specific shapes, so passing them says the
# shapes are right. It does not say the lowering is finished: a library file is
# thousands of lines of code nobody chose for its shape, and that is the
# question this asks. The number here is the one that decides whether a
# self-hosted `xcc-fe` can be dropped in.
#
#   bash selfhost/tools/irwide-diff.sh [pattern]
#
# A file the slice does not handle exits 3 and is counted `unsupported`, never
# as a pass. A file the ORACLE cannot compile is counted separately and never
# scored — a harness that treats "neither side produced anything" as agreement
# is worse than no harness.

set -u
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XC_HOST_ARCH=${XC_HOST_ARCH:-$( case "$(uname -m)" in (arm64|aarch64) echo arm64 ;; (*) echo x86_64 ;; esac )}
cd "$(dirname "$0")/../.." || exit 1
BIN=bin/$XC_PLAT
[ -x "$BIN/xcc-fe" ] || BIN=bin/linux
WORK=${TMPDIR:-/tmp}/irwide.$$
mkdir -p "$WORK"
trap 'rm -rf "$WORK"' EXIT

INCS=(-I ../frameworks/crypto/lib -I support/generic/lib -I support/$XC_HOST_ARCH/lib -I support/xt6502/lib
      -I support/arm9/lib -I support/atarist/lib -I support/x86_64/lib
      -I support/win64/lib -I support/win64/selfhost-iface -I support/6502/lib
      -I selfhost/lexer -I selfhost/codegen -I selfhost/asm -I selfhost/link -I selfhost/defs -I selfhost/preproc -I selfhost/parser -I selfhost/sema
      -I selfhost/ir -I selfhost/opt -I selfhost/driver -I selfhost/xcparser -I selfhost/xcparser/internal -I selfhost/defs)
# Every compiler source directory is here: the sources import each other as
# `#import <Name>` (one object per source file), which needs them all on the
# path. selfhost/asm and selfhost/codegen once both had Arm64.xc, M68k.xc and
# X86_64.xc, which made a shared path import the wrong one; the assembler's are
# Arm64Asm.xc and so on now, so no name is in two directories.

echo "building xtir (xtc → native arm64)…"
"${XC_TOOL_XCC:-$BIN/xcc}" --par-style=cpu -O2 -A $XC_HOST_ARCH -o "$WORK/xtir" selfhost/tools/xtir.xc \
    "${INCS[@]}" 2>&1 | grep -E "^[^ ].*error" && exit 1

PATTERN=${1:-}
pass=0; fail=0; unsup=0; oracle=0
FAILED=()
UNSUP=()
ORACLE_FAILED=()

# SHARD_I/SHARD_N: run only every Nth file, so one harness can be split
# across several parallel slots. all-diff uses it on the long ones; the
# default 0/1 is every file, which is what a direct run gets.
FILES=$(find tests support selfhost -name '*.xc' -not -path 'tests/fuzz/findings/*' | sort | awk -v i="${SHARD_I:-0}" -v n="${SHARD_N:-1}" 'NR % n == i')
# The files run IRWIDE_JOBS at a time (default: half the CPUs), each in a
# directory of its own. Each job writes its result line to a file named by the
# file's index, and the results are read back in the files' order, so the
# output is as before.
JOBS=${IRWIDE_JOBS:-$(( ( $(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 2) + 1 ) / 2 ))}
one() {
    local k=$1 f=$2 d rc r
    d=$(mktemp -d "$WORK/j.XXXXXX")
    # -m xt EXPLICITLY — the port is run with `-D ARCH_6502=1` below, so the
    # oracle must target the same machine. This used to be the default; xcc now
    # builds for the host unless told otherwise, as cc does.
    # shellcheck disable=SC2086
    if ! "$BIN/xcc-fe" -m xt "$f" -o "$d/oracle.ir" $INCS_S 2>"$d/oracle.err" \
       || [ ! -s "$d/oracle.ir" ]; then
        # SAY WHICH. A silently-counted skip is indistinguishable from a pass in
        # the summary line, so the port is simply never compared on that file and
        # nobody notices. That blind spot is how a bare `return;` in a bool
        # function sat in Xt6502.xc (#1011) while the sweep reported all-clear.
        # sema-diff has always named them; this one only counted them.
        r="ORACLE $f: $(grep -m1 'error:' "$d/oracle.err" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g' | cut -c1-90)"
    else
        # shellcheck disable=SC2086
        "$WORK/xtir" -D ARCH_6502=1 $INCS_S "$f" > "$d/port.ir" 2>/dev/null
        rc=$?
        if [ $rc -eq 3 ]; then
            # shellcheck disable=SC2086
            r="UNSUP $("$WORK/xtir" -D ARCH_6502=1 $INCS_S "$f" 2>/dev/null | grep unsupported | sed 's/.*unsupported: //')"
        elif [ $rc -ne 0 ]; then
            r="FAIL $f (exit $rc)"
        elif diff -q "$d/oracle.ir" "$d/port.ir" >/dev/null; then
            r=PASS
        else
            r="FAIL $f ($(diff "$d/oracle.ir" "$d/port.ir" | grep -c '^[<>]') lines)"
        fi
    fi
    printf '%s\n' "$r" > "$WORK/r.$k"
    rm -rf "$d"
}
export -f one
export BIN WORK
INCS_S="${INCS[*]}"; export INCS_S
k=0
for f in $FILES; do
    [ -n "$PATTERN" ] && [[ "$f" != *"$PATTERN"* ]] && continue
    k=$((k+1)); printf '%s %s\n' "$k" "$f"
done > "$WORK/list"
xargs -P "$JOBS" -n 2 bash -c 'one "$0" "$1"' < "$WORK/list"
for i in $(seq 1 "$k" 2>/dev/null); do [ -f "$WORK/r.$i" ] && cat "$WORK/r.$i"; done > "$WORK/results"
pass=$(grep -c '^PASS$' "$WORK/results"); fail=$(grep -c '^FAIL ' "$WORK/results")
unsup=$(grep -c '^UNSUP' "$WORK/results"); oracle=$(grep -c '^ORACLE ' "$WORK/results")
while IFS= read -r l; do
    case "$l" in
        "FAIL "*) FAILED+=("${l#FAIL }") ;;
        "UNSUP"*) UNSUP+=("${l#UNSUP }") ;;
        "ORACLE "*) ORACLE_FAILED+=("${l#ORACLE }") ;;
    esac
done < "$WORK/results"

if [ "${#UNSUP[@]}" -gt 0 ]; then
    echo "--- unsupported, by cause:"
    printf '%s\n' "${UNSUP[@]}" | sort | uniq -c | sort -rn | head -25
fi
if [ "${#FAILED[@]}" -gt 0 ]; then
    echo "--- differing (first 25):"
    printf '  %s\n' "${FAILED[@]}" | head -25
fi
if [ ${#ORACLE_FAILED[@]} -gt 0 ]; then
    echo "--- oracle could not build these (NOT compared, not passes):"
    printf '  %s\n' "${ORACLE_FAILED[@]}"
fi
echo "--- irwide-diff: pass=$pass fail=$fail unsupported=$unsup oracle-failed=$oracle ---"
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

