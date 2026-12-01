#!/bin/bash
# inference-trap.sh — Inference's operations stop the program with status 134
# and a report naming the shapes when their operands do not fit: heads that
# are not a multiple of the kv heads, an embedding id outside the table, a KV
# cache appended past its capacity, an odd rotary dimension, a weight of the
# wrong length, a causal mask over fewer keys than queries. The operations
# run when the shapes fit.
#
#   bash tests/driver/inference-trap.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
case "$XC" in /*) ;; *) XC="$ROOT/$XC" ;; esac
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
cat > "$W/a.xc" <<'XC'
#import "Stdio.xc"
#import "Inference.xc"
i32 main(i32 argc, u8** argv)
    {
    tensor<f32, 3> q = new tensor<f32, 3>(6, 3, 8);
    tensor<f32, 3> k = new tensor<f32, 3>(3, 3, 8);
    tensor<f32, 3> o = Inference.attention(q, k, k, true);
    tensor<f32, 2> t = new tensor<f32, 2>(10, 4);
    tensor<i32, 1> ids = Inference.positions(8, 2);
    tensor<f32, 2> e = Inference.embedding(t, ids);
    Stdio.printf("ok %d %d\n", (i32)o.count, (i32)e.count);
    if (argc == 2)
        o = Inference.attention(q, new tensor<f32, 3>(4, 3, 8), new tensor<f32, 3>(4, 3, 8), true);
    if (argc == 3)
        e = Inference.embedding(t, Inference.positions(9, 2));
    if (argc == 4)
        {
        KVCache* c = KVCache.withCapacity(3, 4, 8);
        c.append(k, k);
        c.append(k[.., 0..2, ..], k[.., 0..2, ..]);
        }
    if (argc == 5)
        Inference.ropePairs(q, 0, 10000.0, 5);
    if (argc == 6)
        e = Inference.rmsNorm(e, new tensor<f32, 1>(5), 0.00001);
    if (argc == 7)
        o = Inference.attention(q, k[.., 0..2, ..], k[.., 0..2, ..], true);
    return 0;
    }
XC
cd "$W" || exit 1
for opt in -O0 -O2; do
    "$XC" -q $opt -H "$ROOT" -o a a.xc > a.out 2>&1 \
        || { echo "FAIL inference-trap: $opt does not build"; head -3 a.out; fail=1; continue; }
    got=$(./a < /dev/null 2>&1 | tr '\n' ' ')
    [ "$got" = "ok 144 8 " ] || { echo "FAIL inference-trap: $opt plain run gives '$got'"; fail=1; }
    for case in "x:Inference.attention cannot take|q has 6 heads, which is not a multiple of k's 4" \
                "x y:Inference.embedding cannot take|the token id at 1 is outside the table, which has 10 rows" \
                "x y z:KVCache.append cannot take|appending would make 5 positions, more than the capacity, 4" \
                "x y z w:Inference.ropePairs cannot take|the rotary dimension is 5; it must be even and at most a row's 8 elements" \
                "x y z w v:Inference.rmsNorm cannot take|weight has 5 elements, but a row of x has 4" \
                "x y z w v u:Inference.attention cannot take|a causal mask needs a key for each query: k has 2 positions and q 3"; do
        args=${case%%:*}; rest=${case#*:}; head=${rest%%|*}; what=${rest#*|}
        ./a $args < /dev/null > o.out 2>&1; rc=$?
        [ $rc = 134 ] || { echo "FAIL inference-trap: $opt '$args' exits $rc, not 134"; fail=1; continue; }
        grep -qF "$head" o.out && grep -qF "$what" o.out \
            || { echo "FAIL inference-trap: $opt '$args' does not say '$head' / '$what'"; head -4 o.out; fail=1; }
    done
done
[ $fail = 0 ] && echo "PASS inference-trap"
exit $fail
