// XTWasmBackend.m — IR → WAT. The bring-up form from wasm-target.md §2:
// every function is one `loop` wrapping a `br_table` on a $pc local (one arm
// per IR block); every SSA value gets a wasm local of its value type; narrow
// integers live canonicalised in i32 locals (signed types sign-extended,
// unsigned zero-extended — spec §3.1's no-same-width-promotion wrap needs the
// mask, and comparisons/divisions then work directly); aggregates and pinned
// locals live in a linear-memory shadow frame off the mutable global $__sp,
// with a $__stack_low limit check on entry (the shadow stack has no guard
// page — §3). Struct offsets come VERBATIM from the recorded IR layout
// (blewit #5); this backend never re-derives an offset.
//
// Phi edges are PARALLEL copies. On wasm the operand stack makes the
// lost-copy problem (#683) vanish: push every source, then local.set every
// destination in reverse — the stack snapshot IS the parallel read.
//
// Unhandled opcodes emit a placeholder + a stderr note (the arm9 bring-up
// policy: partial programs still assemble). Stage 2 fills the funcref-table
// family (CallIndirect / VTbl* / Proto* / `^`) and ARC.
#import "XTWasmBackend.h"
#import "XTIRFunction.h"
#import "XTIRBlock.h"
#import "XTIRInsn.h"
#import "XTIRType.h"
#import "XTIRLayout.h"
#import "XTIRSymbol.h"
#import "XTIROperand.h"
#import "XTIRValue.h"
#import "XTIRConstant.h"

// A float constant in the WAT, as C's %a spells it on macOS: a subnormal
// normalised (0x1p-1074), not glibc's 0x0.0000000000001p-1022, so the text is
// the same on every host. The value is the same either way. As the port's
// Wasm32.hexFloat, digit for digit.
static NSString* wasmHexFloat(double d)
    {
    uint64_t bits = 0;
    memcpy(&bits, &d, 8);
    NSMutableString* s = [NSMutableString string];
    if (bits >> 63)
        [s appendString:@"-"];
    uint32_t ef = (uint32_t)((bits >> 52) & 0x7FF);
    uint64_t mant = bits & 0xFFFFFFFFFFFFFull;
    if (ef == 0x7FF)
        {
        [s appendString:mant == 0 ? @"inf" : @"nan"];
        return s;
        }
    if (ef == 0 && mant == 0)
        {
        [s appendString:@"0x0p+0"];
        return s;
        }
    int e;
    uint64_t frac;
    if (ef == 0)
        {
        int nb = 51;
        while (((mant >> nb) & 1) == 0)
            nb--;
        e = nb - 1074;
        frac = (mant << (52 - nb)) & 0xFFFFFFFFFFFFFull;
        }
    else
        {
        e = (int)ef - 1023;
        frac = mant;
        }
    [s appendString:@"0x1"];
    if (frac)
        {
        static const char digits[] = "0123456789abcdef";
        int last = 0;
        for (int i = 0; i < 13; i++)
            if ((frac >> (48 - 4 * i)) & 0xF)
                last = i;
        [s appendString:@"."];
        for (int i = 0; i <= last; i++)
            [s appendFormat:@"%c", digits[(frac >> (48 - 4 * i)) & 0xF]];
        }
    [s appendFormat:@"p%s%d", e >= 0 ? "+" : "", e];
    return s;
    }

static BOOL sThreadSafeARC = NO;
static NSInteger sThreadSafeARCOverride = -1;
static NSInteger sOptLevel = 0;
// ── Multi-module modes (wasm-target.md §12 #4 / TODO-wasm.md W2) ───────────
// sEmitLib: this module IS a library — dylink-shaped relocatable codegen.
// It imports env.memory / env.__indirect_function_table / the immutable
// placement bases env.__memory_base + env.__table_base (and the app's shared
// shadow-stack globals env.__sp / env.__stack_low), emits ONE data segment at
// (offset (global.get $__memory_base)) with all symbols at RELATIVE offsets,
// its elem segment at (offset (global.get $__table_base)), rebases every
// data-address / funcref-index constant off those globals, emits NO runtime
// (the app's is imported), and exports every defined function plus one
// __addr_<sym> getter per data symbol and __wasm_apply_relocs (which patches
// the vtable words data segments cannot compute, then runs the module inits).
// sLinkLibs: this module is an APP that #imports .wasm libraries — it exports
// its memory/table/runtime/stack globals so the loader can wire each library
// to them, resolves extern data addresses through the library's __addr_
// getters, and gives imported functions referenced by vtables (or taken as
// values) slots in its own funcref table.
static BOOL sEmitLib = NO;
static BOOL sLinkLibs = NO;
// A threaded app (wasm32-threads.md): it spawns threads (the thread-safe ARC
// rule), and is neither a library nor linked with libraries. Its memory is
// imported and shared, its data passive (written once, by the first
// instance's __xt_init_memory), the allocator's state words in memory
// (sRtWords: heap, the size lists, the SIMD registry, lock, lock depth) under
// a re-entrant lock, and its refcounts atomic. Each thread is an instance of
// the module on the same memory, with its own shadow stack and __tid.
// sRtWords: heap, spare, lock, lock depth, then the loader's TLS key counter,
// the SIMD registry and the size lists (32 bytes, exported as __xt_rt).
static BOOL sThreaded = NO;
// The module calls the loader's _xtc_sinit_run (thread-safe static
// initialisers in a program that starts no thread, #1243).
static BOOL sSinitRun = NO;
// __xtc_va_buf's size once placed (0: none): a threaded program gives each
// thread its own buffer (#1246).
static uint32_t sVaBufSize = 0;
static uint32_t sRtWords = 0;
static const uint32_t kWasmThreadedMaxPages = 16384;   // 1 GiB: a shared memory needs a maximum

// ── Structured-emission plan (one per function, -O1+) ───────────────────────
// The dominator-tree relooper's analysis result: successor lists in
// terminator-operand order, a DFS reverse postorder, immediate dominators
// (Cooper-Harvey-Kennedy over the RPO), natural-loop headers (back-edge
// targets that dominate their source), merge nodes (>= 2 forward in-EDGES —
// edges, not unique predecessors, so a CondBranch with both arms on one
// target counts twice), and each block's dominator-tree children that are
// merge nodes, in RPO order. Every collection is an array walked in a
// defined order — nothing here may enumerate a hash container, because the
// self-hosted twin must reproduce the walk exactly.
@interface XTWasmCFGPlan : NSObject
@property (nonatomic) NSArray<NSArray<NSNumber *> *> *succs;     // per block
@property (nonatomic) NSArray<NSNumber *> *rpoIndex;             // -1 = unreachable
@property (nonatomic) NSArray<NSNumber *> *idom;                 // -1 = none
@property (nonatomic) NSArray<NSNumber *> *loopHeader;           // 0/1
@property (nonatomic) NSArray<NSNumber *> *mergeNode;            // 0/1
@property (nonatomic) NSArray<NSArray<NSNumber *> *> *mergeKids; // per block, RPO order
@end
@implementation XTWasmCFGPlan
@end

// ── Per-function emission state ─────────────────────────────────────────────
@interface XTWasmFnCtx : NSObject
@property (nonatomic) XTIRFunction *fn;
@property (nonatomic) NSMutableDictionary<NSNumber *, NSNumber *> *pinnedOffset; // valueId → frame off
@property (nonatomic) NSMutableDictionary<NSNumber *, NSNumber *> *aggSlot;      // valueId → frame off
@property (nonatomic) NSMutableSet<NSNumber *> *declared;                        // valueIds with locals
@property (nonatomic, nullable) NSArray<NSNumber *> *orderedIds;                 // -O1+: surviving ids, ascending
@property (nonatomic) uint32_t frameSize;
@property (nonatomic) BOOL hasSret;
@end
@implementation XTWasmFnCtx
@end

@implementation XTWasmBackend

+ (void)setThreadSafeARCOverride:(NSInteger)mode { sThreadSafeARCOverride = mode; }
+ (BOOL)threadSafeARC { return sThreadSafeARC; }
+ (void)setOptLevel:(NSInteger)level { sOptLevel = level; }
+ (void)setTailCalls:(BOOL)on { sTailCalls = on; }
+ (void)setEmitLib:(BOOL)on { sEmitLib = on; }
+ (void)setLinkLibs:(BOOL)on { sLinkLibs = on; }

#pragma mark - Widths (the type-width invariant's backend side)

// Leaf widths MUST equal the front end's (tests/types/XTTypeWidthInvariantTests).
// Field OFFSETS are never derived from these — they are read verbatim from the
// recorded IR layout (blewit #5); widths size loads/stores/copies only.
+ (NSUInteger)wasmFieldWidth:(XTIRType *)t {
    if (!t) return 0;
    switch (t.kind) {
        case XTIRTypeKindPtr:   return 4;
        case XTIRTypeKindF64:   return 8;
        case XTIRTypeKindF32:   return 4;
        case XTIRTypeKindI32:
        case XTIRTypeKindU32:   return 4;
        case XTIRTypeKindI64:
        case XTIRTypeKindU64:   return 8;
        case XTIRTypeKindI16:
        case XTIRTypeKindU16:   return 2;
        case XTIRTypeKindI8:
        case XTIRTypeKindU8:
        case XTIRTypeKindBool:  return 1;
        case XTIRTypeKindAgg:   return [self wasmAggSize:t.layout];
        default:                return 0;   // Void / Memory
    }
}

+ (NSUInteger)wasmAggSize:(XTIRLayout *)layout {
    if (!layout) return 0;
    if (layout.isArray)
        return MAX((NSUInteger)layout.elementCount * [self wasmFieldWidth:layout.elementType], (NSUInteger)layout.size);
    NSUInteger total = layout.size;
    for (XTIRLayoutField *f in layout.fields) {
        NSUInteger end = f.byteOffset + [self wasmFieldWidth:f.type];
        if (end > total) total = end;
    }
    return total;
}

// The RECORDED offset — see XTArm64Backend.arm64FieldOffset: for the rule.
+ (NSUInteger)wasmFieldOffset:(XTIRLayout *)layout index:(NSUInteger)idx {
    if (!layout || idx >= layout.fields.count) return [self wasmAggSize:layout];
    return layout.fields[idx].byteOffset;
}

#pragma mark - Type mapping

// A value's wasm VALUE type. Narrow ints, bool and pointers are i32; an
// aggregate value is represented by the i32 ADDRESS of its frame slot.
static NSString *wasmValType(XTIRType *t) {
    if (!t) return @"i32";
    switch (t.kind) {
        case XTIRTypeKindI64:
        case XTIRTypeKindU64: return @"i64";
        case XTIRTypeKindF32: return @"f32";
        case XTIRTypeKindF64: return @"f64";
        case XTIRTypeKindVec: return @"v128";
        default:              return @"i32";
    }
}

// The wasm SIMD shape prefix for a vector's lane type ("i32x4" etc.); nil for
// a lane wasm has no 128-bit shape for (never produced by the vectoriser).
static NSString *wasmLaneShape(XTIRType *lane) {
    if (!lane) return nil;
    switch (lane.kind) {
        case XTIRTypeKindI8:  case XTIRTypeKindU8:  return @"i8x16";
        case XTIRTypeKindI16: case XTIRTypeKindU16: return @"i16x8";
        case XTIRTypeKindI32: case XTIRTypeKindU32: return @"i32x4";
        case XTIRTypeKindF32:                       return @"f32x4";
        default:                                    return nil;
    }
}

static BOOL isMemOrVoid(XTIRType *t) {
    return !t || t.kind == XTIRTypeKindMemory || t.kind == XTIRTypeKindVoid;
}

static BOOL is64(XTIRType *t) {
    return t && (t.kind == XTIRTypeKindI64 || t.kind == XTIRTypeKindU64);
}

// ── Canonicalisation (spec §3.1: u8+u8 wraps) ──────────────────────────────
// Narrow values are kept canonical in their i32 local: sign-extended for
// signed types, zero-extended (masked) for unsigned/bool. Emitted after any
// op whose full-width result can leave the narrow range.
static NSString *canonSuffix(XTIRType *t) {
    if (!t) return nil;
    switch (t.kind) {
        case XTIRTypeKindI8:   return @"    i32.extend8_s\n";
        case XTIRTypeKindI16:  return @"    i32.extend16_s\n";
        case XTIRTypeKindU8:   return @"    i32.const 255\n    i32.and\n";
        case XTIRTypeKindU16:  return @"    i32.const 65535\n    i32.and\n";
        case XTIRTypeKindBool: return @"    i32.const 1\n    i32.and\n";
        default:               return nil;   // full-width / float / ptr
    }
}

#pragma mark - Module emission

// Module-level state, rebuilt per assemblyFromModule: call (file statics so
// the class-method style matches the sibling backends).
static NSMutableDictionary<NSString *, NSNumber *> *sSymAddr;    // name → linear addr
static BOOL threadVaBuf(void) {
    return sThreaded && sVaBufSize > 0 && sSymAddr[@"__xtc_va_buf"] != nil;
}
static NSMutableDictionary<NSNumber *, NSNumber *> *sConstAddr;  // constantId → addr
static uint32_t sDataEnd;
static uint64_t sDataOver; // the data's end when it passed 4 GB and sDataEnd wrapped (#1739)
static NSMutableArray<NSString *> *sDataSegments;
static NSMutableDictionary<NSString *, NSString *> *sImportSigs; // name → (param…)(result…)
static NSMutableDictionary<NSString *, NSString *> *sImportPkg;  // name → #package namespace
static BOOL sFatalImportError;   // a C-variadic import was called (task #34)

// task #34: a C-variadic import has no single wasm functype — the import's
// type was derived from the FIRST call site, and any call with a different
// arity left operands on the stack (invalid wasm, caught only at
// instantiation). There is also no C library on wasm32 to satisfy the
// import, so the honest answer is a hard error at codegen.
static void wasmRejectVariadicImport(XTIRSymbol *sym) {
    fprintf(stderr, "xcc-cg-wasm32: error: '%s' is a C-variadic import — its "
            "call sites have no single wasm type, and wasm32 has no C library "
            "to satisfy it. Use Stdio.printf, or a fixed-arity #package "
            "import.\n", sym.name.UTF8String);
    sFatalImportError = YES;
}
// A predicate past the table (LLVM's unordered and ordered/unordered tests,
// say) has no wasm mnemonic. It was read past the end of the array; it is
// refused instead.
static NSString *wasmCmpMn(NSString *const *table, NSUInteger count, NSUInteger pred) {
    if (pred < count) return table[pred];
    fprintf(stderr, "xcc-cg-wasm32: error: compare predicate %lu has no wasm lowering\n",
            (unsigned long)pred);
    sFatalImportError = YES;
    return table[0];
}
static NSMutableSet<NSString *> *sDefinedFns;
static NSMutableSet<NSString *> *sTodoNotes;
static XTIRModule *sMod;
// Stage 2: the ONE funcref table. Index 0 is reserved and never populated —
// a null slot reads as false (the respondsTo contract) and TRAPS if called
// (wasm-target.md §4). Every defined function gets an index; a function
// "address" anywhere in the program IS its table index.
static NSMutableDictionary<NSString *, NSNumber *> *sFnTableIndex;
static NSMutableArray<NSString *> *sFnTableOrder;
// call_indirect signatures: sig text "(param i32) (result i32)" → type name.
static NSMutableDictionary<NSString *, NSString *> *sIndirectTypes;
static BOOL sNeedsARC, sNeedsAlloc, sNeedsHeapInfo;
// The program asks how far a pointer's heap block runs (Par.spanOf, #1544).
static BOOL sNeedsSimd;
static BOOL sNeedsFwd;   // the program calls the forward-header runtime (#636)
static BOOL sNeedsCa;    // the program holds the class-array arena (ClassArena.xc, #636)
// ── emit-lib state ─────────────────────────────────────────────────────────
// The single relative data image (segment offset = global.get $__memory_base;
// every sSymAddr/sConstAddr value is an offset INTO it), the reloc word list
// (@[wordRel, @"fn"|@"data", value] — applied by __wasm_apply_relocs because
// a data segment cannot compute base+k; @[wordRel, @"ext", symName] for a
// word holding ANOTHER library's data address, filled through that library's
// imported __addr_ getter), and the __addr_ getter list (@[name, off] in
// placement order).
static NSMutableData *sLibImage;
static NSMutableArray<NSArray *> *sLibRelocs;
static NSMutableArray<NSArray *> *sAddrGetters;
// A library's standard-library state shared with other libraries (#1696):
// each name's word, the words the loader binds and the state each names, and
// their table's offset (0 for none). As the port's _shSlot/_shWords/_shTab.
static NSMutableDictionary<NSString *, NSNumber *> *sShSlot;
static NSMutableArray<NSNumber *> *sShWords;
static NSMutableArray<NSString *> *sShNames;
static uint32_t sShTab;
// ── link-libs state ────────────────────────────────────────────────────────
// Extern data symbols resolved through an imported __addr_<name> getter
// (name → package, plus a deterministic registration order; a library that
// references another library's data uses them too), and the app
// vtable words that hold a library data address (@[absWordAddr, symName] —
// patched by $__xtc_fixup_imports before the module inits run).
static NSMutableDictionary<NSString *, NSString *> *sExternAddrPkg;
static NSMutableArray<NSString *> *sExternAddrOrder;
static NSMutableArray<NSArray *> *sAppFixups;
// emit-lib: which non-Call runtime entry points the module reaches (Retain/
// Release and the weak family emit direct `call`s, not XTIROpCall insns, so
// the call-site import collector cannot see them).
static BOOL sNeedsWeakReg, sNeedsWeakUnreg;
// ProtoDispatch/ProtoLoad present: the module carries its own $__xtc_itab.
static BOOL sNeedsItab;
// -x-wasm32,return-call: emit tail calls (return_call / return_call_indirect)
// for calls in tail position. Off by default — the instructions are
// standardised and shipped in current engines, but the baseline module stays
// maximally portable unless asked.
static BOOL sTailCalls;
static NSMutableSet<NSString *> *sNewSuffixes;   // _xtc_new_<T> suffixes referenced

// The layout of an app's linear memory, low to high:
//   [0, 0x10000)            never used: an address below 0x10000 is a class id
//   [0x10000, +stack size)  the shadow stack; $__sp starts at its top and
//                           every frame push traps below $__stack_low
//   static data             up to $__data_end
//   library data            placed by the loader, from $__data_end up
//   heap                    from $__heap_base, growing the memory on demand
// Nothing grows into data: the stack is bounded below by its own check and
// the heap grows up from above all data. Everything below $__heap_base is data
// or stack, which is what makes the ARC "is this a heap object" guard a single
// compare. An app that links libraries exports $__heap_base mutable, and the
// loader moves it (and $__heap) above the last library's data.
static const uint32_t kWasmStackSize = 1u << 20;   // --stack-size changes it
static uint32_t sStackSize = 1u << 20;
// This module's heap base: the end of its static data (and, threaded, of the
// runtime words after it), on a 64 KiB boundary.
static uint32_t sHeapBase = 1u << 20;
// --stack-size: the shadow stack's size in bytes, on 16; 0 = the default.
+ (void)setStackSize:(NSUInteger)bytes {
    sStackSize = bytes ? (uint32_t)((bytes + 15) & ~(NSUInteger)15) : kWasmStackSize;
}

// ── Local naming: value id → wasm local number ──────────────────────────────
// The map is built per function by assignLocalsForFn:ctx: (below): the ids
// that appear in the FINAL body at -O1+ (so dead registered values — id gaps
// from aborted narrowings, DCE'd clones — get no local), every registered id
// at -O0. Locals are REUSED by live-range colouring per wasm value type
// (#2164); parameters keep the leading numbers, and every declared local is
// named after the smallest number its colour was given. The walk over the
// ids is ASCENDING, a set both compilers share, so the names agree.
static NSDictionary<NSNumber *, NSNumber *> *sValueRank;  // raw id → local number
static uint32_t vnum(uint32_t vid) {
    NSNumber *r = sValueRank ? sValueRank[@(vid)] : nil;
    return r ? r.unsignedIntValue : vid;
}

// ── Local reuse by live-range colouring ──────────────────────────────────────
// One wasm local per SSA value made a function's locals grow with its length
// (#2164). Values of the same wasm type whose live ranges do not overlap now
// share a local. The analysis has the shape of the arm64 back end's slot
// colouring:
//   * backward dataflow liveness with the SSA phi rule: a phi operand is an
//     edge use at the END of its predecessor (live-out of the predecessor);
//     a phi result is a def in its block;
//   * positions are DOUBLED and laid out in reverse postorder (so a definition
//     precedes its uses): a use sits at 2p, a definition at 2p+1;
//   * a value's interval starts at its definition and ends at the later of
//     its last read and the end of every block it is live-out of (a
//     block-granular over-approximation);
//   * loop extension, per back edge (target at or before the source in RPO):
//     a value live at the loop header (live-in of the header, or an edge read
//     into it) spans the whole loop, as does a value defined inside the loop
//     and live into a block outside it.
// Refused a shared local (each keeps a private local): parameters, values
// holding a frame address (pinned locals and aggregate slots), phi results
// and their inputs (a phi copy runs at a predecessor's end, outside the phi
// result's interval), terminators' results, and values with no remaining
// definition or no interval. The rest are assigned greedily by interval start
// (ties by value id) to the lowest-numbered local of their wasm type whose
// previous occupant's interval ended strictly before the new start.
+ (NSArray<NSString *> *)assignLocalsForFn:(XTIRFunction *)fn
                                       ctx:(XTWasmFnCtx *)ctx {
    NSArray<XTIRBlock *> *blocks = fn.blocks;
    NSUInteger nb = blocks.count;
    NSUInteger nIds = fn.nextValueId;

    NSMutableDictionary<NSNumber *, NSNumber *> *localOf = [NSMutableDictionary dictionary];
    uint32_t nextLocal = 0;
    // Parameters keep the wasm param locals they had (vnum before the new map).
    for (NSUInteger i = 0; i < fn.paramTypes.count; i++) {
        uint32_t num = vnum((uint32_t)i);
        localOf[@(i)] = @(num);
        if (num + 1 > nextLocal) nextLocal = num + 1;
    }

    // Values a shared local is refused for.
    NSMutableSet<NSNumber *> *defined = [NSMutableSet set];
    NSMutableSet<NSNumber *> *noShare = [NSMutableSet set];
    for (XTIRBlock *bb in blocks) {
        for (XTIRInsn *phi in bb.phiNodes) {
            if (phi.result) {
                [defined addObject:@(phi.result.valueId)];
                [noShare addObject:@(phi.result.valueId)];
            }
            for (XTIROperand *o in phi.operands)
                if (o.kind == XTIROperandKindUse) [noShare addObject:@(o.valueId)];
        }
        for (XTIRInsn *ins in bb.instructions)
            if (ins.result) [defined addObject:@(ins.result.valueId)];
        if (bb.terminator && bb.terminator.result)
            [noShare addObject:@(bb.terminator.result.valueId)];
    }
    for (NSNumber *k in ctx.pinnedOffset) [noShare addObject:k];
    for (NSNumber *k in ctx.aggSlot) [noShare addObject:k];

    // Successors (terminator block operands, in operand order) and phi-edge
    // reads (phi operand (pred, value) is a use at the end of pred).
    NSMutableArray<NSArray<NSNumber *> *> *succIdx = [NSMutableArray array];
    for (NSUInteger bi = 0; bi < nb; bi++) {
        NSMutableArray<NSNumber *> *s = [NSMutableArray array];
        XTIRInsn *t = blocks[bi].terminator;
        if (t) for (XTIROperand *o in t.operands)
            if (o.kind == XTIROperandKindBlock && o.blockRef) {
                NSUInteger si = [blocks indexOfObjectIdenticalTo:o.blockRef];
                if (si != NSNotFound) [s addObject:@(si)];
            }
        [succIdx addObject:s];
    }
    NSMutableArray<NSMutableArray<NSNumber *> *> *phiEdgeByPred = [NSMutableArray array];
    for (NSUInteger bi = 0; bi < nb; bi++) [phiEdgeByPred addObject:[NSMutableArray array]];
    for (NSUInteger bi = 0; bi < nb; bi++)
        for (XTIRInsn *phi in blocks[bi].phiNodes)
            for (NSUInteger k = 0; k + 1 < phi.operands.count; k += 2) {
                XTIROperand *bo = phi.operands[k], *vo = phi.operands[k + 1];
                if (bo.kind != XTIROperandKindBlock || !bo.blockRef) continue;
                if (vo.kind != XTIROperandKindUse) continue;
                NSUInteger predBi = [blocks indexOfObjectIdenticalTo:bo.blockRef];
                if (predBi != NSNotFound)
                    [phiEdgeByPred[predBi] addObject:@(vo.valueId)];
            }
    // Reverse postorder over the CFG (successors in operand order; any block
    // unreachable from the entry is rooted in block order after it) — the
    // block layout the positions below are numbered in.
    NSMutableArray<NSNumber *> *rpoOf = [NSMutableArray array];   // per block
    for (NSUInteger i = 0; i < nb; i++) [rpoOf addObject:@(-1)];
    {
        NSMutableArray<NSNumber *> *visited = [NSMutableArray array];
        for (NSUInteger i = 0; i < nb; i++) [visited addObject:@0];
        NSMutableArray<NSNumber *> *post = [NSMutableArray array];
        for (NSUInteger root = 0; root < nb; root++) {
            if (visited[root].boolValue) continue;
            visited[root] = @1;
            NSMutableArray<NSNumber *> *stackB = [NSMutableArray arrayWithObject:@(root)];
            NSMutableArray<NSNumber *> *stackI = [NSMutableArray arrayWithObject:@0];
            while (stackB.count) {
                NSUInteger b = stackB.lastObject.unsignedIntegerValue;
                NSUInteger i = stackI.lastObject.unsignedIntegerValue;
                NSArray<NSNumber *> *s = succIdx[b];
                if (i < s.count) {
                    stackI[stackI.count - 1] = @(i + 1);
                    NSUInteger t = s[i].unsignedIntegerValue;
                    if (!visited[t].boolValue) {
                        visited[t] = @1;
                        [stackB addObject:@(t)];
                        [stackI addObject:@0];
                    }
                } else {
                    [post addObject:@(b)];
                    [stackB removeLastObject];
                    [stackI removeLastObject];
                }
            }
        }
        for (NSUInteger k = 0; k < nb; k++)
            rpoOf[post[nb - 1 - k].unsignedIntegerValue] = @(k);
    }
    NSMutableArray<NSNumber *> *rpoBlock = [NSMutableArray array];    // rpo → block index
    for (NSUInteger k = 0; k < nb; k++) [rpoBlock addObject:@0];
    for (NSUInteger bi = 0; bi < nb; bi++)
        rpoBlock[rpoOf[bi].unsignedIntegerValue] = @(bi);

    // ── Positions, defs and uses. ─────────────────────────────────────────
    NSMutableArray<NSMutableSet<NSNumber *> *> *defSet = [NSMutableArray array];
    NSMutableArray<NSMutableSet<NSNumber *> *> *ueUse = [NSMutableArray array];
    NSMutableArray<NSMutableSet<NSNumber *> *> *phiResAt = [NSMutableArray array];
    NSMutableArray<NSMutableSet<NSNumber *> *> *phiEdge = [NSMutableArray array];
    NSMutableArray<NSNumber *> *blkEnd = [NSMutableArray array];      // per block
    NSMutableArray<NSNumber *> *blkStart = [NSMutableArray array];    // per block
    for (NSUInteger i = 0; i < nb; i++) {
        [defSet addObject:[NSMutableSet set]];
        [ueUse addObject:[NSMutableSet set]];
        [phiResAt addObject:[NSMutableSet set]];
        [phiEdge addObject:[NSMutableSet set]];
        [blkEnd addObject:@0];
        [blkStart addObject:@0];
    }
    NSMutableDictionary<NSNumber *, NSNumber *> *defPos = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *defBlock = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *lastUse = [NSMutableDictionary dictionary];
    NSInteger pos = 0;
    for (NSUInteger rk = 0; rk < nb; rk++) {
        NSUInteger bi = rpoBlock[rk].unsignedIntegerValue;
        XTIRBlock *b = blocks[bi];
        [blkStart replaceObjectAtIndex:bi withObject:@(pos)];
        NSMutableSet<NSNumber *> *defs = defSet[bi], *ue = ueUse[bi];
        for (XTIRInsn *phi in b.phiNodes) {
            if (phi.result) {
                defPos[@(phi.result.valueId)] = @(pos);
                defBlock[@(phi.result.valueId)] = @(bi);
                [defs addObject:@(phi.result.valueId)];
                [phiResAt[bi] addObject:@(phi.result.valueId)];
            }
            pos++;
        }
        for (XTIRInsn *insn in b.instructions) {
            for (XTIROperand *o in insn.operands) {
                if (o.kind != XTIROperandKindUse) continue;
                NSNumber *v = @(o.valueId);
                if (![defs containsObject:v]) [ue addObject:v];
                lastUse[v] = @(pos);
            }
            if (insn.result) {
                defPos[@(insn.result.valueId)] = @(pos);
                defBlock[@(insn.result.valueId)] = @(bi);
                [defs addObject:@(insn.result.valueId)];
            }
            pos++;
        }
        if (b.terminator) {
            for (XTIROperand *o in b.terminator.operands) {
                if (o.kind != XTIROperandKindUse) continue;
                NSNumber *v = @(o.valueId);
                if (![defs containsObject:v]) [ue addObject:v];
                lastUse[v] = @(pos);
            }
            pos++;
        }
        blkEnd[bi] = @(pos - 1);
    }
    for (NSUInteger bi = 0; bi < nb; bi++)
        for (NSNumber *v in phiEdgeByPred[bi]) [phiEdge[bi] addObject:v];

    // Backward dataflow to a fixpoint.
    NSMutableArray<NSMutableSet<NSNumber *> *> *liveIn = [NSMutableArray array];
    NSMutableArray<NSMutableSet<NSNumber *> *> *liveOut = [NSMutableArray array];
    for (NSUInteger i = 0; i < nb; i++) {
        [liveIn addObject:[NSMutableSet set]];
        [liveOut addObject:[NSMutableSet set]];
    }
    BOOL changed = YES;
    while (changed) {
        changed = NO;
        for (NSUInteger ri = nb; ri > 0; ri--) {
            NSUInteger bi = rpoBlock[ri - 1].unsignedIntegerValue;
            NSMutableSet<NSNumber *> *out = [phiEdge[bi] mutableCopy];
            for (NSNumber *sn in succIdx[bi]) {
                NSMutableSet *sin = [liveIn[sn.unsignedIntegerValue] mutableCopy];
                [sin minusSet:phiResAt[sn.unsignedIntegerValue]];
                [out unionSet:sin];
            }
            NSMutableSet<NSNumber *> *in = [ueUse[bi] mutableCopy];
            NSMutableSet *od = [out mutableCopy];
            [od minusSet:defSet[bi]];
            [in unionSet:od];
            if (![out isEqualToSet:liveOut[bi]] || ![in isEqualToSet:liveIn[bi]]) {
                liveOut[bi] = out; liveIn[bi] = in; changed = YES;
            }
        }
    }

    // Interval end = max(last read, end of any block the value is live-out of).
    NSMutableDictionary<NSNumber *, NSNumber *> *endByVal = [NSMutableDictionary dictionary];
    for (NSUInteger bi = 0; bi < nb; bi++) {
        NSInteger be = 2 * blkEnd[bi].integerValue + 2;
        for (NSNumber *v in liveOut[bi]) {
            NSNumber *cur = endByVal[v];
            if (!cur || be > cur.integerValue) endByVal[v] = @(be);
        }
    }
    NSMutableSet<NSNumber *> *allVals = [NSMutableSet setWithArray:defPos.allKeys];
    [allVals addObjectsFromArray:lastUse.allKeys];
    [allVals addObjectsFromArray:endByVal.allKeys];
    NSMutableDictionary<NSNumber *, NSNumber *> *ivStart = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *ivEnd = [NSMutableDictionary dictionary];
    for (NSNumber *v in allVals) {
        NSInteger st = defPos[v] ? 2 * defPos[v].integerValue + 1 : 0;  // 0 = param/entry-live
        NSInteger en = st;
        if (lastUse[v]) en = MAX(en, 2 * lastUse[v].integerValue);
        if (endByVal[v]) en = MAX(en, endByVal[v].integerValue);
        ivStart[v] = @(st);
        ivEnd[v] = @(en);
    }

    // Loop extension per back edge (target at or before the source in RPO; a
    // cross edge to an earlier RPO block is treated the same, which only
    // lengthens intervals).
    if (nb > 0) {
        NSMutableArray<NSMutableArray<NSNumber *> *> *predIdx = [NSMutableArray array];
        for (NSUInteger bi = 0; bi < nb; bi++) [predIdx addObject:[NSMutableArray array]];
        for (NSUInteger bi = 0; bi < nb; bi++)
            for (NSNumber *s in succIdx[bi]) [predIdx[s.unsignedIntegerValue] addObject:@(bi)];
        for (NSUInteger bi = 0; bi < nb; bi++) {
            XTIRInsn *t = blocks[bi].terminator;
            if (!t) continue;
            for (XTIROperand *o in t.operands) {
                if (o.kind != XTIROperandKindBlock || !o.blockRef) continue;
                NSUInteger hb = [blocks indexOfObjectIdenticalTo:o.blockRef];
                if (hb == NSNotFound) continue;
                if (rpoOf[hb].integerValue > rpoOf[bi].integerValue) continue;
                // Natural loop: hb plus everything that reaches bi without hb.
                NSMutableSet<NSNumber *> *inLoop = [NSMutableSet setWithObject:@(hb)];
                NSMutableArray<NSNumber *> *stack = [NSMutableArray array];
                if (bi != hb) { [inLoop addObject:@(bi)]; [stack addObject:@(bi)]; }
                while (stack.count) {
                    NSUInteger x = stack.lastObject.unsignedIntegerValue;
                    [stack removeLastObject];
                    for (NSNumber *pn in predIdx[x]) {
                        NSUInteger p = pn.unsignedIntegerValue;
                        if (p == hb || [inLoop containsObject:@(p)]) continue;
                        [inLoop addObject:@(p)];
                        [stack addObject:@(p)];
                    }
                }
                NSInteger loopLo = -1, loopHi = -1;
                for (NSNumber *bn in inLoop) {
                    NSUInteger b = bn.unsignedIntegerValue;
                    NSInteger lo = 2 * blkStart[b].integerValue;
                    NSInteger hi = 2 * blkEnd[b].integerValue + 2;
                    if (loopLo < 0 || lo < loopLo) loopLo = lo;
                    if (hi > loopHi) loopHi = hi;
                }
                NSMutableSet<NSNumber *> *liveAt = [NSMutableSet setWithSet:liveIn[hb]];
                [liveAt unionSet:liveOut[bi]];
                NSMutableSet<NSNumber *> *outsideLive = [NSMutableSet set];
                for (NSUInteger b = 0; b < nb; b++)
                    if (![inLoop containsObject:@(b)])
                        [outsideLive unionSet:liveIn[b]];
                for (NSNumber *v in ivStart.allKeys) {
                    NSInteger st = ivStart[v].integerValue;
                    NSInteger en = ivEnd[v].integerValue;
                    if ([liveAt containsObject:v]) {
                        if (loopLo < st) st = loopLo;
                        if (loopHi > en) en = loopHi;
                    }
                    NSNumber *db = defBlock[v];
                    if (db && [inLoop containsObject:db] && [outsideLive containsObject:v]) {
                        if (loopHi > en) en = loopHi;
                    }
                    ivStart[v] = @(st);
                    ivEnd[v] = @(en);
                }
            }
        }
    }

    // ── Assignment. Private locals first (in ascending id order), then the
    // shareable values greedily by interval start, ties by id.
    NSMutableArray<NSDictionary *> *declList = [NSMutableArray array];
    NSMutableArray<NSNumber *> *cands = [NSMutableArray array];
    NSUInteger declIdCount = ctx.orderedIds ? ctx.orderedIds.count : nIds;
    for (NSUInteger di = 0; di < declIdCount; di++) {
        XTIRValueId vid = ctx.orderedIds
            ? (XTIRValueId)ctx.orderedIds[di].unsignedIntegerValue : (XTIRValueId)di;
        if (vid < fn.paramTypes.count) continue;         // params are wasm params
        XTIRValue *v = fn.values[@(vid)];
        if (!v || isMemOrVoid(v.type)) continue;
        // A PINNED local (one whose address is taken) holds its frame ADDRESS,
        // not its value — the prologue below seeds it with `$fp + off`. Its
        // declared type must therefore be i32 whatever the value's type is.
        // Declaring it from the value type was invisible while every pinned
        // local was 32 bits or narrower (i32 either way), but `u64 v; u64@ p =
        // &v;` declared an i64 local and then `local.set` an i32 address into
        // it — a module the engine rejects outright ("local.set[0] expected
        // type i64, found i32.add of type i32"). A pinned f32/f64 was the same
        // shape waiting to happen.
        BOOL holdsAddr = (ctx.pinnedOffset[@(vid)] != nil) || (ctx.aggSlot[@(vid)] != nil);
        BOOL priv = holdsAddr || ![defined containsObject:@(vid)]
                 || [noShare containsObject:@(vid)]
                 || !ivStart[@(vid)] || !ivEnd[@(vid)];
        if (priv) {
            uint32_t num = nextLocal++;
            localOf[@(vid)] = @(num);
            [declList addObject:@{@"num":@(num),
                                  @"type":(holdsAddr ? @"i32" : wasmValType(v.type))}];
            [ctx.declared addObject:@(vid)];
        } else {
            [cands addObject:@(vid)];
        }
    }
    [cands sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        NSInteger sa = ivStart[a].integerValue, sb = ivStart[b].integerValue;
        if (sa != sb) return sa < sb ? NSOrderedAscending : NSOrderedDescending;
        return [a compare:b];
    }];
    NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *poolNums = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *poolEnds = [NSMutableDictionary dictionary];
    for (NSNumber *vn in cands) {
        XTIRValue *v = fn.values[vn];
        NSString *ty = wasmValType(v.type);
        NSInteger st = ivStart[vn].integerValue;
        NSInteger en = ivEnd[vn].integerValue;
        NSMutableArray<NSNumber *> *nums = poolNums[ty];
        if (!nums) {
            nums = [NSMutableArray array];
            poolNums[ty] = nums;
            poolEnds[ty] = [NSMutableArray array];
        }
        NSMutableArray<NSNumber *> *ends = poolEnds[ty];
        NSInteger pick = -1;
        for (NSUInteger i = 0; i < nums.count; i++) {
            if (ends[i].integerValue < st) {              // strictly before
                pick = nums[i].integerValue;
                ends[i] = @(en);
                break;
            }
        }
        if (pick < 0) {
            pick = nextLocal++;
            [nums addObject:@(pick)];
            [ends addObject:@(en)];
            [declList addObject:@{@"num":@(pick), @"type":ty}];
        }
        localOf[vn] = @(pick);
        [ctx.declared addObject:vn];
    }

    NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithCapacity:declList.count];
    for (NSDictionary *d in declList)
        [lines addObject:[NSString stringWithFormat:@"    (local $v%u %@)\n",
                          [d[@"num"] unsignedIntValue], d[@"type"]]];
    sValueRank = localOf;
    return lines;
}

static uint32_t alignUp32(uint32_t v, uint32_t a) { return (v + a - 1) & ~(a - 1); }

+ (void)todo:(NSString *)what {
    if ([sTodoNotes containsObject:what]) return;
    [sTodoNotes addObject:what];
    fprintf(stderr, "xcc-cg-wasm32: TODO: %s not lowered yet\n", what.UTF8String);
}

// Escape bytes into a WAT data-segment string literal.
static NSString *watStringLit(NSData *bytes) {
    NSMutableString *s = [NSMutableString string];
    const uint8_t *b = bytes.bytes;
    for (NSUInteger i = 0; i < bytes.length; i++) {
        uint8_t c = b[i];
        if (c >= 0x20 && c < 0x7F && c != '"' && c != '\\')
            [s appendFormat:@"%c", c];
        else
            [s appendFormat:@"\\%02x", c];
    }
    return s;
}

+ (NSString *)assemblyFromModule:(XTIRModule *)mod {
    sThreadSafeARC = sThreadSafeARCOverride >= 0
        ? (sThreadSafeARCOverride != 0)
        : [mod referencesSymbolNamed:@"_xt_thread_create"];

    sMod = mod;
    sSymAddr = [NSMutableDictionary dictionary];
    sConstAddr = [NSMutableDictionary dictionary];
    sDataSegments = [NSMutableArray array];
    sImportSigs = [NSMutableDictionary dictionary];
    sImportPkg = [NSMutableDictionary dictionary];
    sFatalImportError = NO;
    sDefinedFns = [NSMutableSet set];
    sTodoNotes = [NSMutableSet set];
    sFnTableIndex = [NSMutableDictionary dictionary];
    sFnTableOrder = [NSMutableArray array];
    sIndirectTypes = [NSMutableDictionary dictionary];
    sNewSuffixes = [NSMutableSet set];
    sNeedsARC = sNeedsAlloc = sNeedsHeapInfo = sNeedsSimd = NO;
    sNeedsFwd = NO;
    sNeedsCa = NO;
    sLibImage = sEmitLib ? [NSMutableData data] : nil;
    sLibRelocs = sEmitLib ? [NSMutableArray array] : nil;
    sAddrGetters = sEmitLib ? [NSMutableArray array] : nil;
    sShSlot = [NSMutableDictionary dictionary];
    sShWords = [NSMutableArray array];
    sShNames = [NSMutableArray array];
    sShTab = 0;
    sExternAddrPkg = (sLinkLibs || sEmitLib) ? [NSMutableDictionary dictionary] : nil;
    sExternAddrOrder = (sLinkLibs || sEmitLib) ? [NSMutableArray array] : nil;
    sAppFixups = sLinkLibs ? [NSMutableArray array] : nil;
    // sTailCalls is a caller-set mode (like sOptLevel), not per-module state.
    // Data starts ABOVE 0x10000: an instance's word 0 holds EITHER a vtable
    // ADDRESS or a small class id, and the RTTI downcast's discriminator is
    // `< 0x10000` — a vtable placed below 64 KiB would read as a class id
    // (the same guard the ARC runtime uses for the Map/Set sentinels).
    // A LIBRARY's addresses are RELATIVE to __memory_base (the loader places
    // it at ≥ 0x10000 and asserts so), so its own offsets start at 0. An app's
    // data starts above its shadow stack, which sits at 0x10000.
    sDataEnd = sEmitLib ? 0 : 0x10000 + sStackSize;
    sDataOver = 0;

    for (XTIRFunction *fn in mod.functions) [sDefinedFns addObject:fn.name];

    // ── Runtime prescan: which generated helpers does this module need, and
    // which functions go in the funcref table (all defined ones — an index is
    // the function's "address" and vtables/`^`/fn-pointers all use it).
    // App table: index 0 is the reserved null slot. Library table: indices are
    // RELATIVE to __table_base (the app's slot 0 stays the one null), 0-based.
    for (XTIRFunction *fn in mod.functions) {
        NSNumber *idx = @(sFnTableOrder.count + (sEmitLib ? 0 : 1));
        sFnTableIndex[fn.name] = idx;
        [sFnTableOrder addObject:fn.name];
    }
    BOOL needsCount = NO;
    BOOL needsDslot = NO;   // _xtc_dealloc_get / _set (#1605)
    for (XTIRSymbol *sym in mod.symbols) {
        // The dealloc slot's pair (#1605) is called as a declared function
        // (Memory.xc), not a runtime helper the lowering names.
        if ([sym.name isEqualToString:@"_xtc_dealloc_get"] || [sym.name isEqualToString:@"_xtc_dealloc_set"]
            || [sym.name isEqualToString:@"_xtc_alloc_usable"]) {
            sNeedsAlloc = YES;
            needsDslot = YES;
            continue;
        }
        if (sym.kind != XTIRSymbolKindRuntimeHelper) continue;
        if ([sym.name isEqualToString:@"_xtc_alloc"]) sNeedsAlloc = YES;
        // An owner's set-up writes forward headers with plain stores (#636):
        // retain and release walk them, and the walk is defined.
        else if ([sym.name isEqualToString:@"_xtc_fwd_headers"]) { sNeedsFwd = YES; sNeedsAlloc = YES; }
        else if ([sym.name isEqualToString:@"_xtc_count"]) { sNeedsAlloc = YES; needsCount = YES; }
        else if ([sym.name hasPrefix:@"_xtc_new_"]) {
            sNeedsAlloc = YES;
            [sNewSuffixes addObject:[sym.name substringFromIndex:@"_xtc_new_".length]];
        }
    }
    // Heap introspection (support/wasm32/lib/Heap.xc declares these as
    // bodyless externs): implemented over the allocator's own state, so
    // Heap.size() reports the REAL free pool, not a hollow constant.
    for (XTIRSymbol *sym in mod.symbols) {
        if (sym.kind != XTIRSymbolKindFunction) continue;
        if ([sym.name isEqualToString:@"_xtc_heap_free_bytes"]
            || [sym.name isEqualToString:@"_xtc_heap_total_bytes"]
            || [sym.name isEqualToString:@"_xtc_heap_largest"]) {
            sNeedsHeapInfo = YES;
            sNeedsAlloc = YES;   // the helpers read $__heap / $__bins
        }
        // par sizes a captured pointer from the heap block it points into
        // (Par.spanOf): the allocator keeps a registry of its large blocks,
        // as the native runtimes do (#1544).
        if ([sym.name isEqualToString:@"_xtc_simd_span"]) {
            sNeedsSimd = YES;
            sNeedsAlloc = YES;
        }
        if ([sym.name isEqualToString:@"_xtc_fwd_init"] || [sym.name isEqualToString:@"_xtc_fwd_init_n"]
            || [sym.name isEqualToString:@"_xtc_retain_fwd"] || [sym.name isEqualToString:@"_xtc_release_fwd"]) {
            sNeedsFwd = YES;
            sNeedsAlloc = YES;
        }
    }
    if (needsCount) [sNewSuffixes addObject:@"__count__"];   // marker, emitted below
    if (needsDslot) [sNewSuffixes addObject:@"__dslot__"];   // marker, emitted below
    // The class-array arena (#636), where the program kept it. As the port.
    for (XTIRFunction *fn in mod.functions)
        if ([fn.name isEqualToString:@"_xtc_classarray_block"]) sNeedsCa = YES;
    sNeedsWeakReg = sNeedsWeakUnreg = NO;
    sNeedsItab = NO;
    for (XTIRFunction *fn in mod.functions) {
        for (XTIRBlock *b in fn.blocks) {
            for (XTIRInsn *insn in b.instructions) {
                if (insn.opcode == XTIROpRetain || insn.opcode == XTIROpRelease
                    || insn.opcode == XTIROpAutorelease) sNeedsARC = YES;
                else if (insn.opcode == XTIROpWeakRegister) sNeedsWeakReg = YES;
                else if (insn.opcode == XTIROpWeakUnregister) sNeedsWeakUnreg = YES;
                else if (insn.opcode == XTIROpProtoDispatch
                         || insn.opcode == XTIROpProtoLoad) sNeedsItab = YES;
            }
        }
    }
    if (sNeedsARC) sNeedsAlloc = YES;    // dealloc reads the alloc header
    // An app that links libraries carries the ONE runtime for every module
    // (§12 #4 decision 3): emit and export the whole family even when the app
    // itself would not need a piece — a library's env import must find it.
    if (sLinkLibs) {
        sNeedsAlloc = YES;
        sNeedsHeapInfo = YES;
        sNeedsSimd = YES;  // a library's par block may size a pointer (#1544)
        sNeedsFwd = YES;   // a library may make forward headers (#636)
        [sNewSuffixes addObject:@"__count__"];
        [sNewSuffixes addObject:@"__dslot__"];
    }
    if (sEmitLib) {
        // A library defines only its per-type allocator STUBS (they bake this
        // module's table indices / element widths); everything else in the
        // runtime family stays undefined and resolves as an env import wired
        // to the app's exports.
        for (NSString *suffix in sNewSuffixes)
            if (![suffix isEqualToString:@"__count__"] && ![suffix isEqualToString:@"__dslot__"])
                [sDefinedFns addObject:[@"_xtc_new_" stringByAppendingString:suffix]];
    } else if (sNeedsAlloc) {
        [sDefinedFns addObject:@"_xtc_alloc"];
        [sDefinedFns addObject:@"_xtc_dealloc"];
        [sDefinedFns addObject:@"_xtc_count"];
        [sDefinedFns addObject:@"_xtc_weak_register"];
        [sDefinedFns addObject:@"_xtc_weak_unregister"];
        [sDefinedFns addObject:@"_xtc_weak_load"];
        if (sNeedsFwd) {
            [sDefinedFns addObject:@"_xtc_fwd_init"];
            [sDefinedFns addObject:@"_xtc_fwd_init_n"];
            [sDefinedFns addObject:@"_xtc_retain_fwd"];
            [sDefinedFns addObject:@"_xtc_release_fwd"];
        }
        if (sNeedsHeapInfo) {
            [sDefinedFns addObject:@"_xtc_heap_free_bytes"];
            [sDefinedFns addObject:@"_xtc_heap_total_bytes"];
            [sDefinedFns addObject:@"_xtc_heap_largest"];
        }
        if (sNeedsSimd)
            [sDefinedFns addObject:@"_xtc_simd_span"];
        if ([sNewSuffixes containsObject:@"__dslot__"]) {
            [sDefinedFns addObject:@"_xtc_dealloc_get"];
            [sDefinedFns addObject:@"_xtc_dealloc_set"];
            [sDefinedFns addObject:@"_xtc_alloc_usable"];
        }
        for (NSString *suffix in sNewSuffixes)
            if (![suffix isEqualToString:@"__count__"] && ![suffix isEqualToString:@"__dslot__"])
                [sDefinedFns addObject:[@"_xtc_new_" stringByAppendingString:suffix]];
    }

    // ── Data placement: string literals, globals, vtables, constants ───────
    sVaBufSize = 0;
    [self placeDataForModule:mod];
    sThreaded = sThreadSafeARC && !sEmitLib && !sLinkLibs;
    sSinitRun = [mod referencesSymbolNamed:@"_xtc_sinit_run"];
    // Each thread is an instance of ONE module on its shared memory; a wasm
    // library is a module of its own, wired to one instance. A module that
    // starts threads and is, or links, a library would spawn into nothing,
    // so it is refused here rather than handing back dead threads.
    if ((sEmitLib || sLinkLibs) && [mod referencesSymbolNamed:@"_xt_thread_create"]) {
        fprintf(stderr, "xcc-cg-wasm32: error: this module starts threads and %s; on wasm32 threads do not "
                "combine with wasm libraries yet (each thread is an instance of one module on shared memory, "
                "and a library is a module of its own). Build it as one program.\n",
                sEmitLib ? "is a library" : "links wasm libraries");
        sFatalImportError = YES;
    }
    // wasm32 memory: at most 4 GB, 1 GB shared for a program that starts
    // threads (#1739). As the port.
    {
        uint64_t dend = sDataOver ? sDataOver : (uint64_t)sDataEnd;
        if (dend > (sThreaded ? 0x3C000000ull : 0xF0000000ull)) {
            fprintf(stderr, "xcc-cg-wasm32: error: the program's global data ends at %llu bytes; wasm32 memory is 4 GB "
                    "(1 GB for a program that starts threads), so the data must stay under %s\n",
                    (unsigned long long)dend, sThreaded ? "960 MB" : "3.75 GB");
            sFatalImportError = YES;
        }
    }
    sRtWords = alignUp32(sDataEnd, 16);
    sHeapBase = alignUp32(sThreaded ? sRtWords + 32 : sDataEnd, 0x10000u);

    // ── Imports: every function symbol with no body is a host import from
    // the `env` package (the #package directive refines this later). The
    // signature is derived from the symbol's call sites.
    [self collectImportsForModule:mod];

    // Function bodies are emitted FIRST (into their own buffer) because they
    // discover the call_indirect signatures the module header must declare
    // (and, in the multi-module modes, the on-demand address-getter imports
    // and imported-function table slots).
    NSMutableString *fnsOut = [NSMutableString string];
    for (XTIRFunction *fn in mod.functions)
        [self emitFunction:fn module:mod into:fnsOut];
    if (sNeedsItab) [self emitItabHelperInto:fnsOut];
    if (sEmitLib) [self emitLibStubsInto:fnsOut];
    else if (sNeedsAlloc) [self emitRuntimeInto:fnsOut];
    if (sThreaded && sNeedsAlloc)
        fnsOut = [[self threadedRuntime:fnsOut] mutableCopy];
    if (sEmitLib) [self emitLibTailInto:fnsOut module:mod];
    if (sLinkLibs && sAppFixups.count) [self emitAppFixupInto:fnsOut];

    NSMutableString *out = [NSMutableString string];
    if (sEmitLib) {
        // ── Library module header (relocatable, dylink-shaped). The
        // `xtc-lib` marker line carries the two placement numbers the
        // loader's sidecar (.json) needs — xcc-ln-wasm32 reads it.
        [out appendFormat:@";; module %@ — generated by xcc-cg-wasm32 --emit-lib\n",
                          mod.name ?: @"?"];
        [out appendFormat:@";; xtc-lib data=%u table=%lu\n",
                          sDataEnd, (unsigned long)sFnTableOrder.count];
        [out appendString:@"(module\n"];
        [out appendString:@"  (import \"env\" \"memory\" (memory 0))\n"];
        [out appendString:
            @"  (import \"env\" \"__indirect_function_table\" (table 0 funcref))\n"];
        [out appendString:@"  (import \"env\" \"__memory_base\" (global $__memory_base i32))\n"];
        [out appendString:@"  (import \"env\" \"__table_base\" (global $__table_base i32))\n"];
        [out appendString:@"  (import \"env\" \"__sp\" (global $__sp (mut i32)))\n"];
        [out appendString:@"  (import \"env\" \"__stack_low\" (global $__stack_low (mut i32)))\n"];
        for (NSString *name in
             [sImportSigs.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            [out appendFormat:@"  (import \"%@\" \"%@\" (func $%@ %@))\n",
                              sImportPkg[name] ?: @"env", name, name, sImportSigs[name]];
        }
        if (sFnTableOrder.count) {
            [out appendString:@"  (elem (global.get $__table_base)"];
            for (NSString *name in sFnTableOrder) [out appendFormat:@" $%@", name];
            [out appendString:@")\n"];
        }
        for (NSString *sig in
             [sIndirectTypes.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            [out appendFormat:@"  (type $%@ (func %@))\n", sIndirectTypes[sig], sig];
        }
        // The ONE data segment: every symbol at its relative offset inside
        // the payload, placed at __memory_base. Reloc words ride as zero.
        if (sLibImage.length) {
            [sLibImage setLength:sDataEnd];
            [out appendFormat:@"  (data (global.get $__memory_base) \"%@\")\n",
                              watStringLit(sLibImage)];
        }
        [out appendString:fnsOut];
        [out appendString:@")\n"];
        sMod = nil;
        sValueRank = nil;
        return sFatalImportError ? nil : out;
    }

    [out appendFormat:@";; module %@ — generated by xcc-cg-wasm32\n", mod.name ?: @"?"];
    [out appendString:@"(module\n"];
    if (sThreaded)
        [out appendFormat:@"  (import \"env\" \"memory\" (memory %u %u shared))\n",
                          sHeapBase / 0x10000u + 16u, kWasmThreadedMaxPages];
    for (NSString *name in
         [sImportSigs.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        [out appendFormat:@"  (import \"%@\" \"%@\" (func $%@ %@))\n",
                          sImportPkg[name] ?: @"env", name, name, sImportSigs[name]];
    }
    // The stack and the data below the heap base, and one starter MiB of heap
    // above it; _xtc_alloc grows the memory beyond that.
    if (!sThreaded)
        [out appendFormat:@"  (memory (export \"memory\") %u)\n", sHeapBase / 0x10000u + 16u];
    uint32_t stackTop = 0x10000u + sStackSize;
    uint32_t stackLow = 0x10000u;
    if (sThreaded) {
        // This is the main thread's stack; every other thread's instance gets
        // its own stack (from the heap) and id from the loader.
        [out appendFormat:@"  (global $__sp (export \"__sp\") (mut i32) (i32.const %u))\n", stackTop];
        [out appendFormat:@"  (global $__stack_low (export \"__stack_low\") (mut i32) "
                          @"(i32.const %u))\n", stackLow];
        [out appendString:@"  (global $__tid (export \"__tid\") (mut i32) (i32.const 1))\n"];
        [out appendFormat:@"  (global $__xt_rt (export \"__xt_rt\") i32 (i32.const %u))\n", sRtWords];
    } else if (sLinkLibs) {
        // The loader wires each library to THIS module's memory, table,
        // stack globals and runtime: export the lot. The libraries import
        // $__sp and $__stack_low as mutable globals, so they are mutable here.
        [out appendFormat:@"  (global $__sp (export \"__sp\") (mut i32) (i32.const %u))\n",
                          stackTop];
        [out appendFormat:@"  (global $__stack_low (export \"__stack_low\") (mut i32) "
                          @"(i32.const %u))\n", stackLow];
        [out appendFormat:@"  (global $__data_end (export \"__data_end\") i32 "
                          @"(i32.const %u))\n", sDataEnd];
    } else {
        [out appendFormat:@"  (global $__sp (mut i32) (i32.const %u))\n", stackTop];
        [out appendFormat:@"  (global $__stack_low i32 (i32.const %u))\n", stackLow];
    }
    // Linking libraries, the loader moves the heap base (and the heap, before
    // anything is allocated) above the last library's data.
    if (sNeedsAlloc && sLinkLibs)
        [out appendFormat:@"  (global $__heap_base (export \"__heap_base\") (mut i32) (i32.const %u))\n",
                          sHeapBase];
    else if (sNeedsAlloc)
        [out appendFormat:@"  (global $__heap_base i32 (i32.const %u))\n", sHeapBase];
    if (sNeedsAlloc && !sThreaded) {
        if (sLinkLibs)
            [out appendFormat:@"  (global $__heap (export \"__heap\") (mut i32) (i32.const %u))\n", sHeapBase];
        else
            [out appendFormat:@"  (global $__heap (mut i32) (i32.const %u))\n", sHeapBase];
        [out appendString:@"  (global $__bins (mut i32) (i32.const 0))\n"];
        [out appendString:@"  (global $__freed (mut i32) (i32.const 0))\n"];
        if (sNeedsSimd)
            [out appendString:@"  (global $__simd (mut i32) (i32.const 0))\n"];
    }
    // The vararg pack buffer is each thread's own (#1246): the main thread's
    // is the static one, and the loader gives every thread it starts a
    // buffer of __va_buf_size bytes.
    if (threadVaBuf()) {
        [out appendFormat:@"  (global $__va_buf (export \"__va_buf\") (mut i32) (i32.const %u))\n",
                          [sSymAddr[@"__xtc_va_buf"] unsignedIntValue]];
        [out appendFormat:@"  (global $__va_buf_size (export \"__va_buf_size\") i32 (i32.const %u))\n", sVaBufSize];
    }
    // The funcref table (index 0 reserved-null) and the declared functypes
    // every call_indirect site is checked against.
    if (sFnTableOrder.count) {
        // A threaded app's table is exported too: the loader starts a thread
        // by calling its bound method through it, and runs a thread-safe
        // static initialiser through it.
        if (sLinkLibs || sThreaded || sSinitRun)
            [out appendFormat:@"  (table (export \"__indirect_function_table\") "
                              @"%lu funcref)\n",
                              (unsigned long)(sFnTableOrder.count + 1)];
        else
            [out appendFormat:@"  (table %lu funcref)\n",
                              (unsigned long)(sFnTableOrder.count + 1)];
        [out appendString:@"  (elem (i32.const 1)"];
        for (NSString *name in sFnTableOrder) [out appendFormat:@" $%@", name];
        [out appendString:@")\n"];
    }
    for (NSString *sig in
         [sIndirectTypes.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        [out appendFormat:@"  (type $%@ (func %@))\n", sIndirectTypes[sig], sig];
    }
    if (sThreaded) {
        // Passive data, copied in once by the first instance: a later
        // instance (a thread) on the same memory must not write it again.
        NSMutableString *init = [NSMutableString string];
        [init appendString:@"  (func $__xt_init_memory (export \"__xt_init_memory\")\n"];
        NSUInteger si = 0;
        for (NSString *seg in sDataSegments) {
            uint32_t addr = 0, len = 0;
            [out appendString:[self passiveSegment:seg address:&addr length:&len]];
            [init appendFormat:@"    i32.const %u\n    i32.const 0\n    i32.const %u\n"
                               @"    memory.init %lu\n    data.drop %lu\n",
                               addr, len, (unsigned long)si, (unsigned long)si];
            si++;
        }
        if (sNeedsAlloc)
            [init appendFormat:@"    i32.const %u\n    i32.const %u\n    i32.atomic.store\n", sRtWords, sHeapBase];
        [init appendString:@"  )\n"];
        [out appendString:init];
    } else
        for (NSString *seg in sDataSegments) [out appendString:seg];
    [out appendString:fnsOut];

    // ── The entry export: run the module inits, then main. An app that
    // links libraries first patches its own vtable words that hold library
    // data addresses (the loader has wired the __addr_ getters by the time
    // main is callable).
    XTIRFunction *mainFn = nil;
    for (XTIRFunction *fn in mod.functions)
        if ([fn.name isEqualToString:@"main"]) { mainFn = fn; break; }
    if (mainFn) {
        BOOL mainReturns = !isMemOrVoid(mainFn.returnType)
                        && mainFn.returnType.kind != XTIRTypeKindAgg;
        // (argc, argv) only for a main that takes parameters: the loader builds
        // argv (on the module's heap) only when the export asks for them, so a
        // main(void) program's heap is untouched (#457).
        NSUInteger np = 0;
        for (XTIRType *pt0 in mainFn.paramTypes) if (!isMemOrVoid(pt0)) np++;
        if (np > 0)
            [out appendString:@"  (func (export \"main\") (param $argc i32) (param $argv i32) (result i32)\n"];
        else
            [out appendString:@"  (func (export \"main\") (result i32)\n"];
        if (sLinkLibs && sAppFixups.count)
            [out appendString:@"    call $__xtc_fixup_imports\n"];
        for (NSString *initName in mod.moduleInitFunctionNames)
            [out appendFormat:@"    call $%@\n", initName];
        // One zero per DECLARED parameter of main. This wrapper is exported
        // with no parameters (the generated loader calls `exports.main()`), so
        // whatever main takes has to be supplied here — and it used to supply
        // nothing at all. `i32 main(i32 argc, u8** argv)` therefore emitted
        // `call $main` with an empty stack, and the module was rejected by
        // every host before a single instruction ran:
        //     not enough arguments on the stack for call (need 2, got 0)
        // A one-line program is enough to trigger it, so EVERY wasm32 build
        // whose main takes argc/argv was broken (blewit FINDINGS #18b, which
        // read it as a ten-argument-call limit because that is the shape it
        // was found in).
        //
        // argc = 0 and argv = NULL: a wasm module has no command line, and a
        // conforming program reads neither when argc is 0. Passing a fake
        // non-null argv would let `argv[0]` quietly return garbage instead of
        // trapping.
        //
        // The wrapper takes (argc, argv) from the loader now (#457), which builds
        // argv in linear memory from node's command line (a page: argc 1); main's
        // first two i32 parameters get them. A host that calls exports.main()
        // with nothing passes zeros, the old answer.
        NSUInteger k = 0;
        for (XTIRType *pt in mainFn.paramTypes) {
            if (isMemOrVoid(pt)) continue;      // the memory token is not a wasm param
            NSString *vt = wasmValType(pt);
            if (k < 2 && [vt isEqualToString:@"i32"])
                [out appendString:(k == 0 ? @"    local.get $argc\n" : @"    local.get $argv\n")];
            else
                [out appendFormat:@"    %@.const 0\n", vt];
            k++;
        }
        [out appendString:@"    call $main\n"];
        if (!mainReturns) [out appendString:@"    i32.const 0\n"];
        else if (is64(mainFn.returnType)) [out appendString:@"    i32.wrap_i64\n"];
        [out appendString:@"  )\n"];
        } else if (!sEmitLib) {
        // No main: a module another one loads (a plugin, bundles-and-plugins.md
        // §4). The loader runs its module inits through this before any call.
        [out appendString:@"  (func (export \"_xt_init\")\n"];
        for (NSString *initName in mod.moduleInitFunctionNames)
            [out appendFormat:@"    call $%@\n", initName];
        [out appendString:@"  )\n"];
    }
    [out appendString:@")\n"];
    sMod = nil;
    sValueRank = nil;
    return sFatalImportError ? nil : out;
}

#pragma mark - Data placement

// emit-lib: write bytes into the single relative image at `at`.
+ (void)libPlace:(NSData *)bytes at:(uint32_t)at {
    if (sLibImage.length < at + bytes.length)
        [sLibImage setLength:at + bytes.length];
    if (bytes.length)
        [sLibImage replaceBytesInRange:NSMakeRange(at, bytes.length)
                             withBytes:bytes.bytes];
}

// The import signature of a bodyless external's SHELL function — used when
// an imported method is referenced by a vtable entry or taken as a value, so
// no call site exists to derive the signature from.
+ (NSString *)signatureFromShell:(XTIRFunction *)fn {
    NSMutableString *sig = [NSMutableString string];
    if (fn.returnType && fn.returnType.kind == XTIRTypeKindAgg)
        [sig appendString:@"(param i32) "];                     // sret
    for (XTIRType *t in fn.paramTypes) {
        if (isMemOrVoid(t)) continue;
        [sig appendFormat:@"(param %@) ", wasmValType(t)];
    }
    if (fn.returnType && !isMemOrVoid(fn.returnType)
        && fn.returnType.kind != XTIRTypeKindAgg)
        [sig appendFormat:@"(result %@)", wasmValType(fn.returnType)];
    return [sig stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

// task #31: the spelled export/import label, when overload mangling renamed
// the symbol — rides as an expname_<name> attribute key (sema guarantees at
// most one extern per spelled name, so first match is the only match).
static NSString *wasmExportNameOf(XTIRSymbol *sym, NSString *fallback) {
    for (NSString *key in sym.attributes)
        if ([key hasPrefix:@"expname_"] && [sym.attributes[key] boolValue])
            return [key substringFromIndex:8];
    return fallback;
}

// link-libs: the package a library-owned symbol rides in (pkg_<X> attribute,
// stamped by the front end when the declaration came out of a `.xtc.iface`).
+ (NSString *)packageOfSymbol:(XTIRSymbol *)sym {
    for (NSString *key in
         [sym.attributes.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        if ([key hasPrefix:@"pkg_"] && [sym.attributes[key] boolValue])
            return [key substringFromIndex:4];
    }
    return @"env";
}

// link-libs: give an IMPORTED function a slot in the app's own funcref table
// (dedup'd), registering its import from the shell signature when no call
// site did. The slot's funcref is the import — calling it forwards through
// the loader's thunk into the library — so a table INDEX for an imported
// function is as good as one for a local function. An --emit-lib module does
// the same for ANOTHER library's function: the slot is in its own elem
// segment, relative to __table_base like its local functions.
+ (uint32_t)ensureImportedFnSlot:(XTIRSymbol *)sym {
    NSNumber *have = sFnTableIndex[sym.name];
    if (have) return have.unsignedIntValue;
    if (!sImportSigs[sym.name]) {
        if ([sym.attributes[@"variadic"] boolValue]
            && [sym.attributes[@"cabi"] boolValue])
            wasmRejectVariadicImport(sym);
        sImportSigs[sym.name] = [self signatureFromShell:sym.function];
        NSString *pkg = [self packageOfSymbol:sym];
        if (![pkg isEqualToString:@"env"]) sImportPkg[sym.name] = pkg;
    }
    uint32_t idx = (uint32_t)(sFnTableOrder.count + (sEmitLib ? 0 : 1)); // app: 0 stays null
    sFnTableIndex[sym.name] = @(idx);
    [sFnTableOrder addObject:sym.name];
    return idx;
}

// link-libs: resolve an extern data symbol through an imported
// `__addr_<name>` getter the library exports; registration is on demand and
// in first-reference order.
+ (void)ensureAddrGetterImport:(XTIRSymbol *)sym {
    NSString *impName = [@"__addr_" stringByAppendingString:sym.name];
    if (sExternAddrPkg[sym.name]) return;
    sExternAddrPkg[sym.name] = [self packageOfSymbol:sym];
    [sExternAddrOrder addObject:sym.name];
    sImportSigs[impName] = @"(result i32)";
    NSString *pkg = sExternAddrPkg[sym.name];
    if (![pkg isEqualToString:@"env"]) sImportPkg[impName] = pkg;
}

+ (void)placeDataForModule:(XTIRModule *)mod {
    for (XTIRSymbol *sym in mod.symbols) {
        if (sym.kind == XTIRSymbolKindStringLit) {
            NSMutableData *bytes = [NSMutableData dataWithData:sym.stringBytes ?: [NSData data]];
            // NUL-terminate (the sibling backends emit .asciz).
            uint8_t nul = 0; [bytes appendBytes:&nul length:1];
            sSymAddr[sym.name] = @(sDataEnd);
            if (sEmitLib) [self libPlace:bytes at:sDataEnd];
            else [sDataSegments addObject:
                [NSString stringWithFormat:@"  (data (i32.const %u) \"%@\") ;; %@\n",
                    sDataEnd, watStringLit(bytes), sym.name]];
            sDataEnd = alignUp32(sDataEnd + (uint32_t)bytes.length, 8);
        } else if (sym.kind == XTIRSymbolKindDataGlobal) {
            if (sym.isExternalGlobal) {
                // A library-owned global: its address arrives at run time
                // through the library's exported __addr_ getter.
                if (sLinkLibs) { [self ensureAddrGetterImport:sym]; continue; }
                [self todo:@"extern data global (multi-module)"]; continue;
            }
            uint32_t size = (uint32_t)[self wasmFieldWidth:sym.globalType] ?: 1;
            if ([sym.name isEqualToString:@"__xtc_va_buf"]) sVaBufSize = size;
            sSymAddr[sym.name] = @(sDataEnd);
            NSData *init = sym.initialBytes;
            if (init.length) {
                // A scalar float global carries the abstract value as 8 IEEE
                // double bits; an f32 slot needs them narrowed. Aggregate
                // images are already leaf-width at recorded offsets — with
                // equal widths and little-endian both sides, verbatim.
                if (sym.globalType.kind == XTIRTypeKindF32 && init.length == 8) {
                    double d; memcpy(&d, init.bytes, 8);
                    float f = (float)d;
                    init = [NSData dataWithBytes:&f length:4];
                }
                if (sEmitLib) [self libPlace:init at:sDataEnd];
                else [sDataSegments addObject:
                    [NSString stringWithFormat:@"  (data (i32.const %u) \"%@\") ;; %@\n",
                        sDataEnd, watStringLit(init), sym.name]];
            }
            // Zero-init globals need no segment: linear memory starts zeroed.
            // An EXPORTED global (extern + initialiser, §6) publishes its
            // linear-memory ADDRESS as an immutable wasm global — JS reads
            // and writes the value through the exported memory at it. A
            // LIBRARY's addresses are not constants, so it publishes an
            // __addr_ getter instead (every data global gets one below).
            if (!sEmitLib && [sym.attributes[@"exported"] boolValue])
                [sDataSegments addObject:[NSString stringWithFormat:
                    @"  (global $__exp_%@ (export \"%@\") i32 (i32.const %u))\n",
                    sym.name, sym.name, sSymAddr[sym.name].unsignedIntValue]];
            // A `static` global is the library's own: no getter (#1635).
            if (sEmitLib && ![sym.attributes[@"local"] boolValue])
                [sAddrGetters addObject:@[sym.name, @(sSymAddr[sym.name].unsignedIntValue)]];
            if ((uint64_t)sDataEnd + size > 0xFFFFFFFFull && (uint64_t)sDataEnd + size > sDataOver)
                sDataOver = (uint64_t)sDataEnd + size;
            sDataEnd = alignUp32(sDataEnd + size, 8);
        }
    }
    // ── Vtables: TWO passes, because they cross-reference — a vtable's
    // entry 0 links its PARENT's vtable, entry 1 its conformance itable
    // ($itbl — itself a vtable-kind symbol of (__protoid, $itab) pairs), so
    // every vtable's ADDRESS must exist before any vtable's WORDS encode.
    for (XTIRSymbol *sym in mod.symbols) {
        if (sym.kind != XTIRSymbolKindVTable) continue;
        if (sym.isExternalGlobal) {
            // An imported class's vtable is DEFINED IN ITS LIBRARY; the app
            // reaches it through the library's __addr_ getter (RTTI compares
            // vtable ADDRESSES, so a local copy would break the downcast).
            // A library imports the getter on first reference instead.
            if (sLinkLibs) [self ensureAddrGetterImport:sym];
            else if (!sEmitLib) [self todo:[NSString stringWithFormat:
                @"extern vtable '%@' (multi-module)", sym.name]];
            continue;
        }
        sSymAddr[sym.name] = @(sDataEnd);
        if (sEmitLib)
            [sAddrGetters addObject:@[sym.name, @(sDataEnd)]];
        NSUInteger n = (sym.vtableEntryNames ?: @[]).count;
        sDataEnd = alignUp32(sDataEnd + (uint32_t)(n * 4), 8);
    }
    // A library's standard-library state shared with other libraries
    // (#1696): reached through a word of its own, which its relocations point
    // at its own copy and the loader then at the copy the program uses. As
    // the port.
    for (XTIRSymbol *sym in (sEmitLib ? mod.symbols : @[])) {
        if (sym.isExternalGlobal || ![sym.attributes[@"interpose"] boolValue]) continue;
        if (sym.kind != XTIRSymbolKindDataGlobal && sym.kind != XTIRSymbolKindVTable) continue;
        NSNumber *own = sSymAddr[sym.name];
        if (!own) continue;
        sShSlot[sym.name] = @(sDataEnd);
        [sShWords addObject:@(sDataEnd)];
        [sShNames addObject:sym.name];
        [sLibRelocs addObject:@[@(sDataEnd), @"data", own]];
        sDataEnd += 4;
    }
    sDataEnd = alignUp32(sDataEnd, 8);
    for (XTIRSymbol *sym in mod.symbols) {
        if (sym.kind != XTIRSymbolKindVTable) continue;
        if (sym.isExternalGlobal) continue;
        // One 4-byte word per slot. An entry resolves as, in order:
        //   ""/"_"          → 0 (empty slot: falsy for respondsTo, traps if
        //                       dispatched — the funcref index-0 contract)
        //   __protoid_<n>   → the literal protocol id
        //   a function name → its FUNCREF TABLE INDEX
        //   a data symbol   → its linear-memory ADDRESS (parent vtbl / $itbl
        //                     / $itab references)
        // A library's index/address words cannot be computed by a data
        // segment — they are emitted as ZERO and patched by
        // __wasm_apply_relocs. A word naming ANOTHER module's symbol takes
        // an imported-function table slot (functions) or a fixup through the
        // owning library's __addr_ getter (data): in an app, applied before
        // the module inits run; in a library, by __wasm_apply_relocs.
        NSArray<NSString *> *entries = sym.vtableEntryNames ?: @[];
        NSMutableData *words = [NSMutableData dataWithLength:entries.count * 4];
        uint32_t *w = words.mutableBytes;
        uint32_t base = sSymAddr[sym.name].unsignedIntValue;
        for (NSUInteger i = 0; i < entries.count; i++) {
            NSString *e = entries[i];
            if (e.length == 0 || [e isEqualToString:@"_"]) { w[i] = 0; continue; }
            if ([e hasPrefix:@"__protoid_"]) {
                w[i] = (uint32_t)[e substringFromIndex:@"__protoid_".length].longLongValue;
                continue;
            }
            NSNumber *idx = sFnTableIndex[e];
            if (idx) {
                if (sEmitLib) {
                    w[i] = 0;
                    [sLibRelocs addObject:@[@(base + i * 4), @"fn", idx]];
                } else {
                    w[i] = idx.unsignedIntValue;
                }
                continue;
            }
            NSNumber *addr = sSymAddr[e];
            if (addr) {
                if (sEmitLib) {
                    w[i] = 0;
                    [sLibRelocs addObject:@[@(base + i * 4), @"data", addr]];
                    // …and bound with the state it names (#1696).
                    if (sShSlot[e]) {
                        [sShWords addObject:@(base + (uint32_t)i * 4)];
                        [sShNames addObject:e];
                    }
                } else {
                    w[i] = addr.unsignedIntValue;
                }
                continue;
            }
            XTIRSymbol *ext = [mod symbolForName:e];
            if ((sLinkLibs || sEmitLib) && ext && ext.kind == XTIRSymbolKindFunction
                && ext.function) {
                uint32_t slot = [self ensureImportedFnSlot:ext];
                if (sEmitLib) {
                    w[i] = 0;
                    [sLibRelocs addObject:@[@(base + i * 4), @"fn", @(slot)]];
                } else {
                    w[i] = slot;
                }
                continue;
            }
            if ((sLinkLibs || sEmitLib) && ext
                && (ext.kind == XTIRSymbolKindVTable
                    || ext.kind == XTIRSymbolKindDataGlobal)
                && ext.isExternalGlobal) {
                [self ensureAddrGetterImport:ext];
                w[i] = 0;
                if (sEmitLib) [sLibRelocs addObject:@[@(base + i * 4), @"ext", e]];
                else [sAppFixups addObject:@[@(base + i * 4), e]];
                continue;
            }
            // A word that names neither a function nor data would be a null
            // method slot: refused.
            fprintf(stderr, "xcc-cg-wasm32: error: vtable entry '%s' resolves to neither "
                    "function nor data\n", e.UTF8String);
            sFatalImportError = YES;
            w[i] = 0;
        }
        if (sEmitLib) [self libPlace:words at:base];
        else [sDataSegments addObject:
            [NSString stringWithFormat:@"  (data (i32.const %u) \"%@\") ;; %@\n",
                base, watStringLit(words), sym.name]];
    }
    // The words to bind (#1696): a count, then each word's offset and its
    // symbol's name's, then the names; __wasm_apply_relocs hands it to the
    // loader's env.__xcc_std_bind once its relocations are done. As the port.
    if (sEmitLib && sShWords.count) {
        uint32_t n = (uint32_t)sShWords.count;
        sShTab = sDataEnd;
        NSMutableData *tb = [NSMutableData data];
        uint32_t v = n;
        [tb appendBytes:&v length:4];
        uint32_t nameAt = sShTab + 4 + n * 8;
        for (uint32_t i = 0; i < n; i++) {
            v = sShWords[i].unsignedIntValue;
            [tb appendBytes:&v length:4];
            [tb appendBytes:&nameAt length:4];
            nameAt += (uint32_t)[sShNames[i] lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1;
        }
        for (NSString *nm in sShNames)
            [tb appendBytes:nm.UTF8String length:[nm lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1];
        [self libPlace:tb at:sShTab];
        sDataEnd = alignUp32(sDataEnd + (uint32_t)tb.length, 8);
        sImportSigs[@"__xcc_std_bind"] = @"(param i32)";
    }
    // Constant-pool aggregates (ConstAgg operands) — flattened to bytes at
    // the RECORDED layout offsets; read-only, so the SSA value can alias the
    // pool address directly.
    for (NSUInteger i = 0; i < mod.constants.count; i++) {
        NSData *bytes = [self bytesOfConstant:mod.constants[i]];
        if (!bytes.length) continue;
        sConstAddr[@(i)] = @(sDataEnd);
        if (sEmitLib) [self libPlace:bytes at:sDataEnd];
        else [sDataSegments addObject:
            [NSString stringWithFormat:@"  (data (i32.const %u) \"%@\") ;; const %lu\n",
                sDataEnd, watStringLit(bytes), (unsigned long)i]];
        sDataEnd = alignUp32(sDataEnd + (uint32_t)bytes.length, 8);
    }
}

// Flatten a structured constant into its in-memory image: leaves LE at their
// widths, aggregate elements at the RECORDED field offsets (gaps stay zero).
+ (NSData *)bytesOfConstant:(XTIRConstant *)c {
    if (!c) return [NSData data];
    switch (c.kind) {
        case XTIRConstantKindInt: {
            uint32_t w = c.type ? (c.type.byteWidth ?: 4) : 4;
            uint64_t v = (uint64_t)c.intValue;
            uint8_t b[8];
            for (uint32_t i = 0; i < w && i < 8; i++) b[i] = (uint8_t)(v >> (8 * i));
            return [NSData dataWithBytes:b length:MIN(w, 8u)];
        }
        case XTIRConstantKindFloat: {
            uint64_t raw = c.floatRawBytes;
            double d; memcpy(&d, &raw, 8);
            if (c.type && c.type.kind == XTIRTypeKindF32) {
                float f = (float)d;
                return [NSData dataWithBytes:&f length:4];
            }
            return [NSData dataWithBytes:&d length:8];
        }
        case XTIRConstantKindString:
            return c.stringBytes ?: [NSData data];
        case XTIRConstantKindAgg: {
            XTIRLayout *lay = c.type.layout;
            NSMutableData *buf =
                [NSMutableData dataWithLength:[self wasmAggSize:lay]];
            NSUInteger n = MIN(lay.fields.count, c.elements.count);
            for (NSUInteger i = 0; i < n; i++) {
                NSData *fb = [self bytesOfConstant:c.elements[i]];
                NSUInteger off = lay.fields[i].byteOffset;
                if (off + fb.length <= buf.length)
                    [buf replaceBytesInRange:NSMakeRange(off, fb.length)
                                   withBytes:fb.bytes];
            }
            return buf;
        }
    }
    return [NSData data];
}

#pragma mark - Import signatures

+ (NSString *)signatureForCallTo:(XTIRSymbol *)sym insn:(XTIRInsn *)insn fn:(XTIRFunction *)fn {
    NSMutableString *sig = [NSMutableString string];
    // An aggregate result: the call site pushes a leading sret pointer and
    // takes no result, as the defining module's function is declared.
    BOOL sret = insn.result && insn.result.type.kind == XTIRTypeKindAgg;
    if (sret) [sig appendString:@"(param i32) "];
    for (NSUInteger i = 1; i < insn.operands.count; i++) {
        XTIROperand *op = insn.operands[i];
        XTIRType *t = (op.kind == XTIROperandKindUse)
            ? fn.values[@(op.valueId)].type : op.type;
        if (isMemOrVoid(t)) continue;
        [sig appendFormat:@"(param %@) ", wasmValType(t)];
    }
    if (insn.result && !isMemOrVoid(insn.result.type) && !sret)
        [sig appendFormat:@"(result %@)", wasmValType(insn.result.type)];
    return [sig stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

// The declared functype for an indirect-call site: params from the pushed
// argument value types (sret first when the result is an aggregate), result
// from the instruction's. Interned; the name feeds `call_indirect (type $n)`.
+ (NSString *)indirectTypeForArgs:(NSArray<XTIRType *> *)argTypes
                           result:(XTIRType * _Nullable)resType {
    NSMutableString *sig = [NSMutableString string];
    BOOL sret = resType && resType.kind == XTIRTypeKindAgg;
    if (sret) [sig appendString:@"(param i32) "];
    for (XTIRType *t in argTypes) [sig appendFormat:@"(param %@) ", wasmValType(t)];
    if (resType && !isMemOrVoid(resType) && !sret)
        [sig appendFormat:@"(result %@)", wasmValType(resType)];
    NSString *key = [sig stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceCharacterSet]];
    NSString *name = sIndirectTypes[key];
    if (!name) {
        name = [NSString stringWithFormat:@"it%lu", (unsigned long)sIndirectTypes.count];
        sIndirectTypes[key] = name;
    }
    return name;
}

+ (void)collectImportsForModule:(XTIRModule *)mod {
    for (XTIRFunction *fn in mod.functions) {
        for (XTIRBlock *b in fn.blocks) {
            NSMutableArray<XTIRInsn *> *all = [NSMutableArray arrayWithArray:b.instructions];
            if (b.terminator) [all addObject:b.terminator];
            for (XTIRInsn *insn in all) {
                if (insn.opcode != XTIROpCall && insn.opcode != XTIROpCallCloaked
                    && insn.opcode != XTIROpCallBanked) continue;
                if (insn.operands.count < 1
                    || insn.operands[0].kind != XTIROperandKindSym) continue;
                XTIRSymbol *sym = [mod symbolForId:insn.operands[0].symbolId];
                if (!sym || [sDefinedFns containsObject:sym.name]) continue;
                // A bodyless external carries a SHELL XTIRFunction (empty
                // entry, no terminator) on its symbol, so "has a function
                // object" is not the test — "is among the module's defined
                // functions" is. Runtime helpers resolve the same way (host
                // imports) until their wasm-side implementations land.
                if (sym.kind != XTIRSymbolKindFunction
                    && sym.kind != XTIRSymbolKindRuntimeHelper) continue;
                if (!sImportSigs[sym.name]) {
                    if ([sym.attributes[@"variadic"] boolValue]
                        && [sym.attributes[@"cabi"] boolValue])
                        wasmRejectVariadicImport(sym);
                    sImportSigs[sym.name] = [self signatureForCallTo:sym insn:insn fn:fn];
                    // The `#package` binding rides as a pkg_<name> attribute;
                    // default package is "env".
                    for (NSString *key in sym.attributes) {
                        if ([key hasPrefix:@"pkg_"] && [sym.attributes[key] boolValue]) {
                            sImportPkg[sym.name] = [key substringFromIndex:4];
                            break;
                        }
                    }
                }
            }
        }
    }
    // A library reaches the APP's runtime through env imports (decision 3).
    // Retain/Release and the weak family are emitted as direct `call`s by
    // their opcodes (no XTIROpCall to derive from), and the _xtc_new_ stubs
    // call _xtc_alloc — declare those imports here with their fixed shapes.
    if (sEmitLib) {
        if (sNeedsARC) {
            sImportSigs[@"__xtc_retain"] = @"(param i32)";
            sImportSigs[@"__xtc_release"] = @"(param i32)";
        }
        if (sNeedsWeakReg)
            sImportSigs[@"_xtc_weak_register"] = @"(param i32) (param i32)";
        if (sNeedsWeakUnreg)
            sImportSigs[@"_xtc_weak_unregister"] = @"(param i32)";
        if (sNeedsAlloc)
            sImportSigs[@"_xtc_alloc"] = @"(param i32) (param i32) (param i32) (result i32)";
    }
}

#pragma mark - Function emission

+ (void)emitFunction:(XTIRFunction *)fn module:(XTIRModule *)mod into:(NSMutableString *)out {
    XTWasmFnCtx *ctx = [XTWasmFnCtx new];
    ctx.fn = fn;
    ctx.pinnedOffset = [NSMutableDictionary dictionary];
    ctx.aggSlot = [NSMutableDictionary dictionary];
    ctx.declared = [NSMutableSet set];
    ctx.hasSret = fn.returnType && fn.returnType.kind == XTIRTypeKindAgg;

    // ── Local-name map (-O1+): the rank of every value id that appears in
    // the FINAL body (params included), ascending — see sValueRank above.
    // Dead registered values (id gaps) get no local, no slot, no name.
    sValueRank = nil;
    ctx.orderedIds = nil;
    if (sOptLevel >= 1) {
        NSMutableSet<NSNumber *> *seen = [NSMutableSet set];
        for (NSUInteger i = 0; i < fn.paramTypes.count; i++) [seen addObject:@(i)];
        for (XTIRBlock *bb in fn.blocks) {
            NSMutableArray<XTIRInsn *> *all = [NSMutableArray arrayWithArray:bb.phiNodes];
            [all addObjectsFromArray:bb.instructions];
            if (bb.terminator) [all addObject:bb.terminator];
            for (XTIRInsn *insn in all) {
                if (insn.result) [seen addObject:@(insn.result.valueId)];
                if (insn.memoryResult) [seen addObject:@(insn.memoryResult.valueId)];
                for (XTIROperand *op in insn.operands)
                    if (op.kind == XTIROperandKindUse) [seen addObject:@(op.valueId)];
            }
        }
        NSArray<NSNumber *> *ordered =
            [seen.allObjects sortedArrayUsingSelector:@selector(compare:)];
        NSMutableDictionary<NSNumber *, NSNumber *> *rank = [NSMutableDictionary dictionary];
        for (NSUInteger i = 0; i < ordered.count; i++) rank[ordered[i]] = @(i);
        sValueRank = rank;
        ctx.orderedIds = ordered;
    }

    // Frame: pinned locals RE-LAID at wasm widths — the IR's own frame
    // accounting gives a POINTER width 0 ("storage is the target's
    // business"), so the recorded pinned byteOffsets overlap at 0 and every
    // backend lays its own frame. (Struct FIELD offsets are the recorded
    // ones — that contract is about types, not frames.) Then one slot per
    // Agg-typed SSA value, 8-aligned.
    uint32_t frame = 0;
    for (XTIRPinnedLocal *pl in fn.frameInfo.pinnedLocals) {
        uint32_t w = (uint32_t)[self wasmFieldWidth:pl.type] ?: 4;
        uint32_t a = w >= 8 ? 8 : (w >= 4 ? 4 : (w >= 2 ? 2 : 1));
        frame = alignUp32(frame, a);
        ctx.pinnedOffset[@(pl.valueId)] = @(frame);
        frame += w;
    }
    frame = alignUp32(frame, 8);
    // -O1+: only ids in the final body get slots (ctx.orderedIds, ascending);
    // -O0: every registered id, exactly as before.
    NSUInteger slotIdCount = ctx.orderedIds ? ctx.orderedIds.count : fn.nextValueId;
    for (NSUInteger si = 0; si < slotIdCount; si++) {
        XTIRValueId vid = ctx.orderedIds
            ? (XTIRValueId)ctx.orderedIds[si].unsignedIntegerValue : (XTIRValueId)si;
        XTIRValue *v = fn.values[@(vid)];
        if (!v || v.type.kind != XTIRTypeKindAgg) continue;
        if (ctx.pinnedOffset[@(vid)]) continue;      // storage already pinned
        if (vid < fn.paramTypes.count) continue;     // params ARRIVE as an
                                                     // address — never clobber
                                                     // it with an empty slot
        ctx.aggSlot[@(vid)] = @(frame);
        frame = alignUp32(frame + (uint32_t)[self wasmAggSize:v.type.layout], 8);
    }
    ctx.frameSize = alignUp32(frame, 16);

    // ── Local numbers: colour the values of the final body by live range
    // (#2164). Sets sValueRank (id → local number) and returns the local
    // declarations in creation order; parameters keep their wasm param names.
    NSArray<NSString *> *localDecls = [self assignLocalsForFn:fn ctx:ctx];

    // ── Signature. Wasm params ARE locals 0..n-1, so declare params in
    // value-id order (the memory token, always last, gets no wasm param —
    // it has no representation). An Agg return adds a leading $sret param.
    // `extern`-on-a-definition exports the function under its own name
    // (already a DFE root — §6's load-bearing half).
    XTIRSymbol *fnSym = [mod symbolForName:fn.name];
    // --emit-lib: every defined function IS the public surface — export it
    // by its (mangled) name so the app's package thunks can reach it.
    BOOL exported = sEmitLib || [fnSym.attributes[@"exported"] boolValue];
    [out appendFormat:@"  (func $%@", fn.name];
    if (exported) [out appendFormat:@" (export \"%@\")", wasmExportNameOf(fnSym, fn.name)];
    if (ctx.hasSret) [out appendString:@" (param $sret i32)"];
    NSUInteger nParams = fn.paramTypes.count;
    for (NSUInteger i = 0; i < nParams; i++) {
        XTIRType *pt = fn.paramTypes[i];
        if (pt.kind == XTIRTypeKindMemory) continue;
        [out appendFormat:@" (param $v%lu %@)",
                          (unsigned long)vnum((uint32_t)i), wasmValType(pt)];
        [ctx.declared addObject:@(i)];
    }
    BOOL scalarRet = fn.returnType && !isMemOrVoid(fn.returnType)
                  && fn.returnType.kind != XTIRTypeKindAgg;
    if (scalarRet) [out appendFormat:@" (result %@)", wasmValType(fn.returnType)];
    [out appendString:@"\n"];

    // ── Control-flow mode. -O0 (and any function the plan rejects) keeps
    // the bring-up dispatch loop — the wasm-diff oracle form, byte for byte.
    // -O1+ emits real nested block/loop/if from the dominator tree; $pc
    // exists only in dispatch mode.
    NSArray<XTIRBlock *> *blocks = fn.blocks;
    NSUInteger n = blocks.count;
    NSMutableDictionary<NSValue *, NSNumber *> *blockIndex = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < n; i++)
        blockIndex[[NSValue valueWithNonretainedObject:blocks[i]]] = @(i);
    XTWasmCFGPlan *plan = nil;
    if (sOptLevel >= 1) {
        plan = [self structurePlanForFunction:fn blockIndex:blockIndex];
        if (!plan && n)
            fprintf(stderr, "xcc-cg-wasm32: note: '%s' falls back to the "
                            "dispatch loop (irreducible or unknown terminator)\n",
                    fn.name.UTF8String);
    }

    // ── Locals: $pc (dispatch mode only) + frame pointer, then the coloured
    // value locals from assignLocalsForFn.
    if (plan) [out appendString:@"    (local $fp i32)\n"];
    else      [out appendString:@"    (local $pc i32) (local $fp i32)\n"];
    for (NSString *ld in localDecls) [out appendString:ld];

    // ── Prologue: push the shadow frame, trap on overflow (§3), ZERO it
    // (ARC enrolment and out-parameters assume fresh locals read nil — a
    // reused stack region hands stale bytes to the first Release otherwise),
    // and seed the address locals for pinned locals and agg slots.
    if (ctx.frameSize) {
        [out appendFormat:@"    global.get $__sp\n    i32.const %u\n    i32.sub\n"
                          @"    local.tee $fp\n    global.get $__stack_low\n"
                          @"    i32.lt_u\n    if\n      unreachable\n    end\n"
                          @"    local.get $fp\n    global.set $__sp\n"
                          @"    local.get $fp\n    i32.const 0\n    i32.const %u\n"
                          @"    memory.fill\n", ctx.frameSize, ctx.frameSize];
    } else {
        [out appendString:@"    global.get $__sp\n    local.set $fp\n"];
    }
    // Ascending value id, NOT dictionary enumeration: CFBasicHash order is
    // deterministic but incidental, and the self-hosted port would have to
    // simulate the hash to match it (it briefly did — fix the ORIGINAL is
    // the rule the earlier ports established).
    for (NSNumber *vid in [ctx.pinnedOffset.allKeys
                              sortedArrayUsingSelector:@selector(compare:)]) {
        if (![ctx.declared containsObject:vid]) continue;
        [out appendFormat:@"    local.get $fp\n    i32.const %u\n    i32.add\n"
                          @"    local.set $v%u\n",
                          ctx.pinnedOffset[vid].unsignedIntValue,
                          vnum(vid.unsignedIntValue)];
    }
    for (NSNumber *vid in [ctx.aggSlot.allKeys
                              sortedArrayUsingSelector:@selector(compare:)]) {
        if (![ctx.declared containsObject:vid]) continue;
        [out appendFormat:@"    local.get $fp\n    i32.const %u\n    i32.add\n"
                          @"    local.set $v%u\n",
                          ctx.aggSlot[vid].unsignedIntValue,
                          vnum(vid.unsignedIntValue)];
    }

    // ── Structured mode: the dominator-tree walk from the entry. Every
    // path ends in return/unreachable/br, so the trailing `unreachable`
    // only satisfies the validator (as it does after the dispatch loop).
    if (plan) {
        [self emitStructuredTree:0 plan:plan fn:fn module:mod ctx:ctx
                      blockIndex:blockIndex out:out];
        [out appendString:@"    unreachable\n  )\n"];
        return;
    }

    // ── The dispatch loop: one block arm per IR block, $pc selects. ───────
    [out appendString:@"    loop $dispatch\n"];
    for (NSUInteger i = n; i > 0; i--)
        [out appendFormat:@"    block $B%lu\n", (unsigned long)(i - 1)];
    [out appendString:@"    local.get $pc\n    br_table"];
    for (NSUInteger i = 0; i < n; i++) [out appendFormat:@" $B%lu", (unsigned long)i];
    [out appendFormat:@" $B%lu\n", (unsigned long)(n - 1)];
    for (NSUInteger i = 0; i < n; i++) {
        [out appendFormat:@"    end ;; $B%lu — %@\n", (unsigned long)i,
                          blocks[i].name ?: @"?"];
        XTIRBlock *b = blocks[i];
        XTIRInsn *tail = [self tailCallableInsn:b fn:fn ctx:ctx];
        for (XTIRInsn *insn in b.instructions) {
            if (insn == tail) continue;   // fused into return_call below
            [self emitInsn:insn fn:fn module:mod ctx:ctx out:out];
        }
        if (tail)
            [self emitTailCall:tail fn:fn module:mod ctx:ctx out:out];
        else
            [self emitTerminator:b.terminator block:b fn:fn module:mod ctx:ctx
                      blockIndex:blockIndex out:out];
    }
    [out appendString:@"    end ;; loop $dispatch\n    unreachable\n  )\n"];
}

// ── Tail calls (-x-wasm32,return-call) ─────────────────────────────────────
// A block whose LAST instruction is a call whose result the terminator
// immediately Returns fuses into `return_call` — the callee replaces this
// frame, so mutual recursion and indirect tails stop growing either stack.
// Constraints, all load-bearing:
//   * frameSize == 0 and no sret — a shadow frame would have to pop BEFORE
//     the call, and any pointer argument into it would then dangle; the
//     interesting tails (scalar mutual recursion) have no frame.
//   * result/return wasm valtypes identical (or both void).
//   * direct Call or CallIndirect only (the banked/cloaked forms collapse to
//     Call on this target before they get here; dispatch forms stay calls).
+ (nullable XTIRInsn *)tailCallableInsn:(XTIRBlock *)b fn:(XTIRFunction *)fn
                                    ctx:(XTWasmFnCtx *)ctx {
    if (!sTailCalls || ctx.frameSize || ctx.hasSret) return nil;
    XTIRInsn *term = b.terminator;
    if (!term || term.opcode != XTIROpReturn) return nil;
    XTIRInsn *last = b.instructions.lastObject;
    if (!last) return nil;
    if (last.opcode != XTIROpCall && last.opcode != XTIROpCallIndirect) return nil;
    NSArray<XTIROperand *> *dops = [self dataOperandsOf:last fn:fn];
    if (last.opcode == XTIROpCall
        && (dops.count < 1 || dops[0].kind != XTIROperandKindSym))
        return nil;
    XTIRValue *res = last.result;
    BOOL callVoid = !res || isMemOrVoid(res.type);
    BOOL fnVoid = !fn.returnType || isMemOrVoid(fn.returnType);
    if (callVoid != fnVoid) return nil;
    if (fnVoid) return last;
    if (res.type.kind == XTIRTypeKindAgg || fn.returnType.kind == XTIRTypeKindAgg)
        return nil;
    // The returned value must BE the call's result…
    XTIROperand *val = term.operands.firstObject;
    if (!val || val.kind != XTIROperandKindUse || val.valueId != res.valueId)
        return nil;
    // …and the wasm valtypes must agree exactly (the engine validates).
    if (![wasmValType(res.type) isEqualToString:wasmValType(fn.returnType)])
        return nil;
    return last;
}

+ (void)emitTailCall:(XTIRInsn *)call fn:(XTIRFunction *)fn
              module:(XTIRModule *)mod ctx:(XTWasmFnCtx *)ctx
                 out:(NSMutableString *)out {
    // dataOperandsOf:, NOT .operands: the raw list carries the memory token,
    // which emitInsn's normal path filters the same way.
    NSArray<XTIROperand *> *ops = [self dataOperandsOf:call fn:fn];
    if (call.opcode == XTIROpCall) {
        XTIRSymbol *callee = [mod symbolForId:ops[0].symbolId];
        for (NSUInteger i = 1; i < ops.count; i++)
            [self pushOperand:ops[i] fn:fn out:out];
        [out appendFormat:@"    return_call $%@\n", callee.name];
        return;
    }
    NSMutableArray<XTIRType *> *argTys = [NSMutableArray array];
    for (NSUInteger i = 1; i < ops.count; i++) {
        XTIROperand *a = ops[i];
        XTIRType *t = (a.kind == XTIROperandKindUse)
            ? fn.values[@(a.valueId)].type : a.type;
        [argTys addObject:t ?: [XTIRType i32Type]];
        [self pushOperand:a fn:fn out:out];
    }
    [self pushOperand:ops[0] fn:fn out:out];
    XTIRType *rt = (call.result && !isMemOrVoid(call.result.type)) ? call.result.type : nil;
    NSString *ty = [self indirectTypeForArgs:argTys result:rt];
    [out appendFormat:@"    return_call_indirect (type $%@)\n", ty];
}

#pragma mark - Operand loading

// Push a branch or select condition as the i32 that `if` and `select` take. An
// i64, f32 or f64 condition is tested against zero in its own type: pushed as
// it was, it made a module that does not validate (bug 293).
+ (void)pushCondition:(XTIROperand *)op fn:(XTIRFunction *)fn out:(NSMutableString *)out {
    [self pushOperand:op fn:fn out:out];
    XTIRType *t = (op.kind == XTIROperandKindUse) ? fn.values[@(op.valueId)].type : op.type;
    NSString *vt = wasmValType(t);
    if ([vt isEqualToString:@"i64"] || [vt isEqualToString:@"f32"] || [vt isEqualToString:@"f64"])
        [out appendFormat:@"    %@.const 0\n    %@.ne\n", vt, vt];
}

// Push one operand onto the wasm stack.
+ (void)pushOperand:(XTIROperand *)op fn:(XTIRFunction *)fn out:(NSMutableString *)out {
    switch (op.kind) {
        case XTIROperandKindUse:
            [out appendFormat:@"    local.get $v%u\n", vnum(op.valueId)];
            return;
        case XTIROperandKindImmI: {
            XTIRType *t = op.type;
            // An INTEGER immediate can carry a FLOAT type — `Const #0:F64` is
            // how a double zero is lowered — and it must become a float
            // constant, or the module is `i32.const 0` into an f64 local:
            // invalid, refused by every runtime at load. 15 fixtures shipped
            // that way (bug 131); the corpus does not run wasm32 on this host
            // and lnwasm-diff compared two writers agreeing on it.
            if (t && t.kind == XTIRTypeKindF64)
                [out appendFormat:@"    f64.const %@\n", wasmHexFloat((double)op.intValue)];
            else if (t && t.kind == XTIRTypeKindF32)
                [out appendFormat:@"    f32.const %@\n", wasmHexFloat((double)(float)op.intValue)];
            else if (is64(t)) [out appendFormat:@"    i64.const %lld\n", (long long)op.intValue];
            else [out appendFormat:@"    i32.const %d\n", (int32_t)op.intValue];
            return;
        }
        case XTIROperandKindImmF: {
            uint64_t raw = op.floatRawBytes;
            double d; memcpy(&d, &raw, 8);
            if (op.type && op.type.kind == XTIRTypeKindF32)
                [out appendFormat:@"    f32.const %@\n", wasmHexFloat((double)(float)d)];
            else
                [out appendFormat:@"    f64.const %@\n", wasmHexFloat(d)];
            return;
        }
        case XTIROperandKindSym: {
            XTIRSymbol *sym = [sMod symbolForId:op.symbolId];
            NSNumber *addr = sym ? sSymAddr[sym.name] : nil;
            // A FUNCTION's "address" is its funcref-table index (§4): data
            // pointers and function pointers live in different index spaces.
            NSNumber *fnIdx = sym ? sFnTableIndex[sym.name] : nil;
            if (addr && threadVaBuf() && [sym.name isEqualToString:@"__xtc_va_buf"]) {
                [out appendString:@"    global.get $__va_buf ;; &__xtc_va_buf\n"];
            } else if (addr && sEmitLib && sShSlot[sym.name]) {
                // Shared with other libraries (#1696): from this library's
                // word for it. As the port.
                [out appendFormat:@"    global.get $__memory_base\n"
                                  @"    i32.const %u\n    i32.add\n    i32.load ;; &%@ (shared)\n",
                                  sShSlot[sym.name].unsignedIntValue, sym.name];
            } else if (addr) {
                // A library's data addresses are RELATIVE — rebase off
                // __memory_base at every constant site (decision 2).
                if (sEmitLib)
                    [out appendFormat:@"    global.get $__memory_base\n"
                                      @"    i32.const %u\n    i32.add ;; &%@\n",
                                      addr.unsignedIntValue, sym.name];
                else
                    [out appendFormat:@"    i32.const %u ;; &%@\n",
                                      addr.unsignedIntValue, sym.name];
            } else if (fnIdx) {
                if (sEmitLib)
                    [out appendFormat:@"    global.get $__table_base\n"
                                      @"    i32.const %u\n    i32.add ;; table:%@\n",
                                      fnIdx.unsignedIntValue, sym.name];
                else
                    [out appendFormat:@"    i32.const %u ;; table:%@\n",
                                      fnIdx.unsignedIntValue, sym.name];
            } else if ((sLinkLibs || sEmitLib) && sym && sym.isExternalGlobal
                       && (sym.kind == XTIRSymbolKindVTable
                           || sym.kind == XTIRSymbolKindDataGlobal)) {
                // Library-owned data: its runtime address comes through the
                // library's exported getter (wired before main is callable).
                [XTWasmBackend ensureAddrGetterImport:sym];
                [out appendFormat:@"    call $__addr_%@ ;; &%@ (import)\n",
                                  sym.name, sym.name];
            } else if ((sLinkLibs || sEmitLib) && sym && sym.kind == XTIRSymbolKindFunction
                       && sym.function && ![sDefinedFns containsObject:sym.name]) {
                // An imported function taken as a VALUE gets a slot in the
                // module's own table (the funcref is the import).
                uint32_t slot = [XTWasmBackend ensureImportedFnSlot:sym];
                if (sEmitLib)
                    [out appendFormat:@"    global.get $__table_base\n"
                                      @"    i32.const %u\n    i32.add ;; table:%@ (import)\n",
                                      slot, sym.name];
                else
                    [out appendFormat:@"    i32.const %u ;; table:%@ (import)\n",
                                      slot, sym.name];
            } else {
                [XTWasmBackend todo:[NSString stringWithFormat:@"address of symbol '%@'",
                                     sym.name ?: @"?"]];
                [out appendString:@"    i32.const 0\n"];
            }
            return;
        }
        case XTIROperandKindConstAgg: {
            NSNumber *addr = sConstAddr[@(op.constantId)];
            if (sEmitLib)
                [out appendFormat:@"    global.get $__memory_base\n"
                                  @"    i32.const %u\n    i32.add ;; const pool\n",
                                  addr ? addr.unsignedIntValue : 0];
            else
                [out appendFormat:@"    i32.const %u ;; const pool\n",
                                  addr ? addr.unsignedIntValue : 0];
            return;
        }
        default:
            [out appendString:@"    i32.const 0 ;; TODO operand kind\n"];
            return;
    }
}

// Set the instruction's result local from the value on the stack, applying
// the canonical mask for narrow results.
+ (void)setResult:(XTIRValue *)res canon:(BOOL)canon out:(NSMutableString *)out {
    if (!res || isMemOrVoid(res.type)) { [out appendString:@"    drop\n"]; return; }
    if (canon) {
        NSString *c = canonSuffix(res.type);
        if (c) [out appendString:c];
    }
    [out appendFormat:@"    local.set $v%u\n", vnum(res.valueId)];
}

// The wasm type prefix ("i32"/"i64"/"f32"/"f64") governing an operation on
// values of type t.
static NSString *opPrefix(XTIRType *t) { return wasmValType(t); }

// A shift/rotate count must match the operation width; the IR's count is
// often a narrow (u8) value living in an i32 local.
+ (void)widenCount:(XTIROperand *)count toPrefix:(NSString *)p
                fn:(XTIRFunction *)fn out:(NSMutableString *)out {
    if (![p isEqualToString:@"i64"]) return;
    XTIRType *ct = (count.kind == XTIROperandKindUse)
        ? fn.values[@(count.valueId)].type : count.type;
    if (!is64(ct)) [out appendString:@"    i64.extend_i32_u\n"];
}

// Memory-typed operands (the token) are invisible to wasm.
+ (NSArray<XTIROperand *> *)dataOperandsOf:(XTIRInsn *)insn fn:(XTIRFunction *)fn {
    NSMutableArray *r = [NSMutableArray array];
    for (XTIROperand *op in insn.operands) {
        if (op.kind == XTIROperandKindUse) {
            XTIRValue *v = fn.values[@(op.valueId)];
            if (v && v.type.kind == XTIRTypeKindMemory) continue;
        }
        [r addObject:op];
    }
    return r;
}

#pragma mark - Instructions

+ (void)emitInsn:(XTIRInsn *)insn fn:(XTIRFunction *)fn module:(XTIRModule *)mod
             ctx:(XTWasmFnCtx *)ctx out:(NSMutableString *)out {
    NSArray<XTIROperand *> *ops = [self dataOperandsOf:insn fn:fn];
    XTIRValue *res = insn.result;

    switch (insn.opcode) {

    // ── Constants and moves ────────────────────────────────────────────────
    case XTIROpConst:
        if (!res || ops.count < 1) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [self setResult:res canon:YES out:out];
        return;
    case XTIROpCopy:
    case XTIROpBitcast:
    case XTIROpIntToPtr:
    case XTIROpPtrToInt: {
        if (!res || ops.count < 1) return;
        XTIROperand *src = ops[0];
        XTIRType *st = (src.kind == XTIROperandKindUse)
            ? fn.values[@(src.valueId)].type : src.type;
        [self pushOperand:src fn:fn out:out];
        // Same-representation moves are free; cross-representation Bitcast
        // reinterprets bits.
        NSString *from = wasmValType(st), *to = wasmValType(res.type);
        if (![from isEqualToString:to]) {
            if ([from isEqualToString:@"f32"] && [to isEqualToString:@"i32"])
                [out appendString:@"    i32.reinterpret_f32\n"];
            else if ([from isEqualToString:@"i32"] && [to isEqualToString:@"f32"])
                [out appendString:@"    f32.reinterpret_i32\n"];
            else if ([from isEqualToString:@"f64"] && [to isEqualToString:@"i64"])
                [out appendString:@"    i64.reinterpret_f64\n"];
            else if ([from isEqualToString:@"i64"] && [to isEqualToString:@"f64"])
                [out appendString:@"    f64.reinterpret_i64\n"];
            else if ([from isEqualToString:@"i64"] && [to isEqualToString:@"i32"])
                [out appendString:@"    i32.wrap_i64\n"];
            else if ([from isEqualToString:@"i32"] && [to isEqualToString:@"i64"])
                [out appendString:@"    i64.extend_i32_u\n"];
            else
                [XTWasmBackend todo:@"exotic Bitcast"];
        }
        [self setResult:res canon:(insn.opcode != XTIROpCopy) out:out];
        return;
    }

    // ── Integer arithmetic ─────────────────────────────────────────────────
    case XTIROpAdd: case XTIROpSub: case XTIROpMul:
    case XTIROpAnd: case XTIROpOr:  case XTIROpXor: {
        if (!res || ops.count < 2) return;
        static NSDictionary *mn;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ mn = @{ @(XTIROpAdd): @"add", @(XTIROpSub): @"sub",
                                        @(XTIROpMul): @"mul", @(XTIROpAnd): @"and",
                                        @(XTIROpOr): @"or",   @(XTIROpXor): @"xor" }; });
        [self pushOperand:ops[0] fn:fn out:out];
        [self pushOperand:ops[1] fn:fn out:out];
        [out appendFormat:@"    %@.%@\n", opPrefix(res.type), mn[@(insn.opcode)]];
        [self setResult:res canon:YES out:out];
        return;
    }
    case XTIROpSDiv: case XTIROpUDiv: case XTIROpSRem: case XTIROpURem: {
        if (!res || ops.count < 2) return;
        NSString *m = insn.opcode == XTIROpSDiv ? @"div_s"
                    : insn.opcode == XTIROpUDiv ? @"div_u"
                    : insn.opcode == XTIROpSRem ? @"rem_s" : @"rem_u";
        NSString *T = opPrefix(res.type);
        XTIROperand *a = ops[0], *b = ops[1];
        // The most negative value divided by -1 wraps (the quotient is the
        // dividend), where div_s traps; rem_s already gives 0. A divisor of
        // -1 negates instead: cond ? 0 - a : a / (cond ? 1 : b). A constant
        // divisor other than -1 needs no check. As the port.
        if (insn.opcode == XTIROpSDiv && b.kind == XTIROperandKindImmI) {
            BOOL m1 = [T isEqualToString:@"i64"] ? b.intValue == -1 : (int32_t)b.intValue == -1;
            if (m1) {
                [out appendFormat:@"    %@.const 0\n", T];
                [self pushOperand:a fn:fn out:out];
                [out appendFormat:@"    %@.sub\n", T];
                [self setResult:res canon:YES out:out];
                return;
            }
        } else if (insn.opcode == XTIROpSDiv) {
            [out appendFormat:@"    %@.const 0\n", T];
            [self pushOperand:a fn:fn out:out];
            [out appendFormat:@"    %@.sub\n", T];
            [self pushOperand:a fn:fn out:out];
            [out appendFormat:@"    %@.const 1\n", T];
            [self pushOperand:b fn:fn out:out];
            [self pushOperand:b fn:fn out:out];
            [out appendFormat:@"    %@.const -1\n    %@.eq\n    select\n", T, T];
            [out appendFormat:@"    %@.div_s\n", T];
            [self pushOperand:b fn:fn out:out];
            [out appendFormat:@"    %@.const -1\n    %@.eq\n    select\n", T, T];
            [self setResult:res canon:YES out:out];
            return;
        }
        [self pushOperand:a fn:fn out:out];
        [self pushOperand:b fn:fn out:out];
        // wasm traps on a zero divisor.
        [out appendFormat:@"    %@.%@\n", T, m];
        [self setResult:res canon:YES out:out];
        return;
    }
    case XTIROpNeg: {
        if (!res || ops.count < 1) return;
        NSString *p = opPrefix(res.type);
        [out appendFormat:@"    %@.const 0\n", p];
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendFormat:@"    %@.sub\n", p];
        [self setResult:res canon:YES out:out];
        return;
    }
    case XTIROpNot: {
        if (!res || ops.count < 1) return;
        NSString *p = opPrefix(res.type);
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendFormat:@"    %@.const -1\n    %@.xor\n", p, p];
        [self setResult:res canon:YES out:out];
        return;
    }

    // ── Shifts and rotates ─────────────────────────────────────────────────
    case XTIROpShl: case XTIROpLShr: case XTIROpAShr: {
        if (!res || ops.count < 2) return;
        NSString *p = opPrefix(res.type);
        [self pushOperand:ops[0] fn:fn out:out];
        // LShr must not shift canonical SIGN-extension bits back in — mask to
        // the SOURCE's width first, and only when the source is a signed
        // narrow type (unsigned canonicals are already zero-masked; keying
        // this off the RESULT type once turned `(u16)1000 >> 8` with a
        // u8-typed result into `(1000 & 0xFF) >> 8` = 0). AShr WANTS the sign
        // bits; Shl discards them on re-canonicalisation.
        if (insn.opcode == XTIROpLShr) {
            XTIROperand *src = ops[0];
            XTIRType *st = (src.kind == XTIROperandKindUse)
                ? fn.values[@(src.valueId)].type : src.type;
            if (st && st.kind == XTIRTypeKindI8)
                [out appendString:@"    i32.const 255\n    i32.and\n"];
            else if (st && st.kind == XTIRTypeKindI16)
                [out appendString:@"    i32.const 65535\n    i32.and\n"];
        }
        [self pushOperand:ops[1] fn:fn out:out];
        // wasm shift counts must match the operand width; the IR's count is
        // often narrow (u8), which lands in an i32 local.
        [self widenCount:ops[1] toPrefix:p fn:fn out:out];
        [out appendFormat:@"    %@.%@\n", p,
            insn.opcode == XTIROpShl ? @"shl"
          : insn.opcode == XTIROpLShr ? @"shr_u" : @"shr_s"];
        [self setResult:res canon:YES out:out];
        return;
    }
    case XTIROpRol: case XTIROpRor: {
        if (!res || ops.count < 2) return;
        uint32_t w = res.type ? res.type.byteWidth : 4;
        NSString *p = opPrefix(res.type);
        if (w >= 4 || [p isEqualToString:@"i64"]) {
            [self pushOperand:ops[0] fn:fn out:out];
            [self pushOperand:ops[1] fn:fn out:out];
            [self widenCount:ops[1] toPrefix:p fn:fn out:out];
            [out appendFormat:@"    %@.%@\n", p,
                insn.opcode == XTIROpRol ? @"rotl" : @"rotr"];
            [self setResult:res canon:YES out:out];
            return;
        }
        // Narrow rotate: (x << n | masked(x) >> (w·8 − n)), both shift counts
        // taken mod the width.
        uint32_t bits = w * 8, mask = (1u << bits) - 1u;
        BOOL rol = insn.opcode == XTIROpRol;
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendFormat:@"    i32.const %u\n    i32.and\n", mask];
        [self pushOperand:ops[1] fn:fn out:out];
        [out appendFormat:@"    i32.const %u\n    i32.rem_u\n    i32.%@\n",
                          bits, rol ? @"shl" : @"shr_u"];
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendFormat:@"    i32.const %u\n    i32.and\n", mask];
        [out appendFormat:@"    i32.const %u\n", bits];
        [self pushOperand:ops[1] fn:fn out:out];
        [out appendFormat:@"    i32.const %u\n    i32.rem_u\n    i32.sub\n"
                          @"    i32.const %u\n    i32.rem_u\n    i32.%@\n    i32.or\n",
                          bits, bits, rol ? @"shr_u" : @"shl"];
        [self setResult:res canon:YES out:out];
        return;
    }

    // ── Casts ─────────────────────────────────────────────────────────────
    case XTIROpZExt: case XTIROpSExt: case XTIROpTrunc: {
        if (!res || ops.count < 1) return;
        XTIROperand *src = ops[0];
        XTIRType *st = (src.kind == XTIROperandKindUse)
            ? fn.values[@(src.valueId)].type : src.type;
        [self pushOperand:src fn:fn out:out];
        BOOL src64 = is64(st), dst64 = is64(res.type);
        if (insn.opcode == XTIROpZExt && st) {
            // The source's canonical form may be sign-extended (i8/i16):
            // ZExt is defined on the VALUE's unsigned bits, so mask first.
            NSString *m = nil;
            if (st.kind == XTIRTypeKindI8)  m = @"    i32.const 255\n    i32.and\n";
            if (st.kind == XTIRTypeKindI16) m = @"    i32.const 65535\n    i32.and\n";
            if (m) [out appendString:m];
        }
        if (src64 && !dst64)      [out appendString:@"    i32.wrap_i64\n"];
        else if (!src64 && dst64) [out appendString:insn.opcode == XTIROpSExt
                                       ? @"    i64.extend_i32_s\n"
                                       : @"    i64.extend_i32_u\n"];
        [self setResult:res canon:YES out:out];
        return;
    }
    case XTIROpFpExt:
        if (!res || ops.count < 1) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendString:@"    f64.promote_f32\n"];
        [self setResult:res canon:NO out:out];
        return;
    case XTIROpFpTrunc:
        if (!res || ops.count < 1) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendString:@"    f32.demote_f64\n"];
        [self setResult:res canon:NO out:out];
        return;
    case XTIROpSIToFp: case XTIROpUIToFp: {
        if (!res || ops.count < 1) return;
        XTIROperand *src = ops[0];
        XTIRType *st = (src.kind == XTIROperandKindUse)
            ? fn.values[@(src.valueId)].type : src.type;
        [self pushOperand:src fn:fn out:out];
        NSString *fp = wasmValType(res.type);
        NSString *si = is64(st) ? @"i64" : @"i32";
        NSString *sgn = insn.opcode == XTIROpSIToFp ? @"s" : @"u";
        [out appendFormat:@"    %@.convert_%@_%@\n", fp, si, sgn];
        [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpFpToSI: case XTIROpFpToUI: {
        if (!res || ops.count < 1) return;
        XTIROperand *src = ops[0];
        XTIRType *st = (src.kind == XTIROperandKindUse)
            ? fn.values[@(src.valueId)].type : src.type;
        [self pushOperand:src fn:fn out:out];
        NSString *ip = is64(res.type) ? @"i64" : @"i32";
        NSString *fp = (st && st.kind == XTIRTypeKindF32) ? @"f32" : @"f64";
        NSString *sgn = insn.opcode == XTIROpFpToSI ? @"s" : @"u";
        // Saturating: out-of-range clamps instead of trapping — matches the
        // other backends' non-trapping conversions.
        [out appendFormat:@"    %@.trunc_sat_%@_%@\n", ip, fp, sgn];
        // trunc_sat saturates to the 32- or 64-bit range and gives 0 for NaN
        // (spec 3.1); an 8- or 16-bit result clamps that to its own range,
        // in the result local. As the port.
        uint32_t w = res.type ? res.type.byteWidth : 4;
        BOOL s = insn.opcode == XTIROpFpToSI;
        if (w == 1 || w == 2) {
            uint32_t v = vnum(res.valueId);
            long hi = s ? (w == 1 ? 127 : 32767) : (w == 1 ? 255 : 65535);
            [out appendFormat:@"    local.set $v%u\n", v];
            [out appendFormat:@"    i32.const %ld\n    local.get $v%u\n    local.get $v%u\n    i32.const %ld\n    i32.%@\n    select\n    local.set $v%u\n",
                              hi, v, v, hi, s ? @"gt_s" : @"gt_u", v];
            if (s) {
                long lo = w == 1 ? -128 : -32768;
                [out appendFormat:@"    i32.const %ld\n    local.get $v%u\n    local.get $v%u\n    i32.const %ld\n    i32.lt_s\n    select\n    local.set $v%u\n",
                                  lo, v, v, lo, v];
            }
            return;
        }
        [self setResult:res canon:YES out:out];
        return;
    }

    // ── Floating point ─────────────────────────────────────────────────────
    case XTIROpFAdd: case XTIROpFSub: case XTIROpFMul: case XTIROpFDiv: {
        if (!res || ops.count < 2) return;
        NSString *m = insn.opcode == XTIROpFAdd ? @"add"
                    : insn.opcode == XTIROpFSub ? @"sub"
                    : insn.opcode == XTIROpFMul ? @"mul" : @"div";
        [self pushOperand:ops[0] fn:fn out:out];
        [self pushOperand:ops[1] fn:fn out:out];
        [out appendFormat:@"    %@.%@\n", opPrefix(res.type), m];
        [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpFNeg:
        if (!res || ops.count < 1) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendFormat:@"    %@.neg\n", opPrefix(res.type)];
        [self setResult:res canon:NO out:out];
        return;
    case XTIROpFSqrt:
        if (!res || ops.count < 1) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendFormat:@"    %@.sqrt\n", opPrefix(res.type)];
        [self setResult:res canon:NO out:out];
        return;

    // ── Compare / select ───────────────────────────────────────────────────
    case XTIROpICmp: {
        if (!res || ops.count < 2) return;
        XTIROperand *a = ops[0];
        XTIRType *at = (a.kind == XTIROperandKindUse)
            ? fn.values[@(a.valueId)].type : a.type;
        static NSString *const preds[] = { @"eq", @"ne", @"lt_s", @"gt_s", @"le_s",
                                           @"ge_s", @"lt_u", @"gt_u", @"le_u", @"ge_u" };
        NSString *p = is64(at) ? @"i64" : @"i32";
        // Unsigned predicates on SIGNED-canonical narrow values need masking;
        // signed predicates on UNSIGNED-canonical values are already right
        // (zero-extension is a valid sign extension for u8/u16 ranges).
        BOOL unsignedPred = insn.predicate >= XTIRICmpULT;
        BOOL narrowSigned = at && (at.kind == XTIRTypeKindI8 || at.kind == XTIRTypeKindI16);
        NSString *mask = at && at.kind == XTIRTypeKindI8
            ? @"    i32.const 255\n    i32.and\n"
            : @"    i32.const 65535\n    i32.and\n";
        [self pushOperand:ops[0] fn:fn out:out];
        if (unsignedPred && narrowSigned) [out appendString:mask];
        [self pushOperand:ops[1] fn:fn out:out];
        if (unsignedPred && narrowSigned) [out appendString:mask];
        [out appendFormat:@"    %@.%@\n", p, wasmCmpMn(preds, 10, insn.predicate)];
        [self setResult:res canon:NO out:out];    // eq/… produce 0/1 already
        return;
    }
    case XTIROpFCmp: {
        if (!res || ops.count < 2) return;
        XTIROperand *a = ops[0];
        XTIRType *at = (a.kind == XTIROperandKindUse)
            ? fn.values[@(a.valueId)].type : a.type;
        static NSString *const preds[] = { @"eq", @"ne", @"lt", @"gt", @"le", @"ge" };
        [self pushOperand:ops[0] fn:fn out:out];
        [self pushOperand:ops[1] fn:fn out:out];
        [out appendFormat:@"    %@.%@\n",
            (at && at.kind == XTIRTypeKindF32) ? @"f32" : @"f64", wasmCmpMn(preds, 6, insn.predicate)];
        [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpSelect: {
        if (!res || ops.count < 3) return;
        [self pushOperand:ops[1] fn:fn out:out];
        [self pushOperand:ops[2] fn:fn out:out];
        [self pushCondition:ops[0] fn:fn out:out];
        [out appendString:@"    select\n"];
        [self setResult:res canon:NO out:out];    // both arms canonical already
        return;
    }

    // ── Memory ────────────────────────────────────────────────────────────
    case XTIROpLoad: case XTIROpLoadVolatile: {
        // Operands: [ptr, mem] → result, sized by the result's type.
        if (!res || ops.count < 1) return;
        XTIRType *rt = res.type;
        if (rt.kind == XTIRTypeKindAgg) {
            // Struct load → copy into the value's frame slot (its local
            // already holds the slot address, seeded in the prologue… except
            // the local IS the result here: destination first).
            [out appendFormat:@"    local.get $v%u\n", vnum(res.valueId)];
            [self pushOperand:ops[0] fn:fn out:out];
            [out appendFormat:@"    i32.const %lu\n    memory.copy\n",
                              (unsigned long)[self wasmAggSize:rt.layout]];
            return;
        }
        [self pushOperand:ops[0] fn:fn out:out];
        uint32_t w = rt.byteWidth ?: 4;
        BOOL sgn = XTIRTypeKindIsSigned(rt.kind);
        NSString *p = wasmValType(rt);
        if ([p isEqualToString:@"i32"] || [p isEqualToString:@"i64"]) {
            if (w == 1)      [out appendFormat:@"    %@.load8_%@\n", p, sgn ? @"s" : @"u"];
            else if (w == 2) [out appendFormat:@"    %@.load16_%@\n", p, sgn ? @"s" : @"u"];
            else if (w == 4 && [p isEqualToString:@"i64"])
                             [out appendFormat:@"    i64.load32_%@\n", sgn ? @"s" : @"u"];
            else             [out appendFormat:@"    %@.load\n", p];
        } else {
            [out appendFormat:@"    %@.load\n", p];
        }
        [self setResult:res canon:NO out:out];    // loads produce canonical
        return;
    }
    case XTIROpStore: case XTIROpStoreVolatile: {
        // Operands: [ptr, value, mem], sized by the value's type.
        if (ops.count < 2) return;
        XTIROperand *vop = ops[1];
        XTIRType *vt = (vop.kind == XTIROperandKindUse)
            ? fn.values[@(vop.valueId)].type : vop.type;
        if (vt && vt.kind == XTIRTypeKindAgg) {
            [self pushOperand:ops[0] fn:fn out:out];
            [self pushOperand:vop fn:fn out:out];   // slot address
            [out appendFormat:@"    i32.const %lu\n    memory.copy\n",
                              (unsigned long)[self wasmAggSize:vt.layout]];
            return;
        }
        [self pushOperand:ops[0] fn:fn out:out];
        [self pushOperand:vop fn:fn out:out];
        uint32_t w = vt ? (vt.byteWidth ?: 4) : 4;
        NSString *p = wasmValType(vt);
        if ([p isEqualToString:@"i32"] || [p isEqualToString:@"i64"]) {
            if (w == 1)      [out appendFormat:@"    %@.store8\n", p];
            else if (w == 2) [out appendFormat:@"    %@.store16\n", p];
            else if (w == 4 && [p isEqualToString:@"i64"])
                             [out appendString:@"    i64.store32\n"];
            else             [out appendFormat:@"    %@.store\n", p];
        } else {
            [out appendFormat:@"    %@.store\n", p];
        }
        return;
    }
    case XTIROpMemCopy:
        // Operands: [dst, src, size, mem].
        if (ops.count < 3) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [self pushOperand:ops[1] fn:fn out:out];
        [self pushOperand:ops[2] fn:fn out:out];
        [out appendString:@"    memory.copy\n"];
        return;
    case XTIROpMemSet:
        // Operands: [dst, byte, size, mem].
        if (ops.count < 3) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [self pushOperand:ops[1] fn:fn out:out];
        [self pushOperand:ops[2] fn:fn out:out];
        [out appendString:@"    memory.fill\n"];
        return;
    case XTIROpAddrOf: {
        // Operand: Sym (global / literal) or Use of a pinned local, whose
        // local already holds its frame address.
        if (!res || ops.count < 1) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpFieldAddr: {
        // Operands: [base:Ptr(Agg), ImmI(field index)] → base + RECORDED offset.
        if (!res || ops.count < 2) return;
        XTIROperand *base = ops[0];
        XTIRType *bt = (base.kind == XTIROperandKindUse)
            ? fn.values[@(base.valueId)].type : base.type;
        XTIRLayout *lay = bt.pointeeType.layout;
        NSUInteger off = [self wasmFieldOffset:lay index:(NSUInteger)ops[1].intValue];
        [self pushOperand:base fn:fn out:out];
        if (off) [out appendFormat:@"    i32.const %lu\n    i32.add\n", (unsigned long)off];
        [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpElementAddr: {
        // Operands: [base:Ptr(T), index] → base + index·sizeof(T).
        if (!res || ops.count < 2) return;
        XTIROperand *base = ops[0];
        XTIRType *bt = (base.kind == XTIROperandKindUse)
            ? fn.values[@(base.valueId)].type : base.type;
        NSUInteger es = bt.pointeeType ? ([self wasmFieldWidth:bt.pointeeType] ?: 1) : 1;
        [self pushOperand:base fn:fn out:out];
        [self pushOperand:ops[1] fn:fn out:out];
        // The index may be a narrow canonical or a 64-bit value; normalise to i32.
        XTIROperand *idx = ops[1];
        XTIRType *it = (idx.kind == XTIROperandKindUse)
            ? fn.values[@(idx.valueId)].type : idx.type;
        if (is64(it)) [out appendString:@"    i32.wrap_i64\n"];
        if (es != 1)
            [out appendFormat:@"    i32.const %lu\n    i32.mul\n", (unsigned long)es];
        [out appendString:@"    i32.add\n"];
        [self setResult:res canon:NO out:out];
        return;
    }

    // ── Aggregates ─────────────────────────────────────────────────────────
    case XTIROpAggBuild: {
        // Operands: one per field; the result's frame slot is the storage.
        if (!res) return;
        XTIRLayout *lay = res.type.layout;
        NSUInteger nf = lay.fields.count;
        for (NSUInteger i = 0; i < nf && i < ops.count; i++) {
            XTIRLayoutField *f = lay.fields[i];
            XTIRType *ft = f.type;
            if (isMemOrVoid(ft)) continue;
            [out appendFormat:@"    local.get $v%u\n", vnum(res.valueId)];
            if (ft.kind == XTIRTypeKindAgg) {
                // Nested aggregate value: copy its bytes into place.
                if (f.byteOffset)
                    [out appendFormat:@"    i32.const %u\n    i32.add\n", f.byteOffset];
                [self pushOperand:ops[i] fn:fn out:out];
                [out appendFormat:@"    i32.const %lu\n    memory.copy\n",
                                  (unsigned long)[self wasmAggSize:ft.layout]];
                continue;
            }
            if (f.byteOffset)
                [out appendFormat:@"    i32.const %u\n    i32.add\n", f.byteOffset];
            [self pushOperand:ops[i] fn:fn out:out];
            uint32_t w = ft.byteWidth ?: 4;
            NSString *p = wasmValType(ft);
            if ([p isEqualToString:@"i32"] || [p isEqualToString:@"i64"]) {
                if (w == 1)      [out appendFormat:@"    %@.store8\n", p];
                else if (w == 2) [out appendFormat:@"    %@.store16\n", p];
                else if (w == 4 && [p isEqualToString:@"i64"])
                                 [out appendString:@"    i64.store32\n"];
                else             [out appendFormat:@"    %@.store\n", p];
            } else               [out appendFormat:@"    %@.store\n", p];
        }
        return;
    }
    case XTIROpAggExtract: {
        // Operands: [agg(Use), ImmI(field index)] → field value.
        if (!res || ops.count < 2) return;
        XTIROperand *agg = ops[0];
        XTIRType *at = (agg.kind == XTIROperandKindUse)
            ? fn.values[@(agg.valueId)].type : agg.type;
        XTIRLayout *lay = at.layout;
        NSUInteger idx = (NSUInteger)ops[1].intValue;
        NSUInteger off = [self wasmFieldOffset:lay index:idx];
        XTIRType *ft = idx < lay.fields.count ? lay.fields[idx].type : nil;
        if (ft && ft.kind == XTIRTypeKindAgg) {
            // Projecting a nested aggregate: copy into the RESULT's slot.
            [out appendFormat:@"    local.get $v%u\n", vnum(res.valueId)];
            [self pushOperand:agg fn:fn out:out];
            if (off) [out appendFormat:@"    i32.const %lu\n    i32.add\n", (unsigned long)off];
            [out appendFormat:@"    i32.const %lu\n    memory.copy\n",
                              (unsigned long)[self wasmAggSize:ft.layout]];
            return;
        }
        [self pushOperand:agg fn:fn out:out];
        if (off) [out appendFormat:@"    i32.const %lu\n    i32.add\n", (unsigned long)off];
        uint32_t w = ft ? (ft.byteWidth ?: 4) : 4;
        BOOL sgn = ft ? XTIRTypeKindIsSigned(ft.kind) : NO;
        NSString *p = wasmValType(ft);
        if ([p isEqualToString:@"i32"] || [p isEqualToString:@"i64"]) {
            if (w == 1)      [out appendFormat:@"    %@.load8_%@\n", p, sgn ? @"s" : @"u"];
            else if (w == 2) [out appendFormat:@"    %@.load16_%@\n", p, sgn ? @"s" : @"u"];
            else if (w == 4 && [p isEqualToString:@"i64"])
                             [out appendFormat:@"    i64.load32_%@\n", sgn ? @"s" : @"u"];
            else             [out appendFormat:@"    %@.load\n", p];
        } else               [out appendFormat:@"    %@.load\n", p];
        [self setResult:res canon:NO out:out];
        return;
    }

    // ── Calls ─────────────────────────────────────────────────────────────
    case XTIROpCall: case XTIROpCallCloaked: case XTIROpCallBanked: {
        // Direct call: [Sym callee, args…, mem]. Banking collapses on a flat
        // target. Aggregate args pass the slot ADDRESS (callee-read-only by
        // SSA construction); an aggregate result goes through a hidden
        // leading sret param pointing at the result value's slot.
        if (ops.count < 1 || ops[0].kind != XTIROperandKindSym) {
            [XTWasmBackend todo:@"call with non-symbol callee"];
            if (res) { [out appendString:@"    i32.const 0\n"]; [self setResult:res canon:NO out:out]; }
            return;
        }
        XTIRSymbol *callee = [mod symbolForId:ops[0].symbolId];
        BOOL sretCall = res && res.type.kind == XTIRTypeKindAgg;
        if (sretCall) [out appendFormat:@"    local.get $v%u\n", vnum(res.valueId)];
        for (NSUInteger i = 1; i < ops.count; i++)
            [self pushOperand:ops[i] fn:fn out:out];
        [out appendFormat:@"    call $%@\n", callee.name];
        if (res && !sretCall && !isMemOrVoid(res.type))
            [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpCallIndirect:
    case XTIROpCallBankedIndirect: {
        // [fnptr(Use), args…, mem]: the fn "pointer" IS a table index; the
        // engine type-checks the call against the declared functype and
        // TRAPS on a null or mismatched slot — a botched dispatch fails
        // loudly instead of jumping to address zero.
        if (ops.count < 1) return;
        BOOL sretCall = res && res.type.kind == XTIRTypeKindAgg;
        if (sretCall) [out appendFormat:@"    local.get $v%u\n", vnum(res.valueId)];
        NSMutableArray<XTIRType *> *argTys = [NSMutableArray array];
        for (NSUInteger i = 1; i < ops.count; i++) {
            XTIROperand *a = ops[i];
            XTIRType *t = (a.kind == XTIROperandKindUse)
                ? fn.values[@(a.valueId)].type : a.type;
            [argTys addObject:t ?: [XTIRType i32Type]];
            [self pushOperand:a fn:fn out:out];
        }
        [self pushOperand:ops[0] fn:fn out:out];
        NSString *ty = [self indirectTypeForArgs:argTys
                                          result:res.type] /* Agg → the leading sret param this call pushed (bug 606) */;
        [out appendFormat:@"    call_indirect (type $%@)\n", ty];
        if (res && !sretCall && !isMemOrVoid(res.type))
            [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpVTblDispatch: {
        // [recv, ImmI(slot), args…, mem] → recv[0] is the vtable address,
        // vtable[slot] the method's table index; the method's first param is
        // the receiver.
        if (ops.count < 2) return;
        BOOL sretCall = res && res.type.kind == XTIRTypeKindAgg;
        if (sretCall) [out appendFormat:@"    local.get $v%u\n", vnum(res.valueId)];
        NSMutableArray<XTIRType *> *argTys = [NSMutableArray array];
        XTIROperand *recv = ops[0];
        XTIRType *rt = (recv.kind == XTIROperandKindUse)
            ? fn.values[@(recv.valueId)].type : recv.type;
        [argTys addObject:rt ?: [XTIRType i32Type]];
        [self pushOperand:recv fn:fn out:out];
        for (NSUInteger i = 2; i < ops.count; i++) {
            XTIROperand *a = ops[i];
            XTIRType *t = (a.kind == XTIROperandKindUse)
                ? fn.values[@(a.valueId)].type : a.type;
            [argTys addObject:t ?: [XTIRType i32Type]];
            [self pushOperand:a fn:fn out:out];
        }
        [self pushOperand:recv fn:fn out:out];
        [out appendString:@"    i32.load\n"];                 // vtable address
        int64_t slot = ops[1].intValue;
        if (slot) [out appendFormat:@"    i32.const %lld\n    i32.add\n", slot * 4];
        [out appendString:@"    i32.load\n"];                 // table index
        NSString *ty = [self indirectTypeForArgs:argTys
                                          result:res.type] /* Agg → the leading sret param this call pushed (bug 606) */;
        [out appendFormat:@"    call_indirect (type $%@)\n", ty];
        if (res && !sretCall && !isMemOrVoid(res.type))
            [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpVTblLoad: {
        // [recv, ImmI(slot), mem] → the slot's table index; null receiver or
        // empty slot → 0 (that IS respondsTo — §4/§5).
        if (!res || ops.count < 2) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendFormat:@"    local.set $v%u\n", vnum(res.valueId)];   // scratch
        [out appendFormat:@"    local.get $v%u\n    if\n", vnum(res.valueId)];
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendString:@"    i32.load\n"];
        int64_t slot = ops[1].intValue;
        if (slot) [out appendFormat:@"    i32.const %lld\n    i32.add\n", slot * 4];
        [out appendFormat:@"    i32.load\n    local.set $v%u\n    else\n"
                          @"    i32.const 0\n    local.set $v%u\n    end\n",
                          vnum(res.valueId), vnum(res.valueId)];
        return;
    }
    case XTIROpProtoDispatch: {
        // [recv, ImmI(protoId), ImmI(index), args…, mem]: the callee's table
        // index comes from the receiver's itable ($__xtc_itab, emitted into
        // this module), and the call is the VTblDispatch call_indirect. A
        // class that does not answer to the protocol gives index 0, which
        // traps.
        if (ops.count < 3) return;
        BOOL sretCall = res && res.type.kind == XTIRTypeKindAgg;
        if (sretCall) [out appendFormat:@"    local.get $v%u\n", vnum(res.valueId)];
        NSMutableArray<XTIRType *> *argTys = [NSMutableArray array];
        XTIROperand *recv = ops[0];
        XTIRType *rt = (recv.kind == XTIROperandKindUse)
            ? fn.values[@(recv.valueId)].type : recv.type;
        [argTys addObject:rt ?: [XTIRType i32Type]];
        [self pushOperand:recv fn:fn out:out];
        for (NSUInteger i = 3; i < ops.count; i++) {
            XTIROperand *a = ops[i];
            XTIRType *t = (a.kind == XTIROperandKindUse)
                ? fn.values[@(a.valueId)].type : a.type;
            [argTys addObject:t ?: [XTIRType i32Type]];
            [self pushOperand:a fn:fn out:out];
        }
        [self pushOperand:recv fn:fn out:out];
        [self emitItabLookup:ops out:out];
        NSString *ty = [self indirectTypeForArgs:argTys
                                          result:res.type] /* Agg → the leading sret param this call pushed (bug 606) */;
        [out appendFormat:@"    call_indirect (type $%@)\n", ty];
        if (res && !sretCall && !isMemOrVoid(res.type))
            [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpProtoLoad:
        // [recv, ImmI(protoId), ImmI(index), mem] → the table index alone, 0
        // for a null receiver or an unimplemented `optional` (respondsTo).
        if (!res || ops.count < 3) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [self emitItabLookup:ops out:out];
        [self setResult:res canon:NO out:out];
        return;

    // ── ARC ────────────────────────────────────────────────────────────────
    case XTIROpRetain:
        if (ops.count < 1) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendString:@"    call $__xtc_retain\n"];
        return;
    case XTIROpRelease: case XTIROpAutorelease:
        // Autorelease degrades to an immediate Release (no pool), like the
        // sibling backends.
        if (ops.count < 1) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendString:@"    call $__xtc_release\n"];
        return;
    case XTIROpWeakRegister:
        // [slot, obj, mem] — link the slot into the object's intrusive chain
        // (weak-refs-intrusive.md; the runtime guards non-objects).
        if (ops.count < 2) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [self pushOperand:ops[1] fn:fn out:out];
        [out appendString:@"    call $_xtc_weak_register\n"];
        return;
    case XTIROpWeakUnregister:
        if (ops.count < 1) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendString:@"    call $_xtc_weak_unregister\n"];
        return;
    case XTIROpWeakLoad:
        if (!res || ops.count < 1) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendString:@"    i32.load\n"];    // load(slot) — retain is the lowering's
        [self setResult:res canon:NO out:out];
        return;
    case XTIROpClassDowncast: case XTIROpClassDowncastFailable:
        [XTWasmBackend todo:@"class downcast (stage 2)"];
        if (res && ops.count >= 1) {
            [self pushOperand:ops[0] fn:fn out:out];
            [self setResult:res canon:NO out:out];
        }
        return;

    // ── SIMD (V* from the vectoriser) → wasm v128 ─────────────────────────
    case XTIROpVLoad: {       // operands: [ptr, mem] — load 128 bits
        if (!res || ops.count < 1) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendString:@"    v128.load\n"];
        [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpVStore: {      // operands: [ptr, vec, mem]
        if (ops.count < 2) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [self pushOperand:ops[1] fn:fn out:out];
        [out appendString:@"    v128.store\n"];
        return;
    }
    case XTIROpVSplat: {      // operands: [scalar] — broadcast to all lanes
        if (!res || ops.count < 1) return;
        NSString *shape = wasmLaneShape(res.type.pointeeType);
        if (!shape) { [XTWasmBackend todo:@"VSplat lane"]; return; }
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendFormat:@"    %@.splat\n", shape];
        [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpVAdd: case XTIROpVSub: case XTIROpVMul:
    case XTIROpVAnd: case XTIROpVOr:  case XTIROpVXor: {
        if (!res || ops.count < 2) return;
        BOOL bitwise = (insn.opcode == XTIROpVAnd || insn.opcode == XTIROpVOr ||
                        insn.opcode == XTIROpVXor);
        XTIRType *lane = res.type.pointeeType;
        if (insn.opcode == XTIROpVMul && lane && lane.byteWidth == 1) {
            // wasm has no i8x16.mul: widen both to i16x8 (low/high halves),
            // multiply there, and take each 16-bit product's LOW byte back —
            // exact wrapping u8*u8/i8*i8 (low 8 bits are sign-agnostic).
            [self pushOperand:ops[0] fn:fn out:out];
            [out appendString:@"    i16x8.extend_low_i8x16_u\n"];
            [self pushOperand:ops[1] fn:fn out:out];
            [out appendString:@"    i16x8.extend_low_i8x16_u\n    i16x8.mul\n"];
            [self pushOperand:ops[0] fn:fn out:out];
            [out appendString:@"    i16x8.extend_high_i8x16_u\n"];
            [self pushOperand:ops[1] fn:fn out:out];
            [out appendString:@"    i16x8.extend_high_i8x16_u\n    i16x8.mul\n"];
            [out appendString:@"    i8x16.shuffle 0 2 4 6 8 10 12 14"
                              @" 16 18 20 22 24 26 28 30\n"];
            [self setResult:res canon:NO out:out];
            return;
        }
        NSString *shape = bitwise ? nil : wasmLaneShape(lane);
        if (!bitwise && !shape) { [XTWasmBackend todo:@"V-arith lane"]; return; }
        [self pushOperand:ops[0] fn:fn out:out];
        [self pushOperand:ops[1] fn:fn out:out];
        if (bitwise)
            [out appendFormat:@"    v128.%@\n",
                (insn.opcode == XTIROpVAnd) ? @"and" :
                (insn.opcode == XTIROpVOr)  ? @"or"  : @"xor"];
        else
            [out appendFormat:@"    %@.%@\n", shape,
                (insn.opcode == XTIROpVAdd) ? @"add" :
                (insn.opcode == XTIROpVSub) ? @"sub" : @"mul"];
        [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpVMax: case XTIROpVMin: {   // lane-wise max/min (u/s from lane)
        if (!res || ops.count < 2) return;
        XTIRType *lane = res.type.pointeeType;
        NSString *shape = wasmLaneShape(lane);
        if (!shape) { [XTWasmBackend todo:@"VMax/VMin lane"]; return; }
        BOOL flt = lane && XTIRTypeKindIsFloating(lane.kind);
        BOOL sgn = lane && XTIRTypeKindIsSigned(lane.kind);
        NSString *mn = (insn.opcode == XTIROpVMax)
            ? (flt ? @"max" : (sgn ? @"max_s" : @"max_u"))
            : (flt ? @"min" : (sgn ? @"min_s" : @"min_u"));
        [self pushOperand:ops[0] fn:fn out:out];
        [self pushOperand:ops[1] fn:fn out:out];
        [out appendFormat:@"    %@.%@\n", shape, mn];
        [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpVICmp: {       // lane-wise compare → 0/-1 mask; predicate
        if (!res || ops.count < 2) return;
        NSString *shape = wasmLaneShape(res.type.pointeeType);
        if (!shape) { [XTWasmBackend todo:@"VICmp lane"]; return; }
        static NSString *const vpreds[] = { @"eq", @"ne", @"lt_s", @"gt_s", @"le_s",
                                            @"ge_s", @"lt_u", @"gt_u", @"le_u", @"ge_u" };
        [self pushOperand:ops[0] fn:fn out:out];
        [self pushOperand:ops[1] fn:fn out:out];
        [out appendFormat:@"    %@.%@\n", shape, wasmCmpMn(vpreds, 10, insn.predicate)];
        [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpVAddLP: {      // unsigned add-long-pairwise (widen ×2)
        if (!res || ops.count < 1) return;
        XTIROperand *src = ops[0];
        XTIRType *st = (src.kind == XTIROperandKindUse)
            ? fn.values[@(src.valueId)].type : src.type;
        NSUInteger iw = st.pointeeType ? st.pointeeType.byteWidth : 2;
        [self pushOperand:src fn:fn out:out];
        [out appendString:(iw == 1) ? @"    i16x8.extadd_pairwise_i8x16_u\n"
                                    : @"    i32x4.extadd_pairwise_i16x8_u\n"];
        [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpVReduceAdd: {  // scalar <- horizontal add; i32/u32 lanes (.4s)
        // by construction (like arm64's addv path). wasm has no horizontal
        // add — extract the four lanes and chain scalar adds.
        if (!res || ops.count < 1) return;
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendString:@"    i32x4.extract_lane 0\n"];
        for (int k = 1; k <= 3; k++) {
            [self pushOperand:ops[0] fn:fn out:out];
            [out appendFormat:@"    i32x4.extract_lane %d\n    i32.add\n", k];
        }
        [self setResult:res canon:NO out:out];
        return;
    }
    case XTIROpVReduceMax: case XTIROpVReduceMin: {  // horizontal max/min, .4s
        // Seed the result local with lane 0, then fold lanes 1..3 through
        // `select` (each lane is extracted twice — the running value lives in
        // the result local, so no scratch local is needed).
        if (!res || ops.count < 1) return;
        BOOL sgn = XTIRTypeKindIsSigned(res.type.kind);
        NSString *cmp = (insn.opcode == XTIROpVReduceMax)
            ? (sgn ? @"gt_s" : @"gt_u") : (sgn ? @"lt_s" : @"lt_u");
        [self pushOperand:ops[0] fn:fn out:out];
        [out appendFormat:@"    i32x4.extract_lane 0\n    local.set $v%u\n",
                          vnum(res.valueId)];
        for (int k = 1; k <= 3; k++) {
            [out appendFormat:@"    local.get $v%u\n", vnum(res.valueId)];
            [self pushOperand:ops[0] fn:fn out:out];
            [out appendFormat:@"    i32x4.extract_lane %d\n", k];
            [out appendFormat:@"    local.get $v%u\n", vnum(res.valueId)];
            [self pushOperand:ops[0] fn:fn out:out];
            [out appendFormat:@"    i32x4.extract_lane %d\n", k];
            [out appendFormat:@"    i32.%@\n    select\n    local.set $v%u\n",
                              cmp, vnum(res.valueId)];
        }
        return;
    }

    // ── Misc ──────────────────────────────────────────────────────────────
    case XTIROpAsm:
        // No meaningful lowering — ARCH_wasm32-guarded library source is the
        // substitute (the arm64 precedent, wasm-target.md §7). FATAL: this
        // printed and carried on, exit 0, and the module it then wrote had the
        // asm's effect missing and a type error where its value was used —
        // refused by wasm-validate, and by node at load (bug 131's residue).
        fprintf(stderr, "xcc-cg-wasm32: error: inline asm has no wasm lowering "
                        "(guard the source with #if ARCH_wasm32)\n");
        sFatalImportError = YES;
        return;
    case XTIROpBankSave: case XTIROpBankRestore: case XTIROpBankSelectFor:
        NSCAssert(NO, @"banking opcode on the wasm32 target");
        return;
    case XTIROpDbgValue:
        return;
    case XTIROpPhi:
        return;   // handled on predecessor edges
    default:
        [XTWasmBackend todo:[NSString stringWithFormat:@"opcode %d", (int)insn.opcode]];
        if (res && !isMemOrVoid(res.type)) {
            [out appendFormat:@"    %@.const 0\n", wasmValType(res.type)];
            [self setResult:res canon:NO out:out];
        }
        return;
    }
}

#pragma mark - Generated runtime

// The allocator + ARC runtime, generated as wasm. The 40-byte header is the
// SAME contract every hosted backend writes (magic "BOTX"@0, stride u32@4,
// count u32@12, dealloc TABLE INDEX@20, weak head@28, refcount u32@36,
// payload@40 — see _xtc_alloc in src/xtc/main.m and rt-freestanding.c), so
// `.length` header reads and delete[] iteration work unchanged. Bump
// allocation from $__heap_base upward, growing the memory a MiB at a time;
// everything below the base is data/stack, which makes the ARC heap guard a
// single compare. Freed blocks wait on size lists and are reused, or merged
// by address when the heap would grow; memory.grow is real.
// `  (data (i32.const A) "…") ;; c` as a passive segment, its address and
// length (bytes of the literal: `\xx` is one) returned for memory.init.
+ (NSString *)passiveSegment:(NSString *)seg address:(uint32_t *)addr length:(uint32_t *)len {
    NSRange c = [seg rangeOfString:@"(i32.const "];
    NSRange q = [seg rangeOfString:@"\""];
    *addr = (uint32_t)strtoul([seg substringFromIndex:c.location + 11].UTF8String, NULL, 10);
    NSRange q2 = [seg rangeOfString:@"\")" options:NSBackwardsSearch];
    uint32_t n = 0;
    for (NSUInteger i = q.location + 1; i < q2.location; i++) {
        if ([seg characterAtIndex:i] == '\\') i += 2;
        n++;
    }
    *len = n;
    return [NSString stringWithFormat:@"  (data %@", [seg substringFromIndex:q.location]];
}

// The threaded runtime (sThreaded): the allocator's heap frontier and size-list
// table become words in memory read and written atomically; every runtime
// function that touches them or the lists, and the weak-reference chain, runs
// under one re-entrant lock (a
// release inside _xtc_dealloc can free again); retain and release are
// compare-and-swap loops that never revive a count of 0.
+ (NSString *)threadedRuntime:(NSString *)fns {
    uint32_t heapW = sRtWords, lockW = sRtWords + 8, depthW = sRtWords + 12;
    NSMutableString *t = [fns mutableCopy];
    NSMutableArray<NSString *> *funcs = [NSMutableArray array];
    for (NSString *chunk in [t componentsSeparatedByString:@"\n  (func "])
        [funcs addObject:chunk];
    NSMutableString *out = [NSMutableString string];
    NSMutableString *wrappers = [NSMutableString string];
    for (NSUInteger i = 0; i < funcs.count; i++) {
        NSString *f = funcs[i];
        if (i > 0) f = [@"\n  (func " stringByAppendingString:f];
        NSString *name = nil;
        if (i > 0) {
            NSUInteger e = 9;
            while (e < f.length && [f characterAtIndex:e] != ' ' && [f characterAtIndex:e] != '\n')
                e++;
            name = [f substringWithRange:NSMakeRange(9, e - 9)];
        }
        BOOL touches = [f containsString:@"$__heap\n"] || [f containsString:@"$__bins\n"]
                    || [f containsString:@"call $__xtc_file\n"];
        if (name && ([name isEqualToString:@"$__xtc_retain"] || [name isEqualToString:@"$__xtc_release"])) {
            [out appendString:[name isEqualToString:@"$__xtc_retain"] ? [self atomicRetain] : [self atomicRelease]];
            // Whatever follows the function's closing `  )` (the split
            // took the newline after it).
            NSRange end = [f rangeOfString:@"\n  )"];
            [out appendString:[f substringFromIndex:end.location + 4]];
            continue;
        }
        if (name && (touches || [name hasPrefix:@"$_xtc_weak_"] || [name hasPrefix:@"$_xtc_simd_"])) {
            // The body as $name__nl; $name takes the lock around it.
            NSRange hdrEnd = [f rangeOfString:@"\n" options:0 range:NSMakeRange(1, f.length - 1)];
            NSString *hdr = [f substringWithRange:NSMakeRange(1, hdrEnd.location - 1)];
            NSString *sig = [hdr substringFromIndex:8 + name.length];
            f = [f stringByReplacingCharactersInRange:NSMakeRange(9, name.length)
                                           withString:[name stringByAppendingString:@"__nl"]];
            // The exports go to the wrapper (sig carries them), not to the
            // body: one name, one export (#2165).
            NSRange nlHdr = [f rangeOfString:@"\n" options:0 range:NSMakeRange(1, f.length - 1)];
            NSString* bare = [[NSRegularExpression regularExpressionWithPattern:@" \\(export \"[^\"]*\"\\)" options:0 error:nil]
                stringByReplacingMatchesInString:[f substringToIndex:nlHdr.location] options:0
                                           range:NSMakeRange(0, nlHdr.location) withTemplate:@""];
            f = [bare stringByAppendingString:[f substringFromIndex:nlHdr.location]];
            NSArray *toks = [sig componentsSeparatedByString:@" "];
            NSMutableString *args = [NSMutableString string];
            BOOL result = [sig containsString:@"(result"];
            // The result's own type: the registry's span is an i64.
            NSString *rloc = [NSString stringWithFormat:@"    (local $__r %s)\n",
                                                        [sig containsString:@"(result i64)"] ? "i64" : "i32"];
            for (NSUInteger k = 0; k + 1 < toks.count; k++)
                if ([toks[k] isEqualToString:@"(param"])
                    [args appendFormat:@"    local.get %@\n", toks[k + 1]];
            // The loader allocates thread stacks and sync words from the heap.
            NSString *ex = [sig containsString:@"(export "]           ? @""
                         : [name isEqualToString:@"$_xtc_alloc"]  ? @" (export \"_xtc_alloc\")"
                         : [name isEqualToString:@"$_xtc_free"]   ? @" (export \"_xtc_free\")" : @"";
            [wrappers appendFormat:@"  (func %@%@%@\n%@    call $__xt_lock\n%@    call %@__nl\n%@    call $__xt_unlock\n%@  )\n",
                                   name, ex, sig, result ? rloc : @"", args, name,
                                   result ? @"    local.set $__r\n" : @"", result ? @"    local.get $__r\n" : @""];
        }
        [out appendString:f];
    }
    NSString *r = out;
    r = [r stringByReplacingOccurrencesOfString:@"global.get $__heap\n" withString:@"call $__heap_get\n"];
    r = [r stringByReplacingOccurrencesOfString:@"global.set $__heap\n" withString:@"call $__heap_set\n"];
    r = [r stringByReplacingOccurrencesOfString:@"global.get $__bins\n" withString:@"call $__bins_get\n"];
    r = [r stringByReplacingOccurrencesOfString:@"global.set $__bins\n" withString:@"call $__bins_set\n"];
    r = [r stringByReplacingOccurrencesOfString:@"global.get $__freed\n" withString:@"call $__freed_get\n"];
    r = [r stringByReplacingOccurrencesOfString:@"global.set $__freed\n" withString:@"call $__freed_set\n"];
    if (sNeedsSimd) {
        r = [r stringByReplacingOccurrencesOfString:@"global.get $__simd\n" withString:@"call $__simd_get\n"];
        r = [r stringByReplacingOccurrencesOfString:@"global.set $__simd\n" withString:@"call $__simd_set\n"];
    }
    NSMutableString *h = [NSMutableString stringWithString:r];
    [h appendString:wrappers];
    [h appendFormat:@""
    "  (func $__heap_get (result i32)\n    i32.const %u\n    i32.atomic.load\n  )\n"
    "  (func $__heap_set (param $v i32)\n    i32.const %u\n    local.get $v\n    i32.atomic.store\n  )\n"
    "  (func $__bins_get (result i32)\n    i32.const %u\n    i32.atomic.load\n  )\n"
    "  (func $__bins_set (param $v i32)\n    i32.const %u\n    local.get $v\n    i32.atomic.store\n  )\n"
    "  (func $__freed_get (result i32)\n    i32.const %u\n    i32.atomic.load\n  )\n"
    "  (func $__freed_set (param $v i32)\n    i32.const %u\n    local.get $v\n    i32.atomic.store\n  )\n",
    heapW, heapW, sRtWords + 24, sRtWords + 24, sRtWords + 28, sRtWords + 28];
    // The registry's table (#1544), past the loader's TLS key counter at +16.
    if (sNeedsSimd)
        [h appendFormat:@""
        "  (func $__simd_get (result i32)\n    i32.const %u\n    i32.atomic.load\n  )\n"
        "  (func $__simd_set (param $v i32)\n    i32.const %u\n    local.get $v\n    i32.atomic.store\n  )\n",
        sRtWords + 20, sRtWords + 20];
    // The lock: the owner's __tid in lockW (0 free), the depth in depthW. A
    // contended thread sleeps on the word (a Worker may block).
    [h appendFormat:@""
    "  (func $__xt_lock\n    (local $o i32)\n"
    "    i32.const %u\n    i32.atomic.load\n    global.get $__tid\n    i32.eq\n"
    "    if\n      i32.const %u\n      i32.const %u\n      i32.load\n      i32.const 1\n      i32.add\n      i32.store\n      return\n    end\n"
    "    loop $spin\n"
    "      i32.const %u\n      i32.const 0\n      global.get $__tid\n      i32.atomic.rmw.cmpxchg\n      local.tee $o\n      i32.eqz\n"
    "      if\n        i32.const %u\n        i32.const 1\n        i32.store\n        return\n      end\n"
    "      ;; asleep while the owner the exchange saw still holds it (never 0)\n"
    "      i32.const %u\n      local.get $o\n      i64.const -1\n      memory.atomic.wait32\n      drop\n"
    "      br $spin\n"
    "    end\n  )\n"
    "  (func $__xt_unlock\n    (local $d i32)\n"
    "    i32.const %u\n    i32.load\n    i32.const 1\n    i32.sub\n    local.set $d\n"
    "    i32.const %u\n    local.get $d\n    i32.store\n"
    "    local.get $d\n    i32.eqz\n"
    "    if\n      i32.const %u\n      i32.const 0\n      i32.atomic.store\n"
    "      i32.const %u\n      i32.const 1\n      memory.atomic.notify\n      drop\n    end\n  )\n",
    lockW, depthW, depthW, lockW, depthW, lockW, depthW, depthW, lockW, lockW];
    return h;
}

// A program that makes forward headers (#636; sNeedsFwd) has its retain and
// release step from an inner instance to its outermost owner first; any other
// program has none to meet, and its runtime stays as it was. As the port.
+ (NSString *)fwdWalk {
    return sNeedsFwd ? @"    local.get $p\n    call $_xtc_fwd_owner\n    local.set $p\n" : @"";
}

// An element of an array of instances counts its array (#636): the arena says
// which, or 0 for any other pointer. As the port.
+ (NSString *)caLocal {
    return sNeedsCa ? @"    (local $ca i32)\n" : @"";
}
+ (NSString *)caWalk:(NSString *)v {
    return sNeedsCa ? [NSString stringWithFormat:@"    local.get $%@\n    call $_xtc_classarray_block\n    local.tee $ca\n"
                                                  "    if\n      local.get $ca\n      local.set $%@\n    end\n", v, v] : @"";
}

+ (NSString *)atomicRetain {
    return [NSString stringWithFormat:@""
    "\n  (func $__xtc_retain (param $p i32)\n"
    "    (local $rc i32)\n"
    "%@"
    "    local.get $p\n    global.get $__heap_base\n    i32.lt_u\n"
    "    if\n      return\n    end\n"
    "%@%@"
    "    loop $again\n"
    "      local.get $p\n      i32.const 4\n      i32.sub\n      i32.atomic.load\n"
    "      local.tee $rc\n      i32.eqz\n"
    "      if\n        return\n      end\n"
    "      local.get $p\n      i32.const 4\n      i32.sub\n"
    "      local.get $rc\n      local.get $rc\n      i32.const 1\n      i32.add\n"
    "      i32.atomic.rmw.cmpxchg\n      local.get $rc\n      i32.ne\n      br_if $again\n"
    "    end\n  )\n", [self caLocal], [self caWalk:@"p"], [self fwdWalk]];
}

+ (NSString *)atomicRelease {
    return [NSString stringWithFormat:@""
    "\n  (func $__xtc_release (param $p i32)\n"
    "    (local $rc i32)\n"
    "%@"
    "    local.get $p\n    global.get $__heap_base\n    i32.lt_u\n"
    "    if\n      return\n    end\n"
    "%@%@"
    "    loop $again\n"
    "      local.get $p\n      i32.const 4\n      i32.sub\n      i32.atomic.load\n"
    "      local.tee $rc\n      i32.eqz\n"
    "      if\n        return\n      end\n"
    "      local.get $p\n      i32.const 4\n      i32.sub\n"
    "      local.get $rc\n      local.get $rc\n      i32.const 1\n      i32.sub\n"
    "      i32.atomic.rmw.cmpxchg\n      local.get $rc\n      i32.ne\n      br_if $again\n"
    "    end\n"
    "    local.get $rc\n    i32.const 1\n    i32.eq\n"
    "    if\n      local.get $p\n      call $_xtc_dealloc\n    end\n  )\n", [self caLocal], [self caWalk:@"p"], [self fwdWalk]];
}

// The registry of large heap blocks (#1544): par sizes a captured pointer
// from the block it points into (Par.spanOf), as rt.c's registry lets the
// native runtimes do. A block of 64 KB and more with no dealloc (numbers,
// plain structs, C's malloc) is entered as it is made and taken out as it is
// freed. $__simd is the table, an allocator block: the count, the capacity, a
// flag set while the table itself is being replaced (whose new block is then
// not entered), and (start, end) pairs sorted by start. A threaded program
// keeps $__simd at __xt_rt + 20 and takes the heap's lock around the
// $_xtc_simd_ functions. As the port's text.
static const char *kSimdRegHook =
    "    local.get $d\n    i32.eqz\n"
    "    if\n"
    "      local.get $c\n      local.get $s\n      i32.mul\n      i32.const 65536\n      i32.ge_u\n"
    "      if\n"
    "        local.get $p\n        i32.const 40\n        i32.add\n"
    "        local.get $c\n        local.get $s\n        i32.mul\n"
    "        call $_xtc_simd_reg\n"
    "      end\n"
    "    end\n";
static const char *kSimdUnregHook =
    "    local.get $blk\n    i32.load offset=20\n    i32.eqz\n"
    "    if\n"
    "      local.get $blk\n      i32.load offset=12\n      local.get $blk\n      i32.load offset=4\n"
    "      i32.mul\n      i32.const 65536\n      i32.ge_u\n"
    "      if\n"
    "        local.get $blk\n        i32.const 40\n        i32.add\n"
    "        call $_xtc_simd_unreg\n"
    "      end\n"
    "    end\n";
#define kSimdRuntime \
    "  (func $__xtc_simd_find (param $p i32) (result i32)\n" \
    "    (local $r i32) (local $lo i32) (local $hi i32) (local $m i32)\n" \
    "    global.get $__simd\n    local.set $r\n" \
    "    i32.const 0\n    local.set $lo\n" \
    "    local.get $r\n    i32.load\n    local.set $hi\n" \
    "    block $done\n    loop $bs\n" \
    "    local.get $lo\n    local.get $hi\n    i32.ge_u\n    br_if $done\n" \
    "    local.get $lo\n    local.get $hi\n    i32.add\n    i32.const 1\n    i32.shr_u\n    local.set $m\n" \
    "    local.get $r\n    local.get $m\n    i32.const 3\n    i32.shl\n    i32.add\n" \
    "    i32.load offset=16\n    local.get $p\n    i32.le_u\n" \
    "    if\n      local.get $m\n      i32.const 1\n      i32.add\n      local.set $lo\n" \
    "    else\n      local.get $m\n      local.set $hi\n    end\n" \
    "    br $bs\n    end\n    end\n" \
    "    local.get $lo\n  )\n" \
    "  (func $_xtc_simd_reg (param $p i32) (param $bytes i32)\n" \
    "    (local $r i32) (local $q i32) (local $cap i32) (local $i i32)\n" \
    "    global.get $__simd\n    local.set $r\n" \
    "    local.get $r\n" \
    "    if\n" \
    "      ;; the table's own new block, while the table is replaced\n" \
    "      local.get $r\n      i32.load offset=8\n" \
    "      if\n        return\n      end\n" \
    "    end\n" \
    "    ;; full, or none yet\n" \
    "    local.get $r\n    i32.eqz\n    local.set $i\n" \
    "    local.get $r\n" \
    "    if\n" \
    "      local.get $r\n      i32.load\n      local.get $r\n      i32.load offset=4\n      i32.ge_u\n" \
    "      local.set $i\n" \
    "    end\n" \
    "    local.get $i\n" \
    "    if\n" \
    "      ;; a table of twice the room, 64 to start\n" \
    "      i32.const 64\n      local.set $cap\n" \
    "      local.get $r\n" \
    "      if\n" \
    "        local.get $r\n        i32.load offset=4\n        i32.const 1\n        i32.shl\n        local.set $cap\n" \
    "        local.get $r\n        i32.const 1\n        i32.store offset=8\n" \
    "      end\n" \
    "      local.get $cap\n      i32.const 3\n      i32.shl\n      i32.const 16\n      i32.add\n" \
    "      i32.const 1\n      i32.const 0\n      call $_xtc_alloc\n      local.set $q\n" \
    "      local.get $r\n" \
    "      if\n" \
    "        local.get $q\n        i32.const 16\n        i32.add\n" \
    "        local.get $r\n        i32.const 16\n        i32.add\n" \
    "        local.get $r\n        i32.load\n        i32.const 3\n        i32.shl\n" \
    "        memory.copy\n" \
    "        local.get $q\n        local.get $r\n        i32.load\n        i32.store\n" \
    "      end\n" \
    "      local.get $q\n      local.get $cap\n      i32.store offset=4\n" \
    "      local.get $q\n      global.set $__simd\n" \
    "      local.get $r\n" \
    "      if\n        local.get $r\n        i32.const 40\n        i32.sub\n        call $_xtc_free\n      end\n" \
    "      local.get $q\n      local.set $r\n" \
    "    end\n" \
    "    ;; open a slot at the first entry that starts above p\n" \
    "    local.get $r\n    i32.const 16\n    i32.add\n" \
    "    local.get $p\n    call $__xtc_simd_find\n    i32.const 3\n    i32.shl\n    i32.add\n" \
    "    local.tee $i\n    i32.const 8\n    i32.add\n" \
    "    local.get $i\n" \
    "    local.get $r\n    i32.const 16\n    i32.add\n" \
    "    local.get $r\n    i32.load\n    i32.const 3\n    i32.shl\n    i32.add\n" \
    "    local.get $i\n    i32.sub\n" \
    "    memory.copy\n" \
    "    local.get $i\n    local.get $p\n    i32.store\n" \
    "    local.get $i\n    local.get $p\n    local.get $bytes\n    i32.add\n    i32.store offset=4\n" \
    "    local.get $r\n    local.get $r\n    i32.load\n    i32.const 1\n    i32.add\n    i32.store\n  )\n" \
    "  (func $_xtc_simd_unreg (param $p i32)\n" \
    "    (local $r i32) (local $i i32) (local $e i32)\n" \
    "    global.get $__simd\n    local.tee $r\n    i32.eqz\n" \
    "    if\n      return\n    end\n" \
    "    local.get $p\n    call $__xtc_simd_find\n    local.tee $i\n    i32.eqz\n" \
    "    if\n      return\n    end\n" \
    "    ;; the entry before: the one that starts at p, if any\n" \
    "    local.get $r\n    i32.const 8\n    i32.add\n" \
    "    local.get $i\n    i32.const 3\n    i32.shl\n    i32.add\n    local.tee $e\n" \
    "    i32.load\n    local.get $p\n    i32.ne\n" \
    "    if\n      return\n    end\n" \
    "    local.get $e\n" \
    "    local.get $e\n    i32.const 8\n    i32.add\n" \
    "    local.get $r\n    i32.load\n    local.get $i\n    i32.sub\n    i32.const 3\n    i32.shl\n" \
    "    memory.copy\n" \
    "    local.get $r\n    local.get $r\n    i32.load\n    i32.const 1\n    i32.sub\n    i32.store\n  )\n" \
    "  (func $_xtc_simd_span%s (param $p i32) (result i64)\n" \
    "    (local $r i32) (local $i i32) (local $e i32)\n" \
    "    global.get $__simd\n    local.tee $r\n    i32.eqz\n" \
    "    if\n      i64.const -1\n      return\n    end\n" \
    "    local.get $p\n    call $__xtc_simd_find\n    local.tee $i\n    i32.eqz\n" \
    "    if\n      i64.const -1\n      return\n    end\n" \
    "    local.get $r\n    i32.const 8\n    i32.add\n" \
    "    local.get $i\n    i32.const 3\n    i32.shl\n    i32.add\n    local.tee $e\n" \
    "    i32.load offset=4\n    local.get $p\n    i32.le_u\n" \
    "    if\n      i64.const -1\n      return\n    end\n" \
    "    local.get $e\n    i32.load offset=4\n    local.get $p\n    i32.sub\n    i64.extend_i32_u\n  )\n"

+ (void)emitRuntimeInto:(NSMutableString *)out {
    // Ensure the per-element dealloc functype exists for the loop below.
    NSString *deallocTy = [self indirectTypeForArgs:@[[XTIRType i32Type]] result:nil];
    // link-libs: the app's runtime is the ONE runtime — export the entry
    // points a library imports (alloc / ARC / weak / heap-info) so the
    // loader can wire them through (decision 3).
    NSString *(^X)(NSString *) = ^NSString *(NSString *n) {
        return sLinkLibs ? [NSString stringWithFormat:@" (export \"%@\")", n] : @"";
    };

    // _xtc_alloc and _xtc_free are exported in every module, linked with
    // libraries or not: the loader allocates a Mutex's word, a thread's stack
    // and other runtime objects from the program's heap through them (#2165).
    // The allocator is SEGREGATED BY SIZE over the bump region: the header's
    // word at base+32 records the block's TOTAL size, free blocks carry
    // [size, next] in their first two words on a list for their size, and
    // the lists' heads sit in one lazily allocated table: exact sizes up to
    // 1024 bytes (8-byte steps), and 8 classes per power of two above that
    // (2^(k-3) bytes a class, a block over 1024 rounded up to its class's
    // step so it comes back on the same list). Allocation scans the table
    // from the request's size up (a bounded scan), pops the first block found
    // and splits it when the remainder can hold a minimal block; _xtc_free
    // pushes onto the block's list in constant time. When the heap would
    // grow, the lists are merged once: everything sorted by address,
    // neighbours joined, and the runs put back on the lists for their sizes,
    // so space freed in small blocks serves a large request again (#1997,
    // #2166). A REUSED block's payload is ZEROED — heap-new zero-initialises
    // ivars by contract, and the fresh-memory path only got that for free.
    [out appendFormat:@""
    "  (func $__xtc_log2 (param $sz i32) (result i32)\n"
    "    (local $k i32) (local $t i32)\n"
    "    ;; floor(log2(sz)): halve by 16, 8, 4, 2, 1 bits (no i32.clz in the\n"
    "    ;; module builder)\n"
    "    local.get $sz\n"
    "    local.set $t\n"
    "    local.get $t\n"
    "    i32.const 65536\n"
    "    i32.ge_u\n"
    "    if\n"
    "      local.get $t\n"
    "      i32.const 16\n"
    "      i32.shr_u\n"
    "      local.set $t\n"
    "      i32.const 16\n"
    "      local.set $k\n"
    "    end\n"
    "    local.get $t\n"
    "    i32.const 256\n"
    "    i32.ge_u\n"
    "    if\n"
    "      local.get $t\n"
    "      i32.const 8\n"
    "      i32.shr_u\n"
    "      local.set $t\n"
    "      local.get $k\n"
    "      i32.const 8\n"
    "      i32.add\n"
    "      local.set $k\n"
    "    end\n"
    "    local.get $t\n"
    "    i32.const 16\n"
    "    i32.ge_u\n"
    "    if\n"
    "      local.get $t\n"
    "      i32.const 4\n"
    "      i32.shr_u\n"
    "      local.set $t\n"
    "      local.get $k\n"
    "      i32.const 4\n"
    "      i32.add\n"
    "      local.set $k\n"
    "    end\n"
    "    local.get $t\n"
    "    i32.const 4\n"
    "    i32.ge_u\n"
    "    if\n"
    "      local.get $t\n"
    "      i32.const 2\n"
    "      i32.shr_u\n"
    "      local.set $t\n"
    "      local.get $k\n"
    "      i32.const 2\n"
    "      i32.add\n"
    "      local.set $k\n"
    "    end\n"
    "    local.get $t\n"
    "    i32.const 2\n"
    "    i32.ge_u\n"
    "    if\n"
    "      local.get $k\n"
    "      i32.const 1\n"
    "      i32.add\n"
    "      local.set $k\n"
    "    end\n"
    "    local.get $k\n"
    "  )\n"
    "  (func $__xtc_grid (param $sz i32) (result i32)\n"
    "    (local $s i32)\n"
    "    ;; a size over 1024 rounds up to its class's step (8 classes per power\n"
    "    ;; of two): [2^k, 2^(k+1)) in steps of 2^(k-3)\n"
    "    i32.const 1\n"
    "    local.get $sz\n"
    "    call $__xtc_log2\n"
    "    i32.const 3\n"
    "    i32.sub\n"
    "    i32.shl\n"
    "    local.tee $s\n"
    "    i32.const 1\n"
    "    i32.sub\n"
    "    local.get $sz\n"
    "    i32.add\n"
    "    i32.const 0\n"
    "    local.get $s\n"
    "    i32.sub\n"
    "    i32.and\n"
    "  )\n"
    "  (func $__xtc_cls (param $sz i32) (result i32)\n"
    "    (local $k i32)\n"
    "    ;; the table slot (a byte offset) of a size over 1024: word 130 is\n"
    "    ;; [1024, 1152), and each power of two has 8 classes of 2^(k-3) bytes\n"
    "    local.get $sz\n"
    "    call $__xtc_log2\n"
    "    local.tee $k\n"
    "    i32.const 10\n"
    "    i32.sub\n"
    "    i32.const 3\n"
    "    i32.shl\n"
    "    i32.const 130\n"
    "    i32.add\n"
    "    local.get $sz\n"
    "    local.get $k\n"
    "    i32.const 3\n"
    "    i32.sub\n"
    "    i32.shr_u\n"
    "    i32.const 7\n"
    "    i32.and\n"
    "    i32.add\n"
    "    i32.const 2\n"
    "    i32.shl\n"
    "  )\n"
    "  (func $__xtc_file (param $p i32) (param $sz i32)\n"
    "    (local $b i32) (local $s i32)\n"
    "    ;; put a free block on the list for its size: its exact size's list up\n"
    "    ;; to 1024 bytes, its size class's list above (#2166)\n"
    "    call $__xtc_bins\n"
    "    local.set $b\n"
    "    local.get $sz\n"
    "    i32.const 1024\n"
    "    i32.le_u\n"
    "    if\n"
    "      local.get $b\n"
    "      local.get $sz\n"
    "      i32.const 1\n"
    "      i32.shr_u\n"
    "      i32.add\n"
    "      local.set $s\n"
    "    else\n"
    "      local.get $b\n"
    "      local.get $sz\n"
    "      call $__xtc_cls\n"
    "      i32.add\n"
    "      local.set $s\n"
    "    end\n"
    "    local.get $p\n"
    "    local.get $sz\n"
    "    i32.store\n"
    "    local.get $p\n"
    "    local.get $s\n"
    "    i32.load\n"
    "    i32.store offset=4\n"
    "    local.get $s\n"
    "    local.get $p\n"
    "    i32.store\n"
    "  )\n"
    "  (func $_xtc_alloc%@ (param $c i32) (param $s i32) (param $d i32) (result i32)\n"
    "    (local $b i32) (local $p i32) (local $end i32) (local $total i32)\n"
    "    (local $cur i32) (local $sz i32) (local $rem i32) (local $bin i32)\n"
    "    (local $swept i32)\n"
    "    local.get $c\n"
    "    local.get $s\n"
    "    i32.mul\n"
    "    local.set $b\n"
    "    local.get $b\n"
    "    i32.const 16\n"
    "    i32.lt_u\n"
    "    if\n"
    "      i32.const 16\n"
    "      local.set $b\n"
    "    end\n"
    "    local.get $b\n"
    "    i32.const 40\n"
    "    i32.add\n"
    "    i32.const 7\n"
    "    i32.add\n"
    "    i32.const -8\n"
    "    i32.and\n"
    "    local.set $total\n"
    "    ;; over 1024 bytes a block takes its size class's upper bound, so it\n"
    "    ;; goes back on the list it came from when freed (#2166)\n"
    "    local.get $total\n"
    "    i32.const 1024\n"
    "    i32.gt_u\n"
    "    if\n"
    "      local.get $total\n"
    "      call $__xtc_grid\n"
    "      local.set $total\n"
    "    end\n"
    "    loop $retry\n"
    "    ;; the size lists from the request's size up: a bounded scan of the\n"
    "    ;; table, then a split if the block found is bigger than asked\n"
    "    call $__xtc_bins\n"
    "    local.set $end\n"
    "    local.get $total\n"
    "    i32.const 1024\n"
    "    i32.le_u\n"
    "    if\n"
    "      local.get $total\n"
    "      i32.const 1\n"
    "      i32.shr_u\n"
    "      local.set $bin\n"
    "    else\n"
    "      local.get $total\n"
    "      call $__xtc_cls\n"
    "      local.set $bin\n"
    "    end\n"
    "    block $bdone\n"
    "    loop $bscan\n"
    "    local.get $bin\n"
    "    i32.const 1220\n"
    "    i32.gt_u\n"
    "    br_if $bdone\n"
    "    local.get $end\n"
    "    local.get $bin\n"
    "    i32.add\n"
    "    local.tee $p\n"
    "    i32.load\n"
    "    local.tee $cur\n"
    "    if\n"
    "      ;; pop it off its list\n"
    "      local.get $p\n"
    "      local.get $cur\n"
    "      i32.load offset=4\n"
    "      i32.store\n"
    "      local.get $cur\n"
    "      i32.load\n"
    "      local.set $sz\n"
    "      local.get $sz\n"
    "      local.get $total\n"
    "      i32.sub\n"
    "      local.tee $rem\n"
    "      i32.const 64\n"
    "      i32.ge_u\n"
    "      if\n"
    "        ;; split: the remainder after the taken part goes on its own list\n"
    "        local.get $cur\n"
    "        local.get $total\n"
    "        i32.add\n"
    "        local.get $rem\n"
    "        call $__xtc_file\n"
    "      else\n"
    "        ;; take the whole block\n"
    "        local.get $sz\n"
    "        local.set $total\n"
    "      end\n"
    "      local.get $cur\n"
    "      local.set $p\n"
    "      ;; ZERO the reused payload (fresh memory arrives zeroed; reused must too)\n"
    "      local.get $p\n"
    "      i32.const 40\n"
    "      i32.add\n"
    "      i32.const 0\n"
    "      local.get $total\n"
    "      i32.const 40\n"
    "      i32.sub\n"
    "      memory.fill\n"
    "      local.get $p\n"
    "      local.get $total\n"
    "      local.get $c\n"
    "      local.get $s\n"
    "      local.get $d\n"
    "      call $__xtc_hdr\n"
    "      local.get $p\n"
    "      i32.const 40\n"
    "      i32.add\n"
    "      return\n"
    "    end\n"
    "    local.get $bin\n"
    "    i32.const 4\n"
    "    i32.add\n"
    "    local.set $bin\n"
    "    br $bscan\n"
    "    end\n"
    "    end\n"
    "    ;; no fit: bump, growing the memory as needed\n"
    "    global.get $__heap\n"
    "    local.set $p\n"
    "    local.get $p\n"
    "    local.get $total\n"
    "    i32.add\n"
    "    local.set $end\n"
    "    ;; the heap would grow: merge the free lists by address once, then look\n"
    "    ;; again (#1997, #2166)\n"
    "    memory.size\n"
    "    i32.const 16\n"
    "    i32.shl\n"
    "    local.get $end\n"
    "    i32.lt_u\n"
    "    local.get $swept\n"
    "    i32.eqz\n"
    "    i32.and\n"
    "    ;; and enough has been freed since the last sweep (an eighth of the\n"
    "    ;; heap): a program leaving many small gaps otherwise sorts them again\n"
    "    ;; for every megabyte it grows (#2196)\n"
    "    global.get $__freed\n"
    "    memory.size\n"
    "    i32.const 16\n"
    "    i32.shl\n"
    "    global.get $__heap_base\n"
    "    i32.sub\n"
    "    i32.const 3\n"
    "    i32.shr_u\n"
    "    i32.ge_u\n"
    "    i32.and\n"
    "    if\n"
    "      i32.const 1\n"
    "      local.set $swept\n"
    "      call $__xtc_sweep\n"
    "      br_if $retry\n"
    "    end\n"
    "    block $grown\n"
    "    loop $g\n"
    "    memory.size\n"
    "    i32.const 16\n"
    "    i32.shl\n"
    "    local.get $end\n"
    "    i32.ge_u\n"
    "    br_if $grown\n"
    "    i32.const 16\n"
    "    memory.grow\n"
    "    i32.const -1\n"
    "    i32.eq\n"
    "    if\n"
    "      unreachable\n"
    "    end\n"
    "    br $g\n"
    "    end\n"
    "    end\n"
    "    local.get $end\n"
    "    global.set $__heap\n"
    "    local.get $p\n"
    "    local.get $total\n"
    "    local.get $c\n"
    "    local.get $s\n"
    "    local.get $d\n"
    "    call $__xtc_hdr\n"
    "    end\n"
    "    local.get $p\n"
    "    i32.const 40\n"
    "    i32.add\n"
    "  )\n"
    "  (func $__xtc_sweep (result i32)\n"
    "    (local $t i32) (local $i i32) (local $cur i32) (local $nx i32) (local $head i32)\n"
    "    (local $moved i32) (local $list i32) (local $tail i32) (local $p i32) (local $q i32)\n"
    "    (local $e i32) (local $in i32) (local $ps i32) (local $qs i32) (local $merges i32)\n"
    "    ;; every size's list onto one list, before the heap grows: sorted by\n"
    "    ;; address, neighbours merged, and each merged run put back on the list\n"
    "    ;; for its size, so space freed in small blocks still serves a large\n"
    "    ;; request while a small request never walks past the small blocks\n"
    "    ;; (#1997, #2166)\n"
    "    global.get $__bins\n"
    "    local.tee $t\n"
    "    i32.eqz\n"
    "    if\n"
    "      i32.const 0\n"
    "      global.set $__freed\n"
    "      i32.const 0\n"
    "      return\n"
    "    end\n"
    "    i32.const 0\n"
    "    global.set $__freed\n"
    "    i32.const 0\n"
    "    local.set $head\n"
    "    i32.const 0\n"
    "    local.set $i\n"
    "    block $bdone\n"
    "    loop $bins\n"
    "    local.get $i\n"
    "    i32.const 306\n"
    "    i32.ge_u\n"
    "    br_if $bdone\n"
    "    local.get $t\n"
    "    local.get $i\n"
    "    i32.const 2\n"
    "    i32.shl\n"
    "    i32.add\n"
    "    local.tee $e\n"
    "    i32.load\n"
    "    local.set $cur\n"
    "    local.get $e\n"
    "    i32.const 0\n"
    "    i32.store\n"
    "    block $ldone\n"
    "    loop $lwalk\n"
    "    local.get $cur\n"
    "    i32.eqz\n"
    "    br_if $ldone\n"
    "    local.get $cur\n"
    "    i32.load offset=4\n"
    "    local.set $nx\n"
    "    local.get $cur\n"
    "    local.get $head\n"
    "    i32.store offset=4\n"
    "    local.get $cur\n"
    "    local.set $head\n"
    "    i32.const 1\n"
    "    local.set $moved\n"
    "    local.get $nx\n"
    "    local.set $cur\n"
    "    br $lwalk\n"
    "    end\n"
    "    end\n"
    "    local.get $i\n"
    "    i32.const 1\n"
    "    i32.add\n"
    "    local.set $i\n"
    "    br $bins\n"
    "    end\n"
    "    end\n"
    "    local.get $moved\n"
    "    i32.eqz\n"
    "    if\n"
    "      i32.const 0\n"
    "      return\n"
    "    end\n"
    "    ;; a merge sort of the list by address, runs doubling each pass\n"
    "    local.get $head\n"
    "    local.set $list\n"
    "    i32.const 1\n"
    "    local.set $in\n"
    "    block $sorted\n"
    "    loop $pass\n"
    "    local.get $list\n"
    "    local.set $p\n"
    "    i32.const 0\n"
    "    local.set $list\n"
    "    i32.const 0\n"
    "    local.set $tail\n"
    "    i32.const 0\n"
    "    local.set $merges\n"
    "    block $pdone\n"
    "    loop $runs\n"
    "    local.get $p\n"
    "    i32.eqz\n"
    "    br_if $pdone\n"
    "    local.get $merges\n"
    "    i32.const 1\n"
    "    i32.add\n"
    "    local.set $merges\n"
    "    local.get $p\n"
    "    local.set $q\n"
    "    i32.const 0\n"
    "    local.set $ps\n"
    "    block $qset\n"
    "    loop $step\n"
    "    local.get $ps\n"
    "    i32.const 1\n"
    "    i32.add\n"
    "    local.set $ps\n"
    "    local.get $q\n"
    "    i32.load offset=4\n"
    "    local.tee $q\n"
    "    i32.eqz\n"
    "    br_if $qset\n"
    "    local.get $ps\n"
    "    local.get $in\n"
    "    i32.lt_u\n"
    "    br_if $step\n"
    "    end\n"
    "    end\n"
    "    local.get $in\n"
    "    local.set $qs\n"
    "    block $mdone\n"
    "    loop $merge\n"
    "    local.get $ps\n"
    "    i32.eqz\n"
    "    if\n"
    "      local.get $qs\n"
    "      i32.eqz\n"
    "      local.get $q\n"
    "      i32.eqz\n"
    "      i32.or\n"
    "      br_if $mdone\n"
    "      local.get $q\n"
    "      local.set $e\n"
    "      local.get $q\n"
    "      i32.load offset=4\n"
    "      local.set $q\n"
    "      local.get $qs\n"
    "      i32.const 1\n"
    "      i32.sub\n"
    "      local.set $qs\n"
    "    else\n"
    "      local.get $qs\n"
    "      i32.eqz\n"
    "      local.get $q\n"
    "      i32.eqz\n"
    "      i32.or\n"
    "      local.get $p\n"
    "      local.get $q\n"
    "      i32.le_u\n"
    "      i32.or\n"
    "      if\n"
    "        local.get $p\n"
    "        local.set $e\n"
    "        local.get $p\n"
    "        i32.load offset=4\n"
    "        local.set $p\n"
    "        local.get $ps\n"
    "        i32.const 1\n"
    "        i32.sub\n"
    "        local.set $ps\n"
    "      else\n"
    "        local.get $q\n"
    "        local.set $e\n"
    "        local.get $q\n"
    "        i32.load offset=4\n"
    "        local.set $q\n"
    "        local.get $qs\n"
    "        i32.const 1\n"
    "        i32.sub\n"
    "        local.set $qs\n"
    "      end\n"
    "    end\n"
    "    local.get $tail\n"
    "    if\n"
    "      local.get $tail\n"
    "      local.get $e\n"
    "      i32.store offset=4\n"
    "    else\n"
    "      local.get $e\n"
    "      local.set $list\n"
    "    end\n"
    "    local.get $e\n"
    "    local.set $tail\n"
    "    br $merge\n"
    "    end\n"
    "    end\n"
    "    local.get $q\n"
    "    local.set $p\n"
    "    br $runs\n"
    "    end\n"
    "    end\n"
    "    local.get $tail\n"
    "    i32.const 0\n"
    "    i32.store offset=4\n"
    "    local.get $merges\n"
    "    i32.const 1\n"
    "    i32.le_u\n"
    "    br_if $sorted\n"
    "    local.get $in\n"
    "    i32.const 1\n"
    "    i32.shl\n"
    "    local.set $in\n"
    "    br $pass\n"
    "    end\n"
    "    end\n"
    "    ;; neighbours merged: a block that ends where the next begins absorbs it\n"
    "    local.get $list\n"
    "    local.set $cur\n"
    "    block $cdone\n"
    "    loop $join\n"
    "    local.get $cur\n"
    "    i32.load offset=4\n"
    "    local.tee $nx\n"
    "    i32.eqz\n"
    "    br_if $cdone\n"
    "    local.get $cur\n"
    "    local.get $cur\n"
    "    i32.load\n"
    "    i32.add\n"
    "    local.get $nx\n"
    "    i32.eq\n"
    "    if\n"
    "      local.get $cur\n"
    "      local.get $cur\n"
    "      i32.load\n"
    "      local.get $nx\n"
    "      i32.load\n"
    "      i32.add\n"
    "      i32.store\n"
    "      local.get $cur\n"
    "      local.get $nx\n"
    "      i32.load offset=4\n"
    "      i32.store offset=4\n"
    "    else\n"
    "      local.get $nx\n"
    "      local.set $cur\n"
    "    end\n"
    "    br $join\n"
    "    end\n"
    "    end\n"
    "    ;; each run back on the list for its size\n"
    "    local.get $list\n"
    "    local.set $cur\n"
    "    block $rdone\n"
    "    loop $refile\n"
    "    local.get $cur\n"
    "    i32.eqz\n"
    "    br_if $rdone\n"
    "    local.get $cur\n"
    "    i32.load offset=4\n"
    "    local.set $nx\n"
    "    local.get $cur\n"
    "    i32.load\n"
    "    local.set $e\n"
    "    local.get $cur\n"
    "    local.get $e\n"
    "    call $__xtc_file\n"
    "    local.get $nx\n"
    "    local.set $cur\n"
    "    br $refile\n"
    "    end\n"
    "    end\n"
    "    i32.const 1\n"
    "  )\n"
    "  (func $__xtc_bins (result i32)\n"
    "    (local $p i32) (local $end i32)\n"
    "    global.get $__bins\n"
    "    local.tee $p\n"
    "    if\n"
    "      local.get $p\n"
    "      return\n"
    "    end\n"
    "    ;; the heads of every size's list, from the bump frontier, where memory\n"
    "    ;; is still zero: 129 exact small sizes (up to 1024 bytes) and 176 large\n"
    "    ;; classes of 8 per power of two (306 words)\n"
    "    global.get $__heap\n"
    "    local.set $p\n"
    "    local.get $p\n"
    "    i32.const 1232\n"
    "    i32.add\n"
    "    local.set $end\n"
    "    block $grown\n"
    "    loop $g\n"
    "    memory.size\n"
    "    i32.const 16\n"
    "    i32.shl\n"
    "    local.get $end\n"
    "    i32.ge_u\n"
    "    br_if $grown\n"
    "    i32.const 16\n"
    "    memory.grow\n"
    "    i32.const -1\n"
    "    i32.eq\n"
    "    if\n"
    "      unreachable\n"
    "    end\n"
    "    br $g\n"
    "    end\n"
    "    end\n"
    "    local.get $end\n"
    "    global.set $__heap\n"
    "    local.get $p\n"
    "    global.set $__bins\n"
    "    local.get $p\n"
    "  )\n"
    "  (func $__xtc_hdr (param $p i32) (param $total i32) (param $c i32)"
    " (param $s i32) (param $d i32)\n"
    "    local.get $p\n    i32.const 1481920322\n    i32.store\n"     // "BOTX"
    "    local.get $p\n    i32.const 4\n    i32.add\n    local.get $s\n    i32.store\n"
    "    local.get $p\n    i32.const 12\n    i32.add\n    local.get $c\n    i32.store\n"
    "    local.get $p\n    i32.const 20\n    i32.add\n    local.get $d\n    i32.store\n"
    "    local.get $p\n    i32.const 28\n    i32.add\n    i32.const 0\n    i32.store\n"
    "    local.get $p\n    i32.const 32\n    i32.add\n    local.get $total\n    i32.store\n"
    "    local.get $p\n    i32.const 36\n    i32.add\n    i32.const 1\n    i32.store\n%s  )\n"
    "  (func $_xtc_free (export \"_xtc_free\") (param $blk i32)\n"
    "    (local $sz i32)\n"
    "%s\n"
    "    local.get $blk\n"
    "    i32.const 32\n"
    "    i32.add\n"
    "    i32.load\n"
    "    local.set $sz\n"
    "    ;; poison the magic so a dangling .length / release reads garbage loudly\n"
    "    local.get $blk\n"
    "    i32.const 0\n"
    "    i32.store\n"
    "    global.get $__freed\n"
    "    local.get $sz\n"
    "    i32.add\n"
    "    global.set $__freed\n"
    "    local.get $blk\n"
    "    local.get $sz\n"
    "    call $__xtc_file\n"
    "  )\n"
    , @" (export \"_xtc_alloc\")", sNeedsSimd ? kSimdRegHook : "", sNeedsSimd ? kSimdUnregHook : ""];
    if (sNeedsSimd)
        [out appendFormat:@(kSimdRuntime), X(@"_xtc_simd_span").UTF8String];

    if (sNeedsHeapInfo) {
        // Heap introspection over the allocator's real state. Byte
        // accounting matches the reference Heap API: free/total counts
        // include per-block headers. total = everything above the heap
        // base (grows with memory.grow); free = the untouched bump tail
        // plus every block on the size lists; largest = the biggest single
        // one of those, capped to u16 range by the caller's API.
        [out appendFormat:@""
        "  (func $_xtc_heap_total_bytes%@ (result i32)\n"
        "    memory.size\n    i32.const 16\n    i32.shl\n"
        "    global.get $__heap_base\n    i32.sub\n  )\n"
    "  (func $_xtc_heap_free_bytes%@ (result i32)\n"
    "    (local $cur i32) (local $sum i32) (local $i i32) (local $t i32)\n"
    "    memory.size\n"
    "    i32.const 16\n"
    "    i32.shl\n"
    "    global.get $__heap\n"
    "    i32.sub\n"
    "    local.set $sum\n"
    "%@\n"
    "    ;; and every block on the size lists\n"
    "    global.get $__bins\n"
    "    local.tee $t\n"
    "    if\n"
    "      i32.const 0\n"
    "      local.set $i\n"
    "      block $bdone\n"
    "      loop $bins\n"
    "      local.get $i\n"
    "      i32.const 306\n"
    "      i32.ge_u\n"
    "      br_if $bdone\n"
    "      local.get $t\n"
    "      local.get $i\n"
    "      i32.const 2\n"
    "      i32.shl\n"
    "      i32.add\n"
    "      i32.load\n"
    "      local.set $cur\n"
    "      block $ldone\n"
    "      loop $lwalk\n"
    "      local.get $cur\n"
    "      i32.eqz\n"
    "      br_if $ldone\n"
    "      local.get $cur\n"
    "      i32.load\n"
    "      local.get $sum\n"
    "      i32.add\n"
    "      local.set $sum\n"
    "      local.get $cur\n"
    "      i32.load offset=4\n"
    "      local.set $cur\n"
    "      br $lwalk\n"
    "      end\n"
    "      end\n"
    "      local.get $i\n"
    "      i32.const 1\n"
    "      i32.add\n"
    "      local.set $i\n"
    "      br $bins\n"
    "      end\n"
    "      end\n"
    "    end\n"
    "    local.get $sum\n"
    "  )\n"
    "  (func $_xtc_heap_largest%@ (result i32)\n"
    "    (local $cur i32) (local $max i32) (local $i i32) (local $t i32)\n"
    "    memory.size\n"
    "    i32.const 16\n"
    "    i32.shl\n"
    "    global.get $__heap\n"
    "    i32.sub\n"
    "    local.set $max\n"
    "%@\n"
    "    ;; and the biggest block on the size lists\n"
    "    global.get $__bins\n"
    "    local.tee $t\n"
    "    if\n"
    "      i32.const 0\n"
    "      local.set $i\n"
    "      block $bdone\n"
    "      loop $bins\n"
    "      local.get $i\n"
    "      i32.const 306\n"
    "      i32.ge_u\n"
    "      br_if $bdone\n"
    "      local.get $t\n"
    "      local.get $i\n"
    "      i32.const 2\n"
    "      i32.shl\n"
    "      i32.add\n"
    "      i32.load\n"
    "      local.set $cur\n"
    "      block $ldone\n"
    "      loop $lwalk\n"
    "      local.get $cur\n"
    "      i32.eqz\n"
    "      br_if $ldone\n"
    "      local.get $cur\n"
    "      i32.load\n"
    "      local.get $max\n"
    "      i32.gt_u\n"
    "      if\n"
    "        local.get $cur\n"
    "        i32.load\n"
    "        local.set $max\n"
    "      end\n"
    "      local.get $cur\n"
    "      i32.load offset=4\n"
    "      local.set $cur\n"
    "      br $lwalk\n"
    "      end\n"
    "      end\n"
    "      local.get $i\n"
    "      i32.const 1\n"
    "      i32.add\n"
    "      local.set $i\n"
    "      br $bins\n"
    "      end\n"
    "      end\n"
    "    end\n"
    "    local.get $max\n"
    "  )\n",
        X(@"_xtc_heap_total_bytes"),
        // An arena holding no array could be given back (#636): free. As the port.
        X(@"_xtc_heap_free_bytes"), sNeedsCa ? @"    local.get $sum\n    i32.const 0\n    call $_xtc_ca_idle_bytes\n    i32.add\n    local.set $sum\n" : @"",
        X(@"_xtc_heap_largest"), sNeedsCa ? @"    i32.const 1\n    call $_xtc_ca_idle_bytes\n    local.tee $cur\n    local.get $max\n    i32.gt_u\n    if\n      local.get $cur\n      local.set $max\n    end\n" : @""];
    }

    // Forward headers (#636): an instance held inside another, or an element
    // of an array of instances, has an 8-byte header: the distance back to its
    // owner in bytes (i32 at -8) and 0xC000C000 where a count is (-4); any
    // count from 0xC0000000 up is a forward. The owner may forward again: a chain.
    // Retain and release through one retain and release the outermost owner.
    // As the port.
    if (sNeedsFwd) {
        [out appendFormat:
        @"  (func $_xtc_fwd_owner (param $p i32) (result i32)\n"
        "    block $done\n    loop $walk\n"
        "    local.get $p\n    i32.const 4\n    i32.sub\n    i32.load\n"
        "    i32.const 30\n    i32.shr_u\n    i32.const 3\n    i32.ne\n    br_if $done\n"
        "    local.get $p\n    local.get $p\n    i32.const 8\n    i32.sub\n    i32.load\n    i32.sub\n"
        "    local.set $p\n    br $walk\n    end\n    end\n"
        "    local.get $p\n  )\n"
        "  (func $_xtc_fwd_init%@ (param $p i32) (param $o i32)\n"
        "    local.get $p\n    i32.const 8\n    i32.sub\n"
        "    local.get $p\n    local.get $o\n    i32.sub\n    i32.store\n"
        "    local.get $p\n    i32.const 4\n    i32.sub\n"
        "    i32.const -1073692672\n    i32.store\n  )\n"
        "  (func $_xtc_fwd_init_n%@ (param $f i32) (param $n i64) (param $s i64) (param $o i32)\n"
        "    block $done\n    loop $each\n"
        "    local.get $n\n    i64.eqz\n    br_if $done\n"
        "    local.get $f\n    local.get $o\n    call $_xtc_fwd_init\n"
        "    local.get $f\n    local.get $s\n    i32.wrap_i64\n    i32.add\n    local.set $f\n"
        "    local.get $n\n    i64.const 1\n    i64.sub\n    local.set $n\n"
        "    br $each\n    end\n    end\n  )\n"
        "  (func $_xtc_retain_fwd%@ (param $p i32)\n"
        "    local.get $p\n    call $_xtc_fwd_owner\n    call $__xtc_retain\n  )\n"
        "  (func $_xtc_release_fwd%@ (param $p i32)\n"
        "    local.get $p\n    call $_xtc_fwd_owner\n    call $__xtc_release\n  )\n",
        X(@"_xtc_fwd_init"), X(@"_xtc_fwd_init_n"), X(@"_xtc_retain_fwd"), X(@"_xtc_release_fwd")];
    }

    // The count is 32-bit at payload-4, the hosts' 40-byte header (rt.c). It
    // was 16-bit at payload-2 and SATURATED at 65535 (bug 261): an object
    // referenced that often leaked for good, and the 38-byte header put every
    // payload at 2 mod 4, so JS views of module memory read the wrong words
    // (bug 598). 32 bits needs no ceiling, as on the hosts. Aligned at
    // payload-4, it is also what wasm atomics need when wasm32 gets threads.
    [out appendFormat:@""
    "  (func $__xtc_retain%@ (param $p i32)\n"
    "    (local $rc i32)\n"
    "%@"
    "    local.get $p\n    global.get $__heap_base\n    i32.lt_u\n"
    "    if\n      return\n    end\n"                                  // null / data / stack
    "%@%@"                                                              // an element: its array; an inner instance: its owner (#636)
    "    local.get $p\n    i32.const 4\n    i32.sub\n    i32.load\n"
    "    local.tee $rc\n    i32.eqz\n"
    "    if\n      return\n    end\n"                                  // 0 = dying (bug 038)
    "    local.get $p\n    i32.const 4\n    i32.sub\n"
    "    local.get $rc\n    i32.const 1\n    i32.add\n    i32.store\n  )\n",
    X(@"__xtc_retain"), [self caLocal], [self caWalk:@"p"], [self fwdWalk]];

    [out appendFormat:@""
    "  (func $__xtc_release%@ (param $p i32)\n"
    "    (local $rc i32)\n"
    "%@"
    "    local.get $p\n    global.get $__heap_base\n    i32.lt_u\n"
    "    if\n      return\n    end\n"
    "%@%@"
    "    local.get $p\n    i32.const 4\n    i32.sub\n    i32.load\n"
    "    local.tee $rc\n    i32.eqz\n"
    "    if\n      return\n    end\n"
    "    local.get $p\n    i32.const 4\n    i32.sub\n"
    "    local.get $rc\n    i32.const 1\n    i32.sub\n    i32.store\n"
    "    local.get $rc\n    i32.const 1\n    i32.eq\n"
    "    if\n"
    "      local.get $p\n      call $_xtc_dealloc\n"
    "    end\n  )\n", X(@"__xtc_release"), [self caLocal], [self caWalk:@"p"], [self fwdWalk]];

    // Weak references — the intrusive chain (weak-refs-intrusive.md): the
    // head lives in the header (base+28 = payload−12), a slot's two hidden
    // link words sit immediately before its payload (pprev at slot−8, next
    // at slot−4), and pprev points at the FIELD that points at this slot —
    // the head field or the previous slot's next word — so unlink is O(1)
    // with no head special case. The magic guard makes "is this an object"
    // value-based: a widened `^`'s recv word is a function TABLE INDEX,
    // which fails the heap-range test long before the magic read.
    [out appendFormat:@""
    "  (func $_xtc_weak_unregister%@ (param $s i32)\n"
    "    (local $pp i32) (local $nx i32)\n"
    "    local.get $s\n    i32.const 8\n    i32.sub\n    i32.load\n    local.tee $pp\n"
    "    i32.eqz\n    if\n      return\n    end\n"
    "    local.get $s\n    i32.const 4\n    i32.sub\n    i32.load\n    local.set $nx\n"
    "    local.get $pp\n    local.get $nx\n    i32.store\n"
    "    local.get $nx\n"
    "    if\n"
    "      local.get $nx\n      i32.const 8\n      i32.sub\n      local.get $pp\n      i32.store\n"
    "    end\n"
    "    local.get $s\n    i32.const 8\n    i32.sub\n    i32.const 0\n    i32.store\n"
    "    local.get $s\n    i32.const 4\n    i32.sub\n    i32.const 0\n    i32.store\n  )\n",
    X(@"_xtc_weak_unregister")];
    [out appendFormat:@""
    "  (func $_xtc_weak_register%@ (param $s i32) (param $o i32)\n"
    "    (local $nx i32)\n"
    "%@"
    "    local.get $s\n    call $_xtc_weak_unregister\n"
    "    local.get $o\n    i32.eqz\n    if\n      return\n    end\n"
    "%@%@"
    "    local.get $o\n    global.get $__heap_base\n    i32.lt_u\n    if\n      return\n    end\n"
    "    local.get $o\n    i32.const 40\n    i32.sub\n    i32.load\n"
    "    i32.const 1481920322\n    i32.ne\n    if\n      return\n    end\n"
    "    local.get $o\n    i32.const 12\n    i32.sub\n    i32.load\n    local.set $nx\n"
    "    local.get $s\n    i32.const 8\n    i32.sub\n"
    "    local.get $o\n    i32.const 12\n    i32.sub\n    i32.store\n"
    "    local.get $s\n    i32.const 4\n    i32.sub\n    local.get $nx\n    i32.store\n"
    "    local.get $nx\n"
    "    if\n"
    "      local.get $nx\n      i32.const 8\n      i32.sub\n"
    "      local.get $s\n      i32.const 4\n      i32.sub\n      i32.store\n"
    "    end\n"
    "    local.get $o\n    i32.const 12\n    i32.sub\n    local.get $s\n    i32.store\n  )\n",
    X(@"_xtc_weak_register"), [self caLocal],
    // An element (#636) registers on its array's list, and an inner instance
    // on its owner's.
    [self caWalk:@"o"],
    sNeedsFwd ? @"    local.get $o\n    call $_xtc_fwd_owner\n    local.set $o\n" : @""];
    [out appendString:@""
    "  (func $_xtc_weak_load (param $s i32) (result i32)\n"
    "    local.get $s\n    i32.load\n  )\n"
    "  (func $_xtc_weak_zero_for (param $o i32)\n"
    "    (local $s i32) (local $nx i32)\n"
    "    local.get $o\n    i32.const 12\n    i32.sub\n    i32.load\n    local.set $s\n"
    "    block $done\n    loop $w\n"
    "    local.get $s\n    i32.eqz\n    br_if $done\n"
    "    local.get $s\n    i32.const 4\n    i32.sub\n    i32.load\n    local.set $nx\n"
    "    local.get $s\n    i32.const 0\n    i32.store\n"
    "    local.get $s\n    i32.const 8\n    i32.sub\n    i32.const 0\n    i32.store\n"
    "    local.get $s\n    i32.const 4\n    i32.sub\n    i32.const 0\n    i32.store\n"
    "    local.get $nx\n    local.set $s\n"
    "    br $w\n    end\n    end\n"
    "    local.get $o\n    i32.const 12\n    i32.sub\n    i32.const 0\n    i32.store\n  )\n"];

    // delete obj[] runs the descriptor across EVERY element (the header's
    // count/stride — docs: array-delete-iteration). The refcount is bumped
    // to a sentinel first so a balanced retain/release inside a dealloc body
    // cannot re-dispatch dealloc on the object being freed. Weak slots are
    // zeroed FIRST, so weak back-pointers read nil rather than dangling.
    [out appendFormat:@""
    "  (func $_xtc_dealloc%@ (param $o i32)\n"
    "    (local $base i32) (local $stride i32) (local $count i32) (local $d i32)\n"
    "    (local $q i32) (local $i i32)\n"
    "    local.get $o\n    call $_xtc_weak_zero_for\n"
    "    local.get $o\n    i32.const 40\n    i32.sub\n    local.set $base\n"
    "    local.get $base\n    i32.const 4\n    i32.add\n    i32.load\n    local.set $stride\n"
    "    local.get $base\n    i32.const 12\n    i32.add\n    i32.load\n    local.set $count\n"
    "    local.get $base\n    i32.const 20\n    i32.add\n    i32.load\n    local.set $d\n"
    "    local.get $d\n"
    "    if\n"
    "      local.get $o\n      i32.const 4\n      i32.sub\n"
    "      i32.const -2147483648\n      i32.store\n"
    "      local.get $o\n      local.set $q\n"
    "      i32.const 0\n      local.set $i\n"
    "      block $done\n      loop $each\n"
    "      local.get $i\n      local.get $count\n      i32.ge_u\n      br_if $done\n"
    "      local.get $q\n      local.get $d\n      call_indirect (type $%@)\n"
    "      local.get $q\n      local.get $stride\n      i32.add\n      local.set $q\n"
    "      local.get $i\n      i32.const 1\n      i32.add\n      local.set $i\n"
    "      br $each\n      end\n      end\n"
    "    end\n", X(@"_xtc_dealloc"), deallocTy];
    // An arena block goes back to the arena (#636). As the port.
    if (sNeedsCa)
        [out appendString:@"    local.get $base\n    call $_xtc_classarray_free\n    if\n      return\n    end\n"];
    [out appendString:@"    local.get $base\n    call $_xtc_free\n  )\n"];

    // Primitive-array allocators — _xtc_new_<T>(n) → _xtc_alloc(n, width, 0) —
    // and the per-CLASS allocators: _xtc_new_<C>(count, stride) →
    // _xtc_alloc(count, stride, <table index of C$dealloc, or 0>) — the wasm
    // twin of arm64ClassAllocStubs (the stub exists so the DESCRIPTOR is
    // placed; the first two arguments pass through untouched).
    NSDictionary<NSString *, NSNumber *> *widths = @{
        @"u8": @1, @"i8": @1, @"bool": @1, @"u16": @2, @"i16": @2,
        @"u32": @4, @"i32": @4, @"float": @4, @"pointer": @4, @"string": @4,
        @"u64": @8, @"i64": @8, @"double": @8 };
    // `.length` — a REAL header read (#1083): the element count at base+12,
    // i.e. payload−28; 0 for anything that is not a heap block.
    if ([sNewSuffixes containsObject:@"__count__"]) {
        [out appendFormat:@""
        "  (func $_xtc_count%@ (param $p i32) (result i32)\n"
        "    local.get $p\n    global.get $__heap_base\n    i32.lt_u\n"
        "    if\n      i32.const 0\n      return\n    end\n"
        "    local.get $p\n    i32.const 28\n    i32.sub\n    i32.load\n  )\n",
        X(@"_xtc_count")];
    }
    // A heap array's element-dealloc slot (#1605), at payload-20: read and
    // set for a library, which does not read the header itself. As the port.
    if ([sNewSuffixes containsObject:@"__dslot__"]) {
        [out appendFormat:@""
        "  (func $_xtc_dealloc_get%@ (param $p i32) (result i32)\n"
        "    local.get $p\n    i32.const 20\n    i32.sub\n    i32.load\n  )\n"
        "  (func $_xtc_dealloc_set%@ (param $p i32) (param $f i32)\n"
        "    local.get $p\n    i32.const 20\n    i32.sub\n    local.get $f\n    i32.store\n  )\n"
        // …and the block's usable size (#1957): its count (payload-28) times
        // its element size (payload-36), so a realloc never reads the header.
        "  (func $_xtc_alloc_usable%@ (param $p i32) (result i32)\n"
        "    local.get $p\n    i32.const 28\n    i32.sub\n    i32.load\n"
        "    local.get $p\n    i32.const 36\n    i32.sub\n    i32.load\n    i32.mul\n  )\n",
        X(@"_xtc_dealloc_get"), X(@"_xtc_dealloc_set"), X(@"_xtc_alloc_usable")];
    }
    for (NSString *suffix in
         [sNewSuffixes.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        if ([suffix isEqualToString:@"__count__"] || [suffix isEqualToString:@"__dslot__"]) continue;
        NSNumber *w = widths[suffix];
        if (w) {
            [out appendFormat:@""
            "  (func $_xtc_new_%@ (param $n i32) (result i32)\n"
            "    local.get $n\n    i32.const %u\n    i32.const 0\n    call $_xtc_alloc\n  )\n",
            suffix, w.unsignedIntValue];
        } else {
            NSNumber *de = sFnTableIndex[[suffix stringByAppendingString:@"$dealloc"]];
            if (!de && sLinkLibs) {
                // `new C[N]` of an IMPORTED class: the dealloc descriptor is
                // the library method's slot in the app's table (its funcref
                // is the import — see ensureImportedFnSlot).
                XTIRSymbol *ext = [sMod symbolForName:
                    [suffix stringByAppendingString:@"$dealloc"]];
                if (ext && ext.kind == XTIRSymbolKindFunction && ext.function)
                    de = @([self ensureImportedFnSlot:ext]);
            }
            [out appendFormat:@""
            "  (func $_xtc_new_%@ (param $c i32) (param $s i32) (result i32)\n"
            "    local.get $c\n    local.get $s\n    i32.const %u\n    call $_xtc_alloc\n  )\n",
            suffix, de ? de.unsignedIntValue : 0];
        }
    }
}

#pragma mark - Library emission (emit-lib / link-libs)

// --emit-lib: ONLY the per-type allocator stubs are defined locally — they
// bake this module's element widths and (rebased) dealloc table indices; the
// allocator itself is the app's, reached through the imported _xtc_alloc.
// With the receiver on the stack, push the protocol id and the method index
// from a ProtoDispatch/ProtoLoad and look the table index up.
+ (void)emitItabLookup:(NSArray<XTIROperand *> *)ops out:(NSMutableString *)out {
    [out appendFormat:@"    i32.const %d\n", (int32_t)ops[1].intValue];
    [out appendFormat:@"    i32.const %d\n", (int32_t)ops[2].intValue];
    [out appendString:@"    call $__xtc_itab\n"];
}

// The itable walk, one private copy per module that dispatches through a
// protocol. Vtable word 1 is the itable: (protoId, &table) pairs ending in a
// zero id, each table the protocol's methods in declaration order. Both follow
// from the protocol alone, so a library and its client agree on them without
// agreeing on vtable slot numbers (bug 266).
+ (void)emitItabHelperInto:(NSMutableString *)out {
    [out appendString:
        @"  (func $__xtc_itab (param $o i32) (param $pid i32) (param $idx i32) (result i32)\n"
        @"    (local $t i32)\n"
        @"    local.get $o\n    i32.eqz\n"
        @"    if\n      i32.const 0\n      return\n    end\n"
        @"    local.get $o\n    i32.load\n    i32.load offset=4\n    local.tee $t\n    i32.eqz\n"
        @"    if\n      i32.const 0\n      return\n    end\n"
        @"    block $miss\n    loop $walk\n"
        @"    local.get $t\n    i32.load\n    local.get $pid\n    i32.eq\n"
        @"    if\n"
        @"      local.get $t\n      i32.load offset=4\n"
        @"      local.get $idx\n      i32.const 2\n      i32.shl\n      i32.add\n"
        @"      i32.load\n      return\n"
        @"    end\n"
        @"    local.get $t\n    i32.load\n    i32.eqz\n    br_if $miss\n"
        @"    local.get $t\n    i32.const 8\n    i32.add\n    local.set $t\n"
        @"    br $walk\n    end\n    end\n"
        @"    i32.const 0\n  )\n"];
}

+ (void)emitLibStubsInto:(NSMutableString *)out {
    NSDictionary<NSString *, NSNumber *> *widths = @{
        @"u8": @1, @"i8": @1, @"bool": @1, @"u16": @2, @"i16": @2,
        @"u32": @4, @"i32": @4, @"float": @4, @"pointer": @4, @"string": @4,
        @"u64": @8, @"i64": @8, @"double": @8 };
    for (NSString *suffix in
         [sNewSuffixes.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        if ([suffix isEqualToString:@"__count__"] || [suffix isEqualToString:@"__dslot__"]) continue;
        NSNumber *w = widths[suffix];
        if (w) {
            [out appendFormat:@""
            "  (func $_xtc_new_%@ (export \"_xtc_new_%@\") (param $n i32) (result i32)\n"
            "    local.get $n\n    i32.const %u\n    i32.const 0\n    call $_xtc_alloc\n  )\n",
            suffix, suffix, w.unsignedIntValue];
        } else {
            // The dealloc descriptor is a TABLE INDEX — in a library that is
            // __table_base + k, a runtime value, which is exactly why the
            // stub (not the caller) computes it.
            NSNumber *de = sFnTableIndex[[suffix stringByAppendingString:@"$dealloc"]];
            [out appendFormat:@""
            "  (func $_xtc_new_%@ (export \"_xtc_new_%@\") (param $c i32) (param $s i32) (result i32)\n"
            "    local.get $c\n    local.get $s\n", suffix, suffix];
            if (de)
                [out appendFormat:@""
                "    global.get $__table_base\n    i32.const %u\n    i32.add\n",
                de.unsignedIntValue];
            else
                [out appendString:@"    i32.const 0\n"];
            [out appendString:@"    call $_xtc_alloc\n  )\n"];
        }
    }
}

// --emit-lib: the module tail — one __addr_<sym> getter per data symbol
// (a library's addresses are not constants, so clients call for them), and
// __wasm_apply_relocs: the loader calls it once after instantiation; it
// patches every vtable word that holds a table index or a data address
// (data segments cannot compute base+k — decision 2's one exception), then
// runs the module inits (a library has no main wrapper to run them from).
+ (void)emitLibTailInto:(NSMutableString *)out module:(XTIRModule *)mod {
    for (NSArray *g in sAddrGetters) {
        [out appendFormat:@""
        "  (func $__addr_%@ (export \"__addr_%@\") (result i32)\n"
        "    global.get $__memory_base\n    i32.const %u\n    i32.add\n  )\n",
        g[0], g[0], [g[1] unsignedIntValue]];
    }
    [out appendString:@"  (func $__wasm_apply_relocs (export \"__wasm_apply_relocs\")\n"];
    for (NSArray *r in sLibRelocs) {
        if ([r[1] isEqualToString:@"ext"]) {
            // Another library's data address, from its __addr_ getter.
            [out appendFormat:@""
            "    global.get $__memory_base\n    i32.const %u\n    i32.add\n"
            "    call $__addr_%@\n    i32.store\n",
            [r[0] unsignedIntValue], r[2]];
            continue;
        }
        BOOL isFn = [r[1] isEqualToString:@"fn"];
        [out appendFormat:@""
        "    global.get $__memory_base\n    i32.const %u\n    i32.add\n"
        "    global.get $%@\n    i32.const %u\n    i32.add\n"
        "    i32.store\n",
        [r[0] unsignedIntValue],
        isFn ? @"__table_base" : @"__memory_base",
        [r[2] unsignedIntValue]];
    }
    // The shared state's words, bound before the inits use it (#1696).
    if (sShTab)
        [out appendFormat:@"    global.get $__memory_base\n    i32.const %u\n    i32.add\n"
                          @"    call $__xcc_std_bind\n", sShTab];
    for (NSString *initName in mod.moduleInitFunctionNames)
        [out appendFormat:@"    call $%@\n", initName];
    [out appendString:@"  )\n"];
}

// link-libs: patch the app's own vtable words that hold LIBRARY data
// addresses (subclass-of-imported-class parent links and the like). Runs
// from the exported main wrapper, before the module inits — the getters are
// wired by then.
+ (void)emitAppFixupInto:(NSMutableString *)out {
    [out appendString:@"  (func $__xtc_fixup_imports\n"];
    for (NSArray *f in sAppFixups) {
        [out appendFormat:@""
        "    i32.const %u\n    call $__addr_%@\n    i32.store\n",
        [f[0] unsignedIntValue], f[1]];
    }
    [out appendString:@"  )\n"];
}

#pragma mark - Phi edges and terminators

// Parallel phi copies for the edge from `pred` to `succ`: push every source,
// then local.set every phi destination in REVERSE. The operand-stack snapshot
// is the parallel read — no dependency ordering, no lost-copy hazard (#683).
// (Aggregate phis hold slot ADDRESSES in their locals, so the same move works;
// the pointed-at bytes are immutable per SSA.)
+ (void)emitPhiCopiesFrom:(XTIRBlock *)pred to:(XTIRBlock *)succ
                       fn:(XTIRFunction *)fn out:(NSMutableString *)out {
    NSMutableArray<XTIRValue *> *dsts = [NSMutableArray array];
    for (XTIRInsn *phi in succ.phiNodes) {
        if (!phi.result || isMemOrVoid(phi.result.type)) continue;
        // Operands are (block, use) pairs.
        for (NSUInteger i = 0; i + 1 < phi.operands.count; i += 2) {
            if (phi.operands[i].kind != XTIROperandKindBlock) continue;
            if (phi.operands[i].blockRef != pred) continue;
            [self pushOperand:phi.operands[i + 1] fn:fn out:out];
            [dsts addObject:phi.result];
            break;
        }
    }
    for (XTIRValue *dst in [dsts reverseObjectEnumerator])
        [out appendFormat:@"    local.set $v%u\n", vnum(dst.valueId)];
}

+ (void)emitFramePopInto:(NSMutableString *)out ctx:(XTWasmFnCtx *)ctx {
    if (!ctx.frameSize) return;
    // A function holding a secret, or a `:constantTime` one, zeroes its shadow
    // frame before popping it (#1605): one memory.fill, no branch; a result
    // already on the stack is left alone. As the port.
    if (ctx.fn.constantTime || ctx.fn.scrubFrame)
        [out appendFormat:@"    local.get $fp\n    i32.const 0\n    i32.const %u\n    memory.fill\n", ctx.frameSize];
    [out appendFormat:@"    local.get $fp\n    i32.const %u\n    i32.add\n"
                      @"    global.set $__sp\n", ctx.frameSize];
}

+ (void)emitTerminator:(XTIRInsn *)term block:(XTIRBlock *)b fn:(XTIRFunction *)fn
                module:(XTIRModule *)mod ctx:(XTWasmFnCtx *)ctx
            blockIndex:(NSDictionary<NSValue *, NSNumber *> *)blockIndex
                   out:(NSMutableString *)out {
    if (!term) { [out appendString:@"    unreachable\n"]; return; }
    NSArray<XTIROperand *> *ops = [self dataOperandsOf:term fn:fn];

    switch (term.opcode) {
    case XTIROpBranch: {
        XTIRBlock *target = ops.firstObject.blockRef;
        [self emitPhiCopiesFrom:b to:target fn:fn out:out];
        NSNumber *idx = blockIndex[[NSValue valueWithNonretainedObject:target]];
        [out appendFormat:@"    i32.const %u\n    local.set $pc\n    br $dispatch\n",
                          idx.unsignedIntValue];
        return;
    }
    case XTIROpCondBranch: {
        // [cond, thenBlock, elseBlock].
        XTIRBlock *thenB = ops.count > 1 ? ops[1].blockRef : nil;
        XTIRBlock *elseB = ops.count > 2 ? ops[2].blockRef : nil;
        NSNumber *ti = blockIndex[[NSValue valueWithNonretainedObject:thenB]];
        NSNumber *ei = blockIndex[[NSValue valueWithNonretainedObject:elseB]];
        [self pushCondition:ops[0] fn:fn out:out];
        [out appendString:@"    if\n"];
        [self emitPhiCopiesFrom:b to:thenB fn:fn out:out];
        [out appendFormat:@"    i32.const %u\n    local.set $pc\n    else\n",
                          ti.unsignedIntValue];
        [self emitPhiCopiesFrom:b to:elseB fn:fn out:out];
        [out appendFormat:@"    i32.const %u\n    local.set $pc\n    end\n"
                          @"    br $dispatch\n", ei.unsignedIntValue];
        return;
    }
    case XTIROpReturn: {
        XTIROperand *val = ops.firstObject;
        if (ctx.hasSret && val) {
            // Copy the returned aggregate into the caller's sret buffer.
            [out appendString:@"    local.get $sret\n"];
            [self pushOperand:val fn:fn out:out];
            XTIRType *vt = (val.kind == XTIROperandKindUse)
                ? fn.values[@(val.valueId)].type : val.type;
            [out appendFormat:@"    i32.const %lu\n    memory.copy\n",
                              (unsigned long)[self wasmAggSize:vt.layout]];
            [self emitFramePopInto:out ctx:ctx];
            [out appendString:@"    return\n"];
            return;
        }
        BOOL scalarRet = fn.returnType && !isMemOrVoid(fn.returnType)
                      && fn.returnType.kind != XTIRTypeKindAgg;
        if (scalarRet && val) {
            [self emitFramePopInto:out ctx:ctx];
            [self pushOperand:val fn:fn out:out];
            [out appendString:@"    return\n"];
        } else {
            [self emitFramePopInto:out ctx:ctx];
            if (scalarRet)
                [out appendFormat:@"    %@.const 0\n    return\n", wasmValType(fn.returnType)];
            else
                [out appendString:@"    return\n"];
        }
        return;
    }
    case XTIROpUnreachable:
        [out appendString:@"    unreachable\n"];
        return;
    default:
        [XTWasmBackend todo:[NSString stringWithFormat:@"terminator %d", (int)term.opcode]];
        [out appendString:@"    unreachable\n"];
        return;
    }
}

#pragma mark - Structured control flow (-O1+)

// DFS postorder from block u, successors visited in terminator-operand
// order — the one order the self-hosted twin can reproduce exactly.
+ (void)structureDFS:(NSUInteger)u
               succs:(NSArray<NSArray<NSNumber *> *> *)succs
             visited:(NSMutableArray<NSNumber *> *)visited
                post:(NSMutableArray<NSNumber *> *)post {
    visited[u] = @1;
    for (NSNumber *s in succs[u])
        if (!visited[s.unsignedIntegerValue].boolValue)
            [self structureDFS:s.unsignedIntegerValue succs:succs
                       visited:visited post:post];
    [post addObject:@(u)];
}

// Does a dominate b?  (b's idom chain; the entry's idom is itself.)
static BOOL wasmDominates(NSArray<NSNumber *> *idom, NSUInteger a, NSUInteger b) {
    for (;;) {
        if (a == b) return YES;
        NSInteger up = idom[b].integerValue;
        if (up < 0 || (NSUInteger)up == b) return NO;
        b = (NSUInteger)up;
    }
}

// Build the structured-emission plan, or nil when this function must keep
// the -O0 dispatch loop: an irreducible CFG (a retreating edge whose target
// does not dominate its source — rare-to-absent, the language has no goto)
// or a terminator the structured walk does not know (Switch/IndirectBranch —
// nothing lowers them today). The fallback is the correctness net, not a
// code path fixtures are expected to hit.
+ (nullable XTWasmCFGPlan *)structurePlanForFunction:(XTIRFunction *)fn
        blockIndex:(NSDictionary<NSValue *, NSNumber *> *)blockIndex {
    NSArray<XTIRBlock *> *blocks = fn.blocks;
    NSUInteger n = blocks.count;
    if (!n) return nil;

    // Successor lists (edge-per-operand: a CondBranch with both arms on one
    // block contributes TWO edges, which is what makes it a merge node below).
    NSMutableArray<NSArray<NSNumber *> *> *succs = [NSMutableArray array];
    for (NSUInteger i = 0; i < n; i++) {
        XTIRInsn *term = blocks[i].terminator;
        NSMutableArray<NSNumber *> *s = [NSMutableArray array];
        if (term) {
            switch (term.opcode) {
            case XTIROpBranch:
            case XTIROpCondBranch:
                for (XTIROperand *op in term.operands) {
                    if (op.kind != XTIROperandKindBlock) continue;
                    NSNumber *idx = blockIndex[[NSValue valueWithNonretainedObject:op.blockRef]];
                    if (!idx) return nil;
                    [s addObject:idx];
                }
                if (term.opcode == XTIROpBranch && s.count != 1) return nil;
                if (term.opcode == XTIROpCondBranch && s.count != 2) return nil;
                break;
            case XTIROpReturn:
            case XTIROpUnreachable:
                break;
            default:
                return nil;
            }
        }
        [succs addObject:s];
    }

    // Reverse postorder from the entry (block 0). Unreachable blocks get
    // rpoIndex -1 and are never emitted in structured mode.
    NSMutableArray<NSNumber *> *visited = [NSMutableArray array];
    NSMutableArray<NSNumber *> *rpoIndex = [NSMutableArray array];
    for (NSUInteger i = 0; i < n; i++) { [visited addObject:@0]; [rpoIndex addObject:@(-1)]; }
    NSMutableArray<NSNumber *> *post = [NSMutableArray array];
    [self structureDFS:0 succs:succs visited:visited post:post];
    NSMutableArray<NSNumber *> *rpo = [NSMutableArray array];   // position → block
    for (NSUInteger i = post.count; i > 0; i--) {
        NSNumber *b = post[i - 1];
        rpoIndex[b.unsignedIntegerValue] = @(rpo.count);
        [rpo addObject:b];
    }

    // Predecessor EDGE lists (reachable sources only), built in block order.
    NSMutableArray<NSMutableArray<NSNumber *> *> *preds = [NSMutableArray array];
    for (NSUInteger i = 0; i < n; i++) [preds addObject:[NSMutableArray array]];
    for (NSUInteger u = 0; u < n; u++) {
        if (rpoIndex[u].integerValue < 0) continue;
        for (NSNumber *v in succs[u]) [preds[v.unsignedIntegerValue] addObject:@(u)];
    }

    // Immediate dominators — the iterative RPO algorithm (Cooper-Harvey-
    // Kennedy), intersect walking idom chains by RPO position.
    NSMutableArray<NSNumber *> *idom = [NSMutableArray array];
    for (NSUInteger i = 0; i < n; i++) [idom addObject:@(-1)];
    idom[0] = @0;
    BOOL changed = YES;
    while (changed) {
        changed = NO;
        for (NSUInteger i = 1; i < rpo.count; i++) {
            NSUInteger b = rpo[i].unsignedIntegerValue;
            NSInteger newIdom = -1;
            for (NSNumber *pn in preds[b]) {
                NSUInteger p = pn.unsignedIntegerValue;
                if (idom[p].integerValue < 0) continue;   // not yet reached
                if (newIdom < 0) { newIdom = (NSInteger)p; continue; }
                NSUInteger a = p, c = (NSUInteger)newIdom;
                while (a != c) {
                    while (rpoIndex[a].integerValue > rpoIndex[c].integerValue)
                        a = idom[a].unsignedIntegerValue;
                    while (rpoIndex[c].integerValue > rpoIndex[a].integerValue)
                        c = idom[c].unsignedIntegerValue;
                }
                newIdom = (NSInteger)a;
            }
            if (idom[b].integerValue != newIdom) { idom[b] = @(newIdom); changed = YES; }
        }
    }

    // Retreating edges: natural back edges mark loop headers; one whose
    // target does not dominate its source makes the CFG irreducible.
    NSMutableArray<NSNumber *> *loopHeader = [NSMutableArray array];
    for (NSUInteger i = 0; i < n; i++) [loopHeader addObject:@0];
    for (NSUInteger u = 0; u < n; u++) {
        if (rpoIndex[u].integerValue < 0) continue;
        for (NSNumber *vn in succs[u]) {
            NSUInteger v = vn.unsignedIntegerValue;
            if (rpoIndex[v].integerValue > rpoIndex[u].integerValue) continue;
            if (!wasmDominates(idom, v, u)) return nil;   // irreducible
            loopHeader[v] = @1;
        }
    }

    // Merge nodes: two or more forward in-edges.
    NSMutableArray<NSNumber *> *mergeNode = [NSMutableArray array];
    for (NSUInteger v = 0; v < n; v++) {
        NSUInteger fwd = 0;
        if (rpoIndex[v].integerValue >= 0)
            for (NSNumber *pn in preds[v])
                if (rpoIndex[pn.unsignedIntegerValue].integerValue
                        < rpoIndex[v].integerValue) fwd++;
        [mergeNode addObject:@(fwd >= 2 ? 1 : 0)];
    }

    // Each block's dominator-tree children that are merge nodes, RPO order.
    NSMutableArray<NSMutableArray<NSNumber *> *> *mergeKids = [NSMutableArray array];
    for (NSUInteger i = 0; i < n; i++) [mergeKids addObject:[NSMutableArray array]];
    for (NSUInteger i = 1; i < rpo.count; i++) {
        NSUInteger b = rpo[i].unsignedIntegerValue;
        if (!mergeNode[b].boolValue) continue;
        [mergeKids[idom[b].unsignedIntegerValue] addObject:@(b)];
    }

    XTWasmCFGPlan *plan = [XTWasmCFGPlan new];
    plan.succs = succs;
    plan.rpoIndex = rpoIndex;
    plan.idom = idom;
    plan.loopHeader = loopHeader;
    plan.mergeNode = mergeNode;
    plan.mergeKids = mergeKids;
    return plan;
}

// One structured edge: phi copies (the same parallel-copy scheme as the
// dispatch form), then a `br` up to the loop header (back edge), a `br` out
// to the block that ends where a merge node begins (forward edge), or the
// target inlined in place (its single forward entry IS this edge).
+ (void)emitStructuredBranchTo:(NSUInteger)v from:(NSUInteger)u
                          plan:(XTWasmCFGPlan *)plan fn:(XTIRFunction *)fn
                        module:(XTIRModule *)mod ctx:(XTWasmFnCtx *)ctx
                    blockIndex:(NSDictionary<NSValue *, NSNumber *> *)blockIndex
                           out:(NSMutableString *)out {
    [self emitPhiCopiesFrom:fn.blocks[u] to:fn.blocks[v] fn:fn out:out];
    if (plan.rpoIndex[v].integerValue <= plan.rpoIndex[u].integerValue)
        [out appendFormat:@"    br $L%lu\n", (unsigned long)v];
    else if (plan.mergeNode[v].boolValue)
        [out appendFormat:@"    br $B%lu\n", (unsigned long)v];
    else
        [self emitStructuredTree:v plan:plan fn:fn module:mod ctx:ctx
                      blockIndex:blockIndex out:out];
}

+ (void)emitStructuredTerminator:(nullable XTIRInsn *)term block:(NSUInteger)u
                            plan:(XTWasmCFGPlan *)plan fn:(XTIRFunction *)fn
                          module:(XTIRModule *)mod ctx:(XTWasmFnCtx *)ctx
                      blockIndex:(NSDictionary<NSValue *, NSNumber *> *)blockIndex
                             out:(NSMutableString *)out {
    if (term && term.opcode == XTIROpBranch) {
        NSArray<XTIROperand *> *ops = [self dataOperandsOf:term fn:fn];
        NSNumber *t = blockIndex[[NSValue valueWithNonretainedObject:ops.firstObject.blockRef]];
        [self emitStructuredBranchTo:t.unsignedIntegerValue from:u plan:plan
                                  fn:fn module:mod ctx:ctx blockIndex:blockIndex out:out];
        return;
    }
    if (term && term.opcode == XTIROpCondBranch) {
        NSArray<XTIROperand *> *ops = [self dataOperandsOf:term fn:fn];
        NSNumber *ti = blockIndex[[NSValue valueWithNonretainedObject:ops[1].blockRef]];
        NSNumber *ei = blockIndex[[NSValue valueWithNonretainedObject:ops[2].blockRef]];
        [self pushCondition:ops[0] fn:fn out:out];
        [out appendString:@"    if\n"];
        [self emitStructuredBranchTo:ti.unsignedIntegerValue from:u plan:plan
                                  fn:fn module:mod ctx:ctx blockIndex:blockIndex out:out];
        [out appendString:@"    else\n"];
        [self emitStructuredBranchTo:ei.unsignedIntegerValue from:u plan:plan
                                  fn:fn module:mod ctx:ctx blockIndex:blockIndex out:out];
        [out appendString:@"    end\n"];
        return;
    }
    // Return / Unreachable / nil — the shared path (no $pc involved).
    [self emitTerminator:term block:fn.blocks[u] fn:fn module:mod ctx:ctx
              blockIndex:blockIndex out:out];
}

// The dominator-tree translation ("Beyond Relooper"-shaped): emit X wrapped
// in `loop $L<X>` when it heads one, with one `block $B<kid>` per merge-node
// dominator child — opened outermost for the HIGHEST-RPO child, so each
// block's `end` sits exactly where its merge node's code begins and every
// forward branch to it is a `br` from inside. Non-merge targets are inlined
// at their single forward branch site by emitStructuredBranchTo.
+ (void)emitStructuredTree:(NSUInteger)X plan:(XTWasmCFGPlan *)plan
                        fn:(XTIRFunction *)fn module:(XTIRModule *)mod
                       ctx:(XTWasmFnCtx *)ctx
                blockIndex:(NSDictionary<NSValue *, NSNumber *> *)blockIndex
                       out:(NSMutableString *)out {
    XTIRBlock *b = fn.blocks[X];
    if (plan.loopHeader[X].boolValue)
        [out appendFormat:@"    loop $L%lu ;; %@\n", (unsigned long)X, b.name ?: @"?"];
    NSArray<NSNumber *> *kids = plan.mergeKids[X];
    for (NSUInteger j = kids.count; j > 0; j--)
        [out appendFormat:@"    block $B%lu\n", (unsigned long)kids[j - 1].unsignedIntegerValue];
    if (!plan.loopHeader[X].boolValue)
        [out appendFormat:@"    ;; %@\n", b.name ?: @"?"];
    XTIRInsn *tail = [self tailCallableInsn:b fn:fn ctx:ctx];
    for (XTIRInsn *insn in b.instructions) {
        if (insn == tail) continue;   // fused into return_call below
        [self emitInsn:insn fn:fn module:mod ctx:ctx out:out];
    }
    if (tail)
        [self emitTailCall:tail fn:fn module:mod ctx:ctx out:out];
    else
        [self emitStructuredTerminator:b.terminator block:X plan:plan fn:fn
                                module:mod ctx:ctx blockIndex:blockIndex out:out];
    for (NSUInteger j = 0; j < kids.count; j++) {
        NSUInteger kid = kids[j].unsignedIntegerValue;
        [out appendFormat:@"    end ;; $B%lu — %@\n", (unsigned long)kid,
                          fn.blocks[kid].name ?: @"?"];
        [self emitStructuredTree:kid plan:plan fn:fn module:mod ctx:ctx
                      blockIndex:blockIndex out:out];
    }
    if (plan.loopHeader[X].boolValue)
        [out appendFormat:@"    end ;; $L%lu\n", (unsigned long)X];
}

@end
