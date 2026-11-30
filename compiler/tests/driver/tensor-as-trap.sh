#!/bin/bash
# tensor-as-trap.sh — as<T, R>() on a Tensor that holds another element type
# or rank stops the program with status 134 and says what the Tensor holds
# and what was asked: another element type, another rank, a dtype no tensor
# holds (F6_E2M3), a scalar, and a Tensor with no storage. The view it asks
# for when they agree runs.
#
#   bash tests/driver/tensor-as-trap.sh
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
#import "Files.xc"
#import "Tensor.xc"
i32 main(i32 argc, u8** argv)
    {
    // a: F32 [2, 3]; f6: F6_E2M3 [4]; s: an F32 scalar.
    u8* h = "{\"a\":{\"dtype\":\"F32\",\"shape\":[2,3],\"data_offsets\":[0,24]},"
            "\"f6\":{\"dtype\":\"F6_E2M3\",\"shape\":[4],\"data_offsets\":[24,27]},"
            "\"s\":{\"dtype\":\"F32\",\"shape\":[],\"data_offsets\":[27,31]}}";
    Data* d = new Data();
    u32 n = 0;
    while (h[n] != 0)
        n = n + 1;
    for (u32 k = 0; k < 8; k++)
        d.appendByte(k == 0 ? (u8)n : (u8)0);
    d.appendBytes(h, n);
    for (u32 k = 0; k < 31; k++)
        d.appendByte(0);
    Files.writeData(String.withCString("a.safetensors"), d);
    try
        {
        Map<String, Tensor>* w = Tensor.load("a.safetensors");
        Tensor* a = w.get(String.withCString("a"));
        tensor<f32, 2> ok = a.as<f32, 2>();
        Stdio.printf("ok %d\n", (i32)ok.count);
        if (argc == 2)
            {
            tensor<f64, 2> x = a.as<f64, 2>();
            }
        if (argc == 3)
            {
            tensor<f32, 1> x = a.as<f32, 1>();
            }
        if (argc == 4)
            {
            tensor<u8, 1> x = w.get(String.withCString("f6")).as<u8, 1>();
            }
        if (argc == 5)
            {
            tensor<f32, 1> x = w.get(String.withCString("s")).as<f32, 1>();
            }
        if (argc == 6)
            {
            Tensor* e = new Tensor();
            e.setName(String.withCString("e"));
            tensor<f32, 1> x = e.as<f32, 1>();
            }
        }
    catch (TensorError e)
        {
        Stdio.printf("%s\n", e.message().cString());
        }
    return 0;
    }
XC
cd "$W" || exit 1
for opt in -O0 -O2; do
    "$XC" -q $opt -H "$ROOT" -o a a.xc > a.out 2>&1 \
        || { echo "FAIL tensor-as-trap: $opt does not build"; head -3 a.out; fail=1; continue; }
    got=$(./a < /dev/null 2>&1 | tr '\n' ' ')
    [ "$got" = "ok 6 " ] || { echo "FAIL tensor-as-trap: $opt plain run gives '$got'"; fail=1; }
    for case in "x:'a' holds tensor<f32, 2> [2, 3] (F32), not tensor<f64, 2>" \
                "x y:'a' holds tensor<f32, 2> [2, 3] (F32), not tensor<f32, 1>" \
                "x y z:'f6' holds F6_E2M3 [4], which no tensor<T, R> holds, not tensor<u8, 1>" \
                "x y z w:'s' holds a scalar (F32), not tensor<f32, 1>" \
                "x y z w v:'e' holds nothing (no storage), not tensor<f32, 1>"; do
        args=${case%%:*}; what=${case#*:}
        ./a $args < /dev/null > o.out 2>&1; rc=$?
        [ $rc = 134 ] || { echo "FAIL tensor-as-trap: $opt '$args' exits $rc, not 134"; fail=1; continue; }
        grep -qF "$what" o.out || { echo "FAIL tensor-as-trap: $opt '$args' does not say '$what'"; head -4 o.out; fail=1; }
    done
done
[ $fail = 0 ] && echo "PASS tensor-as-trap"
exit $fail
