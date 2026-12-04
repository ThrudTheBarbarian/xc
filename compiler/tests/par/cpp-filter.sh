#!/bin/bash
# cpp-filter.sh — dynamic exception specifications (#983): a landing pad's
# `filter` clause, which xcc reads and writes into the LSDA's exception-spec
# table (a list of type indices after the type table; the record's value
# -(1 + its offset)). tests/par/cpp-filter/spec.cpp, built with -std=c++14,
# has throw(int), throw(int, char) and throw() functions, each with a loop,
# and with a cleanup or a catch beside the filter. An exception of a listed
# type passes; any other reaches std::terminate, whose handler prints and
# exits 3. Each case must print clang++'s output and exit as it does, with
# no function left to clang. Skipped without clang++.
#
#   bash tests/par/cpp-filter.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
if ! clang++ --version >/dev/null 2>&1; then echo "--- cpp-filter: skipped (no clang++) ---"; exit 0; fi
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/par/cpp-filter/spec.cpp
fail=0
clang++ -std=c++14 -O2 -w -o "$W/ref" "$F" || { echo "FAIL cpp-filter: clang++ does not build spec.cpp"; exit 1; }
XC_C_TRACE=1 "$XC" -q -std=c++14 -O2 -H . -o "$W/x" "$F" > "$W/b" 2>&1 \
    || { echo "FAIL cpp-filter: spec.cpp does not build"; grep -v warning "$W/b" | head -3; exit 1; }
grep -q 'left to clang:' "$W/b" && { echo "FAIL cpp-filter: functions left to clang:"; grep 'because of' "$W/b" | head -2; fail=1; }
for c in pass double char none; do
    want=$("$W/ref" $c; echo "rc=$?")
    got=$("$W/x" $c 2>&1; echo "rc=$?")
    [ "$got" = "$want" ] || { echo "FAIL cpp-filter: case $c gives"; echo "$got" | head -12; echo "  clang++'s:"; echo "$want" | head -12; fail=1; }
done
[ $fail = 0 ] && echo "--- cpp-filter: pass ---" || echo "--- cpp-filter: FAIL ---"
exit $fail
