#!/bin/bash
# c-restlevel.sh — the functions of a C++ program that xcc leaves to clang
# are built as a native clang build would build them (#705): for the build's
# x86-64 level when it names one (-mavx2, -msimd=avx512), whose features are
# added to each function's own. tests/par/c-restlevel/madd.cpp's madd has no
# loop, so clang compiles it. Built for x86-64 with -mavx2 and with
# -msimd=avx512, its multiply-add must be a vfmadd; under the default
# -msimd=auto it stays baseline code. On an x86-64 host with AVX2 and FMA
# the -mavx2 build must print what clang++ -O3 -mavx2 -mfma's does.
# Skipped without clang++ or a disassembler.
#
#   bash tests/par/c-restlevel.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
if ! clang++ --version >/dev/null 2>&1; then echo "--- c-restlevel: skipped (no clang++) ---"; exit 0; fi
if [ "$PLAT" = osx ]; then DIS=(xcrun llvm-objdump -d --no-show-raw-insn -M intel)
elif command -v llvm-objdump >/dev/null 2>&1; then DIS=(llvm-objdump -d --no-show-raw-insn -M intel)
elif command -v objdump >/dev/null 2>&1; then DIS=(objdump -d --no-show-raw-insn -M intel)
else echo "--- c-restlevel: skipped (no disassembler) ---"; exit 0; fi
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/par/c-restlevel/madd.cpp
fail=0
# A host without the x86-64 Linux C++ headers cannot build madd.cpp for it.
XC_C_TRACE=0 "$XC" -q -A x86_64 -O3 -std=c++17 -H . -S -o "$W/probe.s" "$F" > "$W/probe" 2>&1 \
    || { echo "--- c-restlevel: skipped (no x86-64 C++ build here: $(grep -v warning "$W/probe" | head -1 | cut -c1-120)) ---"; exit 0; }
# madd's instructions in a linked binary.
madd_code() { "${DIS[@]}" "$1" | awk '/<_Z4madd[^>]*>:$/{f=1; next} f && /^$/{exit} f'; }
for lv in "" -mavx2 -msimd=avx512; do
    XC_C_TRACE=1 "$XC" -q -A x86_64 -O3 -std=c++17 $lv -H . -o "$W/x$lv" "$F" > "$W/b" 2>&1 \
        || { echo "FAIL c-restlevel: madd.cpp ($lv) does not build"; grep -v warning "$W/b" | head -3; fail=1; continue; }
    code=$(madd_code "$W/x$lv")
    [ -n "$code" ] || { echo "FAIL c-restlevel: no madd in the ($lv) binary"; fail=1; continue; }
    if [ -z "$lv" ]; then
        echo "$code" | grep -q 'vfmadd' && { echo "FAIL c-restlevel: madd fuses in the default build, which runs on any x86-64"; fail=1; }
    else
        echo "$code" | grep -q 'vfmadd' || { echo "FAIL c-restlevel: madd ($lv) is not built for the level (no vfmadd)"; echo "$code" | head -8; fail=1; }
    fi
done
if [ "$(uname -m)" = x86_64 ] && grep -qw avx2 /proc/cpuinfo 2>/dev/null && grep -qw fma /proc/cpuinfo 2>/dev/null; then
    clang++ -O3 -std=c++17 -mavx2 -mfma -o "$W/ref" "$F" || { echo "FAIL c-restlevel: clang++ does not build madd.cpp"; exit 1; }
    [ "$("$W/x-mavx2")" = "$("$W/ref")" ] || { echo "FAIL c-restlevel: -mavx2 gives '$("$W/x-mavx2")', clang++'s '$("$W/ref")'"; fail=1; }
fi
[ $fail = 0 ] && echo "--- c-restlevel: pass ---" || echo "--- c-restlevel: FAIL ---"
exit $fail
