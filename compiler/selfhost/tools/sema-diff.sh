#!/bin/bash
# sema-diff.sh — the M6 analyser differential test: the xtc semantic analyser
# must stamp the same things on the tree as the Objective-C one.
#
#   selfhost/tools/sema-diff.sh              # every fixture + every library source
#   selfhost/tools/sema-diff.sh a.xc b.xc    # just these files
#   VERBOSE=1 selfhost/tools/sema-diff.sh    # show the first differing lines
#
# Unlike its three predecessors this one is NOT expected to pass yet — the
# analyser is being ported a pass at a time, and the number below is the
# measurement that says how far it has got. A file passes only when EVERY
# annotation on every node agrees, so early on the count is the count of files
# whose analysis is trivial. That is the point: it can only go up.
#
# Both sides preprocess, lex and parse with their own front end (all three agree
# byte for byte — lexer-diff, pp-diff, ast-diff), then ANALYSE, then dump the
# annotated tree. What is compared is therefore only what sema decides.
#
# The analyser's configuration is pinned identically on both sides — see the
# --dump-sema comment in src/xcc-fe/main.m. Sema's output depends on it.
set -u
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XC_HOST_ARCH=${XC_HOST_ARCH:-$( case "$(uname -m)" in (arm64|aarch64) echo arm64 ;; (*) echo x86_64 ;; esac )}
cd "$(dirname "$0")/../.." || exit 1

XTC=bin/$XC_PLAT/xcc
FE=bin/$XC_PLAT/xcc-fe
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Every platform's lib, not just arm64's: a fixture may import an Atari-only
# System.xc or a win64 interface, and an unresolved import is now a hard error
# on both sides rather than a quietly-empty tree.
INCS=(-I ../frameworks/crypto/lib -I support/generic/lib -I support/$XC_HOST_ARCH/lib -I support/xt6502/lib
      -I support/arm9/lib -I support/atarist/lib -I support/x86_64/lib
      -I support/win64/lib -I support/win64/selfhost-iface -I support/6502/lib
      -I selfhost/lexer -I selfhost/codegen -I selfhost/asm -I selfhost/link -I selfhost/driver -I selfhost/xcparser -I selfhost/xcparser/internal -I selfhost/defs -I selfhost/preproc -I selfhost/parser -I selfhost/sema
      -I selfhost/ir -I selfhost/defs -I selfhost/opt)
# Every compiler source directory is here: the sources import each other as
# `#import <Name>` (one object per source file), which needs them all on the
# path. selfhost/asm and selfhost/codegen once both had Arm64.xc, M68k.xc and
# X86_64.xc, which made a shared path import the wrong one; the assembler's are
# Arm64Asm.xc and so on now, so no name is in two directories.

if [ ! -x "$XTC" ] || [ ! -x "$FE" ]; then
    echo "sema-diff: build first (make)" >&2
    exit 1
fi

echo "building xtsema (xtc → native arm64)…"
if ! "${XC_TOOL_XCC:-$XTC}" --par-style=cpu -H . -q -A $XC_HOST_ARCH -I selfhost/lexer -I selfhost/ir -I selfhost/opt -I selfhost/codegen -I selfhost/asm -I selfhost/link -I selfhost/driver -I selfhost/xcparser -I selfhost/xcparser/internal -I selfhost/defs -I selfhost/preproc -I selfhost/parser -I selfhost/sema \
        selfhost/tools/xtsema.xc -o "$TMP/xtsema" 2>"$TMP/build.err"; then
    echo "sema-diff: xtsema failed to build" >&2
    cat "$TMP/build.err" >&2
    exit 1
fi

if [ $# -gt 0 ]; then
    files=("$@")
else
    files=()
    while IFS= read -r f; do files+=("$f"); done < <(
        find tests/fixtures support selfhost -name '*.xc' | sort \
        | awk -v i="${SHARD_I:-0}" -v n="${SHARD_N:-1}" 'NR % n == i'
    )
fi

# The files run SEMA_JOBS at a time (default: half the CPUs), each in a
# directory of its own. Each job writes its result to a file named by the
# file's index; the results are read back in the files' order, so the output
# and the summary are as before.
JOBS=${SEMA_JOBS:-$(( ( $(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 2) + 1 ) / 2 ))}
one() {
    local k=$1 f=$2 d orc n
    [ -f "$f" ] || return
    d=$(mktemp -d "$TMP/j.XXXXXX")
    # shellcheck disable=SC2086
    "$FE" --dump-sema "$f" $INCS_S > "$d/oracle.txt" 2>"$d/oracle.err"
    orc=$?
    # shellcheck disable=SC2086
    "$TMP/xtsema" $INCS_S "$f" > "$d/port.txt" 2>/dev/null
    {
    if [ "$orc" != 0 ]; then
        # The oracle could not produce a tree at all — an unresolvable import,
        # usually. That is a HARNESS or COMPILER bug, not a parser difference,
        # and it used to be silent: the oracle printed an empty `Program`,
        # exited 0, and this script wrote it off as "stopped early" (#836).
        echo "ORACLE $f: $(head -1 "$d/oracle.err" | tr -d '\033')"
    elif diff -q "$d/oracle.txt" "$d/port.txt" >/dev/null; then
        echo PASS
    else
        n=$(diff "$d/oracle.txt" "$d/port.txt" | grep -c '^[<>]')
        echo "FAIL $n $f"
        if [ "${VERBOSE:-0}" = "1" ]; then
            echo "VERB FAIL  $f ($n differing lines)"
            diff "$d/oracle.txt" "$d/port.txt" | head -12 | sed 's/^/VERB       /'
        fi
    fi
    } > "$TMP/r.$k"
    rm -rf "$d"
}
export -f one
export FE TMP VERBOSE
INCS_S="${INCS[*]}"; export INCS_S
k=0
for f in "${files[@]}"; do k=$((k+1)); printf '%s %s\n' "$k" "$f"; done > "$TMP/list"
xargs -P "$JOBS" -n 2 bash -c 'one "$0" "$1"' < "$TMP/list"
for i in $(seq 1 "$k" 2>/dev/null); do [ -f "$TMP/r.$i" ] && cat "$TMP/r.$i"; done > "$TMP/results"
sed -n 's/^ORACLE \(.*\)/  ORACLE FAILED  \1/p' "$TMP/results" >&2
sed -n 's/^VERB //p' "$TMP/results"
sed -n 's/^FAIL \([0-9]*\) \(.*\)/\1 \2/p' "$TMP/results" > "$TMP/failures.txt"
pass=$(grep -c '^PASS$' "$TMP/results"); fail=$(grep -c '^FAIL ' "$TMP/results")
oracle_stopped=$(grep -c '^ORACLE ' "$TMP/results")
if [ -s "$TMP/failures.txt" ]; then
    echo "--- closest failures (differing lines, file):"
    sort -n "$TMP/failures.txt" | head -15
fi
echo "--- sema-diff: pass=$pass fail=$fail oracle-failed=$oracle_stopped ---"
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

[ "$fail" = 0 ]
