#!/bin/bash
# cppcorpus.sh — the C++ path's corpus: programs in tests/par/cpp/ that use
# the language broadly (templates, multiple and virtual inheritance, lambdas,
# the containers, RAII and moves, operator overloading, exceptions, numeric
# kernels, struct layout, iterators, globals, strings, the parallel
# algorithms; ranges and concepts, coroutines, threads and atomics,
# iostreams, RTTI through virtual bases, __int128 and bitfields, std::format
# and smaller library pieces), most with loops for xcc to take. Each is
# built by clang++ -O2
# alone and by xcc, plain and with --par-style=auto (run on the CPU and the
# GPU); every xcc build must give clang++'s output. macOS (libc++) and Linux
# (libstdc++). Skipped where there is no clang++. Self-hosted compiler only.
# Every function a loop was moved into ($xcl, Languages.extractLoops) must
# be called from outside such functions in the image: a copy nothing calls
# is a loop that runs serially where it was, and blocks made of it are
# counted for nothing (#1736). Each program's line counts its blocks,
# those in moved-out loops, and the loops refused.
#
#   bash tests/par/cppcorpus.sh [pattern]
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
# libc++'s parallel algorithms are its experimental library on macOS;
# libstdc++ (Linux) has them in the standard one.
EXP=$( [ "$(uname -s)" = Darwin ] && echo -fexperimental-library || echo )
if ! clang++ --version >/dev/null 2>&1; then
    echo "--- cppcorpus: skipped (no clang++) ---"
    exit 0
fi
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
# The $xcl functions in an image that no code outside them refers to.
xclDead() {
    local syms dis
    syms=$(nm "$1" 2>/dev/null | awk '{ print $NF }' | grep '\$xcl[0-9]' | sort -u)
    [ -n "$syms" ] || return 0
    if [ "$(uname -s)" = Darwin ]; then dis=$(otool -tV "$1"); else dis=$(objdump -d --no-show-raw-insn "$1"); fi
    # The disassembly outside the $xcl functions: a line that starts in
    # column 0 and ends in ':' names the function the lines after it are in.
    printf '%s\n' "$dis" | awk '/^[^ \t].*:$/ { inx = ($0 ~ /[$]xcl[0-9]/); next } !inx' > "$W/outside"
    for s in $syms; do
        grep -qF "$s" "$W/outside" || printf '%s ' "$s"
    done
}
fail=0; n=0; taken=0
for f in tests/par/cpp/${1:-}*.cpp; do
    b=$(basename "$f" .cpp)
    n=$((n + 1))
    clang++ -std=c++20 $EXP -O2 -w -o "$W/$b.ref" "$f" || { echo "FAIL cppcorpus: $b: clang++ does not build it"; fail=1; continue; }
    ref=$("$W/$b.ref")
    XC_C_TRACE=1 "$XC" -q -O3 -std=c++20 -H . -o "$W/$b" "$f" > "$W/$b.log" 2>&1 \
        || { echo "FAIL cppcorpus: $b does not build"; grep -v 'warning' "$W/$b.log" | sed -n 1,5p; fail=1; continue; }
    got=$("$W/$b" 2>&1)
    [ "$got" = "$ref" ] || { echo "FAIL cppcorpus: $b gives '$got', clang++'s '$ref'"; fail=1; }
    XC_PAR_OUTLINE_TRACE=1 "$XC" -q -O3 --par-style=auto -std=c++20 -H . -o "$W/$b.par" "$f" > "$W/$b.plog" 2>&1 \
        || { echo "FAIL cppcorpus: $b does not build with --par-style=auto"; grep -v 'warning' "$W/$b.plog" | sed -n 1,5p; fail=1; continue; }
    for d in cpu gpu; do
        got=$(XC_PAR=$d "$W/$b.par" 2>&1)
        [ "$got" = "$ref" ] || { echo "FAIL cppcorpus: $b ($d) gives '$got', clang++'s '$ref'"; fail=1; }
    done
    taken=$((taken + $(grep -c 'outlined, a block' "$W/$b.plog")))
    for img in "$W/$b" "$W/$b.par"; do
        dead=$(xclDead "$img")
        [ -z "$dead" ] || { echo "FAIL cppcorpus: $b: $(basename "$img") has moved-out loops nothing calls: $dead"; fail=1; }
    done
    printf '  %-12s blocks %d (%d of them in moved-out loops), loops refused %d\n' "$b" \
        "$(grep -c 'outlined, a block' "$W/$b.plog")" "$(grep 'outlined, a block' "$W/$b.plog" | grep -c '\$xcl[0-9]')" "$(grep -c 'not a block' "$W/$b.plog")"
done
echo "cppcorpus: $n programs, $taken blocks"
[ $fail = 0 ] && echo "--- cppcorpus: pass ---" || echo "--- cppcorpus: FAIL ---"
exit $fail
