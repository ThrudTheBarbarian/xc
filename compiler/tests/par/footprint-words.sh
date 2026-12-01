#!/bin/bash
# footprint-words.sh — the footprint words (fp=, gfp=, fpr=, whole=) on every
# kernel header line, for elements reached through a pointer to an element
# (tests/fixtures/par_footprint_nested.xc) and through a pointer to a narrower
# element (a byte of the next element: no word). Both compilers' -S output
# must carry the same words on every target, and the words are checked
# against what each item touches. On macOS the fixture then runs as tiles
# across the GPU and the CPU (XC_PAR=all), where its small arrays are copied
# back by footprint: a word narrower than an item's elements loses writes.
#
#   bash tests/par/footprint-words.sh
set -u
export XC_PAR_REMOTE=none XC_PAR_FUSE_INLINE=0
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
export HOME="$W/home"; mkdir -p "$HOME"
F=tests/fixtures/par_footprint_nested.xc
cat > "$W/bytes.xc" <<'XC'
#import "Stdio.xc"
#import "Par.xc"
u32 src[4001];
u32 out[4000];
i32 main(void)
    {
    for (u32 i in 0..4001) src[i] = i * 2654435761;
    par :device(gpu)
        {
        for (u32 i in 0..4000)
            {
            u8* b = (u8*)&src[i];
            out[i] = src[i] + (u32)b[4];
            }
        }
    Stdio.printf("%u\n", out[3999]);
    return 0;
    }
XC
# The footprint words of each kernel header in an assembly file, one line a
# header (headers with none left out).
cat > "$W/words.py" <<'PY'
import re, sys
s = open(sys.argv[1], errors='replace').read()
bs = bytearray()
for m in re.finditer(r'^\s*\.byte\s+(.*)$', s, re.M):
    for v in m.group(1).split(','):
        try:
            bs.append(int(v.strip(), 0) & 255)
        except ValueError:
            pass
bs += s.encode('latin-1', 'replace')
for m in re.finditer(rb'// xcpar [^\x00\n"\\]*', bs):
    w = [t for t in m.group(0).decode('latin-1').split() if re.match(r'(g?fpr?|whole)=', t)]
    if w:
        print(' '.join(w))
PY
fail=0
for A in arm64 arm64-linux x86_64 win64 wasm32; do
    for src in "$F" "$W/bytes.xc"; do
        b=$(basename "$src" .xc)
        for C in xcc xcc-xc; do
            bin/$PLAT/$C -q -S -O2 -H . -A $A -o "$W/$b.$A.$C.s" "$src" > /dev/null 2>&1 \
                || { echo "FAIL footprint-words: $C -A $A does not build $b"; fail=1; continue 2; }
            python3 "$W/words.py" "$W/$b.$A.$C.s" > "$W/$b.$A.$C.w"
        done
        cmp -s "$W/$b.$A.xcc.w" "$W/$b.$A.xcc-xc.w" \
            || { echo "FAIL footprint-words: $b -A $A: the compilers' words differ"; diff "$W/$b.$A.xcc.w" "$W/$b.$A.xcc-xc.w" | head -6; fail=1; }
        w=$(cat "$W/$b.$A.xcc-xc.w")
        if [ "$b" = par_footprint_nested ]; then
            for want in gfp=a3:3:0:3 gfp=a4:4:0:4; do
                grep -q -- "$want" <<< "$w" || { echo "FAIL footprint-words: -A $A: no $want"; fail=1; }
            done
            grep -qE 'gfp=(a2|av):' <<< "$w" && { echo "FAIL footprint-words: -A $A: a word for a2 or av"; fail=1; }
        else
            grep -q 'gfp=src:' <<< "$w" && { echo "FAIL footprint-words: -A $A: a word for src, read a byte at a time"; fail=1; }
        fi
    done
done
if [ "$PLAT" = osx ]; then
    want=$(cat tests/fixtures/par_footprint_nested.expected.out)
    for C in xcc xcc-xc; do
        bin/$PLAT/$C -q -O2 -H . -o "$W/f.$C" "$F" > /dev/null 2>&1 || { echo "FAIL footprint-words: $C does not build the fixture"; fail=1; continue; }
        for r in cpu gpu all; do
            got=$(XC_PAR=$r "$W/f.$C" 2> /dev/null)
            [ "$got" = "$want" ] || { echo "FAIL footprint-words: $C XC_PAR=$r: $got, not $want"; fail=1; }
        done
    done
fi
[ $fail = 0 ] && echo "--- footprint-words: pass ---"
exit $fail
