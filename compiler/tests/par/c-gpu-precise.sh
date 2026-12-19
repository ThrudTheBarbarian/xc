#!/bin/bash
# c-gpu-precise.sh — a C loop the outliner lifts gives clang's answer on the
# GPU too (#1743). Its float division and square root round as the CPU's do:
# without -fgoal=speed a lifted block keeps precise maths on every GPU back end
# (Metal's safe maths mode, PTX's .rn forms, SPIR-V's and WGSL's exactly
# rounded division and root, no contraction). tests/par/c-gpu-precise/gpu_precise.c fills
# an array through `/ 7.0f` and sqrtf and prints a checksum of its bits: each
# build prints clang's checksum on the CPU, the GPU and by default. Built with
# -fgoal=speed, the block keeps fast maths (its kernels say ` fast`), and the
# default build's do not. Where there is no GPU the GPU runs fall back to the
# CPU. Skipped without clang. Self-hosted compiler only.
#
#   bash tests/par/c-gpu-precise.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
clang --version > /dev/null 2>&1 || { echo "--- c-gpu-precise: skipped (no clang) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
SRC=tests/par/c-gpu-precise/gpu_precise.c
fail=0
clang -O2 -o "$W/ref" "$SRC" -lm || { echo "FAIL c-gpu-precise: clang does not build it"; exit 1; }
want=$("$W/ref")
# The kernels' first lines: `// xcpar <kind> ...`, ending ` fast` for a
# speed-goal block.
fastkernels() { strings -n 8 "$1" | grep -E '^// xcpar ' | grep -c ' fast$'; }
XC_PAR_OUTLINE_TRACE=1 "$XC" -q -O3 -H . -o "$W/x" "$SRC" > "$W/b" 2>&1 \
    || { echo "FAIL c-gpu-precise: does not build"; grep -v warning "$W/b" | head -3; exit 1; }
grep -q 'outlined, a block' "$W/b" || { echo "FAIL c-gpu-precise: no loop became a block"; grep outline "$W/b" | head -5; fail=1; }
for d in cpu gpu default; do
    if [ $d = default ]; then got=$("$W/x"); else got=$(XC_PAR=$d "$W/x"); fi
    [ "$got" = "$want" ] && echo "  ok: $d gives clang's $want" \
        || { echo "  FAIL: $d gives '$got', clang's '$want'"; fail=1; }
done
k=$(fastkernels "$W/x")
[ "$k" = 0 ] && echo "  ok: no kernel is built for speed" \
    || { echo "  FAIL: $k kernel(s) built for speed without -fgoal=speed"; fail=1; }
"$XC" -q -O3 -H . -fgoal=speed -o "$W/f" "$SRC" > "$W/fb" 2>&1 \
    || { echo "FAIL c-gpu-precise: -fgoal=speed does not build"; grep -v warning "$W/fb" | head -3; exit 1; }
k=$(fastkernels "$W/f")
[ "$k" != 0 ] && echo "  ok: -fgoal=speed keeps fast maths ($k kernel(s))" \
    || { echo "  FAIL: -fgoal=speed built no kernel for speed"; fail=1; }
got=$(XC_PAR=cpu "$W/f")
[ "$got" = "$want" ] && echo "  ok: -fgoal=speed on the CPU gives clang's $want" \
    || { echo "  FAIL: -fgoal=speed on the CPU gives '$got', clang's '$want'"; fail=1; }
[ $fail = 0 ] && echo "--- c-gpu-precise: pass ---" || echo "--- c-gpu-precise: FAIL ---"
exit $fail
