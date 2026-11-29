// TensorPar.xc — what the kernels of tensor expressions run on.
//
// The compiler turns each tensor expression (`a * b + c`, `t[.., ..] = x`,
// `t += u`) into one kernel: a function that works out the broadcast shape,
// and `par` blocks that compute every element of the result from the
// operands in one pass, wherever par runs them (the CPU's threads or a GPU).
// A write into an f4 destination is a CPU block instead, whose threads cut
// on bytes. This file holds what those kernels share: the shape checks and
// the CPU block's run. The compiler imports it, with Par.xc, into a unit
// that has a tensor expression.

#if ARCH_m68k
// The par runtime is not built for the Atari, which has no threads: a kernel's
// block is run on the calling thread, and this is all of ParChunk it uses.
class ParChunk : Object
{
    i64 lo;
    i64 hi;

    void run(void)
    {
    }
    ParChunk* copyChunk(void)
    {
        return (ParChunk*)0;
    }
    u8* gpuSource(void)
    {
        return "";
    }
    u8* parName(void)
    {
        return "par";
    }
    void merge(ParChunk* other)
    {
    }
}
// A kernel's par blocks run on the calling thread, and this is all of Par
// they use.
class Par : Object
{
    static void run(ParChunk* c, i64 lo, i64 hi)
    {
        if (hi <= lo)
            return;
        c.lo = lo;
        c.hi = hi;
        c.run();
    }
    static i64 spanOf(pointer p, i64 width, bool simd)
    {
        return -1;
    }
}
#else
#import "Par.xc"
#endif

// A result dimension `k` of size `n` meets an operand's dimension of size `d`:
// the size they broadcast to. Each must be the other or 1.
u64 _xt_tensor_bdim(u64 n, u64 d, u64 k)
{
    if (d == n || d == 1)
        return n;
    if (n == 1)
        return d;
    _xt_tensor_put("\n=== xcc: tensor shapes that do not broadcast ===\n  dimension ");
    _xt_tensor_putNum(k);
    _xt_tensor_put(" of the result: sizes ");
    _xt_tensor_putNum(n);
    _xt_tensor_put(" and ");
    _xt_tensor_putNum(d);
    _xt_tensor_put("; each must be the same, or 1\n");
    _xt_tensor_stop();
    return n;
}

// An operand's dimension of size `d` written into dimension `k` of a
// destination, of size `n`: it must be n, or 1 and repeat.
void _xt_tensor_bset(u64 n, u64 d, u64 k)
{
    if (d == n || d == 1)
        return;
    _xt_tensor_put("\n=== xcc: a tensor that does not fit its destination ===\n  dimension ");
    _xt_tensor_putNum(k);
    _xt_tensor_put(": size ");
    _xt_tensor_putNum(d);
    _xt_tensor_put(" into size ");
    _xt_tensor_putNum(n);
    _xt_tensor_put("; it must be the same, or 1\n");
    _xt_tensor_stop();
}

// Run a kernel's block over its `items` work items (rows, or elements when
// every operand is contiguous), `total` elements in all. A small kernel, one
// that must run in order, and one started while another block runs (a tensor
// expression inside a par block) run on the calling thread; the others on
// the CPU's threads, as a CPU par block does.
void _xt_tensor_run(ParChunk* c, i64 items, u64 total, bool serial)
{
#if ARCH_6502 || ARCH_m68k || ARCH_wasm32
    c.lo = 0;
    c.hi = items;
    c.run();
#else
    if (serial || total < 32768)
        {
        c.lo = 0;
        c.hi = items;
        c.run();
        return;
        }
    Par.runCpuShared(c, 0, items);
#endif
}

// tensor<T, 2>.matmul: a product whose inner sizes differ (`a` is m x k,
// `b` is k2 x n), and one written into a destination of another shape.
void _xt_tensor_fail_matmul(u64 m, u64 k, u64 k2, u64 n)
{
    _xt_tensor_put("\n=== xcc: tensor shapes that do not multiply ===\n  matmul of a ");
    _xt_tensor_putNum(m);
    _xt_tensor_put(" x ");
    _xt_tensor_putNum(k);
    _xt_tensor_put(" tensor by a ");
    _xt_tensor_putNum(k2);
    _xt_tensor_put(" x ");
    _xt_tensor_putNum(n);
    _xt_tensor_put(" one: the first's columns must equal the second's rows\n");
    _xt_tensor_stop();
}

void _xt_tensor_fail_matmul_into(u64 dm, u64 dn, u64 m, u64 n)
{
    _xt_tensor_put("\n=== xcc: a matrix product that does not fit its destination ===\n  c.matmul(a, b) of a ");
    _xt_tensor_putNum(m);
    _xt_tensor_put(" x ");
    _xt_tensor_putNum(n);
    _xt_tensor_put(" product into a ");
    _xt_tensor_putNum(dm);
    _xt_tensor_put(" x ");
    _xt_tensor_putNum(dn);
    _xt_tensor_put(" tensor\n");
    _xt_tensor_stop();
}

// The CPU's share of a tensor's matrix product. Where the par runtime runs
// the product's block on the CPU, it calls one of these on each tile of C
// (ParGemm.tensorRun), with A, B and C advanced to the tile and the
// signature of a matrix kernel (ParGemm.xc): C = A * B over m x n x kk, A's
// and B's rows lda and ldb elements apart, C's ldc. Each element is the
// block's own chain in k order from +0.0. On x86-64 the matrix kernel
// multiplies then adds, as the loops do, so it serves both goals. On arm64
// the kernels fuse each multiply into its add: they serve a block whose
// goal is speed, and one whose goal is accuracy runs exact loops, four rows
// at a time and vectorised along the row, each multiply and add rounded.
// The loops start from row s, which is 0 (kk is below 2^31): a matrix nest
// from a row the compiler cannot see calls the kernel itself, not the tiled
// driver, as a par tile's share does. The unit registers the function its
// block needs as the block is reached (_xt_tmm_use_…).
#if PAR_MATMUL && ((ARCH_arm64 && !OS_ios && !OS_android) || (ARCH_x86_64 && !OS_windows))
#if ARCH_arm64
bool _xt_tmm_exact_f32(pointer pa, pointer pb, pointer pc, u64 mn, u32 kk, u32 lda, u32 ldb, u32 ldc)
{
    f32* a = (f32*)pa;
    f32* b = (f32*)pb;
    f32* c = (f32*)pc;
    u32 m = (u32)mn;
    u32 n = (u32)(mn >> 32);
    u32 i = 0;
    while (i + 4 <= m)
    {
        f32* c0 = c + (u64)i * ldc;
        f32* c1 = c0 + ldc;
        f32* c2 = c1 + ldc;
        f32* c3 = c2 + ldc;
        for (u32 j = 0; j < n; j++) :goal(accuracy)
        {
            c0[j] = 0.0;
            c1[j] = 0.0;
            c2[j] = 0.0;
            c3[j] = 0.0;
        }
        f32* a0 = a + (u64)i * lda;
        for (u32 k = 0; k < kk; k++)
        {
            f32 x0 = a0[k];
            f32 x1 = a0[lda + k];
            f32 x2 = a0[2 * lda + k];
            f32 x3 = a0[3 * lda + k];
            f32* br = b + (u64)k * ldb;
            for (u32 j = 0; j < n; j++) :goal(accuracy)
            {
                f32 y = br[j];
                c0[j] = c0[j] + x0 * y;
                c1[j] = c1[j] + x1 * y;
                c2[j] = c2[j] + x2 * y;
                c3[j] = c3[j] + x3 * y;
            }
        }
        i = i + 4;
    }
    while (i < m)
    {
        f32* c0 = c + (u64)i * ldc;
        for (u32 j = 0; j < n; j++) :goal(accuracy)
            c0[j] = 0.0;
        f32* a0 = a + (u64)i * lda;
        for (u32 k = 0; k < kk; k++)
        {
            f32 x0 = a0[k];
            f32* br = b + (u64)k * ldb;
            for (u32 j = 0; j < n; j++) :goal(accuracy)
                c0[j] = c0[j] + x0 * br[j];
        }
        i = i + 1;
    }
    return true;
}

bool _xt_tmm_exact_f64(pointer pa, pointer pb, pointer pc, u64 mn, u32 kk, u32 lda, u32 ldb, u32 ldc)
{
    f64* a = (f64*)pa;
    f64* b = (f64*)pb;
    f64* c = (f64*)pc;
    u32 m = (u32)mn;
    u32 n = (u32)(mn >> 32);
    u32 i = 0;
    while (i + 4 <= m)
    {
        f64* c0 = c + (u64)i * ldc;
        f64* c1 = c0 + ldc;
        f64* c2 = c1 + ldc;
        f64* c3 = c2 + ldc;
        for (u32 j = 0; j < n; j++) :goal(accuracy)
        {
            c0[j] = 0.0d;
            c1[j] = 0.0d;
            c2[j] = 0.0d;
            c3[j] = 0.0d;
        }
        f64* a0 = a + (u64)i * lda;
        for (u32 k = 0; k < kk; k++)
        {
            f64 x0 = a0[k];
            f64 x1 = a0[lda + k];
            f64 x2 = a0[2 * lda + k];
            f64 x3 = a0[3 * lda + k];
            f64* br = b + (u64)k * ldb;
            for (u32 j = 0; j < n; j++) :goal(accuracy)
            {
                f64 y = br[j];
                c0[j] = c0[j] + x0 * y;
                c1[j] = c1[j] + x1 * y;
                c2[j] = c2[j] + x2 * y;
                c3[j] = c3[j] + x3 * y;
            }
        }
        i = i + 4;
    }
    while (i < m)
    {
        f64* c0 = c + (u64)i * ldc;
        for (u32 j = 0; j < n; j++) :goal(accuracy)
            c0[j] = 0.0d;
        f64* a0 = a + (u64)i * lda;
        for (u32 k = 0; k < kk; k++)
        {
            f64 x0 = a0[k];
            f64* br = b + (u64)k * ldb;
            for (u32 j = 0; j < n; j++) :goal(accuracy)
                c0[j] = c0[j] + x0 * br[j];
        }
        i = i + 1;
    }
    return true;
}

bool _xt_tmm_fused_f32(pointer pa, pointer pb, pointer pc, u64 mn, u32 kk, u32 lda, u32 ldb, u32 ldc)
{
    f32* a = (f32*)pa;
    f32* b = (f32*)pb;
    f32* c = (f32*)pc;
    u32 m = (u32)mn;
    u32 n = (u32)(mn >> 32);
    u32 s = kk >> 31;
    for (u32 i = s; i < m; i++) :goal(speed)
        for (u32 j = 0; j < n; j++)
        {
            f32 t = 0.0;
            for (u32 k = 0; k < kk; k++)
                t = t + a[i * lda + k] * b[k * ldb + j];
            c[i * ldc + j] = t;
        }
    return true;
}

bool _xt_tmm_fused_f64(pointer pa, pointer pb, pointer pc, u64 mn, u32 kk, u32 lda, u32 ldb, u32 ldc)
{
    f64* a = (f64*)pa;
    f64* b = (f64*)pb;
    f64* c = (f64*)pc;
    u32 m = (u32)mn;
    u32 n = (u32)(mn >> 32);
    u32 s = kk >> 31;
    for (u32 i = s; i < m; i++) :goal(speed)
        for (u32 j = 0; j < n; j++)
        {
            f64 t = 0.0d;
            for (u32 k = 0; k < kk; k++)
                t = t + a[i * lda + k] * b[k * ldb + j];
            c[i * ldc + j] = t;
        }
    return true;
}

void _xt_tmm_use_f32(void)
{
    ParGemm.tensorTile(0, (pointer)&_xt_tmm_exact_f32);
}

void _xt_tmm_use_f64(void)
{
    ParGemm.tensorTile(1, (pointer)&_xt_tmm_exact_f64);
}

void _xt_tmm_use_f32_speed(void)
{
    ParGemm.tensorTile(2, (pointer)&_xt_tmm_fused_f32);
}

void _xt_tmm_use_f64_speed(void)
{
    ParGemm.tensorTile(3, (pointer)&_xt_tmm_fused_f64);
}
#else
bool _xt_tmm_kernel_f32(pointer pa, pointer pb, pointer pc, u64 mn, u32 kk, u32 lda, u32 ldb, u32 ldc)
{
    f32* a = (f32*)pa;
    f32* b = (f32*)pb;
    f32* c = (f32*)pc;
    u32 m = (u32)mn;
    u32 n = (u32)(mn >> 32);
    u32 s = kk >> 31;
    for (u32 i = s; i < m; i++) :goal(accuracy)
        for (u32 j = 0; j < n; j++)
        {
            f32 t = 0.0;
            for (u32 k = 0; k < kk; k++)
                t = t + a[i * lda + k] * b[k * ldb + j];
            c[i * ldc + j] = t;
        }
    return true;
}

bool _xt_tmm_kernel_f64(pointer pa, pointer pb, pointer pc, u64 mn, u32 kk, u32 lda, u32 ldb, u32 ldc)
{
    f64* a = (f64*)pa;
    f64* b = (f64*)pb;
    f64* c = (f64*)pc;
    u32 m = (u32)mn;
    u32 n = (u32)(mn >> 32);
    u32 s = kk >> 31;
    for (u32 i = s; i < m; i++) :goal(accuracy)
        for (u32 j = 0; j < n; j++)
        {
            f64 t = 0.0d;
            for (u32 k = 0; k < kk; k++)
                t = t + a[i * lda + k] * b[k * ldb + j];
            c[i * ldc + j] = t;
        }
    return true;
}

void _xt_tmm_use_f32(void)
{
    ParGemm.tensorTile(0, (pointer)&_xt_tmm_kernel_f32);
}

void _xt_tmm_use_f64(void)
{
    ParGemm.tensorTile(1, (pointer)&_xt_tmm_kernel_f64);
}

void _xt_tmm_use_f32_speed(void)
{
    ParGemm.tensorTile(2, (pointer)&_xt_tmm_kernel_f32);
}

void _xt_tmm_use_f64_speed(void)
{
    ParGemm.tensorTile(3, (pointer)&_xt_tmm_kernel_f64);
}
#endif
#else
void _xt_tmm_use_f32(void)
{
}

void _xt_tmm_use_f64(void)
{
}

void _xt_tmm_use_f32_speed(void)
{
}

void _xt_tmm_use_f64_speed(void)
{
}
#endif
