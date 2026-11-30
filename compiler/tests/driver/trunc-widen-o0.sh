#!/bin/bash
# trunc-widen-o0.sh — tests/fixtures/trunc_then_widen.xc at -O0 and -O2, both
# compilers. The fixture corpus runs one level; the truncation whose high word
# leaked into a later zero extension showed at -O0 (arm64).
#     bash tests/driver/trunc-widen-o0.sh
cd "$(dirname "$0")/../.."
W=$(mktemp -d /tmp/trunc-widen.XXXX)
trap 'rm -rf "$W"' EXIT
rc=0
for c in xcc xcc-xc; do
    B=bin/osx/$c; [ -x "$B" ] || B=bin/linux/$c; [ -x "$B" ] || continue
    for o in 0 2; do
        "$B" -q -H . -O$o -o "$W/p" tests/fixtures/trunc_then_widen.xc || { echo "FAIL trunc-widen-o0: $c -O$o does not build"; rc=1; continue; }
        "$W/p" | cmp -s - tests/fixtures/trunc_then_widen.expected.out || { echo "FAIL trunc-widen-o0: $c -O$o: $("$W/p" | tr '\n' ' ')"; rc=1; }
    done
done
[ $rc = 0 ] && echo "trunc-widen-o0: ok"
exit $rc
