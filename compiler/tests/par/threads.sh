#!/bin/bash
# threads.sh — every `par` fixture that runs gives the same answer on any
# number of threads (par-blocks.md §9).
#
# A block's chunks are folded in chunk order, so an integer result must not
# depend on how many threads the range was split across. Each fixture with an
# .expected.out is built once and run with XC_PAR_THREADS = 1 (no threads at
# all), 2, 3 (a split that does not divide the range) and 16 (more threads than
# most chunks), and every run must print the expected output. On a Mac with
# Apple silicon it also runs with XC_PAR=gpu, which must agree too. The
# compile itself must print nothing. tensor_expr_par.xc, tensor_expr_gpu.xc and
# the inference fixtures are here too: the kernels of tensor expressions are
# par blocks, and Inference's row kernels run on the same threads.
#
#   bash tests/par/threads.sh                 # this machine, with bin/<plat>/xcc-xc
#   XCC=path/to/xcc ARCH=x86_64 bash tests/par/threads.sh
#
# Run from compiler/. Exits non-zero when any run differs.
set -u
export XC_PAR_REMOTE=none     # discovery is on by default; this test names no daemon
cd "$(dirname "$0")/../.." || exit 2
case "$(uname -s)" in Darwin) PLAT=osx ;; *) PLAT=linux ;; esac
XCC=${XCC:-bin/$PLAT/xcc-xc}
ARCH=${ARCH:-}
[ -x "$XCC" ] || { echo "threads: no compiler at $XCC"; exit 2; }
WORK=$(mktemp -d "${TMPDIR:-/tmp}/par-threads.XXXXXX")
trap 'rm -rf "${WORK:?}"' EXIT

pass=0; fail=0
for src in tests/fixtures/par_*.xc tests/fixtures/tensor_expr_par.xc tests/fixtures/tensor_expr_gpu.xc tests/fixtures/inference_ops.xc tests/fixtures/inference_delta.xc tests/fixtures/inference_qwen35.xc; do
    name=$(basename "$src" .xc)
    exp="tests/fixtures/$name.expected.out"
    [ -f "$exp" ] || continue
    if ! "$XCC" -q -H . ${ARCH:+-A "$ARCH"} -o "$WORK/$name" "$src" > "$WORK/$name.err" 2>&1; then
        echo "FAIL $name: does not build"; sed 's/^/    /' "$WORK/$name.err" | head -5
        fail=$((fail + 1)); continue
    fi
    # A clean fixture compiles in silence: anything printed is a warning it
    # should not have, or a stray print left in the compiler. A fixture that
    # expects a warning (a block kept on the CPU on purpose) names it in an
    # `//xtc-warn: <text>` line, and only that line is let through.
    sed -n 's|^//xtc-warn: *||p' "$src" > "$WORK/$name.want"
    # A warning prints as an error does: its message, then the source line
    # and a caret under the column. The message is what is matched; the
    # source and caret lines under it go with it.
    awk '{ l[NR] = $0 } END { for (i = 1; i <= NR; i++) { s = l[i]; gsub(/\033\[[0-9;]*m/, "", s); if (s ~ /^ *\^ *$/) { d[i] = 1; d[i - 1] = 1 } } for (i = 1; i <= NR; i++) if (!d[i]) print l[i] }' \
        "$WORK/$name.err" > "$WORK/$name.rest" && mv "$WORK/$name.rest" "$WORK/$name.err"
    if [ -s "$WORK/$name.want" ]; then
        grep -v -F -f "$WORK/$name.want" "$WORK/$name.err" > "$WORK/$name.rest" || true
        mv "$WORK/$name.rest" "$WORK/$name.err"
    fi
    if [ -s "$WORK/$name.err" ]; then
        echo "FAIL $name: the compiler printed:"; sed 's/^/    /' "$WORK/$name.err" | head -5
        fail=$((fail + 1)); continue
    fi
    ok=1
    for t in 1 2 3 16; do
        if ! XC_PAR_THREADS=$t timeout 60 "$WORK/$name" > "$WORK/$name.out" 2>&1 ||
           ! cmp -s "$WORK/$name.out" "$exp"; then
            echo "FAIL $name with XC_PAR_THREADS=$t:"; sed 's/^/    /' "$WORK/$name.out" | head -5
            ok=0
        fi
    done
    # On a Mac with Apple silicon, the same answer from the GPU (XC_PAR=gpu
    # sends every block that has a Metal kernel there; the rest stay on the
    # CPU, which is the fallback and must still agree).
    if [ -z "$ARCH" ] && [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ]; then
        # A program that prints where its blocks ran has its own answer for
        # the GPU (<name>.expected-gpu.out), the device named only "metal".
        gexp="$exp"
        [ -f "tests/fixtures/$name.expected-gpu.out" ] && gexp="tests/fixtures/$name.expected-gpu.out"
        if ! XC_PAR=gpu timeout 60 "$WORK/$name" > "$WORK/$name.raw" 2>&1 ||
           ! sed 's/metal:.*$/metal/' "$WORK/$name.raw" > "$WORK/$name.out" ||
           ! cmp -s "$WORK/$name.out" "$gexp"; then
            echo "FAIL $name with XC_PAR=gpu:"; sed 's/^/    /' "$WORK/$name.out" | head -5
            ok=0
        fi
    fi
    if [ $ok = 1 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); fi
done
echo "--- par threads${ARCH:+ ($ARCH)}: pass=$pass fail=$fail ---"
[ $fail = 0 ]
