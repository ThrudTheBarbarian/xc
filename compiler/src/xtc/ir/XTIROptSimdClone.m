// XTIROptSimdClone.m — runtime SIMD dispatch: the per-level clones. See the header.
#import "XTIRInsn.h"
#import "XTIRSupport.h"
#import "XTIROperand.h"
#import "XTIROpcode.h"
#import "XTIROptSimdClone.h"
#import "XTIRModule.h"
#import "XTIRFunction.h"
#import "XTIRBlock.h"
#import "XTIRType.h"
#import "XTIRValue.h"
#import "XTIRPrinter.h"
#import "XTIRParser.h"
#import "XTIROptPackNative.h"

@implementation XTIROptSimdClone

- (NSString*)passName
    {
    return self.prune ? @"simd-prune" : @"simd-clone";
    }
- (NSInteger)minOptLevel
    {
    return 2;
    }

// A function worth cloning has a loop, and in this IR every loop header holds
// a phi (the induction variable at least).
static BOOL hasPhi(XTIRFunction* fn)
    {
    for (XTIRBlock* b in fn.blocks)
        if (b.phiNodes.count)
            return YES;
    return NO;
    }

// Does the clone use vectors of its own level's width (32 bytes for avx2, 64
// for avx512)? One that does not gained nothing over the base, and goes.
static BOOL hasWideVector(XTIRFunction* fn, uint32_t bytes)
    {
    for (NSNumber* k in fn.values)
        {
        XTIRValue* v = fn.values[k];
        if (v.type.kind == XTIRTypeKindVec && v.type.byteWidth == bytes)
            return YES;
        }
    return NO;
    }

// A loop with at least 8 scalar float operations (F32/F64 FAdd, FSub, FMul,
// FDiv): blocks from a back edge's target to its source, by block order. The
// port's simdFloatLoop.
static BOOL hasFloatLoop(XTIRFunction* fn)
    {
    NSUInteger nb = fn.blocks.count;
    NSMutableIndexSet* inLoop = [NSMutableIndexSet indexSet];
    for (NSUInteger b = 0; b < nb; b++)
        for (XTIROperand* o in fn.blocks[b].terminator.operands)
            {
            if (o.kind != XTIROperandKindBlock || !o.blockRef)
                continue;
            NSUInteger h = [fn.blocks indexOfObject:o.blockRef];
            if (h != NSNotFound && h <= b)
                [inLoop addIndexesInRange:NSMakeRange(h, b - h + 1)];
            }
    NSUInteger n = 0;
    for (NSUInteger b = 0; b < nb; b++)
        {
        if (![inLoop containsIndex:b])
            continue;
        for (XTIRInsn* x in fn.blocks[b].instructions)
            if (x.result && XTIRTypeKindIsFloating(x.result.type.kind) &&
                (x.opcode == XTIROpFAdd || x.opcode == XTIROpFSub || x.opcode == XTIROpFMul || x.opcode == XTIROpFDiv))
                n++;
        }
    return n >= 8;
    }

// A float add or subtract marked contract that reads a multiply: a
// multiply-add the back end fuses where the code has FMA (:goal(speed) code,
// C's multiply-adds). The port's simdContractPair.
static BOOL hasContractPair(XTIRFunction* fn)
    {
    NSMutableSet<NSNumber*>* muls = [NSMutableSet set];
    for (XTIRBlock* b in fn.blocks)
        for (XTIRInsn* x in b.instructions)
            if (x.result && x.opcode == XTIROpFMul)
                [muls addObject:@(x.result.valueId)];
    if (muls.count == 0)
        return NO;
    for (XTIRBlock* b in fn.blocks)
        for (XTIRInsn* x in b.instructions)
            {
            if ((x.opcode != XTIROpFAdd && x.opcode != XTIROpFSub) || x.predicate != XTIRFpContract)
                continue;
            for (XTIROperand* o in x.operands)
                if (o.kind == XTIROperandKindUse && [muls containsObject:@(o.valueId)])
                    return YES;
            }
    return NO;
    }

- (BOOL)runOnModule:(XTIRModule*)mod
             errors:(NSMutableArray<NSString*>* _Nullable* _Nullable)outErrors
    {
    (void)outErrors;
    if (self.profile.simdF16Clone)
        return self.prune ? YES : [self cloneHalves:mod];
    if (!self.profile.simdDispatch || !self.profile.vectorizesLoops)
        return YES;
    if (self.prune)
        {
        NSMutableDictionary<NSString*, XTIRFunction*>* byName = [NSMutableDictionary dictionary];
        for (XTIRFunction* fn in mod.functions)
            byName[fn.name] = fn;
        NSMutableArray<XTIRFunction*>* drop = [NSMutableArray array];
        for (XTIRFunction* fn in mod.functions)
            {
            if (!fn.simdLevel)
                continue;
            XTIRFunction* base = byName[fn.simdBaseName];
            // An avx2 clone with a scalar float loop stays too, though it did
            // not vectorise: its float code takes the three-operand VEX forms,
            // which save the copy every destructive SSE op needs (perlin,
            // 2026-10-25). So does one with a multiply-add to fuse: only a copy
            // with FMA fuses (owner, 2026-11-09). So does one with an f16
            // conversion, which F16C does (float dispatch). As the port.
            if (base && (hasWideVector(fn, (uint32_t)fn.simdLaneBytes)
                         || ([fn.simdLevel isEqualToString:@"avx2"]
                             && (hasFloatLoop(fn) || hasContractPair(fn)
                                 || [XTIROptPackNative functionHasHalfCall:fn module:mod]))))
                base.simdDispatch = YES;
            else
                [drop addObject:fn];
            }
        [mod.functions removeObjectsInArray:drop];
        return YES;
        }
    // CLONE. The copy comes from a printed and re-parsed module: the printer
    // and parser are the IR's own round trip (the front end hands the code
    // generator its module that way), so the clone is exact, and its symbol,
    // constant and layout ids match this module's because both list the same
    // tables in the same order.
    NSMutableArray<NSString*>* names = [NSMutableArray array];
    // C and C++ copy a function with a multiply-add to fuse too, loop or not
    // (a par kernel has none): only a copy with FMA fuses, and the whole
    // program must fuse on an FMA CPU (#969). The prune keeps its avx2 copy;
    // the avx512 slot falls back to it. As the port.
    for (XTIRFunction* fn in mod.functions)
        if (!fn.simdLevel && (hasPhi(fn) || [XTIROptPackNative functionHasHalfCall:fn module:mod]
                              || (self.profile.simdContractClone && hasContractPair(fn))))
            [names addObject:fn.name];
    if (!names.count)
        return YES;
    NSString* printed = [XTIRPrinter stringFromModule:mod];
    // One copy per level, each from its own parse: the avx2 clones join the
    // module before the avx512 copy is taken, so it is taken from the text.
    NSMutableArray<XTIRModule*>* copies = [NSMutableArray array];
    for (int k = 0; k < 2; k++)
        {
        XTIRModule* copy = [XTIRParser moduleFromString:printed sharingLayoutsOf:mod error:NULL];
        // The copy must print back exactly as the original did: a round
        // trip that loses anything (a construct the parser does not read)
        // would make the clone a different program. Then nothing is cloned,
        // and every function keeps its one base version — slower, never wrong.
        if (!copy || ![[XTIRPrinter stringFromModule:copy] isEqualToString:printed])
            return YES;
        [copies addObject:copy];
        }
    NSArray* levels = @[@"avx2", @"avx512"];
    NSArray* widths = @[@32, @64];
    for (NSUInteger k = 0; k < levels.count; k++)
        {
        NSMutableDictionary<NSString*, XTIRFunction*>* byName = [NSMutableDictionary dictionary];
        for (XTIRFunction* fn in copies[k].functions)
            byName[fn.name] = fn;
        for (NSString* n in names)
            {
            XTIRFunction* c = byName[n];
            if (!c)
                continue;
            [c renameTo:[NSString stringWithFormat:@"%@$%@", n, levels[k]]];
            c.simdLaneBytes = [widths[k] unsignedIntValue];
            c.simdLevel = levels[k];
            c.simdBaseName = n;
            // A clone is a variant of the kernel, not the kernel the runtime
            // and the par passes know.
            c.parKernel = XTIRParKernelNone;
            [mod addFunction:c];
            }
        }
    return YES;
    }

// Float dispatch on arm64: each function with an f16 conversion is copied as
// `<name>$fp16`, from a printed and re-parsed module as above. pack-native
// gives the copy FEAT_FP16 arithmetic, and drops it where no half operation results.
- (BOOL)cloneHalves:(XTIRModule*)mod
    {
    NSMutableArray<NSString*>* names = [NSMutableArray array];
    for (XTIRFunction* fn in mod.functions)
        if (!fn.simdLevel && [XTIROptPackNative functionHasHalfCall:fn module:mod])
            [names addObject:fn.name];
    if (!names.count)
        return YES;
    NSString* printed = [XTIRPrinter stringFromModule:mod];
    XTIRModule* copy = [XTIRParser moduleFromString:printed sharingLayoutsOf:mod error:NULL];
    if (!copy || ![[XTIRPrinter stringFromModule:copy] isEqualToString:printed])
        return YES;
    NSMutableDictionary<NSString*, XTIRFunction*>* byName = [NSMutableDictionary dictionary];
    for (XTIRFunction* fn in copy.functions)
        byName[fn.name] = fn;
    for (NSString* n in names)
        {
        XTIRFunction* c = byName[n];
        if (!c)
            continue;
        [c renameTo:[n stringByAppendingString:@"$fp16"]];
        c.simdLevel = @"fp16";
        c.simdBaseName = n;
        c.parKernel = XTIRParKernelNone;
        [mod addFunction:c];
        }
    return YES;
    }

@end
