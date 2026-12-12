#import "XTIROptVaArgExpand.h"
#import "XTIRModule.h"
#import "XTIRFunction.h"
#import "XTIRBlock.h"
#import "XTIRInsn.h"
#import "XTIROperand.h"
#import "XTIROpcode.h"
#import "XTIRValue.h"
#import "XTIRType.h"
#import "XTIRSymbol.h"
#import "XTIRLayout.h"
#import "XTIROptTargetProfile.h"

// Fixed slot stride in a pack area (matches XTIRLowering's packIntoFrame).
static const NSUInteger kSlot = 8;

@implementation XTIROptVaArgExpand
    {
    XTIRModule* _mod;
    XTIRFunction* _fn;
    XTIRBlock* _bb;
    NSMutableArray<XTIRInsn*>* _out;                   // block being rebuilt
    NSMutableDictionary<NSNumber*, NSNumber*>* _remap; // old valueId → new
    XTIRValueId _pack;                                 // the pack pointer parameter
    }

- (NSString*)passName
    {
    return @"vaarg-expand";
    }
- (NSInteger)minOptLevel
    {
    return 0;
    }

- (BOOL)runOnModule:(XTIRModule*)mod
             errors:(NSMutableArray<NSString*>* _Nullable* _Nullable)outErrors
    {
    (void)outErrors;
    // Every target, for the xc variadics, which read their tail through the
    // pack pointer (#1315); a C-convention one is left to a back end with a
    // native va_list (arm64, arm9). As the port.
    _mod = mod;
    for (XTIRFunction* fn in mod.functions)
        [self runOnFunction:fn];
    return YES;
    }

// An xc variadic reads its tail through the pack pointer its caller passed,
// its last parameter before Mem (#1315). A C-convention variadic (an exported
// definition) is left to a target that has a native va_list. As the port's
// packedFn.
- (BOOL)packedFn:(XTIRFunction*)fn
    {
    XTIRSymbol* s = [_mod symbolForName:fn.name];
    if (!s || ![s.attributes[@"variadic"] boolValue] || [s.attributes[@"cabi"] boolValue] ||
        [s.attributes[@"exported"] boolValue])
        return NO;
    return fn.paramTypes.count >= 2;
    }

- (void)runOnFunction:(XTIRFunction*)fn
    {
    BOOL has = NO;
    for (XTIRBlock* bb in fn.blocks)
        for (XTIRInsn* in in bb.instructions)
            if (in.opcode == XTIROpVaStart || in.opcode == XTIROpVaArg)
                {
                has = YES;
                break;
                }
    if (!has || ![self packedFn:fn])
        return;

    _fn = fn;
    _pack = (XTIRValueId)(fn.paramTypes.count - 2);
    _remap = [NSMutableDictionary dictionary];

    // 1. Expand each op in place, allocating fresh boundary values and recording
    //    old→new id remaps (the originals are dropped from the IR).
    for (XTIRBlock* bb in fn.blocks)
        {
        _bb = bb;
        _out = [NSMutableArray arrayWithCapacity:bb.instructions.count];
        for (XTIRInsn* in in bb.instructions)
            {
            if (in.opcode == XTIROpVaStart)
                [self expandVaStart:in];
            else if (in.opcode == XTIROpVaArg)
                [self expandVaArg:in];
            else
                [_out addObject:in];
            }
        [bb.instructions setArray:_out];
        }

    // 2. One function-wide rewrite of every Use that referenced a dropped
    //    boundary value (the VaArg result / mem result) to its replacement.
    if (_remap.count)
        [self applyRemap];
    }

// ── insn builders (append to _out; fresh value carries a correct def site) ───
- (XTIRValue*)fresh:(XTIRType*)t
    {
    XTIRValue* v = [[XTIRValue alloc] initWithValueId:[_fn allocateValueId]
                                                 type:t
                                              defSite:[[XTIRDefSite alloc] initWithBlock:_bb insnIndex:_out.count]];
    [_fn registerValue:v];
    return v;
    }
static XTIROperand* U(XTIRValue* v)
    {
    return [XTIROperand useWithValueId:v.valueId];
    }

- (void)push:(XTIROpcode)op result:(nullable XTIRValue*)r operands:(NSArray<XTIROperand*>*)ops
      memOut:(nullable XTIRValue*)memOut
    {
    XTIRInsn* insn = [[XTIRInsn alloc] initWithOpcode:op result:r operands:ops dbgLoc:nil];
    insn.memoryResult = memOut;
    [_out addObject:insn];
    }

// VaStart cursorAddr, memIn  →  Store(cursorAddr, pack, memIn) → memResult:
// the cursor holds a pointer to the next argument in the caller's pack area.
- (void)expandVaStart:(XTIRInsn*)va
    {
    XTIROperand* cursorAddr = va.operands[0];
    XTIROperand* memIn = va.operands[1];
    XTIRType* memTy = [XTIRType memoryType];
    XTIRValue* newMem = [self fresh:memTy];
    [self push:XTIROpStore
          result:nil
        operands:@[ cursorAddr, [XTIROperand useWithValueId:_pack], memIn ]
          memOut:newMem];
    if (va.memoryResult)
        _remap[@(va.memoryResult.valueId)] = @(newMem.valueId);
    }

// VaArg cursorAddr, memIn  →  p = Load(cursorAddr); the argument read at p at
// the result type; Store(cursorAddr, p + the slot's stride). As the port.
- (void)expandVaArg:(XTIRInsn*)va
    {
    XTIROperand* cursorAddr = va.operands[0];
    XTIROperand* memIn = va.operands[1];
    XTIRType* resT = va.result.type;
    XTIRType* u8 = [XTIRType u8Type];
    XTIRType* u16 = [XTIRType u16Type];
    XTIRType* u8Ptr = [XTIRType ptrToType:u8 window:XTIRWindowUnbanked];
    XTIRType* memTy = [XTIRType memoryType];

    // slotPtr = Load(cursorAddr) : Ptr(U8)   (memIn → m1)
    XTIRValue* slotPtr = [self fresh:u8Ptr];
    XTIRValue* m1 = [self fresh:memTy];
    [self push:XTIROpLoad result:slotPtr operands:@[ cursorAddr, memIn ] memOut:m1];

    NSUInteger advance = kSlot;
    XTIRValue* lastMem = m1;
    XTIRValue* newResult = nil;

    BOOL isStructPtr = (resT.kind == XTIRTypeKindPtr && resT.pointeeType && resT.pointeeType.kind == XTIRTypeKindAgg);
    if (isStructPtr)
        {
        // Hand back a typed pointer INTO the buffer; advance by sizeof(struct).
        newResult = [self fresh:resT];
        [self push:XTIROpBitcast result:newResult operands:@[ U(slotPtr) ] memOut:nil];
        if (resT.pointeeType.byteWidth > 0)
            advance = resT.pointeeType.byteWidth;
        }
    else if ((XTIRTypeKindIsInteger(resT.kind) || resT.kind == XTIRTypeKindBool)
             && resT.byteWidth < self.profile.intBytes)
        {
        // The packer promoted a narrow int to `int` (2 bytes on the 6502, 4
        // elsewhere): read it at that width and truncate. Reading the narrow
        // width at the slot's start takes the HIGH half on a big-endian target.
        BOOL sgn = XTIRTypeKindIsSigned(resT.kind);
        BOOL int16 = self.profile.intBytes == 2;
        XTIRType* wide = int16 ? (sgn ? [XTIRType i16Type] : [XTIRType u16Type])
                               : (sgn ? [XTIRType i32Type] : [XTIRType u32Type]);
        XTIRValue* wv = [self fresh:wide];
        XTIRValue* m2 = [self fresh:memTy];
        [self push:XTIROpLoad result:wv operands:@[ U(slotPtr), U(m1) ] memOut:m2];
        lastMem = m2;
        newResult = [self fresh:resT];
        [self push:XTIROpTrunc result:newResult operands:@[ U(wv) ] memOut:nil];
        }
    else if (resT.kind == XTIRTypeKindF32)
        {
        // The packer promoted a float to double, as C does: read the double
        // and narrow it. As the port.
        XTIRValue* dv = [self fresh:[XTIRType f64Type]];
        XTIRValue* m3 = [self fresh:memTy];
        [self push:XTIROpLoad result:dv operands:@[ U(slotPtr), U(m1) ] memOut:m3];
        lastMem = m3;
        newResult = [self fresh:resT];
        [self push:XTIROpFpTrunc result:newResult operands:@[ U(dv) ] memOut:nil];
        }
    else
        {
        XTIRValue* m2 = [self fresh:memTy];
        newResult = [self fresh:resT];
        [self push:XTIROpLoad result:newResult operands:@[ U(slotPtr), U(m1) ] memOut:m2];
        lastMem = m2;
        }

    // next = ElementAddr(slotPtr, advance:u16) ; Store(cursorAddr, next) → memResult
    XTIRValue* delta = [self fresh:u16];
    [self push:XTIROpConst
          result:delta
        operands:@[ [XTIROperand immIWithType:u16 value:(int64_t)advance] ]
          memOut:nil];
    XTIRValue* next = [self fresh:u8Ptr];
    [self push:XTIROpElementAddr result:next operands:@[ U(slotPtr), U(delta) ] memOut:nil];
    XTIRValue* newMem = [self fresh:memTy];
    [self push:XTIROpStore result:nil operands:@[ cursorAddr, U(next), U(lastMem) ] memOut:newMem];

    if (va.result)
        _remap[@(va.result.valueId)] = @(newResult.valueId);
    if (va.memoryResult)
        _remap[@(va.memoryResult.valueId)] = @(newMem.valueId);
    }

// ── function-wide use rewrite (old boundary id → replacement) ────────────────
- (void)applyRemap
    {
    for (XTIRBlock* bb in _fn.blocks)
        {
        [self rewriteList:bb.phiNodes];
        [self rewriteList:bb.instructions];
        XTIRInsn* t = bb.terminator;
        XTIRInsn* nt = t ? [self rebuild:t] : nil;
        if (nt)
            {
            [bb resetTerminator];
            [bb setTerminator:nt];
            }
        }
    }
- (void)rewriteList:(NSMutableArray<XTIRInsn*>*)list
    {
    for (NSUInteger i = 0; i < list.count; i++)
        {
        XTIRInsn* nt = [self rebuild:list[i]];
        if (nt)
            list[i] = nt;
        }
    }
- (nullable XTIRInsn*)rebuild:(XTIRInsn*)insn
    {
    NSMutableArray<XTIROperand*>* out = nil;
    for (NSUInteger i = 0; i < insn.operands.count; i++)
        {
        XTIROperand* op = insn.operands[i];
        NSNumber* to = (op.kind == XTIROperandKindUse) ? _remap[@(op.valueId)] : nil;
        if (to)
            {
            if (!out)
                out = [insn.operands mutableCopy];
            out[i] = [XTIROperand useWithValueId:(XTIRValueId)to.unsignedIntegerValue];
            }
        }
    if (!out)
        return nil;
    XTIRInsn* r;
    if (insn.callConv)
        r = [[XTIRInsn alloc] initWithOpcode:insn.opcode
                                      result:insn.result
                                    operands:out
                                    callConv:insn.callConv
                                      dbgLoc:insn.dbgLoc];
    else if (XTIROpCarriesPredicate(insn.opcode))
        r = [[XTIRInsn alloc] initWithOpcode:insn.opcode
                                      result:insn.result
                                    operands:out
                                   predicate:insn.predicate
                                      dbgLoc:insn.dbgLoc];
    else
        r = [[XTIRInsn alloc] initWithOpcode:insn.opcode
                                      result:insn.result
                                    operands:out
                                      dbgLoc:insn.dbgLoc];
    r.memoryResult = insn.memoryResult;
    return r;
    }

@end
