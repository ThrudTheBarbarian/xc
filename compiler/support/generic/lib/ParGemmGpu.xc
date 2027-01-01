// ParGemmGpu.xc — the par runtime's own matrix multiply on a GPU.
//
// A par block that computes one element of a matrix product per work item,
//
//   par gemm :grid(n, m) { s = 0.0; for (k ...) s = s + a[y*K + k] * b[k*n + x]; c[y*n + x] = s; }
//
// carries ` mm=…` on each kernel's header line (the compiler's parMatMulWords):
// its arrays, the grid's width and the strides, each read from the block
// object or a constant. Its own kernel runs one dot product a thread, reading
// A and B from memory for every multiply-add. The kernels here compute the
// same elements in tiles instead. A workgroup of 256 threads (16 x 16)
// computes a tile of 16T x 16T elements of C, each thread a T x T block of
// them in registers; it keeps BK columns of A's rows and BK rows of B's
// columns in workgroup memory at a time, double-buffered (one barrier a
// step), and loads the next step's while it computes. T and BK suit the GPU:
// 8 and 8 where registers are many (NVIDIA through CUDA and Vulkan), 4 and 4
// on Apple's GPUs (Metal and WebGPU) and other Vulkan devices. One kernel
// text is made for each block and kind (MSL, PTX, WGSL, SPIR-V), with the
// block's own header line and bindings, so each GPU runtime builds, binds and
// caches it as it does the block's kernel and only the dispatch changes: a
// grid of ceil(width / 16T) x ceil(rows / 16T) workgroups.
//
// Each element is the block's chain in k order from +0.0: a multiply and an
// add each rounded (or, for a block whose goal is speed, one fused
// multiply-add a step). A thread takes its rows' columns back and forth
// (0 to T-1, then T-1 to 0), which in PTX lets ptxas reuse an operand
// register: 4096^3 at 20.7 TFLOP/s on an RTX 5070 against 11.1. Past the
// last row, column or k the tiles hold zeros; a padded k adds +0.0 * +0.0
// after the real terms, which leaves the sum as it is (it starts at +0.0
// and so is never -0.0). So the result is bit for bit what the loops give on
// the CPU: under accuracy, the loops' separate multiply and add; under
// speed, the fused chain an arm64 build of the loops (and every CPU matrix
// kernel) computes. Metal, CUDA and Vulkan build the kernels with precise
// maths (no flushing of subnormals) whatever the block's goal; Chrome on a
// Mac builds WGSL as with fast maths (it fused and regrouped the adds), so
// the WGSL kernel keeps the k order by other means (wgsl), and subnormals may
// flush there.
//
// The block's kernel runs instead when a run does not fit: a range that is
// not whole rows of the grid, an index past an array's end or past 2^31, a
// trip count or stride that does not fit 31 bits, or XC_PAR_MATMUL=0.
//
// The GPU runtimes import this file only under PAR_MATMUL: the driver sets
// it to 1 for a unit with a grid block that may be a matrix product (the
// parser's look, then a second parse), and for libRuntime, which holds it
// for every program. A par program without one does not compile it.
#import "ParDevice.xc"
#if ARCH_wasm32
#import "ParWebGpu.xc"   // ParWebGpuMM, which ParWebGpuTiles (at the end) extends
#endif

// The scalars of the header word, in its order.
// 0 W, 1 H, 2 K, 3 oA, 4 yA, 5 kA, 6 oB, 7 kB, 8 xB, 9 oC, 10 yC, 11 xC
// A product of at most this many rows runs as a skinny product, on the CPU
// (ParGemm.tensorProduct) and on a GPU (ParGemmGpu's skinny kernels).
#ifndef PAR_SKINNY_ROWS
#define PAR_SKINNY_ROWS 8
#endif
// The skinny kernels' workgroup: its output columns, and k's rows staged a step.
#define PAR_SKINNY_COLS 16
#define PAR_SKINNY_KT 16

class ParMMDesc : Object
    {
    u8* _src;           // the section the description was read from
    u32 _esz;           // 4 or 8
    u32 _bt;            // B's element (,bt=): 0 A's, 1 bf16, 2 f16, widened exactly to A's
    bool _lanes;        // ,lanes: skinnyW's speed order (64 lanes, then the lanes in order)
    u32 _fa;            // byte offsets of A's, B's and C's pointers in the object
    u32 _fb;
    u32 _fc;
    bool _fast;
    u32* _kind;         // per scalar: 0 constant, 1 the object's field, 2 absent
    u32* _off;          // a field's byte offset
    u32* _w;            // its width
    u32* _val;          // a constant's value
    u32 _t;             // the thread's block of C is _t x _t (4 or 8); 0 until chosen
    u32 _bk;            // k columns a step (4 or 8)
    // For the run in hand (fits): the buffers' places and the dispatch.
    i32 _ia;
    i32 _ib;
    i32 _ic;
    u32 _gx;
    u32 _gy;
    // The kernel made for this section, once.
    u8* _kernel;
    bool _tried;
    // The skinny form (#927): a product of at most PAR_SKINNY_ROWS rows, one
    // thread an output column; its own kernel text, and its grid.
    bool _sk;           // this run is skinny (fits)
    bool _skUsed;       // and runs as such (kernel)
    bool _skTried;
    u8* _skKernel;
    u32 _sgx;
    u32 _sgx1;          // Metal's k-order form of it: 8 columns a workgroup (#2189)
    bool _sk8;          // and this run takes it (kernel)
    bool _skRow;        // the skinny run's row form: B's k stride is 1
    bool _skPtxTried;
    u8* _skPtx;         // the row form in PTX (CUDA), made once
    bool _skSpvTried;
    u8* _skSpv;         // the row form in SPIR-V (Vulkan), made once
    bool _skWgslTried;
    u8* _skWgsl;        // the row form in WGSL (WebGPU), made once
    bool _lnTried;
    u8* _lnKernel;      // the lanes form, for the kind first asked (Metal, CUDA)

    void init(void)
        {
        _kind = new u32[12];
        _off = new u32[12];
        _w = new u32[12];
        _val = new u32[12];
        }

    // A scalar's value in this object, or -1 when it does not fit 31 bits.
    i64 value(u8* obj, u32 i)
        {
        if (_kind[i] == (u32)0)
            return (i64)_val[i];
        if (_kind[i] != (u32)1)
            return (i64)-1;
        i64 v = _w[i] == (u32)8 ? *(i64*)(obj + _off[i]) : (i64)*(u32*)(obj + _off[i]);
        return v >= (i64)0 && v < (i64)2147483647 ? v : (i64)-1;
        }

    u32 bm(void)  { return (u32)16 * _t; }          // the tile's rows and columns
    // B's elements are A's type: what every kernel but the skinny one reads.
    // A reader that cannot widen B must refuse a description where this is
    // false, not read B at A's width.
    bool plainB(void) { return _bt == (u32)0; }
    // The element is the chain in k order (no `lanes`): what the tiles compute.
    bool plainOrder(void) { return !_lanes; }
    u32 bsz(void) { return _bt == (u32)0 ? _esz : (u32)2; }
    u32 ap(void)  { return (u32)16 * _t + (u32)4; } // a row of the A tile, padded
    u32 la(void)  { return _t * _bk / (u32)16; }    // elements of A (and of B) a thread loads a step
    u32 rs(void)  { return (u32)256 / _bk; }        // rows between a thread's A loads
    u32 ks(void)  { return (u32)16 / _t; }          // k rows between its B loads
    }

// A growing list of 32-bit words.
class ParWords : Object
    {
    u32* _w;
    u32 _n;
    u32 _cap;

    void init(void)
        {
        _cap = (u32)256;
        _w = new u32[_cap];
        _n = (u32)0;
        }

    void add(u32 v)
        {
        if (_n == _cap)
            {
            u32* nw = new u32[_cap * (u32)2];
            for (u32 i = (u32)0; i < _n; i = i + (u32)1)
                nw[i] = _w[i];
            delete _w;
            _w = nw;
            _cap = _cap * (u32)2;
            }
        _w[_n] = v;
        _n = _n + (u32)1;
        }

    void addAll(ParWords* o)
        {
        for (u32 i = (u32)0; i < o._n; i = i + (u32)1)
            add(o._w[i]);
        }
    }

// The tiled kernel as a SPIR-V module: the same steps as the MSL, in
// structured control flow. Bindings as the block's own module has them: 0 the
// block object (read as words), 1… the buffers in header order; the span
// pushed as 32 bytes, of which only the low words of lo and hi are read (they
// fit 31 bits), so the module needs no 64-bit integers. Under accuracy each
// multiply and add carries NoContraction; under speed each step is one
// GLSL.std.450 Fma.
class ParMMSpirv : Object
    {
    ParWords* _deco;
    ParWords* _glob;
    ParWords* _vars;
    ParWords* _fn;
    u32 _id;
    u32 _bool;
    u32 _u32;
    u32 _flt;
    u32 _pSbU32;
    u32 _pSbF;
    u32 _pPcU32;
    u32 _pWgF;
    u32 _glsl;
    u32 _fltZero;
    u32 _consts[96];
    u32 _constIds[96];
    u32 _nconsts;
    ParMMDesc* _d;
    u32 _args;
    u32 _pc;
    u32 _bufVar[16];
    u32 _As;
    u32 _Bs;
    u32 _c[64];
    u32 _ra[4];
    u32 _rv[4];
    u32 _K;
    u32 _W;
    u32 _sc[12];
    u32 _ak;
    u32 _ar;
    u32 _bc;
    u32 _bk;
    u32 _aok[4];
    u32 _abase[4];
    u32 _bok;
    u32 _bbase;

    void init(void)
        {
        _deco = new ParWords();
        _glob = new ParWords();
        _vars = new ParWords();
        _fn = new ParWords();
        _id = (u32)1;
        _glsl = fresh();
        }

    u32 fresh(void)
        {
        u32 r = _id;
        _id = _id + (u32)1;
        return r;
        }

    // An instruction's first word: n operand words follow.
    void op(ParWords* w, u32 opc, u32 n)
        {
        w.add(((n + (u32)1) << (u32)16) | opc);
        }

    void op1(ParWords* w, u32 opc, u32 a)
        {
        op(w, opc, (u32)1);
        w.add(a);
        }

    void op2(ParWords* w, u32 opc, u32 a, u32 b)
        {
        op(w, opc, (u32)2);
        w.add(a);
        w.add(b);
        }

    void op3(ParWords* w, u32 opc, u32 a, u32 b, u32 c)
        {
        op(w, opc, (u32)3);
        w.add(a);
        w.add(b);
        w.add(c);
        }

    void op4(ParWords* w, u32 opc, u32 a, u32 b, u32 c, u32 d)
        {
        op(w, opc, (u32)4);
        w.add(a);
        w.add(b);
        w.add(c);
        w.add(d);
        }

    // A u32 constant, made once.
    u32 k(u32 v)
        {
        for (u32 i = (u32)0; i < _nconsts; i = i + (u32)1)
            if (_consts[i] == v)
                return _constIds[i];
        u32 r = fresh();
        op3(_glob, (u32)43, _u32, r, v);
        if (_nconsts < (u32)96)
            {
            _consts[_nconsts] = v;
            _constIds[_nconsts] = r;
            _nconsts = _nconsts + (u32)1;
            }
        return r;
        }

    u32 bin(u32 opc, u32 ty, u32 a, u32 b)
        {
        u32 r = fresh();
        op4(_fn, opc, ty, r, a, b);
        return r;
        }

    u32 iadd(u32 a, u32 b) { return bin((u32)128, _u32, a, b); }
    u32 imul(u32 a, u32 b) { return bin((u32)132, _u32, a, b); }
    u32 udiv(u32 a, u32 b) { return bin((u32)134, _u32, a, b); }
    u32 umod(u32 a, u32 b) { return bin((u32)137, _u32, a, b); }
    u32 ult(u32 a, u32 b) { return bin((u32)176, _bool, a, b); }
    u32 land(u32 a, u32 b) { return bin((u32)167, _bool, a, b); }

    u32 load(u32 ty, u32 ptr)
        {
        u32 r = fresh();
        op3(_fn, (u32)61, ty, r, ptr);
        return r;
        }

    void store(u32 ptr, u32 v)
        {
        op2(_fn, (u32)62, ptr, v);
        }

    // An element of a block's runtime array (member 0, index i).
    u32 elem(u32 ptrTy, u32 var, u32 i)
        {
        u32 r = fresh();
        op(_fn, (u32)65, (u32)5);
        _fn.add(ptrTy);
        _fn.add(r);
        _fn.add(var);
        _fn.add(k((u32)0));
        _fn.add(i);
        return r;
        }

    // An element of a Workgroup array.
    u32 wgElem(u32 var, u32 i)
        {
        u32 r = fresh();
        op4(_fn, (u32)65, _pWgF, r, var, i);
        return r;
        }

    void placeLabel(u32 l)
        {
        op1(_fn, (u32)248, l);
        }

    void branch(u32 l)
        {
        op1(_fn, (u32)249, l);
        }

    // `if (cond) {`: the caller emits the body, then endIf(the merge).
    u32 ifThen(u32 cond)
        {
        u32 t = fresh();
        u32 m = fresh();
        op2(_fn, (u32)247, m, (u32)0);
        op3(_fn, (u32)250, cond, t, m);
        placeLabel(t);
        return m;
        }

    void endIf(u32 m)
        {
        branch(m);
        placeLabel(m);
        }

    // A workgroup barrier over workgroup memory.
    void barrier(void)
        {
        op3(_fn, (u32)224, k((u32)2), k((u32)2), k((u32)0x108));
        }

    // A function-scope variable (with an initialiser, or none when init is 0).
    u32 fnVar(u32 ptr, u32 init)
        {
        u32 r = fresh();
        if (init != (u32)0)
            op4(_vars, (u32)59, ptr, r, (u32)7, init);
        else
            op3(_vars, (u32)59, ptr, r, (u32)7);
        return r;
        }

    // A scalar of the header word, read from the block object or a constant.
    u32 scalar(u32 i)
        {
        if (_d._kind[i] == (u32)0)
            return k(_d._val[i]);
        return load(_u32, elem(_pSbU32, _args, k(_d._off[i] / (u32)4)));
        }

    // One step's loads, from k0 on, into the ra and rv variables.
    void loadTile(u32 k0)
        {
        u32 la = _d.la();
        for (u32 q = (u32)0; q < la; q = q + (u32)1)
            {
            store(_ra[q], _fltZero);
            u32 gk = iadd(k0, _ak);
            u32 m = ifThen(land(_aok[q], ult(gk, _K)));
            store(_ra[q], load(_flt, elem(_pSbF, _bufVar[(u32)_d._ia], iadd(_abase[q], imul(gk, _sc[5])))));
            endIf(m);
            }
        for (u32 q = (u32)0; q < la; q = q + (u32)1)
            {
            store(_rv[q], _fltZero);
            u32 gk = iadd(iadd(k0, _bk), k(_d.ks() * q));
            u32 m = ifThen(land(_bok, ult(gk, _K)));
            store(_rv[q], load(_flt, elem(_pSbF, _bufVar[(u32)_d._ib], iadd(_bbase, imul(gk, _sc[7])))));
            endIf(m);
            }
        }

    // Their stores into workgroup buffer buf (a value).
    void storeTile(u32 buf)
        {
        u32 bm = _d.bm();
        u32 ap = _d.ap();
        u32 abase = iadd(imul(buf, k(_d._bk * ap)), iadd(imul(_ak, k(ap)), _ar));
        u32 bbase = iadd(iadd(imul(buf, k(_d._bk * bm)), imul(_bk, k(bm))), _bc);
        for (u32 q = (u32)0; q < _d.la(); q = q + (u32)1)
            {
            store(wgElem(_As, iadd(abase, k(_d.rs() * q))), load(_flt, _ra[q]));
            store(wgElem(_Bs, iadd(bbase, k(_d.ks() * q * bm))), load(_flt, _rv[q]));
            }
        }

    // The kernel as a SPIR-V section: the block's header line (with this
    // module's spirv=<words>), a NUL, padding to a word, the words.
    static u8* module(ParMMDesc* d, ParLayout* l)
        {
        ParMMSpirv* m = new ParMMSpirv();
        ParWords* w = m.build(d, l);
        String* h = ParGemmGpu.header(d._src);
        h.appendFormat(" spirv=%u", w._n);
        u32 hl = h.byteLength();
        u32 at = (hl + (u32)4) & ~(u32)3;
        u8* out = new u8[at + w._n * (u32)4];
        for (u32 i = (u32)0; i < at; i = i + (u32)1)
            out[i] = i < hl ? h.byteAt(i) : (u8)0;
        u32* words = (u32*)(out + at);
        for (u32 i = (u32)0; i < w._n; i = i + (u32)1)
            words[i] = w._w[i];
        return out;
        }

    // The skinny kernel's row form as a SPIR-V section (as module): for B
    // contiguous along k, each of a workgroup's 256 invocations owns a column
    // and reads its row of B, A's rows shared through the cache; one loop for
    // one row, one for up to PAR_SKINNY_ROWS (a row past `rows` reads the
    // last real row and is not stored). A 16-bit B is bound as uint words and
    // widened from its half: bf16 by the 16-bit shift, f16 by UnpackHalf2x16
    // (exact), so no 16-bit storage capability is needed (the runtime rounds
    // every buffer up to whole words). Each element is the k-ordered chain
    // from +0.0: OpFMul and OpFAdd marked NoContraction, or Fma for a block
    // whose goal is speed. fits() refused offsets that reach 2^31.
    static u8* skinnyModule(ParMMDesc* d, ParLayout* l)
        {
        ParMMSpirv* m = new ParMMSpirv();
        ParWords* w = m.buildRows(d, l);
        String* h = ParGemmGpu.header(d._src);
        h.appendFormat(" spirv=%u", w._n);
        u32 hl = h.byteLength();
        u32 at = (hl + (u32)4) & ~(u32)3;
        u8* out = new u8[at + w._n * (u32)4];
        for (u32 i = (u32)0; i < at; i = i + (u32)1)
            out[i] = i < hl ? h.byteAt(i) : (u8)0;
        u32* words = (u32*)(out + at);
        for (u32 i = (u32)0; i < w._n; i = i + (u32)1)
            words[i] = w._w[i];
        return out;
        }

    // B's element at index i, as a float (its own type widened).
    u32 rowB(u32 bufB, u32 i, u32 v2)
        {
        if (_d._bt == (u32)0)
            return load(_flt, elem(_pSbF, bufB, i));
        u32 w = load(_u32, elem(_pSbU32, bufB, udiv(i, k((u32)2))));
        u32 h = bin((u32)199, _u32, bin((u32)194, _u32, w, imul(umod(i, k((u32)2)), k((u32)16))), k((u32)0xFFFF));
        if (_d._bt == (u32)1)
            {
            u32 r = fresh();
            op3(_fn, (u32)124, _flt, r, bin((u32)196, _u32, h, k((u32)16)));
            return r;
            }
        u32 u = fresh();
        op(_fn, (u32)12, (u32)5);
        _fn.add(v2);
        _fn.add(u);
        _fn.add(_glsl);
        _fn.add((u32)62);                       // UnpackHalf2x16
        _fn.add(h);
        u32 r = fresh();
        op4(_fn, (u32)81, _flt, r, u, (u32)0);
        return r;
        }

    // c + a * b in the block's order: rounded each, or one fused step.
    u32 rowMac(u32 c, u32 a, u32 b)
        {
        if (_d._fast)
            {
            u32 r = fresh();
            op(_fn, (u32)12, (u32)7);
            _fn.add(_flt);
            _fn.add(r);
            _fn.add(_glsl);
            _fn.add((u32)50);                   // Fma
            _fn.add(a);
            _fn.add(b);
            _fn.add(c);
            return r;
            }
        u32 p = bin((u32)133, _flt, a, b);
        op2(_deco, (u32)71, p, (u32)42);
        u32 sm = bin((u32)129, _flt, c, p);
        op2(_deco, (u32)71, sm, (u32)42);
        return sm;
        }

    // A loop over k from 0 while k < K, k in vk: emits the header and the
    // test, and leaves the body open; rowLoopEnd closes it.
    u32 rowLoopStart(u32 vk, u32* hdr, u32* cont, u32* merge)
        {
        u32 header = fresh();
        *hdr = header;
        u32 body = fresh();
        *cont = fresh();
        *merge = fresh();
        store(vk, k((u32)0));
        branch(header);
        placeLabel(header);
        u32 kv = load(_u32, vk);
        u32 go = ult(kv, _K);
        op3(_fn, (u32)246, *merge, *cont, (u32)0);
        op3(_fn, (u32)250, go, body, *merge);
        placeLabel(body);
        return kv;
        }

    void rowLoopEnd(u32 vk, u32 kv, u32 header, u32 cont, u32 merge)
        {
        branch(cont);
        placeLabel(cont);
        store(vk, iadd(kv, k((u32)1)));
        branch(header);
        placeLabel(merge);
        }

    // A loop over v from init while v < limit, stepping by step: emits the
    // header and the test and leaves the body open; genLoopEnd closes it.
    u32 genLoopStart(u32 v, u32 init, u32 limit, u32* hdr, u32* cont, u32* merge)
        {
        u32 header = fresh();
        *hdr = header;
        u32 body = fresh();
        *cont = fresh();
        *merge = fresh();
        store(v, init);
        branch(header);
        placeLabel(header);
        u32 cur = load(_u32, v);
        u32 go = ult(cur, limit);
        op3(_fn, (u32)246, *merge, *cont, (u32)0);
        op3(_fn, (u32)250, go, body, *merge);
        placeLabel(body);
        return cur;
        }

    void genLoopEnd(u32 v, u32 cur, u32 step, u32 header, u32 cont, u32 merge)
        {
        branch(cont);
        placeLabel(cont);
        store(v, iadd(cur, step));
        branch(header);
        placeLabel(merge);
        }

    // ParMatVecChunk's own Vulkan kernel (ParGemm.xc), the module after its
    // SPIR-V section's header: the generated ABI's 32-bit span form (the
    // object at binding 0, its arrays x, the weight and out at 1 to 3, the
    // span pushed, each invocation items [span0 + id * per, + per) below
    // span1). Each item is out's element (y, x) = (i / n, i % n): the
    // k-ordered chain from +0.0 of x's row times the weight's row, or in
    // skinnyW's speed order (lanes) lane l the chain over k = l, l + 64, ...
    // below K, each lane's sum added in lane order; each multiply and add
    // rounded (NoContraction). A 16-bit weight (wt 1 bf16, 2 f16) is read
    // as uint words and widened, as the skinny kernels. The offsets are the
    // object's 64-bit fields, read at their low words.
    static ParWords* matVecModule(u32 wt, bool lanes, u32 on, u32 ok, u32 oyx, u32 ojw, u32 oyc, u32 ojc)
        {
        ParMMSpirv* m = new ParMMSpirv();
        ParMMDesc* d = new ParMMDesc();
        d._bt = wt;
        d._esz = (u32)4;
        return m.buildMatVec(d, lanes, on, ok, oyx, ojw, oyc, ojc);
        }

    ParWords* buildMatVec(ParMMDesc* d, bool lanes, u32 on, u32 ok, u32 oyx, u32 ojw, u32 oyc, u32 ojc)
        {
        _d = d;
        u32 voidT = fresh();
        op1(_glob, (u32)19, voidT);
        u32 fnT = fresh();
        op2(_glob, (u32)33, fnT, voidT);
        _bool = fresh();
        op1(_glob, (u32)20, _bool);
        _u32 = fresh();
        op3(_glob, (u32)21, _u32, (u32)32, (u32)0);
        _flt = fresh();
        op2(_glob, (u32)22, _flt, (u32)32);
        u32 v3 = fresh();
        op3(_glob, (u32)23, v3, _u32, (u32)3);
        u32 v2 = fresh();
        op3(_glob, (u32)23, v2, _flt, (u32)2);
        _fltZero = fresh();
        op3(_glob, (u32)43, _flt, _fltZero, (u32)0);
        u32 rtU = fresh();
        op2(_glob, (u32)29, rtU, _u32);
        op3(_deco, (u32)71, rtU, (u32)6, (u32)4);
        u32 sU = fresh();
        op2(_glob, (u32)30, sU, rtU);
        op2(_deco, (u32)71, sU, (u32)2);
        op4(_deco, (u32)72, sU, (u32)0, (u32)35, (u32)0);
        u32 pSU = fresh();
        op3(_glob, (u32)32, pSU, (u32)12, sU);
        _pSbU32 = fresh();
        op3(_glob, (u32)32, _pSbU32, (u32)12, _u32);
        _args = fresh();
        op3(_glob, (u32)59, pSU, _args, (u32)12);
        op3(_deco, (u32)71, _args, (u32)34, (u32)0);
        op3(_deco, (u32)71, _args, (u32)33, (u32)0);
        op2(_deco, (u32)71, _args, (u32)24);
        u32 pcArr = fresh();
        op3(_glob, (u32)28, pcArr, _u32, k((u32)8));
        op3(_deco, (u32)71, pcArr, (u32)6, (u32)4);
        u32 sPc = fresh();
        op2(_glob, (u32)30, sPc, pcArr);
        op2(_deco, (u32)71, sPc, (u32)2);
        op4(_deco, (u32)72, sPc, (u32)0, (u32)35, (u32)0);
        u32 pPc = fresh();
        op3(_glob, (u32)32, pPc, (u32)9, sPc);
        _pPcU32 = fresh();
        op3(_glob, (u32)32, _pPcU32, (u32)9, _u32);
        _pc = fresh();
        op3(_glob, (u32)59, pPc, _pc, (u32)9);
        u32 rtF = fresh();
        op2(_glob, (u32)29, rtF, _flt);
        op3(_deco, (u32)71, rtF, (u32)6, (u32)4);
        u32 sF = fresh();
        op2(_glob, (u32)30, sF, rtF);
        op2(_deco, (u32)71, sF, (u32)2);
        op4(_deco, (u32)72, sF, (u32)0, (u32)35, (u32)0);
        u32 pSF = fresh();
        op3(_glob, (u32)32, pSF, (u32)12, sF);
        _pSbF = fresh();
        op3(_glob, (u32)32, _pSbF, (u32)12, _flt);
        u32 bufX = fresh();
        op3(_glob, (u32)59, pSF, bufX, (u32)12);
        op3(_deco, (u32)71, bufX, (u32)34, (u32)0);
        op3(_deco, (u32)71, bufX, (u32)33, (u32)1);
        u32 bufW = fresh();
        op3(_glob, (u32)59, d._bt != (u32)0 ? pSU : pSF, bufW, (u32)12);
        op3(_deco, (u32)71, bufW, (u32)34, (u32)0);
        op3(_deco, (u32)71, bufW, (u32)33, (u32)2);
        u32 bufC = fresh();
        op3(_glob, (u32)59, pSF, bufC, (u32)12);
        op3(_deco, (u32)71, bufC, (u32)34, (u32)0);
        op3(_deco, (u32)71, bufC, (u32)33, (u32)3);
        u32 pInV3 = fresh();
        op3(_glob, (u32)32, pInV3, (u32)1, v3);
        u32 gidV = fresh();
        op3(_glob, (u32)59, pInV3, gidV, (u32)1);
        op3(_deco, (u32)71, gidV, (u32)11, (u32)28);
        u32 pFnF = fresh();
        op3(_glob, (u32)32, pFnF, (u32)7, _flt);
        u32 pFnU32 = fresh();
        op3(_glob, (u32)32, pFnU32, (u32)7, _u32);

        u32 mainId = fresh();
        u32 entry = fresh();
        u32 vi = fnVar(pFnU32, (u32)0);
        u32 vk = fnVar(pFnU32, (u32)0);
        u32 vl = fnVar(pFnU32, (u32)0);
        u32 vs = fnVar(pFnF, _fltZero);
        u32 vg = fnVar(pFnF, _fltZero);
        u32 n = load(_u32, elem(_pSbU32, _args, k(on / (u32)4)));
        _K = load(_u32, elem(_pSbU32, _args, k(ok / (u32)4)));
        u32 yx = load(_u32, elem(_pSbU32, _args, k(oyx / (u32)4)));
        u32 jw = load(_u32, elem(_pSbU32, _args, k(ojw / (u32)4)));
        u32 yc = load(_u32, elem(_pSbU32, _args, k(oyc / (u32)4)));
        u32 jc = load(_u32, elem(_pSbU32, _args, k(ojc / (u32)4)));
        u32 gv = load(v3, gidV);
        u32 gid = fresh();
        op4(_fn, (u32)81, _u32, gid, gv, (u32)0);
        u32 slo = load(_u32, elem(_pPcU32, _pc, k((u32)0)));
        u32 shi = load(_u32, elem(_pPcU32, _pc, k((u32)2)));
        u32 per = load(_u32, elem(_pPcU32, _pc, k((u32)4)));
        u32 lo = iadd(slo, imul(gid, per));
        // An operand is emitted before the instruction that takes it.
        u32 lp = iadd(lo, per);
        u32 end = fresh();
        op(_fn, (u32)12, (u32)6);
        _fn.add(_u32);
        _fn.add(end);
        _fn.add(_glsl);
        _fn.add((u32)38);                       // UMin
        _fn.add(lp);
        _fn.add(shi);
        u32 hi1 = (u32)0;
        u32 ci1 = (u32)0;
        u32 mi1 = (u32)0;
        u32 i = genLoopStart(vi, lo, end, &hi1, &ci1, &mi1);
        u32 y = udiv(i, n);
        u32 x = umod(i, n);
        u32 ra = imul(y, yx);
        u32 rb = imul(x, jw);
        store(vs, _fltZero);
        if (lanes)
            {
            u32 hl = (u32)0;
            u32 cl = (u32)0;
            u32 ml = (u32)0;
            u32 l = genLoopStart(vl, k((u32)0), k((u32)64), &hl, &cl, &ml);
            store(vg, _fltZero);
            u32 hk = (u32)0;
            u32 ck = (u32)0;
            u32 mk = (u32)0;
            u32 kk = genLoopStart(vk, l, _K, &hk, &ck, &mk);
            store(vg, rowMac(load(_flt, vg), load(_flt, elem(_pSbF, bufX, iadd(ra, kk))), rowB(bufW, iadd(rb, kk), v2)));
            genLoopEnd(vk, kk, k((u32)64), hk, ck, mk);
            u32 sm = bin((u32)129, _flt, load(_flt, vs), load(_flt, vg));
            op2(_deco, (u32)71, sm, (u32)42);
            store(vs, sm);
            genLoopEnd(vl, l, k((u32)1), hl, cl, ml);
            }
        else
            {
            u32 hk = (u32)0;
            u32 ck = (u32)0;
            u32 mk = (u32)0;
            u32 kk = genLoopStart(vk, k((u32)0), _K, &hk, &ck, &mk);
            store(vs, rowMac(load(_flt, vs), load(_flt, elem(_pSbF, bufX, iadd(ra, kk))), rowB(bufW, iadd(rb, kk), v2)));
            genLoopEnd(vk, kk, k((u32)1), hk, ck, mk);
            }
        store(elem(_pSbF, bufC, iadd(imul(y, yc), imul(x, jc))), load(_flt, vs));
        genLoopEnd(vi, i, k((u32)1), hi1, ci1, mi1);
        op(_fn, (u32)253, (u32)0);
        op(_fn, (u32)56, (u32)0);

        ParWords* out = new ParWords();
        out.add((u32)0x07230203);
        out.add((u32)0x00010600);
        out.add((u32)0);
        out.add(_id);
        out.add((u32)0);
        op1(out, (u32)17, (u32)1);                  // Shader
        op(out, (u32)11, (u32)5);                   // GLSL.std.450
        out.add(_glsl);
        out.add((u32)0x4C534C47);
        out.add((u32)0x6474732E);
        out.add((u32)0x3035342E);
        out.add((u32)0);
        op2(out, (u32)14, (u32)0, (u32)1);          // Logical GLSL450
        op(out, (u32)15, (u32)10);                  // GLCompute main, its interface
        out.add((u32)5);
        out.add(mainId);
        out.add((u32)0x6E69616D);
        out.add((u32)0);
        out.add(gidV);
        out.add(_args);
        out.add(_pc);
        out.add(bufX);
        out.add(bufW);
        out.add(bufC);
        op(out, (u32)16, (u32)5);                   // LocalSize 256 1 1
        out.add(mainId);
        out.add((u32)17);
        out.add((u32)256);
        out.add((u32)1);
        out.add((u32)1);
        out.addAll(_deco);
        out.addAll(_glob);
        op4(out, (u32)54, voidT, mainId, (u32)0, fnT);
        op1(out, (u32)248, entry);
        out.addAll(_vars);
        out.addAll(_fn);
        return out;
        }

    ParWords* buildRows(ParMMDesc* d, ParLayout* l)
        {
        _d = d;
        u32 R = (u32)PAR_SKINNY_ROWS;
        u32 voidT = fresh();
        op1(_glob, (u32)19, voidT);
        u32 fnT = fresh();
        op2(_glob, (u32)33, fnT, voidT);
        _bool = fresh();
        op1(_glob, (u32)20, _bool);
        _u32 = fresh();
        op3(_glob, (u32)21, _u32, (u32)32, (u32)0);
        _flt = fresh();
        op2(_glob, (u32)22, _flt, (u32)32);
        u32 v3 = fresh();
        op3(_glob, (u32)23, v3, _u32, (u32)3);
        u32 v2 = fresh();
        op3(_glob, (u32)23, v2, _flt, (u32)2);
        _fltZero = fresh();
        op3(_glob, (u32)43, _flt, _fltZero, (u32)0);
        // The block object, and a 16-bit B: struct { uint w[]; }.
        u32 rtU = fresh();
        op2(_glob, (u32)29, rtU, _u32);
        op3(_deco, (u32)71, rtU, (u32)6, (u32)4);
        u32 sU = fresh();
        op2(_glob, (u32)30, sU, rtU);
        op2(_deco, (u32)71, sU, (u32)2);
        op4(_deco, (u32)72, sU, (u32)0, (u32)35, (u32)0);
        u32 pSU = fresh();
        op3(_glob, (u32)32, pSU, (u32)12, sU);
        _pSbU32 = fresh();
        op3(_glob, (u32)32, _pSbU32, (u32)12, _u32);
        _args = fresh();
        op3(_glob, (u32)59, pSU, _args, (u32)12);
        op3(_deco, (u32)71, _args, (u32)34, (u32)0);
        op3(_deco, (u32)71, _args, (u32)33, (u32)0);
        op2(_deco, (u32)71, _args, (u32)24);
        // The span: struct { uint w[8]; }, pushed.
        u32 pcArr = fresh();
        op3(_glob, (u32)28, pcArr, _u32, k((u32)8));
        op3(_deco, (u32)71, pcArr, (u32)6, (u32)4);
        u32 sPc = fresh();
        op2(_glob, (u32)30, sPc, pcArr);
        op2(_deco, (u32)71, sPc, (u32)2);
        op4(_deco, (u32)72, sPc, (u32)0, (u32)35, (u32)0);
        u32 pPc = fresh();
        op3(_glob, (u32)32, pPc, (u32)9, sPc);
        _pPcU32 = fresh();
        op3(_glob, (u32)32, _pPcU32, (u32)9, _u32);
        _pc = fresh();
        op3(_glob, (u32)59, pPc, _pc, (u32)9);
        // The f32 arrays: struct { float e[]; }.
        u32 rtF = fresh();
        op2(_glob, (u32)29, rtF, _flt);
        op3(_deco, (u32)71, rtF, (u32)6, (u32)4);
        u32 sF = fresh();
        op2(_glob, (u32)30, sF, rtF);
        op2(_deco, (u32)71, sF, (u32)2);
        op4(_deco, (u32)72, sF, (u32)0, (u32)35, (u32)0);
        u32 pSF = fresh();
        op3(_glob, (u32)32, pSF, (u32)12, sF);
        _pSbF = fresh();
        op3(_glob, (u32)32, _pSbF, (u32)12, _flt);
        ParWords* iface = new ParWords();
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            _bufVar[i] = (u32)0;
            if (i != (u32)d._ia && i != (u32)d._ib && i != (u32)d._ic)
                continue;
            _bufVar[i] = fresh();
            op3(_glob, (u32)59, i == (u32)d._ib && d._bt != (u32)0 ? pSU : pSF, _bufVar[i], (u32)12);
            op3(_deco, (u32)71, _bufVar[i], (u32)34, (u32)0);
            op3(_deco, (u32)71, _bufVar[i], (u32)33, i + (u32)1);
            iface.add(_bufVar[i]);
            }
        u32 pInU = fresh();
        op3(_glob, (u32)32, pInU, (u32)1, _u32);
        u32 pInV3 = fresh();
        op3(_glob, (u32)32, pInV3, (u32)1, v3);
        u32 lid = fresh();
        op3(_glob, (u32)59, pInU, lid, (u32)1);
        op3(_deco, (u32)71, lid, (u32)11, (u32)29);
        u32 wid = fresh();
        op3(_glob, (u32)59, pInV3, wid, (u32)1);
        op3(_deco, (u32)71, wid, (u32)11, (u32)26);
        u32 pFnF = fresh();
        op3(_glob, (u32)32, pFnF, (u32)7, _flt);
        u32 pFnU32 = fresh();
        op3(_glob, (u32)32, pFnU32, (u32)7, _u32);

        // The function.
        u32 mainId = fresh();
        u32 entry = fresh();
        u32 vc[8];
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            vc[y] = fnVar(pFnF, _fltZero);
        u32 vk = fnVar(pFnU32, (u32)0);
        for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
            _sc[i] = i == (u32)1 ? (u32)0 : scalar(i);
        _W = _sc[0];
        _K = _sc[2];
        u32 bufA = _bufVar[(u32)d._ia];
        u32 bufB = _bufVar[(u32)d._ib];
        u32 bufC = _bufVar[(u32)d._ic];
        u32 tid = load(_u32, lid);
        u32 wv = load(v3, wid);
        u32 gx = fresh();
        op4(_fn, (u32)81, _u32, gx, wv, (u32)0);
        u32 lo = load(_u32, elem(_pPcU32, _pc, k((u32)0)));
        u32 hi = load(_u32, elem(_pPcU32, _pc, k((u32)2)));
        u32 r0 = udiv(lo, _W);
        u32 rows = bin((u32)130, _u32, udiv(hi, _W), r0);
        u32 rl = bin((u32)130, _u32, rows, k((u32)1));
        u32 x = iadd(imul(gx, k((u32)256)), tid);
        u32 mIn = ifThen(ult(x, _W));
        u32 bb = iadd(_sc[6], imul(x, _sc[8]));
        // One row.
        u32 one = bin((u32)170, _bool, rows, k((u32)1));
        u32 m1 = ifThen(one);
        u32 a0 = iadd(_sc[3], imul(r0, _sc[4]));
        store(vc[0], _fltZero);
        u32 h1 = (u32)0;
        u32 c1 = (u32)0;
        u32 e1 = (u32)0;
        u32 kv1 = rowLoopStart(vk, &h1, &c1, &e1);
        u32 b1 = rowB(bufB, iadd(bb, kv1), v2);
        u32 a1 = load(_flt, elem(_pSbF, bufA, iadd(a0, imul(kv1, _sc[5]))));
        store(vc[0], rowMac(load(_flt, vc[0]), a1, b1));
        rowLoopEnd(vk, kv1, h1, c1, e1);
        u32 ci1 = iadd(iadd(_sc[9], imul(r0, _sc[10])), imul(x, _sc[11]));
        store(elem(_pSbF, bufC, ci1), load(_flt, vc[0]));
        endIf(m1);
        // Up to R rows.
        u32 m2 = ifThen(bin((u32)171, _bool, rows, k((u32)1)));
        u32 ay[8];
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            {
            u32 yy = fresh();
            op(_fn, (u32)12, (u32)6);
            _fn.add(_u32);
            _fn.add(yy);
            _fn.add(_glsl);
            _fn.add((u32)38);                   // UMin
            _fn.add(k(y));
            _fn.add(rl);
            ay[y] = iadd(_sc[3], imul(iadd(r0, yy), _sc[4]));
            store(vc[y], _fltZero);
            }
        u32 h2 = (u32)0;
        u32 c2 = (u32)0;
        u32 e2 = (u32)0;
        u32 kv2 = rowLoopStart(vk, &h2, &c2, &e2);
        u32 b2 = rowB(bufB, iadd(bb, kv2), v2);
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            {
            u32 a2 = load(_flt, elem(_pSbF, bufA, iadd(ay[y], imul(kv2, _sc[5]))));
            store(vc[y], rowMac(load(_flt, vc[y]), a2, b2));
            }
        rowLoopEnd(vk, kv2, h2, c2, e2);
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            {
            u32 my = ifThen(ult(k(y), rows));
            u32 ci = iadd(iadd(_sc[9], imul(iadd(r0, k(y)), _sc[10])), imul(x, _sc[11]));
            store(elem(_pSbF, bufC, ci), load(_flt, vc[y]));
            endIf(my);
            }
        endIf(m2);
        endIf(mIn);
        op(_fn, (u32)253, (u32)0);
        op(_fn, (u32)56, (u32)0);

        ParWords* out = new ParWords();
        out.add((u32)0x07230203);
        out.add((u32)0x00010600);
        out.add((u32)0);
        out.add(_id);
        out.add((u32)0);
        op1(out, (u32)17, (u32)1);                  // Shader
        op(out, (u32)11, (u32)5);                   // GLSL.std.450
        out.add(_glsl);
        out.add((u32)0x4C534C47);
        out.add((u32)0x6474732E);
        out.add((u32)0x3035342E);
        out.add((u32)0);
        op2(out, (u32)14, (u32)0, (u32)1);          // Logical GLSL450
        op(out, (u32)15, (u32)8 + iface._n);        // GLCompute main, its interface
        out.add((u32)5);
        out.add(mainId);
        out.add((u32)0x6E69616D);
        out.add((u32)0);
        out.add(lid);
        out.add(wid);
        out.add(_args);
        out.add(_pc);
        out.addAll(iface);
        op(out, (u32)16, (u32)5);                   // LocalSize 256 1 1
        out.add(mainId);
        out.add((u32)17);
        out.add((u32)256);
        out.add((u32)1);
        out.add((u32)1);
        out.addAll(_deco);
        out.addAll(_glob);
        op4(out, (u32)54, voidT, mainId, (u32)0, fnT);
        op1(out, (u32)248, entry);
        out.addAll(_vars);
        out.addAll(_fn);
        return out;
        }

    ParWords* build(ParMMDesc* d, ParLayout* l)
        {
        _d = d;
        u32 esz = d._esz;
        u32 t = d._t;
        u32 bm = d.bm();
        u32 ap = d.ap();
        u32 bk = d._bk;
        // Types.
        u32 voidT = fresh();
        op1(_glob, (u32)19, voidT);
        u32 fnT = fresh();
        op2(_glob, (u32)33, fnT, voidT);
        _bool = fresh();
        op1(_glob, (u32)20, _bool);
        _u32 = fresh();
        op3(_glob, (u32)21, _u32, (u32)32, (u32)0);
        _flt = fresh();
        op2(_glob, (u32)22, _flt, esz * (u32)8);
        u32 v3 = fresh();
        op3(_glob, (u32)23, v3, _u32, (u32)3);
        _fltZero = fresh();
        if (esz == (u32)8)
            op4(_glob, (u32)43, _flt, _fltZero, (u32)0, (u32)0);
        else
            op3(_glob, (u32)43, _flt, _fltZero, (u32)0);
        // The block object: struct { uint w[]; }, read only.
        u32 rtU = fresh();
        op2(_glob, (u32)29, rtU, _u32);
        op3(_deco, (u32)71, rtU, (u32)6, (u32)4);
        u32 sArgs = fresh();
        op2(_glob, (u32)30, sArgs, rtU);
        op2(_deco, (u32)71, sArgs, (u32)2);
        op4(_deco, (u32)72, sArgs, (u32)0, (u32)35, (u32)0);
        u32 pArgs = fresh();
        op3(_glob, (u32)32, pArgs, (u32)12, sArgs);
        _pSbU32 = fresh();
        op3(_glob, (u32)32, _pSbU32, (u32)12, _u32);
        _args = fresh();
        op3(_glob, (u32)59, pArgs, _args, (u32)12);
        op3(_deco, (u32)71, _args, (u32)34, (u32)0);
        op3(_deco, (u32)71, _args, (u32)33, (u32)0);
        op2(_deco, (u32)71, _args, (u32)24);
        // The span: struct { uint w[8]; }, pushed.
        u32 pcArr = fresh();
        op3(_glob, (u32)28, pcArr, _u32, k((u32)8));
        op3(_deco, (u32)71, pcArr, (u32)6, (u32)4);
        u32 sPc = fresh();
        op2(_glob, (u32)30, sPc, pcArr);
        op2(_deco, (u32)71, sPc, (u32)2);
        op4(_deco, (u32)72, sPc, (u32)0, (u32)35, (u32)0);
        u32 pPc = fresh();
        op3(_glob, (u32)32, pPc, (u32)9, sPc);
        _pPcU32 = fresh();
        op3(_glob, (u32)32, _pPcU32, (u32)9, _u32);
        _pc = fresh();
        op3(_glob, (u32)59, pPc, _pc, (u32)9);
        // The arrays: struct { T e[]; } each, bound at 1 + its place.
        u32 rtF = fresh();
        op2(_glob, (u32)29, rtF, _flt);
        op3(_deco, (u32)71, rtF, (u32)6, esz);
        u32 sF = fresh();
        op2(_glob, (u32)30, sF, rtF);
        op2(_deco, (u32)71, sF, (u32)2);
        op4(_deco, (u32)72, sF, (u32)0, (u32)35, (u32)0);
        u32 pSF = fresh();
        op3(_glob, (u32)32, pSF, (u32)12, sF);
        _pSbF = fresh();
        op3(_glob, (u32)32, _pSbF, (u32)12, _flt);
        ParWords* iface = new ParWords();
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            {
            _bufVar[i] = (u32)0;
            if (i != (u32)d._ia && i != (u32)d._ib && i != (u32)d._ic)
                continue;
            _bufVar[i] = fresh();
            op3(_glob, (u32)59, pSF, _bufVar[i], (u32)12);
            op3(_deco, (u32)71, _bufVar[i], (u32)34, (u32)0);
            op3(_deco, (u32)71, _bufVar[i], (u32)33, i + (u32)1);
            iface.add(_bufVar[i]);
            }
        // Workgroup tiles, two of each.
        u32 arrA = fresh();
        op3(_glob, (u32)28, arrA, _flt, k((u32)2 * bk * ap));
        u32 arrB = fresh();
        op3(_glob, (u32)28, arrB, _flt, k((u32)2 * bk * bm));
        u32 pA = fresh();
        op3(_glob, (u32)32, pA, (u32)4, arrA);
        u32 pB = fresh();
        op3(_glob, (u32)32, pB, (u32)4, arrB);
        _pWgF = fresh();
        op3(_glob, (u32)32, _pWgF, (u32)4, _flt);
        _As = fresh();
        op3(_glob, (u32)59, pA, _As, (u32)4);
        _Bs = fresh();
        op3(_glob, (u32)59, pB, _Bs, (u32)4);
        // Built-ins: the thread's index in its workgroup, and the workgroup's.
        u32 pInU = fresh();
        op3(_glob, (u32)32, pInU, (u32)1, _u32);
        u32 pInV3 = fresh();
        op3(_glob, (u32)32, pInV3, (u32)1, v3);
        u32 lid = fresh();
        op3(_glob, (u32)59, pInU, lid, (u32)1);
        op3(_deco, (u32)71, lid, (u32)11, (u32)29);
        u32 wid = fresh();
        op3(_glob, (u32)59, pInV3, wid, (u32)1);
        op3(_deco, (u32)71, wid, (u32)11, (u32)26);
        u32 pFnF = fresh();
        op3(_glob, (u32)32, pFnF, (u32)7, _flt);
        u32 pFnU32 = fresh();
        op3(_glob, (u32)32, pFnU32, (u32)7, _u32);
        u32 pFnBool = fresh();
        op3(_glob, (u32)32, pFnBool, (u32)7, _bool);

        // The function.
        u32 mainId = fresh();
        u32 entry = fresh();
        u32 tt = t * t;
        for (u32 n = (u32)0; n < tt; n = n + (u32)1)
            _c[n] = fnVar(pFnF, _fltZero);
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            {
            _ra[q] = fnVar(pFnF, _fltZero);
            _rv[q] = fnVar(pFnF, _fltZero);
            }
        u32 vk0 = fnVar(pFnU32, (u32)0);
        u32 vbuf = fnVar(pFnU32, (u32)0);
        u32 vmore = fnVar(pFnBool, (u32)0);
        for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
            _sc[i] = i == (u32)1 ? (u32)0 : scalar(i);
        _W = _sc[0];
        _K = _sc[2];
        u32 tid = load(_u32, lid);
        u32 wv = load(v3, wid);
        u32 gxId = fresh();
        op4(_fn, (u32)81, _u32, gxId, wv, (u32)0);
        u32 gyId = fresh();
        op4(_fn, (u32)81, _u32, gyId, wv, (u32)1);
        u32 lo = load(_u32, elem(_pPcU32, _pc, k((u32)0)));
        u32 hi = load(_u32, elem(_pPcU32, _pc, k((u32)2)));
        u32 r0 = udiv(lo, _W);
        u32 r1 = udiv(hi, _W);
        u32 tx = umod(tid, k((u32)16));
        u32 ty = udiv(tid, k((u32)16));
        u32 rb = iadd(r0, imul(gyId, k(bm)));
        u32 cb = imul(gxId, k(bm));
        _ak = umod(tid, k(bk));
        _ar = udiv(tid, k(bk));
        _bc = umod(tid, k(bm));
        _bk = udiv(tid, k(bm));
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            {
            u32 row = iadd(iadd(rb, _ar), k(d.rs() * q));
            _aok[q] = ult(row, r1);
            _abase[q] = iadd(_sc[3], imul(row, _sc[4]));
            }
        u32 col = iadd(cb, _bc);
        _bok = ult(col, _W);
        _bbase = iadd(_sc[6], imul(col, _sc[8]));
        store(vk0, k((u32)0));
        store(vbuf, k((u32)0));
        loadTile(k((u32)0));
        storeTile(k((u32)0));
        barrier();
        // The k steps: a do-while, its test in the continue block.
        u32 header = fresh();
        u32 body = fresh();
        u32 cont = fresh();
        u32 merge = fresh();
        branch(header);
        placeLabel(header);
        op3(_fn, (u32)246, merge, cont, (u32)0);
        branch(body);
        placeLabel(body);
        u32 k0 = load(_u32, vk0);
        u32 buf = load(_u32, vbuf);
        u32 nk = iadd(k0, k(bk));
        u32 more = ult(nk, _K);
        store(vmore, more);
        u32 m1 = ifThen(more);
        loadTile(nk);
        endIf(m1);
        u32 aBase = iadd(imul(buf, k(bk * ap)), imul(ty, k((u32)4)));
        u32 bBase = iadd(imul(buf, k(bk * bm)), imul(tx, k((u32)4)));
        u32 cv[64];
        for (u32 n = (u32)0; n < tt; n = n + (u32)1)
            cv[n] = load(_flt, _c[n]);
        for (u32 kk = (u32)0; kk < bk; kk = kk + (u32)1)
            {
            u32 av[8];
            u32 bv[8];
            for (u32 i = (u32)0; i < t; i = i + (u32)1)
                {
                u32 off = (i / (u32)4) * (u32)64 + (i % (u32)4);
                av[i] = load(_flt, wgElem(_As, iadd(aBase, k(kk * ap + off))));
                bv[i] = load(_flt, wgElem(_Bs, iadd(bBase, k(kk * bm + off))));
                }
            for (u32 i = (u32)0; i < t; i = i + (u32)1)
                for (u32 qj = (u32)0; qj < t; qj = qj + (u32)1)
                    {
                    u32 j = i % (u32)2 == (u32)0 ? qj : t - (u32)1 - qj;
                    u32 n = i * t + j;
                    if (d._fast)
                        {
                        u32 r = fresh();
                        op(_fn, (u32)12, (u32)7);
                        _fn.add(_flt);
                        _fn.add(r);
                        _fn.add(_glsl);
                        _fn.add((u32)50);       // Fma
                        _fn.add(av[i]);
                        _fn.add(bv[j]);
                        _fn.add(cv[n]);
                        cv[n] = r;
                        }
                    else
                        {
                        u32 p = bin((u32)133, _flt, av[i], bv[j]);
                        op2(_deco, (u32)71, p, (u32)42);
                        u32 sm = bin((u32)129, _flt, cv[n], p);
                        op2(_deco, (u32)71, sm, (u32)42);
                        cv[n] = sm;
                        }
                    }
            }
        for (u32 n = (u32)0; n < tt; n = n + (u32)1)
            store(_c[n], cv[n]);
        u32 m2 = ifThen(more);
        u32 nbuf = bin((u32)198, _u32, buf, k((u32)1));
        storeTile(nbuf);
        barrier();
        store(vk0, nk);
        store(vbuf, nbuf);
        endIf(m2);
        branch(cont);
        placeLabel(cont);
        op3(_fn, (u32)250, load(_bool, vmore), header, merge);
        placeLabel(merge);
        // C.
        for (u32 i = (u32)0; i < t; i = i + (u32)1)
            {
            u32 rowoff = (i / (u32)4) * (u32)64 + (i % (u32)4);
            u32 y = iadd(iadd(rb, imul(ty, k((u32)4))), k(rowoff));
            u32 yok = ult(y, r1);
            u32 rowIdx = iadd(_sc[9], imul(y, _sc[10]));
            for (u32 j = (u32)0; j < t; j = j + (u32)1)
                {
                u32 coloff = (j / (u32)4) * (u32)64 + (j % (u32)4);
                u32 x = iadd(iadd(cb, imul(tx, k((u32)4))), k(coloff));
                u32 mc = ifThen(land(yok, ult(x, _W)));
                store(elem(_pSbF, _bufVar[(u32)d._ic], iadd(rowIdx, imul(x, _sc[11]))), load(_flt, _c[i * t + j]));
                endIf(mc);
                }
            }
        op(_fn, (u32)253, (u32)0);
        op(_fn, (u32)56, (u32)0);

        // The module, in its required order.
        ParWords* out = new ParWords();
        out.add((u32)0x07230203);
        out.add((u32)0x00010600);
        out.add((u32)0);
        out.add(_id);
        out.add((u32)0);
        op1(out, (u32)17, (u32)1);                  // Shader
        if (esz == (u32)8)
            op1(out, (u32)17, (u32)10);             // Float64
        op(out, (u32)11, (u32)5);                   // GLSL.std.450
        out.add(_glsl);
        out.add((u32)0x4C534C47);
        out.add((u32)0x6474732E);
        out.add((u32)0x3035342E);
        out.add((u32)0);
        op2(out, (u32)14, (u32)0, (u32)1);          // Logical GLSL450
        op(out, (u32)15, (u32)10 + iface._n);       // GLCompute main, its interface
        out.add((u32)5);
        out.add(mainId);
        out.add((u32)0x6E69616D);
        out.add((u32)0);
        out.add(lid);
        out.add(wid);
        out.add(_args);
        out.add(_pc);
        out.add(_As);
        out.add(_Bs);
        out.addAll(iface);
        op(out, (u32)16, (u32)5);                   // LocalSize 256 1 1
        out.add(mainId);
        out.add((u32)17);
        out.add((u32)256);
        out.add((u32)1);
        out.add((u32)1);
        out.addAll(_deco);
        out.addAll(_glob);
        op4(out, (u32)54, voidT, mainId, (u32)0, fnT);
        op1(out, (u32)248, entry);
        out.addAll(_vars);
        out.addAll(_fn);
        return out;
        }
    }

class ParGemmGpu
    {
    static Array* _descs;   // of ParMMDesc
    static i32 _off;    // XC_PAR_MATMUL: 0 unread, 1 on, 2 off

    // The description in a section's header, or nil.
    static ParMMDesc* descOf(u8* src)
        {
        if (src == (u8*)0)
            return (ParMMDesc*)0;
        if (_off == (i32)0)
            {
            String* e = Platform.env(String.withCString("XC_PAR_MATMUL"));
            _off = e.equals(String.withCString("0")) ? (i32)2 : (i32)1;
            }
        if (_off == (i32)2)
            return (ParMMDesc*)0;
        if (_descs == (Array*)0)
            _descs = new Array();
        for (u32 i = (u32)0; i < _descs.count(); i = i + (u32)1)
            if (((ParMMDesc*)_descs.get(i))._src == src)
                return (ParMMDesc*)_descs.get(i);
        u32 at = (u32)0;
        bool found = false;
        bool guard = false;
        u32 mm = (u32)0;
        while (src[at] != (u8)0 && src[at] != (u8)10)
            {
            if (src[at] == (u8)' ' && src[at + (u32)1] == (u8)'m' && src[at + (u32)2] == (u8)'m' && src[at + (u32)3] == (u8)'=')
                {
                found = true;
                mm = at + (u32)4;
                }
            // A block whose run must check its arrays first (guard=) keeps its kernel.
            if (src[at] == (u8)' ' && src[at + (u32)1] == (u8)'g' && src[at + (u32)2] == (u8)'u' && src[at + (u32)3] == (u8)'a'
                && src[at + (u32)4] == (u8)'r' && src[at + (u32)5] == (u8)'d' && src[at + (u32)6] == (u8)'=')
                guard = true;
            at = at + (u32)1;
            }
        ParMMDesc* d = (ParMMDesc*)0;
        if (found && !guard)
            d = parse(src, mm);
        if (d != (ParMMDesc*)0)
            _descs.add((Object*)d);
        return d;
        }

    // `<esz>,<A>,<B>,<C>,` then the twelve scalars.
    static ParMMDesc* parse(u8* src, u32 at)
        {
        ParMMDesc* d = new ParMMDesc();
        d._src = src;
        d._fast = ParDevice.isFast(src);
        u32 nums[4];
        for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
            {
            nums[i] = (u32)ParDevice.num(src, &at);
            if (src[at] != (u8)',')
                return (ParMMDesc*)0;
            at = at + (u32)1;
            }
        d._esz = nums[0];
        d._fa = nums[1];
        d._fb = nums[2];
        d._fc = nums[3];
        if (d._esz != (u32)4 && d._esz != (u32)8)
            return (ParMMDesc*)0;
        for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
            {
            if (src[at] == (u8)'-')
                {
                d._kind[i] = (u32)2;
                at = at + (u32)1;
                }
            else if (src[at] == (u8)'@')
                {
                at = at + (u32)1;
                d._kind[i] = (u32)1;
                d._off[i] = (u32)ParDevice.num(src, &at);
                if (src[at] != (u8)'.')
                    return (ParMMDesc*)0;
                at = at + (u32)1;
                d._w[i] = (u32)ParDevice.num(src, &at);
                if (d._w[i] != (u32)4 && d._w[i] != (u32)8)
                    return (ParMMDesc*)0;
                }
            else if (src[at] >= (u8)'0' && src[at] <= (u8)'9')
                {
                i64 v = ParDevice.num(src, &at);
                if (v >= (i64)2147483647)
                    return (ParMMDesc*)0;
                d._kind[i] = (u32)0;
                d._val[i] = (u32)v;
                }
            else
                return (ParMMDesc*)0;
            // Only the height may be absent.
            if (d._kind[i] == (u32)2 && i != (u32)1)
                return (ParMMDesc*)0;
            if (i < (u32)11)
                {
                if (src[at] != (u8)',')
                    return (ParMMDesc*)0;
                at = at + (u32)1;
                }
            }
        // Words after the scalars, each after a comma: `bt=bf16` or `bt=f16`,
        // B's elements are that type (A's f32); `lanes`, the element is
        // skinnyW's speed order (64 lanes along k, then the lanes in order),
        // which only the skinny kernels' lanes forms compute. An unknown word
        // makes no description: a newer header is never half read.
        while (src[at] == (u8)',')
            {
            at = at + (u32)1;
            if (src[at] == (u8)'b' && src[at + (u32)1] == (u8)'t' && src[at + (u32)2] == (u8)'=')
                {
                at = at + (u32)3;
                if (src[at] == (u8)'b' && src[at + (u32)1] == (u8)'f' && src[at + (u32)2] == (u8)'1' && src[at + (u32)3] == (u8)'6')
                    {
                    d._bt = (u32)1;
                    at = at + (u32)4;
                    }
                else if (src[at] == (u8)'f' && src[at + (u32)1] == (u8)'1' && src[at + (u32)2] == (u8)'6')
                    {
                    d._bt = (u32)2;
                    at = at + (u32)3;
                    }
                else
                    return (ParMMDesc*)0;
                if (d._esz != (u32)4)
                    return (ParMMDesc*)0;
                }
            else if (src[at] == (u8)'l' && src[at + (u32)1] == (u8)'a' && src[at + (u32)2] == (u8)'n' && src[at + (u32)3] == (u8)'e'
                     && src[at + (u32)4] == (u8)'s')
                {
                d._lanes = true;
                at = at + (u32)5;
                }
            else
                return (ParMMDesc*)0;
            }
        if (src[at] != (u8)0 && src[at] != (u8)' ' && src[at] != (u8)10)
            return (ParMMDesc*)0;
        return d;
        }

    // The buffer in l whose pointer is the object's field at off, or -1.
    static i32 bufAt(ParLayout* l, u32 off)
        {
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            if (l.bufOff[i] == (i64)off)
                return (i32)i;
        return (i32)-1;
        }

    // Whether the run [lo, hi) of the block, as l laid it out, fits the tiled
    // kernel with t x t elements a thread and bk columns a step (the
    // section's first call chooses them); d then holds the buffers' places
    // and the dispatch.
    static bool fits(ParMMDesc* d, ParLayout* l, u8* obj, i64 lo, i64 hi, u32 t, u32 bk)
        {
        if (d == (ParMMDesc*)0 || l.nglob != (u32)0 || l.nred != (u32)0 || l.narr != (u32)0 || l.devred != (i64)0
            || l.pairs != (i64)0 || l.nbuf > (u32)15)
            return false;
        if (d._t == (u32)0)
            {
            d._t = t;
            d._bk = bk;
            }
        d._ia = ParGemmGpu.bufAt(l, d._fa);
        d._ib = ParGemmGpu.bufAt(l, d._fb);
        d._ic = ParGemmGpu.bufAt(l, d._fc);
        if (d._ia < (i32)0 || d._ib < (i32)0 || d._ic < (i32)0)
            return false;
        i64 v[12];
        for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
            {
            v[i] = i == (u32)1 && d._kind[i] == (u32)2 ? (i64)0 : d.value(obj, i);
            if (v[i] < (i64)0)
                return false;
            }
        i64 w = v[0];
        i64 kk = v[2];
        if (w <= (i64)0 || lo < (i64)0 || hi <= lo || lo % w != (i64)0 || hi % w != (i64)0)
            return false;
        i64 r0 = lo / w;
        i64 r1 = hi / w;
        if (hi >= (i64)2147483647 || (d._kind[1] != (u32)2 && r1 > v[1]))
            return false;
        i64 esz = (i64)d._esz;
        // The last element each array is read or written at, against its length.
        i64 lastA = v[3] + (r1 - (i64)1) * v[4] + (kk > (i64)0 ? (kk - (i64)1) * v[5] : (i64)0);
        i64 lastB = v[6] + (kk > (i64)0 ? (kk - (i64)1) * v[7] : (i64)0) + (w - (i64)1) * v[8];
        i64 lastC = v[9] + (r1 - (i64)1) * v[10] + (w - (i64)1) * v[11];
        // A kernel's own indices stay in 32 bits, also for the rows, columns
        // and k its tiles run past the end (they read and write nothing there).
        i64 bm = (i64)d.bm();
        i64 padR = r1 + bm;
        i64 padW = w + bm;
        i64 padK = kk + (i64)d._bk;
        i64 lim = (i64)2147483647;
        if (v[3] + padR * v[4] + padK * v[5] >= lim || v[6] + padK * v[7] + padW * v[8] >= lim
            || v[9] + padR * v[10] + padW * v[11] >= lim || padK >= lim)
            return false;
        if (kk > (i64)0 && ((lastA + (i64)1) * esz > l.bufLen[d._ia] || (lastB + (i64)1) * (i64)d.bsz() > l.bufLen[d._ib]))
            return false;
        if ((lastC + (i64)1) * esz > l.bufLen[d._ic])
            return false;
        d._gx = (u32)((w + bm - (i64)1) / bm);
        d._gy = (u32)((r1 - r0 + bm - (i64)1) / bm);
        // A product of few rows runs skinny where the kind has the kernel
        // (kernel decides): a workgroup of 256 output columns.
        d._sk = r1 - r0 <= (i64)PAR_SKINNY_ROWS;
        d._skUsed = false;
        d._sk8 = false;
        // B contiguous along k (decode's weight, [n, k] row-major): the
        // kernel's row form, a thread a column, so 256 columns a workgroup.
        d._skRow = v[7] == (i64)1;
        i64 cols = d._skRow ? (i64)256 : (i64)PAR_SKINNY_COLS;
        // The lanes order: 64 lanes a column, 4 columns a workgroup; only
        // for a skinny product whose B is contiguous along k.
        if (d._lanes)
            {
            if (!d._sk || !d._skRow)
                return false;
            cols = (i64)4;
            }
        d._sgx = (u32)((w + cols - (i64)1) / cols);
        // The k order, B contiguous along k: Metal's skinny kernel takes 8
        // columns a workgroup (mslSkinnyRows).
        d._sgx1 = d._sk && d._skRow && !d._fast && !d._lanes ? (u32)((w + (i64)7) / (i64)8) : (u32)0;
        return d._gx <= (u32)65535 && d._gy <= (u32)65535;
        }

    // The header line of src, up to its newline, without ` fast` and
    // ` spirv=<n>`: an mm kernel names its maths itself (fma where the
    // block's goal is speed), so every runtime builds it with precise maths.
    static String* header(u8* src)
        {
        String* h = new String();
        u32 at = (u32)0;
        while (src[at] != (u8)0 && src[at] != (u8)10)
            {
            if (src[at] == (u8)' ' && src[at + (u32)1] == (u8)'s' && src[at + (u32)2] == (u8)'p' && src[at + (u32)3] == (u8)'i'
                && src[at + (u32)4] == (u8)'r' && src[at + (u32)5] == (u8)'v' && src[at + (u32)6] == (u8)'=')
                {
                at = at + (u32)7;
                while (src[at] >= (u8)'0' && src[at] <= (u8)'9')
                    at = at + (u32)1;
                continue;
                }
            if (src[at] == (u8)' ' && src[at + (u32)1] == (u8)'f' && src[at + (u32)2] == (u8)'a' && src[at + (u32)3] == (u8)'s'
                && src[at + (u32)4] == (u8)'t' && (src[at + (u32)5] == (u8)0 || src[at + (u32)5] == (u8)10 || src[at + (u32)5] == (u8)' '))
                {
                at = at + (u32)5;
                continue;
                }
            h.appendByte(src[at]);
            at = at + (u32)1;
            }
        return h;
        }

    // The tiled kernel of `kind` ("msl", "ptx", "wgsl", "spirv") for the
    // section d was read from, made once (after fits), or 0 when there is
    // none: f64 has no Metal or WebGPU form. l gives the bindings.
    static u8* kernel(ParMMDesc* d, u8* kind, ParLayout* l)
        {
        // The lanes order: only its own kernel computes it (fits kept it to
        // a skinny product with B contiguous along k).
        if (d._lanes)
            {
            bool wg = kind[0] == (u8)'w';
            if (d._esz != (u32)4 || (kind[0] != (u8)'m' && kind[0] != (u8)'p' && !wg))
                return (u8*)0;
            // WebGPU's loader numbers its workgroups in rows of 65535.
            if (d._sgx > (wg ? (u32)65535 * (u32)65535 : (u32)65535))
                return (u8*)0;
            if (!d._lnTried)
                {
                d._lnTried = true;
                d._lnKernel = (kind[0] == (u8)'m' ? ParGemmGpu.mslLanes(d, l)
                               : wg ? ParGemmGpu.wgslLanes(d, l) : ParGemmGpu.ptxLanes(d, l)).copyCString();
                if (ParDevice.tracing())
                    Log.info("par: the lanes matrix kernel (%s):\n%s", kind, d._lnKernel);
                }
            d._skUsed = true;
            d._gx = d._sgx;
            d._gy = (u32)1;
            return d._lnKernel;
            }
        // The skinny kernel where this kind has one: it replaces the tiles'
        // grid with its own.
        if (d._sk && kind[0] == (u8)'m' && d._esz == (u32)4)
            {
            if (!d._skTried)
                {
                d._skTried = true;
                d._skKernel = ParGemmGpu.mslSkinny(d, l).copyCString();
                if (ParDevice.tracing())
                    Log.info("par: the skinny matrix kernel (%s):\n%s", kind, d._skKernel);
                }
            u32 gx = d._sgx1 != (u32)0 ? d._sgx1 : d._sgx;
            if (d._skKernel != (u8*)0 && gx <= (u32)65535)
                {
                d._skUsed = true;
                d._sk8 = d._sgx1 != (u32)0;
                d._gx = gx;
                d._gy = (u32)1;
                return d._skKernel;
                }
            }
        // CUDA's skinny kernel: the row form only (B contiguous along k).
        if (d._sk && d._skRow && kind[0] == (u8)'p' && d._esz == (u32)4)
            {
            if (!d._skPtxTried)
                {
                d._skPtxTried = true;
                d._skPtx = ParGemmGpu.ptxSkinnyRows(d, l).copyCString();
                if (ParDevice.tracing())
                    Log.info("par: the skinny matrix kernel (%s):\n%s", kind, d._skPtx);
                }
            if (d._skPtx != (u8*)0 && d._sgx <= (u32)65535)
                {
                d._skUsed = true;
                d._gx = d._sgx;
                d._gy = (u32)1;
                return d._skPtx;
                }
            }
        // Vulkan's: the row form only, as CUDA's.
        if (d._sk && d._skRow && kind[0] == (u8)'s' && d._esz == (u32)4)
            {
            if (!d._skSpvTried)
                {
                d._skSpvTried = true;
                d._skSpv = ParMMSpirv.skinnyModule(d, l);
                }
            if (d._skSpv != (u8*)0 && d._sgx <= (u32)65535)
                {
                d._skUsed = true;
                d._gx = d._sgx;
                d._gy = (u32)1;
                return d._skSpv;
                }
            }
        // WebGPU's: the row form only (as Vulkan's), B f32 or widened from
        // bf16 or f16 in the kernel (#1363).
        if (d._sk && d._skRow && kind[0] == (u8)'w' && d._esz == (u32)4)
            {
            if (!d._skWgslTried)
                {
                d._skWgslTried = true;
                d._skWgsl = ParGemmGpu.wgslSkinnyRows(d, l).copyCString();
                if (ParDevice.tracing())
                    Log.info("par: the skinny matrix kernel (%s):\n%s", kind, d._skWgsl);
                }
            if (d._skWgsl != (u8*)0 && d._sgx <= (u32)65535 * (u32)65535)
                {
                d._skUsed = true;
                d._gx = d._sgx;
                d._gy = (u32)1;
                return d._skWgsl;
                }
            }
        // Only the skinny kernel widens B: the tiles refuse another B type,
        // and a block in the lanes order.
        if (!d.plainB() || !d.plainOrder())
            return (u8*)0;
        if (d._tried)
            return d._kernel;
        d._tried = true;
        if (kind[0] == (u8)'m' && d._esz == (u32)4)
            d._kernel = ParGemmGpu.msl(d, l).copyCString();
        else if (kind[0] == (u8)'p')
            d._kernel = ParGemmGpu.ptx(d, l).copyCString();
        else if (kind[0] == (u8)'w' && d._esz == (u32)4)
            d._kernel = ParGemmGpu.wgsl(d, l).copyCString();
        else if (kind[0] == (u8)'s')
            d._kernel = ParMMSpirv.module(d, l);
        if (ParDevice.tracing() && d._kernel != (u8*)0 && kind[0] != (u8)'s')
            Log.info("par: the matrix kernel (%s):\n%s", kind, d._kernel);
        return d._kernel;
        }

    // XC_PAR_REPORT: the block ran as tiles.
    static void report(ParChunk* proto, ParMMDesc* d)
        {
        if (d._skUsed)
            {
            if (ParDevice.reporting())
                Log.info("par: %s: a matrix product of few rows, run skinny (%u workgroups of %u columns%s)",
                         ParDevice.shown(proto.parName()), d._gx, d._lanes ? (u32)4 : d._sk8 ? (u32)8 : d._skRow ? (u32)256 : (u32)PAR_SKINNY_COLS,
                         d._lanes ? ", in 64 lanes" : d._skRow ? ", by rows of B" : "");
            return;
            }
        if (ParDevice.reporting())
            Log.info("par: %s: a matrix product, run as tiles of %u x %u (%u x %u workgroups)%s", ParDevice.shown(proto.parName()),
                     d.bm(), d.bm(), d._gx, d._gy, d._fast ? ", fused multiply-adds" : "");
        }

    // Whether the header line holds word (with its leading space) whole.
    static bool hasWord(u8* src, u8* word)
        {
        u32 n = (u32)0;
        while (word[n] != (u8)0)
            n = n + (u32)1;
        for (u32 at = (u32)0; src[at] != (u8)0 && src[at] != (u8)10; at = at + (u32)1)
            {
            u32 k = (u32)0;
            while (k < n && src[at + k] == word[k])
                k = k + (u32)1;
            if (k == n && (src[at + n] == (u8)' ' || src[at + n] == (u8)10 || src[at + n] == (u8)0))
                return true;
            }
        return false;
        }

    // The offset of a thread's i'th row (or column) from its first: runs of
    // four, 64 apart.
    static u32 lane(u32 i)
        {
        return (i / (u32)4) * (u32)64 + (i % (u32)4);
        }

    // ---- MSL -------------------------------------------------------------

    // A scalar as an MSL expression.
    static String* mslScalar(ParMMDesc* d, u32 i)
        {
        if (d._kind[i] == (u32)0)
            return String.withFormat("%uu", d._val[i]);
        if (d._w[i] == (u32)8)
            return String.withFormat("uint(*(constant ulong*)(args + %u))", d._off[i]);
        return String.withFormat("(*(constant uint*)(args + %u))", d._off[i]);
        }

    static void mslLoad(String* s, ParMMDesc* d, u8* k0, u8* ind)
        {
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            s.appendFormat("%s{ uint gk = %s + ak; ra%u = 0.0f; if (aok%u && gk < K) ra%u = A[abase%u + gk * kA]; }\n",
                           ind, k0, q, q, q, q);
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            s.appendFormat("%s{ uint gk = %s + bk + %uu; rv%u = 0.0f; if (bok && gk < K) rv%u = B[bbase + gk * kB]; }\n",
                           ind, k0, d.ks() * q, q, q);
        }

    static void mslStore(String* s, ParMMDesc* d, u8* buf, u8* ind)
        {
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            s.appendFormat("%sAs[%s * %uu + ak * %uu + ar + %uu] = ra%u;\n", ind, buf, d._bk * d.ap(), d.ap(), d.rs() * q, q);
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            s.appendFormat("%sBs[%s * %uu + (bk + %uu) * %uu + bc] = rv%u;\n", ind, buf, d._bk * d.bm(), d.ks() * q, d.bm(), q);
        }

    static String* msl(ParMMDesc* d, ParLayout* l)
        {
        u32 t = d._t;
        u32 bm = d.bm();
        u32 ap = d.ap();
        String* s = header(d._src);
        s.appendCString("\n#include <metal_stdlib>\nusing namespace metal;\n");
        s.appendCString("kernel void par_kernel(constant uchar* args [[buffer(0)]], constant long* span [[buffer(1)]]");
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            s.appendFormat(", device float* b%u [[buffer(%u)]]", i, i + (u32)2);
        s.appendCString(", uint tid [[thread_index_in_threadgroup]], uint2 grp [[threadgroup_position_in_grid]])\n{\n");
        s.appendFormat("    threadgroup float As[%u];\n    threadgroup float Bs[%u];\n", (u32)2 * d._bk * ap, (u32)2 * d._bk * bm);
        u8* names[12];
        names[0] = "W"; names[1] = "H"; names[2] = "K"; names[3] = "oA"; names[4] = "yA"; names[5] = "kA";
        names[6] = "oB"; names[7] = "kB"; names[8] = "xB"; names[9] = "oC"; names[10] = "yC"; names[11] = "xC";
        for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
            if (i != (u32)1)
                s.appendFormat("    const uint %s = %@;\n", names[i], mslScalar(d, i));
        s.appendFormat("    device const float* A = b%d;\n    device const float* B = b%d;\n    device float* C = b%d;\n",
                       d._ia, d._ib, d._ic);
        s.appendCString("    const uint r0 = uint(span[0] / long(W));\n    const uint r1 = uint(span[1] / long(W));\n"
                        "    const uint tx = tid % 16u, ty = tid / 16u;\n");
        s.appendFormat("    const uint rb = r0 + grp.y * %uu, cb = grp.x * %uu;\n", bm, bm);
        s.appendFormat("    const uint ak = tid %% %uu, ar = tid / %uu;\n    const uint bc = tid %% %uu, bk = tid / %uu;\n",
                       d._bk, d._bk, bm, bm);
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            s.appendFormat("    const bool aok%u = rb + ar + %uu < r1;\n    const uint abase%u = oA + (rb + ar + %uu) * yA;\n"
                           "    float ra%u, rv%u;\n", q, d.rs() * q, q, d.rs() * q, q, q);
        s.appendCString("    const bool bok = cb + bc < W;\n    const uint bbase = oB + (cb + bc) * xB;\n");
        ParGemmGpu.mslLoad(s, d, "0u", "    ");
        ParGemmGpu.mslStore(s, d, "0u", "    ");
        s.appendCString("    threadgroup_barrier(mem_flags::mem_threadgroup);\n");
        for (u32 n = (u32)0; n < t * t; n = n + (u32)1)
            s.appendFormat("    float c%u = 0.0f;\n", n);
        s.appendFormat("    uint k0 = 0, buf = 0;\n    while (true) {\n        uint nk = k0 + %uu;\n        bool more = nk < K;\n"
                       "        if (more) {\n", d._bk);
        ParGemmGpu.mslLoad(s, d, "nk", "            ");
        s.appendFormat("        }\n        threadgroup const float4* A4 = (threadgroup const float4*)(As + buf * %uu);\n"
                       "        threadgroup const float4* B4 = (threadgroup const float4*)(Bs + buf * %uu);\n",
                       d._bk * ap, d._bk * bm);
        u8* lanes = "xyzw";
        for (u32 kk = (u32)0; kk < d._bk; kk = kk + (u32)1)
            {
            s.appendCString("        {\n");
            for (u32 h = (u32)0; h < t / (u32)4; h = h + (u32)1)
                s.appendFormat("        float4 a%u = A4[%uu + ty];\n        float4 b%u = B4[%uu + tx];\n",
                               h, kk * ap / (u32)4 + (u32)16 * h, h, kk * bm / (u32)4 + (u32)16 * h);
            for (u32 i = (u32)0; i < t; i = i + (u32)1)
                for (u32 qj = (u32)0; qj < t; qj = qj + (u32)1)
                    {
                    u32 j = i % (u32)2 == (u32)0 ? qj : t - (u32)1 - qj;
                    u32 c = i * t + j;
                    if (d._fast)
                        s.appendFormat("        c%u = fma(a%u.%c, b%u.%c, c%u);\n", c, i / (u32)4, lanes[i % (u32)4],
                                       j / (u32)4, lanes[j % (u32)4], c);
                    else
                        s.appendFormat("        { float p = a%u.%c * b%u.%c; c%u = c%u + p; }\n", i / (u32)4,
                                       lanes[i % (u32)4], j / (u32)4, lanes[j % (u32)4], c, c);
                    }
            s.appendCString("        }\n");
            }
        s.appendCString("        if (!more) break;\n        buf ^= 1u;\n");
        ParGemmGpu.mslStore(s, d, "buf", "        ");
        s.appendCString("        threadgroup_barrier(mem_flags::mem_threadgroup);\n        k0 = nk;\n    }\n");
        for (u32 i = (u32)0; i < t; i = i + (u32)1)
            {
            s.appendFormat("    {\n    uint y = rb + ty * 4u + %uu;\n    if (y < r1) {\n", ParGemmGpu.lane(i));
            for (u32 j = (u32)0; j < t; j = j + (u32)1)
                s.appendFormat("        { uint x = cb + tx * 4u + %uu; if (x < W) C[oC + y * yC + x * xC] = c%u; }\n",
                               ParGemmGpu.lane(j), i * t + j);
            s.appendCString("    }\n    }\n");
            }
        s.appendCString("}\n");
        return s;
        }

    // The skinny kernel (#927), MSL: a product of at most PAR_SKINNY_ROWS rows.
    // A workgroup of 256 threads computes 256 output columns, a thread one
    // column for every row in registers. Each step the group stages 16 of
    // k's rows of B for its columns, and the rows' 16 elements of A, in
    // workgroup memory, each thread loading 16 elements of B (from whichever
    // of B's strides is 1, so the loads coalesce): many loads in flight, which
    // the tiles' 4 x 4 blocks do not have at so few rows. Each element is
    // the chain in k order from +0.0, as the tiles' (a multiply and an add
    // each rounded, or one fused multiply-add a step for a block whose goal
    // is speed); past K the staged elements are +0.0, which leaves a sum as
    // it is.
    static String* mslSkinny(ParMMDesc* d, ParLayout* l)
        {
        u32 R = (u32)PAR_SKINNY_ROWS;
        u32 CB = (u32)PAR_SKINNY_COLS;
        u32 KT = (u32)PAR_SKINNY_KT;
        String* s = header(d._src);
        s.appendCString("\n#include <metal_stdlib>\nusing namespace metal;\n");
        s.appendCString("kernel void par_kernel(constant uchar* args [[buffer(0)]], constant long* span [[buffer(1)]]");
        // B's binding at its own type (,bt=): bf16 as ushort, widened by the
        // 16-bit shift; f16 as half, converted exactly.
        u8* btype = d._bt == (u32)1 ? "ushort" : d._bt == (u32)2 ? "half" : "float";
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            s.appendFormat(", device %s* b%u [[buffer(%u)]]", (i32)i == d._ib ? btype : "float", i, i + (u32)2);
        s.appendCString(", uint tid [[thread_index_in_threadgroup]], uint2 grp [[threadgroup_position_in_grid]])\n{\n");
        s.appendFormat("    threadgroup float Bs[%u];\n    threadgroup float As[%u];\n", KT * CB, R * KT);
        if (!d._fast)
            s.appendFormat("    threadgroup float Ps[%u];\n", R * (u32)8 * (u32)65);
        u8* names[12];
        names[0] = "W"; names[1] = "H"; names[2] = "K"; names[3] = "oA"; names[4] = "yA"; names[5] = "kA";
        names[6] = "oB"; names[7] = "kB"; names[8] = "xB"; names[9] = "oC"; names[10] = "yC"; names[11] = "xC";
        for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
            if (i != (u32)1)
                s.appendFormat("    const uint %s = %@;\n", names[i], mslScalar(d, i));
        s.appendFormat("    device const float* A = b%d;\n    device const %s* B = b%d;\n    device float* C = b%d;\n",
                       d._ia, btype, d._ib, d._ic);
        s.appendFormat("    const uint r0 = uint(span[0] / long(W));\n    const uint rows = uint(span[1] / long(W)) - r0;\n"
                       "    const uint cb = grp.x * %uu;\n    const uint x = cb + tid;\n", CB);
        u8* wid = d._bt == (u32)1 ? "as_type<float>(uint(B[%s]) << 16)" : d._bt == (u32)2 ? "float(B[%s])" : "B[%s]";
        ParGemmGpu.mslSkinnyRows(s, d, wid);
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("    float c%u = 0.0f;\n", y);
        s.appendFormat("    for (uint k0 = 0; k0 < K; k0 += %uu) {\n", KT);
        // B's tile, KT x CB, 256 threads loading in turn along B's stride-1
        // direction.
        s.appendFormat("        for (uint e = tid; e < %uu; e += 256u) {\n"
                       "            uint kk, xx;\n"
                       "            if (kB == 1u) { kk = e %% %uu; xx = e / %uu; } else { xx = e %% %uu; kk = e / %uu; }\n"
                       "            uint gk = k0 + kk, gx = cb + xx;\n"
                       "            Bs[kk * %uu + xx] = (gk < K && gx < W) ? %@ : 0.0f;\n"
                       "        }\n", KT * CB, KT, KT, CB, CB, CB, String.withFormat(wid, "oB + gk * kB + gx * xB"));
        s.appendFormat("        for (uint e = tid; e < %uu; e += 256u) {\n"
                       "            uint y = e / %uu, kk = e %% %uu, gk = k0 + kk;\n"
                       "            As[e] = (y < rows && gk < K) ? A[oA + (r0 + y) * yA + gk * kA] : 0.0f;\n"
                       "        }\n", R * KT, KT, KT);
        s.appendFormat("        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
                       "        if (tid < %uu) {\n"
                       "            for (uint kk = 0; kk < %uu; kk++) {\n"
                       "                float b = Bs[kk * %uu + tid];\n", CB, KT, CB);
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            {
            if (d._fast)
                s.appendFormat("                c%u = fma(As[%uu + kk], b, c%u);\n", y, y * KT, y);
            else
                s.appendFormat("                { float p = As[%uu + kk] * b; c%u = c%u + p; }\n", y * KT, y, y);
            }
        s.appendFormat("            }\n        }\n        threadgroup_barrier(mem_flags::mem_threadgroup);\n    }\n"
                       "    if (tid < %uu && x < W) {\n", CB);
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("        if (%uu < rows) C[oC + (r0 + %uu) * yC + x * xC] = c%u;\n", y, y, y);
        s.appendCString("    }\n}\n");
        return s;
        }

    // The lanes form, MSL: skinnyW's speed order (ParGemm.skinnyW's comment)
    // for B contiguous along k. A workgroup of 256 is 4 columns of 64 lanes:
    // lane l of a column sums, for each of up to PAR_SKINNY_ROWS rows, the
    // products whose k is l modulo 64 below the last whole 64 (kb), then the
    // product at kb + l where that is below K, each multiply and add rounded
    // (the kernel's maths is precise); the partials go to workgroup memory,
    // and lane y adds row y's 64 in lane order from +0.0. A step's 64 lanes
    // read 64 neighbouring elements of B's row. A row past `rows` reads the
    // last real row and is not stored; a column past W reads the last.
    static String* mslLanes(ParMMDesc* d, ParLayout* l)
        {
        u32 R = (u32)PAR_SKINNY_ROWS;
        String* s = header(d._src);
        s.appendCString("\n#include <metal_stdlib>\nusing namespace metal;\n");
        s.appendCString("kernel void par_kernel(constant uchar* args [[buffer(0)]], constant long* span [[buffer(1)]]");
        u8* btype = d._bt == (u32)1 ? "ushort" : d._bt == (u32)2 ? "half" : "float";
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            s.appendFormat(", device %s* b%u [[buffer(%u)]]", (i32)i == d._ib ? btype : "float", i, i + (u32)2);
        s.appendCString(", uint tid [[thread_index_in_threadgroup]], uint2 grp [[threadgroup_position_in_grid]])\n{\n");
        s.appendFormat("    threadgroup float part[%u];\n", (u32)4 * R * (u32)64);
        u8* names[12];
        names[0] = "W"; names[1] = "H"; names[2] = "K"; names[3] = "oA"; names[4] = "yA"; names[5] = "kA";
        names[6] = "oB"; names[7] = "kB"; names[8] = "xB"; names[9] = "oC"; names[10] = "yC"; names[11] = "xC";
        for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
            if (i != (u32)1)
                s.appendFormat("    const uint %s = %@;\n", names[i], mslScalar(d, i));
        s.appendFormat("    device const float* A = b%d;\n    device const %s* B = b%d;\n    device float* C = b%d;\n",
                       d._ia, btype, d._ib, d._ic);
        u8* wid = d._bt == (u32)1 ? "as_type<float>(uint(B[%s]) << 16)" : d._bt == (u32)2 ? "float(B[%s])" : "B[%s]";
        s.appendCString("    const uint r0 = uint(span[0] / long(W));\n    const uint rows = uint(span[1] / long(W)) - r0;\n"
                        "    const uint rl = rows - 1u;\n    const uint c = tid / 64u, ln = tid % 64u;\n"
                        "    const uint x = grp.x * 4u + c;\n    const uint bx = oB + min(x, W - 1u) * xB;\n"
                        "    const uint kb = K - K % 64u;\n");
        // One row (decode): its lane's chain alone, four steps' elements
        // loaded before any is added, the seven rows the loop below would
        // repeat left out (#2189). The same chain, into row 0's partials.
        s.appendFormat("    if (rows == 1u) {\n        const uint a0 = oA + r0 * yA;\n        float s0 = 0.0f;\n"
                       "        const uint kb4 = kb - kb %% 256u;\n        uint j = 0;\n"
                       "        for (; j < kb4; j += 256u) {\n            const uint k = j + ln;\n"
                       "            const float b0 = %@, b1 = %@, b2 = %@, b3 = %@;\n"
                       "            const float x0 = A[a0 + k * kA], x1 = A[a0 + (k + 64u) * kA], x2 = A[a0 + (k + 128u) * kA], x3 = A[a0 + (k + 192u) * kA];\n"
                       "            { float p = x0 * b0; s0 = s0 + p; } { float p = x1 * b1; s0 = s0 + p; }\n"
                       "            { float p = x2 * b2; s0 = s0 + p; } { float p = x3 * b3; s0 = s0 + p; }\n        }\n"
                       "        for (; j < kb; j += 64u) {\n            const uint k = j + ln;\n            const float b = %@;\n"
                       "            { float p = A[a0 + k * kA] * b; s0 = s0 + p; }\n        }\n"
                       "        if (kb + ln < K) {\n            const uint k = kb + ln;\n            const float b = %@;\n"
                       "            { float p = A[a0 + k * kA] * b; s0 = s0 + p; }\n        }\n"
                       "        part[(c * %uu) * 64u + ln] = s0;\n"
                       "        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
                       "        if (ln == 0u && x < W) {\n            float t = 0.0f;\n"
                       "            for (uint i = 0; i < 64u; i++) t = t + part[(c * %uu) * 64u + i];\n"
                       "            C[oC + r0 * yC + x * xC] = t;\n        }\n        return;\n    }\n",
                       String.withFormat(wid, "bx + k"), String.withFormat(wid, "bx + k + 64u"),
                       String.withFormat(wid, "bx + k + 128u"), String.withFormat(wid, "bx + k + 192u"),
                       String.withFormat(wid, "bx + k"), String.withFormat(wid, "bx + k"), R, R);
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("    const uint a%u = oA + (r0 + min(%uu, rl)) * yA;\n    float s%u = 0.0f;\n", y, y, y);
        s.appendFormat("    for (uint j = 0; j < kb; j += 64u) {\n        const uint k = j + ln;\n        const float b = %@;\n",
                       String.withFormat(wid, "bx + k"));
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("        { float p = A[a%u + k * kA] * b; s%u = s%u + p; }\n", y, y, y);
        s.appendFormat("    }\n    if (kb + ln < K) {\n        const uint k = kb + ln;\n        const float b = %@;\n",
                       String.withFormat(wid, "bx + k"));
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("        { float p = A[a%u + k * kA] * b; s%u = s%u + p; }\n", y, y, y);
        s.appendCString("    }\n");
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("    part[(c * %uu + %uu) * 64u + ln] = s%u;\n", R, y, y);
        s.appendFormat("    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
                       "    if (ln < rows && x < W) {\n        float t = 0.0f;\n"
                       "        for (uint i = 0; i < 64u; i++) t = t + part[(c * %uu + ln) * 64u + i];\n"
                       "        C[oC + (r0 + ln) * yC + x * xC] = t;\n    }\n}\n", R);
        return s;
        }

    // The skinny kernel's row form, for B contiguous along k (kB 1: decode's
    // weight, [n, k] row-major), where staging would load a few bytes a
    // column: each of the group's 256 threads owns a column and reads its
    // row of B itself, four elements a load (packed: element alignment is
    // enough), with each row of A it needs four at a time too, A's rows
    // shared by every thread through the cache. One loop for one row (decode
    // proper), one for up to PAR_SKINNY_ROWS, where a row past `rows` reads
    // the last real row and is not stored. Each element is the same k-ordered
    // chain from +0.0 as the staged form's. fits() sized the grid for it,
    // and refused a product whose element offsets reach 2^31, so the uint
    // indices here cannot wrap.
    static void mslSkinnyRows(String* s, ParMMDesc* d, u8* wid)
        {
        u32 R = (u32)PAR_SKINNY_ROWS;
        u8* pk = d._bt == (u32)1 ? "packed_ushort4" : d._bt == (u32)2 ? "packed_half4" : "packed_float4";
        u8* w4 = d._bt == (u32)1 ? "float4(as_type<float>(uint(q.x) << 16), as_type<float>(uint(q.y) << 16), as_type<float>(uint(q.z) << 16), as_type<float>(uint(q.w) << 16))"
                 : d._bt == (u32)2 ? "float4(q)" : "float4(q)";
        // One row in the k order (decode): a workgroup of 8 columns (fits,
        // _sgx1). A thread a column, reading its row alone, left 1024
        // threads for 1024 columns waiting on memory, 245 us for a 4 MB
        // weight (#2189). Here the group's 256 threads read 256 k of its 8
        // rows of B side by side, four elements a load, and form the
        // products; each column's thread then adds its 256 to its sum in k
        // order, 32 read from the group's memory before any is added: the
        // same products, the same chain from +0.0. A column past W reads the
        // last and is not stored. What is left is the chain itself, K adds
        // one after another: 70 us at K = 2048.
        if (!d._fast)
            s.appendFormat("    if (kB == 1u && rows == 1u) {\n"
                           "        const uint cb1 = grp.x * 8u;\n        const uint a0 = oA + r0 * yA;\n        float c = 0.0f;\n"
                           "        const uint kq = (tid %% 64u) * 4u, c0 = tid / 64u, c1 = c0 + 4u;\n"
                           "        const uint x0 = min(cb1 + c0, W - 1u), x1 = min(cb1 + c1, W - 1u);\n"
                           "        for (uint k0 = 0; k0 < K; k0 += 256u) {\n"
                           "            if (k0 + 256u <= K && kA == 1u) {\n"
                           "                const %s u0 = *(device const %s*)(B + oB + x0 * xB + k0 + kq);\n"
                           "                const %s u1 = *(device const %s*)(B + oB + x1 * xB + k0 + kq);\n"
                           "                const float4 a = float4(*(device const packed_float4*)(A + a0 + k0 + kq));\n"
                           "                { const %s q = u0; const float4 b = %s; const uint o = c0 * 257u + kq;\n"
                           "                  Ps[o] = a.x * b.x; Ps[o + 1u] = a.y * b.y; Ps[o + 2u] = a.z * b.z; Ps[o + 3u] = a.w * b.w; }\n"
                           "                { const %s q = u1; const float4 b = %s; const uint o = c1 * 257u + kq;\n"
                           "                  Ps[o] = a.x * b.x; Ps[o + 1u] = a.y * b.y; Ps[o + 2u] = a.z * b.z; Ps[o + 3u] = a.w * b.w; }\n"
                           "            } else {\n"
                           "                for (uint e = tid; e < 2048u; e += 256u) {\n"
                           "                    const uint col = e / 256u, kk = e %% 256u, gk = k0 + kk, gx = cb1 + col;\n"
                           "                    float p = 0.0f;\n"
                           "                    if (gk < K && gx < W) { const float b = %@; const float a = A[a0 + gk * kA]; p = a * b; }\n"
                           "                    Ps[col * 257u + kk] = p;\n                }\n            }\n"
                           "            threadgroup_barrier(mem_flags::mem_threadgroup);\n"
                           "            if (tid < 8u) {\n                const uint n = min(256u, K - k0);\n                uint kk = 0;\n"
                           "                for (; kk + 32u <= n; kk += 32u) {\n"
                           "                    float p[32];\n"
                           "                    for (uint i = 0; i < 32u; i++) p[i] = Ps[tid * 257u + kk + i];\n"
                           "                    for (uint i = 0; i < 32u; i++) c = c + p[i];\n                }\n"
                           "                for (; kk < n; kk++) c = c + Ps[tid * 257u + kk];\n            }\n"
                           "            threadgroup_barrier(mem_flags::mem_threadgroup);\n        }\n"
                           "        if (tid < 8u && cb1 + tid < W) C[oC + r0 * yC + (cb1 + tid) * xC] = c;\n"
                           "        return;\n    }\n",
                           pk, pk, pk, pk, pk, w4, pk, w4, String.withFormat(wid, "oB + gx * xB + gk"));
        // Up to PAR_SKINNY_ROWS rows, the same way: 64 k of the group's 8
        // columns a step, two elements a load, the products of every row
        // (a row past `rows` repeats the last and is not stored), and a
        // thread for each row and column adding its 64 in k order.
        if (!d._fast)
            {
            u8* p2 = d._bt == (u32)1 ? "packed_ushort2" : d._bt == (u32)2 ? "packed_half2" : "packed_float2";
            u8* bx2 = d._bt == (u32)1 ? "as_type<float>(uint(q.x) << 16)" : "float(q.x)";
            u8* by2 = d._bt == (u32)1 ? "as_type<float>(uint(q.y) << 16)" : "float(q.y)";
            s.appendFormat("    if (kB == 1u && rows <= %uu) {\n"
                           "        const uint cb1 = grp.x * 8u;\n        const uint rl = rows - 1u;\n"
                           "        const uint lc = tid / 32u, kp = (tid %% 32u) * 2u;\n"
                           "        const uint xl = min(cb1 + lc, W - 1u);\n"
                           "        const uint cr = tid / 8u, cc = tid %% 8u;\n        float c = 0.0f;\n"
                           "        for (uint k0 = 0; k0 < K; k0 += 64u) {\n"
                           "            if (k0 + 64u <= K && kA == 1u) {\n"
                           "                const %s q = *(device const %s*)(B + oB + xl * xB + k0 + kp);\n"
                           "                float2 av[%u];\n"
                           "                for (uint r = 0; r < %uu; r++) av[r] = float2(*(device const packed_float2*)(A + oA + (r0 + min(r, rl)) * yA + k0 + kp));\n"
                           "                const float b0 = %s, b1 = %s;\n"
                           "                for (uint r = 0; r < %uu; r++) { const uint o = (r * 8u + lc) * 65u + kp; Ps[o] = av[r].x * b0; Ps[o + 1u] = av[r].y * b1; }\n"
                           "            } else {\n"
                           "                for (uint e = tid; e < 512u; e += 256u) {\n"
                           "                    const uint col = e / 64u, kk = e %% 64u, gk = k0 + kk, gx = cb1 + col;\n"
                           "                    const bool in = gk < K && gx < W;\n"
                           "                    const float b = in ? %@ : 0.0f;\n"
                           "                    for (uint r = 0; r < %uu; r++) {\n"
                           "                        float p = 0.0f;\n"
                           "                        if (in) { const float a = A[oA + (r0 + min(r, rl)) * yA + gk * kA]; p = a * b; }\n"
                           "                        Ps[(r * 8u + col) * 65u + kk] = p;\n                    }\n                }\n            }\n"
                           "            threadgroup_barrier(mem_flags::mem_threadgroup);\n"
                           "            if (tid < %uu) {\n                const uint n = min(64u, K - k0);\n"
                           "                threadgroup const float* P = Ps + (cr * 8u + cc) * 65u;\n                uint kk = 0;\n"
                           "                for (; kk + 32u <= n; kk += 32u) {\n                    float p[32];\n"
                           "                    for (uint i = 0; i < 32u; i++) p[i] = P[kk + i];\n"
                           "                    for (uint i = 0; i < 32u; i++) c = c + p[i];\n                }\n"
                           "                for (; kk < n; kk++) c = c + P[kk];\n            }\n"
                           "            threadgroup_barrier(mem_flags::mem_threadgroup);\n        }\n"
                           "        if (tid < %uu && cr < rows && cb1 + cc < W) C[oC + (r0 + cr) * yC + (cb1 + cc) * xC] = c;\n"
                           "        return;\n    }\n",
                           R, p2, p2, R, R, bx2, by2, R, String.withFormat(wid, "oB + gx * xB + gk"), R, R * (u32)8, R * (u32)8);
            }
        s.appendCString("    if (kB == 1u) {\n"
                        "        const uint x = grp.x * 256u + tid;\n"
                        "        if (x >= W) return;\n"
                        "        const uint bx = oB + x * xB;\n"
                        "        const uint K4 = kA == 1u ? K & ~3u : 0u;\n");
        // One row (in the k order only with fused multiply-adds: the
        // forms above take the rest). A thread's loads do not wait for its
        // sum, so sixteen elements a pass are loaded before any is added
        // (#2189); the sum is the same chain.
        s.appendCString("        if (rows == 1u) {\n"
                        "            const uint a0 = oA + r0 * yA;\n"
                        "            float c = 0.0f;\n"
                        "            uint k = 0;\n"
                        "            const uint K16 = K4 & ~15u;\n"
                        "            for (; k < K16; k += 16u) {\n");
        s.appendFormat("                %s q0 = *(device const %s*)(B + bx + k), q1 = *(device const %s*)(B + bx + k + 4u);\n"
                       "                %s q2 = *(device const %s*)(B + bx + k + 8u), q3 = *(device const %s*)(B + bx + k + 12u);\n"
                       "                float4 a0v = float4(*(device const packed_float4*)(A + a0 + k)), a1v = float4(*(device const packed_float4*)(A + a0 + k + 4u));\n"
                       "                float4 a2v = float4(*(device const packed_float4*)(A + a0 + k + 8u)), a3v = float4(*(device const packed_float4*)(A + a0 + k + 12u));\n",
                       pk, pk, pk, pk, pk, pk);
        for (u32 v = (u32)0; v < (u32)4; v = v + (u32)1)
            {
            s.appendFormat("                { %s q = q%u; float4 b = %s; float4 a = a%uv;\n", pk, v, w4, v);
            if (d._fast)
                s.appendCString("                  c = fma(a.x, b.x, c); c = fma(a.y, b.y, c); c = fma(a.z, b.z, c); c = fma(a.w, b.w, c); }\n");
            else
                s.appendCString("                  { float p = a.x * b.x; c = c + p; } { float p = a.y * b.y; c = c + p; }\n"
                                "                  { float p = a.z * b.z; c = c + p; } { float p = a.w * b.w; c = c + p; } }\n");
            }
        s.appendCString("            }\n"
                        "            for (; k < K4; k += 4u) {\n");
        s.appendFormat("                %s q = *(device const %s*)(B + bx + k);\n"
                       "                float4 b = %s;\n"
                       "                float4 a = float4(*(device const packed_float4*)(A + a0 + k));\n", pk, pk, w4);
        if (d._fast)
            s.appendCString("                c = fma(a.x, b.x, c); c = fma(a.y, b.y, c); c = fma(a.z, b.z, c); c = fma(a.w, b.w, c);\n");
        else
            s.appendCString("                { float p = a.x * b.x; c = c + p; } { float p = a.y * b.y; c = c + p; }\n"
                            "                { float p = a.z * b.z; c = c + p; } { float p = a.w * b.w; c = c + p; }\n");
        s.appendFormat("            }\n            for (; k < K; k++) {\n"
                       "                float b = %@;\n                float a = A[a0 + k * kA];\n", String.withFormat(wid, "bx + k"));
        s.appendCString(d._fast ? "                c = fma(a, b, c);\n" : "                float p = a * b; c = c + p;\n");
        s.appendCString("            }\n            C[oC + r0 * yC + x * xC] = c;\n            return;\n        }\n");
        // Up to R rows.
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("        const uint a%u = oA + (r0 + min(%uu, rows - 1u)) * yA;\n        float c%u = 0.0f;\n", y, y, y);
        s.appendFormat("        uint k = 0;\n        for (; k < K4; k += 4u) {\n"
                       "            %s q = *(device const %s*)(B + bx + k);\n            float4 b = %s;\n", pk, pk, w4);
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            {
            s.appendFormat("            { float4 a = float4(*(device const packed_float4*)(A + a%u + k));\n", y);
            if (d._fast)
                s.appendFormat("              c%u = fma(a.x, b.x, c%u); c%u = fma(a.y, b.y, c%u); c%u = fma(a.z, b.z, c%u); c%u = fma(a.w, b.w, c%u); }\n",
                               y, y, y, y, y, y, y, y);
            else
                s.appendFormat("              { float p = a.x * b.x; c%u = c%u + p; } { float p = a.y * b.y; c%u = c%u + p; }\n"
                               "              { float p = a.z * b.z; c%u = c%u + p; } { float p = a.w * b.w; c%u = c%u + p; } }\n",
                               y, y, y, y, y, y, y, y);
            }
        s.appendFormat("        }\n        for (; k < K; k++) {\n            float b = %@;\n", String.withFormat(wid, "bx + k"));
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat(d._fast ? "            c%u = fma(A[a%u + k * kA], b, c%u);\n"
                                   : "            { float p = A[a%u + k * kA] * b; c%u = c%u + p; }\n",
                           y, y, y);
        s.appendCString("        }\n");
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("        if (%uu < rows) C[oC + (r0 + %uu) * yC + x * xC] = c%u;\n", y, y, y);
        s.appendCString("        return;\n    }\n");
        }

    // ---- PTX -------------------------------------------------------------

    // The skinny kernel's row form in PTX (CUDA), as mslSkinnyRows: for B
    // contiguous along k, each of a block's 256 threads owns a column and
    // reads its row of B, A's rows shared through the cache; one loop for one
    // row, one for up to PAR_SKINNY_ROWS (a row past `rows` reads the last
    // real row and is not stored). Scalar loads: a vector load would need
    // 16-byte alignment the bindings do not promise. Each element is the
    // k-ordered chain from +0.0: mul.rn and add.rn (rounded each, never
    // contracted), or fma.rn for a block whose goal is speed. bf16 widens by
    // the 16-bit shift, f16 by cvt.f32.f16 (exact). fits() refused offsets
    // that reach 2^31, so the 32-bit indices cannot wrap.
    static String* ptxSkinnyRows(ParMMDesc* d, ParLayout* l)
        {
        bool byval = ParGemmGpu.hasWord(d._src, " byval");
        u32 R = (u32)PAR_SKINNY_ROWS;
        u32 bsz = d.bsz();
        String* s = header(d._src);
        s.appendCString("\n.version 7.0\n.target sm_52\n.address_size 64\n.visible .entry par_kernel(");
        if (byval)
            s.appendFormat(".param .align 8 .b8 args[%ld], .param .align 8 .b8 span[24]", l.size);
        else
            s.appendCString(".param .u64 args, .param .u64 span");
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            s.appendFormat(", .param .u64 buf_%u", i);
        s.appendCString(")\n{\n");
        s.appendCString(".reg .f32 %c<8>, %fa, %fb, %fp;\n.reg .b16 %h;\n"
                        ".reg .b32 %K, %W, %oA, %yA, %kA, %oB, %kB, %xB, %oC, %yC, %xC;\n"
                        ".reg .b32 %r0, %r1, %rows, %rl, %x, %bb, %k, %i, %u, %ar<8>;\n"
                        ".reg .pred %p, %q;\n"
                        ".reg .b64 %lo, %hi, %W64, %pA, %pB, %pC, %ad, %off, %ap, %sp;\n");
        if (!byval)
            s.appendCString("ld.param.u64 %ap, [args];\ncvta.to.global.u64 %ap, %ap;\nld.param.u64 %sp, [span];\ncvta.to.global.u64 %sp, %sp;\n");
        u8* regs[12];
        regs[0] = "%W"; regs[1] = "%u"; regs[2] = "%K"; regs[3] = "%oA"; regs[4] = "%yA"; regs[5] = "%kA";
        regs[6] = "%oB"; regs[7] = "%kB"; regs[8] = "%xB"; regs[9] = "%oC"; regs[10] = "%yC"; regs[11] = "%xC";
        for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
            {
            if (i == (u32)1)
                continue;
            if (d._kind[i] == (u32)0)
                s.appendFormat("mov.u32 %s, %u;\n", regs[i], d._val[i]);
            else if (byval && d._w[i] == (u32)4)
                s.appendFormat("ld.param.u32 %s, [args+%u];\n", regs[i], d._off[i]);
            else if (byval)
                s.appendFormat("ld.param.u64 %%off, [args+%u];\ncvt.u32.u64 %s, %%off;\n", d._off[i], regs[i]);
            else if (d._w[i] == (u32)4)
                s.appendFormat("ld.global.u32 %s, [%%ap+%u];\n", regs[i], d._off[i]);
            else
                s.appendFormat("ld.global.u64 %%off, [%%ap+%u];\ncvt.u32.u64 %s, %%off;\n", d._off[i], regs[i]);
            }
        s.appendFormat("ld.param.u64 %%pA, [buf_%d];\nld.param.u64 %%pB, [buf_%d];\nld.param.u64 %%pC, [buf_%d];\n",
                       d._ia, d._ib, d._ic);
        s.appendCString("cvta.to.global.u64 %pA, %pA;\ncvta.to.global.u64 %pB, %pB;\ncvta.to.global.u64 %pC, %pC;\n");
        if (byval)
            s.appendCString("ld.param.u64 %lo, [span];\nld.param.u64 %hi, [span+8];\n");
        else
            s.appendCString("ld.global.u64 %lo, [%sp];\nld.global.u64 %hi, [%sp+8];\n");
        s.appendCString("cvt.u64.u32 %W64, %W;\ndiv.u64 %lo, %lo, %W64;\ndiv.u64 %hi, %hi, %W64;\n"
                        "cvt.u32.u64 %r0, %lo;\ncvt.u32.u64 %r1, %hi;\nsub.u32 %rows, %r1, %r0;\nsub.u32 %rl, %rows, 1;\n"
                        "mov.u32 %x, %ctaid.x;\nmov.u32 %u, %tid.x;\nmad.lo.u32 %x, %x, 256, %u;\n"
                        "setp.ge.u32 %p, %x, %W;\n@%p bra DONE;\nmad.lo.u32 %bb, %x, %xB, %oB;\n");
        // B's element at index %i into %fb.
        String* ldb = new String();
        ldb.appendFormat("mul.wide.u32 %%ad, %%i, %u;\nadd.u64 %%ad, %%ad, %%pB;\n", bsz);
        if (d._bt == (u32)1)
            ldb.appendCString("ld.global.b16 %h, [%ad];\ncvt.u32.u16 %u, %h;\nshl.b32 %u, %u, 16;\nmov.b32 %fb, %u;\n");
        else if (d._bt == (u32)2)
            ldb.appendCString("ld.global.b16 %h, [%ad];\ncvt.f32.f16 %fb, %h;\n");
        else
            ldb.appendCString("ld.global.f32 %fb, [%ad];\n");
        // One step of row y's chain: A at %ar<y> + k * kA.
        u8* mac = d._fast ? "fma.rn.f32 %%c%u, %%fa, %%fb, %%c%u;\n" : "mul.rn.f32 %%fp, %%fa, %%fb;\nadd.rn.f32 %%c%u, %%c%u, %%fp;\n";
        // One row.
        s.appendCString("setp.ne.u32 %p, %rows, 1;\n@%p bra MANY;\n"
                        "mad.lo.u32 %ar0, %r0, %yA, %oA;\nmov.f32 %c0, 0f00000000;\nmov.u32 %k, 0;\n"
                        "ONE:\nsetp.ge.u32 %q, %k, %K;\n@%q bra ONEEND;\nadd.u32 %i, %bb, %k;\n");
        s.append(ldb);
        s.appendCString("mad.lo.u32 %i, %k, %kA, %ar0;\nmul.wide.u32 %ad, %i, 4;\nadd.u64 %ad, %ad, %pA;\nld.global.f32 %fa, [%ad];\n");
        s.appendFormat(mac, (u32)0, (u32)0);
        s.appendCString("add.u32 %k, %k, 1;\nbra ONE;\nONEEND:\n"
                        "mad.lo.u32 %i, %r0, %yC, %oC;\nmad.lo.u32 %i, %x, %xC, %i;\nmul.wide.u32 %ad, %i, 4;\nadd.u64 %ad, %ad, %pC;\n"
                        "st.global.f32 [%ad], %c0;\nbra DONE;\nMANY:\n");
        // Up to R rows.
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("min.u32 %%u, %%rl, %u;\nadd.u32 %%u, %%u, %%r0;\nmad.lo.u32 %%ar%u, %%u, %%yA, %%oA;\nmov.f32 %%c%u, 0f00000000;\n",
                           y, y, y);
        s.appendCString("mov.u32 %k, 0;\nLOOP:\nsetp.ge.u32 %q, %k, %K;\n@%q bra LEND;\nadd.u32 %i, %bb, %k;\n");
        s.append(ldb);
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            {
            s.appendFormat("mad.lo.u32 %%i, %%k, %%kA, %%ar%u;\nmul.wide.u32 %%ad, %%i, 4;\nadd.u64 %%ad, %%ad, %%pA;\nld.global.f32 %%fa, [%%ad];\n", y);
            s.appendFormat(mac, y, y);
            }
        s.appendCString("add.u32 %k, %k, 1;\nbra LOOP;\nLEND:\n");
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("setp.lt.u32 %%p, %u, %%rows;\nadd.u32 %%u, %%r0, %u;\nmad.lo.u32 %%i, %%u, %%yC, %%oC;\nmad.lo.u32 %%i, %%x, %%xC, %%i;\n"
                           "mul.wide.u32 %%ad, %%i, 4;\nadd.u64 %%ad, %%ad, %%pC;\n@%%p st.global.f32 [%%ad], %%c%u;\n", y, y, y);
        s.appendCString("DONE:\nret;\n}\n");
        return s;
        }

    // The lanes form in PTX (CUDA), as mslLanes: a block of 256 is 4 columns
    // of 64 lanes, the partials in shared memory, then lane y adds row y's 64
    // in lane order from +0.0; mul.rn and add.rn, never contracted.
    static String* ptxLanes(ParMMDesc* d, ParLayout* l)
        {
        bool byval = ParGemmGpu.hasWord(d._src, " byval");
        u32 R = (u32)PAR_SKINNY_ROWS;
        u32 bsz = d.bsz();
        String* s = header(d._src);
        s.appendCString("\n.version 7.0\n.target sm_52\n.address_size 64\n.visible .entry par_kernel(");
        if (byval)
            s.appendFormat(".param .align 8 .b8 args[%ld], .param .align 8 .b8 span[24]", l.size);
        else
            s.appendCString(".param .u64 args, .param .u64 span");
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            s.appendFormat(", .param .u64 buf_%u", i);
        s.appendCString(")\n{\n");
        s.appendFormat(".shared .align 4 .b8 part[%u];\n", (u32)4 * R * (u32)64 * (u32)4);
        s.appendCString(".reg .f32 %s<8>, %fa, %fb, %fp, %t;\n.reg .b16 %h;\n"
                        ".reg .b32 %K, %W, %oA, %yA, %kA, %oB, %kB, %xB, %oC, %yC, %xC;\n"
                        ".reg .b32 %r0, %r1, %rows, %rl, %x, %xm, %c, %ln, %bb, %kb, %j, %k, %i, %u, %sb, %a<8>;\n"
                        ".reg .pred %p, %q;\n"
                        ".reg .b64 %lo, %hi, %W64, %pA, %pB, %pC, %ad, %off, %ap, %sp;\n");
        if (!byval)
            s.appendCString("ld.param.u64 %ap, [args];\ncvta.to.global.u64 %ap, %ap;\nld.param.u64 %sp, [span];\ncvta.to.global.u64 %sp, %sp;\n");
        u8* regs[12];
        regs[0] = "%W"; regs[1] = "%u"; regs[2] = "%K"; regs[3] = "%oA"; regs[4] = "%yA"; regs[5] = "%kA";
        regs[6] = "%oB"; regs[7] = "%kB"; regs[8] = "%xB"; regs[9] = "%oC"; regs[10] = "%yC"; regs[11] = "%xC";
        for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
            {
            if (i == (u32)1)
                continue;
            if (d._kind[i] == (u32)0)
                s.appendFormat("mov.u32 %s, %u;\n", regs[i], d._val[i]);
            else if (byval && d._w[i] == (u32)4)
                s.appendFormat("ld.param.u32 %s, [args+%u];\n", regs[i], d._off[i]);
            else if (byval)
                s.appendFormat("ld.param.u64 %%off, [args+%u];\ncvt.u32.u64 %s, %%off;\n", d._off[i], regs[i]);
            else if (d._w[i] == (u32)4)
                s.appendFormat("ld.global.u32 %s, [%%ap+%u];\n", regs[i], d._off[i]);
            else
                s.appendFormat("ld.global.u64 %%off, [%%ap+%u];\ncvt.u32.u64 %s, %%off;\n", d._off[i], regs[i]);
            }
        s.appendFormat("ld.param.u64 %%pA, [buf_%d];\nld.param.u64 %%pB, [buf_%d];\nld.param.u64 %%pC, [buf_%d];\n",
                       d._ia, d._ib, d._ic);
        s.appendCString("cvta.to.global.u64 %pA, %pA;\ncvta.to.global.u64 %pB, %pB;\ncvta.to.global.u64 %pC, %pC;\n");
        if (byval)
            s.appendCString("ld.param.u64 %lo, [span];\nld.param.u64 %hi, [span+8];\n");
        else
            s.appendCString("ld.global.u64 %lo, [%sp];\nld.global.u64 %hi, [%sp+8];\n");
        s.appendCString("cvt.u64.u32 %W64, %W;\ndiv.u64 %lo, %lo, %W64;\ndiv.u64 %hi, %hi, %W64;\n"
                        "cvt.u32.u64 %r0, %lo;\ncvt.u32.u64 %r1, %hi;\nsub.u32 %rows, %r1, %r0;\nsub.u32 %rl, %rows, 1;\n"
                        "mov.u32 %u, %tid.x;\nshr.u32 %c, %u, 6;\nand.b32 %ln, %u, 63;\n"
                        "mov.u32 %x, %ctaid.x;\nmad.lo.u32 %x, %x, 4, %c;\nsub.u32 %xm, %W, 1;\nmin.u32 %xm, %x, %xm;\n"
                        "mad.lo.u32 %bb, %xm, %xB, %oB;\nand.b32 %kb, %K, -64;\nmov.u32 %sb, part;\n");
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("min.u32 %%i, %%rl, %u;\nadd.u32 %%i, %%i, %%r0;\nmad.lo.u32 %%a%u, %%i, %%yA, %%oA;\nmov.f32 %%s%u, 0f00000000;\n",
                           y, y, y);
        // One step at k (in %k): B's element, then each row's product and sum.
        String* step = new String();
        step.appendFormat("add.u32 %%i, %%bb, %%k;\nmul.wide.u32 %%ad, %%i, %u;\nadd.u64 %%ad, %%ad, %%pB;\n", bsz);
        if (d._bt == (u32)1)
            step.appendCString("ld.global.b16 %h, [%ad];\ncvt.u32.u16 %i, %h;\nshl.b32 %i, %i, 16;\nmov.b32 %fb, %i;\n");
        else if (d._bt == (u32)2)
            step.appendCString("ld.global.b16 %h, [%ad];\ncvt.f32.f16 %fb, %h;\n");
        else
            step.appendCString("ld.global.f32 %fb, [%ad];\n");
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            step.appendFormat("mad.lo.u32 %%i, %%k, %%kA, %%a%u;\nmul.wide.u32 %%ad, %%i, 4;\nadd.u64 %%ad, %%ad, %%pA;\nld.global.f32 %%fa, [%%ad];\n"
                              "mul.rn.f32 %%fp, %%fa, %%fb;\nadd.rn.f32 %%s%u, %%s%u, %%fp;\n", y, y, y);
        s.appendCString("mov.u32 %j, 0;\nLOOP:\nsetp.ge.u32 %q, %j, %kb;\n@%q bra TAIL;\nadd.u32 %k, %j, %ln;\n");
        s.append(step);
        s.appendCString("add.u32 %j, %j, 64;\nbra LOOP;\nTAIL:\nadd.u32 %k, %kb, %ln;\nsetp.ge.u32 %q, %k, %K;\n@%q bra PARTS;\n");
        s.append(step);
        s.appendCString("PARTS:\n");
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("mad.lo.u32 %%i, %%c, %u, %u;\nmad.lo.u32 %%i, %%i, 64, %%ln;\nmad.lo.u32 %%i, %%i, 4, %%sb;\nst.shared.f32 [%%i], %%s%u;\n",
                           R, y, y);
        s.appendCString("bar.sync 0;\nsetp.ge.u32 %p, %ln, %rows;\n@%p bra DONE;\nsetp.ge.u32 %p, %x, %W;\n@%p bra DONE;\n");
        s.appendFormat("mad.lo.u32 %%i, %%c, %u, %%ln;\nmul.lo.u32 %%i, %%i, 256;\nadd.u32 %%i, %%i, %%sb;\nmov.f32 %%t, 0f00000000;\n", R);
        for (u32 q = (u32)0; q < (u32)64; q = q + (u32)1)
            s.appendFormat("ld.shared.f32 %%fa, [%%i+%u];\nadd.rn.f32 %%t, %%t, %%fa;\n", q * (u32)4);
        s.appendCString("add.u32 %i, %r0, %ln;\nmad.lo.u32 %i, %i, %yC, %oC;\nmad.lo.u32 %i, %x, %xC, %i;\n"
                        "mul.wide.u32 %ad, %i, 4;\nadd.u64 %ad, %ad, %pC;\nst.global.f32 [%ad], %t;\nDONE:\nret;\n}\n");
        return s;
        }

    static u32 log2(u32 v)
        {
        u32 n = (u32)0;
        while (((u32)1 << n) < v)
            n = n + (u32)1;
        return n;
        }

    static String* ptx(ParMMDesc* d, ParLayout* l)
        {
        bool byval = ParGemmGpu.hasWord(d._src, " byval");
        bool f64 = d._esz == (u32)8;
        u8* ft = f64 ? "f64" : "f32";
        u8* zero = f64 ? "0d0000000000000000" : "0f00000000";
        u32 esz = d._esz;
        u32 t = d._t;
        u32 bm = d.bm();
        u32 aRow = d.ap() * esz;            // bytes per k row of the A tile
        u32 bRow = bm * esz;
        u32 aBuf = d._bk * aRow;
        u32 bBuf = d._bk * bRow;
        String* s = header(d._src);
        s.appendCString("\n.version 7.0\n.target sm_52\n.address_size 64\n.visible .entry par_kernel(");
        if (byval)
            s.appendFormat(".param .align 8 .b8 args[%ld], .param .align 8 .b8 span[24]", l.size);
        else
            s.appendCString(".param .u64 args, .param .u64 span");
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            s.appendFormat(", .param .u64 buf_%u", i);
        s.appendCString(")\n{\n");
        s.appendFormat(".shared .align 16 .b8 smA[%u];\n.shared .align 16 .b8 smB[%u];\n", (u32)2 * aBuf, (u32)2 * bBuf);
        s.appendFormat(".reg .%s %%c<%u>;\n.reg .%s %%a<8>;\n.reg .%s %%b<8>;\n.reg .%s %%ra<4>;\n.reg .%s %%rv<4>;\n.reg .%s %%t;\n",
                       ft, t * t, ft, ft, ft, ft, ft);
        s.appendCString(".reg .b32 %K, %W, %oA, %yA, %kA, %oB, %kB, %xB, %oC, %yC, %xC;\n"
                        ".reg .b32 %th, %tx, %ty, %bx, %by, %r0, %r1, %rbase, %cb0, %ak, %bc, %bk, %gk, %gx, %gy, %i, %j, %k0, %nk, %sa, %sb, %ca, %cbb, %buf, %ix;\n"
                        ".reg .b32 %arow<4>, %abase<4>;\n.reg .b32 %bbase;\n.reg .pred %pr<4>, %pc, %p, %q, %more;\n"
                        ".reg .b64 %lo, %hi, %W64, %pA, %pB, %pC, %ad, %off, %ap, %sp;\n");
        if (!byval)
            s.appendCString("ld.param.u64 %ap, [args];\ncvta.to.global.u64 %ap, %ap;\nld.param.u64 %sp, [span];\ncvta.to.global.u64 %sp, %sp;\n");
        u8* regs[12];
        regs[0] = "%W"; regs[1] = "%t"; regs[2] = "%K"; regs[3] = "%oA"; regs[4] = "%yA"; regs[5] = "%kA";
        regs[6] = "%oB"; regs[7] = "%kB"; regs[8] = "%xB"; regs[9] = "%oC"; regs[10] = "%yC"; regs[11] = "%xC";
        for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
            {
            if (i == (u32)1)
                continue;
            if (d._kind[i] == (u32)0)
                s.appendFormat("mov.u32 %s, %u;\n", regs[i], d._val[i]);
            else if (byval && d._w[i] == (u32)4)
                s.appendFormat("ld.param.u32 %s, [args+%u];\n", regs[i], d._off[i]);
            else if (byval)
                s.appendFormat("ld.param.u64 %%off, [args+%u];\ncvt.u32.u64 %s, %%off;\n", d._off[i], regs[i]);
            else if (d._w[i] == (u32)4)
                s.appendFormat("ld.global.u32 %s, [%%ap+%u];\n", regs[i], d._off[i]);
            else
                s.appendFormat("ld.global.u64 %%off, [%%ap+%u];\ncvt.u32.u64 %s, %%off;\n", d._off[i], regs[i]);
            }
        s.appendFormat("ld.param.u64 %%pA, [buf_%d];\nld.param.u64 %%pB, [buf_%d];\nld.param.u64 %%pC, [buf_%d];\n",
                       d._ia, d._ib, d._ic);
        s.appendCString("cvta.to.global.u64 %pA, %pA;\ncvta.to.global.u64 %pB, %pB;\ncvta.to.global.u64 %pC, %pC;\n");
        if (byval)
            s.appendCString("ld.param.u64 %lo, [span];\nld.param.u64 %hi, [span+8];\n");
        else
            s.appendCString("ld.global.u64 %lo, [%sp];\nld.global.u64 %hi, [%sp+8];\n");
        s.appendCString("cvt.u64.u32 %W64, %W;\ndiv.u64 %lo, %lo, %W64;\ndiv.u64 %hi, %hi, %W64;\n"
                        "cvt.u32.u64 %r0, %lo;\ncvt.u32.u64 %r1, %hi;\n"
                        "mov.u32 %th, %tid.x;\nmov.u32 %bx, %ctaid.x;\nmov.u32 %by, %ctaid.y;\n"
                        "and.b32 %tx, %th, 15;\nshr.u32 %ty, %th, 4;\n");
        s.appendFormat("mad.lo.u32 %%rbase, %%by, %u, %%r0;\nmul.lo.u32 %%cb0, %%bx, %u;\n", bm, bm);
        s.appendFormat("and.b32 %%ak, %%th, %u;\nshr.u32 %%i, %%th, %u;\n", d._bk - (u32)1, ParGemmGpu.log2(d._bk));
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            s.appendFormat("add.u32 %%arow%u, %%i, %u;\nadd.u32 %%gy, %%rbase, %%arow%u;\nsetp.lt.u32 %%pr%u, %%gy, %%r1;\n"
                           "mad.lo.u32 %%abase%u, %%gy, %%yA, %%oA;\n", q, d.rs() * q, q, q, q);
        s.appendFormat("and.b32 %%bc, %%th, %u;\nshr.u32 %%bk, %%th, %u;\n", bm - (u32)1, ParGemmGpu.log2(bm));
        s.appendCString("add.u32 %gx, %cb0, %bc;\nsetp.lt.u32 %pc, %gx, %W;\nmad.lo.u32 %bbase, %gx, %xB, %oB;\n"
                        "mov.u32 %sa, smA;\nmov.u32 %sb, smB;\n");
        // A thread reads its rows of A as runs of 4 (ty*4, 64 + ty*4).
        s.appendFormat("mul.lo.u32 %%ca, %%ty, %u;\nadd.u32 %%ca, %%ca, %%sa;\nmul.lo.u32 %%cbb, %%tx, %u;\nadd.u32 %%cbb, %%cbb, %%sb;\n",
                       (u32)4 * esz, (u32)4 * esz);
        for (u32 n = (u32)0; n < t * t; n = n + (u32)1)
            s.appendFormat("mov.%s %%c%u, %s;\n", ft, n, zero);
        s.appendCString("mov.u32 %k0, 0;\nmov.u32 %buf, 0;\n");
        ParGemmGpu.ptxLoad(s, d, "%k0");
        ParGemmGpu.ptxStore(s, d, aBuf, bBuf, aRow, bRow);
        s.appendFormat("bar.sync 0;\nLOOP:\nadd.u32 %%nk, %%k0, %u;\nsetp.lt.u32 %%more, %%nk, %%K;\n@!%%more bra NOLOAD;\n", d._bk);
        ParGemmGpu.ptxLoad(s, d, "%nk");
        s.appendFormat("NOLOAD:\nmad.lo.u32 %%i, %%buf, %u, %%ca;\nmad.lo.u32 %%j, %%buf, %u, %%cbb;\n", aBuf, bBuf);
        u32 half = (u32)64 * esz;
        for (u32 kk = (u32)0; kk < d._bk; kk = kk + (u32)1)
            {
            u32 ao = kk * aRow;
            u32 bo = kk * bRow;
            for (u32 h = (u32)0; h < t / (u32)4; h = h + (u32)1)
                {
                u32 a4 = (u32)4 * h;
                if (f64)
                    s.appendFormat("ld.shared.v2.f64 {%%a%u, %%a%u}, [%%i+%u];\nld.shared.v2.f64 {%%a%u, %%a%u}, [%%i+%u];\n"
                                   "ld.shared.v2.f64 {%%b%u, %%b%u}, [%%j+%u];\nld.shared.v2.f64 {%%b%u, %%b%u}, [%%j+%u];\n",
                                   a4, a4 + (u32)1, ao + half * h, a4 + (u32)2, a4 + (u32)3, ao + half * h + (u32)16,
                                   a4, a4 + (u32)1, bo + half * h, a4 + (u32)2, a4 + (u32)3, bo + half * h + (u32)16);
                else
                    s.appendFormat("ld.shared.v4.f32 {%%a%u, %%a%u, %%a%u, %%a%u}, [%%i+%u];\n"
                                   "ld.shared.v4.f32 {%%b%u, %%b%u, %%b%u, %%b%u}, [%%j+%u];\n",
                                   a4, a4 + (u32)1, a4 + (u32)2, a4 + (u32)3, ao + half * h,
                                   a4, a4 + (u32)1, a4 + (u32)2, a4 + (u32)3, bo + half * h);
                }
            for (u32 ii = (u32)0; ii < t; ii = ii + (u32)1)
                for (u32 qjj = (u32)0; qjj < t; qjj = qjj + (u32)1)
                    {
                    u32 jj = ii % (u32)2 == (u32)0 ? qjj : t - (u32)1 - qjj;
                    u32 c = ii * t + jj;
                    if (d._fast)
                        s.appendFormat("fma.rn.%s %%c%u, %%a%u, %%b%u, %%c%u;\n", ft, c, ii, jj, c);
                    else
                        s.appendFormat("mul.rn.%s %%t, %%a%u, %%b%u;\nadd.rn.%s %%c%u, %%c%u, %%t;\n", ft, ii, jj, ft, c, c);
                    }
            }
        s.appendCString("@!%more bra DONE;\nxor.b32 %buf, %buf, 1;\n");
        ParGemmGpu.ptxStore(s, d, aBuf, bBuf, aRow, bRow);
        s.appendCString("bar.sync 0;\nmov.u32 %k0, %nk;\nbra LOOP;\nDONE:\n");
        for (u32 ii = (u32)0; ii < t; ii = ii + (u32)1)
            {
            s.appendFormat("shl.b32 %%gy, %%ty, 2;\nadd.u32 %%gy, %%gy, %%rbase;\nadd.u32 %%gy, %%gy, %u;\n"
                           "setp.lt.u32 %%q, %%gy, %%r1;\nmad.lo.u32 %%i, %%gy, %%yC, %%oC;\n", ParGemmGpu.lane(ii));
            for (u32 jj = (u32)0; jj < t; jj = jj + (u32)1)
                s.appendFormat("shl.b32 %%gx, %%tx, 2;\nadd.u32 %%gx, %%gx, %%cb0;\nadd.u32 %%gx, %%gx, %u;\n"
                               "setp.lt.u32 %%p, %%gx, %%W;\nand.pred %%p, %%p, %%q;\n"
                               "mad.lo.u32 %%ix, %%gx, %%xC, %%i;\nmul.wide.u32 %%ad, %%ix, %u;\nadd.u64 %%ad, %%ad, %%pC;\n"
                               "@%%p st.global.%s [%%ad], %%c%u;\n", ParGemmGpu.lane(jj), esz, ft, ii * t + jj);
            }
        s.appendCString("ret;\n}\n");
        return s;
        }

    // One step's loads into %ra and %rv, from k0 on (a register).
    static void ptxLoad(String* s, ParMMDesc* d, u8* k0)
        {
        u8* ft = d._esz == (u32)8 ? "f64" : "f32";
        u8* zero = d._esz == (u32)8 ? "0d0000000000000000" : "0f00000000";
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            s.appendFormat("mov.%s %%ra%u, %s;\nadd.u32 %%gk, %s, %%ak;\nsetp.lt.u32 %%p, %%gk, %%K;\nand.pred %%p, %%p, %%pr%u;\n"
                           "mad.lo.u32 %%ix, %%gk, %%kA, %%abase%u;\nmul.wide.u32 %%ad, %%ix, %u;\nadd.u64 %%ad, %%ad, %%pA;\n"
                           "@%%p ld.global.%s %%ra%u, [%%ad];\n", ft, q, zero, k0, q, q, d._esz, ft, q);
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            s.appendFormat("mov.%s %%rv%u, %s;\nadd.u32 %%gk, %s, %%bk;\nadd.u32 %%gk, %%gk, %u;\nsetp.lt.u32 %%p, %%gk, %%K;\n"
                           "and.pred %%p, %%p, %%pc;\nmad.lo.u32 %%ix, %%gk, %%kB, %%bbase;\nmul.wide.u32 %%ad, %%ix, %u;\n"
                           "add.u64 %%ad, %%ad, %%pB;\n@%%p ld.global.%s %%rv%u, [%%ad];\n", ft, q, zero, k0, d.ks() * q, d._esz, ft, q);
        }

    // Their stores into the workgroup buffer %buf.
    static void ptxStore(String* s, ParMMDesc* d, u32 aBuf, u32 bBuf, u32 aRow, u32 bRow)
        {
        u8* ft = d._esz == (u32)8 ? "f64" : "f32";
        s.appendFormat("mul.lo.u32 %%j, %%buf, %u;\nadd.u32 %%j, %%j, %%sa;\nmad.lo.u32 %%i, %%ak, %u, %%j;\n", aBuf, aRow);
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            s.appendFormat("mul.lo.u32 %%gy, %%arow%u, %u;\nadd.u32 %%gy, %%gy, %%i;\nst.shared.%s [%%gy], %%ra%u;\n", q, d._esz, ft, q);
        s.appendFormat("mul.lo.u32 %%j, %%buf, %u;\nadd.u32 %%j, %%j, %%sb;\nmul.lo.u32 %%i, %%bc, %u;\nadd.u32 %%j, %%j, %%i;\n",
                       bBuf, d._esz);
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            s.appendFormat("mad.lo.u32 %%i, %%bk, %u, %%j;\nst.shared.%s [%%i+%u], %%rv%u;\n", bRow, ft, q * d.ks() * bRow, q);
        }

    // ---- WGSL ------------------------------------------------------------

    // A scalar as a WGSL expression: the block object is an array<u32>; a
    // 64-bit field's low word holds the value (it fits 31 bits).
    static String* wgslScalar(ParMMDesc* d, u32 i)
        {
        if (d._kind[i] == (u32)0)
            return String.withFormat("%uu", d._val[i]);
        return String.withFormat("args[%u]", d._off[i] / (u32)4);
        }

    static String* wgsl(ParMMDesc* d, ParLayout* l)
        {
        u32 t = d._t;
        u32 bm = d.bm();
        u32 ap = d.ap();
        String* s = header(d._src);
        s.appendCString("\n@group(0) @binding(0) var<storage, read> args: array<u32>;\n"
                        "@group(0) @binding(1) var<storage, read> span: array<vec2<u32>, 3>;\n");
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            s.appendFormat("@group(0) @binding(%u) var<storage, read_write> b%u: array<f32>;\n", i + (u32)2, i);
        // Scalar arrays: a store to one lane of a vec4 by a computed index
        // becomes a read and a write of all four, and the threads that share
        // the vec4 race (Dawn on Metal).
        s.appendFormat("var<workgroup> As: array<f32, %u>;\nvar<workgroup> Bs: array<f32, %u>;\n",
                       (u32)2 * d._bk * ap, (u32)2 * d._bk * bm);
        s.appendCString("@compute @workgroup_size(256)\n"
                        "fn main(@builtin(local_invocation_index) tid: u32, @builtin(workgroup_id) wid: vec3<u32>) {\n");
        u8* names[12];
        names[0] = "W"; names[1] = "H"; names[2] = "K"; names[3] = "oA"; names[4] = "yA"; names[5] = "kA";
        names[6] = "oB"; names[7] = "kB"; names[8] = "xB"; names[9] = "oC"; names[10] = "yC"; names[11] = "xC";
        for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
            if (i != (u32)1)
                s.appendFormat("  let %s = %@;\n", names[i], wgslScalar(d, i));
        // The loader dispatches the workgroups in rows of 65535: the tile is
        // the linear workgroup number, split by the tiles across.
        s.appendFormat("  let g = wid.x + wid.y * 65535u;\n  let gxn = (W + %uu) / %uu;\n", bm - (u32)1, bm);
        s.appendFormat("  let r0 = span[0].x / W;\n  let r1 = span[1].x / W;\n  let tx = tid %% 16u;\n  let ty = tid / 16u;\n"
                       "  let rb = r0 + (g / gxn) * %uu;\n  let cb = (g %% gxn) * %uu;\n"
                       "  let ak = tid %% %uu;\n  let ar = tid / %uu;\n  let bc = tid %% %uu;\n  let bk = tid / %uu;\n",
                       bm, bm, d._bk, d._bk, bm, bm);
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            s.appendFormat("  let aok%u = rb + ar + %uu < r1;\n  let abase%u = oA + (rb + ar + %uu) * yA;\n"
                           "  var ra%u = 0.0f;\n  var rv%u = 0.0f;\n", q, d.rs() * q, q, d.rs() * q, q, q);
        s.appendCString("  let bok = cb + bc < W;\n  let bbase = oB + (cb + bc) * xB;\n");
        // WGSL lets an implementation fuse a multiply and an add, and Chrome
        // on a Mac also regrouped a chain of adds. So under accuracy each
        // product and each running sum passes through an integer XOR with z,
        // a 0 the compiler cannot see is 0 (K is never 2^32 - 1): the product
        // is rounded on its own, and each add takes the sum before it, in k
        // order.
        if (!d._fast)
            s.appendCString("  let z = select(0u, 1u, K == 4294967295u);\n");
        for (u32 n = (u32)0; n < t * t; n = n + (u32)1)
            s.appendFormat("  var c%u = 0.0f;\n", n);
        ParGemmGpu.wgslLoad(s, d, "0u", "  ");
        ParGemmGpu.wgslStore(s, d, "0u", "  ");
        s.appendFormat("  workgroupBarrier();\n  var k0 = 0u;\n  var buf = 0u;\n  loop {\n"
                       "    let nk = k0 + %uu;\n    let more = nk < K;\n    if (more) {\n", d._bk);
        ParGemmGpu.wgslLoad(s, d, "nk", "      ");
        s.appendFormat("    }\n    let ab = buf * %uu + ty * 4u;\n    let bb = buf * %uu + tx * 4u;\n", d._bk * ap, d._bk * bm);
        for (u32 kk = (u32)0; kk < d._bk; kk = kk + (u32)1)
            {
            s.appendCString("    {\n");
            for (u32 i = (u32)0; i < t; i = i + (u32)1)
                s.appendFormat("      let a%u = As[ab + %uu];\n      let b%u = Bs[bb + %uu];\n",
                               i, kk * ap + ParGemmGpu.lane(i), i, kk * bm + ParGemmGpu.lane(i));
            for (u32 i = (u32)0; i < t; i = i + (u32)1)
                for (u32 qj = (u32)0; qj < t; qj = qj + (u32)1)
                    {
                    u32 j = i % (u32)2 == (u32)0 ? qj : t - (u32)1 - qj;
                    u32 c = i * t + j;
                    String* av = String.withFormat("a%u", i);
                    String* bv = String.withFormat("b%u", j);
                    if (d._fast)
                        s.appendFormat("      c%u = fma(%@, %@, c%u);\n", c, av, bv, c);
                    else
                        s.appendFormat("      { let p = bitcast<f32>(bitcast<u32>(%@ * %@) ^ z); c%u = bitcast<f32>(bitcast<u32>(c%u + p) ^ z); }\n",
                                       av, bv, c, c);
                    }
            s.appendCString("    }\n");
            }
        s.appendCString("    if (!more) { break; }\n    buf = buf ^ 1u;\n");
        ParGemmGpu.wgslStore(s, d, "buf", "    ");
        s.appendCString("    workgroupBarrier();\n    k0 = nk;\n  }\n");
        for (u32 i = (u32)0; i < t; i = i + (u32)1)
            {
            s.appendFormat("  {\n    let y = rb + ty * 4u + %uu;\n    if (y < r1) {\n", ParGemmGpu.lane(i));
            for (u32 j = (u32)0; j < t; j = j + (u32)1)
                s.appendFormat("      { let x = cb + tx * 4u + %uu; if (x < W) { b%d[oC + y * yC + x * xC] = c%u; } }\n",
                               ParGemmGpu.lane(j), d._ic, i * t + j);
            s.appendCString("    }\n  }\n");
            }
        s.appendCString("}\n");
        return s;
        }

    // The skinny kernel's row form in WGSL (WebGPU), as mslSkinnyRows: for B
    // contiguous along k (f32, or bf16 or f16 widened exactly as it is read),
    // each of a workgroup's 256 invocations owns a column and reads its row of
    // B, A's rows shared through the cache; one loop for
    // one row, one for up to PAR_SKINNY_ROWS (a row past `rows` reads the
    // last real row and is not stored). The workgroups come in rows of 65535
    // (the loader), numbered as the tiles'. Each element is the k-ordered
    // chain from +0.0: under accuracy each product and each running sum
    // passes through an XOR with z, a 0 the compiler cannot see is 0, as the
    // tiles' (a browser may fuse or regroup); fma for a block whose goal is
    // speed.
    static String* wgslSkinnyRows(ParMMDesc* d, ParLayout* l)
        {
        u32 R = (u32)PAR_SKINNY_ROWS;
        String* s = header(d._src);
        ParGemmGpu.wgslBuffers(s, d, l);
        s.appendCString("@compute @workgroup_size(256)\n"
                        "fn main(@builtin(local_invocation_index) tid: u32, @builtin(workgroup_id) wid: vec3<u32>) {\n");
        u8* names[12];
        names[0] = "W"; names[1] = "H"; names[2] = "K"; names[3] = "oA"; names[4] = "yA"; names[5] = "kA";
        names[6] = "oB"; names[7] = "kB"; names[8] = "xB"; names[9] = "oC"; names[10] = "yC"; names[11] = "xC";
        for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
            if (i != (u32)1)
                s.appendFormat("  let %s = %@;\n", names[i], wgslScalar(d, i));
        s.appendCString("  let x = (wid.x + wid.y * 65535u) * 256u + tid;\n  if (x >= W) { return; }\n"
                        "  let r0 = span[0].x / W;\n  let rows = span[1].x / W - r0;\n  let bb = oB + x * xB;\n");
        if (!d._fast)
            s.appendCString("  let z = select(0u, 1u, K == 4294967295u);\n");
        // One row.
        s.appendFormat("  if (rows == 1u) {\n    let a0 = oA + r0 * yA;\n    var c0 = 0.0f;\n"
                       "    for (var k = 0u; k < K; k = k + 1u) {\n      let a = b%d[a0 + k * kA];\n      let b = bv(bb + k);\n      ",
                       d._ia);
        if (d._fast)
            s.appendCString("c0 = fma(a, b, c0);\n");
        else
            s.appendCString("{ let p = bitcast<f32>(bitcast<u32>(a * b) ^ z); c0 = bitcast<f32>(bitcast<u32>(c0 + p) ^ z); }\n");
        s.appendFormat("    }\n    b%d[oC + r0 * yC + x * xC] = c0;\n    return;\n  }\n  let rl = rows - 1u;\n", d._ic);
        // Up to R rows.
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("  let a%u = oA + (r0 + min(%uu, rl)) * yA;\n  var c%u = 0.0f;\n", y, y, y);
        s.appendCString("  for (var k = 0u; k < K; k = k + 1u) {\n    let b = bv(bb + k);\n");
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            {
            s.appendFormat("    { let a = b%d[a%u + k * kA]; ", d._ia, y);
            if (d._fast)
                s.appendFormat("c%u = fma(a, b, c%u); }\n", y, y);
            else
                s.appendFormat("let p = bitcast<f32>(bitcast<u32>(a * b) ^ z); c%u = bitcast<f32>(bitcast<u32>(c%u + p) ^ z); }\n", y, y);
            }
        s.appendCString("  }\n");
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("  if (%uu < rows) { b%d[oC + (r0 + %uu) * yC + x * xC] = c%u; }\n", y, d._ic, y, y);
        s.appendCString("}\n");
        return s;
        }

    // The bindings of a WGSL matrix kernel, and bv(e), B's element e as f32:
    // an f32, or a 16-bit one read a u32 word at a time and widened exactly
    // in integer operations (an f16 subnormal, infinity or NaN too).
    static void wgslBuffers(String* s, ParMMDesc* d, ParLayout* l)
        {
        s.appendCString("\n@group(0) @binding(0) var<storage, read> args: array<u32>;\n"
                        "@group(0) @binding(1) var<storage, read> span: array<vec2<u32>, 3>;\n");
        for (u32 i = (u32)0; i < l.nbuf; i = i + (u32)1)
            s.appendFormat("@group(0) @binding(%u) var<storage, read_write> b%u: array<%s>;\n", i + (u32)2, i,
                           i == d._ib && !d.plainB() ? "u32" : "f32");
        // B's element e: an f32, or a 16-bit one read a u32 word at a time and
        // widened exactly in integer operations (an f16 subnormal too).
        if (d.plainB())
            s.appendFormat("fn bv(e: u32) -> f32 { return b%d[e]; }\n", d._ib);
        else
            s.appendFormat("fn bh(e: u32) -> u32 { return (b%d[e >> 1u] >> ((e & 1u) * 16u)) & 0xffffu; }\n", d._ib);
        if (d._bt == (u32)1)
            s.appendCString("fn bv(e: u32) -> f32 { return bitcast<f32>(bh(e) << 16u); }\n");
        if (d._bt == (u32)2)
            s.appendCString("fn bv(e: u32) -> f32 {\n  let h = bh(e);\n  let sg = (h & 0x8000u) << 16u;\n"
                            "  let ex = (h >> 10u) & 0x1fu;\n  var m = h & 0x3ffu;\n"
                            "  if (ex == 0x1fu) { return bitcast<f32>(sg | 0x7f800000u | (m << 13u)); }\n"
                            "  if (ex != 0u) { return bitcast<f32>(sg | ((ex + 112u) << 23u) | (m << 13u)); }\n"
                            "  if (m == 0u) { return bitcast<f32>(sg); }\n  var eb = 113u;\n"
                            "  loop { if ((m & 0x400u) != 0u) { break; } m = m << 1u; eb = eb - 1u; }\n"
                            "  return bitcast<f32>(sg | (eb << 23u) | ((m & 0x3ffu) << 13u));\n}\n");
        }

    // The lanes form in WGSL (WebGPU), as mslLanes: skinnyW's speed order for
    // B contiguous along k. A workgroup of 256 is 4 columns of 64 lanes; lane
    // l sums, for each of up to PAR_SKINNY_ROWS rows, the products whose k is
    // l modulo 64 below kb (the last whole 64), then the product at kb + l
    // where that is below K; the partials go to workgroup memory, and lane y
    // adds row y's 64 in lane order from +0.0. Every product and sum passes
    // through an XOR with z, a 0 the compiler cannot see is 0, so a browser
    // can neither fuse nor regroup them. A row past `rows` reads the last
    // real row and is not stored; a column past W reads the last. The
    // workgroups come in rows of 65535 (the loader), numbered as the tiles'.
    // Nothing returns before the barrier.
    static String* wgslLanes(ParMMDesc* d, ParLayout* l)
        {
        u32 R = (u32)PAR_SKINNY_ROWS;
        String* s = header(d._src);
        ParGemmGpu.wgslBuffers(s, d, l);
        s.appendFormat("var<workgroup> part: array<f32, %u>;\n", (u32)4 * R * (u32)64);
        s.appendCString("@compute @workgroup_size(256)\n"
                        "fn main(@builtin(local_invocation_index) tid: u32, @builtin(workgroup_id) wid: vec3<u32>) {\n");
        u8* names[12];
        names[0] = "W"; names[1] = "H"; names[2] = "K"; names[3] = "oA"; names[4] = "yA"; names[5] = "kA";
        names[6] = "oB"; names[7] = "kB"; names[8] = "xB"; names[9] = "oC"; names[10] = "yC"; names[11] = "xC";
        for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
            if (i != (u32)1)
                s.appendFormat("  let %s = %@;\n", names[i], wgslScalar(d, i));
        s.appendCString("  let z = select(0u, 1u, K == 4294967295u);\n"
                        "  let r0 = span[0].x / W;\n  let rows = span[1].x / W - r0;\n  let rl = rows - 1u;\n"
                        "  let c = tid / 64u;\n  let ln = tid % 64u;\n"
                        "  let x = (wid.x + wid.y * 65535u) * 4u + c;\n  let bx = oB + min(x, W - 1u) * xB;\n"
                        "  let kb = K - K % 64u;\n");
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("  let a%u = oA + (r0 + min(%uu, rl)) * yA;\n  var s%u = 0.0f;\n", y, y, y);
        s.appendCString("  for (var j = 0u; j < kb; j = j + 64u) {\n    let k = j + ln;\n    let b = bv(bx + k);\n");
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("    { let p = bitcast<f32>(bitcast<u32>(b%d[a%u + k * kA] * b) ^ z); s%u = bitcast<f32>(bitcast<u32>(s%u + p) ^ z); }\n",
                           d._ia, y, y, y);
        s.appendCString("  }\n  if (kb + ln < K) {\n    let k = kb + ln;\n    let b = bv(bx + k);\n");
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("    { let p = bitcast<f32>(bitcast<u32>(b%d[a%u + k * kA] * b) ^ z); s%u = bitcast<f32>(bitcast<u32>(s%u + p) ^ z); }\n",
                           d._ia, y, y, y);
        s.appendCString("  }\n");
        for (u32 y = (u32)0; y < R; y = y + (u32)1)
            s.appendFormat("  part[(c * %uu + %uu) * 64u + ln] = s%u;\n", R, y, y);
        s.appendFormat("  workgroupBarrier();\n"
                       "  if (ln < rows && x < W) {\n    var t = 0.0f;\n"
                       "    for (var i = 0u; i < 64u; i = i + 1u) { t = bitcast<f32>(bitcast<u32>(t + part[(c * %uu + ln) * 64u + i]) ^ z); }\n"
                       "    b%d[oC + (r0 + ln) * yC + x * xC] = t;\n  }\n}\n", R, d._ic);
        return s;
        }

    static void wgslLoad(String* s, ParMMDesc* d, u8* k0, u8* ind)
        {
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            s.appendFormat("%sra%u = 0.0f;\n%sif (aok%u && %s + ak < K) { ra%u = b%d[abase%u + (%s + ak) * kA]; }\n",
                           ind, q, ind, q, k0, q, d._ia, q, k0);
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            s.appendFormat("%srv%u = 0.0f;\n%sif (bok && %s + bk + %uu < K) { rv%u = b%d[bbase + (%s + bk + %uu) * kB]; }\n",
                           ind, q, ind, k0, d.ks() * q, q, d._ib, k0, d.ks() * q);
        }

    static void wgslStore(String* s, ParMMDesc* d, u8* buf, u8* ind)
        {
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            s.appendFormat("%sAs[%s * %uu + ak * %uu + ar + %uu] = ra%u;\n",
                           ind, buf, d._bk * d.ap(), d.ap(), d.rs() * q, q);
        for (u32 q = (u32)0; q < d.la(); q = q + (u32)1)
            s.appendFormat("%sBs[%s * %uu + (bk + %uu) * %uu + bc] = rv%u;\n",
                           ind, buf, d._bk * d.bm(), d.ks() * q, d.bm(), q);
        }
    }

#if ARCH_wasm32
// WebGPU's matrix kernels (ParWebGpu's gParWebGpuMM): the tiles, or the
// skinny kernel for few rows, over the block's own bindings in workgroups of
// 256.
class ParWebGpuTiles : ParWebGpuMM
    {
    static void install(void)
        {
        if (gParWebGpuMM == (Object*)0)
            gParWebGpuMM = (Object*)new ParWebGpuTiles();
        }

    u8* kernel(ParChunk* proto, u8* src, ParLayout* l, u8* obj, i64 lo, i64 hi, u32* groups)
        {
        ParMMDesc* mm = ParGemmGpu.descOf(src);
        if (mm == (ParMMDesc*)0 || !ParGemmGpu.fits(mm, l, obj, lo, hi, (u32)4, (u32)4))
            return (u8*)0;
        u8* w = ParGemmGpu.kernel(mm, "wgsl", l);
        if (w == (u8*)0)
            return (u8*)0;
        *groups = mm._gx * mm._gy;
        ParGemmGpu.report(proto, mm);
        return w;
        }
    }
#endif
