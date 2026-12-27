#!/bin/bash
# fe-diff.sh — the self-hosted `xcc-fe` against the real one, per TARGET.
# =================================================================
#
# self-hosting M7. `irwide-diff.sh` runs the ported lowering through a bespoke
# harness at the default target; this runs the DROP-IN (`selfhost/tools/xtfe.xc`)
# the way the driver runs the real front end — same flags, same `-o`, same exit
# codes — and does it for a named target, because the target is what decides the
# predefines, the include search order, the pointer width, and whether the
# conformance helper is injected. A front end that agrees at xt6502 and disagrees
# at arm64 is not a drop-in.
#
#   bash selfhost/tools/fe-diff.sh [target] [pattern]
#
# target defaults to arm64 (the host, and the one the stage builds use).
# A file the ORACLE cannot compile is counted separately and never scored.
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XC_HOST_ARCH=${XC_HOST_ARCH:-$( case "$(uname -m)" in (arm64|aarch64) echo arm64 ;; (*) echo x86_64 ;; esac )}
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"

set -u
FAILED=()   # each failure's line; set before any is added, since set -u refuses an unset array
cd "$(dirname "$0")/../.." || exit 1
BIN=bin/$XC_PLAT
[ -x "$BIN/xcc-fe" ] || BIN=bin/linux
TARGET=${1:-arm64}
# The banked 6502 is `-m xt` to the reference front end and `-m xt6502` to the
# port's; either spelling here drives both.
ORACLE_TARGET=$TARGET
PORT_TARGET=$TARGET
case "$TARGET" in xt|xt6502) ORACLE_TARGET=xt; PORT_TARGET=xt6502 ;; esac
PATTERN=${2:-}
WORK=${TMPDIR:-/tmp}/fediff.$$
mkdir -p "$WORK"
trap 'rm -rf "$WORK"' EXIT

# The BUILD of xtfe needs -I for the selfhost sources; the RUN does not — the
# drop-in resolves the platform and generic libs itself from -H, which is the
# whole point of it.
BUILD_INCS=(-I ../frameworks/crypto/lib -I support/generic/lib -I support/$XC_HOST_ARCH/lib -I support/xt6502/lib
            -I selfhost/lexer -I selfhost/driver -I selfhost/xcparser -I selfhost/xcparser/internal -I selfhost/codegen -I selfhost/asm -I selfhost/link -I selfhost/defs -I selfhost/preproc -I selfhost/parser
            -I selfhost/sema -I selfhost/defs -I selfhost/ir -I selfhost/opt)

echo "building xtfe (xtc → native arm64)…"
"${XC_TOOL_XCC:-$BIN/xcc}" --par-style=cpu -O2 -A $XC_HOST_ARCH -o "$WORK/xtfe" selfhost/tools/xtfe.xc -I selfhost/driver -I selfhost/xcparser -I selfhost/xcparser/internal -I selfhost/defs \
    "${BUILD_INCS[@]}" 2>&1 | grep -E "^[^ ].*error" && exit 1

# The sweep still needs the selfhost dirs on the include path, because the tree
# it compiles includes the compiler's own sources.
# arm9 resolves `#import <c>` against the device libc.so, so without the
# loader's build dir on the library path the ORACLE cannot compile most of the
# tree and the sweep silently shrinks to what needs no libc.
# ...and ONLY arm9: pointing another target at the device libc makes its
# oracle import a library that target has no business linking, which scores
# files that cannot really be built.
ARM9_SYSROOT=${XTC_ARM9_SYSROOT:-}
# (bash 3.2 on macOS treats "${LIBARGS[@]}" as unbound when the array is
# EMPTY under `set -u`, hence the +expansion at the use site.)
LIBARGS=()
[ "$TARGET" = arm9 ] && [ -d "$ARM9_SYSROOT" ] && LIBARGS=(-L "$ARM9_SYSROOT")

RUN_INCS=(-I selfhost/lexer -I selfhost/codegen -I selfhost/asm -I selfhost/link -I selfhost/driver -I selfhost/xcparser -I selfhost/xcparser/internal -I selfhost/defs -I selfhost/preproc -I selfhost/parser
          -I selfhost/sema -I selfhost/defs -I selfhost/ir -I selfhost/opt)

pass=0; fail=0; unsup=0; oracle=0
declare -a FAILED

# SHARD_I/SHARD_N: run only every Nth file, so one harness can be split
# across several parallel slots. all-diff uses it on the long ones; the
# default 0/1 is every file, which is what a direct run gets.
FILES=$(find tests support selfhost -name '*.xc' -not -path 'tests/fuzz/findings/*' | sort | awk -v i="${SHARD_I:-0}" -v n="${SHARD_N:-1}" 'NR % n == i')
for f in $FILES; do
    [ -n "$PATTERN" ] && [[ "$f" != *"$PATTERN"* ]] && continue
    if ! "$BIN/xcc-fe" -m "$ORACLE_TARGET" -H . "${RUN_INCS[@]}" ${LIBARGS[@]+"${LIBARGS[@]}"} "$f" -o "$WORK/oracle.ir" \
         >/dev/null 2>&1 || [ ! -s "$WORK/oracle.ir" ]; then
        oracle=$((oracle+1)); continue
    fi
    "$WORK/xtfe" -m "$PORT_TARGET" -H . "${RUN_INCS[@]}" "$f" -o "$WORK/port.ir" >/dev/null 2>&1
    rc=$?
    if [ $rc -eq 3 ]; then unsup=$((unsup+1)); FAILED+=("$f (unsupported)"); continue; fi
    if [ $rc -ne 0 ]; then fail=$((fail+1)); FAILED+=("$f (exit $rc)"); continue; fi
    if diff -q "$WORK/oracle.ir" "$WORK/port.ir" >/dev/null; then
        pass=$((pass+1))
    else
        fail=$((fail+1))
        FAILED+=("$f ($(diff "$WORK/oracle.ir" "$WORK/port.ir" | grep -c '^[<>]') lines)")
    fi
done

if [ "${#FAILED[@]}" -gt 0 ]; then
    echo "--- differing (first 25):"
    printf '  %s\n' "${FAILED[@]}" | head -25
fi
# A target the driver does not know compiles NOTHING, and a harness that
# reports 0/0 for that reads exactly like a clean sweep. Say which it was.
if [ "$pass" -eq 0 ] && [ "$oracle" -gt 0 ]; then
    echo "!!! the oracle compiled NOTHING for -m $TARGET — is that a target name it knows?"
fi
echo "--- fe-diff[$TARGET]: pass=$pass fail=$fail unsupported=$unsup oracle-failed=$oracle ---"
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

