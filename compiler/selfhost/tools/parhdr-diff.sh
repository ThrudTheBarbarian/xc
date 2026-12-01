#!/bin/bash
# parhdr-diff.sh — the two compilers' embedded `par` kernels, header line and
# text, every par fixture, every GPU form.
#
#   bash selfhost/tools/parhdr-diff.sh [pattern]
#
# A block's kernel is a string in the program: its header line (`// xcpar
# ...`, with the words the runtime plans a launch from: the buffers, the
# footprints fp= / gfp= that tell a tile or a remote worker which slice to
# move, the guards, the reductions) and, for Metal and WebGPU, the kernel's
# source. The back-end differentials hand both back ends the reference's IR,
# so they never see a string the port lowered differently; parspv-diff
# compares the SPIR-V and PTX bodies, not their headers. Here each driver
# builds each fixture to assembly (-S) and every kernel string in it is
# compared: arm64 (Metal), arm64-linux (SPIR-V), x86_64 (PTX and SPIR-V),
# win64 and wasm32 (WGSL).
#
# PARHDR_TARGETS picks the targets; PARHDR_JOBS the builds run at once
# (default 4).
set -u
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
cd "$(dirname "$0")/../.." || exit 1
BIN=bin/$XC_PLAT
[ -x "$BIN/xcc-xc" ] || BIN=bin/linux
PATTERN=${1:-}
TARGETS=${PARHDR_TARGETS:-arm64 arm64-linux x86_64 win64 wasm32}
JOBS=${PARHDR_JOBS:-4}
export XC_PAR_FUSE_INLINE=0
W=$(mktemp -d "${TMPDIR:-/tmp}/parhdr.XXXX")
trap 'rm -rf "${W:?}"' EXIT
# Every kernel string in an assembly file, one a line (newlines as \n): the
# .byte data, and the escaped text of a target that writes its data as a
# string (wasm32).
cat > "$W/kernels.py" <<'PY'
import re, sys
s = open(sys.argv[1], errors='replace').read()
bs = bytearray()
for m in re.finditer(r'^\s*\.byte\s+(.*)$', s, re.M):
    for v in m.group(1).split(','):
        try:
            bs.append(int(v.strip(), 0) & 255)
        except ValueError:
            pass
for m in re.finditer(rb'// xcpar [^\x00]*', bs):
    print(m.group(0).decode('latin-1').replace('\n', '\\n'))
for m in re.finditer(r'// xcpar (?:[^"\\]|\\(?!00)..?)*', s):
    print(m.group(0))
PY
one() {
    local f=$1 A=$2 b r
    b=$(basename "$f" .xc)
    for C in xcc xcc-xc; do
        if ! "$BIN/$C" -q -S -O2 -H . -A "$A" -Wno-par-gpu -o "$W/$b.$A.$C.s" "$f" > /dev/null 2>&1; then
            [ "$C" = xcc ] && { echo "SKIP $b $A"; return; }
            echo "FAIL $b $A (xcc-xc does not build it)"; return
        fi
        python3 "$W/kernels.py" "$W/$b.$A.$C.s" > "$W/$b.$A.$C.k"
        rm -f "$W/$b.$A.$C.s"
    done
    if [ ! -s "$W/$b.$A.xcc.k" ] && [ ! -s "$W/$b.$A.xcc-xc.k" ]; then
        echo "NONE $b $A"
    elif cmp -s "$W/$b.$A.xcc.k" "$W/$b.$A.xcc-xc.k"; then
        echo "PASS $b $A $(wc -l < "$W/$b.$A.xcc.k")"
    else
        echo "FAIL $b $A"
        diff "$W/$b.$A.xcc.k" "$W/$b.$A.xcc-xc.k" | grep '^[<>]' | cut -c1-240 | head -4 | sed 's/^/    /'
    fi
}
export -f one
export BIN W
for f in tests/fixtures/par_*.xc; do
    b=$(basename "$f" .xc)
    [ -n "$PATTERN" ] && case "$b" in *$PATTERN*) ;; *) continue ;; esac
    grep -qE 'expect=sema-error|xtc-flags: skip' "$f" && continue
    for A in $TARGETS; do echo "$f $A"; done
done | xargs -P "$JOBS" -n 2 bash -c 'one "$0" "$1"' > "$W/out" 2>&1
grep -E '^FAIL|^    ' "$W/out"
pass=$(grep -c '^PASS' "$W/out"); fail=$(grep -c '^FAIL' "$W/out")
none=$(grep -c '^NONE' "$W/out"); skip=$(grep -c '^SKIP' "$W/out")
kern=$(awk '/^PASS/ { n += $4 } END { print n + 0 }' "$W/out")
echo "--- parhdr-diff: pass=$pass fail=$fail none=$none skip=$skip ($kern kernels compared) ---"
[ "$fail" = 0 ]
