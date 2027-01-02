//
//  XTParser+TensorKernels.m
//  xcc
//
//  The kernels of tensor expressions. Sema reads an element-wise tensor
//  expression (`a * b + c`, `Math.sqrt(t)`, a cast, `t[.., ..] = x`, `t +=
//  u`) as one tree and writes it as a signature; the driver starts again
//  with the signatures, and the parse writes each one's kernel here, after
//  the tensor classes, in the file `<tensor>`:
//
//    new <tree>            a new tensor of the broadcast shape
//    set:<E>:<R> <tree>    written into a tensor<E, R> (a view, or the
//                          target of a compound assignment, read as `d`)
//
//  The tree is in prefix order, one token for each node:
//
//    t:<E>:<R>             an operand tensor<E, R>
//    s:<E>                 a scalar operand of type E
//    u:<k>                 operand k again (a name the expression reads
//                          twice), no operand of its own
//    d                     the destination's own element
//    + - * / % :<E>        arithmetic in E
//    < <= > >= == != :<E>  a comparison in E, giving bool
//    neg:<E>  cast:<E>     unary minus in E, a conversion to E
//    fn:<name>:<E>         a Math function in E (pow takes two)
//
//  A kernel is a function `__tk_<hash>` and the block class `__tkc_<hash>`
//  it runs, a ParChunk as a CPU par block's is: its run() computes elements
//  [lo, hi) of the result (or rows of it), each from the operands' elements
//  at its position, once. A contiguous result whose operands are all
//  contiguous with its shape is one flat loop; any other is a loop nest over
//  base, offset and strides, a broadcast dimension having stride 0. The
//  names hash the signature (FNV-1a, 64 bits), so a kernel two modules both
//  write is the same function. Mirrored in the port's parser, text for text.
//

#import "XTParser.h"
#import "XTParser+Private.h"

@implementation XTParser (TensorKernels)

// An element type as the source writes it: `f8$e5m2` is `f8:pack(e5m2)`.
static NSString* XTKSource(NSString* e)
    {
    NSArray<NSString*>* parts = [e componentsSeparatedByString:@"$"];
    if (parts.count < 2)
        return e;
    if (parts.count == 2)
        return [NSString stringWithFormat:@"%@:pack(%@)", parts[0], parts[1]];
    return [NSString stringWithFormat:@"%@:pack(%@, %@)", parts[0], parts[1], parts[2]];
    }

// A pointer to elements of e, as a field or local is declared.
static NSString* XTKPtr(NSString* e)
    {
    return [e isEqualToString:@"f4"] ? @"f4[]" : [XTKSource(e) stringByAppendingString:@"*"];
    }

// The same, `simd:`: the par blocks' buffers are a storage's elements,
// page-aligned, so a GPU runtime knows their size on every target (wasm32
// counts a heap block's bytes only for a `simd:` pointer).
static NSString* XTKSimdPtr(NSString* e)
    {
    return [@"simd: " stringByAppendingString:XTKPtr(e)];
    }

static NSString* XTKClass(NSString* e, NSInteger r)
    {
    return [NSString stringWithFormat:@"__tensor_%@_%ld", [e stringByReplacingOccurrencesOfString:@"$" withString:@"_"],
                                      (long)r];
    }

// The part of a token after its first `:`, and the part after that.
static NSString* XTKAfter(NSString* tok, NSUInteger n)
    {
    NSArray<NSString*>* parts = [tok componentsSeparatedByString:@":"];
    return n < parts.count ? parts[n] : @"";
    }

+ (NSString*)tensorKernelName:(NSString*)sig
    {
    uint64_t h = 14695981039346656037ULL;
    const char* s = sig.UTF8String;
    for (; *s; s++)
        {
        h ^= (uint8_t)*s;
        h *= 1099511628211ULL;
        }
    return [NSString stringWithFormat:@"%016llx", (unsigned long long)h];
    }

// The operands: kind ('t', 's'), element type and rank, in order.
static void XTKLeaves(NSArray<NSString*>* tk, NSMutableArray<NSString*>* kind, NSMutableArray<NSString*>* elem,
                      NSMutableArray<NSNumber*>* rank)
    {
    for (NSUInteger i = 1; i < tk.count; i++)
        {
        NSString* t = tk[i];
        if ([t hasPrefix:@"t:"])
            {
            [kind addObject:@"t"];
            [elem addObject:XTKAfter(t, 1)];
            [rank addObject:@(XTKAfter(t, 2).integerValue)];
            }
        else if ([t hasPrefix:@"s:"])
            {
            [kind addObject:@"s"];
            [elem addObject:XTKAfter(t, 1)];
            [rank addObject:@0];
            }
        }
    }

+ (NSArray<NSString*>*)tensorKernelClasses:(NSString*)sig
    {
    if ([sig hasPrefix:@"mm:"] && XTKIsPair(XTKAfter(sig, 1)))
        {
        // An int8 or bf16 product: its result's class, then its operands'.
        NSString* p = XTKAfter(sig, 1);
        if ([p isEqualToString:@"bf16"])
            return @[ @"__tensor_f32_2", @"__tensor_bf16_2" ];
        NSString* ca = [p characterAtIndex:0] == 's' ? @"__tensor_i8_2" : @"__tensor_u8_2";
        NSString* cb = [p characterAtIndex:2] == 's' ? @"__tensor_i8_2" : @"__tensor_u8_2";
        return [ca isEqualToString:cb] ? @[ @"__tensor_i32_2", ca ] : @[ @"__tensor_i32_2", ca, cb ];
        }
    if ([sig hasPrefix:@"mm:"])
        return @[ XTKClass(XTKAfter(sig, 1), 2) ];
    NSArray<NSString*>* tk = [sig componentsSeparatedByString:@" "];
    NSMutableArray<NSString*>* kind = [NSMutableArray array];
    NSMutableArray<NSString*>* elem = [NSMutableArray array];
    NSMutableArray<NSNumber*>* rank = [NSMutableArray array];
    XTKLeaves(tk, kind, elem, rank);
    NSMutableArray<NSString*>* out = [NSMutableArray array];
    NSInteger R = 0;
    for (NSNumber* r in rank)
        R = MAX(R, r.integerValue);
    NSString* er = nil;
    if ([tk[0] hasPrefix:@"set:"])
        {
        er = XTKAfter(tk[0], 1);
        R = XTKAfter(tk[0], 2).integerValue;
        }
    else
        {
        // The root's type: a comparison gives bool, any other node its own.
        NSString* root = tk.count > 1 ? tk[1] : @"";
        NSString* op = XTKAfter(root, 0);
        BOOL cmp = [@[ @"<", @"<=", @">", @">=", @"==", @"!=" ] containsObject:op];
        er = cmp ? @"bool" : [op isEqualToString:@"fn"] ? XTKAfter(root, 2) : XTKAfter(root, 1);
        }
    [out addObject:XTKClass(er, R)];
    for (NSUInteger i = 0; i < kind.count; i++)
        if ([kind[i] isEqualToString:@"t"])
            {
            NSString* c = XTKClass(elem[i], rank[i].integerValue);
            if (![out containsObject:c])
                [out addObject:c];
            }
    return out;
    }

/****************************************************************************\
|* The generator's state: the tokens, the operand count so far, R, the
|* destination's element type, and the mode: 0 the flat loop (index `i`), 1
|* the innermost level of the loop nest (indices `j<k>`).
\****************************************************************************/
typedef struct
    {
    __unsafe_unretained NSArray<NSString*>* tk;
    __unsafe_unretained NSArray<NSString*>* kind;
    __unsafe_unretained NSArray<NSString*>* elem;
    __unsafe_unretained NSArray<NSNumber*>* rank;
    NSUInteger pos;
    NSUInteger leaf;
    NSInteger R;
    __unsafe_unretained NSString* er;
    int mode;
    // Modes 2 and 3 (a par block's item `i`, flat or decomposed into `j<k>`):
    // the destination's own element read from rb (in place) or eb (into a
    // temporary).
    BOOL fromEb;
    // Mode 4 (a block-scaled kernel, XTKMxSource): each operand's element at
    // `x<i><sfx>` (an mx operand's scale at `y<i><sfx>`), and the
    // destination's own element as `dread`.
    __unsafe_unretained NSString* sfx;
    __unsafe_unretained NSString* dread;
    __unsafe_unretained NSString* dtype;
    // A subtree the expression computes twice, once (XTKExpr): `share` 1
    // records each subtree's canonical form from its position (a first
    // walk), 2 gives each repeated one holding a Math function a local in
    // `lets`, written before the element's assignment.
    int share;
    __unsafe_unretained NSMutableDictionary<NSNumber*, NSArray*>* at;      // position -> @[key, end, leaf end, type]
    __unsafe_unretained NSCountedSet<NSString*>* keys;
    __unsafe_unretained NSMutableDictionary<NSString*, NSString*>* local;  // key -> its local
    __unsafe_unretained NSMutableString* lets;
    } XTKGen;

// A block-scaled element name (`mx$f4$32`, `mx$f8$e5m2$16$a0`, XTParser+Tensors.m):
// its element type (`f4`, `f8$e5m2`), block length, and axis (-1 for the
// last); NO for any other name.
static BOOL XTKMxInfo(NSString* e, NSString* _Nullable* _Nullable elem, NSInteger* b, NSInteger* axis)
    {
    if (![e hasPrefix:@"mx$"])
        return NO;
    NSArray<NSString*>* parts = [e componentsSeparatedByString:@"$"];
    NSInteger last = (NSInteger)parts.count - 1;
    *axis = -1;
    // A tile-scaled name, `mx$<E>$<R>x<C>$s<S>`: its element type; the
    // block length is the tile's columns.
    if ([parts[(NSUInteger)last] hasPrefix:@"s"])
        {
        NSArray<NSString*>* rc = [parts[(NSUInteger)last - 1] componentsSeparatedByString:@"x"];
        *b = rc.lastObject.integerValue;
        if (elem)
            *elem = [[parts subarrayWithRange:NSMakeRange(1, (NSUInteger)last - 2)] componentsJoinedByString:@"$"];
        return YES;
        }
    if ([parts[(NSUInteger)last] hasPrefix:@"a"])
        {
        *axis = [parts[(NSUInteger)last] substringFromIndex:1].integerValue;
        last--;
        }
    *b = parts[(NSUInteger)last].integerValue;
    if (elem)
        *elem = [[parts subarrayWithRange:NSMakeRange(1, (NSUInteger)last - 1)] componentsJoinedByString:@"$"];
    return YES;
    }

// A tile-scaled element name's tile rows and columns and scale code
// (TensorStorage.xc's: 0 e8m0, 1 bf16, 2 f16, 3 f32); NO for any other.
static BOOL XTKMxTile(NSString* e, NSInteger* tr, NSInteger* tc, NSInteger* sc)
    {
    NSArray<NSString*>* parts = [e componentsSeparatedByString:@"$"];
    if (![e hasPrefix:@"mx$"] || parts.count < 4 || ![parts.lastObject hasPrefix:@"s"])
        return NO;
    NSArray<NSString*>* rc = [parts[parts.count - 2] componentsSeparatedByString:@"x"];
    *tr = rc.firstObject.integerValue;
    *tc = rc.lastObject.integerValue;
    NSUInteger k = [@[ @"se8m0", @"sbf16", @"sf16", @"sf32" ] indexOfObject:parts.lastObject];
    *sc = k == NSNotFound ? 0 : (NSInteger)k;
    return YES;
    }

// The integer type a tile-scaled operand's scales are read as.
static NSString* XTKScaleInt(NSInteger sc)
    {
    return sc == 0 ? @"u8" : sc == 3 ? @"u32" : @"u16";
    }

// The element format's code (TensorStorage.xc): 0 E4M3, 1 E5M2, 2 E2M1, 3
// MXINT8.
static NSInteger XTKMxCode(NSString* e)
    {
    NSString* el = nil;
    NSInteger b = 0, axis = 0;
    XTKMxInfo(e, &el, &b, &axis);
    if ([el isEqualToString:@"f8$e5m2"])
        return 1;
    if ([el isEqualToString:@"f4"])
        return 2;
    if ([el isEqualToString:@"i8"])
        return 3;
    return 0;
    }

// `base + j0 * <st>0 + ... + j<R-1> * <st><R-1>`: an element's index at a
// decomposed item.
static NSString* XTKSum(NSString* base, NSString* st, NSInteger R)
    {
    NSMutableString* s = [NSMutableString stringWithString:base];
    for (NSInteger k = 0; k < R; k++)
        [s appendFormat:@" + j%ld * %@%ld", (long)k, st, (long)k];
    return s;
    }

// `text`, of type `from`, as a value of type `to`. An element of a
// block-scaled operand (`mx`, mode 4) is a call that gives its value in f32,
// or with `64` after its name, in f64.
static NSString* XTKAs(NSString* text, NSString* from, NSString* to)
    {
    if ([from isEqualToString:@"mx"])
        {
        if ([to isEqualToString:@"f64"])
            {
            NSRange p = [text rangeOfString:@"("];
            return [NSString stringWithFormat:@"%@64%@", [text substringToIndex:p.location], [text substringFromIndex:p.location]];
            }
        from = @"f32";
        }
    if ([from isEqualToString:to])
        return text;
    return [NSString stringWithFormat:@"((%@)(%@))", XTKSource(to), text];
    }

static BOOL XTKWide(NSString* e)
    {
    return [e isEqualToString:@"f32"] || [e isEqualToString:@"f64"];
    }

// The index of an operand's (or the destination's) element at the innermost
// level: `base` its index at the level outside, or its offset at rank 1.
static NSString* XTKInner(NSString* outer, NSString* stride, NSInteger R)
    {
    return [NSString stringWithFormat:@"%@ + j%ld * %@", outer, (long)(R - 1), stride];
    }

static NSString* XTKExpr(XTKGen* g, NSString** type);

// The subtree at g->pos, as XTKExpr writes it.
static NSString* XTKNode(XTKGen* g, NSString** type)
    {
    NSString* t = g->pos < g->tk.count ? g->tk[g->pos] : @"";
    g->pos++;
    NSInteger R = g->R;
    if ([t hasPrefix:@"t:"] || [t hasPrefix:@"s:"] || [t hasPrefix:@"u:"])
        {
        NSUInteger i = [t hasPrefix:@"u:"] ? (NSUInteger)XTKAfter(t, 1).integerValue : g->leaf++;
        NSString* e = g->elem[i];
        *type = e;
        if ([g->kind[i] isEqualToString:@"s"])
            return [NSString stringWithFormat:@"v%lu", (unsigned long)i];
        if (g->mode == 4)
            {
            if (![e hasPrefix:@"mx$"])
                return [NSString stringWithFormat:@"b%lu[x%lu%@]", (unsigned long)i, (unsigned long)i, g->sfx];
            *type = @"mx";
            NSInteger tr = 0, tc = 0, sc = 0;
            if (XTKMxTile(e, &tr, &tc, &sc) && sc != 0)
                return [NSString stringWithFormat:@"_xt_mxk_tv((f32)b%lu[x%lu%@], (u32)c%lu[y%lu%@], %ld, %d)", (unsigned long)i,
                                                  (unsigned long)i, g->sfx, (unsigned long)i, (unsigned long)i, g->sfx, (long)sc,
                                                  XTKMxCode(e) == 3 ? -6 : 0];
            return [NSString stringWithFormat:@"_xt_mxk_v((f32)b%lu[x%lu%@], (u32)c%lu[y%lu%@], %d)", (unsigned long)i, (unsigned long)i,
                                              g->sfx, (unsigned long)i, (unsigned long)i, g->sfx, XTKMxCode(e) == 3 ? -6 : 0];
            }
        BOOL f4 = [e isEqualToString:@"f4"];
        if (g->mode == 2)
            return [NSString stringWithFormat:@"b%lu[o%lu + i]", (unsigned long)i, (unsigned long)i];
        if (g->mode == 3)
            return [NSString stringWithFormat:@"b%lu[%@]", (unsigned long)i,
                                              XTKSum([NSString stringWithFormat:@"o%lu", (unsigned long)i],
                                                     [NSString stringWithFormat:@"s%lu_", (unsigned long)i], R)];
        if (g->mode == 0)
            return f4 ? [NSString stringWithFormat:@"b%lu[o%lu + (u64)i]", (unsigned long)i, (unsigned long)i]
                      : [NSString stringWithFormat:@"q%lu[i]", (unsigned long)i];
        NSString* outer = R == 1 ? [NSString stringWithFormat:@"o%lu", (unsigned long)i]
                                 : [NSString stringWithFormat:@"a%lu_%ld", (unsigned long)i, (long)(R - 2)];
        NSString* st = [NSString stringWithFormat:@"s%lu_%ld", (unsigned long)i, (long)(R - 1)];
        return [NSString stringWithFormat:@"b%lu[%@]", (unsigned long)i, XTKInner(outer, st, R)];
        }
    if ([t isEqualToString:@"d"])
        {
        if (g->mode == 4)
            {
            *type = g->dtype;
            return g->dread;
            }
        *type = g->er;
        BOOL f4 = [g->er isEqualToString:@"f4"];
        NSString* d = g->fromEb ? @"e" : @"r";
        if (g->mode == 2)
            return [NSString stringWithFormat:@"%@b[%@o + i]", d, d];
        if (g->mode == 3)
            return [NSString stringWithFormat:@"%@b[%@]", d, XTKSum([d stringByAppendingString:@"o"], [d stringByAppendingString:@"s"], R)];
        if (g->mode == 0)
            return f4 ? @"eb[eo + (u64)i]" : @"pe[i]";
        NSString* outer = R == 1 ? @"eo" : [NSString stringWithFormat:@"e%ld", (long)(R - 2)];
        return [NSString stringWithFormat:@"eb[%@]", XTKInner(outer, [NSString stringWithFormat:@"es%ld", (long)(R - 1)], R)];
        }
    NSString* op = XTKAfter(t, 0);
    if ([op isEqualToString:@"neg"])
        {
        NSString* E = XTKAfter(t, 1);
        NSString* xt = nil;
        NSString* x = XTKExpr(g, &xt);
        *type = E;
        return [NSString stringWithFormat:@"(-%@)", XTKAs(x, xt, E)];
        }
    if ([op isEqualToString:@"cast"])
        {
        NSString* E = XTKAfter(t, 1);
        NSString* xt = nil;
        NSString* x = XTKExpr(g, &xt);
        *type = E;
        if ([xt isEqualToString:@"mx"])
            return [XTKAs(x, xt, E) isEqualToString:x] ? [NSString stringWithFormat:@"((%@)(%@))", XTKSource(E), x] : XTKAs(x, xt, E);
        return [NSString stringWithFormat:@"((%@)(%@))", XTKSource(E), x];
        }
    if ([op isEqualToString:@"fn"])
        {
        NSString* name = XTKAfter(t, 1);
        NSString* E = XTKAfter(t, 2);
        NSString* xt = nil;
        NSString* x = XTKExpr(g, &xt);
        NSString* y = nil;
        NSString* yt = nil;
        if ([name isEqualToString:@"pow"])
            y = XTKExpr(g, &yt);
        *type = E;
        BOOL direct = XTKWide(E) || [E hasPrefix:@"i"];
        NSString* via = direct ? E : @"f32";
        NSString* call = y ? [NSString stringWithFormat:@"Math.%@(%@, %@)", name, XTKAs(x, xt, via), XTKAs(y, yt, via)]
                           : [NSString stringWithFormat:@"Math.%@(%@)", name, XTKAs(x, xt, via)];
        return direct ? call : [NSString stringWithFormat:@"((%@)%@)", XTKSource(E), call];
        }
    // A binary operator: arithmetic in E, or a comparison in E giving bool.
    NSString* E = XTKAfter(t, 1);
    NSString* lt = nil;
    NSString* rt = nil;
    NSString* l = XTKExpr(g, &lt);
    NSString* r = XTKExpr(g, &rt);
    BOOL cmp = [@[ @"<", @"<=", @">", @">=", @"==", @"!=" ] containsObject:op];
    *type = cmp ? @"bool" : E;
    return [NSString stringWithFormat:@"(%@ %@ %@)", XTKAs(l, lt, E), op, XTKAs(r, rt, E)];
    }

// The value of the subtree at g->pos. A subtree written twice with the same
// operands (its canonical form: its tokens, each operand by its index) and
// holding a Math function is computed once, into a local `c<n>` in g->lets,
// and read from it after: the tree's operations, in their order, once each.
static NSString* XTKExpr(XTKGen* g, NSString** type)
    {
    NSUInteger p = g->pos;
    NSUInteger l0 = g->leaf;
    if (g->share == 2)
        {
        NSArray* rec = g->at[@(p)];
        NSString* key = rec ? rec[0] : nil;
        if (key && [g->keys countForObject:key] > 1 && [key rangeOfString:@"fn:"].location != NSNotFound &&
            ![rec[3] isEqualToString:@"mx"])
            {
            NSString* have = g->local[key];
            if (have)
                {
                g->pos = [rec[1] unsignedIntegerValue];
                g->leaf = [rec[2] unsignedIntegerValue];
                *type = rec[3];
                return have;
                }
            NSString* text = XTKNode(g, type);
            NSString* name = [NSString stringWithFormat:@"c%lu", (unsigned long)g->local.count];
            [g->lets appendFormat:@"%@ %@ = %@;\n", XTKSource(*type), name, text];
            g->local[key] = name;
            return name;
            }
        return XTKNode(g, type);
        }
    NSString* text = XTKNode(g, type);
    if (g->share == 1)
        {
        NSMutableString* key = [NSMutableString string];
        NSUInteger leaf = l0;
        for (NSUInteger q = p; q < g->pos && q < g->tk.count; q++)
            {
            NSString* tok = g->tk[q];
            if ([tok hasPrefix:@"t:"] || [tok hasPrefix:@"s:"])
                [key appendFormat:@"L%lu ", (unsigned long)leaf++];
            else if ([tok hasPrefix:@"u:"])
                [key appendFormat:@"L%@ ", XTKAfter(tok, 1)];
            else
                [key appendFormat:@"%@ ", tok];
            }
        g->at[@(p)] = @[ key, @(g->pos), @(g->leaf), *type ?: @"" ];
        [g->keys addObject:key];
        }
    return text;
    }

+ (NSString*)tensorChunkKernelSource:(NSString*)sig
    {
    NSArray<NSString*>* tk = [sig componentsSeparatedByString:@" "];
    NSMutableArray<NSString*>* kind = [NSMutableArray array];
    NSMutableArray<NSString*>* elem = [NSMutableArray array];
    NSMutableArray<NSNumber*>* rank = [NSMutableArray array];
    XTKLeaves(tk, kind, elem, rank);
    NSString* h = [self tensorKernelName:sig];
    NSString* cls = [@"__tkc_" stringByAppendingString:h];
    BOOL set = [tk[0] hasPrefix:@"set:"];
    BOOL reads = [tk containsObject:@"d"];
    NSString* dc = [self tensorKernelClasses:sig][0];
    NSInteger R = [dc substringFromIndex:dc.length - 1].integerValue;
    NSString* er = set ? XTKAfter(tk[0], 1) : nil;
    // The value's type, and each subtree's canonical form, from a first walk
    // of the tree.
    NSMutableDictionary<NSNumber*, NSArray*>* at = [NSMutableDictionary dictionary];
    NSCountedSet<NSString*>* keys = [NSCountedSet set];
    XTKGen g = { tk, kind, elem, rank, 1, 0, R, er ?: @"", 0, NO, nil, nil, nil, 1, at, keys, nil, nil };
    NSString* vt = nil;
    (void)XTKExpr(&g, &vt);
    if (!er)
        er = vt;
    BOOL f4 = [er isEqualToString:@"f4"];
    NSUInteger n = kind.count;
    NSMutableString* s = [NSMutableString string];

    // The block: what run() reads, then run(), copyChunk() and its name.
    [s appendFormat:@"class %@ : ParChunk\n{\n", cls];
    [s appendFormat:@"%@ rb_;\nu64 ro_;\n%@ eb_;\nu64 eo_;\n%@ tb_;\n", XTKPtr(er), XTKPtr(er), XTKPtr(er)];
    for (NSInteger k = 0; k < R; k++)
        [s appendFormat:@"u64 n%ld_;\nu64 rs%ld_;\nu64 es%ld_;\n", (long)k, (long)k, (long)k];
    for (NSUInteger i = 0; i < n; i++)
        {
        if ([kind[i] isEqualToString:@"s"])
            {
            [s appendFormat:@"%@ v%lu_;\n", XTKSource(elem[i]), (unsigned long)i];
            continue;
            }
        [s appendFormat:@"%@ b%lu_;\nu64 o%lu_;\n", XTKPtr(elem[i]), (unsigned long)i, (unsigned long)i];
        for (NSInteger k = 0; k < R; k++)
            [s appendFormat:@"u64 s%lu_%ld_;\n", (unsigned long)i, (long)k];
        }
    [s appendString:@"bool flat_;\nbool copying_;\nu8 parity_;\n"];

    // run(): locals first, so the loops read no field.
    [s appendString:@"void run(void)\n{\n"];
    [s appendFormat:@"%@ rb = rb_;\nu64 ro = ro_;\n%@ eb = eb_;\nu64 eo = eo_;\n%@ tb = tb_;\n", XTKPtr(er), XTKPtr(er),
                    XTKPtr(er)];
    for (NSInteger k = 0; k < R; k++)
        [s appendFormat:@"u64 n%ld = n%ld_;\nu64 rs%ld = rs%ld_;\nu64 es%ld = es%ld_;\n", (long)k, (long)k, (long)k, (long)k,
                        (long)k, (long)k];
    for (NSUInteger i = 0; i < n; i++)
        {
        if ([kind[i] isEqualToString:@"s"])
            {
            [s appendFormat:@"%@ v%lu = v%lu_;\n", XTKSource(elem[i]), (unsigned long)i, (unsigned long)i];
            continue;
            }
        [s appendFormat:@"%@ b%lu = b%lu_;\nu64 o%lu = o%lu_;\n", XTKPtr(elem[i]), (unsigned long)i, (unsigned long)i,
                        (unsigned long)i, (unsigned long)i];
        for (NSInteger k = 0; k < R; k++)
            [s appendFormat:@"u64 s%lu_%ld = s%lu_%ld_;\n", (unsigned long)i, (long)k, (unsigned long)i, (long)k];
        }
    // The value at the flat index, and at the innermost level of the nest,
    // each after the locals it reads.
    NSMutableString* flatLets = [NSMutableString string];
    NSMutableString* nestLets = [NSMutableString string];
    NSMutableDictionary<NSString*, NSString*>* flatLocal = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, NSString*>* nestLocal = [NSMutableDictionary dictionary];
    g.pos = 1;
    g.leaf = 0;
    g.mode = 0;
    g.share = 2;
    g.local = flatLocal;
    g.lets = flatLets;
    NSString* flatValue = XTKAs(XTKExpr(&g, &vt), vt, er);
    g.pos = 1;
    g.leaf = 0;
    g.mode = 1;
    g.local = nestLocal;
    g.lets = nestLets;
    NSString* nestValue = XTKAs(XTKExpr(&g, &vt), vt, er);
    NSString* rIdx = XTKInner(R == 1 ? @"ro" : [NSString stringWithFormat:@"r%ld", (long)(R - 2)],
                              [NSString stringWithFormat:@"rs%ld", (long)(R - 1)], R);
    NSString* tIdx = R == 1 ? @"j0" : [NSString stringWithFormat:@"t%ld * n%ld + j%ld", (long)(R - 2), (long)(R - 1), (long)(R - 1)];
    // The copy out of a temporary (an in-place write through one).
    [s appendString:@"if (copying_)\n{\nif (flat_)\n{\n"];
    if (f4)
        [s appendString:@"for (i64 i = lo; i < hi; i++)\nrb[ro + (u64)i] = tb[(u64)i];\nreturn;\n}\n"];
    else
        [s appendFormat:@"%@ p = rb + ro;\nfor (i64 i = lo; i < hi; i++)\np[i] = tb[i];\nreturn;\n}\n", XTKPtr(er)];
    for (NSInteger k = 0; k < R; k++)
        {
        if (k == 0)
            [s appendString:@"for (u64 j0 = (u64)lo; j0 < (u64)hi; j0++)\n{\n"];
        else
            [s appendFormat:@"for (u64 j%ld = 0; j%ld < n%ld; j%ld++)\n{\n", (long)k, (long)k, (long)k, (long)k];
        if (k < R - 1)
            {
            [s appendFormat:@"u64 r%ld = %@ + j%ld * rs%ld;\n", (long)k, k == 0 ? @"ro" : [NSString stringWithFormat:@"r%ld", (long)(k - 1)],
                            (long)k, (long)k];
            [s appendFormat:@"u64 t%ld = %@j%ld;\n", (long)k,
                            k == 0 ? @"" : [NSString stringWithFormat:@"t%ld * n%ld + ", (long)(k - 1), (long)k], (long)k];
            }
        }
    [s appendFormat:@"rb[%@] = tb[%@];\n", rIdx, tIdx];
    for (NSInteger k = 0; k < R; k++)
        [s appendString:@"}\n"];
    [s appendString:@"return;\n}\n"];
    // The flat loop.
    [s appendString:@"if (flat_)\n{\n"];
    if (!f4)
        {
        [s appendFormat:@"%@ p = rb + ro;\n", XTKPtr(er)];
        if (reads)
            [s appendFormat:@"%@ pe = eb + eo;\n", XTKPtr(er)];
        }
    for (NSUInteger i = 0; i < n; i++)
        if ([kind[i] isEqualToString:@"t"] && ![elem[i] isEqualToString:@"f4"])
            [s appendFormat:@"%@ q%lu = b%lu + o%lu;\n", XTKPtr(elem[i]), (unsigned long)i, (unsigned long)i, (unsigned long)i];
    [s appendFormat:@"for (i64 i = lo; i < hi; i++)\n{\n%@%@ = %@;\n}\nreturn;\n}\n", flatLets, f4 ? @"rb[ro + (u64)i]" : @"p[i]",
                    flatValue];
    // The nest: the outermost dimension split, each level's indices advanced.
    for (NSInteger k = 0; k < R; k++)
        {
        if (k == 0)
            [s appendString:@"for (u64 j0 = (u64)lo; j0 < (u64)hi; j0++)\n{\n"];
        else
            [s appendFormat:@"for (u64 j%ld = 0; j%ld < n%ld; j%ld++)\n{\n", (long)k, (long)k, (long)k, (long)k];
        if (k == R - 1)
            continue;
        NSString* (^outer)(NSString*, NSString*) = ^NSString*(NSString* p, NSString* base) {
          return k == 0 ? base : [NSString stringWithFormat:@"%@%ld", p, (long)(k - 1)];
        };
        [s appendFormat:@"u64 r%ld = %@ + j%ld * rs%ld;\n", (long)k, outer(@"r", @"ro"), (long)k, (long)k];
        if (reads)
            [s appendFormat:@"u64 e%ld = %@ + j%ld * es%ld;\n", (long)k, outer(@"e", @"eo"), (long)k, (long)k];
        for (NSUInteger i = 0; i < n; i++)
            if ([kind[i] isEqualToString:@"t"])
                [s appendFormat:@"u64 a%lu_%ld = %@ + j%ld * s%lu_%ld;\n", (unsigned long)i, (long)k,
                                k == 0 ? [NSString stringWithFormat:@"o%lu", (unsigned long)i]
                                       : [NSString stringWithFormat:@"a%lu_%ld", (unsigned long)i, (long)(k - 1)],
                                (long)k, (unsigned long)i, (long)k];
        }
    [s appendFormat:@"%@rb[%@] = %@;\n", nestLets, rIdx, nestValue];
    for (NSInteger k = 0; k < R; k++)
        [s appendString:@"}\n"];
    [s appendString:@"}\n"];
    // copyChunk(): every field, for the other threads' pieces.
    [s appendFormat:@"ParChunk* copyChunk(void)\n{\n%@* c = new %@();\n", cls, cls];
    [s appendString:@"c.rb_ = rb_;\nc.ro_ = ro_;\nc.eb_ = eb_;\nc.eo_ = eo_;\nc.tb_ = tb_;\n"];
    for (NSInteger k = 0; k < R; k++)
        [s appendFormat:@"c.n%ld_ = n%ld_;\nc.rs%ld_ = rs%ld_;\nc.es%ld_ = es%ld_;\n", (long)k, (long)k, (long)k, (long)k, (long)k,
                        (long)k];
    for (NSUInteger i = 0; i < n; i++)
        {
        if ([kind[i] isEqualToString:@"s"])
            {
            [s appendFormat:@"c.v%lu_ = v%lu_;\n", (unsigned long)i, (unsigned long)i];
            continue;
            }
        [s appendFormat:@"c.b%lu_ = b%lu_;\nc.o%lu_ = o%lu_;\n", (unsigned long)i, (unsigned long)i, (unsigned long)i,
                        (unsigned long)i];
        for (NSInteger k = 0; k < R; k++)
            [s appendFormat:@"c.s%lu_%ld_ = s%lu_%ld_;\n", (unsigned long)i, (long)k, (unsigned long)i, (long)k];
        }
    [s appendString:@"c.flat_ = flat_;\nc.copying_ = copying_;\nc.parity_ = parity_;\nreturn (ParChunk*)c;\n}\n"];
    [s appendString:@"u8* parName(void)\n{\nreturn \"tensor\";\n}\n"];
    // f4 elements, two to a byte: each thread's piece starts on a byte.
    if (f4)
        [s appendString:@"u8* gpuSource(void)\n{\nreturn parity_ == 0 ? \"// xcpar cpu pairs=0\" : \"// xcpar cpu pairs=1\";\n}\n"];
    [s appendString:@"}\n"];

    // The function: the shape, the destination, the block's fields, the run.
    NSMutableString* params = [NSMutableString string];
    if (set)
        [params appendFormat:@"%@ d", dc];
    for (NSUInteger i = 0; i < n; i++)
        {
        if (params.length)
            [params appendString:@", "];
        if ([kind[i] isEqualToString:@"s"])
            [params appendFormat:@"%@ x%lu", XTKSource(elem[i]), (unsigned long)i];
        else
            [params appendFormat:@"%@ x%lu", XTKClass(elem[i], rank[i].integerValue), (unsigned long)i];
        }
    // The expression's site last, `file:line`, for XC_PAR_REPORT (xc_par_site).
    [s appendFormat:@"%@ __tk_%@(%@, string site)\n{\nxc_par_site(site);\n", set ? @"void" : dc, h, params];
    for (NSInteger k = 0; k < R; k++)
        [s appendFormat:@"u64 n%ld = %@;\n", (long)k, set ? [NSString stringWithFormat:@"d._shape[%ld]", (long)k] : @"1"];
    for (NSUInteger i = 0; i < n; i++)
        {
        if (![kind[i] isEqualToString:@"t"])
            continue;
        NSInteger r = rank[i].integerValue;
        for (NSInteger j = 0; j < r; j++)
            {
            NSInteger k = R - r + j;
            if (set)
                [s appendFormat:@"_xt_tensor_bset(n%ld, x%lu._shape[%ld], %ld);\n", (long)k, (unsigned long)i, (long)j, (long)k];
            else
                [s appendFormat:@"n%ld = _xt_tensor_bdim(n%ld, x%lu._shape[%ld], %ld);\n", (long)k, (long)k, (unsigned long)i,
                                (long)j, (long)k];
            }
        }
    NSMutableString* dims = [NSMutableString string];
    NSMutableString* total = [NSMutableString string];
    for (NSInteger k = 0; k < R; k++)
        {
        [dims appendFormat:@"%@n%ld", k ? @", " : @"", (long)k];
        [total appendFormat:@"%@n%ld", k ? @" * " : @"", (long)k];
        }
    if (!set)
        [s appendFormat:@"%@ d = %@_make(%@);\n", dc, dc, dims];
    NSString* cast = f4 ? @"(f4[])" : [NSString stringWithFormat:@"(%@)", XTKPtr(er)];
    [s appendFormat:@"%@* c = new %@();\n", cls, cls];
    [s appendFormat:@"c.rb_ = %@d._storage.data;\nc.ro_ = d._offset;\nc.eb_ = c.rb_;\nc.eo_ = d._offset;\n", cast];
    for (NSInteger k = 0; k < R; k++)
        [s appendFormat:@"c.n%ld_ = n%ld;\nc.rs%ld_ = d._stride[%ld];\nc.es%ld_ = d._stride[%ld];\n", (long)k, (long)k, (long)k,
                        (long)k, (long)k, (long)k];
    // Each operand's base, offset and strides against the result's
    // dimensions: a dimension it lacks, or one of size 1, repeats (stride 0).
    // The flat loop needs every operand contiguous, with the result's shape.
    NSMutableString* flat = [NSMutableString stringWithString:set || reads ? @"d.isContiguous()" : @"true"];
    for (NSUInteger i = 0; i < n; i++)
        {
        if ([kind[i] isEqualToString:@"s"])
            {
            [s appendFormat:@"c.v%lu_ = x%lu;\n", (unsigned long)i, (unsigned long)i];
            continue;
            }
        NSInteger r = rank[i].integerValue;
        NSString* ic = [elem[i] isEqualToString:@"f4"] ? @"(f4[])" : [NSString stringWithFormat:@"(%@)", XTKPtr(elem[i])];
        [s appendFormat:@"c.b%lu_ = %@x%lu._storage.data;\nc.o%lu_ = x%lu._offset;\n", (unsigned long)i, ic, (unsigned long)i,
                        (unsigned long)i, (unsigned long)i];
        for (NSInteger k = 0; k < R; k++)
            {
            NSInteger j = k - (R - r);
            if (j < 0)
                [s appendFormat:@"c.s%lu_%ld_ = 0;\n", (unsigned long)i, (long)k];
            else
                [s appendFormat:@"c.s%lu_%ld_ = x%lu._shape[%ld] == 1 ? 0 : x%lu._stride[%ld];\n", (unsigned long)i, (long)k,
                                (unsigned long)i, (long)j, (unsigned long)i, (long)j];
            }
        if (r < R)
            [flat setString:@"false"];
        else if (![flat isEqualToString:@"false"])
            {
            [flat appendFormat:@" && x%lu.isContiguous()", (unsigned long)i];
            for (NSInteger k = 0; k < R; k++)
                [flat appendFormat:@" && x%lu._shape[%ld] == n%ld", (unsigned long)i, (long)k, (long)k];
            }
        }
    [s appendFormat:@"bool flat = %@;\nu64 total = %@;\n", flat, total];
    [s appendFormat:@"if (total == 0)\nreturn%@;\n", set ? @"" : @" d"];
    // A destination that repeats an element (a broadcast view) is written in
    // order. An f4 destination is cut on bytes: its elements must lie in
    // rows that start on a byte, or it is written in order.
    [s appendFormat:@"bool serial = %@;\n", set ? @"d.__repeats()" : @"false"];
    if (f4)
        {
        if (set)
            [s appendString:@"if (!d.isContiguous() || (!flat && (d._offset & 1) == 1 && (n0 == 1 || (d._stride[0] & 1) == 0)))\n"
                            @"serial = true;\n"];
        [s appendString:@"c.parity_ = (u8)(d._offset & 1);\n"];
        }
    if (set)
        {
        // An operand over the destination's storage at another offset or
        // with other strides would read elements this write has changed:
        // the value goes through a temporary, then into the destination.
        BOOL any = NO;
        for (NSUInteger i = 0; i < n; i++)
            if ([kind[i] isEqualToString:@"t"] && [elem[i] isEqualToString:er])
                {
                if (!any)
                    [s appendString:@"bool alias = false;\n"];
                any = YES;
                [s appendFormat:@"if (x%lu._storage == d._storage && !(c.o%lu_ == d._offset", (unsigned long)i, (unsigned long)i];
                for (NSInteger k = 0; k < R; k++)
                    [s appendFormat:@" && (n%ld == 1 || c.s%lu_%ld_ == d._stride[%ld])", (long)k, (unsigned long)i, (long)k, (long)k];
                [s appendString:@"))\nalias = true;\n"];
                }
        if (any)
            {
            [s appendFormat:@"if (alias)\n{\n%@ t = %@_make(%@);\n", dc, dc, dims];
            [s appendFormat:@"c.rb_ = %@t._storage.data;\nc.ro_ = 0;\n", cast];
            for (NSInteger k = 0; k < R; k++)
                [s appendFormat:@"c.rs%ld_ = t._stride[%ld];\n", (long)k, (long)k];
            [s appendFormat:@"c.flat_ = flat;\nc.parity_ = 0;\n_xt_tensor_run((ParChunk*)c, flat ? (i64)total : (i64)n0, total, false);\n"];
            [s appendFormat:@"c.tb_ = c.rb_;\nc.copying_ = true;\nc.rb_ = %@d._storage.data;\nc.ro_ = d._offset;\n", cast];
            for (NSInteger k = 0; k < R; k++)
                [s appendFormat:@"c.rs%ld_ = d._stride[%ld];\n", (long)k, (long)k];
            [s appendString:@"c.flat_ = d.isContiguous();\n"];
            if (f4)
                [s appendString:@"c.parity_ = (u8)(d._offset & 1);\n"];
            [s appendString:@"_xt_tensor_run((ParChunk*)c, c.flat_ ? (i64)total : (i64)n0, total, serial);\nreturn;\n}\n"];
            }
        }
    [s appendFormat:@"c.flat_ = flat;\n_xt_tensor_run((ParChunk*)c, flat ? (i64)total : (i64)n0, total, serial);\nreturn%@;\n}\n",
                    set ? @"" : @" d"];
    return s;
    }

/****************************************************************************\
|* The kernel of tensor<E, 2>.matmul (`mm:<E>`, E f32 or f64): C = A * B,
|* each tensor its storage, offset and two strides, m x n x kk. Each element
|* is the sum in k order from +0.0, a multiply and an add each rounded
|* unless the unit's goal is speed. A small product (under 32768
|* multiply-adds), and one whose indices pass 31 bits, runs on the calling
|* thread; any other is a par block over the storages' elements, one
|* element a work item, which the GPU runtimes run as their tiles of C
|* (ParGemmGpu.xc: the block's shape is the one their recogniser takes) and
|* the CPU as its tiles on the threads (ParGemm.tensorRun, with the tile
|* function _xt_tmm_use_… registers). The block's name says its element type
|* and goal. Mirrored in the port's parser, text for text.
\****************************************************************************/
/****************************************************************************\
|* An int8 or bf16 pair's name (#154): s8s8, s8u8, u8s8, u8u8 or bf16.
\****************************************************************************/
static BOOL XTKIsPair(NSString* p)
    {
    return [@[ @"s8s8", @"s8u8", @"u8s8", @"u8u8", @"bf16" ] containsObject:p];
    }

/****************************************************************************\
|* The kernel of an int8 or bf16 matrix product (`mm:<pair>`, #154): a nest
|* counting in u32 over the storages, which idiom-matmul gives to the target's
|* int8 or bf16 kernel where it has one, when the operands lie in rows (unit
|* inner strides) and every index fits in 31 bits; the same sums with any
|* strides otherwise. A bf16 product under :goal(speed) is the `_fast`
|* kernel's. The port writes the same text.
\****************************************************************************/
static NSString* XTKMatmulPairSource(NSString* pair, NSUInteger goal)
    {
    BOOL bf = [pair isEqualToString:@"bf16"];
    NSString* tc = bf ? @"float" : @"i32";
    NSString* ta = bf ? @"bf16" : ([pair characterAtIndex:0] == 's' ? @"i8" : @"u8");
    NSString* tb = bf ? @"bf16" : ([pair characterAtIndex:2] == 's' ? @"i8" : @"u8");
    NSString* cv = bf ? @"float" : @"i32";
    NSString* z = bf ? @"0.0" : @"0";
    NSString* g = (bf && goal == 1) ? @" :goal(speed)" : @"";
    NSMutableString* s = [NSMutableString string];
    [s appendFormat:@"void __tmm_%@(TensorStorage* sc, u64 oc, u64 yc, u64 xc, TensorStorage* sa, u64 oa, u64 ya, u64 ka, ", pair];
    [s appendString:@"TensorStorage* sb, u64 ob, u64 kb, u64 xb, u64 m, u64 n, u64 kk)\n{\n"];
    [s appendFormat:@"if (m == 0 || n == 0)\nreturn;\n%@* c = (%@*)sc.data;\n%@* a = (%@*)sa.data;\n%@* b = (%@*)sb.data;\n",
                    tc, tc, ta, ta, tb, tb];
    [s appendString:@"if (ka == 1 && xb == 1 && xc == 1 && m < 2147483647 && n < 2147483647 && kk < 2147483647\n"
                    @"    && oa + (m - 1) * ya + kk < 2147483647 && ob + (kk - 1) * kb + n < 2147483647\n"
                    @"    && oc + (m - 1) * yc + n < 2147483647)\n{\n"];
    [s appendFormat:@"%@* ap = a + oa;\n%@* bp = b + ob;\n%@* cp = c + oc;\n", ta, tb, tc];
    [s appendString:@"u32 m32 = (u32)m;\nu32 n32 = (u32)n;\nu32 k32 = (u32)kk;\nu32 lda = (u32)ya;\nu32 ldb = (u32)kb;\nu32 ldc = (u32)yc;\n"];
    [s appendFormat:@"for (u32 i = (u32)0; i < m32; i++)%@\nfor (u32 j = (u32)0; j < n32; j++)\n{\n%@ s = %@;\n"
                    @"for (u32 k = (u32)0; k < k32; k++)\ns = s + (%@)ap[i * lda + k] * (%@)bp[k * ldb + j];\n"
                    @"cp[i * ldc + j] = s;\n}\nreturn;\n}\n", g, tc, z, cv, cv];
    [s appendFormat:@"for (u64 i = 0; i < m; i++)%@\nfor (u64 j = 0; j < n; j++)\n{\n%@ s = %@;\n"
                    @"for (u64 k = 0; k < kk; k++)\ns = s + (%@)a[oa + i * ya + k * ka] * (%@)b[ob + k * kb + j * xb];\n"
                    @"c[oc + i * yc + j * xc] = s;\n}\n}\n", g, tc, z, cv, cv];
    return s;
    }

static NSString* XTKMatmulSource(NSString* e, NSUInteger goal)
    {
    BOOL speed = goal == 1;
    NSString* g = speed ? @" :goal(speed)" : @" :goal(accuracy)";
    NSString* z = [e isEqualToString:@"f64"] ? @"0.0d" : @"0.0";
    NSString* sfx = speed ? @"_speed" : @"";
    NSMutableString* s = [NSMutableString string];
    [s appendFormat:@"void __tmm_%@(TensorStorage* sc, u64 oc, u64 yc, u64 xc, TensorStorage* sa, u64 oa, u64 ya, u64 ka, "
                    @"TensorStorage* sb, u64 ob, u64 kb, u64 xb, u64 m, u64 n, u64 kk)\n{\n",
                    e];
    [s appendFormat:@"if (m == 0 || n == 0)\nreturn;\nsimd: %@* c = (simd: %@*)sc.data;\n", e, e];
    [s appendFormat:@"if (kk == 0)\n{\nfor (u64 i = 0; i < m; i++) : serial\nfor (u64 j = 0; j < n; j++)\n"
                    @"c[oc + i * yc + j * xc] = %@;\nreturn;\n}\n",
                    z];
    [s appendFormat:@"simd: %@* a = (simd: %@*)sa.data;\nsimd: %@* b = (simd: %@*)sb.data;\n", e, e, e, e];
    [s appendString:@"u64 la = oa + (m - 1) * ya + (kk - 1) * ka;\nu64 lb = ob + (kk - 1) * kb + (n - 1) * xb;\n"
                    @"u64 lc = oc + (m - 1) * yc + (n - 1) * xc;\n"
                    @"if (m * n * kk < 32768 || la >= 2147483647 || lb >= 2147483647 || lc >= 2147483647 || m >= 2147483647 || "
                    @"n >= 2147483647 || kk >= 2147483647)\n{\n"];
    [s appendFormat:@"for (u64 i = 0; i < m; i++) : serial\nfor (u64 j = 0; j < n; j++)\n{\n%@ s = %@;\n"
                    @"for (u64 k = 0; k < kk; k++)%@\ns = s + a[oa + i * ya + k * ka] * b[ob + k * kb + j * xb];\n"
                    @"c[oc + i * yc + j * xc] = s;\n}\nreturn;\n}\n",
                    e, z, g];
    [s appendString:@"u32 m32 = (u32)m;\nu32 n32 = (u32)n;\nu32 k32 = (u32)kk;\nu32 oa32 = (u32)oa;\nu32 ya32 = (u32)ya;\n"
                    @"u32 ka32 = (u32)ka;\nu32 ob32 = (u32)ob;\nu32 kb32 = (u32)kb;\nu32 xb32 = (u32)xb;\nu32 oc32 = (u32)oc;\n"
                    @"u32 yc32 = (u32)yc;\nu32 xc32 = (u32)xc;\n"];
    [s appendFormat:@"_xt_tmm_use_%@%@();\npar tensor_matmul_%@%@ :grid(n32, m32)%@\n{\n%@ s = %@;\n"
                    @"for (u32 k = 0; k < k32; k++)\ns = s + a[oa32 + par.y * ya32 + k * ka32] * b[ob32 + k * kb32 + par.x * xb32];\n"
                    @"c[oc32 + par.y * yc32 + par.x * xc32] = s;\n}\n}\n",
                    e, sfx, e, sfx, g, e, z];
    return s;
    }

/****************************************************************************\
|* The kernel of an expression with a block-scaled (mx) operand or
|* destination. An mx operand's element is read through its own type and
|* scaled by its block's scale byte (_xt_mxk_v, TensorPar.xc), exactly. A
|* plain destination is written element by element, as the other kernels'
|* are: a contiguous block when every operand lies in order with the result
|* (an mx operand's scale then at offset + i / B), else a strided one. An mx
|* destination is written a block at a time, one work item a block, so two
|* threads or GPU work items never write one block: the item computes the
|* block's values once for its largest magnitude and so its scale (the OCP
|* rule), then again to encode each with that scale, and writes the scale
|* byte last (a compound assignment's `d` reads the old block until then).
|* f4 elements are written two to a byte; a destination whose blocks do not
|* all start on a byte is written on the calling thread. Indices are 32-bit
|* in the par blocks (a GPU needs no 64-bit integers for them); a small
|* kernel (under 32768 elements), and one whose indices pass 31 bits, runs
|* on the calling thread with 64-bit ones. An f64 value is encoded on the
|* CPU (TensorStorage.xc's _xt_mx_enc). Mirrored in the port's parser, text
|* for text.
\****************************************************************************/
+ (NSString*)tensorMxKernelSource:(NSString*)sig goal:(NSUInteger)goal
    {
    NSArray<NSString*>* tk = [sig componentsSeparatedByString:@" "];
    NSMutableArray<NSString*>* kind = [NSMutableArray array];
    NSMutableArray<NSString*>* elem = [NSMutableArray array];
    NSMutableArray<NSNumber*>* rank = [NSMutableArray array];
    XTKLeaves(tk, kind, elem, rank);
    NSString* h = [self tensorKernelName:sig];
    NSString* head = tk[0];
    BOOL set = [head hasPrefix:@"set:"];
    BOOL reads = [tk containsObject:@"d"];
    NSString* dc = [self tensorKernelClasses:sig][0];
    NSInteger R = [dc substringFromIndex:dc.length - 1].integerValue;
    NSUInteger start = 1;
    NSString* de = nil;
    if (set)
        de = XTKAfter(head, 1);
    else if ([XTKAfter(tk[1], 0) isEqualToString:@"cast"] && [XTKAfter(tk[1], 1) hasPrefix:@"mx$"])
        {
        de = XTKAfter(tk[1], 1);
        start = 2;
        }
    BOOL dmx = de && [de hasPrefix:@"mx$"];
    NSString* dE = nil;
    NSInteger dB = 0, dA = -1;
    if (dmx)
        XTKMxInfo(de, &dE, &dB, &dA);
    if (dA < 0)
        dA = R - 1;
    NSInteger dcode = dmx ? XTKMxCode(de) : 0;
    BOOL df4 = dmx && dcode == 2;
    // A tile-scaled destination: its tile and its scale's code.
    NSInteger dTR = 0, dTC = 0, dsc = 0;
    BOOL dtile = dmx && XTKMxTile(de, &dTR, &dTC, &dsc);
    // The destination's own element at z<sfx> (a compound assignment's `d`).
    NSString* (^dread)(NSString*) = ^NSString*(NSString* sfx) {
      if (!dmx)
          return [NSString stringWithFormat:@"rb[z%@]", sfx];
      if (dtile && dsc != 0)
          return df4 ? [NSString stringWithFormat:@"_xt_mxk_td(((u32)rb[z%@ >> 1] >> ((z%@ & 1) * 4)) & 15, sd, %ld, %ld)", sfx, sfx,
                                                  (long)dcode, (long)dsc]
                     : [NSString stringWithFormat:@"_xt_mxk_td((u32)rb[z%@], sd, %ld, %ld)", sfx, (long)dcode, (long)dsc];
      if (df4)
          return [NSString stringWithFormat:@"_xt_mxk_d(((u32)rb[z%@ >> 1] >> ((z%@ & 1) * 4)) & 15, sd, %ld)", sfx, sfx, (long)dcode];
      return [NSString stringWithFormat:@"_xt_mxk_d((u32)rb[z%@], sd, %ld)", sfx, (long)dcode];
    };
    NSString* dtype = dmx ? @"mx" : de ?: @"";
    // The value's type, from a walk of the tree. XTKGen's strings are
    // unretained, so dread's result is held in a local for as long as the
    // walk reads it (a temporary would be released when the initializer
    // ends).
    NSString* dr0 = dread(@"");
    XTKGen g = { tk, kind, elem, rank, start, 0, R, de ?: @"", 4, NO, @"", dr0, dtype };
    NSString* vt = nil;
    (void)XTKExpr(&g, &vt);
    if (!de)
        {
        de = vt;
        dtype = vt;
        }
    // An mx destination encodes f32 values, or f64 ones (also wide
    // integers, which f32 does not hold).
    NSString* VT = [@[ @"f64", @"i32", @"u32", @"i64", @"u64" ] containsObject:vt] && !dtile ? @"f64" : @"f32";
    NSString* (^value)(NSString*, NSString*) = ^NSString*(NSString* sfx, NSString* to) {
      NSString* dr = dread(sfx);
      XTKGen gv = { tk, kind, elem, rank, start, 0, R, de, 4, NO, sfx, dr, dtype };
      NSString* t = nil;
      NSString* v = XTKExpr(&gv, &t);
      return XTKAs(v, t, to);
    };
    NSUInteger n = kind.count;
    NSString* goalAttr = goal == 1 ? @" :goal(speed)" : @" :goal(accuracy)";
    NSString* P = dmx ? @"simd: u8*" : XTKSimdPtr(de);
    NSMutableString* s = [NSMutableString string];

    // Each mx operand's blocked axis among the result's dimensions, its
    // block length; -1 for the others.
    // A tile-scaled operand's blocked axis is its last (its block length
    // the tile's columns), and its tile's rows divide the one before it
    // (`tr`, 0 for the others); `ts` its scale's code.
    NSMutableArray<NSNumber*>* ax = [NSMutableArray array];
    NSMutableArray<NSNumber*>* bl = [NSMutableArray array];
    NSMutableArray<NSNumber*>* trs = [NSMutableArray array];
    NSMutableArray<NSNumber*>* ts = [NSMutableArray array];
    for (NSUInteger i = 0; i < n; i++)
        {
        NSString* e = nil;
        NSInteger b = 0, a = -1, tr = 0, tc = 0, sc = 0;
        if ([kind[i] isEqualToString:@"t"] && XTKMxInfo(elem[i], &e, &b, &a))
            {
            NSInteger r = rank[i].integerValue;
            [ax addObject:@((a < 0 ? r - 1 : a) + R - r)];
            [bl addObject:@(b)];
            BOOL tile = XTKMxTile(elem[i], &tr, &tc, &sc);
            [trs addObject:@(tile ? tr : 0)];
            [ts addObject:@(sc)];
            }
        else
            {
            [ax addObject:@(-1)];
            [bl addObject:@0];
            [trs addObject:@0];
            [ts addObject:@0];
            }
        }
    // `j<k> * t<i>_<k><w>`, or j<k> divided by the operand's block length or
    // tile rows along k: an mx operand's scale index term.
    NSString* (^yterm)(NSUInteger, NSInteger, NSString*, NSString*) = ^NSString*(NSUInteger i, NSInteger k, NSString* jv, NSString* w) {
      if (k == ax[i].integerValue)
          return [NSString stringWithFormat:@"(%@ / %ld) * t%lu_%ld%@", jv, (long)bl[i].integerValue, (unsigned long)i, (long)k, w];
      if (trs[i].integerValue > 0 && k == R - 2)
          return [NSString stringWithFormat:@"(%@ / %ld) * t%lu_%ld%@", jv, (long)trs[i].integerValue, (unsigned long)i, (long)k, w];
      return [NSString stringWithFormat:@"%@ * t%lu_%ld%@", jv, (unsigned long)i, (long)k, w];
    };

    // The helper's parameters, and the function's arguments to it.
    NSMutableString* params = [NSMutableString stringWithFormat:@"%@ rb, u64 ro", P];
    NSMutableString* args = [NSMutableString stringWithString:@"rb, ro"];
    for (NSInteger k = 0; k < R; k++)
        {
        [params appendFormat:@", u64 rs%ld", (long)k];
        [args appendFormat:@", rs%ld", (long)k];
        }
    if (dmx)
        {
        [params appendFormat:@", simd: %@* rc, u64 rp", XTKScaleInt(dsc)];
        [args appendString:@", rc, rp"];
        for (NSInteger k = 0; k < R; k++)
            {
            [params appendFormat:@", u64 rt%ld", (long)k];
            [args appendFormat:@", rt%ld", (long)k];
            }
        }
    for (NSUInteger i = 0; i < n; i++)
        {
        if ([kind[i] isEqualToString:@"s"])
            {
            [params appendFormat:@", %@ v%lu", XTKSource(elem[i]), (unsigned long)i];
            [args appendFormat:@", x%lu", (unsigned long)i];
            continue;
            }
        NSString* e = elem[i];
        if (ax[i].integerValue >= 0)
            XTKMxInfo(elem[i], &e, &(NSInteger){ 0 }, &(NSInteger){ 0 });
        [params appendFormat:@", %@ b%lu, u64 o%lu", XTKSimdPtr(e), (unsigned long)i, (unsigned long)i];
        [args appendFormat:@", b%lu, o%lu", (unsigned long)i, (unsigned long)i];
        for (NSInteger k = 0; k < R; k++)
            {
            [params appendFormat:@", u64 s%lu_%ld", (unsigned long)i, (long)k];
            [args appendFormat:@", s%lu_%ld", (unsigned long)i, (long)k];
            }
        if (ax[i].integerValue < 0)
            continue;
        [params appendFormat:@", simd: %@* c%lu, u64 p%lu", XTKScaleInt(ts[i].integerValue), (unsigned long)i, (unsigned long)i];
        [args appendFormat:@", c%lu, p%lu", (unsigned long)i, (unsigned long)i];
        for (NSInteger k = 0; k < R; k++)
            {
            [params appendFormat:@", u64 t%lu_%ld", (unsigned long)i, (long)k];
            [args appendFormat:@", t%lu_%ld", (unsigned long)i, (long)k];
            }
        }
    for (NSInteger k = 0; k < R; k++)
        {
        [params appendFormat:@", u64 n%ld", (long)k];
        [args appendFormat:@", n%ld", (long)k];
        }

    // `base` plus j<k> times stride `<st><k><w>` for each dimension k but
    // `skip`.
    NSString* (^sum)(NSString*, NSString*, NSString*, NSInteger) = ^NSString*(NSString* base, NSString* st, NSString* w, NSInteger skip) {
      NSMutableString* t = [NSMutableString stringWithString:base];
      for (NSInteger k = 0; k < R; k++)
          if (k != skip)
              [t appendFormat:@" + j%ld * %@%ld%@", (long)k, st, (long)k, w];
      return t;
    };
    // An element's and a block's indices at a work item: T the index type,
    // w the names' suffix ("w" for the 32-bit copies in a par block).
    NSString* (^decompose)(NSString*, NSString*, BOOL) = ^NSString*(NSString* T, NSString* w, BOOL blocks) {
      NSMutableString* t = [NSMutableString stringWithFormat:@"%@ r = i;\n", T];
      for (NSInteger k = R - 1; k > 0; k--)
          {
          NSString* sz = blocks && k == dA ? [@"nb" stringByAppendingString:w] : [NSString stringWithFormat:@"n%ld%@", (long)k, w];
          if (blocks && dtile && k >= R - 2)
              sz = [(k == R - 1 ? @"nbc" : @"nbr") stringByAppendingString:w];
          [t appendFormat:@"%@ j%ld = r %% %@;\nr = r / %@;\n", T, (long)k, sz, sz];
          }
      [t appendFormat:@"%@ j0 = r;\n", T];
      return t;
    };
    // The leaves' indices at an element: x<i> (and y<i> for an mx
    // operand's scale), z the destination's, all with suffix `sfx`.
    NSString* (^elementIdx)(NSString*, NSString*, NSString*) = ^NSString*(NSString* T, NSString* w, NSString* sfx) {
      NSMutableString* t = [NSMutableString string];
      for (NSUInteger i = 0; i < n; i++)
          {
          if ([kind[i] isEqualToString:@"s"])
              continue;
          [t appendFormat:@"%@ x%lu%@ = %@;\n", T, (unsigned long)i, sfx,
                          sum([NSString stringWithFormat:@"o%lu%@", (unsigned long)i, w], [NSString stringWithFormat:@"s%lu_", (unsigned long)i], w, -1)];
          NSInteger a = ax[i].integerValue;
          if (a < 0)
              continue;
          NSMutableString* y = [NSMutableString stringWithFormat:@"p%lu%@", (unsigned long)i, w];
          for (NSInteger k = 0; k < R; k++)
              [y appendFormat:@" + %@", yterm(i, k, [NSString stringWithFormat:@"j%ld", (long)k], w)];
          [t appendFormat:@"%@ y%lu%@ = %@;\n", T, (unsigned long)i, sfx, y];
          }
      [t appendFormat:@"%@ z%@ = %@;\n", T, sfx, sum([@"ro" stringByAppendingString:w], @"rs", w, -1)];
      return t;
    };
    // At element t of a block (`tv` its name, sfx the indices' suffix).
    NSString* (^blockIdx)(NSString*, NSString*, NSString*, NSString*) = ^NSString*(NSString* T, NSString* w, NSString* tv, NSString* sfx) {
      NSMutableString* t = [NSMutableString string];
      for (NSUInteger i = 0; i < n; i++)
          {
          if ([kind[i] isEqualToString:@"s"])
              continue;
          [t appendFormat:@"%@ x%lu%@ = xb%lu + %@ * s%lu_%ld%@;\n", T, (unsigned long)i, sfx, (unsigned long)i, tv, (unsigned long)i, (long)dA, w];
          NSInteger a = ax[i].integerValue;
          if (a < 0)
              continue;
          [t appendFormat:@"%@ y%lu%@ = yb%lu + %@;\n", T, (unsigned long)i, sfx, (unsigned long)i,
                          yterm(i, dA, [NSString stringWithFormat:@"(bs + %@)", tv], w)];
          }
      [t appendFormat:@"%@ z%@ = zb + %@ * rs%ld%@;\n", T, sfx, tv, (long)dA, w];
      return t;
    };
    // One work item's body: an element (plain destination), or a block.
    NSString* (^body)(NSString*, NSString*, BOOL) = ^NSString*(NSString* T, NSString* w, BOOL par) {
      NSMutableString* t = [NSMutableString string];
      if (!dmx)
          {
          [t appendString:decompose(T, w, NO)];
          [t appendString:elementIdx(T, w, @"")];
          [t appendFormat:@"rb[z] = %@;\n", value(@"", de)];
          return (NSString*)t;
          }
      if (dtile)
          {
          // A tile: its values once for the largest magnitude, so the
          // scale, then again to encode them; the scale last.
          NSInteger ra = R - 2, rb2 = R - 1;
          [t appendString:decompose(T, w, YES)];
          [t appendFormat:@"%@ tr0 = j%ld * %ld;\n%@ tc0 = j%ld * %ld;\n", T, (long)ra, (long)dTR, T, (long)rb2, (long)dTC];
          [t appendFormat:@"%@ L0 = n%ld%@ - tr0;\nif (L0 > %ld)\nL0 = %ld;\n%@ L1 = n%ld%@ - tc0;\nif (L1 > %ld)\nL1 = %ld;\n", T, (long)ra, w,
                          (long)dTR, (long)dTR, T, (long)rb2, w, (long)dTC, (long)dTC];
          [t appendFormat:@"%@ zs = %@;\n", T, sum([@"rp" stringByAppendingString:w], @"rt", w, -1)];
          if (reads)
              [t appendString:@"u32 sd = (u32)rc[zs];\n"];
          NSString* at = [NSString stringWithFormat:@"j%ld = tr0 + t / L1;\nj%ld = tc0 + t %% L1;\n%@", (long)ra, (long)rb2,
                                                    elementIdx(T, w, @"")];
          [t appendFormat:@"u32 am = 0;\nu32 sp = 0;\nfor (%@ t = 0; t < L0 * L1; t++)\n{\n%@u32 a = _xt_fpk_bits(%@) & 0x7FFFFFFF;\n"
                          @"if (a >= 0x7F800000)\nsp = 1;\nelse if (a > am)\nam = a;\n}\n",
                          T, at, value(@"", @"f32")];
          [t appendFormat:@"u32 sc = _xt_mxk_tscale(am, sp, %ld, %ld);\nfor (%@ t = 0; t < L0 * L1; t++)\n{\n%@"
                          @"u32 q = _xt_mxk_tenc(_xt_fpk_bits(%@), sc, %ld, %ld);\n",
                          (long)dcode, (long)dsc, T, at, value(@"", @"f32"), (long)dcode, (long)dsc];
          if (df4)
              [t appendString:@"u8 ob = rb[z >> 1];\nif ((z & 1) != 0)\nrb[z >> 1] = (ob & 15) | (u8)(q << 4);\nelse\n"
                              @"rb[z >> 1] = (ob & 240) | (u8)q;\n}\n"];
          else
              [t appendString:@"rb[z] = (u8)q;\n}\n"];
          [t appendFormat:@"rc[zs] = %@;\n", dsc == 0 ? @"(u8)sc" : dsc == 3 ? @"sc" : @"(u16)sc"];
          return (NSString*)t;
          }
      [t appendString:decompose(T, w, YES)];
      [t appendFormat:@"%@ bs = j%ld * %ld;\n%@ L = n%ld%@ - bs;\nif (L > %ld)\nL = %ld;\n", T, (long)dA, (long)dB, T, (long)dA, w, (long)dB,
                      (long)dB];
      [t appendFormat:@"%@ zb = %@ + bs * rs%ld%@;\n", T, sum([@"ro" stringByAppendingString:w], @"rs", w, dA), (long)dA, w];
      [t appendFormat:@"%@ zs = %@;\n", T, sum([@"rp" stringByAppendingString:w], @"rt", w, -1)];
      for (NSUInteger i = 0; i < n; i++)
          {
          if ([kind[i] isEqualToString:@"s"])
              continue;
          [t appendFormat:@"%@ xb%lu = %@ + bs * s%lu_%ld%@;\n", T, (unsigned long)i,
                          sum([NSString stringWithFormat:@"o%lu%@", (unsigned long)i, w], [NSString stringWithFormat:@"s%lu_", (unsigned long)i], w, dA),
                          (unsigned long)i, (long)dA, w];
          NSInteger a = ax[i].integerValue;
          if (a < 0)
              continue;
          NSMutableString* y = [NSMutableString stringWithFormat:@"p%lu%@", (unsigned long)i, w];
          for (NSInteger k = 0; k < R; k++)
              if (k != dA)
                  [y appendFormat:@" + %@", yterm(i, k, [NSString stringWithFormat:@"j%ld", (long)k], w)];
          [t appendFormat:@"%@ yb%lu = %@;\n", T, (unsigned long)i, y];
          }
      if (reads)
          [t appendString:@"u32 sd = (u32)rc[zs];\n"];
      BOOL wide = [VT isEqualToString:@"f64"];
      [t appendFormat:@"%@ am = 0;\nu32 sp = 0;\nfor (%@ t = 0; t < L; t++)\n{\n%@", wide ? @"u64" : @"u32", T, blockIdx(T, w, @"t", @"")];
      if (wide)
          [t appendFormat:@"u64 a = _xt_fpk_bits64(%@) & 0x7FFFFFFFFFFFFFFF;\nif (a >= 0x7FF0000000000000)\n", value(@"", VT)];
      else
          [t appendFormat:@"u32 a = _xt_fpk_bits(%@) & 0x7FFFFFFF;\nif (a >= 0x7F800000)\n", value(@"", VT)];
      [t appendFormat:@"sp = 1;\nelse if (a > am)\nam = a;\n}\nu32 sc = _xt_mxk_scale%@(am, sp, %ld);\n", wide ? @"64" : @"", (long)dcode];
      NSString* (^enc)(NSString*) = ^NSString*(NSString* sfx) {
        return wide ? [NSString stringWithFormat:@"(u32)_xt_mx_enc(%@, (u8)sc, %ld)", value(sfx, VT), (long)dcode]
                    : [NSString stringWithFormat:@"_xt_mxk_enc(_xt_fpk_bits(%@), sc, %ld)", value(sfx, VT), (long)dcode];
      };
      if (df4 && par)
          {
          // Two elements to a byte: the block starts on one (the caller
          // made sure), and a short block's last byte keeps its high nibble.
          [t appendFormat:@"for (%@ t = 0; t < L; t = t + 2)\n{\n%@u32 q = %@;\n%@ t1 = t + 1;\nu32 q1 = (u32)rb[z >> 1] >> 4;\n", T,
                          blockIdx(T, w, @"t", @""), enc(@""), T];
          [t appendFormat:@"if (t1 < L)\n{\n%@q1 = %@;\n}\nrb[z >> 1] = (u8)(q | (q1 << 4));\n}\n", blockIdx(T, w, @"t1", @"b"), enc(@"b")];
          }
      else
          {
          [t appendFormat:@"for (%@ t = 0; t < L; t++)\n{\n%@u32 q = %@;\n", T, blockIdx(T, w, @"t", @""), enc(@"")];
          if (df4)
              [t appendString:@"u8 ob = rb[z >> 1];\nif ((z & 1) != 0)\nrb[z >> 1] = (ob & 15) | (u8)(q << 4);\nelse\n"
                              @"rb[z >> 1] = (ob & 240) | (u8)q;\n}\n"];
          else
              [t appendString:@"rb[z] = (u8)q;\n}\n"];
          }
      [t appendString:@"rc[zs] = (u8)sc;\n"];
      return (NSString*)t;
    };

    // The helper: the calling thread's loop, else the par blocks.
    [s appendFormat:@"void __tkm_%@(%@, u64 total, u32 flat, u32 serial)\n{\n", h, params];
    NSString* items = @"total";
    if (dtile)
        {
        NSMutableString* bk = [NSMutableString string];
        for (NSInteger k = 0; k < R; k++)
            [bk appendFormat:@"%@%@", k ? @" * " : @"", k == R - 1 ? @"nbc" : k == R - 2 ? @"nbr" : [NSString stringWithFormat:@"n%ld", (long)k]];
        [s appendFormat:@"u64 nbr = (n%ld + %ld) / %ld;\nu64 nbc = (n%ld + %ld) / %ld;\nu64 blocks = %@;\n", (long)(R - 2), (long)(dTR - 1),
                        (long)dTR, (long)(R - 1), (long)(dTC - 1), (long)dTC, bk];
        items = @"blocks";
        }
    else if (dmx)
        {
        NSMutableString* bk = [NSMutableString string];
        for (NSInteger k = 0; k < R; k++)
            [bk appendFormat:@"%@%@", k ? @" * " : @"", k == dA ? @"nb" : [NSString stringWithFormat:@"n%ld", (long)k]];
        [s appendFormat:@"u64 nb = (n%ld + %ld) / %ld;\nu64 blocks = %@;\n", (long)dA, (long)(dB - 1), (long)dB, bk];
        items = @"blocks";
        }
    [s appendFormat:@"if (serial != 0)\n{\nfor (u64 i in 0..%@) : serial\n{\n%@}\nreturn;\n}\n", items, body(@"u64", @"", NO)];
    // The par blocks' 32-bit copies.
    [s appendString:@"u32 row = (u32)ro;\n"];
    for (NSInteger k = 0; k < R; k++)
        [s appendFormat:@"u32 rs%ldw = (u32)rs%ld;\n", (long)k, (long)k];
    if (dmx)
        {
        [s appendString:@"u32 rpw = (u32)rp;\n"];
        for (NSInteger k = 0; k < R; k++)
            [s appendFormat:@"u32 rt%ldw = (u32)rt%ld;\n", (long)k, (long)k];
        }
    for (NSUInteger i = 0; i < n; i++)
        {
        if ([kind[i] isEqualToString:@"s"])
            continue;
        [s appendFormat:@"u32 o%luw = (u32)o%lu;\n", (unsigned long)i, (unsigned long)i];
        for (NSInteger k = 0; k < R; k++)
            [s appendFormat:@"u32 s%lu_%ldw = (u32)s%lu_%ld;\n", (unsigned long)i, (long)k, (unsigned long)i, (long)k];
        if (ax[i].integerValue < 0)
            continue;
        [s appendFormat:@"u32 p%luw = (u32)p%lu;\n", (unsigned long)i, (unsigned long)i];
        for (NSInteger k = 0; k < R; k++)
            [s appendFormat:@"u32 t%lu_%ldw = (u32)t%lu_%ld;\n", (unsigned long)i, (long)k, (unsigned long)i, (long)k];
        }
    for (NSInteger k = 0; k < R; k++)
        [s appendFormat:@"u32 n%ldw = (u32)n%ld;\n", (long)k, (long)k];
    if (dmx)
        [s appendFormat:@"%@u32 blocksw = (u32)blocks;\npar tensor_mx_blocks%@\n{\nfor (u32 i in 0..blocksw)\n{\n%@}\n}\n}\n",
                        dtile ? @"u32 nbrw = (u32)nbr;\nu32 nbcw = (u32)nbc;\n" : @"u32 nbw = (u32)nb;\n", goalAttr, body(@"u32", @"w", YES)];
    else
        {
        // Contiguous: element i of every operand at its offset + i, an mx
        // operand's scale at its scale offset + i / B.
        NSMutableString* fb = [NSMutableString string];
        for (NSUInteger i = 0; i < n; i++)
            {
            if ([kind[i] isEqualToString:@"s"])
                continue;
            [fb appendFormat:@"u32 x%lu = o%luw + i;\n", (unsigned long)i, (unsigned long)i];
            if (ax[i].integerValue >= 0)
                [fb appendFormat:@"u32 y%lu = p%luw + i / %ld;\n", (unsigned long)i, (unsigned long)i, (long)bl[i].integerValue];
            }
        [fb appendFormat:@"u32 z = row + i;\nrb[z] = %@;\n", value(@"", de)];
        [s appendFormat:@"u32 totalw = (u32)total;\nif (flat != 0)\n{\npar tensor_mx_contiguous%@\n{\nfor (u32 i in 0..totalw)\n{\n%@}\n}\n}\n",
                        goalAttr, fb];
        [s appendFormat:@"else\n{\npar tensor_mx_strided%@\n{\nfor (u32 i in 0..totalw)\n{\n%@}\n}\n}\n}\n", goalAttr, body(@"u32", @"w", YES)];
        }

    // The function: the shape, the destination, the operands, the run.
    NSMutableString* fparams = [NSMutableString string];
    if (set)
        [fparams appendFormat:@"%@ d", dc];
    for (NSUInteger i = 0; i < n; i++)
        {
        if (fparams.length)
            [fparams appendString:@", "];
        if ([kind[i] isEqualToString:@"s"])
            [fparams appendFormat:@"%@ x%lu", XTKSource(elem[i]), (unsigned long)i];
        else
            [fparams appendFormat:@"%@ x%lu", XTKClass(elem[i], rank[i].integerValue), (unsigned long)i];
        }
    // The expression's site last, `file:line`, for XC_PAR_REPORT (xc_par_site).
    [s appendFormat:@"%@ __tk_%@(%@, string site)\n{\nxc_par_site(site);\n", set ? @"void" : dc, h, fparams];
    for (NSInteger k = 0; k < R; k++)
        [s appendFormat:@"u64 n%ld = %@;\n", (long)k, set ? [NSString stringWithFormat:@"d._shape[%ld]", (long)k] : @"1"];
    NSMutableString* dims = [NSMutableString string];
    NSMutableString* total = [NSMutableString string];
    for (NSInteger k = 0; k < R; k++)
        {
        [dims appendFormat:@"%@n%ld", k ? @", " : @"", (long)k];
        [total appendFormat:@"%@n%ld", k ? @" * " : @"", (long)k];
        }
    for (NSUInteger i = 0; i < n; i++)
        {
        if (![kind[i] isEqualToString:@"t"])
            continue;
        NSInteger r = rank[i].integerValue;
        for (NSInteger j = 0; j < r; j++)
            {
            NSInteger k = R - r + j;
            if (set)
                [s appendFormat:@"_xt_tensor_bset(n%ld, x%lu._shape[%ld], %ld);\n", (long)k, (unsigned long)i, (long)j, (long)k];
            else
                [s appendFormat:@"n%ld = _xt_tensor_bdim(n%ld, x%lu._shape[%ld], %ld);\n", (long)k, (long)k, (unsigned long)i, (long)j,
                                (long)k];
            }
        }
    if (!set)
        [s appendFormat:@"%@ d = %@_make(%@);\n", dc, dc, dims];
    [s appendFormat:@"u64 total = %@;\nif (total == 0)\nreturn%@;\n", total, set ? @"" : @" d"];
    // Each operand as u<i>; one over the destination's storage (or its
    // scales') is a copy: the write would change what it reads.
    for (NSUInteger i = 0; i < n; i++)
        {
        if (![kind[i] isEqualToString:@"t"])
            continue;
        [s appendFormat:@"%@ u%lu = x%lu;\n", XTKClass(elem[i], rank[i].integerValue), (unsigned long)i, (unsigned long)i];
        if (!set)
            continue;
        [s appendFormat:@"if (x%lu._storage == d._storage", (unsigned long)i];
        if (dmx)
            [s appendFormat:@" || x%lu._storage == d._storage.scales", (unsigned long)i];
        if (ax[i].integerValue >= 0)
            [s appendFormat:@" || x%lu._storage.scales == d._storage", (unsigned long)i];
        [s appendFormat:@")\nu%lu = x%lu.copy();\n", (unsigned long)i, (unsigned long)i];
        }
    [s appendFormat:@"%@ rb = (%@)d._storage.data;\nu64 ro = d._offset;\n", P, P];
    for (NSInteger k = 0; k < R; k++)
        [s appendFormat:@"u64 rs%ld = d._stride[%ld];\n", (long)k, (long)k];
    if (dmx)
        {
        if (dsc == 0)
            [s appendString:@"simd: u8* rc = d._storage.scales.data;\nu64 rp = d._soffset;\n"];
        else
            [s appendFormat:@"simd: %@* rc = (simd: %@*)d._storage.scales.data;\nu64 rp = d._soffset;\n", XTKScaleInt(dsc), XTKScaleInt(dsc)];
        for (NSInteger k = 0; k < R; k++)
            [s appendFormat:@"u64 rt%ld = d._sstride[%ld];\n", (long)k, (long)k];
        }
    // The indices pass 31 bits: the calling thread, with 64-bit ones.
    NSString* (^last)(NSString*, NSString*) = ^NSString*(NSString* base, NSString* st) {
      NSMutableString* t = [NSMutableString stringWithFormat:@" || %@", base];
      for (NSInteger k = 0; k < R; k++)
          [t appendFormat:@" + (n%ld - 1) * %@%ld", (long)k, st, (long)k];
      [t appendString:@" >= 2147483647"];
      return t;
    };
    NSMutableString* wide = [NSMutableString stringWithString:@"total >= 2147483647"];
    [wide appendString:last(@"ro", @"rs")];
    NSMutableString* flat = [NSMutableString stringWithString:set || reads ? @"d.isContiguous()" : @"true"];
    for (NSUInteger i = 0; i < n; i++)
        {
        if ([kind[i] isEqualToString:@"s"])
            continue;
        NSInteger r = rank[i].integerValue;
        NSString* e = elem[i];
        NSInteger a = ax[i].integerValue;
        if (a >= 0)
            XTKMxInfo(elem[i], &e, &(NSInteger){ 0 }, &(NSInteger){ 0 });
        NSString* ip = XTKSimdPtr(e);
        [s appendFormat:@"%@ b%lu = (%@)u%lu._storage.data;\nu64 o%lu = u%lu._offset;\n", ip, (unsigned long)i, ip, (unsigned long)i,
                        (unsigned long)i, (unsigned long)i];
        for (NSInteger k = 0; k < R; k++)
            {
            NSInteger j = k - (R - r);
            if (j < 0)
                [s appendFormat:@"u64 s%lu_%ld = 0;\n", (unsigned long)i, (long)k];
            else
                [s appendFormat:@"u64 s%lu_%ld = u%lu._shape[%ld] == 1 ? 0 : u%lu._stride[%ld];\n", (unsigned long)i, (long)k,
                                (unsigned long)i, (long)j, (unsigned long)i, (long)j];
            }
        [wide appendString:last([NSString stringWithFormat:@"o%lu", (unsigned long)i], [NSString stringWithFormat:@"s%lu_", (unsigned long)i])];
        if (a >= 0)
            {
            if (ts[i].integerValue == 0)
                [s appendFormat:@"simd: u8* c%lu = u%lu._storage.scales.data;\nu64 p%lu = u%lu._soffset;\n", (unsigned long)i, (unsigned long)i,
                                (unsigned long)i, (unsigned long)i];
            else
                [s appendFormat:@"simd: %@* c%lu = (simd: %@*)u%lu._storage.scales.data;\nu64 p%lu = u%lu._soffset;\n",
                                XTKScaleInt(ts[i].integerValue), (unsigned long)i, XTKScaleInt(ts[i].integerValue), (unsigned long)i,
                                (unsigned long)i, (unsigned long)i];
            for (NSInteger k = 0; k < R; k++)
                {
                NSInteger j = k - (R - r);
                if (j < 0)
                    [s appendFormat:@"u64 t%lu_%ld = 0;\n", (unsigned long)i, (long)k];
                else
                    [s appendFormat:@"u64 t%lu_%ld = u%lu._shape[%ld] == 1 ? 0 : u%lu._sstride[%ld];\n", (unsigned long)i, (long)k,
                                    (unsigned long)i, (long)j, (unsigned long)i, (long)j];
                }
            [wide appendString:last([NSString stringWithFormat:@"p%lu", (unsigned long)i], [NSString stringWithFormat:@"t%lu_", (unsigned long)i])];
            }
        if (r < R || (a >= 0 && a != R - 1) || trs[i].integerValue > 0)
            [flat setString:@"false"];
        else if (![flat isEqualToString:@"false"])
            {
            [flat appendFormat:@" && u%lu.isContiguous()", (unsigned long)i];
            for (NSInteger k = 0; k < R; k++)
                [flat appendFormat:@" && u%lu._shape[%ld] == n%ld", (unsigned long)i, (long)k, (long)k];
            if (a >= 0)
                {
                // Its scales in order too, a whole number of blocks a row.
                NSInteger b = bl[i].integerValue;
                [flat appendFormat:@" && n%ld %% %ld == 0", (long)(R - 1), (long)b];
                NSMutableString* q = [NSMutableString stringWithString:@"1"];
                for (NSInteger k = R - 1; k >= 0; k--)
                    {
                    [flat appendFormat:@" && (n%ld == 1 || u%lu._sstride[%ld] == %@)", (long)k, (unsigned long)i, (long)k, q];
                    if (k == R - 1)
                        q = [NSMutableString stringWithFormat:@"n%ld / %ld", (long)k, (long)b];
                    else
                        [q appendFormat:@" * n%ld", (long)k];
                    }
                }
            }
        }
    if (dmx)
        [wide appendString:last(@"rp", @"rt")];
    [s appendFormat:@"u32 flat = 0;\nif (%@)\nflat = 1;\n", flat];
    [s appendFormat:@"u32 serial = 0;\nif (total < 32768 || %@)\nserial = 1;\n", wide];
    if (set && !dmx)
        [s appendString:@"if (d.__repeats())\nserial = 1;\n"];
    if ([de isEqualToString:@"f4"])
        [s appendString:@"serial = 1;\n"];
    if (df4 && dtile)
        [s appendString:@"serial = 1;\n"];
    else if (df4)
        {
        // Each block's first element on a byte, or the calling thread.
        [s appendFormat:@"if (rs%ld != 1 || (ro & 1) != 0", (long)dA];
        for (NSInteger k = 0; k < R; k++)
            if (k != dA)
                [s appendFormat:@" || (n%ld != 1 && (rs%ld & 1) != 0)", (long)k, (long)k];
        [s appendFormat:@")\nserial = 1;\n"];
        }
    [s appendFormat:@"__tkm_%@(%@, total, flat, serial);\n%@}\n", h, args, set ? @"" : @"return d;\n"];
    return s;
    }

/****************************************************************************\
|* A kernel as par blocks (T3b), so a tensor expression runs where par
|* decides: the CPU's threads, a GPU (Metal, CUDA, Vulkan, WebGPU), or the
|* calling thread. Each helper below holds the loop over the result's
|* elements twice: as a par block, one for the contiguous case (every
|* operand and the destination contiguous with the result's shape: element
|* i at offset + i) and one strided (i decomposed into the result's indices
|* j<k>, each operand at offset + sum of j<k> * stride<k>, a broadcast
|* dimension's stride 0), and as a plain loop marked `: serial` that small
|* results (under 32768 elements) and destinations that repeat an element run
|* on the calling thread. Each operand is its storage's elements (a whole
|* buffer, shared by every view of the storage), an offset and strides. The
|* helpers: `__tkr_` writes the result (in place, `d` reading the element it
|* writes); for a write whose operand may overlap its destination,
|* `__tkt_` computes into a contiguous temporary (`d` read from the real
|* destination) and `__tkq_` copies the temporary in. The par blocks are
|* written in `<tensor>`, so the par check takes them as independent (each
|* item writes its own element) and says nothing about them. A write into an
|* f4 destination keeps the CPU block above (tensorChunkKernelSource:): its
|* threads cut on bytes by the destination's parity, which a par block's
|* header cannot carry. Mirrored in the port's parser, text for text.
\****************************************************************************/
+ (NSString*)tensorRegionClass:(NSString*)elem rank:(NSInteger)rank
    {
    return XTKClass(elem, rank);
    }

+ (NSString*)tensorRegionSource:(NSString*)elem
    {
    return XTKSource(elem);
    }

+ (NSString*)tensorRegionSimdPtr:(NSString*)elem
    {
    return XTKSimdPtr(elem);
    }

+ (nullable NSDictionary*)tensorRegionParts:(NSString*)sig
    {
    if ([sig hasPrefix:@"mm:"] || [sig rangeOfString:@"$"].location != NSNotFound)
        return nil;
    NSArray<NSString*>* tk = [sig componentsSeparatedByString:@" "];
    if (!([tk[0] isEqualToString:@"new"] || [tk[0] hasPrefix:@"set:"]))
        return nil;
    NSMutableArray<NSString*>* kind = [NSMutableArray array];
    NSMutableArray<NSString*>* elem = [NSMutableArray array];
    NSMutableArray<NSNumber*>* rank = [NSMutableArray array];
    XTKLeaves(tk, kind, elem, rank);
    BOOL set = [tk[0] hasPrefix:@"set:"];
    BOOL reads = [tk containsObject:@"d"];
    NSString* dc = [self tensorKernelClasses:sig][0];
    NSInteger R = [dc substringFromIndex:dc.length - 1].integerValue;
    NSString* er = set ? XTKAfter(tk[0], 1) : nil;
    // The same first pass as the kernel's (tensorKernelSource:goal:): the
    // repeated subtrees' keys, then the element type.
    NSMutableDictionary<NSNumber*, NSArray*>* at = [NSMutableDictionary dictionary];
    NSCountedSet<NSString*>* keys = [NSCountedSet set];
    XTKGen g = { tk, kind, elem, rank, 1, 0, R, er ?: @"", 0, NO, nil, nil, nil, 1, at, keys, nil, nil };
    NSString* vt = nil;
    (void)XTKExpr(&g, &vt);
    if (!er)
        er = vt;
    if ([er isEqualToString:@"f4"])
        return nil;
    for (NSString* e in elem)
        if ([e isEqualToString:@"f4"])
            return nil;
    // The flat loop's element: the kernel's `value(2, NO)`.
    NSMutableString* lets = [NSMutableString string];
    NSMutableDictionary<NSString*, NSString*>* local = [NSMutableDictionary dictionary];
    XTKGen gv = { tk, kind, elem, rank, 1, 0, R, er, 2, NO, nil, nil, nil, 2, at, keys, local, lets };
    NSString* t = nil;
    NSString* v = XTKExpr(&gv, &t);
    return @{
        @"kind" : kind, @"elem" : elem, @"rank" : rank, @"R" : @(R), @"er" : er, @"set" : @(set), @"reads" : @(reads),
        @"dc" : dc, @"hash" : [self tensorKernelName:sig], @"lets" : lets, @"value" : XTKAs(v, t, er)
    };
    }

+ (NSString*)tensorKernelSource:(NSString*)sig goal:(NSUInteger)goal
    {
    if ([sig hasPrefix:@"mm:"] && XTKIsPair(XTKAfter(sig, 1)))
        return XTKMatmulPairSource(XTKAfter(sig, 1), goal);
    if ([sig hasPrefix:@"mm:"])
        return XTKMatmulSource(XTKAfter(sig, 1), goal);
    if ([sig rangeOfString:@"mx$"].location != NSNotFound)
        return [self tensorMxKernelSource:sig goal:goal];
    NSArray<NSString*>* tk = [sig componentsSeparatedByString:@" "];
    NSMutableArray<NSString*>* kind = [NSMutableArray array];
    NSMutableArray<NSString*>* elem = [NSMutableArray array];
    NSMutableArray<NSNumber*>* rank = [NSMutableArray array];
    XTKLeaves(tk, kind, elem, rank);
    NSString* h = [self tensorKernelName:sig];
    BOOL set = [tk[0] hasPrefix:@"set:"];
    BOOL reads = [tk containsObject:@"d"];
    NSString* dc = [self tensorKernelClasses:sig][0];
    NSInteger R = [dc substringFromIndex:dc.length - 1].integerValue;
    NSString* er = set ? XTKAfter(tk[0], 1) : nil;
    NSMutableDictionary<NSNumber*, NSArray*>* at = [NSMutableDictionary dictionary];
    NSCountedSet<NSString*>* keys = [NSCountedSet set];
    XTKGen g = { tk, kind, elem, rank, 1, 0, R, er ?: @"", 0, NO, nil, nil, nil, 1, at, keys, nil, nil };
    NSString* vt = nil;
    (void)XTKExpr(&g, &vt);
    if (!er)
        er = vt;
    BOOL f4 = [er isEqualToString:@"f4"];
    if (set && f4)
        return [self tensorChunkKernelSource:sig];
    NSUInteger n = kind.count;
    NSString* P = XTKSimdPtr(er);
    NSString* goalAttr = goal == 1 ? @" :goal(speed)" : @" :goal(accuracy)";
    NSMutableString* s = [NSMutableString string];

    // The operands as a helper's parameters, and as its caller's arguments;
    // the result's dimensions, the same.
    NSMutableString* opParams = [NSMutableString string];
    NSMutableString* opArgs = [NSMutableString string];
    for (NSUInteger i = 0; i < n; i++)
        {
        if ([kind[i] isEqualToString:@"s"])
            {
            [opParams appendFormat:@", %@ v%lu", XTKSource(elem[i]), (unsigned long)i];
            [opArgs appendFormat:@", x%lu", (unsigned long)i];
            continue;
            }
        [opParams appendFormat:@", %@ b%lu, u64 o%lu", XTKSimdPtr(elem[i]), (unsigned long)i, (unsigned long)i];
        [opArgs appendFormat:@", b%lu, o%lu", (unsigned long)i, (unsigned long)i];
        for (NSInteger k = 0; k < R; k++)
            {
            [opParams appendFormat:@", u64 s%lu_%ld", (unsigned long)i, (long)k];
            [opArgs appendFormat:@", s%lu_%ld", (unsigned long)i, (long)k];
            }
        }
    NSMutableString* dimParams = [NSMutableString string];
    NSMutableString* dims = [NSMutableString string];
    NSMutableString* total = [NSMutableString string];
    for (NSInteger k = 0; k < R; k++)
        {
        [dimParams appendFormat:@", u64 n%ld", (long)k];
        [dims appendFormat:@"%@n%ld", k ? @", " : @"", (long)k];
        [total appendFormat:@"%@n%ld", k ? @" * " : @"", (long)k];
        }
    NSString* (^strides)(NSString*) = ^NSString*(NSString* p) {
        NSMutableString* t = [NSMutableString string];
        for (NSInteger k = 0; k < R; k++)
            [t appendFormat:@", u64 %@%ld", p, (long)k];
        return t;
    };
    // The value in a mode, after the locals it reads: @[locals, value].
    NSArray<NSString*>* (^value)(int, BOOL) = ^NSArray<NSString*>*(int mode, BOOL fromEb) {
        NSMutableString* lets = [NSMutableString string];
        NSMutableDictionary<NSString*, NSString*>* local = [NSMutableDictionary dictionary];
        XTKGen gv = { tk, kind, elem, rank, 1, 0, R, er, mode, fromEb, nil, nil, nil, 2, at, keys, local, lets };
        NSString* t = nil;
        NSString* v = XTKExpr(&gv, &t);
        return @[ lets, XTKAs(v, t, er) ];
    };
    // Item i as the result's indices, the last varying fastest: in 32-bit
    // division while the result has fewer than 2^32 elements (a GPU divides
    // 64-bit integers in software, and every CPU divides 32-bit ones faster).
    NSMutableString* decomp = [NSMutableString string];
    if (R == 1)
        [decomp appendString:@"u64 j0 = i;\n"];
    else
        {
        for (NSInteger k = 0; k < R; k++)
            [decomp appendFormat:@"u64 j%ld = 0;\n", (long)k];
        [decomp appendString:@"if (total <= 4294967295)\n{\nu32 r = (u32)i;\n"];
        for (NSInteger k = R - 1; k > 0; k--)
            [decomp appendFormat:@"j%ld = r %% (u32)n%ld;\nr = r / (u32)n%ld;\n", (long)k, (long)k, (long)k];
        [decomp appendString:@"j0 = r;\n}\nelse\n{\nu64 r = i;\n"];
        for (NSInteger k = R - 1; k > 0; k--)
            [decomp appendFormat:@"j%ld = r %% n%ld;\nr = r / n%ld;\n", (long)k, (long)k, (long)k];
        [decomp appendString:@"j0 = r;\n}\n"];
        }
    // fv and nv: a value as `value` gives it (@[locals, value]), or a plain
    // one.
    void (^helper)(NSString*, NSString*, NSString*, id, NSString*, id) =
        ^(NSString* name, NSString* params, NSString* fw, id fvp, NSString* nw, id nvp) {
          NSString* fl = [fvp isKindOfClass:[NSArray class]] ? fvp[0] : @"";
          NSString* fv = [fvp isKindOfClass:[NSArray class]] ? fvp[1] : fvp;
          NSString* nl = [nvp isKindOfClass:[NSArray class]] ? nvp[0] : @"";
          NSString* nv = [nvp isKindOfClass:[NSArray class]] ? nvp[1] : nvp;
          [s appendFormat:@"void %@_%@(%@%@, bool flat, u64 total, bool serial)\n{\n", name, h, params, dimParams];
          [s appendString:@"if (serial || total < 32768)\n{\nif (flat)\n{\n"];
          [s appendFormat:@"for (u64 i in 0..total) : serial\n{\n%@%@ = %@;\n}\n}\nelse\n{\n", fl, fw, fv];
          [s appendFormat:@"for (u64 i in 0..total) : serial\n{\n%@%@%@ = %@;\n}\n}\nreturn;\n}\n", decomp, nl, nw, nv];
          [s appendFormat:@"if (flat)\n{\npar tensor_contiguous%@\n{\nfor (u64 i in 0..total)\n{\n%@%@ = %@;\n}\n}\n}\n", goalAttr, fl, fw,
                          fv];
          [s appendFormat:@"else\n{\npar tensor_strided%@\n{\nfor (u64 i in 0..total)\n{\n%@%@%@ = %@;\n}\n}\n}\n}\n", goalAttr,
                          decomp, nl, nw, nv];
        };
    NSString* inFlat = set ? @"rb[ro + i]" : @"rb[i]";
    NSString* inNest = set ? [NSString stringWithFormat:@"rb[%@]", XTKSum(@"ro", @"rs", R)] : @"rb[i]";
    helper(@"__tkr", set ? [NSString stringWithFormat:@"%@ rb, u64 ro%@%@", P, strides(@"rs"), opParams]
                         : [NSString stringWithFormat:@"%@ rb%@", P, opParams],
           inFlat, value(2, NO), inNest, value(3, NO));
    // An operand over the destination's storage goes through a temporary,
    // then into the destination: at another offset or with other strides it
    // would read elements this write has changed, and with the same layout
    // the destination and the operand are one buffer twice over, which par
    // runs on one thread (two of its arrays overlap, one written).
    BOOL any = NO;
    for (NSUInteger i = 0; i < n; i++)
        if (set && [kind[i] isEqualToString:@"t"] && [elem[i] isEqualToString:er])
            any = YES;
    if (any)
        {
        NSString* eParams = reads ? [NSString stringWithFormat:@", %@ eb, u64 eo%@", P, strides(@"es")] : @"";
        helper(@"__tkt", [NSString stringWithFormat:@"%@ tb%@%@", P, eParams, opParams], @"tb[i]", value(2, YES), @"tb[i]",
               value(3, YES));
        helper(@"__tkq", [NSString stringWithFormat:@"%@ rb, u64 ro%@, %@ tb", P, strides(@"rs"), P], @"rb[ro + i]", @"tb[i]",
               inNest, @"tb[i]");
        }

    // The function: the shape, the destination, the operands, the run.
    NSMutableString* params = [NSMutableString string];
    if (set)
        [params appendFormat:@"%@ d", dc];
    for (NSUInteger i = 0; i < n; i++)
        {
        if (params.length)
            [params appendString:@", "];
        if ([kind[i] isEqualToString:@"s"])
            [params appendFormat:@"%@ x%lu", XTKSource(elem[i]), (unsigned long)i];
        else
            [params appendFormat:@"%@ x%lu", XTKClass(elem[i], rank[i].integerValue), (unsigned long)i];
        }
    // The expression's site last, `file:line`, for XC_PAR_REPORT (xc_par_site).
    [s appendFormat:@"%@ __tk_%@(%@, string site)\n{\nxc_par_site(site);\n", set ? @"void" : dc, h, params];
    for (NSInteger k = 0; k < R; k++)
        [s appendFormat:@"u64 n%ld = %@;\n", (long)k, set ? [NSString stringWithFormat:@"d._shape[%ld]", (long)k] : @"1"];
    for (NSUInteger i = 0; i < n; i++)
        {
        if (![kind[i] isEqualToString:@"t"])
            continue;
        NSInteger r = rank[i].integerValue;
        for (NSInteger j = 0; j < r; j++)
            {
            NSInteger k = R - r + j;
            if (set)
                [s appendFormat:@"_xt_tensor_bset(n%ld, x%lu._shape[%ld], %ld);\n", (long)k, (unsigned long)i, (long)j, (long)k];
            else
                [s appendFormat:@"n%ld = _xt_tensor_bdim(n%ld, x%lu._shape[%ld], %ld);\n", (long)k, (long)k, (unsigned long)i,
                                (long)j, (long)k];
            }
        }
    if (!set)
        [s appendFormat:@"%@ d = %@_make(%@);\n", dc, dc, dims];
    [s appendFormat:@"u64 total = %@;\nif (total == 0)\nreturn%@;\n", total, set ? @"" : @" d"];
    NSString* cast = [NSString stringWithFormat:@"(%@)", P];
    [s appendFormat:@"%@ rb = %@d._storage.data;\n", P, cast];
    // Each operand's elements, offset and strides against the result's
    // dimensions: a dimension it lacks, or one of size 1, repeats (stride 0).
    // The contiguous block needs every operand contiguous, with the result's
    // shape.
    NSMutableString* flat = [NSMutableString stringWithString:set || reads ? @"d.isContiguous()" : @"true"];
    for (NSUInteger i = 0; i < n; i++)
        {
        if ([kind[i] isEqualToString:@"s"])
            continue;
        NSInteger r = rank[i].integerValue;
        [s appendFormat:@"%@ b%lu = (%@)x%lu._storage.data;\nu64 o%lu = x%lu._offset;\n", XTKSimdPtr(elem[i]), (unsigned long)i,
                        XTKSimdPtr(elem[i]), (unsigned long)i, (unsigned long)i, (unsigned long)i];
        for (NSInteger k = 0; k < R; k++)
            {
            NSInteger j = k - (R - r);
            if (j < 0)
                [s appendFormat:@"u64 s%lu_%ld = 0;\n", (unsigned long)i, (long)k];
            else
                [s appendFormat:@"u64 s%lu_%ld = x%lu._shape[%ld] == 1 ? 0 : x%lu._stride[%ld];\n", (unsigned long)i, (long)k,
                                (unsigned long)i, (long)j, (unsigned long)i, (long)j];
            }
        if (r < R)
            [flat setString:@"false"];
        else if (![flat isEqualToString:@"false"])
            {
            [flat appendFormat:@" && x%lu.isContiguous()", (unsigned long)i];
            for (NSInteger k = 0; k < R; k++)
                [flat appendFormat:@" && x%lu._shape[%ld] == n%ld", (unsigned long)i, (long)k, (long)k];
            }
        }
    [s appendFormat:@"bool flat = %@;\n", flat];
    NSMutableString* dStrides = [NSMutableString string];
    for (NSInteger k = 0; k < R; k++)
        [dStrides appendFormat:@", d._stride[%ld]", (long)k];
    if (set)
        {
        // A destination that repeats an element (a broadcast view) is
        // written in order.
        [s appendString:@"bool serial = d.__repeats();\n"];
        if (any)
            {
            [s appendString:@"bool alias = false;\n"];
            for (NSUInteger i = 0; i < n; i++)
                {
                if (![kind[i] isEqualToString:@"t"] || ![elem[i] isEqualToString:er])
                    continue;
                [s appendFormat:@"if (x%lu._storage == d._storage)\nalias = true;\n", (unsigned long)i];
                }
            [s appendFormat:@"if (alias)\n{\n%@ t = %@_make(%@);\n%@ tb = %@t._storage.data;\n", dc, dc, dims, P, cast];
            [s appendFormat:@"__tkt_%@(tb%@%@, %@, flat, total, false);\n", h,
                            reads ? [NSString stringWithFormat:@", rb, d._offset%@", dStrides] : @"", opArgs, dims];
            [s appendFormat:@"__tkq_%@(rb, d._offset%@, tb, %@, d.isContiguous(), total, serial);\nreturn;\n}\n", h, dStrides, dims];
            }
        [s appendFormat:@"__tkr_%@(rb, d._offset%@%@, %@, flat, total, serial);\n}\n", h, dStrides, opArgs, dims];
        }
    else
        [s appendFormat:@"__tkr_%@(rb%@, %@, flat, total, false);\nreturn d;\n}\n", h, opArgs, dims];
    return s;
    }

@end
