#!/bin/bash
# split-build.sh — build xcc from one object per source file, in parallel.
#
# The compiler is built with --par-style=cpu: its own loops stay as written
# (the default, auto, would make par blocks of the ones that qualify).
#
# The compiler's files import each other as <Name>, which finds the source
# through -I in the one-unit build and the module's interface (.xtc.iface)
# through -L here. So each object holds its own file's code (and a copy of the
# standard library, which the link commons), never a copy of the compiler
# files it imports.
#
#   1. one interface per compiler file (front end only, a tenth of a second)
#   2. one object per compiler file, against those interfaces
#   3. one link
#
#   XCC=<xcc> bash selfhost/tools/split-build.sh <out> [-A arm64] [-j N]
#
# The driver (selfhost/tools/xcc.xc) needs XCC_VERSION, as in the Makefile.
set -u
cd "$(dirname "$0")/../.." || exit 1
XCC=${XCC:-bin/$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )/xcc-xc}
OUT=${1:?the output path}; shift
ARCH=arm64; JOBS=8; EXTRA=()
while [ $# -gt 0 ]; do
    case "$1" in
        -A) ARCH=$2; shift 2 ;;
        -j) JOBS=$2; shift 2 ;;
        *) EXTRA+=("$1"); shift ;;
    esac
done
case "$ARCH" in
    arm64|arm64-linux) LIB=support/arm64/lib ;;
    x86_64) LIB=support/x86_64/lib; EXTRA+=(-static) ;;
    win64) LIB=support/win64/lib ;;
    *) echo "split-build: no library directory for -A $ARCH"; exit 2 ;;
esac
# The version the driver reports: the Makefile's (SPLIT_VERSION, so that
# `make VERSION=0.90 install` builds a 0.90 compiler, as an interim install
# needs), else the VERSION file.
V=${SPLIT_VERSION:-$(cat VERSION)}
W=${SPLIT_DIR:-build/split-$ARCH}
rm -rf "${W:?}"; mkdir -p "$W/if" "$W/obj"
DIRS="selfhost/lexer selfhost/preproc selfhost/parser selfhost/sema selfhost/ir selfhost/opt selfhost/codegen selfhost/asm selfhost/link selfhost/driver selfhost/xcparser selfhost/xcparser/internal selfhost/tools"
SRC_I=(-I ../frameworks/crypto/lib -I support/generic/lib -I "$LIB" -I selfhost/defs)
HOME_ARGS=(-H .)
# The Crypto framework's files the standard library compiles in (#1794) are
# in ../frameworks/crypto/lib, which xcc searches as part of the standard
# library. A compiler from before that (CI's seed) does not: it would compile
# them as the compiler's own files, put Sha256 in a module's interface, and
# then refuse it as a redefinition where another file imports it again. For
# such a compiler, build against a copy of the support tree (30 MB) whose
# generic/lib holds those files too, so they are standard-library files for
# it as well. (Links do not do: that compiler takes a linked file's two paths
# for two files.)
case "$W" in /*) WA=$W ;; *) WA=$PWD/$W ;; esac
# A standard-library file that imports one of them: a program's own import
# of Sha256.xc is an error, by design.
printf '#import "Bundle.xc"\n' > "$WA/crypto-probe.xc"
if ! "$XCC" -q -A "$ARCH" -H . --emit-iface -o "$WA/crypto-probe.xtc.iface" "$WA/crypto-probe.xc" > "$WA/crypto-probe.log" 2>&1; then
    OV=$WA/home/support
    mkdir -p "$OV"
    # Not runtime-lib: a libRuntime this tree's xcc built is bound by rules
    # that compiler does not know. Without it the standard library is
    # compiled in, as on a fresh checkout, which is where CI's seed runs.
    for e in support/*; do
        [ "${e#support/}" = runtime-lib ] || cp -R "$e" "$OV/" || exit 1
    done
    cp ../frameworks/crypto/lib/*.xc "$OV/generic/lib/" || exit 1
    # The copy's library directories come from -H alone: named again on -I,
    # that compiler takes them for the program's own.
    SRC_I=(-I selfhost/defs)
    HOME_ARGS=(-H "$WA/home")
    echo "split-build: $XCC predates frameworks/crypto/lib; building against $WA/home"
fi
ALL_I=("${SRC_I[@]}"); for d in $DIRS; do ALL_I+=(-I "$d"); done
# The compiler's sources: the import closure of the driver, less the library.
FILES=$(python3 - "$DIRS" <<'PY'
import os, re, sys
dirs = sys.argv[1].split()
def find(name):
    for d in dirs:
        p = os.path.join(d, name + '.xc')
        if os.path.isfile(p):
            return p
# Dependencies first (the imports have no cycles), so each interface can be
# made against the interfaces of what it imports and describes its own file.
order, state = [], {}
def visit(n):
    p = find(n)
    if p is None or state.get(n) == 2:
        return
    if state.get(n) == 1:
        sys.exit('split-build: an import cycle through ' + n)
    state[n] = 1
    for m in re.findall(r'#import\s+<([A-Za-z0-9_]+)>', open(p).read()):
        visit(m)
    state[n] = 2
    order.append(p)
visit('xcc')
print('\n'.join(order))
PY
)
n=$(echo "$FILES" | wc -l | tr -d ' ')
step() { echo "[$(date +%H:%M:%S)] $*"; }
step "interfaces: $n files, in dependency order"
for f in $FILES; do
    b=$(basename "$f" .xc)
    "$XCC" -q -A "$ARCH" "${HOME_ARGS[@]}" --par-style=cpu -D XCC_VERSION="\"$V\"" "${SRC_I[@]}" -L "$W/if" --emit-iface \
        -o "$W/if/$b.xtc.iface" "$f" > "$W/if/$b.log" 2>&1 || echo "FAIL iface $f"
done
step "objects"
# Largest first: objects do not depend on each other once the interfaces are
# written, and in dependency order the 7,000-line driver (xcc.xc) came last
# and ran alone for two minutes after everything else had finished.
BYSIZE=$(for f in $FILES; do wc -c "$f"; done | sort -rn | awk '{print $2}')
echo "$BYSIZE" | xargs -P "$JOBS" -I{} sh -c '
    f="$1"; shift; b=$(basename "$f" .xc)
    "$@" -c -o "'"$W"'/obj/$b.o" "$f" > "'"$W"'/obj/$b.log" 2>&1 || echo "FAIL object $f"' _ {} \
    "$XCC" -q -O2 -A "$ARCH" "${HOME_ARGS[@]}" --par-style=cpu -D XCC_VERSION="\"$V\"" "${SRC_I[@]}" -L "$W/if" ${EXTRA[@]+"${EXTRA[@]}"}
fail=$(grep -l -E 'error' "$W"/if/*.log "$W"/obj/*.log 2>/dev/null)
if [ -n "$fail" ]; then echo "split-build: errors in:"; echo "$fail" | head -10; exit 1; fi
step "link"
# To a new name, then moved: a Mach-O rewritten in place at a path that is
# running (or was, and is cached) dies with SIGKILL.
# The objects in the C locale's order: a glob sorts by the locale, and the
# link's layout follows the order, so a Pi (en_GB.UTF-8) and a Mac linked the
# same objects into different bytes.
OBJS=$(cd "$W/obj" && LC_ALL=C ls *.o | sed "s|^|$W/obj/|")
"$XCC" -q -A "$ARCH" "${HOME_ARGS[@]}" ${EXTRA[@]+"${EXTRA[@]}"} -o "$OUT.new.$$" $OBJS || { echo "split-build: the link failed"; exit 1; }
mv -f "$OUT.new.$$" "$OUT"
step "done: $OUT"
