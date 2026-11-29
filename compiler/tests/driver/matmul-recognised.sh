#!/bin/bash
# matmul-recognised.sh — a matrix multiply is recognised however its sum
# starts: `double s = 0.0` (a float literal, widened) as well as `0.0d`, and
# f32 the same. The widened constant is folded to a double constant, so the
# nest matches the idiom and calls the kernel (arm64: __xt_sme_gemm_*, x86-64:
# __xt_x86_gemm_*). Both compilers.
#     bash tests/driver/matmul-recognised.sh
cd "$(dirname "$0")/../.."
W=$(mktemp -d /tmp/mm-recog.XXXX)
trap 'rm -rf "$W"' EXIT
rc=0
nest() {  # nest <type> <zero>
    cat <<SRC
#import "Stdio.xc"
void g($1* a, $1* b, $1* c, u32 m, u32 n, u32 kk, u32 lda, u32 ldb, u32 ldc)
{
    for (u32 i = (u32)0; i < m; i++)
        for (u32 j = (u32)0; j < n; j++)
            {
            $1 s = $2;
            for (u32 k = (u32)0; k < kk; k++)
                s = s + a[i * lda + k] * b[k * ldb + j];
            c[i * ldc + j] = s;
            }
}
i32 main(void)
{
    $1* a = new $1[64];
    g(a, a, a, (u32)8, (u32)8, (u32)8, (u32)8, (u32)8, (u32)8);
    return (i32)a[3];
}
SRC
}
for c in xcc xcc-xc; do
    [ -x "bin/osx/$c" ] || [ -x "bin/linux/$c" ] || continue
    B=bin/osx/$c; [ -x "$B" ] || B=bin/linux/$c
    for case in "double 0.0 f64" "double 0.0d f64" "float 0.0 f32"; do
        set -- $case
        nest "$1" "$2" > "$W/n.xc"
        for t in arm64 x86_64; do
            k=__xt_sme_gemm_$3; [ $t = x86_64 ] && k=__xt_x86_gemm_$3
            "$B" -q -H . -O2 -A $t -S -o "$W/n.s" "$W/n.xc" || { echo "FAIL matmul-recognised: $c -A $t ($1 s = $2) does not build"; rc=1; continue; }
            grep -q "$k" "$W/n.s" || { echo "FAIL matmul-recognised: $c -A $t: '$1 s = $2' is not recognised (no $k)"; rc=1; }
        done
    done
done
[ $rc = 0 ] && echo "matmul-recognised: ok"
exit $rc
