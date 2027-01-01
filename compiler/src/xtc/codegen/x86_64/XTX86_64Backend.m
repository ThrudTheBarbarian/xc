#import "XTX86_64Backend.h"
#import "XTRegexCompat.h"
#import "XTAggInitRelay.h"
#import "XTIRModule.h"
#import "XTIRFunction.h"
#import "XTIRPrinter.h"
#import "XTIRSupport.h"
#import "XTIRBlock.h"
#import "XTIRInsn.h"
#import "XTIROperand.h"
#import "XTIROpcode.h"
#import "XTIRValue.h"
#import "XTIRType.h"
#import "XTIRSymbol.h"
#import "XTIRLayout.h"
#import "XTIRSupport.h"
#import "XTIRConstant.h"
#import "XTHomingAllocator.h"

// Register homing for the function being emitted (valueId → 64-bit reg name),
// nil when off. SINGLE-write: a homed value lives ONLY in its register — no slot
// store — so EVERY reader must consult sHome (the operand helpers do). Callee-
// saved pool (rbx/r12-r15), saved into frame slots. See XTHomingAllocator.
static NSDictionary<NSNumber*, NSString*>* sHome = nil;
static NSDictionary<NSString*, NSNumber*>* sHomeSaves = nil; // reg → [rbp-off] save slot
static NSArray<NSString*>* sXmmSaves = nil;                     // Win64: callee-saved xmm6-15 used
static NSDictionary<NSString*, NSNumber*>* sXmmSaveOff = nil;   // each one's [rbp-off]
// Address folding: pointer-value-id → the ElementAddr/FieldAddr insn to fold into
// its single, immediately-following Load's memory operand (that addr op's own
// emission is skipped). The allocator extends base/index live ranges to the Load.
static NSDictionary<NSNumber*, XTIRInsn*>* sFold = nil;
// A ZExt result read only as a folded address's index -> the ZExt, which is
// never emitted: the address reads its 32-bit source as 64 bits (#705).
static NSDictionary<NSNumber*, XTIRInsn*>* sZxIdx = nil;
// Compare-and-branch fusion: an ICmp result-value-id whose ONLY use is its
// block's CondBranch condition (and which is the last instruction before the
// terminator). Its emission drops the setcc/movzx/store and emits just `cmp`;
// the CondBranch then branches on the predicate directly (`cmp; jl`) instead of
// materialising a boolean and testing it. Excluded from homing (never stored).
static NSSet<NSNumber*>* sFusedCmp = nil;
// Compare-and-select fusion: an ICmp whose ONLY uses are Select conditions in
// the same block. Without it the condition is materialised (`setcc al; movzx`)
// and then tested AGAIN (`test ecx, ecx`) before the cmov — four instructions
// to re-derive flags the cmp already set. Fused, the ICmp emits nothing at its
// own site and the compare is re-issued at each Select, so the cmov or branch
// reads the flags directly (perlin's grad() picks two values on one `g < 4`). Only when the ICmp's right-hand side is an immediate: the
// re-issue then needs ONE scratch register, and rax/rdx already hold the two
// selected values.
static NSDictionary<NSNumber*, XTIRInsn*>* sSelSkip = nil; // cond id -> its ICmp
static NSDictionary<NSNumber*, XTIRInsn*>* sSelCmp = nil; // Select id -> its ICmp
// A float Select's true value made only where it is chosen: an FAdd, FSub,
// FMul or FDiv in the same block whose one use is that arm is not emitted at
// its own site; the Select computes it after its branch, into the result
// (perlin's `c ? 0.0 - u : u` paid the load and the subtract every time,
// where GCC branches over them). Its operands are read at the Select (the
// allocator's selInfo hook, keyed by the arm), and its result has no home.
static NSDictionary<NSNumber*, XTIRInsn*>* sSelSink = nil; // Select id -> its true value's insn
static NSDictionary<NSNumber*, NSNumber*>* sFmaUc = nil; // value id -> its use count, for fmaPair
static BOOL sFmaOk = NO;                                  // this function's code has FMA (avx2/avx512 copy, or a build that has it)
static BOOL sBuildFma = NO;                               // the build needs an FMA CPU (-mavx2, -msimd=avx512)
static BOOL sBuildAvx512 = NO;                             // the build needs an AVX-512 CPU (-march=x86-64-v4)
static BOOL sAvx512Ok = NO;                                // this function may use AVX-512 instructions
static BOOL sVexOk = NO;                                  // this function is an avx2/avx512 copy: three-operand forms
static NSSet<NSNumber*>* sSplatVec = nil;                // this function's VSplat results (every lane the same)
static NSSet<NSNumber*>* sAligned = nil;                  // pinned large arrays placed on a 64-byte boundary
// A signed 32-bit value known to be non-negative: an And with a mask from 0 to
// 2^31 - 1, or such a value plus a constant that keeps it under 2^31 (`X + 1`
// with X = h & 255: at most 256). As an index it is read as its 64-bit home directly, as an unsigned
// one is (its home was written by a 32-bit op, so the upper half is clear, and
// it has no sign to extend). A C program's indices are all signed (LLVM's i32),
// and perlin's `perm[X & 255]` paid a movsxd for each.
static NSSet<NSNumber*>* sNonNeg = nil;
static NSSet<NSNumber*>* sFZero = nil; // the float Consts that are +0.0 (xorps, not loaded)
// Auto-vectorised loops: a Vec-typed SSA value-id → its assigned SSE register
// (xmm2..xmm15, all caller-saved on System V; vectorised loop bodies contain no
// calls, so no prologue save is needed; xmm0/xmm1 stay emission scratch).
// Absent ⇒ the function has no vectors.
static NSDictionary<NSNumber*, NSString*>* sVec = nil;
// Vector values the allocator gave no register (it ran out): a constant splat
// made again where it is read (value -> the constant), or a value spilled to
// its frame slot; both read through xmm15..xmm13 and written through xmm12.
static NSMutableDictionary<NSNumber*, XTIROperand*>* sVRemat = nil;
static NSMutableSet<NSNumber*>* sVSpill = nil;
// A spilled phi class's other members (the values coalesced onto the phi):
// member -> the phi, whose slot they share as they would share its register.
static NSMutableDictionary<NSNumber*, NSNumber*>* sVSpillAlias = nil;

// ─────────────────────────────────────────────────────────────────────────────
// x86-64 System V AMD64 backend. Intel syntax (`.intel_syntax noprefix`), so the
// musl cross-clang assembler + ld.lld turn the .s into a static x86-64 ELF.
//
// BRING-UP (milestone 1): a spill-everything value model — every non-memory value
// gets an 8-byte stack slot at [rbp-off]; each op loads its operands into scratch
// regs (rax/rcx), computes, stores the result back. Not optimal, but correct and
// easy to grow. Covers: function framing, System V param spill, integer const /
// width casts / arithmetic+bitwise, Return, and branches. Calls, SSE floats,
// loads/stores, structs and native varargs land in later milestones.
// ─────────────────────────────────────────────────────────────────────────────

static NSUInteger sArcLabel = 0; // unique ARC skip-label counter (per process)
// A function's out-of-line edge stubs, emitted after its last block (below).
static NSMutableString* sEdgeStubs = nil;

// ABI selector. Default is System V AMD64 (Linux/macOS host). When set, the
// backend emits the Win64 ABI instead: integer args in rcx/rdx/r8/r9 (4, not 6),
// a positional register file shared by ints and floats (xmm0-3), a mandatory
// 32-byte "shadow space" the caller reserves below every call's stack args, and
// PE/COFF object format (no ELF `.type … @function`). Same x86-64 ISA otherwise.
// Set once by xtcg-win64 before codegen; SysV paths are left byte-for-byte intact.
static BOOL sWin64 = NO;
static BOOL sClassArena = NO;   // glibc: arena pointers below 0x70000000 (#636 3b)
// The stack canary: whether the function being emitted keeps one at [rbp-8],
// its name (for the check's labels), and the module's label count from 1.
static BOOL sCanary = NO;
static BOOL sNeedMulHiIdx = NO; // VMulHi's AVX-512 merge used its lane-order constant
static NSString* sCanaryFn = nil;
static NSUInteger sCanaryN = 0;
static NSUInteger sScrubN = 0;     // the frame scrubs' loop labels (#1605)
static NSUInteger sFiN = 0;     // the module's float-to-int fix-up labels, numbered from 1

// When the current function returns a >8-byte aggregate, Win64 passes a HIDDEN
// pointer to the caller's destination in rcx (all real params shift right by one);
// this holds the frame offset where that pointer is saved at entry so Return can
// copy the result through it. 0 = this function has no hidden sret.
static NSInteger sWin64SretOff = 0;


// An asm block's lines, each cut at a `;` outside a string literal: a `;`
// ends the statement and the rest of the line is a comment (the port's
// asmStatements). A line with no `;` stays as it is.
static NSArray<NSString *> *XTAsmStatements(NSString *text) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    for (NSString *l in [text componentsSeparatedByString:@"\n"]) {
        if ([l rangeOfString:@";"].location == NSNotFound) { [out addObject:l]; continue; }
        BOOL quoted = NO; NSUInteger k = 0;
        while (k < l.length && (quoted || [l characterAtIndex:k] != ';')) {
            if ([l characterAtIndex:k] == '"') quoted = !quoted;
            k++;
        }
        NSString *part = [[l substringToIndex:k] stringByTrimmingCharactersInSet:ws];
        if (part.length) [out addObject:part];
    }
    return out;
}

// The registers fn's asm blocks name in `: clobbers(...)`, as the parser's
// target-neutral mask (asmClobberBit): an Asm's operand 1, I64 when a list
// was given, I16 -1 when not (#834).
static int64_t XTX86AsmClobberMask(XTIRFunction* fn)
    {
    int64_t m = 0;
    for (XTIRBlock* bb in fn.blocks)
        for (XTIRInsn* n in bb.instructions)
            {
            if (n.opcode != XTIROpAsm || n.operands.count < 2)
                continue;
            XTIROperand* o = n.operands[1];
            if (o.kind == XTIROperandKindImmI && o.intValue >= 0)
                m |= o.intValue;
            }
    return m;
    }

@implementation XTX86_64Backend

// AVX-512 code has 32 vector registers, and the homing pool offers xmm2-15 at
// most. A float constant left in a slot is read from memory by every use:
// perlin's fade multiply-adds read one from [rbp-320] in the octave loop
// (#24). Such a constant whose every use is a scalar add, subtract, multiply
// or divide, forms EVEX encodes with xmm16-31, gets one of those registers to
// itself for the whole function, in print order, past the ones its vectors
// use. Only in a function with no call, since xmm16-31 are caller-saved on
// every ABI; only f32 (an f64 needs vmovq). As the port's homeHighConstants.
+ (NSDictionary<NSNumber*, NSString*>*)homeHighConstants:(XTIRFunction*)fn
                                                    homes:(NSDictionary<NSNumber*, NSString*>*)homes
    {
    if (!sAvx512Ok)
        return homes;
    NSMutableSet<NSNumber*>* bad = [NSMutableSet set];
    NSMutableSet<NSNumber*>* used = [NSMutableSet set];
    NSMutableDictionary<NSNumber*, XTIRInsn*>* def = [NSMutableDictionary dictionary];
    void (^mark)(XTIRInsn*, BOOL) = ^(XTIRInsn* n, BOOL ok) {
        for (XTIROperand* o in n.operands)
            {
            if (o.kind != XTIROperandKindUse)
                continue;
            [used addObject:@(o.valueId)];
            if (!ok)
                [bad addObject:@(o.valueId)];
            }
    };
    for (XTIRBlock* bb in fn.blocks)
        {
        for (XTIRInsn* p in bb.phiNodes)
            {
            if (p.result)
                def[@(p.result.valueId)] = p;
            mark(p, NO);
            }
        for (XTIRInsn* n in bb.instructions)
            {
            if ([XTHomingAllocator isCallOpcode:n.opcode])
                return homes;
            if (n.result)
                def[@(n.result.valueId)] = n;
            BOOL ok = n.opcode == XTIROpFAdd || n.opcode == XTIROpFSub || n.opcode == XTIROpFMul || n.opcode == XTIROpFDiv;
            mark(n, ok);
            }
        if (bb.terminator)
            {
            if ([XTHomingAllocator isCallOpcode:bb.terminator.opcode])
                return homes;
            mark(bb.terminator, NO);
            }
        }
    // The high registers this function's vectors already use.
    uint32_t taken = 0;
    for (NSString* r in sVec.allValues)
        {
        if (r.length != 5)
            continue;
        unsigned k = (unsigned)([r characterAtIndex:3] - '0') * 10 + (unsigned)([r characterAtIndex:4] - '0');
        if (k >= 16 && k <= 31)
            taken |= 1u << (k - 16);
        }
    NSMutableDictionary<NSNumber*, NSString*>* out = nil;
    unsigned next = 0;
    for (XTIRValue* v in [fn valuesInPrintOrder])
        {
        if (next >= 16)
            break;
        if (!v || v.type.kind != XTIRTypeKindF32 || homes[@(v.valueId)] || out[@(v.valueId)])
            continue;
        if ([bad containsObject:@(v.valueId)] || ![used containsObject:@(v.valueId)])
            continue;
        XTIRInsn* d = def[@(v.valueId)];
        if (!d || d.opcode != XTIROpConst || d.operands.count < 1 || d.operands[0].kind != XTIROperandKindImmF)
            continue;
        while (next < 16 && (taken & (1u << next)))
            next++;
        if (next >= 16)
            break;
        if (!out)
            out = [homes mutableCopy] ?: [NSMutableDictionary dictionary];
        out[@(v.valueId)] = [NSString stringWithFormat:@"xmm%u", 16 + next];
        next++;
        }
    return out ?: homes;
    }

// The out-of-line half of a retain or release (#636), after the function's last
// block, where the inline half's flags sent it. rax is the object and its count
// has had the operation applied. A count from 0xC0000000 up forwards to an
// owner (an instance held inside another, or an array element), the distance
// back at -8: the operation is undone, rax walks to the outermost owner, and
// the retain or release is done there. A dying count (0, or the dying range) is
// left as the inline code always left it. It joins at .L_arc_N; no label goes
// into the hot path, so the copy propagation reads it as before. rax and rcx
// only. As the port.
+ (void)arcForward:(NSUInteger)n release:(BOOL)release into:(NSMutableString*)out
    {
    NSString* lk = sX86ThreadSafeARC ? @"lock " : @"";
    unsigned long l = (unsigned long)n;
    NSMutableString* stub = [NSMutableString stringWithFormat:@".L_arcf_%lu:\n", l];
    if (!release)
        {
        [stub appendFormat:@"\tcmp\tdword ptr [rax-4], 1\n\tje\t.L_arcu_%lu\n", l];
        [stub appendFormat:@"\tcmp\tdword ptr [rax-4], -1073741824\n\tjb\t.L_arc_%lu\n", l];
        [stub appendFormat:@"\t%@sub\tdword ptr [rax-4], 1\n", lk];
        }
    else
        {
        [stub appendFormat:@"\tcmp\tdword ptr [rax-4], -1\n\tje\t.L_arcu_%lu\n", l];
        [stub appendFormat:@"\tcmp\tdword ptr [rax-4], -1073741825\n\tjb\t.L_arc_%lu\n", l];
        [stub appendFormat:@"\t%@add\tdword ptr [rax-4], 1\n", lk];
        }
    [stub appendFormat:@".L_arcw_%lu:\n\tmov\tecx, dword ptr [rax-8]\n\tsub\trax, rcx\n", l];
    [stub appendFormat:@"\tcmp\tdword ptr [rax-4], -1073741824\n\tjae\t.L_arcw_%lu\n", l];
    if (!release)
        {
        [stub appendFormat:@"\tcmp\tdword ptr [rax-4], 0\n\tje\t.L_arc_%lu\n", l];
        [stub appendFormat:@"\t%@add\tdword ptr [rax-4], 1\n\tjmp\t.L_arc_%lu\n", lk, l];
        [stub appendFormat:@".L_arcu_%lu:\n\t%@sub\tdword ptr [rax-4], 1\n", l, lk];
        }
    else
        {
        if (sX86ThreadSafeARC)
            [stub appendFormat:@"\tmov\tecx, -1\n\tlock xadd\tdword ptr [rax-4], ecx\n\tcmp\tecx, 1\n\tjne\t.L_arc_%lu\n", l];
        else
            [stub appendFormat:@"\tsub\tdword ptr [rax-4], 1\n\tjnz\t.L_arc_%lu\n", l];
        [stub appendFormat:@"\tmov\t%@, rax\n", [self arg0Reg64]];
        [self emitRTCall:@"_xtc_dealloc" into:stub];
        [stub appendFormat:@"\tjmp\t.L_arc_%lu\n", l];
        [stub appendFormat:@".L_arcu_%lu:\n\t%@add\tdword ptr [rax-4], 1\n", l, lk];
        }
    [stub appendFormat:@"\tjmp\t.L_arc_%lu\n", l];
    if (sEdgeStubs)
        [sEdgeStubs appendString:stub];
    else
        {
        [out appendFormat:@"\tjmp\t.L_arcn_%lu\n", l];
        [out appendString:stub];
        [out appendFormat:@".L_arcn_%lu:\n", l];
        }
    }



// A glibc (dynamic) program's class arrays come from an arena at
// 0x10000000-0x70000000 (#636 3b): the small-pointer test becomes an
// arena-or-small test, at no cost, and its stub tells them apart. As the port.
+ (void)setClassArena:(BOOL)on
    {
    sClassArena = on;
    }

// The test before a retain's or release's count (#636 3b), as the port's
// arcSmallTest: below 0x10000 is a sentinel and is skipped; with the arena the
// one compare is against the arena's end, and out of line a sentinel is still
// skipped and an arena pointer goes to the runtime.
+ (void)arcSmallTest:(NSUInteger)n release:(BOOL)release into:(NSMutableString*)out
    {
    if (!sClassArena)
        {
        [out appendFormat:@"\tcmp\trax, 0x10000\n\tjb\t.L_arc_%lu\n", (unsigned long)n];
        return;
        }
    [out appendFormat:@"\tcmp\trax, 0x70000000\n\tjb\t.L_arcs_%lu\n", (unsigned long)n];
    NSMutableString* stub = [NSMutableString stringWithFormat:@".L_arcs_%lu:\n\tcmp\trax, 0x10000\n\tjb\t.L_arc_%lu\n",
                                                              (unsigned long)n, (unsigned long)n];
    if (release)
        {
        [stub appendFormat:@"\tmov\t%@, rax\n", [self arg0Reg64]];
        [self emitRTCall:@"_xtc_release_tagged" into:stub];
        }
    else
        [stub appendString:@"\tcall\t_xtc_retain_tagged_regs\n"];
    [stub appendFormat:@"\tjmp\t.L_arc_%lu\n", (unsigned long)n];
    if (sEdgeStubs)
        [sEdgeStubs appendString:stub];
    }

+ (void)setWin64ABI:(BOOL)win64
    {
    sWin64 = win64;
    }
+ (BOOL)win64
    {
    return sWin64;
    }

// A >8-byte aggregate — the Win64 threshold for by-reference args and hidden-sret
// returns. ≤8-byte aggregates stay by value in a single register / rax.
+ (BOOL)isBigAgg:(XTIRType*)t
    {
    return sWin64 && t && t.kind == XTIRTypeKindAgg && [self aggSize:t.layout] > 8;
    }

// System V: an aggregate over 16 bytes is class MEMORY — returned through a
// hidden pointer in rdi (shifting the GP args right by one), which the callee
// also hands back in rax. ≤16 stays in rax:rdx. Before this predicate the
// backend packed EVERY aggregate into rax:rdx, so a 32-byte struct came back
// with its last 16 bytes never written (hfa_struct_return: r.x fine, r.h junk).
+ (BOOL)isSysVMemRet:(XTIRType*)t
    {
    return !sWin64 && t && t.kind == XTIRTypeKindAgg && [self aggSize:t.layout] > 16;
    }

// Emit an inline N-qword copy from [srcBase+srcDisp] to [dstBase+dstDisp] using
// rax as scratch (the memcpy the by-ref/sret paths need for small structs).
+ (void)copyQwords:(NSUInteger)bytes
           fromReg:(NSString*)srcBase
              disp:(long)srcDisp
             toReg:(NSString*)dstBase
              disp:(long)dstDisp
              into:(NSMutableString*)out
    {
    NSUInteger q = (bytes + 7) / 8;
    for (NSUInteger k = 0; k < q; k++)
        {
        [out appendFormat:@"\tmov\trax, [%@%+ld]\n", srcBase, srcDisp + 8 * (long)k];
        [out appendFormat:@"\tmov\t[%@%+ld], rax\n", dstBase, dstDisp + 8 * (long)k];
        }
    }

// A value is "memory" (a Mem token) if its type is the memory kind — it carries
// ordering, not data, so it gets no slot and no code.

// Intel-syntax reserved words. A user symbol with one of these names is resolved
// against the assembler's register/keyword table BEFORE the symbol table, so
// `[rip+flags]` parses as a register and the whole operand is rejected ("invalid
// base+index expression"). Found via the `sieve` fixture, whose sieve array is
// named `flags` — it failed to assemble at all on x86_64. Parenthesising is NOT a
// reliable escape (Apple clang 17 accepts `[rip+(flags)]`, the Homebrew clang 22
// in /opt/clang/linux does not), so mangle the NAME instead — at its definition
// and at every reference, so they always agree. Only collisions are renamed, so C
// ABI names (write/snprintf/…) are untouched.
+ (NSString*)safeSym:(NSString*)n
    {
    if (!n.length)
        return n;
    static NSSet<NSString*>* R;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      NSMutableSet* s = [NSMutableSet setWithArray:@[ @"flags", @"eflags", @"rflags",
                                                      @"ip", @"eip", @"rip", @"cs", @"ds", @"es", @"fs", @"gs", @"ss", @"st",
                                                      @"byte", @"word", @"dword", @"qword", @"xmmword", @"ptr", @"offset",
                                                      @"short", @"near", @"far", @"flat",
                                                      // Intel-syntax OPERATORS: `call eq` reads as the
                                                      // operator, not the symbol (bug 589).
                                                      @"eq", @"ne", @"lt", @"le", @"gt", @"ge", @"mod",
                                                      @"shl", @"shr", @"and", @"or", @"xor", @"not" ]];
      for (NSString* x in @[ @"a", @"b", @"c", @"d" ])
          {
          [s addObject:[x stringByAppendingString:@"l"]];
          [s addObject:[x stringByAppendingString:@"h"]];
          [s addObject:[x stringByAppendingString:@"x"]];
          [s addObject:[NSString stringWithFormat:@"e%@x", x]];
          [s addObject:[NSString stringWithFormat:@"r%@x", x]];
          }
      for (NSString* x in @[ @"si", @"di", @"sp", @"bp" ])
          {
          [s addObject:x];
          [s addObject:[@"e" stringByAppendingString:x]];
          [s addObject:[@"r" stringByAppendingString:x]];
          [s addObject:[x stringByAppendingString:@"l"]];
          }
      for (int i = 0; i < 16; i++)
          {
          [s addObject:[NSString stringWithFormat:@"r%d", i]];
          [s addObject:[NSString stringWithFormat:@"r%dd", i]];
          [s addObject:[NSString stringWithFormat:@"r%dw", i]];
          [s addObject:[NSString stringWithFormat:@"r%db", i]];
          [s addObject:[NSString stringWithFormat:@"xmm%d", i]];
          }
      R = s;
    });
    return [R containsObject:[n lowercaseString]] ? [n stringByAppendingString:@"$x"] : n;
    }

// An unsigned integer, zero-extended into rax, to a float in xmm0.
// cvtsi2* reads a SIGNED register. Narrower than 64 bits, the zero-extended
// value is a non-negative i64 (read as an i32, a u32 of 3000000000 was
// -1294967296). A u64 with its top bit set is halved, the dropped bit kept as
// a sticky bit so the one rounding is still to nearest, converted and doubled;
// the doubling is added through a mask, so there is no branch.
+ (NSString*)uintToFpText:(NSString*)sfx width:(NSUInteger)w
    {
    if (w < 8)
        return [NSString stringWithFormat:@"\txorps\txmm0, xmm0\n\tcvtsi2%@\txmm0, rax\n", sfx];
    return [NSString stringWithFormat:
                         @"\tmov\trcx, rax\n\tshr\trcx, 1\n\tmov\tedx, eax\n\tand\tedx, 1\n"
                          "\tor\trcx, rdx\n\ttest\trax, rax\n\tcmovns\trcx, rax\n"
                          "\txorps\txmm0, xmm0\n\tcvtsi2%@\txmm0, rcx\n\tsar\trax, 63\n\tmovq\txmm1, rax\n"
                          "\tandps\txmm1, xmm0\n\tadd%@\txmm0, xmm1\n",
                         sfx, sfx];
    }

// A float in xmm0 to an integer in rax (LANGUAGE-SPEC §3.1: a NaN or a value
// out of the destination's range is 0). cvtt* converts to a SIGNED integer and
// gives the "integer indefinite" INT_MIN for anything it cannot represent.
//
//   narrower than 64 bits  convert at 64 bits and keep the result only when
//                          the destination holds it, as arm64 does. The
//                          32-bit form took every u32 from 2^31 up to 0, and
//                          an i8 or u8 kept the low byte of 300.
//   i64                    the indefinite value is 0, except for -2^63
//                          itself, which it also spells.
//   u64                    a value from 2^63 up is converted less 2^63 and
//                          the top bit put back; a negative one is 0.
//
// Clobbers rcx, rdx and xmm1; xmm0 is the scratch copy of the operand (narrower
// than 64 bits it is read from `src`, its own home, and not written). NOT r11:
// the allocator homes values there, and a u64 conversion that put 2^63 in it
// overwrote the previous unrolled copy's result (`btc` flips the bit instead).
+ (NSString*)fpToIntText:(NSString*)sfx signed:(BOOL)sgn width:(NSUInteger)rw from:(NSString*)src label:(NSString*)lab
    {
    // An out-of-range conversion saturates to the type's end, and NaN gives
    // 0 (owner, 2026-12-01). The value is in xmm0. cvtt* gives one
    // "indefinite" value (-2^63) for NaN and for anything out of its range:
    // the fix-ups test the value itself. As the port.
    BOOL d = [sfx isEqualToString:@"sd"];
    NSMutableString* o = [NSMutableString string];
    if (rw < 8)
        {
        // Narrower than 64 bits: converted at 64 bits (exact below 2^63), and
        // kept when its low bits, extended back, are the whole value, as
        // 1.0.3 tested it. Otherwise (out of the type's range, or the
        // indefinite value cvtt* gives for NaN and |x| >= 2^63) the type's end
        // on the value's side, or 0 for NaN, off the hot path. `lab` names
        // the join label. As the port.
        long long hi = sgn ? (rw == 1 ? 127LL : rw == 2 ? 32767LL : 2147483647LL)
                           : (rw == 1 ? 255LL : rw == 2 ? 65535LL : 4294967295LL);
        long long lo = sgn ? (rw == 1 ? -128LL : rw == 2 ? -32768LL : -2147483648LL) : 0LL;
        [o appendFormat:@"\tcvtt%@2si\trax, xmm0\n", sfx];
        if (sgn)
            [o appendString:rw == 1 ? @"\tmovsx\trcx, al\n" : rw == 2 ? @"\tmovsx\trcx, ax\n" : @"\tmovsxd\trcx, eax\n"];
        else
            [o appendString:rw == 1 ? @"\tmovzx\tecx, al\n" : rw == 2 ? @"\tmovzx\tecx, ax\n" : @"\tmov\tecx, eax\n"];
        [o appendFormat:@"\tcmp\trax, rcx\n\tje\t%@\n", lab];
        [o appendFormat:@"\txorps\txmm1, xmm1\n\tucomi%@\txmm0, xmm1\n\tmov\trax, %lld\n", sfx, lo];
        [o appendFormat:(hi > 2147483647LL ? @"\tmov\tecx, %lld\n" : @"\tmov\trcx, %lld\n"), hi];
        [o appendFormat:@"\tcmova\trax, rcx\n\tmov\tecx, 0\n\tcmovp\trax, rcx\n%@:\n", lab];
        return o;
        }
    // 2^63 in the source's format, into xmm1.
    if (d)
        [o appendString:@"\tmovabs\trcx, 0x43E0000000000000\n\tmovq\txmm1, rcx\n"];
    else
        [o appendString:@"\tmov\tecx, 0x5F000000\n\tmovd\txmm1, ecx\n"];
    if (sgn)
        {
        // -2^63 and below are the indefinite value already; 2^63 and up the
        // maximum; NaN 0.
        [o appendFormat:@"\tcvtt%@2si\trax, xmm0\n", sfx];
        [o appendFormat:@"\tucomi%@\txmm0, xmm1\n\tmovabs\trcx, 0x7FFFFFFFFFFFFFFF\n\tcmovae\trax, rcx\n", sfx];
        [o appendFormat:@"\txor\tecx, ecx\n\tucomi%@\txmm0, xmm0\n\tcmovp\trax, rcx\n", sfx];
        return o;
        }
    // u64: below 2^63 directly (a negative or NaN gives the indefinite value,
    // negative: 0); from 2^63 less 2^63, with the top bit set again; 2^64 and
    // up the maximum.
    [o appendFormat:@"\tucomi%@\txmm0, xmm1\n\tsetae\tdl\n", sfx];
    [o appendFormat:@"\tcvtt%@2si\trax, xmm0\n", sfx];
    [o appendString:@"\txor\tecx, ecx\n\ttest\trax, rax\n\tcmovs\trax, rcx\n"];
    [o appendFormat:@"\tsub%@\txmm0, xmm1\n\tcvtt%@2si\trcx, xmm0\n", sfx, sfx];
    [o appendString:@"\tbtc\trcx, 63\n"
                     "\ttest\tdl, dl\n\tcmovne\trax, rcx\n"];
    [o appendFormat:@"\tucomi%@\txmm0, xmm1\n\tmov\trcx, -1\n\tcmovae\trax, rcx\n", sfx];
    return o;
    }

+ (BOOL)isMem:(XTIRValue*)v
    {
    return v.type && v.type.kind == XTIRTypeKindMemory;
    }

// Byte width of a value for slot load/store. Scalars use their type width; a
// pointer is the IR heap-pointer width (handled natively in a later milestone) —
// clamp everything to [1,8].
+ (NSUInteger)widthOf:(XTIRValue*)v
    {
    NSUInteger w = v.type ? v.type.byteWidth : 8;
    if (w == 0)
        w = 8;
    if (w > 8)
        w = 8;
    return w;
    }

// The width a branch or select condition is tested at: 8 for a pointer or a
// 64-bit integer, else 4. A condition is true when ANY of its bits is set, so
// `test eax, eax` read an i64 of 1 << 32, or a pointer whose low 32 bits are
// zero, as false (bug 293).
+ (NSUInteger)condWidth:(XTIROperand*)op fn:(XTIRFunction*)fn
    {
    if (op.kind == XTIROperandKindUse)
        {
        XTIRValue* v = fn.values[@(op.valueId)];
        return (v && [self widthOf:v] >= 8) ? 8 : 4;
        }
    if (op.kind == XTIROperandKindImmI && op.type)
        return (op.type.kind == XTIRTypeKindPtr || op.type.byteWidth >= 8) ? 8 : 4;
    return 4;
    }

// Sub-register name for one of the scratch bases a/c/d at a given byte width.
+ (NSString*)reg:(char)base width:(NSUInteger)w
    {
    switch (base)
        {
    case 'a':
        return w == 1 ? @"al" : w == 2 ? @"ax"
                            : w == 4   ? @"eax"
                                       : @"rax";
    case 'c':
        return w == 1 ? @"cl" : w == 2 ? @"cx"
                            : w == 4   ? @"ecx"
                                       : @"rcx";
    case 'd':
        return w == 1 ? @"dl" : w == 2 ? @"dx"
                            : w == 4   ? @"edx"
                                       : @"rdx";
        }
    return @"rax";
    }

// Width-view of a named 64-bit home register. rbx has legacy 8/16/32 names;
// r12-r15 use the b/w/d suffix.
+ (NSString*)regView:(NSString*)r64 width:(NSUInteger)w
    {
    // The r8-r15 names take a width SUFFIX (r8d/r8w/r8b); the eight legacy
    // registers each spell their views differently, and rsi/rdi/rbp/rsp have no
    // 8-bit view at all before REX (sil/dil/bpl/spl). A table beats three
    // special cases: `rdid` was accepted by nothing and the in-house assembler
    // refused it loudly the moment rdi entered a register pool.
    static NSDictionary<NSString*, NSArray<NSString*>*>* views = nil;
    if (!views)
        views = @{ @"rax" : @[ @"al",  @"ax",  @"eax",  @"rax" ],
                   @"rbx" : @[ @"bl",  @"bx",  @"ebx",  @"rbx" ],
                   @"rcx" : @[ @"cl",  @"cx",  @"ecx",  @"rcx" ],
                   @"rdx" : @[ @"dl",  @"dx",  @"edx",  @"rdx" ],
                   @"rsi" : @[ @"sil", @"si",  @"esi",  @"rsi" ],
                   @"rdi" : @[ @"dil", @"di",  @"edi",  @"rdi" ],
                   @"rbp" : @[ @"bpl", @"bp",  @"ebp",  @"rbp" ],
                   @"rsp" : @[ @"spl", @"sp",  @"esp",  @"rsp" ] };
    NSArray<NSString*>* v = views[r64];
    if (v)
        return v[w == 1 ? 0 : w == 2 ? 1 : w == 4 ? 2 : 3];
    return [r64 stringByAppendingString:(w == 1 ? @"b" : w == 2 ? @"w"
                                                     : w == 4   ? @"d"
                                                                : @"")];
    }

+ (NSString*)sizeKw:(NSUInteger)w
    {
    return w == 1 ? @"byte ptr" : w == 2 ? @"word ptr"
                              : w == 4   ? @"dword ptr"
                                         : @"qword ptr";
    }

// Native width of an aggregate FIELD. The shared XTIRLayout sizes fields with the
// front-end's AST/Atari widths (pointer = 2 bytes), but x86-64 uses 64-bit host
// pointers — storing one into a 2-byte ivar slot truncates it and clobbers the next
// field. So the backend owns its own field widths: pointer = 8, F64 = 8, F32 = 4,
// integers natural, Agg recursive. (Mirrors XTArm64Backend arm64FieldWidth.)
+ (NSUInteger)fieldWidth:(XTIRType*)t
    {
    if (!t)
        return 0;
    switch (t.kind)
        {
    case XTIRTypeKindPtr:
        return 8; // host pointer
    case XTIRTypeKindF64:
        return 8;
    case XTIRTypeKindF32:
        return 4;
    case XTIRTypeKindI32:
    case XTIRTypeKindU32:
        return 4;
    // 8 even where the ARITHMETIC is not implemented yet. The width is a
    // layout contract — a struct's IR offsets are the front-end widths
    // summed, and the back end reads them with its own — so a disagreement
    // does not surface as "unsupported", it surfaces as a wrong address in
    // optimised code. Unsupported OPERATIONS are rejected per-op instead.
    case XTIRTypeKindI64:
    case XTIRTypeKindU64:
        return 8;
    case XTIRTypeKindI16:
    case XTIRTypeKindU16:
        return 2;
    case XTIRTypeKindI8:
    case XTIRTypeKindU8:
    case XTIRTypeKindBool:
        return 1;
    case XTIRTypeKindAgg:
        return [self aggSize:t.layout];
    default:
        return 0; // Void / Memory
        }
    }

// Native total size of an aggregate (sum of its fields' native widths); never below
// the declared layout.size (a field-less byte buffer carries its count there).
+ (NSUInteger)aggSize:(XTIRLayout*)layout
    {
    if (!layout)
        return 0;
    if (layout.isArray)
        return MAX((NSUInteger)layout.elementCount64 * [self fieldWidth:layout.elementType], (NSUInteger)layout.size64);
    NSUInteger total = 0;
    for (XTIRLayoutField* f in layout.fields)
        total += [self fieldWidth:f.type];
    if (total < layout.size64)
        total = (NSUInteger)layout.size64;
    return total;
    }

// Native byte offset of field `idx` — the RECORDED layout offset. The front
// end lays fields out once (per-target field-alignment cap, blewit #5) and
// every backend reads the same offsets; widths still must match the FE's
// (type-width invariant) or loads/stores are mis-sized.
+ (NSUInteger)fieldOffset:(XTIRLayout*)layout index:(NSUInteger)idx
    {
    if (idx >= layout.fields.count)
        return [self aggSize:layout];
    return layout.fields[idx].byteOffset;
    }

// Frame bytes for a value's slot: the full native type size (aggregates get their
// whole footprint via the recomputed aggSize so AddrOf of a pinned local addresses
// real storage), rounded to 8.
+ (NSUInteger)slotSizeOf:(XTIRValue*)v
    {
    NSUInteger w = (v.type && v.type.kind == XTIRTypeKindAgg) ? [self aggSize:v.type.layout]
                                                              : (v.type ? v.type.byteWidth : 8);
    if (w < 8)
        w = 8;
    return (w + 7) & ~(NSUInteger)7;
    }

// Load an operand ZERO-EXTENDED into base reg's 64-bit view — for addresses and
// array indices, where the full 64-bit register must be a clean value.
// Is this IR scalar kind signed? An index of a signed type must be SIGN-extended
// to 64 bits before it scales into an address — zero-extending it turns a
// negative index into a huge positive one.
+ (BOOL)isSignedKind:(XTIRTypeKind)k
    {
    return k == XTIRTypeKindI8 || k == XTIRTypeKindI16 || k == XTIRTypeKindI32;
    }

// Load an element index into `base`, extended to 64 bits by its own signedness.
// `u16@ p = &a[3]; @(p - (i16)2) = v;` lowers to an element address with a
// signed 16-bit index of -2; zero-extending it made that 65534 and the store
// landed 128KB past the array. arm64 got this right, so it only ever showed up
// on x86-64.
+ (void)loadIndex:(XTIROperand*)op into:(char)base fn:(XTIRFunction*)fn
             slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
              out:(NSMutableString*)out
    {
    if (op.kind != XTIROperandKindUse)
        {
        [self loadZX:op into:base fn:fn slot:slot out:out];
        return;
        }
    XTIRValue* v = fn.values[@(op.valueId)];
    NSUInteger w = v ? [self fieldWidth:v.type] : 0;
    if (!v || w == 0 || w >= 8 || ![self isSignedKind:v.type.kind])
        {
        [self loadZX:op into:base fn:fn slot:slot out:out];
        return;
        }
    NSString* r64 = [self reg:base width:8];
    NSString* home = sHome[@(op.valueId)];
    // 32->64 is spelled movsxd, not movsx — a distinct opcode (0x63). Getting
    // this wrong is not a syntax nit: `movsx r64, r32` assembles as sign-extend
    // from a BYTE on anything that accepts it, and clang rejects it outright.
    if (home)
        {
        [out appendFormat:@"\t%@\t%@, %@\n", w == 4 ? @"movsxd" : @"movsx",
                          r64, [self regView:home width:w]];
        return;
        }
    NSNumber* sl = slot[@(op.valueId)];
    if (!sl)
        {
        [out appendFormat:@"\txor\t%@, %@\n", r64, r64];
        return;
        }
    // movsxd is the 32->64 spelling; movsx covers 8/16->64.
    if (w == 4)
        [out appendFormat:@"\tmovsxd\t%@, dword ptr [rbp-%@]\n", r64, sl];
    else
        [out appendFormat:@"\tmovsx\t%@, %@ [rbp-%@]\n", r64, [self sizeKw:w], sl];
    }

+ (void)loadZX:(XTIROperand*)op into:(char)base fn:(XTIRFunction*)fn
          slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
           out:(NSMutableString*)out
    {
    NSString *r32 = [self reg:base width:4], *r64 = [self reg:base width:8];
    if (op.kind == XTIROperandKindImmI)
        {
        [out appendFormat:@"\tmov\t%@, %lld\n", r64, (long long)op.intValue];
        return;
        }
    if (op.kind == XTIROperandKindUse)
        {
        XTIRValue* v = fn.values[@(op.valueId)];
        NSNumber* s = slot[@(op.valueId)];
        NSUInteger w = v ? [self widthOf:v] : 4;
        NSString* home = sHome[@(op.valueId)];
        // homed → zero-extend from the register
        if (home)
            {
            if (w >= 8)
                [self movFromHome:home width:8 into:r64 out:out];
            else if (w == 4)
                [self movFromHome:home width:4 into:r32 out:out];
            else
                [out appendFormat:@"\tmovzx\t%@, %@\n", r32, [self regView:home width:w]];
            return;
            }
        if (!s)
            {
            [out appendFormat:@"\txor\t%@, %@\n", r64, r64];
            return;
            }
        if (w >= 8)
            [out appendFormat:@"\tmov\t%@, [rbp-%@]\n", r64, s];
        else if (w == 4)
            [out appendFormat:@"\tmov\t%@, [rbp-%@]\n", r32, s]; // zero-extends
        else
            [out appendFormat:@"\tmovzx\t%@, %@ [rbp-%@]\n", r32, [self sizeKw:w], s];
        return;
        }
    [out appendFormat:@"\txor\t%@, %@\n", r64, r64];
    }

+ (NSString*)blockLabel:(XTIRBlock*)b fn:(XTIRFunction*)fn
    {
    return [NSString stringWithFormat:@".L_%@_%@", fn.name, b.name ?: @"b"];
    }

// Load an operand EXTENDED (sign or zero) to compare width w — so cmp at width w
// never sees stale high bits from a narrow load.
+ (void)loadExt:(XTIROperand*)op into:(char)base signed:(BOOL)sg width:(NSUInteger)w
             fn:(XTIRFunction*)fn
           slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
            out:(NSMutableString*)out
    {
    NSString* rw = [self reg:base width:w];
    if (op.kind == XTIROperandKindImmI)
        {
        [out appendFormat:@"\tmov\t%@, %lld\n", rw, (long long)op.intValue];
        return;
        }
    if (op.kind == XTIROperandKindUse)
        {
        XTIRValue* v = fn.values[@(op.valueId)];
        NSNumber* s = slot[@(op.valueId)];
        NSUInteger nat = v ? [self widthOf:v] : w;
        NSString* home = sHome[@(op.valueId)];
        // 32→64 has its own spellings and neither is `movsx`/`movzx`: signed is
        // `movsxd` (a distinct opcode), and unsigned is a plain 32-bit `mov`,
        // because writing a 32-bit register zero-extends into the full 64.
        // `movsx rax, ebx` is not a syntax nit — the assembler rejects it, and
        // it only became reachable once a 32-bit value could widen to i64.
        BOOL w32to64 = (nat == 4 && w == 8);
        // homed → extend from the register
        if (home)
            {
            if (nat >= w)
                [self movFromHome:home width:w into:rw out:out];
            else if (w32to64)
                [out appendFormat:@"\t%@\t%@, %@\n", sg ? @"movsxd" : @"mov",
                                  sg ? rw : [self reg:base width:4], [self regView:home width:4]];
            else
                [out appendFormat:@"\t%@\t%@, %@\n", sg ? @"movsx" : @"movzx", rw, [self regView:home width:nat]];
            return;
            }
        if (!s)
            {
            [out appendFormat:@"\txor\t%@, %@\n", rw, rw];
            return;
            }
        if (nat >= w)
            [out appendFormat:@"\tmov\t%@, [rbp-%@]\n", rw, s];
        else if (w32to64)
            [out appendFormat:@"\t%@\t%@, dword ptr [rbp-%@]\n", sg ? @"movsxd" : @"mov",
                              sg ? rw : [self reg:base width:4], s];
        else
            [out appendFormat:@"\t%@\t%@, %@ [rbp-%@]\n", sg ? @"movsx" : @"movzx", rw, [self sizeKw:nat], s];
        return;
        }
    [out appendFormat:@"\txor\t%@, %@\n", rw, rw];
    }

// Block-copy `size` bytes between a pointer in `ptrReg` and a frame slot (byte 0 at
// [rbp-slotOff]). toSlot: [ptrReg] → slot; else slot → [ptrReg]. Uses rcx as scratch.
+ (void)copyAgg:(NSUInteger)size ptr:(NSString*)ptrReg slot:(NSInteger)slotOff
         toSlot:(BOOL)toSlot
            out:(NSMutableString*)out
    {
    NSUInteger o = 0;
    while (o < size)
        {
        NSUInteger c = (size - o >= 8) ? 8 : (size - o >= 4) ? 4
                                         : (size - o >= 2)   ? 2
                                                             : 1;
        NSString* r = [self reg:'c' width:c];
        NSString* mem = [NSString stringWithFormat:@"[%@+%lu]", ptrReg, (unsigned long)o];
        NSString* frm = [NSString stringWithFormat:@"[rbp-%ld]", (long)(slotOff - (NSInteger)o)];
        NSString *src = toSlot ? mem : frm, *dst = toSlot ? frm : mem;
        [out appendFormat:@"\tmov\t%@, %@\n\tmov\t%@, %@\n", r, src, dst, r]; // load src→r, store r→dst
        o += c;
        }
    }

// System V returns a ≤16-byte struct in rax:rdx. Pack the aggregate's slot into
// those registers (return side) / unpack them into the result slot (call side).
// A >16-byte aggregate never reaches here: it is MEMORY class and travels
// through the hidden sret pointer (isSysVMemRet). arm64 still has the old gap
// for a >16-byte NON-HFA return (no fixture exercises it).
+ (void)aggToRetRegs:(XTIRValue*)v slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                 out:(NSMutableString*)out
    {
    NSNumber* s = slot[@(v.valueId)];
    if (!s)
        return;
    NSInteger off = s.integerValue;
    [out appendFormat:@"\tmov\trax, [rbp-%ld]\n", (long)off];
    // Win64 returns >8-byte aggregates via the hidden sret pointer, so anything
    // reaching here is ≤8 and lives entirely in rax. System V uses rax:rdx ≤16.
    if (!sWin64 && [self aggSize:v.type.layout] > 8)
        [out appendFormat:@"\tmov\trdx, [rbp-%ld]\n", (long)(off - 8)];
    }
+ (void)aggFromRetRegs:(XTIRValue*)res slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                   out:(NSMutableString*)out
    {
    NSNumber* s = slot[@(res.valueId)];
    if (!s)
        return;
    NSInteger off = s.integerValue;
    [out appendFormat:@"\tmov\t[rbp-%ld], rax\n", (long)off];
    if (!sWin64 && [self aggSize:res.type.layout] > 8)
        [out appendFormat:@"\tmov\t[rbp-%ld], rdx\n", (long)(off - 8)];
    }

+ (BOOL)isFloatKind:(XTIRTypeKind)k
    {
    return k == XTIRTypeKindF32 || k == XTIRTypeKindF64;
    }
+ (BOOL)isFloatVal:(XTIRValue*)v
    {
    return v.type && [self isFloatKind:v.type.kind];
    }

// movss/movsd a float value (from its slot) into an xmm register.
+ (void)loadF:(XTIROperand*)op into:(NSString*)xmm fn:(XTIRFunction*)fn
         slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
          out:(NSMutableString*)out
    {
    if (op.kind != XTIROperandKindUse)
        {
        [out appendFormat:@"\txorps\t%@, %@\n", xmm, xmm];
        return;
        }
    XTIRValue* v = fn.values[@(op.valueId)];
    NSNumber* s = slot[@(op.valueId)];
    BOOL d = v && v.type.kind == XTIRTypeKindF64;
    // A HOMED float never has its slot written, so reading the slot here would
    // read whatever was in it before the value was homed.
    NSString* fhome = sHome[@(op.valueId)];
    if (fhome && [self isXmmHome:fhome])
        {
        if (![fhome isEqualToString:xmm])
            [out appendFormat:@"\tmovaps\t%@, %@\n", xmm, fhome];
        return;
        }
    // A +0.0 constant is made, not read back from its slot: xorps is a zeroing
    // idiom the core retires without a load (C perlin's `0.0f - u`, #24).
    if (s && ![sFZero containsObject:@(op.valueId)])
        [out appendFormat:@"\tmov%@\t%@, [rbp-%@]\n", d ? @"sd" : @"ss", xmm, s];
    else
        [out appendFormat:@"\txorps\t%@, %@\n", xmm, xmm];
    }

+ (void)storeF:(NSString*)xmm into:(XTIRValue*)res
          slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
           out:(NSMutableString*)out
    {
    if (!res)
        return;
    NSString* fhome = sHome[@(res.valueId)];
    if (fhome && [self isXmmHome:fhome])
        {
        if (![fhome isEqualToString:xmm])
            [out appendFormat:@"\tmovaps\t%@, %@\n", fhome, xmm];
        return;
        }
    NSNumber* s = slot[@(res.valueId)];
    if (!s)
        return;
    [out appendFormat:@"\tmov%@\t[rbp-%@], %@\n", res.type.kind == XTIRTypeKindF64 ? @"sd" : @"ss", s, xmm];
    }

// ── float destination / source selection ────────────────────────────────────
//
// Every float op used to stage through the xmm0/xmm1 scratch pair even when
// both operands were already homed, so float_math's inner loop ran
//
//     movaps xmm0, xmm9 ; movaps xmm1, xmm10 ; mulss xmm0, xmm1
//     movaps xmm9, xmm0 ; movaps xmm0, xmm9  ; cvtss2sd xmm0, xmm0 ...
//
// — 35 register-to-register movaps around 8 arithmetic instructions, where
// arm64 emits the same source with none. Emitting straight into the result's
// home register collapses that; `loadF` into a register the value already
// occupies emits nothing, and `storeF` back out of it likewise.
//
// The one hazard is a two-operand form whose destination is ALSO where the
// second operand lives: writing the first operand there destroys the second
// before it is read. That case falls back to the scratch register.
+ (NSString*)fdstFor:(XTIRValue*)res clobbering:(XTIROperand*)other
                  as:(XTIROperand*)first
    {
    NSString* h = res ? sHome[@(res.valueId)] : nil;
    if (!h || ![self isXmmHome:h])
        return @"xmm0";
    if (other && other.kind == XTIROperandKindUse)
        {
        // Same VALUE in both operands (x*x) is safe: the read happens from the
        // destination, which still holds it.
        BOOL sameValue = first && first.kind == XTIROperandKindUse &&
                         first.valueId == other.valueId;
        NSString* oh = sHome[@(other.valueId)];
        if (!sameValue && oh && [self isXmmHome:oh] && [oh isEqualToString:h])
            return @"xmm0";
        }
    return h;
    }

// A float value's own home register when it has one, else the xmm0 scratch.
// Used by Store, where xmm0 is free (unlike a binary op, whose first operand
// may already be sitting there).
+ (NSString*)fsrcForStore:(XTIROperand*)op fn:(XTIRFunction*)fn
                     slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                      out:(NSMutableString*)out
    {
    if (op && op.kind == XTIROperandKindUse)
        {
        NSString* h = sHome[@(op.valueId)];
        if (h && [self isXmmHome:h])
            return h;
        }
    [self loadF:op into:@"xmm0" fn:fn slot:slot out:out];
    return @"xmm0";
    }

// The second operand's own home register when it has one — no copy needed —
// otherwise load it into the xmm1 scratch and use that.
+ (NSString*)fsrcFor:(XTIROperand*)op fn:(XTIRFunction*)fn
                slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                 out:(NSMutableString*)out
    {
    if (op && op.kind == XTIROperandKindUse)
        {
        NSString* h = sHome[@(op.valueId)];
        if (h && [self isXmmHome:h])
            return h;
        }
    [self loadF:op into:@"xmm1" fn:fn slot:slot out:out];
    return @"xmm1";
    }

// ── operand → scratch base register ─────────────────────────────────────────
// Loads an operand (an SSA value in its slot, or an immediate) into base reg
// `base` (a/c/d) at the operand's width. Returns nothing; the caller knows base.
+ (void)load:(XTIROperand*)op into:(char)base fn:(XTIRFunction*)fn
        slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
         out:(NSMutableString*)out
    {
    if (op.kind == XTIROperandKindImmI)
        {
        [out appendFormat:@"\tmov\t%@, %lld\n", [self reg:base width:8], (long long)op.intValue];
        return;
        }
    if (op.kind == XTIROperandKindUse)
        {
        XTIRValue* v = fn.values[@(op.valueId)];
        NSNumber* s = slot[@(op.valueId)];
        NSUInteger w = v ? [self widthOf:v] : 8;
        NSString* home = sHome[@(op.valueId)];
        // homed → read the register
        if (home)
            {
            [self movFromHome:home width:w into:[self reg:base width:w] out:out];
            }
        else if (s)
            {
            // Zero/garbage-free load: a sub-8 mov leaves high bits as-is, so use
            // the natural-width reg view; callers that need a wider result extend.
            [out appendFormat:@"\tmov\t%@, [rbp-%@]\n", [self reg:base width:w], s];
            }
        else
            {
            [out appendFormat:@"\txor\t%@, %@\n", [self reg:base width:8], [self reg:base width:8]];
            }
        return;
        }
    // Sym / other — not handled at milestone 1; zero it so the asm stays valid.
    [out appendFormat:@"\txor\t%@, %@\n", [self reg:base width:8], [self reg:base width:8]];
    }

// store scratch base `base` into value `res` — its home register (single-write)
// or, un-homed, its slot at res's width.
+ (void)store:(char)base into:(XTIRValue*)res
         slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
          out:(NSMutableString*)out
    {
    if (!res)
        return;
    NSUInteger w = [self widthOf:res];
    // Dual-write: mirror into the home register AND keep the slot valid — several
    // opcode handlers (call-arg marshalling, casts) read operand slots directly,
    // so single-write is unsafe without auditing every one.
    NSString* home = sHome[@(res.valueId)];
    if (home)
        {
        [self movIntoHome:home width:w from:[self reg:base width:w] out:out];
        return;
        }
    NSNumber* s = slot[@(res.valueId)];
    if (!s)
        return;
    [out appendFormat:@"\tmov\t[rbp-%@], %@\n", s, [self reg:base width:w]];
    }

// Memory-operand string for a folded ElementAddr/FieldAddr `ea`: `[base + idx*s]`
// or `[base + off]`. A homed pointer base is used directly (64-bit valid); an
// unhomed base is zero-extended into rax. The INDEX is ALWAYS zero-extended into
// rcx (a memory operand uses the full 64-bit index, so dirty high bits from a
// homed 32-bit index would corrupt the address). Base loads first, then index.
// The memory operand a Load reads: its folded address, a homed pointer as it
// is, or the pointer loaded into rax.
+ (NSString*)loadMemOp:(XTIRInsn*)ld fn:(XTIRFunction*)fn
                  slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                   out:(NSMutableString*)out
    {
    XTIROperand* p = ld.operands[0];
    XTIRInsn* fea = p.kind == XTIROperandKindUse ? sFold[@(p.valueId)] : nil;
    if (fea && fea.opcode != XTIROpLoad)
        return [self foldedMemOp:fea fn:fn slot:slot out:out];
    NSString* ph = p.kind == XTIROperandKindUse ? sHome[@(p.valueId)] : nil;
    if (ph && ![self isXmmHome:ph])
        return [NSString stringWithFormat:@"[%@]", [self regView:ph width:8]];
    [self loadZX:p into:'a' fn:fn slot:slot out:out];
    return @"[rax]";
    }

+ (NSString*)foldedMemOp:(XTIRInsn*)ea fn:(XTIRFunction*)fn
                    slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                     out:(NSMutableString*)out
    {
    XTIROperand* bop = ea.operands[0];
    NSString* bhome = (bop.kind == XTIROperandKindUse) ? sHome[@(bop.valueId)] : nil;
    NSString* baseReg;
    if (bhome)
        baseReg = [self regView:bhome width:8];
    else
        {
        [self loadZX:bop into:'a' fn:fn slot:slot out:out];
        baseReg = @"rax";
        }

    XTIRValue* base = (bop.kind == XTIROperandKindUse) ? fn.values[@(bop.valueId)] : nil;
    XTIRType* pte = base ? base.type.pointeeType : nil;
    if (ea.opcode == XTIROpFieldAddr)
        {
        NSUInteger off = 0;
        if (pte && pte.kind == XTIRTypeKindAgg && pte.layout && ea.operands[1].kind == XTIROperandKindImmI)
            {
            NSUInteger idx = (NSUInteger)ea.operands[1].intValue;
            if (idx < pte.layout.fields.count)
                off = [self fieldOffset:pte.layout index:idx];
            }
        return off ? [NSString stringWithFormat:@"[%@ + %lu]", baseReg, (unsigned long)off]
                   : [NSString stringWithFormat:@"[%@]", baseReg];
        }
    NSUInteger stride = pte ? [self fieldWidth:pte] : 1;
    if (stride == 0)
        stride = 1;

    // A HOMED UNSIGNED 32-bit index can be the index register directly, with no
    // staging mov: on x86-64 every write to a 32-bit register zero-extends into
    // its 64-bit half, so a home last written as `mov r12d, …` / `add r12d, 1`
    // already has clean upper bits — exactly the property the rcx zero-extend
    // was there to establish. That mov sat in the hot loop of every indexed
    // access (`mov ecx, r12d` then `[rbx + rcx*4]`, where `[rbx + r12*4]`
    // encodes identically).
    //
    // ONLY unsigned, and only width 4. A signed narrow index must still go
    // through loadIndex's movsxd: a negative i32 homed by a 32-bit write reads
    // as a huge POSITIVE 64-bit index, which addresses far outside the object
    // rather than before it.
    NSString* idxReg = nil;
    XTIROperand* iop = ea.operands[1];
    // A CONSTANT index is a displacement, as the standalone ElementAddr already
    // makes it. It went through `mov rcx, K` and a scaled index register: two
    // instructions in every unrolled copy of a loop (`a[i+2]` after unrolling
    // is `ElementAddr p, 2`).
    if (iop.kind == XTIROperandKindImmI)
        {
        long long disp = (long long)iop.intValue * (long long)stride;
        return disp ? [NSString stringWithFormat:@"[%@%+lld]", baseReg, disp]
                    : [NSString stringWithFormat:@"[%@]", baseReg];
        }
    // A ZExt left unemitted (sZxIdx): its 32-bit source, zero-extended by the
    // write that made it, or by the 32-bit load from its slot.
    XTIRInsn* zx = iop.kind == XTIROperandKindUse ? sZxIdx[@(iop.valueId)] : nil;
    if (zx)
        {
        NSString* zh = sHome[@(zx.operands[0].valueId)];
        if (zh && ![self isXmmHome:zh])
            idxReg = [self regView:zh width:8];
        else
            {
            [self loadZX:zx.operands[0] into:'c' fn:fn slot:slot out:out];
            idxReg = @"rcx";
            }
        }
    else if (iop.kind == XTIROperandKindUse)
        {
        XTIRValue* iv = fn.values[@(iop.valueId)];
        NSString* ihome = sHome[@(iop.valueId)];
        NSUInteger iw = iv ? [self fieldWidth:iv.type] : 0;
        if (ihome && iv && iw == 4 && (![self isSignedKind:iv.type.kind] || [sNonNeg containsObject:@(iop.valueId)]))
            idxReg = [self regView:ihome width:8];
        }
    if (!idxReg)
        {
        [self loadIndex:iop into:'c' fn:fn slot:slot out:out]; // rcx = index, sign-aware
        idxReg = @"rcx";
        }
    return [NSString stringWithFormat:@"[%@ + %@*%lu]", baseReg, idxReg, (unsigned long)stride];
    }

// mov an operand into a named width-w destination register (imm / home reg / slot).
+ (void)movOperand:(XTIROperand*)op intoReg:(NSString*)dst width:(NSUInteger)w
                fn:(XTIRFunction*)fn
              slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
               out:(NSMutableString*)out
    {
    if (op.kind == XTIROperandKindImmI)
        {
        [out appendFormat:@"\tmov\t%@, %lld\n", dst, (long long)op.intValue];
        return;
        }
    if (op.kind == XTIROperandKindUse)
        {
        NSString* home = sHome[@(op.valueId)];
        if (home)
            {
            [self movFromHome:home width:w into:dst out:out];
            return;
            }
        NSNumber* s = slot[@(op.valueId)];
        if (s)
            {
            [out appendFormat:@"\tmov\t%@, [rbp-%@]\n", dst, s];
            return;
            }
        }
    [out appendFormat:@"\tmov\t%@, 0\n", dst];
    }

// x86 source-operand string for `op` at width w, usable as the 2nd operand of a
// two-address op writing `resR`: an immediate, the operand's home reg view, or
// its slot memory. If the operand currently lives in resR (would be clobbered
// when resR is produced), it is copied to rcx first and rcx returned.
+ (NSString*)srcOperand:(XTIROperand*)op width:(NSUInteger)w resReg:(NSString*)resR
                     fn:(XTIRFunction*)fn
                   slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                    out:(NSMutableString*)out
    {
    if (op.kind == XTIROperandKindImmI)
        {
        long long v = (long long)op.intValue;
        // x86-64 ALU instructions take an imm32 (sign-extended to 64), never an
        // imm64 — only `mov` has a full-width immediate form. A 64-bit constant
        // therefore has to go through a register: `and r15, 1095233372415` is
        // not an instruction, and the assembler said so as "invalid operand".
        if (w == 8 && (v > INT32_MAX || v < INT32_MIN))
            {
            NSString* tmp = [self reg:'c' width:8];
            [out appendFormat:@"\tmov\t%@, %lld\n", tmp, v];
            return tmp;
            }
        return [NSString stringWithFormat:@"%lld", v];
        }
    if (op.kind == XTIROperandKindUse)
        {
        NSString* home = sHome[@(op.valueId)];
        if (home)
            {
            NSString* hv = [self regView:home width:w];
            // aliases result reg → save to rcx
            if ([hv isEqualToString:resR])
                {
                [out appendFormat:@"\tmov\t%@, %@\n", [self reg:'c' width:w], hv];
                return [self reg:'c' width:w];
                }
            return hv;
            }
        NSNumber* s = slot[@(op.valueId)];
        if (s)
            return [NSString stringWithFormat:@"[rbp-%@]", s];
        }
    [out appendFormat:@"\tmov\t%@, 0\n", [self reg:'c' width:w]];
    return [self reg:'c' width:w];
    }

// Read a call argument operand into a named arg register (r64/r32 views), width-
// aware and home-aware — a homed operand reads its register, not its slot.
+ (void)readArgOp:(XTIROperand*)a into64:(NSString*)r64 into32:(NSString*)r32
               fn:(XTIRFunction*)fn
             slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
              out:(NSMutableString*)out
    {
    if (a.kind == XTIROperandKindImmI)
        {
        [out appendFormat:@"\tmov\t%@, %lld\n", r64, (long long)a.intValue];
        return;
        }
    if (a.kind != XTIROperandKindUse)
        {
        [out appendFormat:@"\txor\t%@, %@\n", r64, r64];
        return;
        }
    XTIRValue* v = fn.values[@(a.valueId)];
    NSUInteger w = v ? [self widthOf:v] : 8;
    NSString* home = sHome[@(a.valueId)];
    // A signed byte or halfword goes sign-extended to 32 bits: clang and gcc
    // mark such a parameter `signext` and read the whole register, so a C
    // function left to clang took a zero-extended -1 as 65535. An unsigned one
    // goes zero-extended, as `zeroext` asks. xc's own callees read the
    // parameter at its width either way. As the port.
    NSString* ext = (v && [self isSignedKind:v.type.kind]) ? @"movsx" : @"movzx";
    if (home)
        {
        if (w >= 8)
            [self movFromHome:home width:8 into:r64 out:out];
        else if (w == 4)
            [self movFromHome:home width:4 into:r32 out:out];
        else
            [out appendFormat:@"\t%@\t%@, %@\n", ext, r32, [self regView:home width:w]];
        return;
        }
    NSNumber* s = slot[@(a.valueId)];
    if (!s)
        [out appendFormat:@"\txor\t%@, %@\n", r64, r64];
    else if (w >= 8)
        [out appendFormat:@"\tmov\t%@, [rbp-%@]\n", r64, s];
    else if (w == 4)
        [out appendFormat:@"\tmov\t%@, [rbp-%@]\n", r32, s];
    else
        [out appendFormat:@"\t%@\t%@, %@ [rbp-%@]\n", ext, r32, [self sizeKw:w], s];
    }


// ── Inline asm is the user's ────────────────────────────────────────────
//
// emitInsn brackets an asm body with `# inline asm` and `# end inline asm`.
// The text peepholes never see the body: XTX86HideAsm takes each body out into
// `bodies`, leaving the two markers side by side, and XTX86RestoreAsm puts them
// back. Each pass takes a marker as a barrier: the asm may read or write any
// register, slot or flag, so no copy is propagated past it, no jump or compare
// is dropped across it, and no block holding one is copied. withVzeroupper
// leaves the body as written. Mirrored in the port (x86HideAsm/x86RestoreAsm).
static BOOL XTX86IsAsmMark(NSString* t)
    {
    return [t isEqualToString:@"# inline asm"] || [t isEqualToString:@"# end inline asm"];
    }

static NSString* XTX86HideAsm(NSString* text, NSMutableArray<NSArray<NSString*>*>* bodies)
    {
    NSMutableArray<NSString*>* out = [NSMutableArray array];
    NSMutableArray<NSString*>* body = nil;
    NSCharacterSet* ws = [NSCharacterSet whitespaceCharacterSet];
    for (NSString* ln in [text componentsSeparatedByString:@"\n"])
        {
        NSString* t = [ln stringByTrimmingCharactersInSet:ws];
        if (body)
            {
            if (![t isEqualToString:@"# end inline asm"])
                {
                [body addObject:ln];
                continue;
                }
            [bodies addObject:body];
            body = nil;
            }
        else if ([t isEqualToString:@"# inline asm"])
            body = [NSMutableArray array];
        [out addObject:ln];
        }
    if (body)
        [bodies addObject:body]; // unterminated: to the end
    return [out componentsJoinedByString:@"\n"];
    }

// The peepholed text with each body back after its opening marker; the text as
// emitted (`orig`) when a marker went missing on the way.
static NSString* XTX86RestoreAsm(NSString* text, NSArray<NSArray<NSString*>*>* bodies, NSString* orig)
    {
    NSMutableArray<NSString*>* out = [NSMutableArray array];
    NSUInteger k = 0;
    NSCharacterSet* ws = [NSCharacterSet whitespaceCharacterSet];
    for (NSString* ln in [text componentsSeparatedByString:@"\n"])
        {
        [out addObject:ln];
        if ([[ln stringByTrimmingCharactersInSet:ws] isEqualToString:@"# inline asm"])
            {
            if (k >= bodies.count)
                return orig;
            [out addObjectsFromArray:bodies[k]];
            k++;
            }
        }
    if (k != bodies.count)
        return orig;
    return [out componentsJoinedByString:@"\n"];
    }

// ── lea peephole ────────────────────────────────────────────────────────
// Two rewrites over a function's finished text (the port's peepholeLea):
//
//   mov  a, b ; add a, c|k   ->  lea a, [b+c|k]     (sub a, k: [b-k])
//   <32-bit write to r> ; mov r, r   ->  the mov dropped
//
// The first keeps b live without the copy's extra instruction: C perlin's
// perm lookups spelt each `perm[X] + Y` that way, six an octave. It is only
// taken when nothing reads the add's flags before an instruction that sets
// them again (lea sets none). The second: a 32-bit write already clears the
// upper half, so the zero-extending `mov edi, edi` after `add edi, r9d` does
// nothing. rsp and rbp are left alone.
static NSString* x86LeaReg64(NSString* r)
    {
    static NSDictionary<NSString*, NSString*>* m = nil;
    if (!m)
        m = @{ @"eax" : @"rax", @"ebx" : @"rbx", @"ecx" : @"rcx", @"edx" : @"rdx", @"esi" : @"rsi", @"edi" : @"rdi",
               @"r8d" : @"r8", @"r9d" : @"r9", @"r10d" : @"r10", @"r11d" : @"r11", @"r12d" : @"r12",
               @"r13d" : @"r13", @"r14d" : @"r14", @"r15d" : @"r15",
               @"rax" : @"rax", @"rbx" : @"rbx", @"rcx" : @"rcx", @"rdx" : @"rdx", @"rsi" : @"rsi", @"rdi" : @"rdi",
               @"r8" : @"r8", @"r9" : @"r9", @"r10" : @"r10", @"r11" : @"r11", @"r12" : @"r12",
               @"r13" : @"r13", @"r14" : @"r14", @"r15" : @"r15" };
    return m[r];
    }
static BOOL x86LeaIs32(NSString* r)
    {
    return [r hasPrefix:@"e"] || [r hasSuffix:@"d"];
    }
// A decimal immediate (what both back ends print), into *k.
static BOOL x86LeaImm(NSString* o, long long* k)
    {
    NSUInteger n = o.length, i = 0;
    if (n == 0)
        return NO;
    if ([o characterAtIndex:0] == '-')
        i = 1;
    if (i >= n || n - i > 10)
        return NO;
    for (NSUInteger j = i; j < n; j++)
        if ([o characterAtIndex:j] < '0' || [o characterAtIndex:j] > '9')
            return NO;
    *k = [o longLongValue];
    return YES;
    }
// The mnemonic and the two operands of an instruction line, or NO.
static BOOL x86LeaSplit(NSString* line, NSString** mn, NSString** o0, NSString** o1)
    {
    NSString* t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSRange tab = [t rangeOfString:@"\t"];
    if (tab.location == NSNotFound)
        return NO;
    NSArray<NSString*>* ops = [[t substringFromIndex:tab.location + 1] componentsSeparatedByString:@","];
    if (ops.count != 2)
        return NO;
    NSCharacterSet* ws = [NSCharacterSet whitespaceCharacterSet];
    *mn = [t substringToIndex:tab.location];
    *o0 = [ops[0] stringByTrimmingCharactersInSet:ws];
    *o1 = [ops[1] stringByTrimmingCharactersInSet:ws];
    return YES;
    }
// Whether the flags an instruction at lines[from - 1] sets are read before
// they are set again: a label, or 64 lines with neither, counts as read.
static BOOL x86LeaFlagsRead(NSArray<NSString*>* lines, NSUInteger from)
    {
    static NSSet<NSString*>* setters = nil;
    if (!setters)
        setters = [NSSet setWithArray:@[ @"cmp", @"test", @"add", @"sub", @"and", @"or", @"xor", @"neg", @"imul",
                                         @"ucomiss", @"ucomisd", @"comiss", @"comisd", @"vucomiss", @"vucomisd",
                                         @"vcomiss", @"vcomisd", @"call", @"ret", @"jmp" ]];
    for (NSUInteger j = from; j < lines.count && j < from + 64; j++)
        {
        NSString* t = [lines[j] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([t hasSuffix:@":"] || XTX86IsAsmMark(t))
            return YES;
        if (t.length == 0 || [t hasPrefix:@"."] || [t hasPrefix:@"#"])
            continue;
        NSRange tab = [t rangeOfString:@"\t"];
        NSString* m = tab.location == NSNotFound ? t : [t substringToIndex:tab.location];
        if ([setters containsObject:m])
            return NO;
        if (([m hasPrefix:@"j"]) || [m hasPrefix:@"set"] || [m hasPrefix:@"cmov"] || [m isEqualToString:@"adc"] ||
            [m isEqualToString:@"sbb"] || [m isEqualToString:@"rcl"] || [m isEqualToString:@"rcr"] ||
            [m isEqualToString:@"pushf"] || [m isEqualToString:@"lahf"])
            return YES;
        }
    return YES;
    }

+ (NSString*)peepholeLea:(NSString*)text
    {
    static NSSet<NSString*>* writes32 = nil;
    if (!writes32)
        writes32 = [NSSet setWithArray:@[ @"mov", @"movzx", @"movsx", @"add", @"sub", @"and", @"or", @"xor",
                                          @"imul", @"lea", @"shl", @"shr", @"sar", @"neg", @"not", @"inc", @"dec" ]];
    NSArray<NSString*>* lines = [text componentsSeparatedByString:@"\n"];
    NSMutableArray<NSString*>* out = [NSMutableArray arrayWithCapacity:lines.count];
    BOOL lastIsInsn = NO;
    for (NSUInteger i = 0; i < lines.count; i++)
        {
        NSString* line = lines[i];
        NSString *mn, *a, *b;
        if (!x86LeaSplit(line, &mn, &a, &b))
            {
            [out addObject:line];
            lastIsInsn = NO;
            continue;
            }
        // mov r, r after a 32-bit write of r.
        if ([mn isEqualToString:@"mov"] && [a isEqualToString:b] && x86LeaReg64(a) && x86LeaIs32(a) && lastIsInsn)
            {
            NSString *pm, *p0, *p1;
            if (x86LeaSplit(out.lastObject, &pm, &p0, &p1) && [p0 isEqualToString:a] && [writes32 containsObject:pm])
                continue;
            }
        // mov a, b ; add a, c|k
        NSString *nm, *n0, *n1;
        NSString* a64 = x86LeaReg64(a);
        NSString* b64 = x86LeaReg64(b);
        if ([mn isEqualToString:@"mov"] && a64 && b64 && ![a isEqualToString:b] && x86LeaIs32(a) == x86LeaIs32(b) &&
            i + 1 < lines.count && x86LeaSplit(lines[i + 1], &nm, &n0, &n1) && [n0 isEqualToString:a] &&
            ([nm isEqualToString:@"add"] || [nm isEqualToString:@"sub"]) && !x86LeaFlagsRead(lines, i + 2))
            {
            NSString* addr = nil;
            long long k = 0;
            NSString* c64 = x86LeaReg64(n1);
            if ([nm isEqualToString:@"add"] && c64 && x86LeaIs32(n1) == x86LeaIs32(a))
                addr = [NSString stringWithFormat:@"%@+%@", b64, [n1 isEqualToString:a] ? b64 : c64];
            else if (x86LeaImm(n1, &k))
                {
                long long off = [nm isEqualToString:@"add"] ? k : -k;
                if (off != 0 && off > -2147483648LL && off < 2147483648LL)
                    addr = off < 0 ? [NSString stringWithFormat:@"%@-%lld", b64, -off]
                                   : [NSString stringWithFormat:@"%@+%lld", b64, off];
                }
            if (addr)
                {
                [out addObject:[NSString stringWithFormat:@"\tlea\t%@, [%@]", a, addr]];
                lastIsInsn = YES;
                i++;
                continue;
                }
            }
        [out addObject:line];
        lastIsInsn = YES;
        }
    return [out componentsJoinedByString:@"\n"];
    }

// ── Fallthrough peephole ─────────────────────────────────────────────────
//
// Drop `jmp L` when L is the very next label, and invert a conditional whose
// TAKEN target is next so the fall-through is the other side. This back end
// had no such pass: every block ended in a taken branch even when its target
// immediately followed it, so mem_copy's vectorised body read
//
//     movdqu xmm14, [r15] ; movdqa xmm13, xmm14 ; paddd xmm13, xmm15
//     movdqu [r14], xmm13 ; jmp .L_main_bb_7_for_body_vu1
//
// — one wasted instruction and one taken branch in five, in every unrolled
// copy of every loop in the program. arm64 has had this since it was written.
// A function that used ymm leaves the upper halves dirty, and SSE code after
// it (any callee, any caller) pays a state transition on every Intel part
// before Skylake and a false dependency on later ones. `vzeroupper` before
// each way out (a call, a return, a jump to another function) is the rule
// every compiler follows; done as a pass over the finished text so no call
// site has to remember it. Functions with no ymm or zmm are returned unchanged.
// A legacy SSE instruction's VEX form, for an AVX function (withVzeroupper:),
// or nil when it has none here. The port's vexFormOf is the same table.
+ (nullable NSString*)vexFormOf:(NSString*)t
    {
    static NSSet<NSString*>* three;
    static NSSet<NSString*>* two;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      three = [NSSet setWithArray:@[ @"addss", @"subss", @"mulss", @"divss", @"addsd", @"subsd", @"mulsd", @"divsd",
                                     @"minss", @"maxss", @"minsd", @"maxsd", @"sqrtss", @"sqrtsd", @"cvtss2sd",
                                     @"cvtsd2ss", @"cvtsi2ss", @"cvtsi2sd", @"addps", @"subps", @"mulps", @"divps",
                                     @"addpd", @"subpd", @"mulpd", @"divpd", @"minps", @"maxps", @"minpd", @"maxpd",
                                     @"xorps", @"xorpd", @"andps", @"andpd", @"andnps", @"andnpd", @"orps", @"orpd",
                                     @"unpcklps", @"unpcklpd", @"unpckhps", @"unpckhpd", @"pxor", @"por", @"pand",
                                     @"paddd", @"paddq", @"psubd", @"psubq" ]];
      two = [NSSet setWithArray:@[ @"movaps", @"movups", @"movdqa", @"movdqu", @"ucomiss", @"ucomisd", @"comiss",
                                   @"comisd", @"cvttss2si", @"cvttsd2si", @"sqrtps", @"sqrtpd", @"cvtdq2ps" ]];
    });
    NSRange tab = [t rangeOfString:@"\t"];
    if (tab.location == NSNotFound)
        return nil;
    NSString* mn = [t substringToIndex:tab.location];
    NSString* rest = [t substringFromIndex:tab.location + 1];
    // The operands, split at the commas outside brackets.
    NSMutableArray<NSString*>* ops = [NSMutableArray array];
    NSInteger depth = 0;
    NSUInteger from = 0;
    for (NSUInteger i = 0; i < rest.length; i++)
        {
        unichar c = [rest characterAtIndex:i];
        if (c == '[')
            depth++;
        else if (c == ']')
            depth--;
        else if (c == ',' && depth == 0)
            {
            [ops addObject:[[rest substringWithRange:NSMakeRange(from, i - from)]
                               stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
            from = i + 1;
            }
        }
    [ops addObject:[[rest substringFromIndex:from] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
    BOOL (^isXmm)(NSString*) = ^BOOL(NSString* o) {
      return [o hasPrefix:@"xmm"] && o.length <= 5;
    };
    BOOL (^isMem)(NSString*) = ^BOOL(NSString* o) {
      return [o rangeOfString:@"["].location != NSNotFound;
    };
    // movss/movsd: register to register merges (three operands); to or from
    // memory it is a plain move.
    if (([mn isEqualToString:@"movss"] || [mn isEqualToString:@"movsd"]) && ops.count == 2)
        {
        if (isXmm(ops[0]) && isXmm(ops[1]))
            return [NSString stringWithFormat:@"v%@\t%@, %@, %@", mn, ops[0], ops[0], ops[1]];
        if ((isXmm(ops[0]) && isMem(ops[1])) || (isMem(ops[0]) && isXmm(ops[1])))
            return [NSString stringWithFormat:@"v%@\t%@, %@", mn, ops[0], ops[1]];
        return nil;
        }
    if ([three containsObject:mn] && ops.count == 2 && isXmm(ops[0]))
        return [NSString stringWithFormat:@"v%@\t%@, %@, %@", mn, ops[0], ops[0], ops[1]];
    if ([mn isEqualToString:@"shufps"] && ops.count == 3 && isXmm(ops[0]))
        return [NSString stringWithFormat:@"vshufps\t%@, %@, %@, %@", ops[0], ops[0], ops[1], ops[2]];
    if ([mn isEqualToString:@"pshufd"] && ops.count == 3 && isXmm(ops[0]))
        return [NSString stringWithFormat:@"vpshufd\t%@, %@, %@", ops[0], ops[1], ops[2]];
    if ([two containsObject:mn] && ops.count == 2 && (isXmm(ops[0]) || isXmm(ops[1])))
        return [NSString stringWithFormat:@"v%@\t%@, %@", mn, ops[0], ops[1]];
    return nil;
    }

// `movaps d, a` (two xmm registers) and then a destructive `op d, b` as one
// `vop d, a, b`, or nil. b that is d itself reads the copied a. A scalar load
// `movss d, [m]` then `addss d, b` is not merged: the three-operand form takes
// memory only as its second source, so `vaddss d, b, [m]` computes b + m, and
// with two NaNs that returns b's where the loop's m + b returns m's (#767).
// The port's vexFold.
+ (nullable NSString*)vexFold:(NSString*)mv next:(NSString*)nx
    {
    if (![mv hasPrefix:@"movaps\t"])
        return nil;
    NSArray<NSString*>* mo = [[mv substringFromIndex:7] componentsSeparatedByString:@","];
    if (mo.count != 2)
        return nil;
    NSCharacterSet* ws = [NSCharacterSet whitespaceCharacterSet];
    NSString* d = [mo[0] stringByTrimmingCharactersInSet:ws];
    NSString* a = [mo[1] stringByTrimmingCharactersInSet:ws];
    BOOL (^isXmm)(NSString*) = ^BOOL(NSString* r) { return [r hasPrefix:@"xmm"]; };
    if (!isXmm(d) || !isXmm(a) || [d isEqualToString:a])
        return nil;
    NSRange tab = [nx rangeOfString:@"\t"];
    if (tab.location == NSNotFound)
        return nil;
    NSString* mn = [nx substringToIndex:tab.location];
    static NSSet<NSString*>* arith;
    if (!arith)
        arith = [NSSet setWithArray:[@"addss subss mulss divss addsd subsd mulsd divsd minss maxss minsd maxsd addps subps mulps divps addpd subpd mulpd divpd minps maxps minpd maxpd xorps xorpd andps andpd andnps andnpd orps orpd" componentsSeparatedByString:@" "]];
    if (![arith containsObject:mn])
        return nil;
    NSString* rest = [nx substringFromIndex:tab.location + 1];
    NSRange comma = [rest rangeOfString:@","];
    if (comma.location == NSNotFound)
        return nil;
    NSString* o0 = [[rest substringToIndex:comma.location] stringByTrimmingCharactersInSet:ws];
    NSString* o1 = [[rest substringFromIndex:comma.location + 1] stringByTrimmingCharactersInSet:ws];
    if (![o0 isEqualToString:d] || [o1 rangeOfString:@","].location != NSNotFound)
        return nil;
    if ([o1 isEqualToString:d])
        o1 = a;
    return [NSString stringWithFormat:@"v%@\t%@, %@, %@", mn, d, a, o1];
    }

+ (NSString*)withVzeroupper:(NSString*)text avx:(BOOL)avx vexAll:(BOOL)vexAll
    {
    // zmm too: a 512-bit register dirties the same upper state. A function's
    // AVX clone takes the VEX forms even with no wide register (a scalar
    // float loop, 2026-10-25): their three operands save the copy a
    // destructive SSE op needs. So does every function of a build for one
    // AVX level (vexAll: -mavx2, -msimd=avx512), whose fused multiply-adds
    // are VEX already. Such a function needs no vzeroupper unless it has a
    // wide register itself.
    BOOL wide = avx || [text rangeOfString:@"ymm"].location != NSNotFound || [text rangeOfString:@"zmm"].location != NSNotFound;
    if (!wide && !vexAll)
        return text;
    NSMutableString* out = [NSMutableString stringWithCapacity:text.length + 256];
    NSArray<NSString*>* lines = [text componentsSeparatedByString:@"\n"];
    BOOL inAsm = NO;
    for (NSUInteger li = 0; li < lines.count; li++)
        {
        NSString* line = lines[li];
        NSString* t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        // An inline-asm body as written.
        if ([t isEqualToString:@"# inline asm"])
            inAsm = YES;
        else if ([t isEqualToString:@"# end inline asm"])
            inAsm = NO;
        if (inAsm || XTX86IsAsmMark(t))
            {
            [out appendString:line];
            [out appendString:@"\n"];
            continue;
            }
        BOOL exitInsn = [t hasPrefix:@"call\t"] || [t hasPrefix:@"call "] || [t isEqualToString:@"ret"]
                        || ([t hasPrefix:@"jmp\t"] && ![t hasPrefix:@"jmp\t."]);
        if (exitInsn && wide)
            [out appendString:@"\tvzeroupper\n"];
        // ...and no legacy movd/movq between an xmm and a GPR: a legacy write
        // to an xmm whose upper ymm half is live merges with it, and the AVX2
        // md5 ran 22x slower than its SSE build on a Zen 3 for that (the
        // message words are broadcast through movd). The VEX forms do not
        // merge. Only the xmm-and-GPR/memory form: one xmm.
        NSUInteger xmms = [[t componentsSeparatedByString:@"xmm"] count] - 1;
        if ([t hasPrefix:@"movd\t"] || ([t hasPrefix:@"movq\t"] && xmms == 1))
            {
            [out appendFormat:@"\tv%@\n", t];
            continue;
            }
        // The same for the rest of the legacy SSE an AVX function's scalar and
        // xmm code uses (2026-10-24): on a Zen 3 a legacy write merges with the
        // live upper half, and AVX2 mandelbrot ran 259 ms against SSE 167. A
        // destructive `op a, b` is `vop a, a, b`; a move or a compare keeps its
        // operands. The VEX forms clear bits 255:128, which nothing here keeps.
        // `movaps d, a` then `op d, b` is one `vop d, a, b` (the port's).
        if (li + 1 < lines.count)
            {
            NSString* fused = [self vexFold:t next:[lines[li + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
            if (fused)
                {
                [out appendFormat:@"\t%@\n", fused];
                li++;
                continue;
                }
            }
        NSString* vex = [self vexFormOf:t];
        if (vex)
            {
            [out appendFormat:@"\t%@\n", vex];
            continue;
            }
        [out appendString:line];
        [out appendString:@"\n"];
        }
    if ([out hasSuffix:@"\n\n"])
        [out deleteCharactersInRange:NSMakeRange(out.length - 1, 1)];
    return out;
    }

// ── Flags already set ────────────────────────────────────────────────────
//
// `sub r, 1 ; cmp r, 0 ; jbe L`: the arithmetic already set ZF and SF from r,
// so the compare goes (#41, the insertion sort's exit test). Only jumps that
// read ZF or SF qualify, as `cmp r, 0` and `test r, r` leave CF and OF clear
// where the arithmetic may not: je/jne/js/jns keep their condition, and jbe/ja
// (r == 0 / r != 0 against zero) become je/jne. The line after the jump and
// the jump's target must not read the flags. The port's peepholeFlags.
+ (nullable NSString*)flagCcOf:(NSString*)cc
{
    if ([cc isEqualToString:@"e"] || [cc isEqualToString:@"ne"] || [cc isEqualToString:@"z"] ||
        [cc isEqualToString:@"nz"] || [cc isEqualToString:@"s"] || [cc isEqualToString:@"ns"])
        return cc;
    if ([cc isEqualToString:@"be"]) return @"e";
    if ([cc isEqualToString:@"a"]) return @"ne";
    return nil;
}
+ (BOOL)readsFlags:(NSString*)t
{
    return ([t hasPrefix:@"j"] && ![t hasPrefix:@"jmp"]) || [t hasPrefix:@"set"] || [t hasPrefix:@"cmov"] ||
           [t hasPrefix:@"adc"] || [t hasPrefix:@"sbb"] || [t hasPrefix:@"rcl"] || [t hasPrefix:@"rcr"] ||
           XTX86IsAsmMark(t);
}
+ (NSString*)peepholeFlags:(NSString*)text
{
    NSMutableArray<NSString*>* lines = [[text componentsSeparatedByString:@"\n"] mutableCopy];
    NSCharacterSet* ws = [NSCharacterSet whitespaceCharacterSet];
    NSMutableDictionary<NSString*, NSNumber*>* at = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < lines.count; i++)
        {
        NSString* t = [lines[i] stringByTrimmingCharactersInSet:ws];
        if (t.length > 3 && [t hasPrefix:@".L"] && [t hasSuffix:@":"])
            at[[t substringToIndex:t.length - 1]] = @(i);
        }
    NSString* (^firstReal)(NSUInteger) = ^NSString*(NSUInteger from) {
      for (NSUInteger j = from; j < lines.count; j++)
          {
          NSString* u = [lines[j] stringByTrimmingCharactersInSet:ws];
          if (XTX86IsAsmMark(u))
              return u;
          if (!u.length || [u hasPrefix:@"#"] || [u hasPrefix:@"."] || [u hasSuffix:@":"])
              continue;
          return u;
          }
      return @"";
    };
    for (NSUInteger i = 1; i + 2 < lines.count; i++)
        {
        NSString* c = [lines[i] stringByTrimmingCharactersInSet:ws];
        NSString* reg = nil;
        if ([c hasPrefix:@"cmp\t"] && [c hasSuffix:@", 0"])
            reg = [c substringWithRange:NSMakeRange(4, c.length - 7)];
        else if ([c hasPrefix:@"test\t"])
            {
            NSArray<NSString*>* o = [[c substringFromIndex:5] componentsSeparatedByString:@", "];
            if (o.count == 2 && [o[0] isEqualToString:o[1]])
                reg = o[0];
            }
        if (!reg.length || [reg containsString:@"["] || [reg containsString:@" "])
            continue;
        NSString* a = [lines[i - 1] stringByTrimmingCharactersInSet:ws];
        NSRange tab = [a rangeOfString:@"\t"];
        if (tab.location == NSNotFound)
            continue;
        NSString* mn = [a substringToIndex:tab.location];
        NSString* ops = [a substringFromIndex:tab.location + 1];
        BOOL arith = [mn isEqualToString:@"sub"] || [mn isEqualToString:@"add"] || [mn isEqualToString:@"and"] ||
                     [mn isEqualToString:@"or"] || [mn isEqualToString:@"xor"];
        BOOL unary = [mn isEqualToString:@"inc"] || [mn isEqualToString:@"dec"];
        if (!((arith && [ops hasPrefix:[reg stringByAppendingString:@", "]]) || (unary && [ops isEqualToString:reg])))
            continue;
        NSString* j = [lines[i + 1] stringByTrimmingCharactersInSet:ws];
        NSRange jt = [j rangeOfString:@"\t"];
        if (![j hasPrefix:@"j"] || [j hasPrefix:@"jmp"] || jt.location == NSNotFound)
            continue;
        NSString* cc2 = [self flagCcOf:[j substringWithRange:NSMakeRange(1, jt.location - 1)]];
        NSString* target = [[j substringFromIndex:jt.location + 1] stringByTrimmingCharactersInSet:ws];
        NSNumber* ti = at[target];
        if (!cc2 || !ti)
            continue;
        if ([self readsFlags:firstReal(i + 2)] || [self readsFlags:firstReal(ti.unsignedIntegerValue + 1)])
            continue;
        lines[i + 1] = [NSString stringWithFormat:@"\tj%@\t%@", cc2, target];
        [lines removeObjectAtIndex:i];
        }
    return [lines componentsJoinedByString:@"\n"];
}

// ── Tail duplication ─────────────────────────────────────────────────────
//
// A `jmp L` whose target block is short and itself ends in a `jmp` is
// replaced by a copy of that block (#41, #42). The block order is a reverse
// postorder, so a loop's latch often sits after an arm that reaches it, and
// the common path took two jumps a trip: sieve's composite case `jmp join`
// then join's `jmp for_body`; sort_small's `jmp header` and `jmp exit`. After
// register allocation the copy is exact. A block qualifies with at most
// TAILDUP_MAX instructions, no label inside, nothing but `.loc` among its
// directives, no jump to a numeric (asm) label, and a final `jmp` to somewhere
// other than itself; a jump inside
// the block it targets is left alone, and copies are not copied again. The
// port's peepholeTailDup is the same pass.
enum { TAILDUP_MAX = 6 };
+ (NSString*)peepholeTailDup:(NSString*)text
{
    NSArray<NSString*>* lines = [text componentsSeparatedByString:@"\n"];
    NSCharacterSet* ws = [NSCharacterSet whitespaceCharacterSet];
    NSMutableDictionary<NSString*, NSNumber*>* at = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < lines.count; i++)
        {
        NSString* t = [lines[i] stringByTrimmingCharactersInSet:ws];
        if (t.length > 3 && [t hasPrefix:@".L"] && [t hasSuffix:@":"])
            at[[t substringToIndex:t.length - 1]] = @(i);
        }
    NSMutableArray<NSString*>* out = [NSMutableArray arrayWithCapacity:lines.count];
    for (NSUInteger i = 0; i < lines.count; i++)
        {
        NSString* t = [lines[i] stringByTrimmingCharactersInSet:ws];
        NSNumber* li = [t hasPrefix:@"jmp\t"] ? at[[[t substringFromIndex:4] stringByTrimmingCharactersInSet:ws]] : nil;
        if (li)
            {
            NSString* L = [[t substringFromIndex:4] stringByTrimmingCharactersInSet:ws];
            NSMutableArray<NSString*>* body = [NSMutableArray array];
            NSUInteger n = 0;
            BOOL ok = NO;
            NSUInteger j = li.unsignedIntegerValue + 1;
            for (; j < lines.count; j++)
                {
                NSString* u = [lines[j] stringByTrimmingCharactersInSet:ws];
                if (XTX86IsAsmMark(u))
                    break;
                if (!u.length || [u hasPrefix:@"#"])
                    continue;
                if ([u hasPrefix:@".loc"])
                    {
                    [body addObject:lines[j]];
                    continue;
                    }
                if ([u hasPrefix:@"."] || [u hasSuffix:@":"] || [u hasPrefix:@"ret"])
                    break;
                if (++n > TAILDUP_MAX)
                    break;
                // An asm block's numeric label (`jmp 1b`) would resolve
                // against another label from the copy.
                NSRange sp = [u rangeOfCharacterFromSet:ws];
                if (([u hasPrefix:@"j"] || [u hasPrefix:@"loop"]) && sp.location != NSNotFound)
                    {
                    NSString* op = [[u substringFromIndex:sp.location] stringByTrimmingCharactersInSet:ws];
                    unichar c0 = op.length ? [op characterAtIndex:0] : 0;
                    if (c0 >= '0' && c0 <= '9')
                        break;
                    }
                [body addObject:lines[j]];
                if ([u hasPrefix:@"jmp\t"])
                    {
                    ok = ![[[u substringFromIndex:4] stringByTrimmingCharactersInSet:ws] isEqualToString:L];
                    break;
                    }
                }
            if (ok && !(i > li.unsignedIntegerValue && i <= j))
                {
                [out addObjectsFromArray:body];
                continue;
                }
            }
        [out addObject:lines[i]];
        }
    return [out componentsJoinedByString:@"\n"];
}

+ (NSString*)peepholeFallthrough:(NSString*)text
{
    static NSDictionary* inv;
    if (!inv) inv = @{@"e":@"ne",@"ne":@"e",@"z":@"nz",@"nz":@"z",
                      @"b":@"ae",@"ae":@"b",@"be":@"a",@"a":@"be",
                      @"l":@"ge",@"ge":@"l",@"le":@"g",@"g":@"le",
                      @"s":@"ns",@"ns":@"s",@"c":@"nc",@"nc":@"c",
                      @"o":@"no",@"no":@"o",@"p":@"np",@"np":@"p"};
    NSMutableArray<NSString*>* lines = [[text componentsSeparatedByString:@"\n"] mutableCopy];
    NSString* (^labelOf)(NSString*) = ^NSString*(NSString* ln) {
      NSString* t = [ln stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
      return ([t hasSuffix:@":"] && t.length > 1 && ![t hasPrefix:@"."] ) || ([t hasSuffix:@":"] && [t hasPrefix:@".L"])
                 ? [t substringToIndex:t.length - 1] : nil;
    };
    // The next line that is neither blank nor a pure directive (.p2align sits
    // between a jump and the label it falls into once loop heads are aligned).
    NSInteger (^nextReal)(NSUInteger) = ^NSInteger(NSUInteger i) {
      for (NSUInteger j = i + 1; j < lines.count; j++)
          {
          NSString* t = [lines[j] stringByTrimmingCharactersInSet:
                            [NSCharacterSet whitespaceCharacterSet]];
          if (!t.length || [t hasPrefix:@".p2align"] || ([t hasPrefix:@"#"] && !XTX86IsAsmMark(t)))
              continue;
          return (NSInteger)j;
          }
      return -1;
    };
    BOOL again = YES;
    while (again)
        {
        again = NO;
        for (NSUInteger i = 0; i < lines.count; i++)
            {
            NSString* t = [lines[i] stringByTrimmingCharactersInSet:
                              [NSCharacterSet whitespaceCharacterSet]];
            if ([t hasPrefix:@"jmp\t"] || [t hasPrefix:@"jmp "])
                {
                NSString* tgt = [[t substringFromIndex:3]
                    stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                NSInteger j = nextReal(i);
                if (j >= 0 && [labelOf(lines[j]) isEqualToString:tgt])
                    { [lines removeObjectAtIndex:i]; again = YES; break; }
                continue;
                }
            if (![t hasPrefix:@"j"])
                continue;                       // not a branch
            NSRange sp = [t rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet]];
            if (sp.location == NSNotFound)
                continue;
            NSString* cc = [t substringWithRange:NSMakeRange(1, sp.location - 1)];
            NSString* ic = inv[cc];
            if (!ic)
                continue;                       // not a conditional we can invert
            NSString* LT = [[t substringFromIndex:sp.location]
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            NSInteger j = nextReal(i);
            if (j < 0)
                continue;
            NSString* jt = [lines[j] stringByTrimmingCharactersInSet:
                               [NSCharacterSet whitespaceCharacterSet]];
            if (!([jt hasPrefix:@"jmp\t"] || [jt hasPrefix:@"jmp "]))
                continue;
            NSString* LF = [[jt substringFromIndex:3]
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            NSInteger k = nextReal((NSUInteger)j);
            if (k < 0)
                continue;
            NSString* nextLbl = labelOf(lines[(NSUInteger)k]);
            if (!nextLbl)
                continue;
            if ([nextLbl isEqualToString:LF])
                { [lines removeObjectAtIndex:(NSUInteger)j]; again = YES; break; }
            if ([nextLbl isEqualToString:LT])
                {
                lines[i] = [NSString stringWithFormat:@"\tj%@\t%@", ic, LF];
                [lines removeObjectAtIndex:(NSUInteger)j];
                again = YES;
                break;
                }
            }
        }
    return [lines componentsJoinedByString:@"\n"];
}


// Emit a load of `memop` STRAIGHT into the value's home register, and answer
// YES, when that is safe. Staging a load through a scratch register and then
// copying it to the home is a wasted instruction on the most common instruction
// there is — `mov dl, [rbx+rsi]` immediately followed by `mov r8b, dl` — and it
// sits in the hot loop of every indexed access, which is where `sieve` and
// `mem_copy` spend their time.
//
// Two cases are NOT safe and fall back to the staging form:
//   * an xmm home, where the instruction is a movd/movq rather than a mov;
//   * an address that itself names the home register, because writing the home
//     would destroy the address before the read. That covers a folded operand
//     left in rax/rcx by foldedMemOp, and the plain `mov %@, [rax]` form.
+ (BOOL)loadHome:(XTIRValue*)res memop:(NSString*)memop width:(NSUInteger)w
             out:(NSMutableString*)out
    {
    NSString* home = sHome[@(res.valueId)];
    if (!home || [self isXmmHome:home])
        return NO;
    // A home the address itself names is fine too: one mov reads its address
    // before it writes the destination (`mov edi, [r9 + rdi*4]`). Refusing it
    // staged sort_small's inner-loop load through edx and a copy, once its
    // index and the loaded value were given one register (2026-11-02).
    // A byte or a halfword is zero-extended into the whole register, as
    // clang loads one: `mov dil, [..]` writes part of rdi and merges with the
    // rest, a dependency on whatever rdi held (sieve, mem_copy).
    if (w == 1 || w == 2)
        [out appendFormat:@"\tmovzx\t%@, %@ ptr %@\n", [self regView:home width:4], w == 1 ? @"byte" : @"word", memop];
    else
        [out appendFormat:@"\tmov\t%@, %@\n", [self regView:home width:w], memop];
    return YES;
    }

// Move a value between its HOME register and a GP register, choosing the
// cross-file instruction when the home is an xmm one. `mov ecx, xmm9` is not an
// instruction: between the integer and FP files it is movd (32) / movq (64).
// Floats are homed now, and a Load or Store of float BITS still goes through a
// GP register, so both directions occur.
//
// Added AFTER the call sites were rewritten, deliberately: the other way round,
// a mechanical rewrite matches this method's own else branch and it calls
// itself. That is a stack overflow, and it surfaces as EXC_BAD_ACCESS inside
// CoreFoundation string code, which looks nothing like recursion.
+ (BOOL)isXmmHome:(NSString*)r { return [r hasPrefix:@"xmm"]; }

+ (void)movFromHome:(NSString*)home width:(NSUInteger)w
               into:(NSString*)dst out:(NSMutableString*)out
{
    if ([self isXmmHome:home])
        [out appendFormat:@"\t%@\t%@, %@\n", w >= 8 ? @"movq" : @"movd", dst, home];
    else
        [out appendFormat:@"\tmov\t%@, %@\n", dst, [self regView:home width:w]];
}

+ (void)movIntoHome:(NSString*)home width:(NSUInteger)w
               from:(NSString*)src out:(NSMutableString*)out
{
    if ([self isXmmHome:home])
        [out appendFormat:@"\t%@\t%@, %@\n", w >= 8 ? @"movq" : @"movd", home, src];
    else
        [out appendFormat:@"\tmov\t%@, %@\n", [self regView:home width:w], src];
}

// ── Copy-propagation peephole ────────────────────────────────────────────
//
// The value model stages many values through the scratch registers (rax/rcx/
// rdx) — e.g. `mov edx, r14d ; mov [r12+rcx*4], edx` or the phi-copy chain
// `mov eax, r14d ; mov ebx, eax`. When a `mov Dscratch, S` is immediately
// consumed and Dscratch is dead afterwards, forward S into the consumer and
// drop the mov. Only the DELETED move's destination must be scratch (rax/rcx/
// rdx) — those never live across a block boundary or call, so the dead-out
// assumption at a label/branch/call is sound. Substitution is EXACT-WIDTH
// (string match): a 32-bit `mov ecx, ebx` feeding a 64-bit `[…+rcx*4]` address
// is left alone, because its implicit zero-extension into rcx is load-bearing.

// register token → 64-bit canonical name (nil if not a GP register).
static NSDictionary<NSString*, NSString*>* x86Canon(void)
    {
    static NSDictionary* d = nil;
    if (!d)
        {
        NSMutableDictionary* m = [NSMutableDictionary dictionary];
        NSArray* bases = @[ @"a", @"b", @"c", @"d" ];
        NSArray* r64 = @[ @"rax", @"rbx", @"rcx", @"rdx" ];
        for (NSUInteger i = 0; i < bases.count; i++)
            {
            NSString *b = bases[i], *c = r64[i];
            m[c] = c;                                      // rax/rbx/rcx/rdx
            m[[NSString stringWithFormat:@"e%@x", b]] = c; // eax/ebx/ecx/edx
            m[[b stringByAppendingString:@"x"]] = c;       // ax/bx/cx/dx
            m[[b stringByAppendingString:@"l"]] = c;       // al/bl/cl/dl
            }
        for (NSString* nm in @[ @"si", @"di", @"bp", @"sp" ])
            {
            NSString* c = [@"r" stringByAppendingString:nm];
            m[c] = c;
            m[[@"e" stringByAppendingString:nm]] = c;
            m[nm] = c;
            m[[nm stringByAppendingString:@"l"]] = c;
            }
        for (int n = 8; n <= 15; n++)
            {
            NSString* c = [NSString stringWithFormat:@"r%d", n];
            m[c] = c;
            m[[c stringByAppendingString:@"d"]] = c;
            m[[c stringByAppendingString:@"w"]] = c;
            m[[c stringByAppendingString:@"b"]] = c;
            }
        d = m;
        }
    return d;
    }

// All width-views (rcx,ecx,cx,cl) of a 64-bit canonical register.
static NSArray<NSString*>* x86ViewsFor(NSString* canon)
    {
    static NSMutableDictionary<NSString*, NSArray*>* inv = nil;
    if (!inv)
        {
        inv = [NSMutableDictionary dictionary];
        [x86Canon() enumerateKeysAndObjectsUsingBlock:^(NSString* k, NSString* v, BOOL* s) {
          NSMutableArray* a = [inv[v] mutableCopy] ?: [NSMutableArray array];
          [a addObject:k];
          inv[v] = a;
        }];
        }
    return inv[canon] ?: @[];
    }

// Whole-token (register-delimited) presence / replacement in an operand string.
// Does s mention tok as a whole word (no letter, digit or '_' either side)? The
// same test as the regex (?<![A-Za-z0-9_])tok(?![A-Za-z0-9_]), done as a literal
// search: tok is always a register name, and building a regex per call made the
// copy-prop peephole the whole of a long function's compile time (bug 621).
static BOOL x86IsWordChar(unichar c)
    {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_';
    }
static BOOL x86Mentions(NSString* s, NSString* tok)
    {
    NSUInteger n = s.length, tl = tok.length;
    if (tl == 0)
        return NO;
    NSRange r = NSMakeRange(0, n);
    while (r.length >= tl)
        {
        NSRange f = [s rangeOfString:tok options:NSLiteralSearch range:r];
        if (f.location == NSNotFound)
            return NO;
        BOOL before = f.location > 0 && x86IsWordChar([s characterAtIndex:f.location - 1]);
        NSUInteger e = f.location + tl;
        BOOL after = e < n && x86IsWordChar([s characterAtIndex:e]);
        if (!before && !after)
            return YES;
        r = NSMakeRange(f.location + 1, n - f.location - 1);
        }
    return NO;
    }
// Escape a literal string for use as a regex replacement TEMPLATE — `$`
// introduces a capture-group reference and `\` is the escape, so both must be
// backslash-escaped. Apple's Foundation has +escapedTemplateForString: for this;
// GNUstep's does not, so spell it out (portable, and cheap for these operands).
static NSString* x86EscapeTemplate(NSString* to)
    {
    return [[to stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]
        stringByReplacingOccurrencesOfString:@"$"
                                  withString:@"\\$"];
    }
static NSString* x86Subst(NSString* s, NSString* from, NSString* to)
    {
    NSString* pat = [NSString stringWithFormat:@"(?<![A-Za-z0-9_])%@(?![A-Za-z0-9_])", from];
    NSRange r = NSMakeRange(0, s.length);
    NSRegularExpression* re = [NSRegularExpression regularExpressionWithPattern:pat options:0 error:nil];
    return XTRegexReplace(re, s, x86EscapeTemplate(to));
    }

// Intel-syntax line → operand array (nil for labels/directives/comments/blank);
// *mnemOut set to the mnemonic. Operands split on ", " (this backend never emits
// a comma inside a `[base + idx*scale]` memory operand).
+ (NSArray<NSString*>*)x86Parse:(NSString*)line mnem:(NSString**)mnemOut
    {
    NSString* t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (t.length == 0 || [t hasSuffix:@":"] || [t hasPrefix:@"."] || [t hasPrefix:@"#"])
        return nil;
    NSRange sp = [t rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet]];
    if (sp.location == NSNotFound)
        {
        if (mnemOut)
            *mnemOut = t;
        return @[];
        }
    if (mnemOut)
        *mnemOut = [t substringToIndex:sp.location];
    NSString* rest = [[t substringFromIndex:sp.location]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSMutableArray* ops = [[rest componentsSeparatedByString:@", "] mutableCopy];
    for (NSUInteger i = 0; i < ops.count; i++)
        ops[i] = [ops[i] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    return ops;
    }

// Mnemonics whose operand 0 is a written destination register.
static BOOL x86WritesOp0(NSString* m)
    {
    static NSSet* s = nil;
    if (!s)
        s = [NSSet setWithArray:@[ @"mov", @"movzx", @"movsx", @"movsxd", @"lea", @"vmovd",
                                   @"add", @"sub", @"imul", @"and", @"or", @"xor", @"neg", @"not",
                                   @"sar", @"shl", @"shr", @"inc", @"dec", @"cmove", @"cmovne", @"cmovl",
                                   @"cmovg", @"cmovle", @"cmovge", @"cmovb", @"cmova", @"cmovbe", @"cmovae" ]];
    return [s containsObject:m];
    }
// Mnemonics that transfer control (a scratch reg is dead-out past them).
static BOOL x86IsCtrl(NSString* m)
    {
    return [m hasPrefix:@"j"] || [m isEqualToString:@"call"] || [m isEqualToString:@"ret"];
    }
// Mnemonics with IMPLICIT rax/rdx clobbers (not visible in the operand list) —
// a hard barrier for the copy-prop scan, which reasons only about explicit ops.
static BOOL x86ImplicitClobber(NSString* m)
    {
    static NSSet* s = nil;
    if (!s)
        s = [NSSet setWithArray:@[ @"div", @"idiv", @"mul", @"cqo", @"cdq",
                                   @"cwd", @"cdqe", @"cbw", @"cwde" ]];
    return [s containsObject:m];
    }
// Variable shift/rotate — the count operand MUST be `cl` (or an immediate), so an
// `mov cl, r` feeding one cannot be forwarded (`shl eax, r12b` is illegal).
static BOOL x86IsShift(NSString* m)
    {
    static NSSet* s = nil;
    if (!s)
        s = [NSSet setWithArray:@[ @"shl", @"shr", @"sar", @"sal",
                                   @"rol", @"ror", @"rcl", @"rcr" ]];
    return [s containsObject:m];
    }

+ (NSString*)peepholeCopyProp:(NSString*)text
    {
    NSMutableArray<NSString*>* lines = [[text componentsSeparatedByString:@"\n"] mutableCopy];
    // Each line's parse, by its text: the scan restarts after every rewrite and
    // re-reads the same lines many times over, and parsing them again each time
    // was most of a long function's compile time (bug 621).
    NSMutableDictionary<NSString*, NSArray*>* parsed = [NSMutableDictionary dictionary];
    NSArray* (^parse)(NSString*, NSString**) = ^NSArray*(NSString* ln, NSString** mnemOut) {
      NSArray* hit = parsed[ln];
      if (!hit)
          {
          NSString* m = nil;
          NSArray* ops = [self x86Parse:ln mnem:&m];
          hit = @[ ops ?: (id)[NSNull null], m ?: (id)[NSNull null] ];
          parsed[ln] = hit;
          }
      if (mnemOut)
          *mnemOut = hit[1] == [NSNull null] ? nil : hit[1];
      return hit[0] == [NSNull null] ? nil : hit[0];
    };
    // reach[k]: the furthest line candidate k's scans read, for the candidates
    // already tried in this pass. A rewrite at line i changes only line i (gone)
    // and its consumer (after i), so a candidate that never read as far as i
    // fails again exactly as before; the scan resumes at the first one that did,
    // instead of at the top. Same rewrites, in the same order (bug 621).
    NSMutableArray<NSNumber*>* reach = [NSMutableArray array];
    NSUInteger start = 0;
    BOOL again = YES;
    while (again)
        {
        again = NO;
        for (NSUInteger i = start; i + 1 < lines.count; i++)
            {
            while (reach.count <= i)
                [reach addObject:@0];
            reach[i] = @(i);
            void (^touch)(NSUInteger) = ^(NSUInteger at) {
              if (at > reach[i].unsignedIntegerValue)
                  reach[i] = @(at);
            };
            NSString* mm = nil;
            NSArray* mo = parse(lines[i], &mm);
            if (!mo || mo.count != 2 || ![mm isEqualToString:@"mov"])
                continue;
            NSString *D = mo[0], *S = mo[1];
            if ([D isEqualToString:S])
                continue;
            NSString* dcanon = x86Canon()[D];
            if (!dcanon)
                continue; // D not a bare register
            if (!([dcanon isEqualToString:@"rax"] || [dcanon isEqualToString:@"rcx"] || [dcanon isEqualToString:@"rdx"]))
                continue; // D must be scratch
            if (!x86Canon()[S])
                continue; // S must be a bare register

            NSString* scanon = x86Canon()[S];
            NSArray<NSString*>* dviews = x86ViewsFor(dcanon);
            BOOL (^reads)(NSString*) = ^BOOL(NSString* ln) {
              for (NSString* v in dviews)
                  if (x86Mentions(ln, v))
                      return YES;
              return NO;
            };

            // Forward-scan for the consumer — the first line that uses D as a source,
            // through "transparent" lines only. Stop (no transform) at a control
            // transfer, an implicit rax/rdx clobber, a write to S, a redefinition of
            // D, or a block boundary. (Adjacency isn't required: the value is often
            // computed between the mov and its store.)
            NSInteger cons = -1;
            for (NSUInteger j = i + 1; j < lines.count; j++)
                {
                NSString* jm = nil;
                touch(j);
                NSArray* jo = parse(lines[j], &jm);
                if (!jo)
                    {
                    NSString* tr = [lines[j] stringByTrimmingCharactersInSet:
                                                 [NSCharacterSet whitespaceCharacterSet]];
                    if (tr.length == 0)
                        continue;
                    break; // label/directive
                    }
                if (x86IsCtrl(jm) || x86ImplicitClobber(jm))
                    break;
                BOOL wr0 = x86WritesOp0(jm) && jo.count >= 1 && x86Canon()[jo[0]] != nil;
                if (wr0 && [x86Canon()[jo[0]] isEqualToString:scanon])
                    break; // S clobbered
                NSUInteger srcStart = wr0 ? 1 : 0;
                BOOL dInSrc = NO;
                for (NSUInteger k = srcStart; k < jo.count; k++)
                    if ([dviews indexOfObjectPassingTest:^BOOL(NSString* v, NSUInteger idx, BOOL* st) {
                          return x86Mentions(jo[k], v);
                        }] != NSNotFound)
                        {
                        dInSrc = YES;
                        break;
                        }
                if (dInSrc)
                    {
                    // D is an accumulator here (also written) → the mov is live; skip.
                    if (wr0 && [x86Canon()[jo[0]] isEqualToString:dcanon])
                        break;
                    cons = (NSInteger)j;
                    break;
                    }
                if (wr0 && [x86Canon()[jo[0]] isEqualToString:dcanon])
                    break; // D redefined (dead store)
                }
            if (cons < 0)
                continue;

            // Substitute exact-token D→S in the consumer's source operands.
            NSString* cm = nil;
            NSMutableArray* co = [parse(lines[cons], &cm) mutableCopy];
            // `cl` as a shift count must stay `cl`; never forward it into a shift.
            if (x86IsShift(cm) && [dcanon isEqualToString:@"rcx"])
                continue;
            BOOL cWr0 = x86WritesOp0(cm) && co.count >= 1 && x86Canon()[co[0]] != nil;
            BOOL used = NO;
            for (NSUInteger k = (cWr0 ? 1 : 0); k < co.count; k++)
                if (x86Mentions(co[k], D))
                    {
                    co[k] = x86Subst(co[k], D, S);
                    used = YES;
                    }
            if (!used)
                continue;

            // D (its whole register family) must be dead after the consumer. SOUND
            // basis: a scratch register (rax/rcx/rdx) is NEVER live INTO a basic
            // block — the backend reloads it before use at every branch target — so
            // the only reads of THIS definition are on the straight-line path until
            // D is redefined. Scan the rest of the function linearly (through labels
            // and branches): a read of D-family before any kill ⇒ live (skip); a
            // pure redefinition, or reaching the end with no read ⇒ dead. This is
            // what makes the ARC null-check safe: `cmp p,#; jb .skip; addw [p-2],1`
            // has a later `[rax-2]` read, so the mov into rax is kept.
            BOOL dead = YES;
            for (NSUInteger j = (NSUInteger)cons + 1; j < lines.count; j++)
                {
                NSString* jm = nil;
                touch(j);
                NSArray* jo = parse(lines[j], &jm);
                if (!jo)
                    {
                    // the asm may read it
                    if (XTX86IsAsmMark([lines[j] stringByTrimmingCharactersInSet:
                                                     [NSCharacterSet whitespaceCharacterSet]]))
                        {
                        dead = NO;
                        break;
                        }
                    // The ARC forward stubs (#636) come after the function's
                    // last block and are reached only by a jump: nothing past
                    // here reads a value of the body. As the port.
                    if ([[lines[j] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] hasPrefix:@".L_arcf_"])
                        break;
                    continue; // label/directive/blank
                    }
                // hidden rax/rdx use → assume live
                if (x86ImplicitClobber(jm))
                    {
                    dead = NO;
                    break;
                    }
                if (reads(lines[j]))
                    {
                    // A pure overwrite of exactly D (same width), with D absent from
                    // the sources, KILLS the old value before it is read.
                    BOOL pureDef = x86WritesOp0(jm) && jo.count >= 1 && [jo[0] isEqualToString:D];
                    BOOL srcReads = NO;
                    if (pureDef)
                        for (NSUInteger k = 1; k < jo.count; k++)
                            if (reads(jo[k]))
                                srcReads = YES;
                    dead = pureDef && !srcReads;
                    break;
                    }
                }
            if (!dead)
                continue;

            NSString* lead = [lines[cons] substringToIndex:
                                              [lines[cons] rangeOfString:cm].location]; // keep indentation
            lines[cons] = [NSString stringWithFormat:@"%@%@\t%@", lead, cm,
                                                     [co componentsJoinedByString:@", "]];
            [lines removeObjectAtIndex:i];
            NSUInteger from = 0;
            while (reach[from].unsignedIntegerValue < i)
                from++;
            [reach removeObjectsInRange:NSMakeRange(from, reach.count - from)];
            start = from;
            again = YES;
            break;
            }
        }
    return [lines componentsJoinedByString:@"\n"];
    }

// Thread-safe ARC (private:docs/Design/threading.md §4.1) — see the arm64 backend for
// why the decision is made here rather than in the xtcg main: the backend has
// more than one caller and only one of them parses command lines.
// The x86-64 matrix kernel, emitted once per module that calls it (idiom-matmul
// puts the call in front of a recognised matrix-multiply nest; private:
// docs/Design/simd-sme-plan.md). One body per vector tier: base (SSE2, xmm),
// avx2 (ymm) and avx512 (zmm); under runtime dispatch all three, picked at
// load like any dispatched function.
//
//   bool __xt_x86_gemm_<f32|f64>_<tier>(T* A, T* B, T* C, u64 M | N << 32,
//                                       u32 K, u32 lda, u32 ldb, u32 ldc)
//
// For each row of C, a block of accumulators along j, k in order, each step a
// broadcast A[i][k] times a row of B, MULTIPLIED THEN ADDED: never fused, as
// the loop and every tier do on x86-64, so the result is the loop's bit for bit
// whichever tier runs. Columns that do not fill a vector go one at a time with
// mulss/addss, the loop's own instructions. K is taken 256 at a time, C
// holding each element's partial sum between blocks (exact, so still the
// loop's order). Returns 0 without touching memory
// (the caller runs the loop) when an index would wrap 32 bits, the rows of C
// overlap (ldc < N), C overlaps A or B, or A or B holds a NaN (which NaN an
// operation returns depends on operand order, and the kernel's order is not
// the loop's).
// The k block (above): 256 rows of B, 256 x 64 columns x 4 bytes = 64 KB of
// f32 for a two-row pass over a tile 64 columns wide.
enum { XG_KC = 256 };
// fused (a `_fast` name, #993): at the AVX tiers each step of a sum is one
// vfmadd231, the vector body's and the scalar tail's alike, still in k order,
// so each element is clang's -mfma loop's bit for bit (a NaN in A or B still
// returns 0, and the fused loop runs). The base tier ignores it.
// The skinny product's kernels (#927): ParSkinny's outputs for m <= 8 rows of
// x and a row-contiguous weight of f32, bf16 or f16 (t 0, 1, 2); tier 1 base,
// 2 avx2, 3 avx512. The port's x86SkinnyKernel carries the contract; the text
// is identical.
static NSString* xsRow(unsigned r, int off) {
    unsigned g = r / 4, q = r % 4;
    const char* p = g == 0 ? "rbx" : (g == 1 ? "rbp" : (g == 2 ? "r13" : "r14"));
    const char* ix = q == 0 ? "" : (q == 1 ? " + rcx" : (q == 2 ? " + rcx*2" : " + rdx"));
    if (off == 0)
        return [NSString stringWithFormat:@"[%s%s]", p, ix];
    return [NSString stringWithFormat:@"[%s%s + %d]", p, ix, off];
}

static void xsWiden(NSMutableString* o, unsigned t, const char* R, int d, const char* HW, NSString* src) {
    if (t == 1)
        [o appendFormat:@"\tvpmovzxwd\t%s%d, %s ptr %@\n\tvpslld\t%s%d, %s%d, 16\n", R, d, HW, src, R, d, R, d];
    else
        [o appendFormat:@"\tvcvtph2ps\t%s%d, %s ptr %@\n", R, d, HW, src];
}

static void xsPair(NSMutableString* o, const char* mh, const char* ml, const char* R, int s, int a, int b, int hi, int lo) {
    if (hi < 0)
        [o appendFormat:@"\t%s\t%s%d, %s%d, %s%d\n\t%s\t%s%d, %s%d, %s%d\n", mh, R, s, R, a, R, b, ml, R, a, R, a, R, b];
    else
        [o appendFormat:@"\t%s\t%s%d, %s%d, %s%d, %d\n\t%s\t%s%d, %s%d, %s%d, %d\n", mh, R, s, R, a, R, b, hi, ml, R, a, R, a, R, b, lo];
}

static void xsTranspose(NSMutableString* o, const char* R, unsigned vl, int* tr) {
    int sp = (int)vl, lo[8], hi[8], d[16], e[16];
    for (unsigned p = 0; p < vl / 2; p++) {
        int a = (int)(2 * p);
        xsPair(o, "vunpckhps", "vunpcklps", R, sp, a, a + 1, -1, -1);
        lo[p] = a; hi[p] = sp; sp = a + 1;
    }
    for (unsigned q = 0; q < vl / 4; q++)
        for (unsigned h = 0; h < 2; h++) {
            int a = h == 0 ? lo[2 * q] : hi[2 * q];
            int b = h == 0 ? lo[2 * q + 1] : hi[2 * q + 1];
            xsPair(o, "vshufps", "vshufps", R, sp, a, b, 238, 68);
            d[4 * q + 2 * h] = a; d[4 * q + 2 * h + 1] = sp; sp = b;
        }
    if (vl == 8) {
        for (unsigned c = 0; c < 4; c++) {
            int a = d[c];
            xsPair(o, "vperm2f128", "vperm2f128", R, sp, a, d[4 + c], 49, 32);
            tr[c] = a; tr[c + 4] = sp; sp = d[4 + c];
        }
        return;
    }
    for (unsigned r = 0; r < 2; r++)
        for (unsigned c = 0; c < 4; c++) {
            int a = d[8 * r + c], b = d[8 * r + 4 + c];
            xsPair(o, "vshuff32x4", "vshuff32x4", R, sp, a, b, 221, 136);
            e[8 * r + c] = a; e[8 * r + 4 + c] = sp; sp = b;
        }
    for (unsigned c = 0; c < 8; c++) {
        int a = e[c], b = e[8 + c];
        xsPair(o, "vshuff32x4", "vshuff32x4", R, sp, a, b, 221, 136);
        tr[c] = a; tr[c + 8] = sp; sp = b;
    }
}

static void xsRowPtrs(NSMutableString* o, int groups) {
    [o appendString:@"\tmov\trbx, rax\n\timul\trbx, rcx\n\tadd\trbx, r9\n"];
    if (groups > 1)
        [o appendString:@"\tlea\trbp, [rbx + rcx*4]\n"];
    if (groups > 2)
        [o appendString:@"\tlea\tr13, [rbp + rcx*4]\n\tlea\tr14, [r13 + rcx*4]\n"];
}

static void xsStep(NSMutableString* o, int groups, int by) {
    for (int g = 0; g < groups; g++)
        [o appendFormat:@"\tadd\t%s, %d\n", g == 0 ? "rbx" : (g == 1 ? "rbp" : (g == 2 ? "r13" : "r14")), by];
}

static void xsRowsPass(NSMutableString* o, unsigned t, unsigned m, const char* b, const char* R, const char* W, const char* HW, int vl, int es) {
    int groups = vl / 4, xmp = m == 1 ? 1 : 8, a0 = vl == 16 ? 24 : 12, bc = vl + 1, pr = vl + 2;
    [o appendFormat:@"%sb:\n\tmov\tr11, rsi\n\tsub\tr11, rax\n\tcmp\tr11, %d\n\tjb\t%sd\n", b, vl, b];
    xsRowPtrs(o, groups);
    [o appendString:@"\tmov\trdi, r8\n"];
    for (unsigned i = 0; i < m; i++)
        [o appendFormat:@"\tvxorps\t%s%d, %s%d, %s%d\n", R, a0 + (int)i, R, a0 + (int)i, R, a0 + (int)i];
    [o appendFormat:@"\tmov\tr11, [rsp+352]\n%sk:\n\tcmp\tr11, %d\n\tjb\t%st\n", b, vl, b];
    for (int r = 0; r < vl; r++) {
        if (t == 0)
            [o appendFormat:@"\tvmovups\t%s%d, %s ptr %@\n", R, r, W, xsRow((unsigned)r, 0)];
        else
            xsWiden(o, t, R, r, HW, xsRow((unsigned)r, 0));
    }
    int tr[16];
    xsTranspose(o, R, (unsigned)vl, tr);
    for (int e = 0; e < vl; e++)
        for (unsigned i = 0; i < m; i++) {
            int a = a0 + (int)i;
            [o appendFormat:@"\tvbroadcastss\t%s%d, dword ptr [rdi + %d]\n\tvmulps\t%s%d, %s%d, %s%d\n\tvaddps\t%s%d, %s%d, %s%d\n",
                            R, bc, (e * xmp + (int)i) * 4, R, pr, R, bc, R, tr[e], R, a, R, a, R, pr];
        }
    xsStep(o, groups, vl * es);
    [o appendFormat:@"\tadd\trdi, %d\n\tsub\tr11, %d\n\tjmp\t%sk\n", vl * xmp * 4, vl, b];
    [o appendFormat:@"%st:\n\ttest\tr11, r11\n\tjz\t%ss\n", b, b];
    for (int r = 0; r < vl; r++) {
        NSString* src = xsRow((unsigned)r, 0);
        if (t == 0)
            [o appendFormat:@"\tmov\tr15d, dword ptr %@\n\tmov\tdword ptr [rsp + %d], r15d\n", src, 256 + 4 * r];
        else if (t == 1)
            [o appendFormat:@"\tmovzx\tr15d, word ptr %@\n\tshl\tr15d, 16\n\tmov\tdword ptr [rsp + %d], r15d\n", src, 256 + 4 * r];
        else
            [o appendFormat:@"\tmovzx\tr15d, word ptr %@\n\tmov\tword ptr [rsp + %d], r15w\n", src, 320 + 2 * r];
    }
    if (t == 2)
        [o appendFormat:@"\tvcvtph2ps\t%s0, %s ptr [rsp + 320]\n", R, HW];
    else
        [o appendFormat:@"\tvmovups\t%s0, %s ptr [rsp + 256]\n", R, W];
    for (unsigned i = 0; i < m; i++) {
        int a = a0 + (int)i;
        [o appendFormat:@"\tvbroadcastss\t%s%d, dword ptr [rdi + %d]\n\tvmulps\t%s%d, %s%d, %s0\n\tvaddps\t%s%d, %s%d, %s%d\n",
                        R, bc, (int)i * 4, R, pr, R, bc, R, R, a, R, a, R, pr];
    }
    xsStep(o, groups, es);
    [o appendFormat:@"\tadd\trdi, %d\n\tdec\tr11\n\tjmp\t%st\n", xmp * 4, b];
    [o appendFormat:@"%ss:\n\tlea\tr15, [r10 + rax*4]\n", b];
    for (unsigned i = 0; i < m; i++) {
        [o appendFormat:@"\tvmovups\t%s ptr [r15], %s%d\n", W, R, a0 + (int)i];
        if (i + 1 < m)
            [o appendString:@"\tadd\tr15, r12\n"];
    }
    [o appendFormat:@"\tadd\trax, %d\n\tjmp\t%sb\n%sd:\n", vl, b, b];
}

static void xsColsPass(NSMutableString* o, unsigned m, const char* b, const char* R, const char* W, BOOL v512) {
    unsigned vv = v512 ? (m <= 7 ? 4 : 2) : (m <= 3 ? 4 : (m <= 6 ? 2 : 1));
    int vb = v512 ? 64 : 32, run = (int)vv * vb / 4, bc = v512 ? 30 : 14, pr = bc + 1;
    [o appendFormat:@"\txor\tr13d, r13d\n%skb:\n\tmov\tr14, [rsp+352]\n\tsub\tr14, r13\n\tcmp\tr14, 4\n\tjbe\t%skc\n\tmov\tr14, 4\n%skc:\n\txor\teax, eax\n", b, b, b];
    [o appendFormat:@"%sb:\n\tmov\tr11, rsi\n\tsub\tr11, rax\n\tcmp\tr11, %d\n\tjb\t%sbe\n\tmov\trbx, r13\n\timul\trbx, rcx\n\tadd\trbx, r9\n\tlea\trbx, [rbx + rax*4]\n", b, run, b];
    if (m == 1)
        [o appendString:@"\tlea\trdi, [r8 + r13*4]\n"];
    else
        [o appendString:@"\tmov\trdi, r13\n\tshl\trdi, 5\n\tadd\trdi, r8\n"];
    [o appendFormat:@"\tlea\tr15, [r10 + rax*4]\n\ttest\tr13, r13\n\tjnz\t%sl\n", b];
    for (unsigned a = 0; a < m * vv; a++)
        [o appendFormat:@"\tvxorps\t%s%d, %s%d, %s%d\n", R, (int)a, R, (int)a, R, (int)a];
    [o appendFormat:@"\tjmp\t%sz\n%sl:\n", b, b];
    for (unsigned i = 0; i < m; i++) {
        for (unsigned v = 0; v < vv; v++)
            [o appendFormat:@"\tvmovups\t%s%d, %s ptr [r15 + %d]\n", R, (int)(i * vv + v), W, (int)v * vb];
        if (i + 1 < m)
            [o appendString:@"\tadd\tr15, r12\n"];
    }
    [o appendFormat:@"%sz:\n\tmov\tr11, r14\n%sk:\n\ttest\tr11, r11\n\tjz\t%ss\n", b, b, b];
    for (unsigned i = 0; i < m; i++) {
        [o appendFormat:@"\tvbroadcastss\t%s%d, dword ptr [rdi + %d]\n", R, bc, (int)i * 4];
        for (unsigned v = 0; v < vv; v++) {
            int a = (int)(i * vv + v);
            [o appendFormat:@"\tvmulps\t%s%d, %s%d, %s ptr [rbx + %d]\n\tvaddps\t%s%d, %s%d, %s%d\n", R, pr, R, bc, W, (int)v * vb, R, a, R, a, R, pr];
        }
    }
    [o appendFormat:@"\tadd\trbx, rcx\n\tadd\trdi, %d\n\tdec\tr11\n\tjmp\t%sk\n%ss:\n\tlea\tr15, [r10 + rax*4]\n", m == 1 ? 4 : 32, b, b];
    for (unsigned i = 0; i < m; i++) {
        for (unsigned v = 0; v < vv; v++)
            [o appendFormat:@"\tvmovups\t%s ptr [r15 + %d], %s%d\n", W, (int)v * vb, R, (int)(i * vv + v)];
        if (i + 1 < m)
            [o appendString:@"\tadd\tr15, r12\n"];
    }
    [o appendFormat:@"\tadd\trax, %d\n\tjmp\t%sb\n%sbe:\n\tadd\tr13, r14\n\tcmp\tr13, [rsp+352]\n\tjb\t%skb\n", run, b, b, b];
}

static void xsLanesPass(NSMutableString* o, unsigned t, unsigned m, const char* b, int es) {
    [o appendFormat:@"%sb:\n\tmov\tr11, rsi\n\tsub\tr11, rax\n\tcmp\tr11, 8\n\tjb\t%sd\n", b, b];
    xsRowPtrs(o, 2);
    [o appendString:@"\tmov\trdi, r8\n"];
    for (int j = 0; j < 8; j++)
        [o appendFormat:@"\tvxorps\tymm%d, ymm%d, ymm%d\n", j, j, j];
    [o appendFormat:@"\tmov\tr11, [rsp+352]\n%sk:\n\tcmp\tr11, 8\n\tjb\t%st\n", b, b];
    if (t != 0)
        for (int j = 0; j < 8; j++) {
            xsWiden(o, t, "ymm", 11, "xmmword", xsRow((unsigned)j, 0));
            [o appendFormat:@"\tvmovups\tymmword ptr [rsp + %d], ymm11\n", 32 * j];
        }
    for (int e = 0; e < 8; e++) {
        [o appendFormat:@"\tvmovups\tymm8, ymmword ptr [rdi + %d]\n", 32 * e];
        for (int j = 0; j < 8; j++) {
            if (t == 0)
                [o appendFormat:@"\tvbroadcastss\tymm9, dword ptr %@\n", xsRow((unsigned)j, 4 * e)];
            else
                [o appendFormat:@"\tvbroadcastss\tymm9, dword ptr [rsp + %d]\n", 32 * j + 4 * e];
            [o appendFormat:@"\tvmulps\tymm10, ymm8, ymm9\n\tvaddps\tymm%d, ymm%d, ymm10\n", j, j];
        }
    }
    xsStep(o, 2, 8 * es);
    [o appendFormat:@"\tadd\trdi, 256\n\tsub\tr11, 8\n\tjmp\t%sk\n", b];
    [o appendFormat:@"%st:\n\ttest\tr11, r11\n\tjz\t%ss\n\tvmovups\tymm8, ymmword ptr [rdi]\n", b, b];
    for (int j = 0; j < 8; j++) {
        NSString* src = xsRow((unsigned)j, 0);
        if (t == 0)
            [o appendFormat:@"\tvbroadcastss\tymm9, dword ptr %@\n", src];
        else if (t == 1)
            [o appendFormat:@"\tmovzx\tr15d, word ptr %@\n\tshl\tr15d, 16\n\tvmovd\txmm9, r15d\n\tvbroadcastss\tymm9, xmm9\n", src];
        else
            [o appendFormat:@"\tmovzx\tr15d, word ptr %@\n\tvmovd\txmm9, r15d\n\tvcvtph2ps\txmm9, xmm9\n\tvbroadcastss\tymm9, xmm9\n", src];
        [o appendFormat:@"\tvmulps\tymm10, ymm8, ymm9\n\tvaddps\tymm%d, ymm%d, ymm10\n", j, j];
    }
    xsStep(o, 2, es);
    [o appendFormat:@"\tadd\trdi, 32\n\tdec\tr11\n\tjmp\t%st\n%ss:\n", b, b];
    for (int j = 0; j < 8; j++)
        [o appendFormat:@"\tvmovups\tymmword ptr [rsp + %d], ymm%d\n", 32 * j, j];
    [o appendString:@"\tlea\tr15, [r10 + rax*4]\n"];
    for (unsigned i = 0; i < m; i++) {
        for (int j = 0; j < 8; j++)
            [o appendFormat:@"\tmov\tr11d, dword ptr [rsp + %d]\n\tmov\tdword ptr [r15 + %d], r11d\n", 32 * j + 4 * (int)i, 4 * j];
        if (i + 1 < m)
            [o appendString:@"\tadd\tr15, r12\n"];
    }
    [o appendFormat:@"\tadd\trax, 8\n\tjmp\t%sb\n%sd:\n", b, b];
}

// ── The Crypto framework's kernels (#1794) ───────────────────────────────
// On the x86-64 rows __xc_crypto_caps(), __xc_aes_ctr(...) and __xc_ghash(...)
// are calls of these (XTIRLowering lowerIntrinsicCall:), and each is emitted
// once in a module that calls it, under a module-private label, as the matrix
// kernels are. They are leaves on rax, rcx, rdx, r8-r11 and xmm0-xmm7,
// volatile under System V and win64 alike but for xmm6 and xmm7, which win64
// keeps in the caller's home space while the kernel runs. No branch or address
// depends on a key or the data, and the vector registers that held either are
// cleared before they return. As the port.

// caps: bit 0 AES-NI, bit 1 PCLMULQDQ, bit 2 SHA-NI, each only with SSSE3 (the
// kernels' PSHUFB), asked once of cpuid (leaf 1 ECX bits 25, 1 and 9; leaf 7
// EBX bit 29 where the CPU has leaf 7) and kept in __xc_crypto_state (0 not
// asked yet, else 0x80 | the bits). rbx, which cpuid writes, waits in r8.
static NSString* xtX86CryptoCapsKernel(void) {
    return @"\t.text\n\t.p2align 4\n__xc_k_crypto_caps:\n"
            "\tmovzx\teax, byte ptr [rip + __xc_crypto_state]\n\ttest\teax, eax\n\tjz\t.Lxccaps_ask\n"
            "\tand\teax, 7\n\tret\n.Lxccaps_ask:\n"
            "\tmov\tr8, rbx\n\txor\teax, eax\n\txor\tecx, ecx\n\tcpuid\n\tmov\tr9d, eax\n"
            "\tmov\teax, 1\n\txor\tecx, ecx\n\tcpuid\n"
            "\tmov\tr10d, ecx\n\tshr\tr10d, 25\n\tand\tr10d, 1\n\tmov\tr11d, ecx\n\tand\tr11d, 2\n\tor\tr10d, r11d\n"
            "\tshr\tecx, 9\n\tand\tecx, 1\n\tneg\tecx\n\tmov\tr11d, ecx\n"
            "\txor\tebx, ebx\n\tcmp\tr9d, 7\n\tjb\t.Lxccaps_sha\n\tmov\teax, 7\n\txor\tecx, ecx\n\tcpuid\n"
            ".Lxccaps_sha:\n\tshr\tebx, 27\n\tand\tebx, 4\n\tor\tr10d, ebx\n\tand\tr10d, r11d\n\tor\tr10d, 128\n"
            "\tmov\teax, r10d\n\tmov\tbyte ptr [rip + __xc_crypto_state], al\n\tand\teax, 7\n"
            "\tmov\trbx, r8\n\tret\n";
}

// A 16-byte PSHUFB mask into xmm<x>, its two halves through r10 and xmm<t>.
static NSString* xtX86CryptoMask(unsigned x, unsigned t, const char* lo, const char* hi) {
    return [NSString stringWithFormat:@"\tmovabs\tr10, %s\n\tmovq\txmm%u, r10\n\tmovabs\tr10, %s\n\tmovq\txmm%u, r10\n"
                                      "\tpunpcklqdq\txmm%u, xmm%u\n", lo, x, hi, t, x, t];
}

// win64 keeps xmm6 and xmm7 in the caller's home space while a kernel runs;
// System V has no callee-saved vector register.
static NSString* xtX86CryptoSaveXmm(void) {
    return sWin64 ? @"\tmovdqu\txmmword ptr [rsp+8], xmm6\n\tmovdqu\txmmword ptr [rsp+24], xmm7\n" : @"";
}

// Clear xmm0-xmm5, then restore (win64) or clear xmm6 and xmm7.
static NSString* xtX86CryptoClearXmm(void) {
    NSMutableString* o = [NSMutableString string];
    for (unsigned r = 0; r < 6; r++)
        [o appendFormat:@"\tpxor\txmm%u, xmm%u\n", r, r];
    [o appendString:sWin64 ? @"\tmovdqu\txmm6, xmmword ptr [rsp+8]\n\tmovdqu\txmm7, xmmword ptr [rsp+24]\n"
                           : @"\tpxor\txmm6, xmm6\n\tpxor\txmm7, xmm7\n"];
    return o;
}

// Encrypt blocks xmm0..xmm(nb-1) under the FIPS 197 schedule at rk, r10
// pointing at its last round key: key 0 by PXOR, then AESENC with each middle
// key, 13 from r10-208 at 14 rounds, 11 from r10-176 at 12, 9 from r10-144 at
// 10 (rn the rounds; public, so a branch on it is fine), and AESENCLAST with
// the last. Each key passes through xmm4.
static NSString* xtX86CryptoAesBlocks(unsigned nb, const char* L, const char* rk, const char* rn) {
    NSMutableString* o = [NSMutableString stringWithFormat:@"\tmovdqu\txmm4, xmmword ptr [%s]\n", rk];
    for (unsigned b = 0; b < nb; b++)
        [o appendFormat:@"\tpxor\txmm%u, xmm4\n", b];
    [o appendFormat:@"\tcmp\t%s, 12\n\tjb\t.Lxcaes_%s10\n\tje\t.Lxcaes_%s12\n", rn, L, L];
    for (unsigned k = 13; k >= 1; k--) {
        if (k == 11)
            [o appendFormat:@".Lxcaes_%s12:\n", L];
        if (k == 9)
            [o appendFormat:@".Lxcaes_%s10:\n", L];
        [o appendFormat:@"\tmovdqu\txmm4, xmmword ptr [r10-%u]\n", k * 16];
        for (unsigned b = 0; b < nb; b++)
            [o appendFormat:@"\taesenc\txmm%u, xmm4\n", b];
    }
    [o appendString:@"\tmovdqu\txmm4, xmmword ptr [r10]\n"];
    for (unsigned b = 0; b < nb; b++)
        [o appendFormat:@"\taesenclast\txmm%u, xmm4\n", b];
    return o;
}

// aes_ctr(roundKeys, rounds, counter, src, dst, blocks): System V's rdi, esi,
// rdx, rcx, r8, r9d; win64's rcx, edx, r8, r9, then the stack above the home
// space, read into r11 and eax. The counter lives in xmm6 with each 32-bit
// lane in host order (PSHUFB by the mask in xmm7), so the last lane steps by
// PADDD of xmm5 = {0, 0, 0, 1}, mod 2^32, and the same PSHUFB gives each
// block. Four blocks at a time in xmm0-xmm3, then one; every block's source is
// read before its output is written, so src == dst is fine. The next counter
// is stored back. As the port.
static NSString* xtX86CryptoAesCtrKernel(void) {
    const char* rk = sWin64 ? "rcx" : "rdi";
    const char* rn = sWin64 ? "edx" : "esi";
    const char* cp = sWin64 ? "r8" : "rdx";
    const char* sr = sWin64 ? "r9" : "rcx";
    const char* ds = sWin64 ? "r11" : "r8";
    const char* nb = sWin64 ? "eax" : "r9d";
    NSMutableString* o = [NSMutableString stringWithString:@"\t.text\n\t.p2align 4\n__xc_k_aes_ctr:\n"];
    if (sWin64)
        [o appendString:@"\tmov\tr11, qword ptr [rsp+40]\n\tmov\teax, dword ptr [rsp+48]\n"];
    [o appendFormat:@"\ttest\t%s, %s\n\tjz\t.Lxcaes_ret\n", nb, nb];
    [o appendString:xtX86CryptoSaveXmm()];
    [o appendString:xtX86CryptoMask(7, 5, "0x0405060700010203", "0x0C0D0E0F08090A0B")];
    [o appendFormat:@"\tmov\tr10d, 1\n\tmovq\txmm5, r10\n\tpshufd\txmm5, xmm5, 21\n"
                     "\tmovdqu\txmm6, xmmword ptr [%s]\n\tpshufb\txmm6, xmm7\n"
                     "\tmov\tr10d, %s\n\tshl\tr10, 4\n\tadd\tr10, %s\n"
                     "\tcmp\t%s, 4\n\tjb\t.Lxcaes_tail\n.Lxcaes_four:\n", cp, rn, rk, nb];
    for (unsigned b = 0; b < 4; b++)
        [o appendFormat:@"\tmovdqa\txmm%u, xmm6\n\tpshufb\txmm%u, xmm7\n\tpaddd\txmm6, xmm5\n", b, b];
    [o appendString:xtX86CryptoAesBlocks(4, "f", rk, rn)];
    for (unsigned b = 0; b < 4; b++) {
        if (b == 0)
            [o appendFormat:@"\tmovdqu\txmm4, xmmword ptr [%s]\n", sr];
        else
            [o appendFormat:@"\tmovdqu\txmm4, xmmword ptr [%s+%u]\n", sr, b * 16];
        [o appendFormat:@"\tpxor\txmm%u, xmm4\n", b];
    }
    for (unsigned b = 0; b < 4; b++) {
        if (b == 0)
            [o appendFormat:@"\tmovdqu\txmmword ptr [%s], xmm0\n", ds];
        else
            [o appendFormat:@"\tmovdqu\txmmword ptr [%s+%u], xmm%u\n", ds, b * 16, b];
    }
    [o appendFormat:@"\tadd\t%s, 64\n\tadd\t%s, 64\n\tsub\t%s, 4\n\tcmp\t%s, 4\n\tjae\t.Lxcaes_four\n"
                     ".Lxcaes_tail:\n\ttest\t%s, %s\n\tjz\t.Lxcaes_end\n.Lxcaes_one:\n"
                     "\tmovdqa\txmm0, xmm6\n\tpshufb\txmm0, xmm7\n\tpaddd\txmm6, xmm5\n", sr, ds, nb, nb, nb, nb];
    [o appendString:xtX86CryptoAesBlocks(1, "o", rk, rn)];
    [o appendFormat:@"\tmovdqu\txmm4, xmmword ptr [%s]\n\tpxor\txmm0, xmm4\n\tmovdqu\txmmword ptr [%s], xmm0\n"
                     "\tadd\t%s, 16\n\tadd\t%s, 16\n\tsub\t%s, 1\n\tjnz\t.Lxcaes_one\n"
                     ".Lxcaes_end:\n\tpshufb\txmm6, xmm7\n\tmovdqu\txmmword ptr [%s], xmm6\n", sr, ds, sr, ds, nb, cp];
    [o appendString:xtX86CryptoClearXmm()];
    [o appendString:@".Lxcaes_ret:\n\tret\n"];
    return o;
}

// ghash(hTable, y, data, blocks): System V's rdi, rsi, rdx, ecx; win64's rcx,
// rdx, r8, r9d. y = (y ^ block) * H for each block. PSHUFB by the
// byte-reversing mask in xmm2 makes each 16 bytes one 128-bit value whose top
// bit is GCM's x^0, where four PCLMULQDQ give the 256-bit product xmm4:xmm3
// shifted right by one bit. The product moves left a bit and reduces modulo
// x^128 + x^7 + x^2 + x + 1 by shifts in the same bit order (the carry-less
// multiplication white paper's gfmul). Y stays byte-reversed in xmm0 and H in
// xmm1 between blocks. As the port.
static NSString* xtX86CryptoGhashKernel(void) {
    const char* hp = sWin64 ? "rcx" : "rdi";
    const char* yp = sWin64 ? "rdx" : "rsi";
    const char* dp = sWin64 ? "r8" : "rdx";
    const char* nb = sWin64 ? "r9d" : "ecx";
    NSMutableString* o = [NSMutableString stringWithFormat:@"\t.text\n\t.p2align 4\n__xc_k_ghash:\n\ttest\t%s, %s\n\tjz\t.Lxcgh_ret\n", nb, nb];
    [o appendString:xtX86CryptoSaveXmm()];
    [o appendString:xtX86CryptoMask(2, 3, "0x08090A0B0C0D0E0F", "0x0001020304050607")];
    [o appendFormat:@"\tmovdqu\txmm1, xmmword ptr [%s]\n\tpshufb\txmm1, xmm2\n"
                     "\tmovdqu\txmm0, xmmword ptr [%s]\n\tpshufb\txmm0, xmm2\n"
                     ".Lxcgh_loop:\n\tmovdqu\txmm3, xmmword ptr [%s]\n\tpshufb\txmm3, xmm2\n\tpxor\txmm0, xmm3\n", hp, yp, dp];
    [o appendString:@"\tmovdqa\txmm3, xmm0\n\tpclmulqdq\txmm3, xmm1, 0\n"
                     "\tmovdqa\txmm4, xmm0\n\tpclmulqdq\txmm4, xmm1, 17\n"
                     "\tmovdqa\txmm5, xmm0\n\tpclmulqdq\txmm5, xmm1, 16\n"
                     "\tpclmulqdq\txmm0, xmm1, 1\n\tpxor\txmm5, xmm0\n"
                     "\tmovdqa\txmm0, xmm5\n\tpslldq\txmm0, 8\n\tpsrldq\txmm5, 8\n\tpxor\txmm3, xmm0\n\tpxor\txmm4, xmm5\n"];
    [o appendString:@"\tmovdqa\txmm5, xmm3\n\tpsrld\txmm5, 31\n\tmovdqa\txmm6, xmm4\n\tpsrld\txmm6, 31\n"
                     "\tpslld\txmm3, 1\n\tpslld\txmm4, 1\n\tmovdqa\txmm7, xmm5\n\tpsrldq\txmm7, 12\n"
                     "\tpslldq\txmm6, 4\n\tpslldq\txmm5, 4\n\tpor\txmm3, xmm5\n\tpor\txmm4, xmm6\n\tpor\txmm4, xmm7\n"];
    [o appendString:@"\tmovdqa\txmm5, xmm3\n\tpslld\txmm5, 31\n\tmovdqa\txmm6, xmm3\n\tpslld\txmm6, 30\n"
                     "\tmovdqa\txmm7, xmm3\n\tpslld\txmm7, 25\n\tpxor\txmm5, xmm6\n\tpxor\txmm5, xmm7\n"
                     "\tmovdqa\txmm6, xmm5\n\tpsrldq\txmm6, 4\n\tpslldq\txmm5, 12\n\tpxor\txmm3, xmm5\n"
                     "\tmovdqa\txmm0, xmm3\n\tpsrld\txmm0, 1\n\tmovdqa\txmm5, xmm3\n\tpsrld\txmm5, 2\n"
                     "\tmovdqa\txmm7, xmm3\n\tpsrld\txmm7, 7\n\tpxor\txmm0, xmm5\n\tpxor\txmm0, xmm7\n\tpxor\txmm0, xmm6\n"
                     "\tpxor\txmm3, xmm0\n\tpxor\txmm4, xmm3\n\tmovdqa\txmm0, xmm4\n"];
    [o appendFormat:@"\tadd\t%s, 16\n\tsub\t%s, 1\n\tjnz\t.Lxcgh_loop\n"
                     "\tpshufb\txmm0, xmm2\n\tmovdqu\txmmword ptr [%s], xmm0\n", dp, nb, yp];
    [o appendString:xtX86CryptoClearXmm()];
    [o appendString:@".Lxcgh_ret:\n\tret\n"];
    return o;
}

static NSString* xtX86SkinnyKernel(unsigned t, unsigned tier, NSString* sym) {
    NSMutableString* o = [NSMutableString string];
    [o appendFormat:@"\t.text\n\t.p2align 4\n%@:\n", sym];
    if (tier == 1) {
        [o appendString:@"\txor\teax, eax\n\tret\n"];
        return o;
    }
    NSString* L = [@".Lxs_" stringByAppendingString:[sym stringByReplacingOccurrencesOfString:@"$" withString:@"_"]];
    const char* l = L.UTF8String;
    BOOL v512 = tier == 3;
    const char* R = v512 ? "zmm" : "ymm";
    const char* W = v512 ? "zmmword" : "ymmword";
    const char* HW = v512 ? "ymmword" : "xmmword";
    int vl = v512 ? 16 : 8, es = t == 0 || t == 3 ? 4 : 2;
    [o appendString:@"\tpush\trbx\n\tpush\trbp\n\tpush\tr12\n\tpush\tr13\n\tpush\tr14\n\tpush\tr15\n\tsub\trsp, 360\n"
                    @"\tmov\tr8, [rdi]\n\tmov\tr9, [rdi+8]\n\tmov\tr10, [rdi+16]\n\tmov\tr11, [rdi+24]\n\tmov\trsi, [rdi+32]\n"
                    @"\tmov\trax, [rdi+40]\n\tmov\t[rsp+352], rax\n\tmov\trcx, [rdi+48]\n\tmov\tr12, [rdi+56]\n"
                    @"\tlea\trdx, [rcx + rcx*2]\n\txor\teax, eax\n"];
    for (int m = 1; m <= 8; m++)
        [o appendFormat:@"\tcmp\tr11, %d\n\tje\t%s_m%d\n", m, l, m];
    [o appendFormat:@"\tjmp\t%s_ret\n", l];
    for (int m = 1; m <= 8; m++) {
        NSString* B = [NSString stringWithFormat:@"%s_m%d", l, m];
        const char* b = B.UTF8String;
        [o appendFormat:@"%s:\n", b];
        if (t == 3)
            xsColsPass(o, (unsigned)m, b, R, W, v512);
        else if (v512 || m <= 4)
            xsRowsPass(o, t, (unsigned)m, b, R, W, HW, vl, es);
        else
            xsLanesPass(o, t, (unsigned)m, b, es);
        [o appendFormat:@"\tjmp\t%s_ret\n", l];
    }
    [o appendFormat:@"%s_ret:\n\tadd\trsp, 360\n\tvzeroupper\n", l];
    [o appendString:@"\tpop\tr15\n\tpop\tr14\n\tpop\tr13\n\tpop\tr12\n\tpop\trbp\n\tpop\trbx\n\tret\n"];
    return o;
}

// The bf16 matrix kernel (#154): exact (a bf16 widens to f32 by a shift; the
// products are the loop's, added in k order, never fused); a NaN in A or B
// returns 0. As the port, text for text.
static NSString* xtX86GemmBf16Kernel(NSString* tier, NSString* sym) {
    BOOL v512 = [tier isEqualToString:@"avx512"];
    BOOL vex = v512 || [tier isEqualToString:@"avx2"];
    NSString* R = v512 ? @"zmm" : @"ymm";
    NSString* W = v512 ? @"ymmword" : @"xmmword";
    int vl = v512 ? 16 : 8;
    int vb = vl * 4;
    NSString* L = [@".Lxg_" stringByAppendingString:[sym stringByReplacingOccurrencesOfString:@"$" withString:@"_"]];
    NSMutableString* o = [NSMutableString string];
    [o appendFormat:@"\t.text\n\t.p2align 4\n%@:\n", sym];
    [o appendString:@"\tpush\trbx\n\tpush\trbp\n\tpush\tr12\n\tpush\tr13\n\tpush\tr14\n\tpush\tr15\n\tmov\tr12, rdi\n\tmov\tr13, rsi\n\tmov\tr14, rdx\n\tmov\tr15d, ecx\n\tmov\trbx, rcx\n\tshr\trbx, 32\n"];
    [o appendFormat:@"\tmov\tebp, r8d\n\tmov\tr10d, r9d\n\tmov\tr11d, [rsp+56]\n\tmov\tedi, [rsp+64]\n\ttest\tr15, r15\n\tjz\t%@_one\n\ttest\trbx, rbx\n\tjz\t%@_one\n\tcmp\trdi, rbx\n\tjb\t%@_zero\n\tlea\trcx, [r15-1]\n\timul\trcx, rdi\n", L, L, L];
    [o appendFormat:@"\tadd\trcx, rbx\n\tlea\trdx, [rcx-1]\n\tshr\trdx, 32\n\tjnz\t%@_zero\n\tlea\trsi, [r14 + rcx*4]\n\ttest\trbp, rbp\n\tjz\t%@_go\n\tlea\trdx, [r15-1]\n\timul\trdx, r10\n\tadd\trdx, rbp\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n", L, L];
    [o appendFormat:@"\tjnz\t%@_zero\n\tlea\trdx, [r12 + rdx*2]\n\tcmp\tr14, rdx\n\tjae\t%@_na\n\tcmp\tr12, rsi\n\tjb\t%@_zero\n%@_na:\n\tlea\trdx, [rbp-1]\n\timul\trdx, r11\n\tadd\trdx, rbx\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n", L, L, L, L];
    [o appendFormat:@"\tjnz\t%@_zero\n\tlea\trdx, [r13 + rdx*2]\n\tcmp\tr14, rdx\n\tjae\t%@_nb\n\tcmp\tr13, rsi\n\tjb\t%@_zero\n%@_nb:\n\txor\tr8d, r8d\n%@_sa:\n\tmov\tr9, r8\n\timul\tr9, r10\n\tlea\tr9, [r12 + r9*2]\n", L, L, L, L, L];
    [o appendFormat:@"\txor\tecx, ecx\n%@_sac:\n\tcmp\trcx, rbp\n\tjae\t%@_san\n\tmovzx\teax, word ptr [r9 + rcx*2]\n\tand\teax, 32767\n\tcmp\teax, 32640\n\tja\t%@_zero\n\tinc\trcx\n\tjmp\t%@_sac\n%@_san:\n\tinc\tr8\n", L, L, L, L, L];
    [o appendFormat:@"\tcmp\tr8, r15\n\tjb\t%@_sa\n\txor\tr8d, r8d\n%@_sb:\n\tmov\tr9, r8\n\timul\tr9, r11\n\tlea\tr9, [r13 + r9*2]\n\txor\tecx, ecx\n%@_sbc:\n\tcmp\trcx, rbx\n\tjae\t%@_sbn\n\tmovzx\teax, word ptr [r9 + rcx*2]\n", L, L, L, L];
    [o appendFormat:@"\tand\teax, 32767\n\tcmp\teax, 32640\n\tja\t%@_zero\n\tinc\trcx\n\tjmp\t%@_sbc\n%@_sbn:\n\tinc\tr8\n\tcmp\tr8, rbp\n\tjb\t%@_sb\n%@_go:\n\tshl\trdi, 2\n\tadd\tr10, r10\n", L, L, L, L, L];
    [o appendString:@"\tadd\tr11, r11\n\tpush\tr15\n"];
    if (vex)
        [o appendFormat:@"\ttest\trbp, rbp\n\tjz\t%@_jz\n\tsub\trsp, 16448\n\tmov\tqword ptr [rsp], 0\n%@_jv:\n\tmov\trcx, [rsp]\n\tlea\trsi, [rcx+%d]\n\tcmp\trsi, rbx\n\tja\t%@_j0v\n\tmov\tqword ptr [rsp+8], 0\n%@_kb:\n\tmov\trax, [rsp+8]\n", L, L, vl, L, L];
    if (vex)
        [o appendFormat:@"\tcmp\trax, rbp\n\tjae\t%@_kbd\n\tlea\trdx, [rax+256]\n\tcmp\trdx, rbp\n\tjbe\t%@_kc\n\tmov\trdx, rbp\n%@_kc:\n\tmov\t[rsp+16], rdx\n\tmov\trcx, [rsp]\n\tmov\tr9, rax\n\timul\tr9, r11\n\tadd\tr9, r13\n", L, L, L];
    if (vex)
        [o appendFormat:@"\tlea\tr9, [r9 + rcx*2]\n\tlea\tr8, [rsp+64]\n%@_pk:\n\tcmp\trax, rdx\n\tjae\t%@_pkd\n\tvpmovzxwd\t%@2, %@ ptr [r9]\n\tvpslld\t%@2, %@2, 16\n\tvmovups\t%@word ptr [r8], %@2\n\tadd\tr9, r11\n\tadd\tr8, %d\n\tinc\trax\n\tjmp\t%@_pk\n", L, L, R, W, R, R, R, R, vb, L];
    if (vex)
        [o appendFormat:@"%@_pkd:\n\tmov\t[rsp+24], rdi\n\txor\tr8d, r8d\n\tmov\tr15, [rsp+8]\n\tlea\tr15, [r12 + r15*2]\n\tmov\trsi, [rsp]\n\tlea\trsi, [r14 + rsi*4]\n%@_v4:\n\tlea\trax, [r8+4]\n\tcmp\trax, [rsp+16448]\n\tja\t%@_v1\n\tcmp\tqword ptr [rsp+8], 0\n", L, L, L];
    if (vex)
        [o appendFormat:@"\tjne\t%@_v4l\n\tvxorps\t%@0, %@0, %@0\n\tvxorps\t%@3, %@3, %@3\n\tvxorps\t%@4, %@4, %@4\n\tvxorps\t%@5, %@5, %@5\n\tjmp\t%@_v4z\n%@_v4l:\n\tmov\trcx, [rsp+24]\n\tvmovups\t%@0, %@word ptr [rsi]\n\tvmovups\t%@3, %@word ptr [rsi + rcx]\n\tlea\trax, [rsi + rcx*2]\n\tvmovups\t%@4, %@word ptr [rax]\n", L, R, R, R, R, R, R, R, R, R, R, R, R, L, L, R, R, R, R, R, R];
    if (vex)
        [o appendFormat:@"\tvmovups\t%@5, %@word ptr [rax + rcx]\n%@_v4z:\n\tlea\tr9, [rsp+64]\n\tmov\trdx, [rsp+8]\n\tmov\trax, r15\n\tlea\trdi, [r15 + r10*2]\n%@_k4:\n\tcmp\trdx, [rsp+16]\n\tjae\t%@_k4e\n\tvmovups\t%@2, %@word ptr [r9]\n\tmovzx\tecx, word ptr [rax]\n\tshl\tecx, 16\n", R, R, L, L, L, R, R];
    if (vex)
        [o appendFormat:@"\tvmovd\txmm1, ecx\n\tvbroadcastss\t%@1, xmm1\n\tvmulps\t%@1, %@1, %@2\n\tvaddps\t%@0, %@0, %@1\n\tmovzx\tecx, word ptr [rax + r10]\n\tshl\tecx, 16\n\tvmovd\txmm1, ecx\n\tvbroadcastss\t%@1, xmm1\n\tvmulps\t%@1, %@1, %@2\n\tvaddps\t%@3, %@3, %@1\n\tmovzx\tecx, word ptr [rdi]\n\tshl\tecx, 16\n", R, R, R, R, R, R, R, R, R, R, R, R, R, R];
    if (vex)
        [o appendFormat:@"\tvmovd\txmm1, ecx\n\tvbroadcastss\t%@1, xmm1\n\tvmulps\t%@1, %@1, %@2\n\tvaddps\t%@4, %@4, %@1\n\tmovzx\tecx, word ptr [rdi + r10]\n\tshl\tecx, 16\n\tvmovd\txmm1, ecx\n\tvbroadcastss\t%@1, xmm1\n\tvmulps\t%@1, %@1, %@2\n\tvaddps\t%@5, %@5, %@1\n\tadd\tr9, %d\n\tadd\trax, 2\n", R, R, R, R, R, R, R, R, R, R, R, R, R, R, vb];
    if (vex)
        [o appendFormat:@"\tadd\trdi, 2\n\tinc\trdx\n\tjmp\t%@_k4\n%@_k4e:\n\tmov\trcx, [rsp+24]\n\tvmovups\t%@word ptr [rsi], %@0\n\tvmovups\t%@word ptr [rsi + rcx], %@3\n\tlea\trax, [rsi + rcx*2]\n\tvmovups\t%@word ptr [rax], %@4\n\tvmovups\t%@word ptr [rax + rcx], %@5\n\tlea\tr15, [r15 + r10*4]\n\tlea\trsi, [rsi + rcx*4]\n", L, L, R, R, R, R, R, R, R, R];
    if (vex)
        [o appendFormat:@"\tadd\tr8, 4\n\tjmp\t%@_v4\n%@_v1:\n\tmov\trdi, [rsp+24]\n%@_vr:\n\tcmp\tr8, [rsp+16448]\n\tjae\t%@_vrd\n\tcmp\tqword ptr [rsp+8], 0\n\tjne\t%@_vl\n\tvxorps\t%@0, %@0, %@0\n\tjmp\t%@_vz\n%@_vl:\n", L, L, L, L, L, R, R, R, L, L];
    if (vex)
        [o appendFormat:@"\tvmovups\t%@0, %@word ptr [rsi]\n%@_vz:\n\tlea\tr9, [rsp+64]\n\tmov\trdx, [rsp+8]\n\tmov\trax, r15\n%@_kv:\n\tcmp\trdx, [rsp+16]\n\tjae\t%@_kve\n\tmovzx\tecx, word ptr [rax]\n\tshl\tecx, 16\n\tvmovd\txmm1, ecx\n\tvbroadcastss\t%@1, xmm1\n", R, R, L, L, L, R];
    if (vex)
        [o appendFormat:@"\tvmulps\t%@2, %@1, %@word ptr [r9]\n\tvaddps\t%@0, %@0, %@2\n\tadd\tr9, %d\n\tadd\trax, 2\n\tinc\trdx\n\tjmp\t%@_kv\n%@_kve:\n\tvmovups\t%@word ptr [rsi], %@0\n\tadd\tr15, r10\n\tadd\trsi, rdi\n\tinc\tr8\n\tjmp\t%@_vr\n", R, R, R, R, R, R, vb, L, L, R, R, L];
    if (vex)
        [o appendFormat:@"%@_vrd:\n\tmov\trax, [rsp+16]\n\tmov\t[rsp+8], rax\n\tjmp\t%@_kb\n%@_kbd:\n\tadd\tqword ptr [rsp], %d\n\tjmp\t%@_jv\n%@_j0v:\n\tmov\trcx, [rsp]\n\tadd\trsp, 16448\n\tjmp\t%@_j1\n", L, L, L, vl, L, L, L];
    [o appendFormat:@"%@_jz:\n\txor\tecx, ecx\n%@_j1:\n\tpush\trcx\n\txor\tr8d, r8d\n%@_i:\n\tmov\trcx, [rsp]\n%@_js:\n\tcmp\trcx, rbx\n\tjae\t%@_jd\n\txorps\txmm0, xmm0\n\txor\tedx, edx\n", L, L, L, L, L];
    [o appendFormat:@"\tlea\tr9, [r13 + rcx*2]\n%@_ks:\n\tcmp\trdx, rbp\n\tjae\t%@_kse\n\tmovzx\tesi, word ptr [r12 + rdx*2]\n\tshl\tesi, 16\n\tmovd\txmm1, esi\n\tmovzx\tesi, word ptr [r9]\n\tshl\tesi, 16\n\tmovd\txmm2, esi\n\tmulss\txmm1, xmm2\n\taddss\txmm0, xmm1\n", L, L];
    [o appendFormat:@"\tadd\tr9, r11\n\tinc\trdx\n\tjmp\t%@_ks\n%@_kse:\n\tmovss\tdword ptr [r14 + rcx*4], xmm0\n\tinc\trcx\n\tjmp\t%@_js\n%@_jd:\n\tadd\tr12, r10\n\tadd\tr14, rdi\n\tinc\tr8\n\tcmp\tr8, [rsp+8]\n", L, L, L, L];
    [o appendFormat:@"\tjb\t%@_i\n\tpop\trcx\n\tpop\tr15\n", L];
    if (vex)
        [o appendString:@"\tvzeroupper\n"];
    [o appendFormat:@"%@_one:\n\tmov\teax, 1\n\tjmp\t%@_ret\n%@_zero:\n\txor\teax, eax\n%@_ret:\n\tpop\tr15\n\tpop\tr14\n\tpop\tr13\n\tpop\tr12\n\tpop\trbp\n\tpop\trbx\n", L, L, L, L];
    [o appendString:@"\tret\n"];
    return o;
}

// The bf16 kernel's `_fast` body at the AVX-512 tier (:goal(speed), #154): a
// one-time choice among AMX, AVX512-BF16 and the exact kernel, each unit after
// a self-test on small integers; edges through the exact loops. As the port,
// text for text.
static NSString* xtX86GemmBf16FastKernel(NSString* sym) {
    NSString* L = [@".Lxg_" stringByAppendingString:[sym stringByReplacingOccurrencesOfString:@"$" withString:@"_"]];
    NSMutableString* o = [NSMutableString string];
    [o appendFormat:@"\t.text\n\t.p2align 4\n%@:\n", sym];
    [o appendString:@"\tpush\trbx\n\tpush\trbp\n\tpush\tr12\n\tpush\tr13\n\tpush\tr14\n\tpush\tr15\n\tmov\tr12, rdi\n\tmov\tr13, rsi\n\tmov\tr14, rdx\n\tmov\tr15d, ecx\n\tmov\trbx, rcx\n\tshr\trbx, 32\n"];
    [o appendFormat:@"\tmov\tebp, r8d\n\tmov\tr10d, r9d\n\tmov\tr11d, [rsp+56]\n\tmov\tedi, [rsp+64]\n\ttest\tr15, r15\n\tjz\t%@_one\n\ttest\trbx, rbx\n\tjz\t%@_one\n\tcmp\trdi, rbx\n\tjb\t%@_zero\n\tlea\trcx, [r15-1]\n\timul\trcx, rdi\n", L, L, L];
    [o appendFormat:@"\tadd\trcx, rbx\n\tlea\trdx, [rcx-1]\n\tshr\trdx, 32\n\tjnz\t%@_zero\n\tlea\trsi, [r14 + rcx*4]\n\ttest\trbp, rbp\n\tjz\t%@_go\n\tlea\trdx, [r15-1]\n\timul\trdx, r10\n\tadd\trdx, rbp\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n", L, L];
    [o appendFormat:@"\tjnz\t%@_zero\n\tlea\trdx, [r12 + rdx*2]\n\tcmp\tr14, rdx\n\tjae\t%@_na\n\tcmp\tr12, rsi\n\tjb\t%@_zero\n%@_na:\n\tlea\trdx, [rbp-1]\n\timul\trdx, r11\n\tadd\trdx, rbx\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n", L, L, L, L];
    [o appendFormat:@"\tjnz\t%@_zero\n\tlea\trdx, [r13 + rdx*2]\n\tcmp\tr14, rdx\n\tjae\t%@_nb\n\tcmp\tr13, rsi\n\tjb\t%@_zero\n%@_nb:\n\txor\tr8d, r8d\n%@_sa:\n\tmov\tr9, r8\n\timul\tr9, r10\n\tlea\tr9, [r12 + r9*2]\n", L, L, L, L, L];
    [o appendFormat:@"\txor\tecx, ecx\n%@_sac:\n\tcmp\trcx, rbp\n\tjae\t%@_san\n\tmovzx\teax, word ptr [r9 + rcx*2]\n\tand\teax, 32767\n\tcmp\teax, 32640\n\tja\t%@_zero\n\tinc\trcx\n\tjmp\t%@_sac\n%@_san:\n\tinc\tr8\n", L, L, L, L, L];
    [o appendFormat:@"\tcmp\tr8, r15\n\tjb\t%@_sa\n\txor\tr8d, r8d\n%@_sb:\n\tmov\tr9, r8\n\timul\tr9, r11\n\tlea\tr9, [r13 + r9*2]\n\txor\tecx, ecx\n%@_sbc:\n\tcmp\trcx, rbx\n\tjae\t%@_sbn\n\tmovzx\teax, word ptr [r9 + rcx*2]\n", L, L, L, L];
    [o appendFormat:@"\tand\teax, 32767\n\tcmp\teax, 32640\n\tja\t%@_zero\n\tinc\trcx\n\tjmp\t%@_sbc\n%@_sbn:\n\tinc\tr8\n\tcmp\tr8, rbp\n\tjb\t%@_sb\n%@_go:\n\tshl\trdi, 2\n\tadd\tr10, r10\n", L, L, L, L, L];
    [o appendFormat:@"\tadd\tr11, r11\n\tpush\tr15\n\ttest\trbp, rbp\n\tjz\t%@_x\n\tmovzx\teax, byte ptr [rip + %@_vs]\n\ttest\teax, eax\n\tjnz\t%@_vk0\n\tmov\tr8, rbx\n\tmov\teax, 7\n\tmov\tecx, 1\n\tcpuid\n\tmov\tr9d, 2\n", L, L, L];
    [o appendFormat:@"\tbt\teax, 5\n\tjnc\t%@_p0\n\tmov\tr9d, 1\n%@_p0:\n\tmov\teax, 7\n\txor\tecx, ecx\n\tcpuid\n\tmov\trbx, r8\n\tbt\tedx, 22\n\tjnc\t%@_pv\n\tbt\tedx, 24\n\tjnc\t%@_pv\n", L, L, L, L];
    [o appendFormat:@"\txor\tecx, ecx\n\txgetbv\n\tand\teax, 393216\n\tcmp\teax, 393216\n\tjne\t%@_pv\n\tsub\trsp, 8192\n\tmov\t[rsp+8176], r11\n\tmov\t[rsp+8168], rdi\n\tmov\t[rsp+8160], r9\n\tmov\teax, 158\n\tmov\tedi, 4131\n\tmov\tesi, 18\n", L];
    [o appendFormat:@"\tsyscall\n\tmov\tr11, [rsp+8176]\n\tmov\trdi, [rsp+8168]\n\tmov\tr9, [rsp+8160]\n\ttest\trax, rax\n\tjnz\t%@_pf\n\tcall\t%@_gen\n\tldtilecfg\t[rip + %@_tc]\n\tmov\tr8d, 64\n\ttileloadd\ttmm4, [rsp + r8 + 8]\n\tlea\trax, [rsp+1032]\n\ttileloadd\ttmm6, [rax + r8]\n", L, L, L];
    [o appendFormat:@"\ttilezero\ttmm0\n\ttdpbf16ps\ttmm0, tmm4, tmm6\n\tlea\trax, [rsp+2056]\n\ttilestored\t[rax + r8], tmm0\n\ttilerelease\n\tcall\t%@_chk\n\tjne\t%@_pf\n\tmov\tr9d, 3\n\tjmp\t%@_pfs\n%@_pf:\n\tmov\tr9, [rsp+8160]\n%@_pfs:\n", L, L, L, L, L];
    [o appendFormat:@"\tadd\trsp, 8192\n%@_pv:\n\tcmp\tr9d, 1\n\tjne\t%@_pw\n\tsub\trsp, 8192\n\tmov\t[rsp+8160], r9\n\tcall\t%@_gen\n\txor\tecx, ecx\n%@_pvi:\n\tlea\trax, [rsp + rcx*4 + 8]\n\tvxorps\tzmm0, zmm0, zmm0\n\txor\tedx, edx\n", L, L, L, L];
    [o appendFormat:@"%@_pvk:\n\tvpbroadcastd\tzmm1, dword ptr [rax + rdx*2]\n\tmov\tr8, rdx\n\tshl\tr8, 5\n\tvdpbf16ps\tzmm0, zmm1, zmmword ptr [rsp + r8 + 1032]\n\tadd\trdx, 2\n\tcmp\trdx, 32\n\tjb\t%@_pvk\n\tvmovups\tzmmword ptr [rsp + rcx*4 + 2056], zmm0\n\tadd\trcx, 16\n\tcmp\trcx, 256\n\tjb\t%@_pvi\n", L, L, L];
    [o appendFormat:@"\tcall\t%@_chk\n\tmov\tr9, [rsp+8160]\n\tje\t%@_pvo\n\tmov\tr9d, 2\n%@_pvo:\n\tadd\trsp, 8192\n%@_pw:\n\tsub\trsp, 32\n\tmov\t[rsp], r9\n\tmov\t[rsp+8], r10\n\tmov\t[rsp+16], r11\n\tmov\t[rsp+24], rdi\n", L, L, L, L];
    [o appendFormat:@"\tlea\trdi, [rip + %@_ek]\n\tcall\tgetenv\n\tmov\tr9, [rsp]\n\ttest\trax, rax\n\tjz\t%@_en\n\tcmp\tbyte ptr [rax], 118\n\tjne\t%@_e2\n\tcmp\tr9d, 2\n\tje\t%@_en\n\tmov\tr9d, 1\n\tjmp\t%@_en\n%@_e2:\n", L, L, L, L, L, L];
    [o appendFormat:@"\tcmp\tbyte ptr [rax], 101\n\tjne\t%@_en\n\tmov\tr9d, 2\n%@_en:\n\tmov\t[rsp], r9\n\tlea\trdi, [rip + %@_nk]\n\tcall\tgetenv\n\ttest\trax, rax\n\tjz\t%@_nn\n\tmov\tr9, [rsp]\n\tlea\trsi, [rip + %@_n2]\n\tmov\tedx, 23\n", L, L, L, L, L];
    [o appendFormat:@"\tcmp\tr9d, 1\n\tjne\t%@_nv\n\tlea\trsi, [rip + %@_n1]\n\tmov\tedx, 22\n%@_nv:\n\tcmp\tr9d, 3\n\tjne\t%@_nw\n\tlea\trsi, [rip + %@_n3]\n\tmov\tedx, 21\n%@_nw:\n\tmov\tedi, 2\n\tmov\teax, 1\n", L, L, L, L, L, L];
    [o appendFormat:@"\tsyscall\n%@_nn:\n\tmov\tr9, [rsp]\n\tmov\tr10, [rsp+8]\n\tmov\tr11, [rsp+16]\n\tmov\trdi, [rsp+24]\n\tadd\trsp, 32\n\tmov\teax, r9d\n\tmov\tbyte ptr [rip + %@_vs], al\n%@_vk0:\n\tcmp\teax, 3\n\tje\t%@_an\n", L, L, L, L];
    [o appendFormat:@"\tcmp\teax, 1\n\tje\t%@_vn\n%@_x:\n\tsub\trsp, 69760\n\tmov\t[rsp+32], rdi\n\tmov\tqword ptr [rsp+40], 0\n\tmov\trax, [rsp+69760]\n\tmov\t[rsp+48], rax\n\tmov\tqword ptr [rsp+56], 0\n\tlea\trax, [rip + %@_xe]\n\tmov\t[rsp+64], rax\n\tjmp\t%@_eg\n", L, L, L, L];
    [o appendFormat:@"%@_xe:\n\tadd\trsp, 69760\n\tjmp\t%@_fin\n%@_eg:\n\tmov\trax, [rsp+56]\n\tmov\t[rsp], rax\n\ttest\trbp, rbp\n\tjz\t%@_fs\n%@_fj:\n\tmov\trcx, [rsp]\n\tlea\trax, [rcx+16]\n\tcmp\trax, rbx\n", L, L, L, L, L];
    [o appendFormat:@"\tja\t%@_fs\n\tmov\tqword ptr [rsp+8], 0\n%@_fb:\n\tmov\trax, [rsp+8]\n\tcmp\trax, rbp\n\tjae\t%@_fbd\n\tlea\trdx, [rax+256]\n\tcmp\trdx, rbp\n\tjbe\t%@_fc\n\tmov\trdx, rbp\n%@_fc:\n\tmov\t[rsp+16], rdx\n", L, L, L, L, L];
    [o appendFormat:@"\tmov\trcx, [rsp]\n\tmov\tr9, rax\n\timul\tr9, r11\n\tadd\tr9, r13\n\tlea\tr9, [r9 + rcx*2]\n\tlea\tr8, [rsp+128]\n%@_fp:\n\tcmp\trax, rdx\n\tjae\t%@_fpd\n\tvpmovzxwd\tzmm2, ymmword ptr [r9]\n\tvpslld\tzmm2, zmm2, 16\n\tvmovups\tzmmword ptr [r8], zmm2\n", L, L];
    [o appendFormat:@"\tadd\tr9, r11\n\tadd\tr8, 64\n\tinc\trax\n\tjmp\t%@_fp\n%@_fpd:\n\tmov\tr15, [rsp+40]\n\tmov\trsi, r15\n\timul\trsi, r10\n\tadd\trsi, r12\n\tmov\trax, [rsp+8]\n\tlea\trsi, [rsi + rax*2]\n\tmov\tr8, r15\n", L, L];
    [o appendFormat:@"\timul\tr8, [rsp+32]\n\tadd\tr8, r14\n\tmov\trax, [rsp]\n\tlea\tr8, [r8 + rax*4]\n%@_fr:\n\tcmp\tr15, [rsp+48]\n\tjae\t%@_frd\n\tcmp\tqword ptr [rsp+8], 0\n\tjne\t%@_fl\n\tvxorps\tzmm0, zmm0, zmm0\n\tjmp\t%@_fz\n%@_fl:\n", L, L, L, L, L];
    [o appendFormat:@"\tvmovups\tzmm0, zmmword ptr [r8]\n%@_fz:\n\tlea\tr9, [rsp+128]\n\tmov\trdx, [rsp+8]\n\tmov\trax, rsi\n%@_fk:\n\tcmp\trdx, [rsp+16]\n\tjae\t%@_fke\n\tmovzx\tecx, word ptr [rax]\n\tshl\tecx, 16\n\tvmovd\txmm1, ecx\n\tvbroadcastss\tzmm1, xmm1\n", L, L, L];
    [o appendFormat:@"\tvmulps\tzmm1, zmm1, zmmword ptr [r9]\n\tvaddps\tzmm0, zmm0, zmm1\n\tadd\tr9, 64\n\tadd\trax, 2\n\tinc\trdx\n\tjmp\t%@_fk\n%@_fke:\n\tvmovups\tzmmword ptr [r8], zmm0\n\tadd\trsi, r10\n\tadd\tr8, [rsp+32]\n\tinc\tr15\n\tjmp\t%@_fr\n", L, L, L];
    [o appendFormat:@"%@_frd:\n\tmov\trax, [rsp+16]\n\tmov\t[rsp+8], rax\n\tjmp\t%@_fb\n%@_fbd:\n\tadd\tqword ptr [rsp], 16\n\tjmp\t%@_fj\n%@_fs:\n\tmov\t[rsp+72], r12\n\tmov\tr15, [rsp+40]\n\tmov\tr8, r15\n\timul\tr8, [rsp+32]\n", L, L, L, L, L];
    [o appendFormat:@"\tadd\tr8, r14\n\tmov\trsi, r15\n\timul\trsi, r10\n\tadd\tr12, rsi\n%@_er:\n\tcmp\tr15, [rsp+48]\n\tjae\t%@_ed\n\tmov\trcx, [rsp]\n%@_es:\n\tcmp\trcx, rbx\n\tjae\t%@_esd\n\tvxorps\txmm0, xmm0, xmm0\n", L, L, L, L];
    [o appendFormat:@"\txor\tedx, edx\n\tlea\tr9, [r13 + rcx*2]\n%@_esk:\n\tcmp\trdx, rbp\n\tjae\t%@_ese\n\tmovzx\tesi, word ptr [r12 + rdx*2]\n\tshl\tesi, 16\n\tvmovd\txmm1, esi\n\tmovzx\tesi, word ptr [r9]\n\tshl\tesi, 16\n\tvmovd\txmm2, esi\n\tvmulss\txmm1, xmm1, xmm2\n", L, L];
    [o appendFormat:@"\tvaddss\txmm0, xmm0, xmm1\n\tadd\tr9, r11\n\tinc\trdx\n\tjmp\t%@_esk\n%@_ese:\n\tvmovss\tdword ptr [r8 + rcx*4], xmm0\n\tinc\trcx\n\tjmp\t%@_es\n%@_esd:\n\tadd\tr12, r10\n\tadd\tr8, [rsp+32]\n\tinc\tr15\n", L, L, L, L];
    [o appendFormat:@"\tjmp\t%@_er\n%@_ed:\n\tmov\tr12, [rsp+72]\n\tjmp\tqword ptr [rsp+64]\n%@_vn:\n\tsub\trsp, 69760\n\tmov\t[rsp+32], rdi\n\tmov\trax, [rsp+69760]\n\tmov\t[rsp+80], rax\n\tmov\trax, rbx\n\tand\trax, -16\n\tmov\t[rsp+96], rax\n", L, L, L];
    [o appendFormat:@"\tmov\trax, rbp\n\tand\trax, -2\n\tmov\t[rsp+24], rax\n\tmov\tqword ptr [rsp+104], 0\n%@_vj:\n\tmov\trax, [rsp+104]\n\tcmp\trax, [rsp+96]\n\tjae\t%@_vjd\n\tmov\tqword ptr [rsp+112], 0\n%@_vb:\n\tmov\trax, [rsp+112]\n\tcmp\trax, [rsp+24]\n", L, L, L];
    [o appendFormat:@"\tjae\t%@_vt\n\tlea\trdx, [rax+512]\n\tcmp\trdx, [rsp+24]\n\tjbe\t%@_vc\n\tmov\trdx, [rsp+24]\n%@_vc:\n\tmov\t[rsp+16], rdx\n\tmov\tr8, rax\n\timul\tr8, r11\n\tadd\tr8, r13\n\tmov\trcx, [rsp+104]\n\tlea\tr8, [r8 + rcx*2]\n", L, L, L];
    [o appendFormat:@"\tlea\tr9, [rsp+128]\n%@_vp:\n\tcmp\trax, rdx\n\tjae\t%@_vq\n\tvmovdqu\txmm0, xmmword ptr [r8]\n\tvmovdqu\txmm1, xmmword ptr [r8 + r11]\n\tvmovdqu\txmm2, xmmword ptr [r8+16]\n\tvmovdqu\txmm3, xmmword ptr [r8 + r11 + 16]\n\tvpunpcklwd\txmm4, xmm0, xmm1\n\tvpunpckhwd\txmm5, xmm0, xmm1\n\tvpunpcklwd\txmm6, xmm2, xmm3\n\tvpunpckhwd\txmm7, xmm2, xmm3\n", L, L];
    [o appendFormat:@"\tvmovdqu\txmmword ptr [r9], xmm4\n\tvmovdqu\txmmword ptr [r9+16], xmm5\n\tvmovdqu\txmmword ptr [r9+32], xmm6\n\tvmovdqu\txmmword ptr [r9+48], xmm7\n\tlea\tr8, [r8 + r11*2]\n\tadd\tr9, 64\n\tadd\trax, 2\n\tjmp\t%@_vp\n%@_vq:\n\txor\tr15d, r15d\n\tmov\trax, [rsp+104]\n\tlea\tr8, [r14 + rax*4]\n", L, L];
    [o appendFormat:@"\tmov\trax, [rsp+112]\n\tlea\trsi, [r12 + rax*2]\n%@_v4:\n\tlea\trax, [r15+4]\n\tcmp\trax, [rsp+80]\n\tja\t%@_vr\n\tcmp\tqword ptr [rsp+112], 0\n\tjne\t%@_v4l\n\tvxorps\tzmm0, zmm0, zmm0\n\tvxorps\tzmm3, zmm3, zmm3\n\tvxorps\tzmm4, zmm4, zmm4\n\tvxorps\tzmm5, zmm5, zmm5\n", L, L, L];
    [o appendFormat:@"\tjmp\t%@_v4z\n%@_v4l:\n\tmov\trax, [rsp+32]\n\tvmovups\tzmm0, zmmword ptr [r8]\n\tvmovups\tzmm3, zmmword ptr [r8 + rax]\n\tlea\trdi, [r8 + rax*2]\n\tvmovups\tzmm4, zmmword ptr [rdi]\n\tvmovups\tzmm5, zmmword ptr [rdi + rax]\n%@_v4z:\n\tlea\tr9, [rsp+128]\n\tmov\trcx, [rsp+112]\n\tmov\trdx, rsi\n", L, L, L];
    [o appendFormat:@"\tlea\trdi, [rsi + r10*2]\n%@_k4:\n\tcmp\trcx, [rsp+16]\n\tjae\t%@_k4e\n\tvmovups\tzmm2, zmmword ptr [r9]\n\tvpbroadcastd\tzmm1, dword ptr [rdx]\n\tvdpbf16ps\tzmm0, zmm1, zmm2\n\tvpbroadcastd\tzmm1, dword ptr [rdx + r10]\n\tvdpbf16ps\tzmm3, zmm1, zmm2\n\tvpbroadcastd\tzmm1, dword ptr [rdi]\n\tvdpbf16ps\tzmm4, zmm1, zmm2\n\tvpbroadcastd\tzmm1, dword ptr [rdi + r10]\n", L, L];
    [o appendFormat:@"\tvdpbf16ps\tzmm5, zmm1, zmm2\n\tadd\tr9, 64\n\tadd\trdx, 4\n\tadd\trdi, 4\n\tadd\trcx, 2\n\tjmp\t%@_k4\n%@_k4e:\n\tmov\trax, [rsp+32]\n\tvmovups\tzmmword ptr [r8], zmm0\n\tvmovups\tzmmword ptr [r8 + rax], zmm3\n\tlea\trdi, [r8 + rax*2]\n\tvmovups\tzmmword ptr [rdi], zmm4\n", L, L];
    [o appendFormat:@"\tvmovups\tzmmword ptr [rdi + rax], zmm5\n\tlea\trsi, [rsi + r10*4]\n\tlea\tr8, [r8 + rax*4]\n\tadd\tr15, 4\n\tjmp\t%@_v4\n%@_vr:\n\tcmp\tr15, [rsp+80]\n\tjae\t%@_vrd\n\tcmp\tqword ptr [rsp+112], 0\n\tjne\t%@_vl\n\tvxorps\tzmm0, zmm0, zmm0\n\tjmp\t%@_vz\n", L, L, L, L, L];
    [o appendFormat:@"%@_vl:\n\tvmovups\tzmm0, zmmword ptr [r8]\n%@_vz:\n\tlea\tr9, [rsp+128]\n\tmov\trcx, [rsp+112]\n\tmov\trdx, rsi\n%@_vk:\n\tcmp\trcx, [rsp+16]\n\tjae\t%@_vkd\n\tvpbroadcastd\tzmm1, dword ptr [rdx]\n\tvdpbf16ps\tzmm0, zmm1, zmmword ptr [r9]\n\tadd\tr9, 64\n", L, L, L, L];
    [o appendFormat:@"\tadd\trdx, 4\n\tadd\trcx, 2\n\tjmp\t%@_vk\n%@_vkd:\n\tvmovups\tzmmword ptr [r8], zmm0\n\tadd\trsi, r10\n\tadd\tr8, [rsp+32]\n\tinc\tr15\n\tjmp\t%@_vr\n%@_vrd:\n\tmov\trax, [rsp+16]\n\tmov\t[rsp+112], rax\n", L, L, L, L];
    [o appendFormat:@"\tjmp\t%@_vb\n%@_vt:\n\tcmp\tqword ptr [rsp+24], rbp\n\tjae\t%@_vtd\n\txor\tr15d, r15d\n\tmov\trax, [rsp+104]\n\tlea\tr8, [r14 + rax*4]\n\tmov\trsi, r12\n\tmov\tr9, rbp\n\tdec\tr9\n\timul\tr9, r11\n\tadd\tr9, r13\n", L, L, L];
    [o appendFormat:@"\tlea\tr9, [r9 + rax*2]\n%@_vtr:\n\tcmp\tr15, [rsp+80]\n\tjae\t%@_vtd\n\tcmp\tqword ptr [rsp+24], 0\n\tjne\t%@_vtl\n\tvxorps\tzmm0, zmm0, zmm0\n\tjmp\t%@_vtz\n%@_vtl:\n\tvmovups\tzmm0, zmmword ptr [r8]\n%@_vtz:\n\tmovzx\teax, word ptr [rsi + rbp*2 - 2]\n", L, L, L, L, L, L];
    [o appendFormat:@"\tshl\teax, 16\n\tvmovd\txmm1, eax\n\tvbroadcastss\tzmm1, xmm1\n\tvpmovzxwd\tzmm2, ymmword ptr [r9]\n\tvpslld\tzmm2, zmm2, 16\n\tvmulps\tzmm2, zmm2, zmm1\n\tvaddps\tzmm0, zmm0, zmm2\n\tvmovups\tzmmword ptr [r8], zmm0\n\tadd\trsi, r10\n\tadd\tr8, [rsp+32]\n\tinc\tr15\n\tjmp\t%@_vtr\n", L];
    [o appendFormat:@"%@_vtd:\n\tadd\tqword ptr [rsp+104], 16\n\tjmp\t%@_vj\n%@_vjd:\n\tmov\tqword ptr [rsp+40], 0\n\tmov\trax, [rsp+80]\n\tmov\t[rsp+48], rax\n\tmov\trax, [rsp+96]\n\tmov\t[rsp+56], rax\n\tlea\trax, [rip + %@_xe]\n\tmov\t[rsp+64], rax\n\tjmp\t%@_eg\n", L, L, L, L, L];
    [o appendFormat:@"%@_an:\n\tsub\trsp, 69760\n\tmov\t[rsp+32], rdi\n\tmov\trax, [rsp+69760]\n\tmov\t[rsp+80], rax\n\tand\trax, -32\n\tmov\t[rsp+88], rax\n\tmov\trax, rbx\n\tand\trax, -32\n\tmov\t[rsp+96], rax\n\tldtilecfg\t[rip + %@_tc]\n\tmov\tqword ptr [rsp+104], 0\n", L, L];
    [o appendFormat:@"%@_aj:\n\tmov\trax, [rsp+104]\n\tcmp\trax, [rsp+96]\n\tjae\t%@_ajd\n\tmov\tqword ptr [rsp+112], 0\n%@_ak:\n\tmov\trax, [rsp+112]\n\tcmp\trax, rbp\n\tjae\t%@_akd\n\tmov\trdx, rbp\n\tsub\trdx, rax\n\tcmp\trdx, 512\n", L, L, L, L];
    [o appendFormat:@"\tjbe\t%@_ak1\n\tmov\tedx, 512\n%@_ak1:\n\tmov\t[rsp+120], rdx\n\tlea\trcx, [rdx+31]\n\tand\trcx, -32\n\tmov\t[rsp], rcx\n\txor\tr9d, r9d\n%@_ab:\n\tcmp\tr9, [rsp]\n\tjae\t%@_abd\n\tmov\trax, r9\n", L, L, L, L];
    [o appendString:@"\tshr\trax, 5\n\tshl\trax, 11\n\tmov\trdx, r9\n\tand\trdx, 31\n\tshl\trdx, 5\n\tadd\trax, rdx\n\tlea\tr8, [rsp + rax + 36992]\n\tmov\trcx, r9\n\tadd\trcx, [rsp+112]\n\tmov\trsi, rcx\n\timul\trsi, r11\n\tadd\trsi, r13\n"];
    [o appendFormat:@"\tmov\trax, [rsp+104]\n\tlea\trsi, [rsi + rax*2]\n\tvpxor\txmm0, xmm0, xmm0\n\tvpxor\txmm1, xmm1, xmm1\n\tvpxor\txmm2, xmm2, xmm2\n\tvpxor\txmm3, xmm3, xmm3\n\tvpxor\txmm8, xmm8, xmm8\n\tvpxor\txmm9, xmm9, xmm9\n\tvpxor\txmm10, xmm10, xmm10\n\tvpxor\txmm11, xmm11, xmm11\n\tcmp\trcx, rbp\n\tjae\t%@_ab2\n", L];
    [o appendFormat:@"\tvmovdqu\txmm0, xmmword ptr [rsi]\n\tvmovdqu\txmm1, xmmword ptr [rsi+16]\n\tvmovdqu\txmm2, xmmword ptr [rsi+32]\n\tvmovdqu\txmm3, xmmword ptr [rsi+48]\n\tinc\trcx\n\tadd\trsi, r11\n\tcmp\trcx, rbp\n\tjae\t%@_ab2\n\tvmovdqu\txmm8, xmmword ptr [rsi]\n\tvmovdqu\txmm9, xmmword ptr [rsi+16]\n\tvmovdqu\txmm10, xmmword ptr [rsi+32]\n\tvmovdqu\txmm11, xmmword ptr [rsi+48]\n", L];
    [o appendFormat:@"%@_ab2:\n\tvpunpcklwd\txmm4, xmm0, xmm8\n\tvpunpckhwd\txmm5, xmm0, xmm8\n\tvpunpcklwd\txmm6, xmm1, xmm9\n\tvpunpckhwd\txmm7, xmm1, xmm9\n\tvmovdqu\txmmword ptr [r8], xmm4\n\tvmovdqu\txmmword ptr [r8+16], xmm5\n\tvmovdqu\txmmword ptr [r8+32], xmm6\n\tvmovdqu\txmmword ptr [r8+48], xmm7\n\tvpunpcklwd\txmm4, xmm2, xmm10\n\tvpunpckhwd\txmm5, xmm2, xmm10\n\tvpunpcklwd\txmm6, xmm3, xmm11\n", L];
    [o appendFormat:@"\tvpunpckhwd\txmm7, xmm3, xmm11\n\tvmovdqu\txmmword ptr [r8+1024], xmm4\n\tvmovdqu\txmmword ptr [r8+1040], xmm5\n\tvmovdqu\txmmword ptr [r8+1056], xmm6\n\tvmovdqu\txmmword ptr [r8+1072], xmm7\n\tadd\tr9, 2\n\tjmp\t%@_ab\n%@_abd:\n\txor\tr15d, r15d\n%@_ai:\n\tcmp\tr15, [rsp+88]\n\tjae\t%@_aid\n", L, L, L, L];
    [o appendFormat:@"\txor\tr8d, r8d\n%@_aa:\n\tcmp\tr8, 32\n\tjae\t%@_aad\n\tlea\trsi, [r15 + r8]\n\timul\trsi, r10\n\tadd\trsi, r12\n\tmov\trax, [rsp+112]\n\tlea\trsi, [rsi + rax*2]\n\tmov\trdi, r8\n\tshl\trdi, 10\n\tlea\trdi, [rsp + rdi + 4224]\n", L, L];
    [o appendFormat:@"\tmov\trcx, [rsp+120]\n\tadd\trcx, rcx\n\trep movsb\n\tmov\trcx, [rsp]\n\tsub\trcx, [rsp+120]\n\tadd\trcx, rcx\n\txor\teax, eax\n\trep stosb\n\tinc\tr8\n\tjmp\t%@_aa\n%@_aad:\n\tmov\tr8, r15\n", L, L];
    [o appendFormat:@"\timul\tr8, [rsp+32]\n\tadd\tr8, r14\n\tmov\trax, [rsp+104]\n\tlea\tr8, [r8 + rax*4]\n\tmov\trcx, [rsp+32]\n\tmov\trdx, rcx\n\tshl\trdx, 4\n\tadd\trdx, r8\n\tcmp\tqword ptr [rsp+112], 0\n\tjne\t%@_acl\n\ttilezero\ttmm0\n\ttilezero\ttmm1\n", L];
    [o appendFormat:@"\ttilezero\ttmm2\n\ttilezero\ttmm3\n\tjmp\t%@_acz\n%@_acl:\n\ttileloadd\ttmm0, [r8 + rcx]\n\ttileloadd\ttmm1, [r8 + rcx + 64]\n\ttileloadd\ttmm2, [rdx + rcx]\n\ttileloadd\ttmm3, [rdx + rcx + 64]\n%@_acz:\n\tlea\trax, [rsp+4224]\n\tlea\trsi, [rsp+36992]\n\tmov\tr9d, 1024\n", L, L, L];
    [o appendFormat:@"\tmov\tedi, 64\n\txor\tecx, ecx\n%@_at:\n\tcmp\trcx, [rsp]\n\tjae\t%@_atd\n\ttileloadd\ttmm4, [rax + r9]\n\ttileloadd\ttmm5, [rax + r9 + 16384]\n\ttileloadd\ttmm6, [rsi + rdi]\n\ttileloadd\ttmm7, [rsi + rdi + 1024]\n\ttdpbf16ps\ttmm0, tmm4, tmm6\n\ttdpbf16ps\ttmm1, tmm4, tmm7\n\ttdpbf16ps\ttmm2, tmm5, tmm6\n", L, L];
    [o appendFormat:@"\ttdpbf16ps\ttmm3, tmm5, tmm7\n\tadd\trax, 64\n\tadd\trsi, 2048\n\tadd\trcx, 32\n\tjmp\t%@_at\n%@_atd:\n\tmov\trcx, [rsp+32]\n\ttilestored\t[r8 + rcx], tmm0\n\ttilestored\t[r8 + rcx + 64], tmm1\n\ttilestored\t[rdx + rcx], tmm2\n\ttilestored\t[rdx + rcx + 64], tmm3\n\tadd\tr15, 32\n", L, L];
    [o appendFormat:@"\tjmp\t%@_ai\n%@_aid:\n\tadd\tqword ptr [rsp+112], 512\n\tjmp\t%@_ak\n%@_akd:\n\tadd\tqword ptr [rsp+104], 32\n\tjmp\t%@_aj\n%@_ajd:\n\ttilerelease\n\tmov\tqword ptr [rsp+40], 0\n\tmov\trax, [rsp+88]\n\tmov\t[rsp+48], rax\n", L, L, L, L, L, L];
    [o appendFormat:@"\tmov\trax, [rsp+96]\n\tmov\t[rsp+56], rax\n\tlea\trax, [rip + %@_ae1]\n\tmov\t[rsp+64], rax\n\tjmp\t%@_eg\n%@_ae1:\n\tmov\trax, [rsp+88]\n\tmov\t[rsp+40], rax\n\tmov\trax, [rsp+80]\n\tmov\t[rsp+48], rax\n\tmov\tqword ptr [rsp+56], 0\n\tlea\trax, [rip + %@_xe]\n", L, L, L, L];
    [o appendFormat:@"\tmov\t[rsp+64], rax\n\tjmp\t%@_eg\n%@_fin:\n\tpop\tr15\n\tvzeroupper\n%@_one:\n\tmov\teax, 1\n\tjmp\t%@_ret\n%@_zero:\n\txor\teax, eax\n%@_ret:\n\tpop\tr15\n", L, L, L, L, L, L];
    [o appendFormat:@"\tpop\tr14\n\tpop\tr13\n\tpop\tr12\n\tpop\trbp\n\tpop\trbx\n\tret\n%@_gen:\n\tmov\teax, 2026\n\txor\tecx, ecx\n%@_g1:\n\timul\teax, eax, 1103515245\n\tadd\teax, 12345\n", L, L];
    [o appendFormat:@"\tmov\tedx, eax\n\tshr\tedx, 16\n\tand\tedx, 7\n\tsub\tedx, 4\n\tmov\t[rsp + rcx + 3088], dl\n\tcvtsi2ss\txmm0, edx\n\tmovd\tedx, xmm0\n\tshr\tedx, 16\n\tmov\t[rsp + rcx*2 + 16], dx\n\tinc\trcx\n\tcmp\trcx, 1024\n\tjb\t%@_g1\n", L];
    [o appendFormat:@"\tret\n%@_chk:\n\txor\tesi, esi\n%@_c1:\n\txor\tecx, ecx\n%@_c2:\n\txor\teax, eax\n\txor\tedx, edx\n%@_c3:\n\tmov\tr9, rdx\n\tshr\tr9, 1\n\tshl\tr9, 5\n", L, L, L, L];
    [o appendString:@"\tlea\tr9, [r9 + rcx*2]\n\tmov\tr8, rdx\n\tand\tr8, 1\n\tadd\tr9, r8\n\tmovsx\tr9d, byte ptr [rsp + r9 + 3600]\n\tmov\tr8, rsi\n\tshl\tr8, 5\n\tadd\tr8, rdx\n\tmovsx\tr8d, byte ptr [rsp + r8 + 3088]\n\timul\tr8d, r9d\n\tadd\teax, r8d\n\tinc\trdx\n"];
    [o appendFormat:@"\tcmp\trdx, 32\n\tjb\t%@_c3\n\tcvtsi2ss\txmm0, eax\n\tmovd\teax, xmm0\n\tmov\tr8, rsi\n\tshl\tr8, 4\n\tadd\tr8, rcx\n\tcmp\teax, [rsp + r8*4 + 2064]\n\tjne\t%@_cf\n\tinc\trcx\n\tcmp\trcx, 16\n\tjb\t%@_c2\n", L, L, L];
    [o appendFormat:@"\tinc\trsi\n\tcmp\trsi, 16\n\tjb\t%@_c1\n\txor\teax, eax\n\ttest\teax, eax\n\tret\n%@_cf:\n\tmov\teax, 1\n\ttest\teax, eax\n\tret\n", L, L];
    [o appendFormat:@"\t.data\n%@_vs:\n\t.byte\t0\n\t.p2align 6\n%@_tc:\n\t.byte\t1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0\n\t.byte\t64, 0, 64, 0, 64, 0, 64, 0, 64, 0, 64, 0, 64, 0, 64, 0\n\t.byte\t0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0\n\t.byte\t16, 16, 16, 16, 16, 16, 16, 16, 0, 0, 0, 0, 0, 0, 0, 0\n%@_ek:\n\t.asciz\t\"XC_MATMUL_KERNEL\"\n%@_nk:\n\t.asciz\t\"XC_MATMUL_NOTE\"\n%@_n1:\n\t.ascii\t\"xc: bf16 matmul: vnni\"\n\t.byte\t10\n%@_n2:\n\t.ascii\t\"xc: bf16 matmul: exact\"\n\t.byte\t10\n%@_n3:\n\t.ascii\t\"xc: bf16 matmul: amx\"\n\t.byte\t10\n\t.text\n", L, L, L, L, L, L, L];
    return o;
}

// The int8 matrix kernel (#154): C[i,j] = sum over k of A[i,k] * B[k,j], A's
// and B's elements bytes (sa/sb: signed, else unsigned), C's i32, the sum
// wrapping as the loop's does, so any order gives the loop's answer. The
// contract and the checks are xtX86GemmKernel's, with no NaN scan. Each row
// of C: 8 (avx2) or 16 (avx512) columns at a time, A's byte broadcast and B's
// row widened, multiplied and added; the other columns, and every one at the
// base tier, one at a time. As the port, text for text.
static NSString* xtX86Gemm8Kernel(BOOL sa, BOOL sb, NSString* tier, NSString* sym) {
    BOOL v512 = [tier isEqualToString:@"avx512"], v256 = [tier isEqualToString:@"avx2"];
    BOOL vex = v512 || v256;
    NSString* R = v512 ? @"zmm" : @"ymm";
    int vl = v512 ? 16 : 8;
    NSString* L = [@".Lxg_" stringByAppendingString:[sym stringByReplacingOccurrencesOfString:@"$" withString:@"_"]];
    NSString* xa = sa ? @"movsx" : @"movzx";
    NSString* xb = sb ? @"movsx" : @"movzx";
    NSString* td = sa ? (sb ? @"tdpbssd" : @"tdpbsud") : (sb ? @"tdpbusd" : @"tdpbuud");
    NSMutableString* o = [NSMutableString string];
    [o appendFormat:@"\t.text\n\t.p2align 4\n%@:\n", sym];
    [o appendString:@"\tpush\trbx\n\tpush\trbp\n\tpush\tr12\n\tpush\tr13\n\tpush\tr14\n\tpush\tr15\n"];
    [o appendString:@"\tmov\tr12, rdi\n\tmov\tr13, rsi\n\tmov\tr14, rdx\n\tmov\tr15d, ecx\n\tmov\trbx, rcx\n\tshr\trbx, 32\n"
                     "\tmov\tebp, r8d\n\tmov\tr10d, r9d\n\tmov\tr11d, [rsp+56]\n\tmov\tedi, [rsp+64]\n"];
    [o appendFormat:@"\ttest\tr15, r15\n\tjz\t%@_one\n\ttest\trbx, rbx\n\tjz\t%@_one\n", L, L];
    [o appendFormat:@"\tcmp\trdi, rbx\n\tjb\t%@_zero\n", L];
    [o appendString:@"\tlea\trcx, [r15-1]\n\timul\trcx, rdi\n\tadd\trcx, rbx\n\tlea\trdx, [rcx-1]\n\tshr\trdx, 32\n"];
    [o appendFormat:@"\tjnz\t%@_zero\n\tlea\trsi, [r14 + rcx*4]\n\ttest\trbp, rbp\n\tjz\t%@_go\n", L, L];
    [o appendString:@"\tlea\trdx, [r15-1]\n\timul\trdx, r10\n\tadd\trdx, rbp\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n"];
    [o appendFormat:@"\tjnz\t%@_zero\n\tadd\trdx, r12\n\tcmp\tr14, rdx\n\tjae\t%@_na\n\tcmp\tr12, rsi\n\tjb\t%@_zero\n%@_na:\n", L, L, L, L];
    [o appendString:@"\tlea\trdx, [rbp-1]\n\timul\trdx, r11\n\tadd\trdx, rbx\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n"];
    [o appendFormat:@"\tjnz\t%@_zero\n\tadd\trdx, r13\n\tcmp\tr14, rdx\n\tjae\t%@_nb\n\tcmp\tr13, rsi\n\tjb\t%@_zero\n%@_nb:\n", L, L, L, L];
    // r12 A's row, r14 C's row, r8 the row, M on the stack; rcx the column,
    // rdx k, r9 B at (k, column)
    [o appendFormat:@"%@_go:\n\tshl\trdi, 2\n\tpush\tr15\n", L];
    // The avx512 body's one-time choice (the byte at _vs: 1 VNNI, 2 the
    // widened multiply, 3 AMX). As the port.
    if (v512)
        {
        [o appendFormat:@"\ttest\trbp, rbp\n\tjz\t%@_w0\n\tmovzx\teax, byte ptr [rip + %@_vs]\n\ttest\teax, eax\n\tjnz\t%@_vk0\n\tmov\tr8, rbx\n\tmov\teax, 7\n\txor\tecx, ecx\n\tcpuid\n\tmov\trbx, r8\n\tmov\tr9d, 2\n\tbt\tecx, 11\n", L, L, L];
        [o appendFormat:@"\tjnc\t%@_p1\n\tmov\tr9d, 1\n%@_p1:\n\tbt\tedx, 24\n\tjnc\t%@_pw\n\tbt\tedx, 25\n\tjnc\t%@_pw\n\txor\tecx, ecx\n\txgetbv\n\tand\teax, 393216\n\tcmp\teax, 393216\n\tjne\t%@_pw\n", L, L, L, L, L];
        [o appendString:@"\tsub\trsp, 4096\n\tmov\t[rsp+4080], r11\n\tmov\t[rsp+4072], rdi\n\tmov\t[rsp+4064], r9\n\tmov\teax, 158\n\tmov\tedi, 4131\n\tmov\tesi, 18\n\tsyscall\n\tmov\tr11, [rsp+4080]\n\tmov\trdi, [rsp+4072]\n\tmov\tr9, [rsp+4064]\n\ttest\trax, rax\n"];
        [o appendFormat:@"\tjnz\t%@_pf\n\tmov\teax, 2026\n\txor\tecx, ecx\n%@_pg:\n\timul\teax, eax, 1103515245\n\tadd\teax, 12345\n\tmov\tedx, eax\n\tshr\tedx, 16\n\tmov\t[rsp + rcx], dl\n\tinc\trcx\n\tcmp\trcx, 2048\n\tjb\t%@_pg\n", L, L, L];
        [o appendFormat:@"\tldtilecfg\t[rip + %@_tc]\n\tmov\tr8d, 64\n\ttileloadd\ttmm4, [rsp + r8]\n\tlea\trax, [rsp+1024]\n\ttileloadd\ttmm6, [rax + r8]\n\ttilezero\ttmm0\n\t%@\ttmm0, tmm4, tmm6\n\tlea\trax, [rsp+2048]\n\ttilestored\t[rax + r8], tmm0\n\ttilerelease\n\txor\tr8d, r8d\n%@_pi:\n", L, td, L];
        [o appendFormat:@"\txor\tecx, ecx\n%@_pj:\n\txor\tesi, esi\n\txor\tedx, edx\n%@_pk:\n\tmov\trax, r8\n\tshl\trax, 6\n\tadd\trax, rdx\n\t%@\tr15d, byte ptr [rsp + rax]\n\tmov\trax, rdx\n\tshr\trax, 2\n\tshl\trax, 6\n", L, L, xa];
        [o appendFormat:@"\tpush\trcx\n\tshl\trcx, 2\n\tadd\trax, rcx\n\tpop\trcx\n\tmov\trdi, rdx\n\tand\trdi, 3\n\tadd\trax, rdi\n\t%@\teax, byte ptr [rsp + rax + 1024]\n\timul\teax, r15d\n\tadd\tesi, eax\n\tinc\trdx\n\tcmp\trdx, 64\n", xb];
        [o appendFormat:@"\tjb\t%@_pk\n\tmov\trax, r8\n\tshl\trax, 4\n\tadd\trax, rcx\n\tcmp\tesi, [rsp + rax*4 + 2048]\n\tjne\t%@_pf\n\tinc\trcx\n\tcmp\trcx, 16\n\tjb\t%@_pj\n\tinc\tr8\n\tcmp\tr8, 16\n\tjb\t%@_pi\n", L, L, L, L];
        [o appendFormat:@"\tmov\tr9d, 3\n%@_pf:\n\tmov\trdi, [rsp+4072]\n\tadd\trsp, 4096\n%@_pw:\n\tsub\trsp, 32\n\tmov\t[rsp], r9\n\tmov\t[rsp+8], r10\n\tmov\t[rsp+16], r11\n\tmov\t[rsp+24], rdi\n\tlea\trdi, [rip + %@_ek]\n\tcall\tgetenv\n", L, L, L];
        [o appendFormat:@"\tmov\tr9, [rsp]\n\ttest\trax, rax\n\tjz\t%@_en\n\tcmp\tbyte ptr [rax], 118\n\tjne\t%@_e2\n\tcmp\tr9d, 2\n\tje\t%@_en\n\tmov\tr9d, 1\n\tjmp\t%@_en\n%@_e2:\n\tcmp\tbyte ptr [rax], 119\n\tjne\t%@_en\n", L, L, L, L, L, L];
        [o appendFormat:@"\tmov\tr9d, 2\n%@_en:\n\tmov\t[rsp], r9\n\tlea\trdi, [rip + %@_nk]\n\tcall\tgetenv\n\ttest\trax, rax\n\tjz\t%@_nn\n\tmov\tr9, [rsp]\n\tlea\trsi, [rip + %@_n2]\n\tmov\tedx, 25\n\tcmp\tr9d, 1\n\tjne\t%@_nv\n", L, L, L, L, L];
        [o appendFormat:@"\tlea\trsi, [rip + %@_n1]\n\tmov\tedx, 22\n%@_nv:\n\tcmp\tr9d, 3\n\tjne\t%@_nw\n\tlea\trsi, [rip + %@_n3]\n\tmov\tedx, 21\n%@_nw:\n\tmov\tedi, 2\n\tmov\teax, 1\n\tsyscall\n%@_nn:\n", L, L, L, L, L, L];
        [o appendFormat:@"\tmov\tr9, [rsp]\n\tmov\tr10, [rsp+8]\n\tmov\tr11, [rsp+16]\n\tmov\trdi, [rsp+24]\n\tadd\trsp, 32\n\tmov\teax, r9d\n\tmov\tbyte ptr [rip + %@_vs], al\n%@_vk0:\n\tcmp\teax, 3\n\tje\t%@_an\n\tcmp\teax, 1\n\tje\t%@_vn\n", L, L, L, L];
        [o appendFormat:@"%@_w0:\n", L];
        }
    // B in packed stripes, as the port: each stripe, 256 k at a time, widened
    // to i32 on the stack, every row of C run through it. The columns after
    // the last stripe go row by row.
    if (vex)
        {
        NSString* mv = v512 ? @"vmovdqu32" : @"vmovdqu";
        int vb = vl * 4;
        [o appendFormat:@"\ttest\trbp, rbp\n\tjz\t%@_jz\n\tsub\trsp, 16448\n\tmov\tqword ptr [rsp], 0\n%@_wj:\n\tmov\trcx, [rsp]\n"
                        @"\tlea\trsi, [rcx+%d]\n\tcmp\trsi, rbx\n\tja\t%@_wj0\n\tmov\tqword ptr [rsp+8], 0\n", L, L, vl, L];
        [o appendFormat:@"%@_wb:\n\tmov\trax, [rsp+8]\n\tcmp\trax, rbp\n\tjae\t%@_wbd\n\tlea\trdx, [rax+256]\n\tcmp\trdx, rbp\n\tjbe\t%@_wc\n"
                        @"\tmov\trdx, rbp\n%@_wc:\n\tmov\t[rsp+16], rdx\n\tmov\trcx, [rsp]\n\tmov\tr9, rax\n\timul\tr9, r11\n\tadd\tr9, r13\n"
                        @"\tadd\tr9, rcx\n\tlea\tr8, [rsp+64]\n", L, L, L, L];
        [o appendFormat:@"%@_wp:\n\tcmp\trax, rdx\n\tjae\t%@_wpd\n\tvpmov%@xbd\t%@2, %@ ptr [r9]\n\t%@\t%@word ptr [r8], %@2\n"
                        @"\tadd\tr9, r11\n\tadd\tr8, %d\n\tinc\trax\n\tjmp\t%@_wp\n", L, L, sb ? @"s" : @"z", R,
                        v512 ? @"xmmword" : @"qword", mv, R, R, vb, L];
        [o appendFormat:@"%@_wpd:\n\txor\tr8d, r8d\n\tmov\tr15, [rsp+8]\n\tadd\tr15, r12\n\tmov\trsi, [rsp]\n\tlea\trsi, [r14 + rsi*4]\n"
                        @"%@_wr:\n\tcmp\tr8, [rsp+16448]\n\tjae\t%@_wrd\n\tcmp\tqword ptr [rsp+8], 0\n\tjne\t%@_wl\n", L, L, L, L];
        [o appendFormat:@"\t%@\t%@0, %@0, %@0\n\tjmp\t%@_wz\n%@_wl:\n\t%@\t%@0, %@word ptr [rsi]\n", v512 ? @"vpxord" : @"vpxor", R, R, R, L, L, mv, R, R];
        [o appendFormat:@"%@_wz:\n\tlea\tr9, [rsp+64]\n\tmov\trdx, [rsp+8]\n\tmov\trax, r15\n%@_wk:\n\tcmp\trdx, [rsp+16]\n\tjae\t%@_wke\n"
                        @"\t%@\tecx, byte ptr [rax]\n\tvmovd\txmm1, ecx\n\tvpbroadcastd\t%@1, xmm1\n", L, L, L, xa, R];
        [o appendFormat:@"\tvpmulld\t%@2, %@1, %@word ptr [r9]\n\tvpaddd\t%@0, %@0, %@2\n\tadd\tr9, %d\n\tinc\trax\n\tinc\trdx\n\tjmp\t%@_wk\n",
                        R, R, R, R, R, R, vb, L];
        [o appendFormat:@"%@_wke:\n\t%@\t%@word ptr [rsi], %@0\n\tadd\tr15, r10\n\tadd\trsi, rdi\n\tinc\tr8\n\tjmp\t%@_wr\n"
                        @"%@_wrd:\n\tmov\trax, [rsp+16]\n\tmov\t[rsp+8], rax\n\tjmp\t%@_wb\n%@_wbd:\n\tadd\tqword ptr [rsp], %d\n\tjmp\t%@_wj\n"
                        @"%@_wj0:\n\tmov\trcx, [rsp]\n\tadd\trsp, 16448\n\tjmp\t%@_j1\n", L, mv, R, R, L, L, L, L, vl, L, L, L];
        }
    [o appendFormat:@"%@_jz:\n\txor\tecx, ecx\n%@_j1:\n\tpush\trcx\n\txor\tr8d, r8d\n%@_i:\n\tmov\trcx, [rsp]\n", L, L, L];
    [o appendFormat:@"%@_js:\n\tcmp\trcx, rbx\n\tjae\t%@_jd\n\txor\teax, eax\n\txor\tedx, edx\n\tlea\tr9, [r13 + rcx]\n", L, L];
    [o appendFormat:@"%@_ks:\n\tcmp\trdx, rbp\n\tjae\t%@_kse\n\t%@\tesi, byte ptr [r12 + rdx]\n\t%@\tr15d, byte ptr [r9]\n", L, L, xa, xb];
    [o appendFormat:@"\timul\tesi, r15d\n\tadd\teax, esi\n\tadd\tr9, r11\n\tinc\trdx\n\tjmp\t%@_ks\n", L];
    [o appendFormat:@"%@_kse:\n\tmov\t[r14 + rcx*4], eax\n\tinc\trcx\n\tjmp\t%@_js\n", L, L];
    [o appendFormat:@"%@_jd:\n\tadd\tr12, r10\n\tadd\tr14, rdi\n\tinc\tr8\n\tcmp\tr8, [rsp+8]\n\tjb\t%@_i\n\tpop\trcx\n%@_fin:\n\tpop\tr15\n", L, L, L];
    if (vex)
        [o appendString:@"\tvzeroupper\n"];
    [o appendFormat:@"%@_one:\n\tmov\teax, 1\n\tjmp\t%@_ret\n%@_zero:\n\txor\teax, eax\n%@_ret:\n", L, L, L, L];
    [o appendString:@"\tpop\tr15\n\tpop\tr14\n\tpop\tr13\n\tpop\tr12\n\tpop\trbp\n\tpop\trbx\n\tret\n"];
    if (!v512)
        return o;
    // The VNNI section (the port explains): B's 16-column, 256-k block in k
    // quads on the stack, one vpdpbusd per quad of A's broadcast bytes, the
    // sign pairs by swapping or by a bias and a correction; K % 4 by the
    // widened multiply, the columns past the last 16 one at a time.
    [o appendFormat:@"%@_vn:\n\tsub\trsp, 4224\n\tmov\t[rsp+32], rdi\n\tmov\tqword ptr [rsp+40], 0\n\tmov\trax, [rsp+4224]\n\tmov\t[rsp+48], rax\n\tmov\tqword ptr [rsp+56], 0\n\tlea\trax, [rip + %@_ve]\n\tmov\t[rsp+64], rax\n%@_vg:\n\tmov\teax, 2155905152\n\tvmovd\txmm15, eax\n", L, L, L];
    [o appendFormat:@"\tvpbroadcastd\txmm15, xmm15\n\tvpbroadcastd\tzmm31, xmm15\n\tmov\teax, 16843009\n\tvmovd\txmm0, eax\n\tvpbroadcastd\tzmm30, xmm0\n\tmov\trax, rbp\n\tand\trax, -4\n\tmov\t[rsp+24], rax\n\tmov\trax, [rsp+56]\n\tmov\t[rsp], rax\n%@_vj:\n\tmov\trcx, [rsp]\n", L];
    [o appendFormat:@"\tlea\trax, [rcx+16]\n\tcmp\trax, rbx\n\tja\t%@_vs0\n\tmov\tqword ptr [rsp+8], 0\n%@_vb:\n\tmov\trax, [rsp+8]\n\tcmp\trax, [rsp+24]\n\tjae\t%@_vt\n\tlea\trdx, [rax+256]\n\tcmp\trdx, [rsp+24]\n\tjbe\t%@_vc\n\tmov\trdx, [rsp+24]\n", L, L, L, L];
    [o appendFormat:@"%@_vc:\n\tmov\t[rsp+16], rdx\n", L];
    if (sa && sb)
        [o appendString:@"\tvpxord\tzmm29, zmm29, zmm29\n"];
    [o appendFormat:@"\tmov\tr8, rax\n\timul\tr8, r11\n\tadd\tr8, r13\n\tadd\tr8, [rsp]\n\tlea\tr9, [rsp+128]\n%@_vp:\n\tcmp\trax, rdx\n\tjae\t%@_vq\n\tvmovdqu\txmm0, xmmword ptr [r8]\n\tvmovdqu\txmm1, xmmword ptr [r8 + r11]\n\tlea\trsi, [r8 + r11*2]\n\tvmovdqu\txmm2, xmmword ptr [rsi]\n", L, L];
    [o appendString:@"\tvmovdqu\txmm3, xmmword ptr [rsi + r11]\n"];
    if (sa && sb)
        [o appendString:@"\tvpmovsxbd\tzmm4, xmm0\n\tvpaddd\tzmm29, zmm29, zmm4\n\tvpmovsxbd\tzmm4, xmm1\n\tvpaddd\tzmm29, zmm29, zmm4\n\tvpmovsxbd\tzmm4, xmm2\n\tvpaddd\tzmm29, zmm29, zmm4\n\tvpmovsxbd\tzmm4, xmm3\n\tvpaddd\tzmm29, zmm29, zmm4\n"];
    if (!sa && !sb)
        [o appendString:@"\tvpxor\txmm0, xmm0, xmm15\n\tvpxor\txmm1, xmm1, xmm15\n\tvpxor\txmm2, xmm2, xmm15\n\tvpxor\txmm3, xmm3, xmm15\n"];
    [o appendString:@"\tvpunpcklbw\txmm4, xmm0, xmm1\n\tvpunpckhbw\txmm5, xmm0, xmm1\n\tvpunpcklbw\txmm6, xmm2, xmm3\n\tvpunpckhbw\txmm7, xmm2, xmm3\n\tvpunpcklwd\txmm0, xmm4, xmm6\n\tvpunpckhwd\txmm1, xmm4, xmm6\n\tvpunpcklwd\txmm2, xmm5, xmm7\n\tvpunpckhwd\txmm3, xmm5, xmm7\n\tvmovdqu\txmmword ptr [r9], xmm0\n\tvmovdqu\txmmword ptr [r9+16], xmm1\n\tvmovdqu\txmmword ptr [r9+32], xmm2\n\tvmovdqu\txmmword ptr [r9+48], xmm3\n"];
    [o appendFormat:@"\tlea\tr8, [r8 + r11*4]\n\tadd\tr9, 64\n\tadd\trax, 4\n\tjmp\t%@_vp\n%@_vq:\n", L, L];
    if (sa && sb)
        [o appendString:@"\tvpslld\tzmm29, zmm29, 7\n"];
    [o appendFormat:@"\tmov\tr15, [rsp+40]\n\tmov\tr8, r15\n\timul\tr8, [rsp+32]\n\tadd\tr8, r14\n\tmov\trax, [rsp]\n\tlea\tr8, [r8 + rax*4]\n\tmov\trsi, r15\n\timul\trsi, r10\n\tadd\trsi, r12\n\tadd\trsi, [rsp+8]\n%@_vr:\n\tcmp\tr15, [rsp+48]\n", L];
    [o appendFormat:@"\tjae\t%@_vrd\n\tcmp\tqword ptr [rsp+8], 0\n\tjne\t%@_vl\n\tvpxord\tzmm0, zmm0, zmm0\n\tjmp\t%@_vz\n%@_vl:\n\tvmovdqu32\tzmm0, zmmword ptr [r8]\n%@_vz:\n", L, L, L, L, L];
    if (!sa && !sb)
        [o appendString:@"\tvpxord\tzmm1, zmm1, zmm1\n"];
    [o appendFormat:@"\tlea\tr9, [rsp+128]\n\tmov\trcx, [rsp+8]\n\tmov\trdx, rsi\n%@_vk:\n\tcmp\trcx, [rsp+16]\n\tjae\t%@_vkd\n\tvpbroadcastd\tzmm2, dword ptr [rdx]\n", L, L];
    if (sa && sb)
        [o appendString:@"\tvpxord\tzmm2, zmm2, zmm31\n\tvpdpbusd\tzmm0, zmm2, zmmword ptr [r9]\n"];
    if (!sa && sb)
        [o appendString:@"\tvpdpbusd\tzmm0, zmm2, zmmword ptr [r9]\n"];
    if (sa && !sb)
        [o appendString:@"\tvmovdqu32\tzmm3, zmmword ptr [r9]\n\tvpdpbusd\tzmm0, zmm3, zmm2\n"];
    if (!sa && !sb)
        [o appendString:@"\tvpdpbusd\tzmm0, zmm2, zmmword ptr [r9]\n\tvpdpbusd\tzmm1, zmm2, zmm30\n"];
    [o appendFormat:@"\tadd\tr9, 64\n\tadd\trdx, 4\n\tadd\trcx, 4\n\tjmp\t%@_vk\n%@_vkd:\n", L, L];
    if (sa && sb)
        [o appendString:@"\tvpsubd\tzmm0, zmm0, zmm29\n"];
    if (!sa && !sb)
        [o appendString:@"\tvpslld\tzmm1, zmm1, 7\n\tvpaddd\tzmm0, zmm0, zmm1\n"];
    [o appendFormat:@"\tvmovdqu32\tzmmword ptr [r8], zmm0\n\tadd\trsi, r10\n\tadd\tr8, [rsp+32]\n\tinc\tr15\n\tjmp\t%@_vr\n%@_vrd:\n\tmov\trax, [rsp+16]\n\tmov\t[rsp+8], rax\n\tjmp\t%@_vb\n%@_vt:\n\tmov\trax, [rsp+24]\n\tcmp\trax, rbp\n", L, L, L, L];
    [o appendFormat:@"\tjae\t%@_vtd\n\tmov\tr15, [rsp+40]\n\tmov\tr8, r15\n\timul\tr8, [rsp+32]\n\tadd\tr8, r14\n\tmov\trax, [rsp]\n\tlea\tr8, [r8 + rax*4]\n\tmov\trsi, r15\n\timul\trsi, r10\n\tadd\trsi, r12\n%@_vtr:\n\tcmp\tr15, [rsp+48]\n", L, L];
    [o appendFormat:@"\tjae\t%@_vtd\n\tcmp\tqword ptr [rsp+24], 0\n\tjne\t%@_vtl\n\tvpxord\tzmm0, zmm0, zmm0\n\tjmp\t%@_vtz\n%@_vtl:\n\tvmovdqu32\tzmm0, zmmword ptr [r8]\n%@_vtz:\n\tmov\trcx, [rsp+24]\n\tmov\tr9, rcx\n\timul\tr9, r11\n\tadd\tr9, r13\n", L, L, L, L, L];
    [o appendFormat:@"\tadd\tr9, [rsp]\n%@_vtk:\n\tcmp\trcx, rbp\n\tjae\t%@_vtkd\n\t%@\teax, byte ptr [rsi + rcx]\n\tvmovd\txmm1, eax\n\tvpbroadcastd\tzmm1, xmm1\n\tvpmov%@xbd\tzmm2, xmmword ptr [r9]\n\tvpmulld\tzmm2, zmm2, zmm1\n\tvpaddd\tzmm0, zmm0, zmm2\n\tadd\tr9, r11\n\tinc\trcx\n", L, L, xa, sb ? @"s" : @"z"];
    [o appendFormat:@"\tjmp\t%@_vtk\n%@_vtkd:\n\tvmovdqu32\tzmmword ptr [r8], zmm0\n\tadd\trsi, r10\n\tadd\tr8, [rsp+32]\n\tinc\tr15\n\tjmp\t%@_vtr\n%@_vtd:\n\tadd\tqword ptr [rsp], 16\n\tjmp\t%@_vj\n%@_vs0:\n\tmov\t[rsp+72], r12\n", L, L, L, L, L, L];
    [o appendFormat:@"\tmov\tr15, [rsp+40]\n\tmov\tr8, r15\n\timul\tr8, [rsp+32]\n\tadd\tr8, r14\n\tmov\trsi, r15\n\timul\trsi, r10\n\tadd\trsi, r12\n%@_vsr:\n\tcmp\tr15, [rsp+48]\n\tjae\t%@_vse\n\tmov\trcx, [rsp]\n%@_vsc:\n", L, L, L];
    [o appendFormat:@"\tcmp\trcx, rbx\n\tjae\t%@_vscd\n\txor\teax, eax\n\txor\tedx, edx\n\tlea\tr9, [r13 + rcx]\n%@_vsk:\n\tcmp\trdx, rbp\n\tjae\t%@_vske\n\t%@\tedi, byte ptr [rsi + rdx]\n\t%@\tr12d, byte ptr [r9]\n\timul\tedi, r12d\n\tadd\teax, edi\n", L, L, L, xa, xb];
    [o appendFormat:@"\tadd\tr9, r11\n\tinc\trdx\n\tjmp\t%@_vsk\n%@_vske:\n\tmov\t[r8 + rcx*4], eax\n\tinc\trcx\n\tjmp\t%@_vsc\n%@_vscd:\n\tadd\trsi, r10\n\tadd\tr8, [rsp+32]\n\tinc\tr15\n\tjmp\t%@_vsr\n", L, L, L, L, L];
    [o appendFormat:@"%@_vse:\n\tmov\tr12, [rsp+72]\n\tjmp\tqword ptr [rsp+64]\n%@_ve:\n\tadd\trsp, 4224\n\tjmp\t%@_fin\n", L, L, L];
    // The AMX section: 32x32 blocks of C as four tiles, the edges through the
    // VNNI section. As the port.
    [o appendFormat:@"%@_an:\n\tsub\trsp, 69760\n\tmov\t[rsp+32], rdi\n\tmov\trax, [rsp+69760]\n\tmov\t[rsp+80], rax\n\tand\trax, -32\n\tmov\t[rsp+88], rax\n\tmov\trax, rbx\n\tand\trax, -32\n\tmov\t[rsp+96], rax\n\tldtilecfg\t[rip + %@_tc]\n\tmov\tqword ptr [rsp+104], 0\n", L, L];
    [o appendFormat:@"%@_aj:\n\tmov\trax, [rsp+104]\n\tcmp\trax, [rsp+96]\n\tjae\t%@_ajd\n\tmov\tqword ptr [rsp+112], 0\n%@_ak:\n\tmov\trax, [rsp+112]\n\tcmp\trax, rbp\n\tjae\t%@_akd\n\tmov\trdx, rbp\n\tsub\trdx, rax\n\tcmp\trdx, 1024\n", L, L, L, L];
    [o appendFormat:@"\tjbe\t%@_ak1\n\tmov\tedx, 1024\n%@_ak1:\n\tmov\t[rsp+120], rdx\n\tlea\trcx, [rdx+63]\n\tand\trcx, -64\n\tmov\t[rsp], rcx\n\txor\tr9d, r9d\n%@_ab:\n\tcmp\tr9, [rsp]\n\tjae\t%@_abd\n\tmov\trax, r9\n", L, L, L, L];
    [o appendString:@"\tshr\trax, 6\n\tshl\trax, 11\n\tmov\trdx, r9\n\tand\trdx, 63\n\tshl\trdx, 4\n\tadd\trax, rdx\n\tlea\tr8, [rsp + rax + 36992]\n\tmov\trcx, r9\n\tadd\trcx, [rsp+112]\n\tmov\trsi, rcx\n\timul\trsi, r11\n\tadd\trsi, r13\n"];
    [o appendFormat:@"\tadd\trsi, [rsp+104]\n\tvpxor\txmm0, xmm0, xmm0\n\tvpxor\txmm1, xmm1, xmm1\n\tvpxor\txmm2, xmm2, xmm2\n\tvpxor\txmm3, xmm3, xmm3\n\tvpxor\txmm8, xmm8, xmm8\n\tvpxor\txmm9, xmm9, xmm9\n\tvpxor\txmm10, xmm10, xmm10\n\tvpxor\txmm11, xmm11, xmm11\n\tcmp\trcx, rbp\n\tjae\t%@_ab4\n\tvmovdqu\txmm0, xmmword ptr [rsi]\n", L];
    [o appendFormat:@"\tvmovdqu\txmm8, xmmword ptr [rsi+16]\n\tadd\trsi, r11\n\tinc\trcx\n\tcmp\trcx, rbp\n\tjae\t%@_ab4\n\tvmovdqu\txmm1, xmmword ptr [rsi]\n\tvmovdqu\txmm9, xmmword ptr [rsi+16]\n\tadd\trsi, r11\n\tinc\trcx\n\tcmp\trcx, rbp\n\tjae\t%@_ab4\n\tvmovdqu\txmm2, xmmword ptr [rsi]\n", L, L];
    [o appendFormat:@"\tvmovdqu\txmm10, xmmword ptr [rsi+16]\n\tadd\trsi, r11\n\tinc\trcx\n\tcmp\trcx, rbp\n\tjae\t%@_ab4\n\tvmovdqu\txmm3, xmmword ptr [rsi]\n\tvmovdqu\txmm11, xmmword ptr [rsi+16]\n%@_ab4:\n\tvpunpcklbw\txmm4, xmm0, xmm1\n\tvpunpckhbw\txmm5, xmm0, xmm1\n\tvpunpcklbw\txmm6, xmm2, xmm3\n\tvpunpckhbw\txmm7, xmm2, xmm3\n", L, L];
    [o appendString:@"\tvpunpcklwd\txmm0, xmm4, xmm6\n\tvpunpckhwd\txmm1, xmm4, xmm6\n\tvpunpcklwd\txmm2, xmm5, xmm7\n\tvpunpckhwd\txmm3, xmm5, xmm7\n\tvmovdqu\txmmword ptr [r8], xmm0\n\tvmovdqu\txmmword ptr [r8+16], xmm1\n\tvmovdqu\txmmword ptr [r8+32], xmm2\n\tvmovdqu\txmmword ptr [r8+48], xmm3\n\tvpunpcklbw\txmm4, xmm8, xmm9\n\tvpunpckhbw\txmm5, xmm8, xmm9\n\tvpunpcklbw\txmm6, xmm10, xmm11\n\tvpunpckhbw\txmm7, xmm10, xmm11\n"];
    [o appendFormat:@"\tvpunpcklwd\txmm0, xmm4, xmm6\n\tvpunpckhwd\txmm1, xmm4, xmm6\n\tvpunpcklwd\txmm2, xmm5, xmm7\n\tvpunpckhwd\txmm3, xmm5, xmm7\n\tvmovdqu\txmmword ptr [r8+1024], xmm0\n\tvmovdqu\txmmword ptr [r8+1040], xmm1\n\tvmovdqu\txmmword ptr [r8+1056], xmm2\n\tvmovdqu\txmmword ptr [r8+1072], xmm3\n\tadd\tr9, 4\n\tjmp\t%@_ab\n%@_abd:\n\txor\tr15d, r15d\n", L, L];
    [o appendFormat:@"%@_ai:\n\tcmp\tr15, [rsp+88]\n\tjae\t%@_aid\n\txor\tr8d, r8d\n%@_aa:\n\tcmp\tr8, 32\n\tjae\t%@_aad\n\tlea\trsi, [r15 + r8]\n\timul\trsi, r10\n\tadd\trsi, r12\n\tadd\trsi, [rsp+112]\n\tmov\trdi, r8\n", L, L, L, L];
    [o appendFormat:@"\tshl\trdi, 10\n\tlea\trdi, [rsp + rdi + 4224]\n\tmov\trcx, [rsp+120]\n\trep movsb\n\tmov\trcx, [rsp]\n\tsub\trcx, [rsp+120]\n\txor\teax, eax\n\trep stosb\n\tinc\tr8\n\tjmp\t%@_aa\n%@_aad:\n\tmov\tr8, r15\n", L, L];
    [o appendFormat:@"\timul\tr8, [rsp+32]\n\tadd\tr8, r14\n\tmov\trax, [rsp+104]\n\tlea\tr8, [r8 + rax*4]\n\tmov\trcx, [rsp+32]\n\tmov\trdx, rcx\n\tshl\trdx, 4\n\tadd\trdx, r8\n\tcmp\tqword ptr [rsp+112], 0\n\tjne\t%@_acl\n\ttilezero\ttmm0\n\ttilezero\ttmm1\n", L];
    [o appendFormat:@"\ttilezero\ttmm2\n\ttilezero\ttmm3\n\tjmp\t%@_acz\n%@_acl:\n\ttileloadd\ttmm0, [r8 + rcx]\n\ttileloadd\ttmm1, [r8 + rcx + 64]\n\ttileloadd\ttmm2, [rdx + rcx]\n\ttileloadd\ttmm3, [rdx + rcx + 64]\n%@_acz:\n\tlea\trax, [rsp+4224]\n\tlea\trsi, [rsp+36992]\n\tmov\tr9d, 1024\n", L, L, L];
    [o appendFormat:@"\tmov\tedi, 64\n\txor\tecx, ecx\n%@_at:\n\tcmp\trcx, [rsp]\n\tjae\t%@_atd\n\ttileloadd\ttmm4, [rax + r9]\n\ttileloadd\ttmm5, [rax + r9 + 16384]\n\ttileloadd\ttmm6, [rsi + rdi]\n\ttileloadd\ttmm7, [rsi + rdi + 1024]\n\t%@\ttmm0, tmm4, tmm6\n\t%@\ttmm1, tmm4, tmm7\n\t%@\ttmm2, tmm5, tmm6\n", L, L, td, td, td];
    [o appendFormat:@"\t%@\ttmm3, tmm5, tmm7\n\tadd\trax, 64\n\tadd\trsi, 2048\n\tadd\trcx, 64\n\tjmp\t%@_at\n%@_atd:\n\tmov\trcx, [rsp+32]\n\ttilestored\t[r8 + rcx], tmm0\n\ttilestored\t[r8 + rcx + 64], tmm1\n\ttilestored\t[rdx + rcx], tmm2\n\ttilestored\t[rdx + rcx + 64], tmm3\n\tadd\tr15, 32\n", td, L, L];
    [o appendFormat:@"\tjmp\t%@_ai\n%@_aid:\n\tadd\tqword ptr [rsp+112], 1024\n\tjmp\t%@_ak\n%@_akd:\n\tadd\tqword ptr [rsp+104], 32\n\tjmp\t%@_aj\n%@_ajd:\n\ttilerelease\n\tmov\tqword ptr [rsp+40], 0\n\tmov\trax, [rsp+88]\n\tmov\t[rsp+48], rax\n", L, L, L, L, L, L];
    [o appendFormat:@"\tmov\trax, [rsp+96]\n\tmov\t[rsp+56], rax\n\tlea\trax, [rip + %@_ae1]\n\tmov\t[rsp+64], rax\n\tjmp\t%@_vg\n%@_ae1:\n\tmov\trax, [rsp+88]\n\tmov\t[rsp+40], rax\n\tmov\trax, [rsp+80]\n\tmov\t[rsp+48], rax\n\tmov\tqword ptr [rsp+56], 0\n\tlea\trax, [rip + %@_ae2]\n", L, L, L, L];
    [o appendFormat:@"\tmov\t[rsp+64], rax\n\tjmp\t%@_vg\n%@_ae2:\n\tadd\trsp, 69760\n\tjmp\t%@_fin\n", L, L, L];
    [o appendFormat:@"\t.data\n%@_vs:\n\t.byte\t0\n\t.p2align 6\n%@_tc:\n\t.byte\t1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0\n\t.byte\t64, 0, 64, 0, 64, 0, 64, 0, 64, 0, 64, 0, 64, 0, 64, 0\n\t.byte\t0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0\n\t.byte\t16, 16, 16, 16, 16, 16, 16, 16, 0, 0, 0, 0, 0, 0, 0, 0\n%@_ek:\n\t.asciz\t\"XC_MATMUL_KERNEL\"\n%@_nk:\n\t.asciz\t\"XC_MATMUL_NOTE\"\n%@_n1:\n\t.ascii\t\"xc: int8 matmul: vnni\"\n\t.byte\t10\n%@_n2:\n\t.ascii\t\"xc: int8 matmul: widened\"\n\t.byte\t10\n%@_n3:\n\t.ascii\t\"xc: int8 matmul: amx\"\n\t.byte\t10\n\t.text\n", L, L, L, L, L, L, L];
    return o;
}

static NSString* xtX86GemmKernel(BOOL f64, NSString* tier, NSString* sym, BOOL fusedAsked) {
    BOOL v512 = [tier isEqualToString:@"avx512"], v256 = [tier isEqualToString:@"avx2"];
    BOOL fused = fusedAsked && (v512 || v256);
    NSString* R = v512 ? @"zmm" : v256 ? @"ymm" : @"xmm";    // vector register class
    NSString* W = v512 ? @"zmmword" : v256 ? @"ymmword" : @"xmmword";
    int vb = v512 ? 64 : v256 ? 32 : 16;                     // bytes per vector
    int es = f64 ? 8 : 4;                                    // bytes per element
    int vl = vb / es;                                        // elements per vector
    NSString* P = f64 ? @"pd" : @"ps";                       // packed suffix
    NSString* S = f64 ? @"sd" : @"ss";                       // scalar suffix
    NSString* L = [@".Lxg_" stringByAppendingString:[sym stringByReplacingOccurrencesOfString:@"$" withString:@"_"]];
    NSMutableString* o = [NSMutableString string];
    [o appendFormat:@"\t.text\n\t.p2align 4\n%@:\n", sym];
    [o appendString:@"\tpush\trbx\n\tpush\trbp\n\tpush\tr12\n\tpush\tr13\n\tpush\tr14\n\tpush\tr15\n"];
    // r12 A, r13 B, r14 C, r15 M, rbx N, rbp K, r10 lda, r11 ldb, rdi ldc
    [o appendString:@"\tmov\tr12, rdi\n\tmov\tr13, rsi\n\tmov\tr14, rdx\n\tmov\tr15d, ecx\n\tmov\trbx, rcx\n\tshr\trbx, 32\n"
                     "\tmov\tebp, r8d\n\tmov\tr10d, r9d\n\tmov\tr11d, [rsp+56]\n\tmov\tedi, [rsp+64]\n"];
    [o appendFormat:@"\ttest\tr15, r15\n\tjz\t%@_one\n\ttest\trbx, rbx\n\tjz\t%@_one\n", L, L];
    [o appendFormat:@"\tcmp\trdi, rbx\n\tjb\t%@_zero\n", L];
    // C: last index (M-1)*ldc + N-1 fits 32 bits; rsi = C's end
    [o appendString:@"\tlea\trcx, [r15-1]\n\timul\trcx, rdi\n\tadd\trcx, rbx\n\tlea\trdx, [rcx-1]\n\tshr\trdx, 32\n"];
    [o appendFormat:@"\tjnz\t%@_zero\n\tlea\trsi, [r14 + rcx*%d]\n\ttest\trbp, rbp\n\tjz\t%@_go\n", L, es, L];
    // A: (M-1)*lda + K-1, and no overlap with C
    [o appendString:@"\tlea\trdx, [r15-1]\n\timul\trdx, r10\n\tadd\trdx, rbp\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n"];
    [o appendFormat:@"\tjnz\t%@_zero\n\tlea\trdx, [r12 + rdx*%d]\n\tcmp\tr14, rdx\n\tjae\t%@_na\n\tcmp\tr12, rsi\n\tjb\t%@_zero\n%@_na:\n",
                    L, es, L, L, L];
    // B: (K-1)*ldb + N-1, and no overlap with C
    [o appendString:@"\tlea\trdx, [rbp-1]\n\timul\trdx, r11\n\tadd\trdx, rbx\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n"];
    [o appendFormat:@"\tjnz\t%@_zero\n\tlea\trdx, [r13 + rdx*%d]\n\tcmp\tr14, rdx\n\tjae\t%@_nb\n\tcmp\tr13, rsi\n\tjb\t%@_zero\n%@_nb:\n",
                    L, es, L, L, L];
    // NaN scan, SSE2 in every tier (before any wider register is touched):
    // cmp*p unordered (3) ORed into xmm7, folded and tested once.
    [o appendString:@"\tpxor\txmm7, xmm7\n"];
    struct { const char *rows, *cols, *ld, *base, *tag; } scans[2] = {
        {"r15", "rbp", "r10", "r12", "sa"}, {"rbp", "rbx", "r11", "r13", "sb"}};
    int svl = 16 / es;
    for (int q = 0; q < 2; q++) {
        [o appendFormat:@"\txor\tr8d, r8d\n%@_%sr:\n\tmov\trax, r8\n\timul\trax, %s\n\tlea\tr9, [%s + rax*%d]\n\txor\tecx, ecx\n",
                        L, scans[q].tag, scans[q].ld, scans[q].base, es];
        [o appendFormat:@"%@_%sc:\n\tlea\trax, [rcx+%d]\n\tcmp\trax, %s\n\tja\t%@_%st\n", L, scans[q].tag, svl, scans[q].cols, L, scans[q].tag];
        [o appendFormat:@"\tmovups\txmm0, [r9 + rcx*%d]\n\tcmp%@\txmm0, xmm0, 3\n\torps\txmm7, xmm0\n\tmov\trcx, rax\n\tjmp\t%@_%sc\n",
                        es, P, L, scans[q].tag];
        [o appendFormat:@"%@_%st:\n\tcmp\trcx, %s\n\tjae\t%@_%sn\n\tmov%@\txmm0, [r9 + rcx*%d]\n\tcmp%@\txmm0, xmm0, 3\n\torps\txmm7, xmm0\n",
                        L, scans[q].tag, scans[q].cols, L, scans[q].tag, S, es, P];
        [o appendFormat:@"\tinc\trcx\n\tjmp\t%@_%st\n%@_%sn:\n\tinc\tr8\n\tcmp\tr8, %s\n\tjb\t%@_%sr\n",
                        L, scans[q].tag, L, scans[q].tag, scans[q].rows, L, scans[q].tag];
    }
    [o appendFormat:@"\tpshufd\txmm0, xmm7, 78\n\tpor\txmm7, xmm0\n\tmovq\trax, xmm7\n\ttest\trax, rax\n\tjnz\t%@_zero\n", L];
    // The multiply, two rows of C at a time (each row of B then feeds both;
    // the last row of an odd M alone). Strides become byte counts and the row
    // pointers step, which frees r12 / r14 for the second row:
    //   r9 / rsi row i of A / C, r12 / r14 row i+1, r10 / r11 / rdi the A / B / C
    //   strides in bytes, r8 i, rcx j, rdx &B[k][j], rax k.
    // K is taken XG_KC at a time, so the rows of B a block reads stay in the
    // cache while every row of C uses them: each element starts from +0.0 in
    // the first block and from its value in C in the later ones (a stored
    // partial sum is exact, so the order of each element's terms is the
    // loop's). The frame holds A, C, the block's first k, K and B:
    //   [rsp] A, [rsp+8] C, [rsp+16] k0, [rsp+24] K, [rsp+32] B
    // and for the block rbp is its end and r13 B's row k0.
    [o appendFormat:@"%@_go:\n\tshl\tr10, %d\n\tshl\tr11, %d\n\tshl\trdi, %d\n",
                    L, f64 ? 3 : 2, f64 ? 3 : 2, f64 ? 3 : 2];
    [o appendString:@"\tsub\trsp, 48\n\tmov\t[rsp], r12\n\tmov\t[rsp+8], r14\n\tmov\tqword ptr [rsp+16], 0\n"
                     "\tmov\t[rsp+24], rbp\n\tmov\t[rsp+32], r13\n"];
    [o appendFormat:@"%@_kb:\n\tmov\trax, [rsp+16]\n\tlea\trbp, [rax+%d]\n\tcmp\trbp, [rsp+24]\n\tjbe\t%@_kc\n\tmov\trbp, [rsp+24]\n"
                     "%@_kc:\n\tmov\tr13, rax\n\timul\tr13, r11\n\tadd\tr13, [rsp+32]\n"
                     "\tmov\tr9, [rsp]\n\tmov\trsi, [rsp+8]\n\txor\tr8d, r8d\n", L, XG_KC, L, L];
    [o appendFormat:@"%@_i:\n\tlea\trax, [r8+1]\n\tcmp\trax, r15\n\tjae\t%@_r1\n\tlea\tr12, [r9 + r10]\n\tlea\tr14, [rsi + rdi]\n", L, L];
    for (int nr = 2; nr >= 1; nr--) {
        NSString* G = [NSString stringWithFormat:@"%@_%c", L, nr == 2 ? 'p' : 's']; // label group
        if (nr == 1)
            [o appendFormat:@"%@_r1:\n\tcmp\tr8, r15\n\tjae\t%@_end\n", L, L];
        [o appendString:@"\txor\tecx, ecx\n"];
        int widths[2] = {4, 1};
        for (int w = 0; w < 2; w++) {
            int nv = widths[w];
            NSString* T = [NSString stringWithFormat:@"%@_j%d", G, nv];
            NSString* next = w == 0 ? [NSString stringWithFormat:@"%@_j1", G] : [NSString stringWithFormat:@"%@_js", G];
            [o appendFormat:@"%@:\n\tlea\trax, [rcx+%d]\n\tcmp\trax, rbx\n\tja\t%@\n", T, nv * vl, next];
            // the first k block from +0.0, a later one from C
            [o appendFormat:@"\tcmp\tqword ptr [rsp+16], 0\n\tjne\t%@_ld\n", T];
            for (int r = 0; r < nr; r++)
                for (int u = 0; u < nv; u++) {
                    int a = u + 8 * r;
                    [o appendFormat:(v512 || v256) ? @"\tvxor%@\t%@%d, %@%d, %@%d\n" : @"\txor%@\t%@%d, %@%d\n",
                                    P, R, a, R, a, R, a];
                }
            [o appendFormat:@"\tjmp\t%@_k0\n%@_ld:\n", T, T];
            for (int r = 0; r < nr; r++) {
                NSString* rowC = r == 0 ? @"rsi" : @"r14";
                for (int u = 0; u < nv; u++) {
                    int a = u + 8 * r;
                    if (v512 || v256)
                        [o appendFormat:@"\tvmovups\t%@%d, %@ ptr [%@ + rcx*%d + %d]\n", R, a, W, rowC, es, u * vb];
                    else
                        [o appendFormat:@"\tmovups\txmm%d, [%@ + rcx*%d + %d]\n", a, rowC, es, u * vb];
                }
            }
            [o appendFormat:@"%@_k0:\n\tlea\trdx, [r13 + rcx*%d]\n\tmov\trax, [rsp+16]\n\tcmp\trax, rbp\n\tjae\t%@_st\n%@_k:\n", T, es, T, T];
            for (int r = 0; r < nr; r++) {
                NSString* rowA = r == 0 ? @"r9" : @"r12";
                int bc = r == 0 ? 4 : 12; // the broadcast A[i+r][k]
                if (v512 || v256)
                    [o appendFormat:@"\tvbroadcast%@\t%@%d, [%@ + rax*%d]\n", f64 ? @"sd" : @"ss", R, bc, rowA, es];
                else
                    [o appendFormat:@"\tmov%@\txmm%d, [%@ + rax*%d]\n\tshuf%@\txmm%d, xmm%d, 0\n", S, bc, rowA, es, P, bc, bc];
            }
            for (int u = 0; u < nv; u++) {
                if (v512 || v256)
                    [o appendFormat:@"\tvmovups\t%@5, %@ ptr [rdx+%d]\n", R, W, u * vb];
                else
                    [o appendFormat:@"\tmovups\txmm5, [rdx+%d]\n", u * vb];
                for (int r = 0; r < nr; r++) {
                    int bc = r == 0 ? 4 : 12, tmp = r == 0 ? 6 : 13, acc = u + 8 * r;
                    if (fused)
                        [o appendFormat:@"\tvfmadd231%@\t%@%d, %@%d, %@5\n", P, R, acc, R, bc, R];
                    else if (v512 || v256)
                        [o appendFormat:@"\tvmul%@\t%@%d, %@%d, %@5\n\tvadd%@\t%@%d, %@%d, %@%d\n",
                                        P, R, tmp, R, bc, R, P, R, acc, R, acc, R, tmp];
                    else
                        [o appendFormat:@"\tmovaps\txmm%d, xmm%d\n\tmul%@\txmm%d, xmm5\n\tadd%@\txmm%d, xmm%d\n",
                                        tmp, bc, P, tmp, P, acc, tmp];
                }
            }
            [o appendFormat:@"\tadd\trdx, r11\n\tinc\trax\n\tcmp\trax, rbp\n\tjb\t%@_k\n%@_st:\n", T, T];
            for (int r = 0; r < nr; r++) {
                NSString* rowC = r == 0 ? @"rsi" : @"r14";
                for (int u = 0; u < nv; u++) {
                    int acc = u + 8 * r;
                    if (v512 || v256)
                        [o appendFormat:@"\tvmovups\t%@ ptr [%@ + rcx*%d + %d], %@%d\n", W, rowC, es, u * vb, R, acc];
                    else
                        [o appendFormat:@"\tmovups\t[%@ + rcx*%d + %d], xmm%d\n", rowC, es, u * vb, acc];
                }
            }
            [o appendFormat:@"\tadd\trcx, %d\n\tjmp\t%@\n", nv * vl, T];
        }
        // the last columns, one at a time per row, as the loop does them
        [o appendFormat:@"%@_js:\n\tcmp\trcx, rbx\n\tjae\t%@_in\n", G, G];
        for (int r = 0; r < nr; r++) {
            NSString* rowA = r == 0 ? @"r9" : @"r12";
            NSString* rowC = r == 0 ? @"rsi" : @"r14";
            [o appendFormat:@"\txorps\txmm0, xmm0\n\tmov\trax, [rsp+16]\n\ttest\trax, rax\n\tjz\t%@_sz%d\n\tmov%@\txmm0, [%@ + rcx*%d]\n",
                            G, r, S, rowC, es];
            [o appendFormat:@"%@_sz%d:\n\tlea\trdx, [r13 + rcx*%d]\n\tcmp\trax, rbp\n\tjae\t%@_ss%d\n", G, r, es, G, r];
            if (fused)
                [o appendFormat:@"%@_sk%d:\n\tmov%@\txmm1, [%@ + rax*%d]\n\tvfmadd231%@\txmm0, xmm1, [rdx]\n\tadd\trdx, r11\n\tinc\trax\n\tcmp\trax, rbp\n\tjb\t%@_sk%d\n",
                                G, r, S, rowA, es, S, G, r];
            else
                [o appendFormat:@"%@_sk%d:\n\tmov%@\txmm1, [%@ + rax*%d]\n\tmul%@\txmm1, [rdx]\n\tadd%@\txmm0, xmm1\n\tadd\trdx, r11\n\tinc\trax\n\tcmp\trax, rbp\n\tjb\t%@_sk%d\n",
                                G, r, S, rowA, es, S, S, G, r];
            [o appendFormat:@"%@_ss%d:\n\tmov%@\t[%@ + rcx*%d], xmm0\n", G, r, S, rowC, es];
        }
        [o appendFormat:@"\tinc\trcx\n\tjmp\t%@_js\n%@_in:\n", G, G];
        if (nr == 2)
            [o appendFormat:@"\tlea\tr9, [r9 + r10*2]\n\tlea\trsi, [rsi + rdi*2]\n\tadd\tr8, 2\n\tjmp\t%@_i\n", L];
    }
    // the next k block
    [o appendFormat:@"%@_end:\n\tmov\t[rsp+16], rbp\n\tcmp\trbp, [rsp+24]\n\tjb\t%@_kb\n\tadd\trsp, 48\n", L, L];
    if (v512 || v256)
        [o appendString:@"\tvzeroupper\n"];
    [o appendFormat:@"%@_one:\n\tmov\teax, 1\n\tjmp\t%@_ret\n%@_zero:\n\txor\teax, eax\n%@_ret:\n", L, L, L, L];
    [o appendString:@"\tpop\tr15\n\tpop\tr14\n\tpop\tr13\n\tpop\tr12\n\tpop\trbp\n\tpop\trbx\n\tret\n"];
    return o;
}

static BOOL sX86ThreadSafeARC = NO;
static NSInteger sX86ThreadSafeARCOverride = -1;

+ (void)setThreadSafeARCOverride:(NSInteger)mode
    {
    sX86ThreadSafeARCOverride = mode;
    }
+ (void)setBuildFma:(BOOL)fma
    {
    sBuildFma = fma;
    }
+ (void)setBuildAvx512:(BOOL)v
    {
    sBuildAvx512 = v;
    }
+ (BOOL)threadSafeARC
    {
    return sX86ThreadSafeARC;
    }

+ (NSString*)assemblyFromModule:(XTIRModule*)mod
    {
    sCanaryN = 0;
    sScrubN = 0;
    sFiN = 0;
    // Atomic reference counts (the security review, 2026-10-21): on when the
    // module spawns a thread, has no main (a library or plugin, whose caller
    // may have threads), or loads a plugin. Not always, as arm64 is: a locked
    // add costs arc_alloc 3.2x here. Mirrors the self-hosted arcAtomic.
    BOOL arcHasMain = NO;
    for (XTIRFunction* f in mod.functions)
        if ([f.name isEqualToString:@"main"])
            arcHasMain = YES;
    sX86ThreadSafeARC = sX86ThreadSafeARCOverride >= 0
                            ? (sX86ThreadSafeARCOverride != 0)
                            : ([mod referencesSymbolNamed:@"_xt_thread_create"]
                               || [mod referencesSymbolNamed:@"CBlock$make"] || !arcHasMain
                               || [mod referencesSymbolNamed:@"Plugin$load"]);
    NSMutableString* out = [NSMutableString string];
    [out appendString:@"\t.intel_syntax noprefix\n\t.text\n"];
    // Runtime SIMD dispatch (-msimd=auto): a dispatched function's NAME is a
    // stub that jumps through its slot, and its body is `<name>$base`; the
    // `<name>$avx2` clone is an ordinary function. The slots start at the
    // base bodies, so the program is correct before _xt_simd_select runs.
    NSMutableArray<NSString*>* simdNames = [NSMutableArray array];
    for (XTIRFunction* fn in mod.functions)
        {
        if (fn.blocks.count == 0)
            continue; // external proto — linker resolves
        if (fn.simdDispatch)
            {
            NSString* nm = fn.name;
            NSString* sn = [self safeSym:nm];
            if (sWin64)
                [out appendFormat:@"\t.globl\t%@\n%@:\n", sn, sn];
            else
                [out appendFormat:@"\t.globl\t%@\n\t.type\t%@, @function\n%@:\n", sn, sn, sn];
            [out appendFormat:@"\tjmp\tqword ptr [rip + __simd_%@]\n", nm];
            [simdNames addObject:nm];
            [fn renameTo:[nm stringByAppendingString:@"$base"]];
            }
        // One pool per function (bug 597). The peepholes parse every line into
        // autoreleased objects, and with no pool here nothing was freed until
        // the whole module was done: 16 GB on the Mac and 82 GB on Linux for
        // the compiler's own sources at -O2. Only the finished text survives.
        @autoreleasepool
            {
            NSMutableString* fbuf = [NSMutableString string]; // per-function → peephole
            [self emitFunction:fn module:mod into:fbuf];
            // peepholeLea again after the tail copies: a copied block that
            // starts with `mov r, r` can land after a 32-bit write of r (the
            // port explains).
            // An inline-asm body is the user's: out of the peepholes' sight.
            NSMutableArray<NSArray<NSString*>*>* asmBodies = [NSMutableArray array];
            BOOL hasAsm = [fbuf rangeOfString:@"\t# inline asm\n"].location != NSNotFound;
            NSString* pp = [self peepholeLea:[self peepholeTailDup:[self peepholeFlags:[self peepholeFallthrough:[self peepholeLea:[self peepholeCopyProp:hasAsm ? XTX86HideAsm(fbuf, asmBodies) : fbuf]]]]]];
            if (hasAsm)
                pp = XTX86RestoreAsm(pp, asmBodies, fbuf);
            [out appendString:[self withVzeroupper:pp avx:fn.simdLevel != nil vexAll:sBuildFma]];
            }
        }
    // The matrix kernels the module calls (idiom-matmul): `_auto` is dispatched
    // like a vectorised function (a stub, three bodies, a table row); a fixed
    // tier is one body under the called name. Module-private.
    // A `_fast` name is the fused kernel (C's multiply-adds, :goal(speed)):
    // vfmadd231 at the AVX2 and AVX-512 tiers, multiply then add at the base
    // tier, which has no FMA (#993).
    NSMutableSet<NSString*>* kernelBodies = [NSMutableSet set];
    for (NSString* et in @[ @"f32", @"f64" ])
        for (NSString* tier in @[ @"auto", @"base", @"avx2", @"avx512" ])
            for (NSString* fz in @[ @"", @"_fast" ])
            {
            BOOL fused = fz.length > 0;
            NSString* nm = [NSString stringWithFormat:@"__xt_x86_gemm_%@_%@%@", et, tier, fz];
            if (![mod referencesSymbolNamed:nm])
                continue;
            BOOL f64 = [et isEqualToString:@"f64"];
            if (![tier isEqualToString:@"auto"])
                {
                [out appendString:xtX86GemmKernel(f64, tier, nm, fused)];
                continue;
                }
            [out appendFormat:@"\t.text\n%@:\n\tjmp\tqword ptr [rip + __simd_%@]\n", nm, nm];
            for (NSString* t in @[ @"base", @"avx2", @"avx512" ])
                {
                NSString* body = [NSString stringWithFormat:@"%@$%@", nm, t];
                [out appendString:xtX86GemmKernel(f64, t, body, fused)];
                [kernelBodies addObject:body];
                }
            [simdNames addObject:nm];
            }
    // The int8 kernels (#154), one per signedness of A and B, dispatched as the
    // float ones are; no fused form (an integer sum is exact). As the port.
    for (unsigned e = 0; e < 4; e++)
        for (NSString* tier in @[ @"auto", @"base", @"avx2", @"avx512" ])
            {
            BOOL sa = e < 2, sb = (e & 1) == 0;
            NSString* nm = [NSString stringWithFormat:@"__xt_x86_gemm_%@%@_%@", sa ? @"s8" : @"u8", sb ? @"s8" : @"u8", tier];
            if (![mod referencesSymbolNamed:nm])
                continue;
            if (![tier isEqualToString:@"auto"])
                {
                [out appendString:xtX86Gemm8Kernel(sa, sb, tier, nm)];
                continue;
                }
            [out appendFormat:@"\t.text\n%@:\n\tjmp\tqword ptr [rip + __simd_%@]\n", nm, nm];
            for (NSString* t in @[ @"base", @"avx2", @"avx512" ])
                {
                NSString* body = [NSString stringWithFormat:@"%@$%@", nm, t];
                [out appendString:xtX86Gemm8Kernel(sa, sb, t, body)];
                [kernelBodies addObject:body];
                }
            [simdNames addObject:nm];
            }
    // The bf16 kernels (#154), dispatched as the float ones are. As the port.
    for (NSString* tier in @[ @"auto", @"base", @"avx2", @"avx512" ])
        for (NSString* fz in @[ @"", @"_fast" ])
            {
            NSString* nm = [NSString stringWithFormat:@"__xt_x86_gemm_bf16_%@%@", tier, fz];
            if (![mod referencesSymbolNamed:nm])
                continue;
            BOOL fast = fz.length > 0;
            if (![tier isEqualToString:@"auto"])
                {
                [out appendString:(fast && [tier isEqualToString:@"avx512"]) ? xtX86GemmBf16FastKernel(nm) : xtX86GemmBf16Kernel(tier, nm)];
                continue;
                }
            [out appendFormat:@"\t.text\n%@:\n\tjmp\tqword ptr [rip + __simd_%@]\n", nm, nm];
            for (NSString* t in @[ @"base", @"avx2", @"avx512" ])
                {
                NSString* body = [NSString stringWithFormat:@"%@$%@", nm, t];
                [out appendString:(fast && [t isEqualToString:@"avx512"]) ? xtX86GemmBf16FastKernel(body) : xtX86GemmBf16Kernel(t, body)];
                [kernelBodies addObject:body];
                }
            [simdNames addObject:nm];
            }
    // The skinny product's kernels (#927), for ParSkinny: a stub, three bodies
    // and a table row, but the stub's slot starts at a resolver that fills it
    // on the first call (_xt_simd_select4, XC_SIMD included), not at load, so
    // a module whose only dispatch is these (libRuntime) has no load-time
    // constructor. As the port.
    for (unsigned t = 0; t < 4; t++)
        {
        NSString* nm = [NSString stringWithFormat:@"__xt_x86_skinny%s", t == 0 ? "_f32" : (t == 1 ? "_bf16" : (t == 2 ? "_f16" : "c_f32"))];
        // System V only: on win64 a reference stays undefined at the link.
        if (sWin64 || ![mod referencesSymbolNamed:nm])
            continue;
        [out appendFormat:@"\t.text\n%@:\n\tjmp\tqword ptr [rip + __xtsk_slot%@]\n", nm, nm];
        [out appendFormat:@"%@$pick:\n\tpush\trdi\n\tlea\trdi, [rip + __xtsk_table%@]\n\tmov\tesi, 1\n"
                          @"\tcall\t_xt_simd_select4\n\tpop\trdi\n\tjmp\tqword ptr [rip + __xtsk_slot%@]\n", nm, nm, nm];
        for (unsigned k = 1; k < 4; k++)
            {
            NSString* body = [NSString stringWithFormat:@"%@$%s", nm, k == 1 ? "base" : (k == 2 ? "avx2" : "avx512")];
            [out appendString:xtX86SkinnyKernel(t, k, body)];
            }
        [out appendFormat:@"\t.data\n\t.p2align 3\n__xtsk_slot%@:\n\t.quad\t%@$pick\n"
                          @"__xtsk_table%@:\n\t.quad\t__xtsk_slot%@, %@$base, %@$avx2, %@$avx512\n\t.text\n",
                          nm, nm, nm, nm, nm, nm, nm];
        }
    // The selection: one table of {slot, base, avx2, avx512} and a load-time
    // constructor that hands it to the runtime, which fills each slot for the
    // level this machine (or XC_SIMD) picks. First in the constructor list, so
    // no other initialiser can call a function before its slot is set.
    if (simdNames.count)
        {
        [out appendFormat:@"\t.text\n__xt_simd_init:\n\tlea\t%@, [rip + __xt_simd_table]\n"
                          @"\tmov\t%@, %lu\n\tjmp\t_xt_simd_select4\n",
                          sWin64 ? @"rcx" : @"rdi", sWin64 ? @"edx" : @"esi",
                          (unsigned long)simdNames.count];
        [out appendString:@"\t.data\n\t.p2align 3\n"];
        for (NSString* nm in simdNames)
            [out appendFormat:@"__simd_%@:\n\t.quad\t%@$base\n", nm, nm];
        [out appendString:@"__xt_simd_table:\n"];
        // A level whose clone the prune dropped (it gained no wider vectors)
        // takes the next one down: avx512 -> avx2 -> base.
        NSMutableSet<NSString*>* have = [NSMutableSet set];
        for (XTIRFunction* fn in mod.functions)
            [have addObject:fn.name];
        [have unionSet:kernelBodies];
        for (NSString* nm in simdNames)
            {
            NSString* b = [nm stringByAppendingString:@"$base"];
            NSString* a2 = [have containsObject:[nm stringByAppendingString:@"$avx2"]] ? [nm stringByAppendingString:@"$avx2"] : b;
            NSString* a5 = [have containsObject:[nm stringByAppendingString:@"$avx512"]] ? [nm stringByAppendingString:@"$avx512"] : a2;
            [out appendFormat:@"\t.quad\t__simd_%@, %@, %@, %@\n", nm, b, a2, a5];
            }
        }

    // The Crypto framework's kernels the module calls (#1794). As the port.
    BOOL cryCaps = [mod referencesSymbolNamed:@"__xc_k_crypto_caps"];
    if (cryCaps)
        [out appendString:xtX86CryptoCapsKernel()];
    if ([mod referencesSymbolNamed:@"__xc_k_aes_ctr"])
        [out appendString:xtX86CryptoAesCtrKernel()];
    if ([mod referencesSymbolNamed:@"__xc_k_ghash"])
        [out appendString:xtX86CryptoGhashKernel()];
    if (cryCaps)
        [out appendString:@"\t.data\n__xc_crypto_state:\n\t.byte\t0\n\t.text\n"];

    // Read-only data: string literals (+ initialised globals).
    NSMutableString *rodata = [NSMutableString string], *data = [NSMutableString string],
                    *bss = [NSMutableString string];
    for (XTIRSymbol* sym in mod.symbols)
        {
        if (sym.kind == XTIRSymbolKindStringLit && sym.stringBytes)
            {
            // A table of 32-bit words (pack-native's decode tables) starts on
            // a 4-byte boundary.
            if ([sym.attributes[@"align4"] boolValue])
                [rodata appendString:@"\t.p2align\t2\n"];
            [rodata appendFormat:@"%@:\n", [self safeSym:sym.name]];
            [self emitBytes:sym.stringBytes into:rodata];
            }
        else if (sym.kind == XTIRSymbolKindDataGlobal)
            {
            // `extern` — defined in another module. Reserve no storage; emitting it here
            // would give this module a SECOND COPY whose writes never reach the other's.
            if (sym.isExternalGlobal)
                continue;
            // A numeric array the optimiser gave pages of its own (gpu-globals):
            // on a 16 KB boundary within its section, padded to whole 16 KB
            // pages, as it registered it.
            BOOL page = [sym.attributes[@"gpupage"] boolValue];
            // A global instance (#641): a heap instance's header, magic and
            // count, before the label, which names the fields as a reference
            // does. The count is immortal: 0x40000000 is so far from 0 and
            // from the teardown marker 0x80000000 that no run's retains and
            // releases reach either, and retain and release stay as they are.
            if ([sym.attributes[@"instance"] boolValue])
                {
                NSUInteger sz = sym.globalType ? [self fieldWidth:sym.globalType] : 8;
                if (sz >= 256)
                    [data appendString:@"\t.p2align\t6\n\t.zero\t56\n"];
                else
                    [data appendString:@"\t.p2align\t3\n"];
                // The header has a local label of its own, so the symbol
                // before it ends there and the global's ELF size (taken to
                // the next symbol) is the instance's alone.
                [data appendFormat:@"__xtc_gihdr_%@:\n\t.long\t0x58544F4E\n\t.long\t0x40000000\n", sym.name];
                // A `static` global is the module's own: no `.globl` (#1635).
                if (![sym.attributes[@"local"] boolValue])
                    [data appendFormat:@"%@\t.globl\t%@\n", (!sWin64 && [sym.attributes[@"interpose"] boolValue] ? [NSString stringWithFormat:@"\t.weak\t%@\n", [self safeSym:sym.name]] : @""), [self safeSym:sym.name]];
                [data appendFormat:@"%@:\n\t.zero\t%lu\n", [self safeSym:sym.name], (unsigned long)sz];
                continue;
                }
            if (sym.initialBytes)
                {
                NSData* bytes = sym.initialBytes;
                XTIRType* gt = sym.globalType;
                // The image ends with the last element its initialiser gives;
                // the rest of the slot is one zero fill (#1509). A scalar's
                // image is already its whole width.
                NSUInteger full = bytes.length;
                if (gt.kind == XTIRTypeKindAgg)
                    full = gt.layout ? [XTAggInitRelay extentOf:gt.layout
                                                    widthOfLeaf:^NSUInteger(XTIRType* t) {
                                                      return [XTX86_64Backend fieldWidth:t];
                                                    }]
                                     : [self fieldWidth:gt];
                if (full < bytes.length)
                    full = bytes.length;
                if (gt.kind == XTIRTypeKindAgg && gt.layout)
                    {
                    bytes = [XTAggInitRelay relay:bytes
                                           layout:gt.layout
                                      widthOfLeaf:^NSUInteger(XTIRType* t) {
                                        return [XTX86_64Backend fieldWidth:t];
                                      }
                                        bigEndian:NO];
                    }
                // The FE carries a float global's initialiser as 8 IEEE-double bits
                // regardless of its declared width; re-encode to the native target
                // width (F32 single / F64 double) so an F32 global isn't left with
                // the double's low 4 (zero) bytes. (Byte-list inits already match
                // the slot size, so length==fieldWidth bypasses this.) Mirrors
                // XTArm64Backend.
                if (gt && [self isFloatKind:gt.kind] && bytes.length != [self fieldWidth:gt])
                    {
                    uint64_t raw = 0;
                    [bytes getBytes:&raw length:MIN((NSUInteger)8, bytes.length)];
                    double v;
                    memcpy(&v, &raw, sizeof(v));
                    if (gt.kind == XTIRTypeKindF64)
                        {
                        bytes = [NSData dataWithBytes:&raw length:8];
                        }
                    else
                        {
                        float fv = (float)v;
                        uint32_t fb;
                        memcpy(&fb, &fv, sizeof(fb));
                        bytes = [NSData dataWithBytes:&fb length:4];
                        }
                    }
                // A scalar's image is its whole width once re-encoded.
                if (gt.kind != XTIRTypeKindAgg)
                    full = bytes.length;
                // A file-scope global has EXTERNAL linkage in C — export it so
                // separate units share one definition. Local-only (no `.globl`)
                // gave each unit a private copy: on win64 every object's own
                // stdlib state (class statics, init guards), so code inlined
                // in one object read state another had never initialised (the
                // split-built xcc.exe printed "(null)" for every string). The
                // PE linker keeps the first definition, as ELF keeps one
                // COMMON slot; a DLL exports it, and a client imports it only
                // when bound (`dllimport`). A `static` global is the module's
                // own (#1635).
                if (![sym.attributes[@"local"] boolValue])
                    [data appendFormat:@"%@\t.globl\t%@\n", (!sWin64 && [sym.attributes[@"interpose"] boolValue] ? [NSString stringWithFormat:@"\t.weak\t%@\n", [self safeSym:sym.name]] : @""), [self safeSym:sym.name]];
                if (page)
                    [data appendString:@"\t.p2align\t14\n"];
                // An array of 256 bytes or more starts on a cache line, so a
                // vector loop's 64-byte loads over it never split across two
                // (2026-10-28). As the port.
                else if (full >= 256)
                    [data appendString:@"\t.p2align\t6\n"];
                [data appendFormat:@"%@:\n", [self safeSym:sym.name]];
                [self emitBytes:bytes into:data];
                if (page)
                    full = (full + 16383) & ~(NSUInteger)16383;
                if (full > bytes.length)
                    [data appendFormat:@"\t.zero\t%lu\n", (unsigned long)(full - bytes.length)];
                }
            // uninitialised → COMMON / BSS
            else
                {
                // Size with the RECOMPUTED native width (pointer = 8, Agg via
                // aggSize), not the FE 2-byte-pointer/0-for-Ptr byteWidth — else a
                // global that is written at its native width overflows into the
                // adjacent global and cross-corrupts it. This covers static-class
                // data (__sdata_<C>, an Agg) AND a bare class-pointer global
                // (`Foo@ g;`): the latter has byteWidth 0, so the old code gave it
                // 1 byte, and an 8-byte pointer store clobbered the next global —
                // whose stale value then faulted the ARC release-before-assign.
                XTIRType* gt = sym.globalType;
                NSUInteger sz = gt ? [self fieldWidth:gt] : 1;
                if (sz == 0)
                    sz = 1;
                if (page)
                    sz = (sz + 16383) & ~(NSUInteger)16383;
                if (sWin64)
                    {
                    if (page)
                        [bss appendString:@"\t.p2align\t14\n"];
                    else if (sz >= 256)
                        [bss appendString:@"\t.p2align\t6\n"];
                    // Shared by every object, as initialised data above; a
                    // `static` global is the module's own (#1635).
                    if (![sym.attributes[@"local"] boolValue])
                        [bss appendFormat:@"\t.globl\t%@\n", [self safeSym:sym.name]];
                    [bss appendFormat:@"%@:\n\t.zero\t%lu\n", [self safeSym:sym.name], (unsigned long)sz];
                    }
                else
                    {
                    // An UNINITIALISED file-scope global is a C tentative
                    // definition → a COMMON symbol, so separately-compiled units
                    // (and #used C libraries) merge it to one slot. A local
                    // `.bss` def gave each unit a PRIVATE copy — cross-object
                    // writes never met (c2xc bug 36, cross-object variant).
                    NSUInteger al = page ? 16384 : (sz >= 256 ? 64 : (sz >= 8 ? 8 : (sz >= 4 ? 4 : (sz >= 2 ? 2 : 1))));
                    // A library's standard-library state (`exported`) is named
                    // by `.globl` too, which is what puts it in a .so's exports.
                    if ([sym.attributes[@"exported"] boolValue])
                        [bss appendFormat:@"%@\t.globl\t%@\n", (!sWin64 && [sym.attributes[@"interpose"] boolValue] ? [NSString stringWithFormat:@"\t.weak\t%@\n", [self safeSym:sym.name]] : @""), [self safeSym:sym.name]];
                    [bss appendFormat:@"\t.comm\t%@, %lu, %lu\n",
                                      [self safeSym:sym.name], (unsigned long)sz, (unsigned long)al];
                    }
                }
            }
        }
    // VTables — one 4-byte function pointer per slot (heap-pointer width). Code
    // One 8-byte (.quad) function pointer per slot — host pointers are 8 bytes.
    NSMutableString* vtbl = [NSMutableString string];
    // The win64 vtable words naming shared state, for the table below (#1696),
    // and each symbol by name (the first of it), as the port's symNamed.
    NSMutableArray<NSString*>* shWords = [NSMutableArray array];
    NSMutableDictionary<NSString*, XTIRSymbol*>* symByName = [NSMutableDictionary dictionary];
    for (XTIRSymbol* sym in mod.symbols)
        if (sym.name && !symByName[sym.name])
            symByName[sym.name] = sym;
    for (XTIRSymbol* sym in mod.symbols)
        {
        if (sym.kind != XTIRSymbolKindVTable)
            continue;
        // `extern` — an imported class's vtable lives in its library; emit no local
        // copy (a second table at a different address would break RTTI identity, which
        // compares vtable addresses). The AddrOf reference resolves to the one table.
        if (sym.isExternalGlobal)
            continue;
        // `.weak` before a definition every library carrying it shares (#1696).
        // As the port's weakLine.
        [vtbl appendString:(!sWin64 && [sym.attributes[@"interpose"] boolValue] ? [NSString stringWithFormat:@"\t.weak\t%@\n", [self safeSym:sym.name]] : @"")];
        [vtbl appendFormat:@"\t.globl\t%@\n\t.p2align 2\n%@:\n", [self safeSym:sym.name], [self safeSym:sym.name]];
        NSArray<NSString*>* entries = sym.vtableEntryNames;
        if (entries.count == 0)
            {
            [vtbl appendString:@"\t.quad\t0\n"];
            continue;
            }
        for (NSString* e in entries)
            {
            if (!e.length)
                {
                [vtbl appendString:@"\t.quad\t0\n"];
                continue;
                }
            // Conformance itable (protoId, &table) pairs: the id is a literal value.
            if ([e hasPrefix:@"__protoid_"])
                [vtbl appendFormat:@"\t.quad\t%@\n", [e substringFromIndex:[@"__protoid_" length]]];
            // A word naming shared state (a parent's table) on win64: listed for
            // the DLL's entry point to point at the copy the program uses.
            else if (sWin64 && [symByName[e].attributes[@"interpose"] boolValue])
                {
                [vtbl appendFormat:@".Lxcc_shw%lu:\n\t.quad\t%@\n", (unsigned long)shWords.count, [self safeSym:e]];
                [shWords addObject:e];
                }
            else
                [vtbl appendFormat:@"\t.quad\t%@\n", [self safeSym:e]];
            }
        }

    // The lane order of VMulHi's AVX-512 merge: the high dword of each even
    // product (table 1), then of each odd one (table 2). As the port.
    if (sNeedMulHiIdx)
        {
        [rodata appendString:@"\t.p2align\t6\n__xc_vmulhi_idx:\n"];
        for (unsigned i = 0; i < 8; i++)
            [rodata appendFormat:@"\t.long\t%u, %u\n", 2 * i + 1, 2 * i + 17];
        sNeedMulHiIdx = NO;
        }
    if (rodata.length)
        {
        [out appendString:@"\t.section .rodata\n"];
        [out appendString:rodata];
        }
    // The tables in one run, in their own section, between __xt_vtbl_lo and
    // __xt_vtbl_hi: the in-house linkers find the run by those labels and
    // describe it in the image (an ELF program header, a PE section), which is
    // where a checked build's vtable check (CheckedVtbl.xc) reads each loaded
    // image's range from.
    if (vtbl.length)
        {
        [out appendString:sWin64 ? @"\t.section\t.xtvt,\"dw\"\n" : @"\t.section\txt_vtbl,\"aw\"\n"];
        [out appendString:@"\t.p2align\t3\n__xt_vtbl_lo:\n"];
        [out appendString:vtbl];
        [out appendString:@"__xt_vtbl_hi:\n"];
        }
    if (data.length)
        {
        [out appendString:@"\t.data\n"];
        [out appendString:data];
        }
    if (bss.length)
        {
        [out appendString:@"\t.bss\n"];
        [out appendString:bss];
        }
    // Load-time constructors — static initialisers, XG-NIB factory
    // self-registration, the set-up of global instances in a module without
    // main. A table of pointers in .data between `__xt_ctors_start` and
    // `__xt_ctors_end`, which crt-linux.s and crt-win64.s walk before calling
    // main. This toolchain has no ld script and no libc start that walks an
    // `.init_array`, so the program's table is a plain run of data the start
    // code finds by its bounds.
    //
    // The ENTRY module — the one defining main — always defines the bounds,
    // empty or not, since the crt references them. In an object built
    // without main the object writer turns the table into the object's
    // `.init_array` (`.CRT$XCU` on win64) and drops the bounds, and the link
    // adds every object's entries to the program's table after the program's
    // own, in link order. A library hands its table to the program
    // (libinit-linux.s) or runs it when it loads (dllmain-win64.s). A module
    // that defines neither main nor a constructor defines nothing.
    BOOL hasMain = NO;
    for (XTIRFunction* fn in mod.functions)
        if ([fn.name isEqualToString:@"main"])
            {
            hasMain = YES;
            break;
            }
    if (mod.moduleInitFunctionNames.count > 0 || hasMain || simdNames.count)
        {
        [out appendString:@"\t.data\n\t.p2align 3\n\t.globl\t__xt_ctors_start\n__xt_ctors_start:\n"];
        if (simdNames.count)
            [out appendString:@"\t.quad\t__xt_simd_init\n"];
        for (NSString* initName in mod.moduleInitFunctionNames)
            [out appendFormat:@"\t.quad\t%@\n", [self safeSym:initName]];
        [out appendString:@"\t.globl\t__xt_ctors_end\n__xt_ctors_end:\n"];
        }
    // A win64 library's words for the standard-library state it shares with
    // other libraries, and the table dllmain-win64.s walks to point them, and
    // the vtable words naming that state, at the copy the program uses
    // (#1696). As the port's emitSharedTable.
    if (sWin64)
        {
        NSMutableArray<NSString*>* names = [NSMutableArray array];
        for (XTIRSymbol* sym in mod.symbols)
            if (!sym.isExternalGlobal && [sym.attributes[@"interpose"] boolValue]
                && (sym.kind == XTIRSymbolKindDataGlobal || sym.kind == XTIRSymbolKindVTable))
                [names addObject:sym.name];
        if (names.count || shWords.count)
            {
            [out appendString:@"\t.data\n\t.p2align 3\n"];
            for (NSString* n in names)
                [out appendFormat:@"__xcc_sh_%@:\n\t.quad\t%@\n", [self safeSym:n], [self safeSym:n]];
            [out appendFormat:@"__xcc_sh_tab:\n\t.quad\t%lu\n", (unsigned long)(names.count + shWords.count)];
            for (NSUInteger i = 0; i < names.count; i++)
                [out appendFormat:@"\t.quad\t__xcc_sh_%@, .Lxcc_shn%lu, 0\n", [self safeSym:names[i]], (unsigned long)i];
            for (NSUInteger i = 0; i < shWords.count; i++)
                [out appendFormat:@"\t.quad\t.Lxcc_shw%lu, .Lxcc_shn%lu, 0\n", (unsigned long)i, (unsigned long)(names.count + i)];
            for (NSUInteger i = 0; i < names.count; i++)
                [out appendFormat:@".Lxcc_shn%lu:\n\t.asciz\t\"%@\"\n", (unsigned long)i, [self safeSym:names[i]]];
            for (NSUInteger i = 0; i < shWords.count; i++)
                [out appendFormat:@".Lxcc_shn%lu:\n\t.asciz\t\"%@\"\n", (unsigned long)(names.count + i), [self safeSym:shWords[i]]];
            }
        }
    return out;
    }

// Emit an NSData as `.byte b, b, …` (8 per line).
+ (void)emitBytes:(NSData*)bytes into:(NSMutableString*)out
    {
    const uint8_t* p = bytes.bytes;
    NSUInteger n = bytes.length;
    for (NSUInteger i = 0; i < n; i += 8)
        {
        [out appendString:@"\t.byte\t"];
        for (NSUInteger j = i; j < n && j < i + 8; j++)
            [out appendFormat:@"%@%u", j > i ? @", " : @"", (unsigned)p[j]];
        [out appendString:@"\n"];
        }
    }

// SSE packed arithmetic mnemonic for a lane type + Vec opcode (nil = unsupported).
// Integer lanes need SSE2 (SSE4.1 for pmulld); float lanes SSE.
+ (NSString*)sseMnemForVecOp:(XTIROpcode)op lane:(XTIRType*)lane
    {
    BOOL flt = lane && [self isFloatKind:lane.kind];
    if (flt)
        {
        BOOL d = lane.kind == XTIRTypeKindF64;
        switch (op)
            {
        case XTIROpVAdd:
            return d ? @"addpd" : @"addps";
        case XTIROpVSub:
            return d ? @"subpd" : @"subps";
        case XTIROpVMul:
            return d ? @"mulpd" : @"mulps";
        case XTIROpVDiv:
            return d ? @"divpd" : @"divps";
        case XTIROpVSqrt:
            return d ? @"sqrtpd" : @"sqrtps";
        case XTIROpVAnd:
            return d ? @"andpd" : @"andps";
        case XTIROpVOr:
            return d ? @"orpd" : @"orps";
        case XTIROpVXor:
            return d ? @"xorpd" : @"xorps";
        case XTIROpVMax:
            return d ? @"maxpd" : @"maxps";
        case XTIROpVMin:
            return d ? @"minpd" : @"minps";
        default:
            return nil;
            }
        }
    NSUInteger w = [self fieldWidth:lane]; // lane byte width: 1/2/4/8
    BOOL sgn = lane && XTIRTypeKindIsSigned(lane.kind);
    switch (op)
        {
    case XTIROpVAdd:
        return w == 1 ? @"paddb" : w == 2 ? @"paddw"
                               : w == 4   ? @"paddd"
                                          : @"paddq";
    case XTIROpVSub:
        return w == 1 ? @"psubb" : w == 2 ? @"psubw"
                               : w == 4   ? @"psubd"
                                          : @"psubq";
    case XTIROpVMul:
        return w == 2 ? @"pmullw" : w == 4 ? @"pmulld"
                                           : nil; // no 8/16-bit-lane byte mul
    case XTIROpVAnd:
        return @"pand";
    case XTIROpVOr:
        return @"por";
    case XTIROpVXor:
        return @"pxor";
    case XTIROpVMax:
        return w == 4 ? (sgn ? @"pmaxsd" : @"pmaxud") : w == 2 ? (sgn ? @"pmaxsw" : @"pmaxuw")
                                                    : w == 1   ? (sgn ? @"pmaxsb" : @"pmaxub")
                                                               : nil;
    case XTIROpVMin:
        return w == 4 ? (sgn ? @"pminsd" : @"pminud") : w == 2 ? (sgn ? @"pminsw" : @"pminuw")
                                                    : w == 1   ? (sgn ? @"pminsb" : @"pminub")
                                                               : nil;
    default:
        return nil;
        }
    }

// Whole-function SSE register assignment for Vec-typed values. Linear-scan with
// reuse over live intervals; a vector phi coalesces its incoming values onto the
// phi's own register (an in-place accumulator needs no back-edge copy). Ported
// from the arm64 vector allocator; pool is xmm2..xmm15.
// The classes that may be given up (one member, no phi) and, of those, the
// constant splats (the port's vecRematCandidates).
+ (void)vecRematCandidates:(XTIRFunction*)fn
                   vecVals:(id<NSFastEnumeration>)vecVals
                   classOf:(XTIRValueId (^)(XTIRValueId))classOf
                  phiClass:(NSSet<NSNumber*>*)phiClass
                   rematOf:(NSMutableDictionary<NSNumber*, XTIROperand*>*)rematOf
                 spillable:(NSMutableSet<NSNumber*>*)spillable
    {
    NSMutableSet<NSNumber*>* members = [NSMutableSet set];
    for (NSNumber* v in vecVals)
        if (classOf(v.unsignedIntegerValue) != v.unsignedIntegerValue)
            [members addObject:@(classOf(v.unsignedIntegerValue))];
    // A value a vector phi reads keeps a register: the edge copy moves it from
    // one (#220: an entry value kept apart from its phi, made again where
    // read, was never copied in). As the port.
    NSMutableSet<NSNumber*>* phiIn = [NSMutableSet set];
    for (XTIRBlock* pb in fn.blocks)
        for (XTIRInsn* p in pb.phiNodes)
            if (p.result && p.result.type.kind == XTIRTypeKindVec)
                for (XTIROperand* o in p.operands)
                    if (o.kind == XTIROperandKindUse)
                        [phiIn addObject:@(o.valueId)];
    for (NSNumber* v in vecVals)
        if (classOf(v.unsignedIntegerValue) == v.unsignedIntegerValue && ![members containsObject:v]
            && ![phiClass containsObject:v] && ![phiIn containsObject:v])
            [spillable addObject:v];
    NSMutableDictionary<NSNumber*, XTIRInsn*>* consts = [NSMutableDictionary dictionary];
    for (XTIRBlock* bb in fn.blocks)
        for (XTIRInsn* n in bb.instructions)
            if (n.opcode == XTIROpConst && n.result && n.operands.count >= 1
                && (n.operands[0].kind == XTIROperandKindImmI || n.operands[0].kind == XTIROperandKindImmF))
                consts[@(n.result.valueId)] = n;
    for (XTIRBlock* bb in fn.blocks)
        for (XTIRInsn* n in bb.instructions)
            {
            if (n.opcode != XTIROpVSplat || !n.result || n.operands.count < 1)
                continue;
            NSNumber* v = @(n.result.valueId);
            if (classOf(v.unsignedIntegerValue) != v.unsignedIntegerValue || [members containsObject:v]
                || [phiClass containsObject:v] || [phiIn containsObject:v])
                continue;
            XTIROperand* o = n.operands[0];
            XTIROperand* k = nil;
            if (o.kind == XTIROperandKindImmI || o.kind == XTIROperandKindImmF)
                k = o;
            else if (o.kind == XTIROperandKindUse && consts[@(o.valueId)])
                k = consts[@(o.valueId)].operands[0];
            // A float constant other than +0.0 is not made again: the splat
            // reads a float through loadF, which has only a value's slot or
            // home to read, and made every such constant 0.0 (#307). Such a
            // splat is spilled instead. As the port.
            if (k && k.kind == XTIROperandKindImmF && k.floatRawBytes != 0)
                k = nil;
            if (k)
                rematOf[v] = k;
            }
    }

// The phi classes that may live in a frame slot (#307): those whose edges move
// nothing between registers, so that with the whole class in one slot no edge
// needs a copy. The phi heads its own class, every value it takes is a member,
// every member is an instruction's result (not a phi, not folded into its
// reader), and neither the phi nor a member is read by another phi or a
// terminator. As the port's vecPhiSpillCandidates.
+ (NSSet<NSNumber*>*)vecPhiSpillCandidates:(XTIRFunction*)fn canon:(NSDictionary<NSNumber*, NSNumber*>*)canon
    {
    NSMutableSet<NSNumber*>* r = [NSMutableSet set];
    NSMutableSet<NSNumber*>* defined = [NSMutableSet set];
    NSMutableSet<NSNumber*>* termRead = [NSMutableSet set];
    for (XTIRBlock* bb in fn.blocks)
        {
        for (XTIRInsn* n in bb.instructions)
            if (n.result)
                [defined addObject:@(n.result.valueId)];
        for (XTIROperand* o in bb.terminator.operands)
            if (o.kind == XTIROperandKindUse)
                [termRead addObject:@(o.valueId)];
        }
    for (XTIRBlock* pb in fn.blocks)
        for (XTIRInsn* p in pb.phiNodes)
            {
            if (!p.result || p.result.type.kind != XTIRTypeKindVec)
                continue;
            NSNumber* c = @(p.result.valueId);
            if (canon[c] || [termRead containsObject:c] || sFold[c])
                continue;
            BOOL ok = YES;
            for (XTIROperand* o in p.operands)
                {
                if (o.kind == XTIROperandKindBlock)
                    continue;
                if (o.kind != XTIROperandKindUse || ![canon[@(o.valueId)] isEqual:c])
                    {
                    ok = NO;
                    break;
                    }
                }
            for (NSNumber* m in canon)
                {
                if (!ok)
                    break;
                if (![canon[m] isEqual:c])
                    continue;
                if (![defined containsObject:m] || [termRead containsObject:m] || sFold[m])
                    ok = NO;
                }
            for (XTIRBlock* qb in fn.blocks)
                {
                if (!ok)
                    break;
                for (XTIRInsn* q in qb.phiNodes)
                    {
                    if (q == p)
                        continue;
                    for (XTIROperand* o in q.operands)
                        if (o.kind == XTIROperandKindUse
                            && (o.valueId == p.result.valueId || [canon[@(o.valueId)] isEqual:c]))
                            ok = NO;
                    }
                }
            if (ok)
                [r addObject:c];
            }
    return r;
    }

// Whether a vector phi's incoming value must keep its own register (#220): it
// is made before the phi's block (index h) and something other than the phi
// reads it in that block or after (a loop's bound, read on every pass).
// Coalesced, the phi's updates would overwrite it. As the port.
static BOOL vecPhiInLive(XTIRFunction* fn, XTIRInsn* p, NSUInteger h, XTIRValueId v)
    {
    NSInteger dv = -1;
    NSUInteger nb = fn.blocks.count;
    for (NSUInteger b = 0; b < nb && dv < 0; b++)
        {
        XTIRBlock* bb = fn.blocks[b];
        for (XTIRInsn* q in bb.phiNodes)
            if (dv < 0 && q.result && q.result.valueId == v)
                dv = (NSInteger)b;
        for (XTIRInsn* q in bb.instructions)
            if (dv < 0 && q.result && q.result.valueId == v)
                dv = (NSInteger)b;
        }
    if (dv >= (NSInteger)h)
        return NO;
    for (NSUInteger b = h; b < nb; b++)
        {
        XTIRBlock* bb = fn.blocks[b];
        NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:bb.phiNodes];
        [all addObjectsFromArray:bb.instructions];
        if (bb.terminator)
            [all addObject:bb.terminator];
        for (XTIRInsn* u in all)
            {
            if (u == p)
                continue;
            for (XTIROperand* o in u.operands)
                if (o.kind == XTIROperandKindUse && o.valueId == v)
                    return YES;
            }
        }
    return NO;
    }

// xmmN, ymmN or zmmN for the width of value vid.
static NSString* vecScratchName(XTIRFunction* fn, XTIRValueId vid, unsigned r)
    {
    XTIRValue* vv = fn.values[@(vid)];
    BOOL wide = vv && vv.type.kind == XTIRTypeKindVec && vv.type.byteWidth == 32;
    BOOL wide512 = vv && vv.type.kind == XTIRTypeKindVec && vv.type.byteWidth == 64;
    return [NSString stringWithFormat:@"%@%u", wide512 ? @"zmm" : wide ? @"ymm" : @"xmm", r];
    }

// A spilled vector between its frame slot and register `reg`.
static void vecSlotMove(XTIRFunction* fn, XTIRValueId vid, NSString* reg, BOOL load,
                        NSDictionary<NSNumber*, NSNumber*>* slot, NSMutableString* out)
    {
    NSNumber* home = sVSpillAlias[@(vid)] ?: @(vid);
    unsigned long off = slot[home].unsignedLongValue;
    XTIRValue* vv = fn.values[@(vid)];
    NSUInteger w = vv ? vv.type.byteWidth : 16;
    if (w == 64)
        {
        if (load)
            [out appendFormat:@"\tvmovdqu32\t%@, zmmword ptr [rbp-%lu]\n", reg, off];
        else
            [out appendFormat:@"\tvmovdqu32\tzmmword ptr [rbp-%lu], %@\n", off, reg];
        }
    else if (w == 32)
        {
        if (load)
            [out appendFormat:@"\tvmovdqu\t%@, ymmword ptr [rbp-%lu]\n", reg, off];
        else
            [out appendFormat:@"\tvmovdqu\tymmword ptr [rbp-%lu], %@\n", off, reg];
        }
    else if (load)
        [out appendFormat:@"\tmovdqu\t%@, xmmword ptr [rbp-%lu]\n", reg, off];
    else
        [out appendFormat:@"\tmovdqu\txmmword ptr [rbp-%lu], %@\n", off, reg];
    }

// emitInsn, with the given-up vector values made, reloaded and stored around it
// (the port's emitInsn).
+ (void)emitInsnSpilling:(XTIRInsn*)in fn:(XTIRFunction*)fn module:(XTIRModule*)mod
                    slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                     out:(NSMutableString*)out
    {
    if (sVRemat.count == 0 && sVSpill.count == 0)
        {
        [self emitInsn:in fn:fn module:mod slot:slot out:out];
        return;
        }
    if (in.result && sVRemat[@(in.result.valueId)])
        return;
    NSMutableDictionary<NSNumber*, NSString*>* vec = (NSMutableDictionary<NSNumber*, NSString*>*)sVec;
    NSMutableArray<NSNumber*>* made = [NSMutableArray array];
    unsigned scratch = 15;
    for (XTIROperand* o in in.operands)
        {
        if (o.kind != XTIROperandKindUse || [made containsObject:@(o.valueId)])
            continue;
        BOOL re = sVRemat[@(o.valueId)] != nil;
        if (!re && !([sVSpill containsObject:@(o.valueId)] && !sFold[@(o.valueId)]))
            continue;
        // Three operands at most, in xmm15-xmm13: below that the scratch would
        // meet the spilled result's xmm12 and then the allocator's own pool.
        // No vector instruction reads more than three vectors (VBsl).
        if (scratch < 13)
            {
            fprintf(stderr, "xcc-cg-x86_64: error: vector register pressure exceeded "
                            "the %d-register SSE pool in '%s'\n",
                    14,
                    fn.name.UTF8String);
            exit(1);
            }
        NSString* name = vecScratchName(fn, o.valueId, scratch);
        scratch--;
        vec[@(o.valueId)] = name;
        if (re)
            {
            XTIRInsn* sp = [[XTIRInsn alloc] initWithOpcode:XTIROpVSplat
                                                     result:fn.values[@(o.valueId)]
                                                   operands:@[ sVRemat[@(o.valueId)] ]
                                                     dbgLoc:nil];
            [self emitInsn:sp fn:fn module:mod slot:slot out:out];
            }
        else
            vecSlotMove(fn, o.valueId, name, YES, slot, out);
        [made addObject:@(o.valueId)];
        }
    BOOL store = in.result && [sVSpill containsObject:@(in.result.valueId)] && !sFold[@(in.result.valueId)];
    NSString* rn = nil;
    if (store)
        {
        rn = vecScratchName(fn, in.result.valueId, 12);
        vec[@(in.result.valueId)] = rn;
        }
    [self emitInsn:in fn:fn module:mod slot:slot out:out];
    if (store)
        {
        vecSlotMove(fn, in.result.valueId, rn, NO, slot, out);
        [vec removeObjectForKey:@(in.result.valueId)];
        }
    for (NSNumber* v in made)
        [vec removeObjectForKey:v];
    }

+ (NSDictionary<NSNumber*, NSString*>*)assignVectorRegsFor:(XTIRFunction*)fn
    {
    NSMutableSet<NSNumber*>* vecVals = [NSMutableSet set];
    for (XTIRBlock* bb in fn.blocks)
        {
        for (XTIRInsn* p in bb.phiNodes)
            if (p.result && p.result.type.kind == XTIRTypeKindVec)
                [vecVals addObject:@(p.result.valueId)];
        for (XTIRInsn* in in bb.instructions)
            if (in.result && in.result.type.kind == XTIRTypeKindVec)
                [vecVals addObject:@(in.result.valueId)];
        }
    // A VLoad folded into its reader has no register.
    for (NSNumber* k in sFold)
        if (sFold[k].opcode == XTIROpVLoad)
            [vecVals removeObject:k];
    if (vecVals.count == 0)
        return nil;

    NSMutableDictionary<NSNumber*, NSNumber*>* canon = [NSMutableDictionary dictionary];
    for (NSUInteger hb = 0; hb < fn.blocks.count; hb++)
        for (XTIRInsn* p in fn.blocks[hb].phiNodes)
            {
            if (!p.result || p.result.type.kind != XTIRTypeKindVec)
                continue;
            for (XTIROperand* o in p.operands)
                if (o.kind == XTIROperandKindUse && !vecPhiInLive(fn, p, hb, o.valueId))
                    canon[@(o.valueId)] = @(p.result.valueId);
            }
    XTIRValueId (^classOf)(XTIRValueId) = ^XTIRValueId(XTIRValueId v) {
      NSNumber* c = canon[@(v)];
      return c ? c.unsignedIntegerValue : v;
    };

    NSMutableDictionary<NSNumber*, NSNumber*>* lo = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber*, NSNumber*>* hi = [NSMutableDictionary dictionary];
    void (^touch)(XTIRValueId, NSInteger) = ^(XTIRValueId v, NSInteger pos) {
      if (![vecVals containsObject:@(v)])
          return;
      NSNumber* cls = @(classOf(v));
      if (!lo[cls] || pos < lo[cls].integerValue)
          lo[cls] = @(pos);
      if (!hi[cls] || pos > hi[cls].integerValue)
          hi[cls] = @(pos);
    };
    NSInteger pos = 0;
    NSMutableArray<NSNumber*>* blkPosStart = [NSMutableArray array]; // per-block first linear pos
    NSMutableArray<NSNumber*>* blkPosEnd = [NSMutableArray array];   // per-block last linear pos
    for (XTIRBlock* bb in fn.blocks)
        {
        [blkPosStart addObject:@(pos)];
        NSMutableArray<XTIRInsn*>* all = [NSMutableArray array];
        [all addObjectsFromArray:bb.phiNodes];
        [all addObjectsFromArray:bb.instructions];
        if (bb.terminator)
            [all addObject:bb.terminator];
        for (XTIRInsn* insn in all)
            {
            if (insn.result)
                touch(insn.result.valueId, pos);
            for (XTIROperand* o in insn.operands)
                if (o.kind == XTIROperandKindUse)
                    touch(o.valueId, pos);
            pos++;
            }
        [blkPosEnd addObject:@(pos > 0 ? pos - 1 : 0)];
        }

    // Back-edge-aware interval extension (see the arm64 twin in
    // allocateVectorRegistersForCtx: for the full rationale). A loop-invariant
    // vector value materialised ONCE before a loop (e.g. a preheader splat) is
    // read every iteration and must stay live across the back-edge, else its
    // xmm register is reused mid-loop and the splat is corrupted on the next
    // iteration. For each natural loop [header..latch] (a terminator edge to an
    // earlier/equal block; loop bodies are contiguous ranges), any class defined
    // before the loop and last-used inside it is extended to the loop's end.
    NSUInteger nblk = fn.blocks.count;
    for (NSUInteger bi = 0; bi < nblk; bi++)
        {
        XTIRInsn* t = fn.blocks[bi].terminator;
        if (!t)
            continue;
        for (XTIROperand* o in t.operands)
            {
            if (o.kind != XTIROperandKindBlock || !o.blockRef)
                continue;
            NSUInteger tgt = [fn.blocks indexOfObjectIdenticalTo:o.blockRef];
            if (tgt == NSNotFound || tgt > bi)
                continue; // forward edge, not a loop
            NSInteger loopStart = blkPosStart[tgt].integerValue;
            NSInteger loopEnd = blkPosEnd[bi].integerValue;
            for (NSNumber* cls in lo.allKeys)
                {
                if (lo[cls].integerValue < loopStart &&
                    hi[cls].integerValue >= loopStart &&
                    hi[cls].integerValue <= loopEnd)
                    hi[cls] = @(loopEnd);
                }
            }
        }

    NSArray<NSNumber*>* classes = [lo.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSNumber* a, NSNumber* b) {
      return [lo[a] compare:lo[b]];
    }];
    // Pool: xmm2..xmm15 (xmm0/xmm1 stay emission scratch — VICmp/VReduce/VAddLP
    // synthesise masks in them). Allocation pops from the END, so the order is
    // reverse preference: xmm15..xmm8 first (the historical pool), then
    // xmm5..xmm2, and xmm7/xmm6 dead last — those two are callee-saved on
    // Win64 (the prologue does not save xmm regs), so they are touched only
    // under pressure no real program has reached. Exhaustion is a HARD error:
    // the old `?: @(15)` fallback silently reused a live register, which is
    // how vectorize_outer_iv_addend computed src[i]² instead of src[i]*3
    // (pmulld xmm15, xmm15 — the splat-of-3 clobbered by a VLoad) (#1198).
    // Which instruction defines each class, and whether that class is a phi
    // result — for the two-address coalescing below.
    NSMutableDictionary<NSNumber*, XTIRInsn*>* defOfClass = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber*>* phiClass = [NSMutableSet set];
    for (XTIRBlock* bb in fn.blocks)
        {
        for (XTIRInsn* p in bb.phiNodes)
            if (p.result && p.result.type.kind == XTIRTypeKindVec)
                [phiClass addObject:@(classOf(p.result.valueId))];
        for (XTIRInsn* in in bb.instructions)
            if (in.result && in.result.type.kind == XTIRTypeKindVec)
                defOfClass[@(classOf(in.result.valueId))] = in;
        }

    // Out of registers: again with xmm12-xmm15 held back as scratch, and
    // whenever the pool is empty the class that ends last given up (the port's
    // vecScanX): no phi class, whose edges copy registers. Still out: a third
    // time with the phi classes whose edges copy nothing among the candidates
    // (#307), so a function that fitted before is allocated as before.
    sVRemat = [NSMutableDictionary dictionary];
    sVSpill = [NSMutableSet set];
    sVSpillAlias = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber*, XTIROperand*>* rematOf = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber*>* spillable = [NSMutableSet set];
    NSSet<NSNumber*>* phiSpillable = [NSSet set];
    // The classes whose every value is a 64-byte vector, which alone may take
    // zmm16-31; none at all outside an AVX-512 function.
    NSMutableSet<NSNumber*>* zmmOnly = [NSMutableSet set];
    NSMutableSet<NSNumber*>* notZmm = [NSMutableSet set];
    for (NSNumber* v in vecVals)
        {
        XTIRValue* vv = fn.values[v];
        NSNumber* c = @(classOf(v.unsignedIntegerValue));
        if (vv && vv.type.kind == XTIRTypeKindVec && vv.type.byteWidth == 64)
            [zmmOnly addObject:c];
        else
            [notZmm addObject:c];
        }
    [zmmOnly minusSet:notZmm];
    // A reduction folds its source in place through the register's ymm and xmm
    // names (VReduce*), so a class it reads keeps a register those can name.
    for (XTIRBlock* bb in fn.blocks)
        for (XTIRInsn* in in bb.instructions)
            if ((in.opcode == XTIROpVReduceAdd || in.opcode == XTIROpVReduceMax || in.opcode == XTIROpVReduceMin)
                && in.operands.count && in.operands[0].kind == XTIROperandKindUse)
                [zmmOnly removeObject:@(classOf(in.operands[0].valueId))];
    BOOL has512 = zmmOnly.count > 0;
    NSMutableDictionary<NSNumber*, NSNumber*>* regOfClassFinal = nil;
    for (int attempt = 0; attempt < 3 && !regOfClassFinal; attempt++)
        {
        BOOL remat = attempt >= 1;
        if (remat)
            {
            sVRemat = [NSMutableDictionary dictionary];
            sVSpill = [NSMutableSet set];
            sVSpillAlias = [NSMutableDictionary dictionary];
            rematOf = [NSMutableDictionary dictionary];
            spillable = [NSMutableSet set];
            [self vecRematCandidates:fn vecVals:vecVals classOf:classOf phiClass:phiClass rematOf:rematOf
                           spillable:spillable];
            }
        if (attempt == 2)
            phiSpillable = [self vecPhiSpillCandidates:fn canon:canon];
        NSMutableArray<NSNumber*>* freePool = [NSMutableArray array];
        for (NSNumber* r in @[ @6, @7, @2, @3, @4, @5, @8, @9, @10, @11 ])
            [freePool addObject:r];
        if (!remat)
            for (NSNumber* r in @[ @12, @13, @14, @15 ])
                [freePool addObject:r];
        // zmm16-31 (AVX-512): only for a class whose every value is 64 bytes,
        // so a register past 15 is never named as xmm/ymm (which would need
        // EVEX's vector-length forms the assemblers do not have). Taken first;
        // a freed one goes back here.
        NSMutableArray<NSNumber*>* highPool = [NSMutableArray array];
        if (has512)
            for (int r = 31; r >= 16; r--)
                [highPool addObject:@(r)];
        void (^release)(NSNumber*) = ^(NSNumber* r) {
            [(r.intValue >= 16 ? highPool : freePool) addObject:r];
        };
        NSMutableArray<NSNumber*>* active = [NSMutableArray array];
        NSMutableDictionary<NSNumber*, NSNumber*>* regOfClass = [NSMutableDictionary dictionary];
        BOOL failed = NO;
        for (NSNumber* cls in classes)
            {
            NSInteger start = lo[cls].integerValue;
            NSMutableArray<NSNumber*>* stillActive = [NSMutableArray array];
            for (NSNumber* a in active)
                {
                if (hi[a].integerValue < start)
                    release(regOfClass[a]);
                else
                    [stillActive addObject:a];
                }
            [active setArray:stillActive];
            BOOL wideOnly = [zmmOnly containsObject:cls];
            if (freePool.count == 0 && !(wideOnly && highPool.count))
                {
                if (!remat)
                    {
                    failed = YES;
                    break;
                    }
                // The candidate that ends last (then starts last) among the live
                // and this one; a constant made again where read, else spilled.
                NSNumber* victim = nil;
                NSInteger far = -1, farLo = -1;
                if ([spillable containsObject:cls] || [phiSpillable containsObject:cls])
                    {
                    victim = cls;
                    far = hi[cls].integerValue;
                    farLo = lo[cls].integerValue;
                    }
                for (NSNumber* av in active)
                    {
                    if (![spillable containsObject:av] && ![phiSpillable containsObject:av])
                        continue;
                    NSInteger h = hi[av].integerValue, l = lo[av].integerValue;
                    if (h > far || (h == far && l > farLo))
                        {
                        far = h;
                        farLo = l;
                        victim = av;
                        }
                    }
                if (!victim)
                    {
                    failed = YES;
                    break;
                    }
                // A phi class's members share its slot: each is stored where
                // it is defined, and the edges, which move nothing between
                // members of one class, need no copy.
                if (rematOf[victim])
                    sVRemat[victim] = rematOf[victim];
                else
                    {
                    [sVSpill addObject:victim];
                    if ([phiSpillable containsObject:victim])
                        for (NSNumber* m in canon)
                            if ([canon[m] isEqual:victim])
                                {
                                [sVSpill addObject:m];
                                sVSpillAlias[m] = victim;
                                }
                    }
                if ([victim isEqual:cls])
                    continue;
                release(regOfClass[victim]);
                [regOfClass removeObjectForKey:victim];
                [active removeObject:victim];
                }
            // TWO-ADDRESS COALESCING. x86 vector ops are destructive — `paddd d, b`
            // writes d — so when the result gets a different register from a source
            // that DIES at this instruction, the emitter has to copy:
            //
            //     movdqu xmm14, [r8]        arm64, three-address, needs no copy:
            //     movdqa xmm13, xmm14   <--   ldr q30, [x11]
            //     paddd  xmm13, xmm15         add v29.4s, v30.4s, v31.4s
            //     movdqu [rsi], xmm13         str q29, [x10]
            //
            // Linear scan never reuses the source because it frees a register only
            // when `hi < start`, and here the source dies exactly AT the position
            // the result is born. For a two-address op that is precisely the case
            // where reuse is correct: the instruction reads the source and writes
            // the destination, which is what the machine instruction does anyway.
            //
            // Phi classes are excluded — a vector phi needs a register of its own,
            // and the incoming values are already coalesced onto it above.
            NSNumber* reg = nil;
            XTIRInsn* def = defOfClass[cls];
            if (def && ![phiClass containsObject:cls] && def.operands.count >= 1 &&
                def.opcode != XTIROpVLoad && def.operands[0].kind == XTIROperandKindUse)
                {
                NSNumber* acls = @(classOf(def.operands[0].valueId));
                if (![acls isEqual:cls] && ![phiClass containsObject:acls] &&
                    regOfClass[acls] && hi[acls] && hi[acls].integerValue == start &&
                    [active containsObject:acls] && (regOfClass[acls].intValue < 16 || wideOnly))
                    {
                    reg = regOfClass[acls];
                    [active removeObject:acls]; // its interval ends here
                    }
                }
            if (!reg && wideOnly && highPool.count)
                {
                reg = highPool.lastObject;
                [highPool removeLastObject];
                }
            if (!reg)
                {
                reg = freePool.lastObject;
                [freePool removeLastObject];
                }
            regOfClass[cls] = reg;
            [active addObject:cls];
            [active sortUsingComparator:^NSComparisonResult(NSNumber* a, NSNumber* b) {
              return [hi[a] compare:hi[b]];
            }];
            }
        if (!failed)
            regOfClassFinal = regOfClass;
        }
    if (!regOfClassFinal)
        {
        fprintf(stderr, "xcc-cg-x86_64: error: vector register pressure exceeded "
                        "the %d-register SSE pool in '%s'\n",
                14,
                fn.name.UTF8String);
        exit(1);
        }
    NSMutableDictionary<NSNumber*, NSNumber*>* regOfClass = regOfClassFinal;
    NSMutableDictionary<NSNumber*, NSString*>* out = [NSMutableDictionary dictionary];
    for (NSNumber* v in vecVals)
        {
        // A 32-byte vector (-mavx2) lives in the same register
        // under its 256-bit name; every emitter keys its VEX form off "ymm".
        XTIRValue* vv = fn.values[v];
        // A 64-byte vector (-mavx512) is the same register again as zmm.
        BOOL wide = vv && vv.type.kind == XTIRTypeKindVec && vv.type.byteWidth == 32;
        BOOL wide512 = vv && vv.type.kind == XTIRTypeKindVec && vv.type.byteWidth == 64;
        NSNumber* r = regOfClass[@(classOf(v.unsignedIntegerValue))];
        if (r)
            out[v] = [NSString stringWithFormat:@"%@%@", wide512 ? @"zmm" : wide ? @"ymm" : @"xmm", r];
        }
    return out;
    }

// Two float selects on one condition, apart: the later moved up beside the
// earlier, so the select pair tests the condition once (perlin.cpp's grad,
// whose u and v clang's passes leave apart, #705). Only where every operand
// of the later one is defined before the earlier one's place and within a
// few instructions; before slots and homes are assigned. As the port.
+ (BOOL)isFloatSelect:(XTIRInsn*)n
    {
    return n.opcode == XTIROpSelect && n.result && n.operands.count >= 3
           && (n.result.type.kind == XTIRTypeKindF32 || n.result.type.kind == XTIRTypeKindF64)
           && n.operands[0].kind == XTIROperandKindUse;
    }
+ (void)pairSelects:(XTIRFunction*)fn
    {
    for (XTIRBlock* b in fn.blocks)
        {
        NSMutableArray<XTIRInsn*>* ins = b.instructions;
        for (NSUInteger i = 0; i + 2 < ins.count; i++)
            {
            XTIRInsn* a = ins[i];
            if (![self isFloatSelect:a])
                continue;
            NSUInteger c = a.operands[0].valueId;
            XTIRInsn* nx = ins[i + 1];
            if (nx.opcode == XTIROpSelect && nx.operands.count >= 3 && nx.operands[0].kind == XTIROperandKindUse
                && nx.operands[0].valueId == c)
                continue;
            NSMutableSet<NSNumber*>* later = [NSMutableSet set];
            for (NSUInteger j = i + 1; j < ins.count && j <= i + 12; j++)
                {
                XTIRInsn* bj = ins[j];
                if ([self isFloatSelect:bj] && bj.operands[0].valueId == c)
                    {
                    BOOL ok = YES;
                    for (XTIROperand* o in bj.operands)
                        if (o.kind == XTIROperandKindUse
                            && (o.valueId == a.result.valueId || [later containsObject:@(o.valueId)]))
                            ok = NO;
                    if (ok)
                        {
                        [ins removeObjectAtIndex:j];
                        [ins insertObject:bj atIndex:i + 1];
                        }
                    break;
                    }
                if (bj.result)
                    [later addObject:@(bj.result.valueId)];
                }
            }
        }
    }

+ (void)emitFunction:(XTIRFunction*)fn module:(XTIRModule*)mod into:(NSMutableString*)out
    {
    // A function named after a register (`si`, `ax`, `r8`) is renamed as a
    // data symbol is: the assembler reads `call si` as an indirect call
    // through the register, and the program jumps into whatever it held.
    NSString* name = [self safeSym:fn.name];
    // Every function starts on 16 bytes, as clang's and GCC's do on x86-64:
    // unaligned, where each one began depended on the size of all the code
    // before it, so any change moved every later call target across fetch
    // blocks (method_call 6% either way, 2026-11-02).
    [out appendString:@"\t.p2align\t4, 0x90\n"];
    // `.type … @function` is ELF-only; PE/COFF (Win64) rejects it.
    if (sWin64)
        [out appendFormat:@"\t.globl\t%@\n%@:\n", name, name];
    else
        [out appendFormat:@"\t.globl\t%@\n\t.type\t%@, @function\n%@:\n", name, name, name];

    BOOL hasAsm = NO;
    for (XTIRBlock* ab in fn.blocks)
        for (XTIRInsn* ai in ab.instructions)
            if (ai.opcode == XTIROpAsm)
                {
                hasAsm = YES;
                break;
                }

    [self pairSelects:fn];

    // Address folding — computed BEFORE homing so folded addresses are excluded
    // from it (a folded addr is never materialised → a home register would be
    // wasted). An ElementAddr/FieldAddr whose result is used exactly once folds
    // into its consumer's memory operand: (a) an immediately-following Load (`mov
    // edx,[r12+rcx*4]`), or (b) a Store whose ADDRESS operand is this addr (`mov
    // [r12+rcx*4],edx`) — the store consumer need not be adjacent since the
    // base/index are recomputed at the store site.
    NSMutableDictionary<NSNumber*, XTIRInsn*>* fold = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber*>* fused = [NSMutableSet set];
    NSMutableDictionary<NSNumber*, XTIRInsn*>* skip = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber*, XTIRInsn*>* selCmp = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber*, XTIRInsn*>* selSink = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber*>* nonNeg = [NSMutableSet set];
    NSMutableDictionary<NSNumber*, NSNumber*>* nonNegMax = [NSMutableDictionary dictionary]; // its largest value
    NSDictionary<NSNumber*, NSNumber*>* fmaUc = nil;
    NSMutableDictionary<NSNumber*, XTIRInsn*>* zxIdx = [NSMutableDictionary dictionary];
    if (!hasAsm)
        {
        NSMutableDictionary<NSNumber*, NSNumber*>* uc = [NSMutableDictionary dictionary];
        fmaUc = uc;
        NSMutableDictionary<NSNumber*, XTIRInsn*>* useOf = [NSMutableDictionary dictionary];
        void (^rec)(XTIROperand*, XTIRInsn*) = ^(XTIROperand* o, XTIRInsn* host) {
          if (o.kind != XTIROperandKindUse)
              return;
          uc[@(o.valueId)] = @(uc[@(o.valueId)].integerValue + 1);
          useOf[@(o.valueId)] = host; // meaningful only when the count stays 1
        };
        for (XTIRBlock* b in fn.blocks)
            {
            // Phi operands live in a SEPARATE array from `instructions` — a value
            // consumed only by a loop-carried phi (a pointer-advance back-edge) is
            // still multiply-used and must NOT be folded away.
            for (XTIRInsn* p in b.phiNodes)
                for (XTIROperand* o in p.operands)
                    rec(o, p);
            for (XTIRInsn* in in b.instructions)
                for (XTIROperand* o in in.operands)
                    rec(o, in);
            if (b.terminator)
                for (XTIROperand* o in b.terminator.operands)
                    rec(o, b.terminator);
            }
        for (XTIRBlock* b in fn.blocks)
            {
            NSArray<XTIRInsn*>* ins = b.instructions;
            for (NSUInteger i = 0; i < ins.count; i++)
                {
                XTIRInsn* ea = ins[i];
                if ((ea.opcode != XTIROpElementAddr && ea.opcode != XTIROpFieldAddr) || !ea.result)
                    continue;
                if (uc[@(ea.result.valueId)].integerValue != 1)
                    continue;
                // pow2 stride only (x86 scale)
                if (ea.opcode == XTIROpElementAddr)
                    {
                    XTIRValue* base = ea.operands[0].kind == XTIROperandKindUse ? fn.values[@(ea.operands[0].valueId)] : nil;
                    NSUInteger st = (base && base.type.pointeeType) ? [self fieldWidth:base.type.pointeeType] : 1;
                    if (!(st == 1 || st == 2 || st == 4 || st == 8))
                        continue;
                    }
                XTIRInsn* cons = useOf[@(ea.result.valueId)];
                // (a) a Load in the same block — fold into its source memory
                // operand; the base and index are kept live to it by the
                // allocator's foldInfo hook, as for a store. It had to be the
                // NEXT instruction, which left the first of an unrolled copy's
                // two loads unfolded: a `lea` into a register, then the load
                // through it. A vector load folds the same way.
                if ([ins indexOfObjectIdenticalTo:cons] != NSNotFound && (cons.opcode == XTIROpLoad || cons.opcode == XTIROpVLoad) && cons.operands.count >= 1 && cons.operands[0].kind == XTIROperandKindUse && cons.operands[0].valueId == ea.result.valueId && !(cons.result && cons.result.type.kind == XTIRTypeKindAgg))
                    {
                    fold[@(ea.result.valueId)] = ea;
                    continue;
                    }
                // A vector store likewise; its value is never an aggregate.
                if (cons.opcode == XTIROpVStore && cons.operands.count >= 2 && cons.operands[0].kind == XTIROperandKindUse && cons.operands[0].valueId == ea.result.valueId)
                    {
                    fold[@(ea.result.valueId)] = ea;
                    continue;
                    }
                // (b) Store whose ADDRESS (ops[0], not the value ops[1]) is this addr —
                // fold into the destination memory operand. The consumer need not be
                // adjacent: the base/index are recomputed at the store site (kept live
                // by the foldInfo hook). Skip aggregate stores (byte-copy path).
                if (cons.opcode == XTIROpStore && cons.operands.count >= 2 && cons.operands[0].kind == XTIROperandKindUse && cons.operands[0].valueId == ea.result.valueId)
                    {
                    XTIRValue* vv = cons.operands[1].kind == XTIROperandKindUse
                                        ? fn.values[@(cons.operands[1].valueId)]
                                        : nil;
                    if (vv && vv.type.kind == XTIRTypeKindAgg)
                        continue;
                    fold[@(ea.result.valueId)] = ea;
                    continue;
                    }
                }
            }
        // (d) A 32-bit value zero-extended only to index one folded address
        // (clang's `zext i32 to i64` before a getelementptr) is not extended
        // at all: the folded address reads the source's home as 64 bits,
        // whose upper half the 32-bit write that made it has already cleared,
        // as a homed unsigned 32-bit index is read (foldedMemOp). The copy
        // into a second register was most of perlin.cpp's remaining time
        // against perlin.c. As the port.
        NSMutableDictionary<NSNumber*, XTIRInsn*>* zdef = [NSMutableDictionary dictionary];
        for (XTIRBlock* b in fn.blocks)
            for (XTIRInsn* in in b.instructions)
                if (in.opcode == XTIROpZExt && in.result)
                    zdef[@(in.result.valueId)] = in;
        for (NSNumber* k in fold)
            {
            XTIRInsn* ea = fold[k];
            if (ea.opcode != XTIROpElementAddr || ea.operands.count < 2)
                continue;
            XTIROperand* iop = ea.operands[1];
            if (iop.kind != XTIROperandKindUse || uc[@(iop.valueId)].integerValue != 1)
                continue;
            XTIRInsn* zx = zdef[@(iop.valueId)];
            if (!zx || zx.operands.count < 1 || zx.operands[0].kind != XTIROperandKindUse)
                continue;
            XTIRValue* sv = fn.values[@(zx.operands[0].valueId)];
            if (!sv || !sv.type || [self fieldWidth:sv.type] != 4 || [self isFloatKind:sv.type.kind] ||
                sv.type.kind == XTIRTypeKindVec || [self fieldWidth:zx.result.type] != 8)
                continue;
            zxIdx[@(iop.valueId)] = zx;
            }
        // (c) A scalar Load whose only use is a 256- or 512-bit VSplat later in
        // the block, with nothing that writes memory between them, is elided:
        // the splat reads memory itself (`vpbroadcastd zmm, dword ptr [..]`),
        // where it went through a general register, a `vpxor`, a `movd` and
        // the register broadcast. The matmul idiom splats `a[i,k]` for every
        // k. The Load's own address fold, if any, is honoured at the splat.
        for (XTIRBlock* b in fn.blocks)
            {
            NSArray<XTIRInsn*>* ins = b.instructions;
            for (NSUInteger i = 0; i < ins.count; i++)
                {
                XTIRInsn* ld = ins[i];
                if (ld.opcode != XTIROpLoad || !ld.result || ld.operands.count < 1 || ld.operands[0].kind != XTIROperandKindUse)
                    continue;
                if (uc[@(ld.result.valueId)].integerValue != 1)
                    continue;
                XTIRInsn* sp = useOf[@(ld.result.valueId)];
                if (!sp || sp.opcode != XTIROpVSplat || !sp.result || sp.result.type.kind != XTIRTypeKindVec || sp.result.type.byteWidth < 32)
                    continue;
                XTIRType* lane = ld.result.type;
                NSUInteger lw = lane ? lane.byteWidth : 0;
                if (!(lw == 4 || lw == 8) || lane.kind == XTIRTypeKindAgg)
                    continue;
                NSUInteger j = [ins indexOfObjectIdenticalTo:sp];
                if (j == NSNotFound || j <= i)
                    continue;
                BOOL clean = YES;
                for (NSUInteger k = i + 1; k < j && clean; k++)
                    if (ins[k].memoryResult && ins[k].opcode != XTIROpLoad && ins[k].opcode != XTIROpVLoad)
                        clean = NO;
                if (!clean)
                    continue;
                fold[@(ld.result.valueId)] = ld;
                }
            }
        // (d) A VLoad whose one reader is an integer V-binop at 32 or 64 bytes,
        // later in the block with nothing between that writes memory, is not
        // made: the binop reads the memory itself (`vpxord zmm, zmm, [mem]`),
        // one op and one register fewer (#42, array_sum), in a block with no
        // VStore. VEX and EVEX take an unaligned memory operand; 16-byte SSE would need it aligned, and float
        // binops may fuse into an FMA, so neither folds; nor does vpmulld, which
        // ran 1% slower from memory in matrix_mul. The load goes in
        // operand 1, or in operand 0 of a commutative op (emitVBin swaps them).
        // The port's computeVecLoadFolds.
        for (XTIRBlock* b in fn.blocks)
            {
            NSArray<XTIRInsn*>* ins = b.instructions;
            // A block that stores vectors keeps its loads: in a store-bound
            // loop (mem_copy, array_map, matrix_mul) the folded form ran 1-4%
            // slower on Zen 5, fewer instructions in more cycles.
            BOOL stores = NO;
            for (XTIRInsn* m in ins)
                if (m.opcode == XTIROpVStore)
                    stores = YES;
            if (stores)
                continue;
            for (NSUInteger i = 0; i < ins.count; i++)
                {
                XTIRInsn* n = ins[i];
                XTIROpcode op = n.opcode;
                if (!(op == XTIROpVAdd || op == XTIROpVSub || op == XTIROpVAnd || op == XTIROpVOr || op == XTIROpVXor ||
                      op == XTIROpVMax || op == XTIROpVMin) || !n.result || n.operands.count != 2)
                    continue;
                XTIRType* t = n.result.type;
                if (t.kind != XTIRTypeKindVec || !(t.byteWidth == 32 || t.byteWidth == 64) || !t.pointeeType ||
                    t.pointeeType.kind == XTIRTypeKindF32 || t.pointeeType.kind == XTIRTypeKindF64)
                    continue;

                for (NSUInteger kk = 0; kk < 2; kk++)
                    {
                    NSUInteger k = 1 - kk;
                    if (k == 0 && op == XTIROpVSub)
                        continue;
                    XTIROperand* o = n.operands[k];
                    if (o.kind != XTIROperandKindUse || uc[@(o.valueId)].integerValue != 1)
                        continue;
                    NSUInteger j = NSNotFound;
                    for (NSUInteger q = 0; q < i; q++)
                        if (ins[q].result && ins[q].result.valueId == o.valueId)
                            j = q;
                    if (j == NSNotFound)
                        continue;
                    XTIRInsn* d = ins[j];
                    XTIRType* dt = d.result.type;
                    if (d.opcode != XTIROpVLoad || dt.kind != t.kind || dt.byteWidth != t.byteWidth || !dt.pointeeType ||
                        dt.pointeeType.kind != t.pointeeType.kind)
                        continue;
                    BOOL clean = YES;
                    for (NSUInteger q = j + 1; q < i && clean; q++)
                        if (ins[q].memoryResult && ins[q].opcode != XTIROpLoad && ins[q].opcode != XTIROpVLoad)
                            clean = NO;
                    if (!clean)
                        continue;
                    fold[@(o.valueId)] = d;
                    break;
                    }
                }
            }
        // Compare-and-branch fusion: a block ending in `CondBranch %c` where %c is
        // an ICmp that is the block's LAST instruction (flags reach the branch
        // untouched) and is used ONLY by that branch.
        for (XTIRBlock* b in fn.blocks)
            {
            XTIRInsn* term = b.terminator;
            if (!term || term.opcode != XTIROpCondBranch)
                continue;
            XTIROperand* cond = nil;
            for (XTIROperand* o in term.operands)
                if (o.kind != XTIROperandKindBlock)
                    {
                    cond = o;
                    break;
                    }
            if (!cond || cond.kind != XTIROperandKindUse)
                continue;
            if (uc[@(cond.valueId)].integerValue != 1)
                continue;
            XTIRInsn* last = b.instructions.lastObject;
            if (last && last.opcode == XTIROpICmp && last.result && last.result.valueId == cond.valueId)
                [fused addObject:@(cond.valueId)];
            }
        // Compare-and-select fusion (see sSelSkip).
        for (XTIRBlock* b in fn.blocks)
            {
            NSMutableDictionary<NSNumber*, XTIRInsn*>* defs = [NSMutableDictionary dictionary];
            NSCountedSet<NSNumber*>* selUses = [NSCountedSet set];
            for (XTIRInsn* in in b.instructions)
                {
                if (in.result)
                    defs[@(in.result.valueId)] = in;
                if (in.opcode == XTIROpSelect && in.operands.count >= 3 && in.operands[0].kind == XTIROperandKindUse)
                    [selUses addObject:@(in.operands[0].valueId)];
                }
            for (XTIRInsn* in in b.instructions)
                {
                if (in.opcode != XTIROpSelect || !in.result || in.operands.count < 3)
                    continue;
                XTIROperand* c = in.operands[0];
                if (c.kind != XTIROperandKindUse ||
                    uc[@(c.valueId)].integerValue != (NSInteger)[selUses countForObject:@(c.valueId)])
                    continue;
                XTIRInsn* cmp = defs[@(c.valueId)];
                if (!cmp || cmp.opcode != XTIROpICmp || cmp.operands.count < 2)
                    continue;
                if ([fused containsObject:@(c.valueId)])
                    continue;
                // Immediate RHS only, and one that a cmp can encode.
                if (cmp.operands[1].kind != XTIROperandKindImmI)
                    continue;
                long long k = (long long)cmp.operands[1].intValue;
                if (k < INT32_MIN || k > INT32_MAX)
                    continue;
                // `(x & m) == 0` / `!= 0` with the And used only here: the
                // Select tests x against m itself (`test r11d, 4`), and the And
                // is not emitted. The stand-in And-with-predicate is what the
                // Select reads, and its operands (x) are what the allocator
                // keeps live to each Select.
                XTIRInsn* use = skip[@(c.valueId)];
                if (!use)
                    {
                    use = cmp;
                    XTIRInsn* d = cmp.operands[0].kind == XTIROperandKindUse ? defs[@(cmp.operands[0].valueId)] : nil;
                    if (k == 0 && (cmp.predicate == XTIRICmpEQ || cmp.predicate == XTIRICmpNE) && d &&
                        d.opcode == XTIROpAnd && d.result && d.operands.count == 2 &&
                        d.operands[0].kind == XTIROperandKindUse && d.operands[1].kind == XTIROperandKindImmI &&
                        uc[@(d.result.valueId)].integerValue == 1)
                        {
                        XTIRValue* xv = fn.values[@(d.operands[0].valueId)];
                        NSUInteger xw = xv ? [self widthOf:xv] : 0;
                        long long m = (long long)d.operands[1].intValue;
                        if (xv && ![self isFloatKind:xv.type.kind] && xv.type.kind != XTIRTypeKindVec &&
                            xw >= 1 && xw <= 8 && m > 0 && m <= INT32_MAX && (xw >= 4 || m < (1LL << (8 * xw))))
                            {
                            use = [[XTIRInsn alloc] initWithOpcode:XTIROpAnd
                                                            result:nil
                                                          operands:d.operands
                                                         predicate:cmp.predicate
                                                            dbgLoc:cmp.dbgLoc];
                            skip[@(d.result.valueId)] = d;
                            }
                        }
                    }
                skip[@(c.valueId)] = use;
                selCmp[@(in.result.valueId)] = use;
                }
            // Non-negative signed 32-bit values (see sNonNeg).
            for (XTIRInsn* in in b.instructions)
                {
                if ((in.opcode != XTIROpAnd && in.opcode != XTIROpAdd) || !in.result || in.operands.count != 2 ||
                    [self fieldWidth:in.result.type] != 4)
                    continue;
                long long most = -1;
                for (NSUInteger q = 0; q < 2; q++)
                    {
                    XTIROperand* mo = in.operands[q];
                    XTIROperand* other = in.operands[1 - q];
                    if (mo.kind != XTIROperandKindImmI || mo.intValue < 0 || mo.intValue > 2147483647)
                        continue;
                    if (in.opcode == XTIROpAnd)
                        most = (long long)mo.intValue;
                    else if (other.kind == XTIROperandKindUse && nonNegMax[@(other.valueId)])
                        {
                        long long m = nonNegMax[@(other.valueId)].longLongValue + (long long)mo.intValue;
                        if (m <= 2147483647)
                            most = m;
                        }
                    break;
                    }
                if (most >= 0)
                    {
                    [nonNeg addObject:@(in.result.valueId)];
                    nonNegMax[@(in.result.valueId)] = @(most);
                    }
                }
            // A float Select's true value computed after its branch (see
            // sSelSink). Not in a `:constantTime` function (#1040). As the port.
            for (XTIRInsn* in in b.instructions)
                {
                if (fn.constantTime)
                    break;
                if (in.opcode != XTIROpSelect || !in.result || in.operands.count < 3 ||
                    ![self isFloatKind:in.result.type.kind])
                    continue;
                XTIROperand* t = in.operands[1];
                if (t.kind != XTIROperandKindUse || uc[@(t.valueId)].integerValue != 1)
                    continue;
                XTIRInsn* d = defs[@(t.valueId)];
                XTIROpcode dop = d ? d.opcode : XTIROpSelect;
                if (!d || !d.result || d.operands.count != 2 ||
                    (dop != XTIROpFAdd && dop != XTIROpFSub && dop != XTIROpFMul && dop != XTIROpFDiv))
                    continue;
                if (d.result.type.kind != in.result.type.kind || skip[@(t.valueId)] || fold[@(t.valueId)])
                    continue;
                skip[@(t.valueId)] = d;
                selSink[@(in.result.valueId)] = d;
                }
            }
        }
    sFold = fold;
    sZxIdx = zxIdx;
    sFusedCmp = fused;
    sSelSkip = skip;
    sSelCmp = selCmp;
    sSelSink = selSink;
    sFmaUc = fmaUc;
    // A loop-carried addend fuses like any other under speed. It used to
    // stay separate (perlin's `sum = sum + n * amp` measured 94 -> 111 ms
    // fused, before the cvtsi2ss false dependency was fixed in 0.87.3), but
    // then an unrolled sum was one separate step and three fused ones,
    // neither chain (#838). Re-measured on Zen 5 with the whole chain fused:
    // perlin, the par set and matrix_mul_f32 all within noise at -mavx2 and
    // -mavx512 (2026-11-29). Do not bring the exception back without
    // measuring again. As the port.
    // The avx2 and avx512 copies have FMA (the dispatcher requires it), and
    // fuse what the IR marks `contract`: :goal(speed) code and C built with
    // -ffp-contract=fast (owner, 2026-10-26). It was held off while fused C
    // perlin ran 33% slower on Zen 5; that was the cvtsi2ss false dependency,
    // fixed in 0.87.3, and fused it is now 12% faster (73.8 ms against 83.5).
    // On by the owner, 2026-10-28. As the port.
    sFmaOk = fn.simdLevel != nil || sBuildFma;
    // A build that needs an FMA CPU is VEX throughout (FMA comes with AVX),
    // so every function may use the three-operand forms (#24). As the port.
    sVexOk = fn.simdLevel != nil || sBuildFma;
    sAvx512Ok = [fn.simdLevel isEqualToString:@"avx512"] || sBuildAvx512;
    // The vectors whose lanes are all one value: VMulHi's odd-lane shuffle of
    // one is the same register, so it is not made (2026-11-01). As the port.
    NSMutableSet<NSNumber*>* splats = [NSMutableSet set];
    NSMutableSet<NSNumber*>* fzero = [NSMutableSet set];
    for (XTIRBlock* sb in fn.blocks)
        for (XTIRInsn* sn in sb.instructions)
            {
            if (sn.opcode == XTIROpVSplat && sn.result)
                [splats addObject:@(sn.result.valueId)];
            if (sn.opcode == XTIROpConst && sn.result && [self isFloatVal:sn.result] && sn.operands.count >= 1
                && sn.operands[0].kind == XTIROperandKindImmF && sn.operands[0].floatRawBytes == 0)
                [fzero addObject:@(sn.result.valueId)];
            }
    sSplatVec = splats;
    sFZero = fzero;
    sNonNeg = nonNeg;
    // The given-up vector values are THIS function's: assignVectorRegsFor:
    // returns before it resets them when the function has no vector values
    // (and is not called at all with inline asm), so a function after one that
    // spilled took an unrelated value with the same id as a spilled vector and
    // moved xmm12 through a frame slot (lib-diff, vec_pressure's class-table
    // constructor). The port's allocator starts each function empty.
    sVRemat = nil;
    sVSpill = nil;
    sVSpillAlias = nil;
    sVec = hasAsm ? nil : [self assignVectorRegsFor:fn]; // SSE regs for Vec values

    // Register homing (GP callee-saved rbx/r12-r15). Folded addresses excluded.
    NSArray<NSString*>* usedSaves = @[];
    if (hasAsm)
        {
        sHome = nil;
        sHomeSaves = nil;
        }
    else
        {
        NSMutableSet<NSNumber*>* excluded = [NSMutableSet setWithArray:fold.allKeys];
        [excluded unionSet:fused]; // fused ICmp results are never materialised
        [excluded addObjectsFromArray:skip.allKeys]; // ...nor are Select-fused ones
        [excluded addObjectsFromArray:zxIdx.allKeys]; // ...nor a ZExt read only as a folded index
        // Through that ZExt, a folded address reads its source.
        NSMutableDictionary<NSNumber*, id>* foldInfo = [fold mutableCopy];
        [foldInfo addEntriesFromDictionary:zxIdx];
        // Floats used to stay in slots entirely, and float_math showed it:
        // sixteen instructions for four of arithmetic, every intermediate
        // stored and immediately reloaded. Every xmm is caller-saved under
        // SysV, so these are a CALLER tier and the allocator's crossesCall test
        // keeps anything live across a call out of them by itself.
        //
        // xmm0/xmm1 are emission scratch and xmm2-xmm15 are the vectoriser's
        // pool. Its registers are given out before this (assignVectorRegsFor:),
        // so in a function with vector values the floats take the ones it
        // left: a `perm[i] = i` loop that vectorised used to put every float
        // in main in a slot (15 slot accesses became 145). As the port.
        BOOL fnHasVector = NO;
        for (XTIRBlock* vb in fn.blocks)
            {
            for (XTIRInsn* vi in vb.instructions)
                if (vi.result && vi.result.type && vi.result.type.kind == XTIRTypeKindVec)
                    { fnHasVector = YES; break; }
            if (fnHasVector) break;
            for (XTIRInsn* vp in vb.phiNodes)
                if (vp.result && vp.result.type && vp.result.type.kind == XTIRTypeKindVec)
                    { fnHasVector = YES; break; }
            if (fnHasVector) break;
            }
        // xmm2-xmm7 too: in a function with no vector value nothing else uses
        // them, and a value crossing a call (whose arguments go in xmm0-xmm7)
        // is already kept out of this tier. Eight homes left C perlin's five
        // loop-carried floats in slots, written through movd/mov every octave.
        // Win64 makes xmm6/xmm7 callee-saved.
        NSArray<NSString*>* fpPool = sWin64 ? @[ @"xmm8", @"xmm9", @"xmm10", @"xmm11", @"xmm12", @"xmm13",
                          @"xmm14", @"xmm15", @"xmm2", @"xmm3", @"xmm4", @"xmm5" ]
            : @[ @"xmm8", @"xmm9", @"xmm10", @"xmm11", @"xmm12", @"xmm13",
                 @"xmm14", @"xmm15", @"xmm2", @"xmm3", @"xmm4", @"xmm5", @"xmm6", @"xmm7" ];
        if (fnHasVector)
            {
            // The vector values' registers, and the remat and spill scratch
            // xmm12-xmm15 once anything was given up.
            BOOL scratch = sVRemat.count > 0 || sVSpill.count > 0;
            NSMutableArray<NSString*>* left = [NSMutableArray array];
            for (NSString* x in fpPool)
                {
                NSInteger r = [[x substringFromIndex:3] integerValue];
                BOOL taken = scratch && r >= 12 && r <= 15;
                for (NSString* g in sVec.allValues)
                    if (g.length >= 4 && [[g substringFromIndex:3] integerValue] == r)
                        taken = YES;
                if (!taken)
                    [left addObject:x];
                }
            fpPool = left;
            }
        // GP caller tier. SysV leaves only five callee-saved registers, so a
        // function with more than five hot values put the rest in slots and the
        // hot loop became store/reload traffic — call_depth spent 25 of its 60
        // loop instructions moving temporaries in and out of the frame. These
        // six are caller-saved on their ABI and are NOT emission scratch (rax,
        // rcx and rdx are), so a value that crosses no call may live in one for
        // free. The allocator's crossesCall test is inclusive at both ends, so a
        // value that is an operand OR the result of a call is already barred —
        // which is what makes the argument registers safe despite the marshalling
        // sequence writing them in order.
        //
        // Under Win64 rdi and rsi are callee-saved, so only r8-r11 qualify.
        NSArray<NSString*>* gpCallerPool = sWin64
            ? @[ @"r8", @"r9", @"r10", @"r11" ]
            : @[ @"rdi", @"rsi", @"r8", @"r9", @"r10", @"r11" ];
        XTHomingResult* hr = [XTHomingAllocator assignHomesForFunction:fn
                                                              gpCallee:@[ @"rbx", @"r12", @"r13", @"r14", @"r15" ]
                                                              gpCaller:gpCallerPool
                                                              fpCallee:@[]
                                                              fpCaller:fpPool
                                                              excluded:excluded
                                                              foldInfo:foldInfo
                                                               selInfo:skip];
        // A parameter homed in one of these is safe even though four of them
        // are incoming-argument registers: the prologue SPILLS every parameter
        // to its slot first and only then seeds the homes from those slots, so
        // nothing reads an argument register after the seeding starts.
        sHome = hr.homeReg;
        usedSaves = hr.usedCalleeSaved;
        sHome = [self homeHighConstants:fn homes:sHome];
        }

    // One 8-byte slot per non-memory value, addressed [rbp-off]. In PRINT
    // order, not value-id order: ids are creation order, and after a pass has
    // moved an instruction the two differ — the self-hosted back end reads the
    // printed numbering and laid the same value out at a different offset
    // (bug 090, 30 functions in int_arith.xc at -O3, every one a slot swap).
    NSMutableDictionary<NSNumber*, NSNumber*>* slot = [NSMutableDictionary dictionary];
    NSUInteger cur = 0;
    // The stack canary: a frame with an aggregate or a taken address (what a
    // write can run along) keeps [rbp-8] for a guard word, between every slot
    // and the saved rbp and return address such a write reaches next. Stored
    // on entry, compared on every return.
    sCanary = [self needsCanary:fn];
    sCanaryFn = [self safeSym:fn.name];
    if (sCanary)
        cur = 16;
    // A large local array (pinned, 256 bytes or more, reached only through
    // AddrOf) starts on a 64-byte boundary: its slot has 64 bytes of slack and
    // its address is rounded up into it (AddrOf below). rbp is only 16-aligned,
    // and where the stack lands moves from run to run, so a vector loop's
    // 64-byte loads straddled two cache lines in three runs of four:
    // array_sum ran 213 ms or 380, with 1.8 G loads split (2026-10-28, perf's
    // ls_misal_loads.ma64 on Zen 5). Not under -g, whose variable locations name
    // the slot itself. As the port's alignedArrays.
    {
    NSMutableSet<NSNumber*>* aligned = [NSMutableSet set];
    for (XTIRPinnedLocal* pl in fn.frameInfo.pinnedLocals)
        {
        XTIRValue* pv = fn.values[@(pl.valueId)];
        if (!pv || pl.sourceName || !pv.type || pv.type.kind != XTIRTypeKindAgg)
            continue;
        if ([self aggSize:pv.type.layout] < 256)
            continue;
        [aligned addObject:@(pl.valueId)];
        }
    if (aligned.count)
        for (XTIRBlock* bb in fn.blocks)
            {
            NSMutableArray<XTIRInsn*>* all = [NSMutableArray arrayWithArray:bb.phiNodes];
            [all addObjectsFromArray:bb.instructions];
            if (bb.terminator)
                [all addObject:bb.terminator];
            for (XTIRInsn* x in all)
                {
                if (x.opcode == XTIROpAddrOf)
                    continue;
                for (XTIROperand* o in x.operands)
                    if (o.kind == XTIROperandKindUse)
                        [aligned removeObject:@(o.valueId)];
                }
            }
    sAligned = aligned;
    }
    // The aggregates first (#35): the slots nearest the canary, so a write that
    // runs off the end of a local array meets the guard before any other value,
    // as GCC lays its arrays out. A frame with an aggregate always has the
    // canary; one without lays out as before. As the port.
    NSArray<XTIRValue*>* printOrder = [fn valuesInPrintOrder];
    for (NSUInteger pass = 0; pass < 2; pass++)
    for (XTIRValue* v in printOrder)
        {
        if ([self isMem:v] || ((v.type && v.type.kind == XTIRTypeKindAgg) != (pass == 0)))
            continue;
        NSUInteger sz = [self slotSizeOf:v]; // aggregates (pinned locals) get full size
        if ([sAligned containsObject:@(v.valueId)])
            sz += 64;
        cur += sz;
        // A slot of 16 bytes or more is 16-aligned (rbp is, after `push rbp`;
        // the slot starts at rbp-cur), so a 16-byte access to a local array
        // never straddles a cache line. One 8 bytes off cost a vectorised copy
        // over it most of its speed. Mirrors the arm64 frame.
        if (sz >= 16)
            cur = (cur + 15) & ~(NSUInteger)15;
        slot[@(v.valueId)] = @(cur);
        }
    NSMutableDictionary<NSString*, NSNumber*>* saves = [NSMutableDictionary dictionary];
    // An asm block's `: clobbers(...)` (#834): the callee-saved registers it
    // names join the save area in pool order (rbx, r12..r15, then Windows' rdi
    // and rsi), and its xmm6..xmm15 the xmm saves below, so the prologue saves
    // them and every epilogue restores them.
    int64_t clob = XTX86AsmClobberMask(fn);
    if (clob != 0)
        {
        if (clob & (((int64_t)1 << 18) - 1))
            {
            fprintf(stderr, "xcc-cg-x86_64: error: unsupported: inline asm clobbers(...) names an arm64 register in '%s'\n", fn.name.UTF8String);
            exit(1);
            }
        if (!sWin64 && (clob >> 23) != 0)
            {
            fprintf(stderr, "xcc-cg-x86_64: error: unsupported: inline asm clobbers(...) names rdi, rsi or xmm6-xmm15, "
                            "which System V does not preserve, in '%s'\n", fn.name.UTF8String);
            exit(1);
            }
        NSArray<NSString*>* names = @[ @"rbx", @"r12", @"r13", @"r14", @"r15", @"rdi", @"rsi" ];
        NSMutableArray<NSString*>* sorted = [NSMutableArray array];
        for (NSUInteger i = 0; i < names.count; i++)
            if ([usedSaves containsObject:names[i]] || ((clob >> (18 + i)) & 1))
                [sorted addObject:names[i]];
        usedSaves = sorted;
        }
    // callee-save area
    for (NSString* r in usedSaves)
        {
        cur += 8;
        saves[r] = @(cur);
        }
    sHomeSaves = saves;
    // Win64 makes xmm6-xmm15 callee-saved (their low 128 bits), and every float
    // home and vector register here may be one of them: a Windows caller of
    // this function (a CRT callback, a window procedure, MSVC code) kept its
    // own values there. Each one used is saved below the integer saves and
    // restored with them. Nothing else in a function body names xmm6 and up.
    NSMutableArray<NSString*>* xsaves = [NSMutableArray array];
    NSMutableDictionary<NSString*, NSNumber*>* xoff = [NSMutableDictionary dictionary];
    if (sWin64)
        {
        NSMutableArray<NSString*>* regs = [NSMutableArray array];
        if (sHome) [regs addObjectsFromArray:sHome.allValues];
        if (sVec) [regs addObjectsFromArray:sVec.allValues];
        for (NSUInteger r = 6; r <= 15; r++)
            {
            NSString* want = [NSString stringWithFormat:@"%lu", (unsigned long)r];
            // The remat and spill scratch, named only while an instruction is
            // emitted: in use whenever anything was given up.
            BOOL used = (r >= 12 && (sVRemat.count > 0 || sVSpill.count > 0)) || ((clob >> (19 + r)) & 1);
            for (NSString* g in regs)
                if (g.length >= 4 && ([g hasPrefix:@"xmm"] || [g hasPrefix:@"ymm"] || [g hasPrefix:@"zmm"])
                    && [[g substringFromIndex:3] isEqualToString:want])
                    {
                    used = YES;
                    break;
                    }
            if (!used)
                continue;
            NSString* x = [NSString stringWithFormat:@"xmm%lu", (unsigned long)r];
            cur += 16;
            [xsaves addObject:x];
            xoff[x] = @(cur);
            }
        }
    sXmmSaves = xsaves;
    sXmmSaveOff = xoff;
    // Hidden sret (Win64 >8-byte, System V >16-byte MEMORY-class return):
    // reserve one slot for the caller's destination pointer.
    sWin64SretOff = 0;
    BOOL hasSret = [self isBigAgg:fn.returnType] || [self isSysVMemRet:fn.returnType];
    if (hasSret)
        {
        cur += 8;
        sWin64SretOff = (NSInteger)cur;
        }
    NSUInteger frame = (cur + 15) & ~(NSUInteger)15; // keep rsp 16-aligned

    // -g: the prologue belongs to the function's first line, not to whatever
    // line the previous function ended on.
    {
        NSArray<NSString*>* dbgFiles = [XTIRDbgLoc files];
        for (NSUInteger fi = 0; fi < dbgFiles.count; fi++)
            [out appendFormat:@"\t.file\t%lu \"%@\"\n", (unsigned long)fi + 1, dbgFiles[fi]];
        XTIRDbgLoc* firstLoc = fn.dbgLoc;
        for (XTIRBlock* b in (firstLoc ? @[] : fn.blocks))
            {
            for (XTIRInsn* i in b.instructions)
                if (i.dbgLoc)
                    {
                    firstLoc = i.dbgLoc;
                    break;
                    }
            if (firstLoc)
                break;
            }
        if (firstLoc)
            [out appendFormat:@"\t.loc\t%u %u %u\n", firstLoc.fileId + 1, firstLoc.line, firstLoc.column];
        // -g: each variable's slot (rbp - offset, rbp being DWARF register 6),
        // for the debug information.
        for (XTIRPinnedLocal* pl in fn.frameInfo.pinnedLocals)
            if (pl.sourceName && slot[@(pl.valueId)])
                [out appendFormat:@"\t%@\t\"%@\" 6 -%@ \"%@\"\n", pl.isParameter ? @".xc_param" : @".xc_var", pl.sourceName, slot[@(pl.valueId)],
                                  [XTIRPrinter stringFromType:pl.type module:mod]];
    }
    [out appendString:@"\tpush\trbp\n\tmov\trbp, rsp\n"];
    // Windows commits a thread's stack one guard page at a time, so a frame
    // over a page must touch each page in order: one `sub rsp, N` lands past
    // the guard page and faults (bug 599: 0xC0000005 on real Windows; Wine
    // commits the whole stack, so it never showed there). Unrolled, so it
    // needs no labels; r11 is volatile and holds no argument here.
    NSUInteger rest = frame;
    if (sWin64)
        while (rest > 4096)
            {
            [out appendString:@"\tsub\trsp, 4096\n\tmov\tr11, [rsp]\n"];
            rest -= 4096;
            }
    if (rest)
        [out appendFormat:@"\tsub\trsp, %lu\n", (unsigned long)rest];
    // r11 is volatile and carries no argument on either ABI.
    if (sCanary)
        [out appendString:@"\tmov\tr11, qword ptr [rip + __xt_stack_guard]\n\tmov\tqword ptr [rbp-8], r11\n"];
    for (NSString* r in usedSaves) // persist clobbered callee-saved homes
        [out appendFormat:@"\tmov\t[rbp-%@], %@\n", saves[r], r];
    for (NSString* x in sXmmSaves) // and Win64's callee-saved xmm6-xmm15
        [out appendFormat:@"\tmovups\t[rbp-%@], %@\n", sXmmSaveOff[x], x];
    if (hasSret) // rcx/rdi = caller's result buffer
        [out appendFormat:@"\tmov\t[rbp-%ld], %@\n", (long)sWin64SretOff,
                          sWin64 ? @"rcx" : @"rdi"];

    if (sWin64)
        {
        // Win64 param spill. A single POSITIONAL counter shared by int and float:
        // arg at position p (p<4) is in [rcx,rdx,r8,r9][p] (int/ptr/agg-chunk) or
        // xmm{p} (float). Args past position 4 are on the stack, above the caller's
        // 32-byte shadow store: first stack arg at [rbp+48] ([rbp+8]=ret, +16..48
        // shadow), then +8 each. Aggregates use the same private N-chunk packing as
        // SysV but consume positional slots (caller/callee agree — same backend).
        NSArray<NSString*>* ireg4 = [self argRegs64]; // rcx,rdx,r8,r9
        NSUInteger pos = hasSret ? 1 : 0, sstack = 0; // rcx = sret when present
        for (NSUInteger i = 0; i < fn.paramTypes.count; i++)
            {
            XTIRValue* pv = fn.values[@(i)];
            if (!pv || [self isMem:pv])
                continue;
            NSNumber* s = slot[@(i)];
            if (pv.type.kind == XTIRTypeKindAgg && [self isBigAgg:pv.type])
                {
                // Win64: a >8-byte struct arrives BY REFERENCE — one positional slot
                // holds a pointer to the caller's copy. Deref it into the local slot
                // (rax = ptr, r10 = word scratch; neither is a param reg).
                [out appendString:pos < 4
                                      ? [NSString stringWithFormat:@"\tmov\trax, %@\n", ireg4[pos]]
                                      : [NSString stringWithFormat:@"\tmov\trax, [rbp+%lu]\n", (unsigned long)(48 + 8 * sstack)]];
                if (pos >= 4)
                    sstack++;
                if (s)
                    {
                    NSUInteger q = ([self aggSize:pv.type.layout] + 7) / 8;
                    for (NSUInteger k = 0; k < q; k++)
                        {
                        [out appendFormat:@"\tmov\tr10, [rax%+ld]\n", (long)(8 * k)];
                        [out appendFormat:@"\tmov\t[rbp-%ld], r10\n", (long)(s.integerValue - 8 * (long)k)];
                        }
                    }
                pos++;
                }
            else if (pv.type.kind == XTIRTypeKindAgg)
                {
                // ≤8-byte struct: by value in one register / stack slot.
                if (pos < 4)
                    {
                    if (s)
                        [out appendFormat:@"\tmov\t[rbp-%@], %@\n", s, ireg4[pos]];
                    }
                else if (s)
                    {
                    [out appendFormat:@"\tmov\trax, [rbp+%lu]\n", (unsigned long)(48 + 8 * sstack)];
                    [out appendFormat:@"\tmov\t[rbp-%@], rax\n", s];
                    }
                if (pos >= 4)
                    sstack++;
                pos++;
                }
            else if ([self isFloatVal:pv])
                {
                if (pos < 4)
                    {
                    if (s)
                        [out appendFormat:@"\tmov%@\t[rbp-%@], xmm%lu\n",
                                          pv.type.kind == XTIRTypeKindF64 ? @"sd" : @"ss", s, (unsigned long)pos];
                    }
                else if (s)
                    {
                    [out appendFormat:@"\tmov\trax, [rbp+%lu]\n", (unsigned long)(48 + 8 * sstack)];
                    [out appendFormat:@"\tmov\t[rbp-%@], rax\n", s];
                    }
                if (pos >= 4)
                    sstack++;
                pos++;
                }
            // int/pointer
            else
                {
                if (pos < 4)
                    {
                    if (s)
                        [out appendFormat:@"\tmov\t[rbp-%@], %@\n", s, ireg4[pos]];
                    }
                else if (s)
                    {
                    [out appendFormat:@"\tmov\trax, [rbp+%lu]\n", (unsigned long)(48 + 8 * sstack)];
                    [out appendFormat:@"\tmov\t[rbp-%@], rax\n", s];
                    }
                if (pos >= 4)
                    sstack++;
                pos++;
                }
            }
        }
    else
        {
        // Spill incoming System V args to their slots: integer/pointer from rdi,rsi,
        // rdx,rcx,r8,r9; float/double from xmm0-7 (independent counters). A hidden
        // sret consumes rdi, shifting the GP args right by one.
        NSArray<NSString*>* iregs = @[ @"rdi", @"rsi", @"rdx", @"rcx", @"r8", @"r9" ];
        NSUInteger ireg = hasSret ? 1 : 0, freg = 0, sidx = 0;
        for (NSUInteger i = 0; i < fn.paramTypes.count; i++)
            {
            XTIRValue* pv = fn.values[@(i)];
            if (!pv || [self isMem:pv])
                continue;
            NSNumber* s = slot[@(i)];
            // struct by value → spill N int regs
            if (pv.type.kind == XTIRTypeKindAgg)
                {
                // Mirror of the caller: N = ceil(size/8) consecutive GP arg regs, one
                // 8-byte chunk each, back into the padded slot.
                NSUInteger nregs = ([self aggSize:pv.type.layout] + 7) / 8;
                if (ireg + nregs <= iregs.count)
                    {
                    for (NSUInteger k = 0; k < nregs; k++)
                        {
                        if (s)
                            [out appendFormat:@"\tmov\t[rbp-%ld], %@\n",
                                              (long)(s.integerValue - 8 * (long)k), iregs[ireg]];
                        ireg++;
                        }
                    }
                else
                    {
                    // Past the registers the caller put it whole on the stack,
                    // its words in order from the next stack slot (#301).
                    for (NSUInteger k = 0; k < nregs; k++)
                        {
                        if (s)
                            {
                            [out appendFormat:@"\tmov\trax, [rbp+%lu]\n", (unsigned long)(16 + 8 * sidx)];
                            [out appendFormat:@"\tmov\t[rbp-%ld], rax\n", (long)(s.integerValue - 8 * (long)k)];
                            }
                        sidx++;
                        }
                    }
                }
            else if ([self isFloatVal:pv] && freg < 8)
                {
                if (s)
                    [out appendFormat:@"\tmov%@\t[rbp-%@], xmm%lu\n",
                                      pv.type.kind == XTIRTypeKindF64 ? @"sd" : @"ss", s, (unsigned long)freg];
                freg++;
                }
            else if ([self isFloatVal:pv])
                {
                // Past xmm7 the caller passed it on the stack, in the next slot
                // in parameter order, as an integer past r9 (#313).
                if (s)
                    {
                    [out appendFormat:@"\tmov\trax, [rbp+%lu]\n", (unsigned long)(16 + 8 * sidx)];
                    [out appendFormat:@"\tmov\t[rbp-%@], rax\n", s];
                    }
                sidx++;
                }
            else
                {
                // integer/pointer in a GP reg
                if (ireg < iregs.count)
                    {
                    if (s)
                        [out appendFormat:@"\tmov\t[rbp-%@], %@\n", s, iregs[ireg]];
                    ireg++;
                    }
                // overflow: caller passed it on the stack
                else
                    {
                    // Stack args sit above the return address: [rbp+16] is the first,
                    // then +8 each, in left-to-right param order (matches the caller's
                    // sidx). Slots are ≥8 bytes, so a full 8-byte copy never clobbers.
                    if (s)
                        {
                        [out appendFormat:@"\tmov\trax, [rbp+%lu]\n", (unsigned long)(16 + 8 * sidx)];
                        [out appendFormat:@"\tmov\t[rbp-%@], rax\n", s];
                        }
                    sidx++;
                    }
                }
            }
        }
    // Seed homed params from their just-spilled slots (the spill above always
    // wrote the slot; single-write readers use the home from here on).
    for (NSUInteger i = 0; i < fn.paramTypes.count; i++)
        {
        NSString* home = sHome[@(i)];
        NSNumber* s = slot[@(i)];
        if (!home || !s)
            continue;
        // A float parameter homed in an xmm needs the FP load. `mov xmm9,
        // [rbp-16]` is not an instruction — and the in-house assembler ACCEPTED
        // it rather than refusing, so logical_not_float simply read rubbish for
        // its parameters instead of failing to build.
        XTIRValue* pv = fn.values[@(i)];
        if ([self isXmmHome:home])
            [out appendFormat:@"\tmov%@\t%@, [rbp-%@]\n",
                              (pv && pv.type.kind == XTIRTypeKindF64) ? @"sd" : @"ss",
                              home, s];
        else
            [out appendFormat:@"\tmov\t%@, [rbp-%@]\n", home, s];
        }

    // Align loop heads. x86 fetches in 16-byte windows, so a hot loop whose
    // head straddles one costs throughput on every iteration — and, worse,
    // whether it straddles is decided by however much code happens to sit in
    // front of it. Regenerating the RUNTIME (which branch_mix does not even
    // call in its loop) moved that benchmark 57ms -> 79ms, a 37% swing from
    // pure layout. clang aligns these as a matter of course; we emitted no
    // alignment directive anywhere.
    //
    // A loop head is a block some LATER block branches back to.
    NSMutableSet<NSValue*>* loopHeads = [NSMutableSet set];
    for (NSUInteger bi = 0; bi < fn.blocks.count; bi++)
        {
        XTIRInsn* t = fn.blocks[bi].terminator;
        if (!t)
            continue;
        for (XTIROperand* o in t.operands)
            {
            if (o.kind != XTIROperandKindBlock || !o.blockRef)
                continue;
            NSUInteger hb = [fn.blocks indexOfObjectIdenticalTo:o.blockRef];
            if (hb != NSNotFound && hb <= bi)
                [loopHeads addObject:[NSValue valueWithNonretainedObject:o.blockRef]];
            }
        }

    // -g: `.file` for the source files, then a `.loc` before the first
    // instruction of each new source line, for the assembler's line table.
    __block XTIRDbgLoc* lastLoc = nil;
    void (^loc)(XTIRInsn*) = ^(XTIRInsn* insn) {
      XTIRDbgLoc* d = insn.dbgLoc;
      if (!d || (lastLoc && d.line == lastLoc.line && d.fileId == lastLoc.fileId))
          return;
      [out appendFormat:@"\t.loc\t%u %u %u\n", d.fileId + 1, d.line, d.column];
      lastLoc = d;
    };
    sEdgeStubs = [NSMutableString string];
    for (XTIRBlock* bb in fn.blocks)
        {
        if ([loopHeads containsObject:[NSValue valueWithNonretainedObject:bb]])
            // THIRTY-TWO, and only because the ELF writer now puts .text on a
            // 64-byte boundary. The assembler pads relative to the START of the
            // section, so a section-relative 32-byte boundary is an absolute one
            // only when the section itself is at least that aligned; at the old
            // align-16 base every head landed at 16 mod 32, in the middle of a
            // fetch window, which is worse than the arbitrary phase align-4 gives.
            // Both halves together, measured on the x86-64 host over all nineteen
            // benchmarks: mem_copy -27%, sort_small -18%, branch_mix +12%, the
            // rest within 2%; 1.9% faster on the geometric mean. The point is as
            // much that the phase is now DETERMINISTIC — it no longer re-rolls
            // when unrelated code ahead of a hot function changes size, which had
            // produced 37% swings between byte-identical loops. private:docs/bugs/232.
            // SIXTY-FOUR since the 0.85 re-issue: at 32 a head's phase within
            // a 64-byte line still re-rolled with the code ahead of it, and on
            // a Zen 5 host the re-issue's own changes moved sort_small 0.93 ->
            // 1.43 s, mem_copy 0.34 -> 0.46 and sieve 1.01 -> 1.11 with
            // byte-identical loops; at 64 they are back (best of seven, every
            // benchmark within 5%, none slower beyond that). The ELF writer's
            // 64-byte .text makes it absolute.
            [out appendString:@"\t.p2align\t6, 0x90\n"];
        [out appendFormat:@"%@:\n", [self blockLabel:bb fn:fn]];
        NSArray<XTIRInsn*>* bins = bb.instructions;
        for (NSUInteger k = 0; k < bins.count; k++)
            {
            XTIRInsn* in = bins[k];
            loc(in);
            if (k + 1 < bins.count && [self selPair:in with:bins[k + 1] fn:fn])
                {
                [self emitSelectPair:in with:bins[k + 1] fn:fn slot:slot out:out];
                k++;
                continue;
                }
            if (k + 1 < bins.count && [self fmaPair:in with:bins[k + 1] slot:slot])
                {
                [self emitFmaPair:in with:bins[k + 1] fn:fn slot:slot out:out];
                k++;
                continue;
                }
            if (k + 1 < bins.count && [self vfmaPair:in with:bins[k + 1]])
                {
                [self emitVfmaPair:in with:bins[k + 1] out:out];
                k++;
                continue;
                }
            [self emitInsnSpilling:in fn:fn module:mod slot:slot out:out];
            }
        if (bb.terminator)
            loc(bb.terminator);
        if (bb.terminator)
            [self emitTerminator:bb.terminator fn:fn block:bb slot:slot frame:frame out:out];
        else
            {
            [self emitCanaryCheck:out];
            [self emitHomeRestore:out];
            [self emitFrameScrub:frame fn:fn out:out];
            if (frame)
                [out appendFormat:@"\tadd\trsp, %lu\n", (unsigned long)frame];
            [out appendString:@"\tpop\trbp\n\tret\n"];
            }
        }
    [out appendString:sEdgeStubs];
    sEdgeStubs = nil;
    }

// Restore callee-saved home registers before returning (rbp still valid).
// The canary first: r11 and the flags are all it touches, so the return value
// in rax/rdx/xmm0 is left alone.
+ (void)emitCanaryCheck:(NSMutableString*)out
    {
    if (!sCanary)
        return;
    sCanaryN++;
    [out appendFormat:@"\tmov\tr11, qword ptr [rbp-8]\n\tcmp\tr11, qword ptr [rip + __xt_stack_guard]\n"
                      @"\tje\t.L%@_canary_%lu\n\tcall\t__xt_stack_fail\n.L%@_canary_%lu:\n",
                      sCanaryFn, (unsigned long)sCanaryN, sCanaryFn, (unsigned long)sCanaryN];
    }

// Whether fn's frame has anything a write can run along: a pinned local, an
// aggregate, or a value whose address is taken.
+ (BOOL)needsCanary:(XTIRFunction*)fn
    {
    if (fn.frameInfo.pinnedLocals.count > 0)
        return YES;
    for (XTIRBlock* bb in fn.blocks)
        for (XTIRInsn* n in bb.instructions)
            {
            if (n.result && n.result.type.kind == XTIRTypeKindAgg)
                return YES;
            if (n.opcode == XTIROpAddrOf && n.operands.count > 0 && n.operands[0].kind == XTIROperandKindUse)
                return YES;
            }
    return NO;
    }

// Zero the whole frame, [rsp, rsp + frame), before the epilogue lets it go
// (#1605): a function holding a secret, or a `:constantTime` one, leaves
// nothing it spilled or stored behind. After the home registers are back, so
// their save slots go too. Up to 1 KB as straight-line stores (no branch in a
// `:constantTime` function); past that a loop whose trip count is the frame's
// size. r10 and r11 are scratch in both conventions and carry no result. As
// the port.
+ (void)emitFrameScrub:(NSUInteger)frame fn:(XTIRFunction*)fn out:(NSMutableString*)out
    {
    if (frame == 0 || !(fn.constantTime || fn.scrubFrame))
        return;
    if (frame <= 1024)
        {
        for (NSUInteger o = 0; o < frame; o += 8)
            [out appendFormat:@"\tmov\tqword ptr [rsp+%lu], 0\n", (unsigned long)o];
        return;
        }
    sScrubN++;
    NSString* nm = [self safeSym:fn.name];
    [out appendFormat:@"\tmov\tr11, rsp\n\tlea\tr10, [rsp+%lu]\n.L%@_scrub_%lu:\n\tmov\tqword ptr [r11], 0\n"
                      @"\tadd\tr11, 8\n\tcmp\tr11, r10\n\tjb\t.L%@_scrub_%lu\n",
                      (unsigned long)frame, nm, (unsigned long)sScrubN, nm, (unsigned long)sScrubN];
    }

+ (void)emitHomeRestore:(NSMutableString*)out
    {
    // In a STABLE order. Enumerating the dictionary walks it in Foundation's
    // hash order, so the restore sequence a function emitted depended on how
    // NSString keys happened to hash — not on the program being compiled, and
    // not matching the prologue's save order either (that walks an array).
    // Found by the self-hosted port; same class as the m68k parameter-seed leak
    // (#943) and the hash-ordered IR emission in XTIROptPointerIV.
    NSArray<NSString*>* order =
        [sHomeSaves.allKeys sortedArrayUsingSelector:@selector(compare:)];
    for (NSString* r in order)
        [out appendFormat:@"\tmov\t%@, [rbp-%@]\n", r, sHomeSaves[r]];
    for (NSString* x in sXmmSaves)
        [out appendFormat:@"\tmovups\t%@, [rbp-%@]\n", x, sXmmSaveOff[x]];
    }

// Integer arg registers (64-bit / 32-bit views), in order. Win64 uses only the
// first four (rcx/rdx/r8/r9); System V uses six (rdi/rsi/rdx/rcx/r8/r9).
+ (NSArray<NSString*>*)argRegs64
    {
    return sWin64 ? @[ @"rcx", @"rdx", @"r8", @"r9" ]
                  : @[ @"rdi", @"rsi", @"rdx", @"rcx", @"r8", @"r9" ];
    }
+ (NSArray<NSString*>*)argRegs32
    {
    return sWin64 ? @[ @"ecx", @"edx", @"r8d", @"r9d" ]
                  : @[ @"edi", @"esi", @"edx", @"ecx", @"r8d", @"r9d" ];
    }
// First-argument register (runtime-helper call sites: dealloc/weak/etc.).
+ (NSString*)arg0Reg64
    {
    return sWin64 ? @"rcx" : @"rdi";
    }
+ (NSString*)arg1Reg64
    {
    return sWin64 ? @"rdx" : @"rsi";
    }

// A fixed-target runtime/libc call (memcpy, memset, _xtc_*). On Win64 the caller
// must reserve the 32-byte shadow store around it; on System V a bare call.
// Argument registers must already be loaded (this only frames the call itself).
+ (void)emitRTCall:(NSString*)target into:(NSMutableString*)out
    {
    if (sWin64)
        [out appendFormat:@"\tsub\trsp, 32\n\tcall\t%@\n\tadd\trsp, 32\n", target];
    else
        [out appendFormat:@"\tcall\t%@\n", target];
    }

// Unsigned magic-number division (Hacker's Delight §10-9), W ∈ {8,16,32}.
// x/d == (a==0) ? mulhu(x,M) >>u s : (t + ((x-t)>>u 1)) >>u (s-1), t=mulhu(x,M).
// The unsigned and signed magic numbers at W = 64 (#309), as the port's
// magicU64/magicS64: 64-bit arithmetic with q1's overflow flagged, where
// the reference would need 128 bits.
static void xtMagicU64(uint64_t d, uint64_t* Mout, int* aout, int* sout)
    {
    uint64_t twoWm1 = 0x8000000000000000ull, maxu = ~0ull;
    int a = 0, p = 63;
    uint64_t nc = maxu - ((maxu % d) + 1) % d;
    uint64_t q1 = twoWm1 / nc, r1 = twoWm1 - q1 * nc;
    BOOL q1over = NO;
    uint64_t q2 = (twoWm1 - 1) / d, r2 = (twoWm1 - 1) - q2 * d;
    uint64_t delta;
    BOOL again = YES;
    while (again)
        {
        p++;
        if (q1 >= twoWm1)
            q1over = YES;
        if (r1 >= nc - r1) { q1 = q1 + q1 + 1; r1 = r1 - (nc - r1); }
        else               { q1 = q1 + q1;     r1 = r1 + r1; }
        if (r2 + 1 >= d - r2) { if (q2 >= twoWm1 - 1) a = 1; q2 = q2 + q2 + 1; r2 = r2 - (d - r2 - 1); }
        else                  { if (q2 >= twoWm1)     a = 1; q2 = q2 + q2;     r2 = r2 + r2 + 1; }
        delta = d - 1 - r2;
        again = p < 128 && !q1over && (q1 < delta || (q1 == delta && r1 == 0));
        }
    *Mout = q2 + 1;
    *aout = a;
    *sout = p - 64;
    }

static void xtMagicS64(int64_t dIn, int64_t* Mout, int* sout)
    {
    uint64_t twoWm1 = 0x8000000000000000ull;
    uint64_t ad = dIn < 0 ? 0 - (uint64_t)dIn : (uint64_t)dIn;
    uint64_t t = twoWm1 + (dIn < 0 ? 1 : 0);
    uint64_t anc = t - 1 - t % ad;
    int p = 63;
    uint64_t q1 = twoWm1 / anc, r1 = twoWm1 - q1 * anc;
    BOOL q1over = NO;
    uint64_t q2 = twoWm1 / ad, r2 = twoWm1 - q2 * ad;
    uint64_t delta;
    BOOL again = YES;
    while (again)
        {
        p++;
        if (q1 >= twoWm1)
            q1over = YES;
        q1 = q1 + q1; r1 = r1 + r1;
        if (r1 >= anc) { q1++; r1 -= anc; }
        q2 = q2 + q2; r2 = r2 + r2;
        if (r2 >= ad) { q2++; r2 -= ad; }
        delta = ad - r2;
        again = !q1over && (q1 < delta || (q1 == delta && r1 == 0));
        }
    int64_t M = (int64_t)(q2 + 1);
    if (dIn < 0)
        M = (int64_t)(0 - (uint64_t)M);
    *Mout = M;
    *sout = p - 64;
    }

static void xtMagicU(uint64_t d, int W, uint64_t* Mout, int* aout, int* sout)
    {
    uint64_t twoWm1 = (uint64_t)1 << (W - 1);
    uint64_t maxu = ((uint64_t)1 << W) - 1;
    uint64_t twoW = (uint64_t)1 << W;
    int a = 0, p = W - 1;
    uint64_t nc = maxu - (twoW % d);
    uint64_t q1 = twoWm1 / nc, r1 = twoWm1 - q1 * nc;
    uint64_t q2 = (twoWm1 - 1) / d, r2 = (twoWm1 - 1) - q2 * d;
    uint64_t delta;
    do
        {
        p++;
        if (r1 >= nc - r1)
            {
            q1 = 2 * q1 + 1;
            r1 = 2 * r1 - nc;
            }
        else
            {
            q1 = 2 * q1;
            r1 = 2 * r1;
            }
        if (r2 + 1 >= d - r2)
            {
            if (q2 >= twoWm1 - 1)
                a = 1;
            q2 = 2 * q2 + 1;
            r2 = 2 * r2 + 1 - d;
            }
        else
            {
            if (q2 >= twoWm1)
                a = 1;
            q2 = 2 * q2;
            r2 = 2 * r2 + 1;
            }
        delta = d - 1 - r2;
        } while (p < 2 * W && (q1 < delta || (q1 == delta && r1 == 0)));
    *Mout = (q2 + 1) & maxu;
    *aout = a;
    *sout = p - W;
    }

// Signed magic-number division (Hacker's Delight §10-3), W = 32.
static void xtMagicS(int64_t dIn, int W, int64_t* Mout, int* sout)
    {
    uint64_t two_wm1 = (uint64_t)1 << (W - 1);
    uint64_t mask = ((uint64_t)1 << W) - 1;
    int64_t d = dIn;
    uint64_t ad = (uint64_t)(d < 0 ? -d : d);
    uint64_t t = two_wm1 + ((uint64_t)d >> (W - 1) & 1);
    uint64_t anc = t - 1 - t % ad;
    int p = W - 1;
    uint64_t q1 = two_wm1 / anc, r1 = two_wm1 - q1 * anc;
    uint64_t q2 = two_wm1 / ad, r2 = two_wm1 - q2 * ad;
    uint64_t delta;
    do
        {
        p++;
        q1 = 2 * q1;
        r1 = 2 * r1;
        if (r1 >= anc)
            {
            q1++;
            r1 -= anc;
            }
        q2 = 2 * q2;
        r2 = 2 * r2;
        if (r2 >= ad)
            {
            q2++;
            r2 -= ad;
            }
        delta = ad - r2;
        } while (q1 < delta || (q1 == delta && r1 == 0));
    int64_t M = (int64_t)((q2 + 1) & mask);
    if (M & (int64_t)two_wm1)
        M |= ~(int64_t)mask;
    if (d < 0)
        M = -M;
    *Mout = M;
    *sout = p - W;
    }

// The instruction defining value `vid` (linear scan; used only for the rare
// constant-divisor walk below — divisions by a constant are uncommon).
+ (XTIRInsn*)x86DefInsnFor:(XTIRValueId)vid inFn:(XTIRFunction*)fn
    {
    for (XTIRBlock* b in fn.blocks)
        for (XTIRInsn* in in b.instructions)
            if (in.result && in.result.valueId == vid)
                return in;
    return nil;
    }

// A value's compile-time constant through the ZExt/SExt/Trunc the lowering
// wraps a narrowed literal in, each conversion APPLIED at its result type
// (#308): `(i32)(i8)300` is 44, where returning the Const's 300 made the
// magic-number division divide by the wrong constant at -O0/-O1. As the
// port's constThrough.
static int64_t xtFitConst(int64_t v, XTIRType* t, BOOL sgn)
    {
    uint32_t b = (t && XTIRTypeKindIsInteger(t.kind)) || (t && t.kind == XTIRTypeKindBool) ? t.byteWidth : 8;
    if (b == 0 || b >= 8)
        return v;
    unsigned sh = 64 - b * 8;
    if (sgn)
        return (int64_t)((uint64_t)v << sh) >> sh;
    return (int64_t)(((uint64_t)v << sh) >> sh);
    }

static BOOL xtConstThrough(XTIRValueId v, XTIRInsn* (^defOf)(XTIRValueId), int depth,
                           int64_t* out, XTIRType** outTy)
    {
    if (depth >= 8)
        return NO;
    XTIRInsn* d = defOf(v);
    if (!d || d.operands.count < 1 || !d.result)
        return NO;
    XTIROperand* a0 = d.operands[0];
    XTIRType* rt = d.result.type;
    BOOL rs = rt && XTIRTypeKindIsSigned(rt.kind);
    if (d.opcode == XTIROpConst)
        {
        if (a0.kind != XTIROperandKindImmI)
            return NO;
        *out = xtFitConst(a0.intValue, rt, rs);
        *outTy = rt;
        return YES;
        }
    BOOL sx = d.opcode == XTIROpSExt, zx = d.opcode == XTIROpZExt;
    if (!(sx || zx || d.opcode == XTIROpTrunc) || a0.kind != XTIROperandKindUse)
        return NO;
    int64_t s = 0;
    XTIRType* st = nil;
    if (!xtConstThrough(a0.valueId, defOf, depth + 1, &s, &st))
        return NO;
    // An extension reads its source at the source's width: sign bits for
    // SExt, zero bits for ZExt, whatever the source's own signedness.
    if (sx || zx)
        s = xtFitConst(s, st, sx);
    *out = xtFitConst(s, rt, rs);
    *outTy = rt;
    return YES;
    }

// A compile-time constant divisor: a direct immediate, or a Const reached through
// the ZExt/SExt/Trunc the lowering wraps a widened literal in (`x / 7`).
+ (BOOL)x86ConstDivisor:(XTIROperand*)op fn:(XTIRFunction*)fn out:(int64_t*)outC
    {
    if (op.kind == XTIROperandKindImmI)
        {
        if (outC)
            *outC = op.intValue;
        return YES;
        }
    if (op.kind != XTIROperandKindUse)
        return NO;
    int64_t c = 0;
    XTIRType* ct = nil;
    if (!xtConstThrough(op.valueId, ^XTIRInsn*(XTIRValueId v) { return [self x86DefInsnFor:v inFn:fn]; }, 0, &c, &ct))
        return NO;
    if (outC)
        *outC = c;
    return YES;
    }

/****************************************************************************\
|* The Win64 argument marshalling shared by VTblDispatch and ProtoDispatch:
|* the 32-byte shadow store, one positional counter over rcx/rdx/r8/r9 and
|* xmm0-3, positions 4+ at [rsp+32], and a >8-byte struct passed by reference
|* to a caller-owned copy. Returns the bytes reserved, which the caller gives
|* back after the call.
\****************************************************************************/
+ (NSUInteger)marshalWin64Args:(NSArray<XTIROperand*>*)args
                        bigRet:(BOOL)vBigRet
                            fn:(XTIRFunction*)fn
                          slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                           out:(NSMutableString*)out
    {
    NSUInteger cpos = vBigRet ? 1 : 0, wstack = 0, copyBytes = 0;
    for (XTIROperand* a in args)
        {
        XTIRValue* v = a.kind == XTIROperandKindUse ? fn.values[@(a.valueId)] : nil;
        if (v && [self isBigAgg:v.type])
            copyBytes += ([self aggSize:v.type.layout] + 15) & ~(NSUInteger)15;
        if (cpos >= 4)
            wstack++;
        cpos++;
        }
    NSUInteger copyBase = 32 + wstack * 8;
    NSUInteger vShadow = ((copyBase + copyBytes) + 15) & ~(NSUInteger)15;
    [out appendFormat:@"\tsub\trsp, %lu\n", (unsigned long)vShadow];
    NSUInteger pos = vBigRet ? 1 : 0, sstack = 0, copyOff = copyBase;
    for (XTIROperand* a in args)
        {
        XTIRValue* v = a.kind == XTIROperandKindUse ? fn.values[@(a.valueId)] : nil;
        // >8-byte struct → by reference
        if (v && [self isBigAgg:v.type])
            {
            NSNumber* sv = slot[@(a.valueId)];
            NSUInteger sz = [self aggSize:v.type.layout];
            if (sv)
                [self copyQwords:sz
                         fromReg:@"rbp"
                            disp:-(long)sv.integerValue
                           toReg:@"rsp"
                            disp:(long)copyOff
                            into:out];
            if (pos < 4)
                {
                [out appendFormat:@"\tlea\t%@, [rsp+%lu]\n", [self argRegs64][pos], (unsigned long)copyOff];
                }
            else
                {
                [out appendFormat:@"\tlea\trax, [rsp+%lu]\n", (unsigned long)copyOff];
                [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(32 + 8 * sstack)];
                sstack++;
                }
            copyOff += (sz + 15) & ~(NSUInteger)15;
            pos++;
            }
        // ≤8-byte struct → by value
        else if (v && v.type.kind == XTIRTypeKindAgg)
            {
            NSNumber* sv = slot[@(a.valueId)];
            if (pos < 4)
                {
                if (sv)
                    [out appendFormat:@"\tmov\t%@, [rbp-%@]\n", [self argRegs64][pos], sv];
                }
            else if (sv)
                {
                [out appendFormat:@"\tmov\trax, [rbp-%@]\n", sv];
                [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(32 + 8 * sstack)];
                sstack++;
                }
            pos++;
            }
        else if ([self isFloatVal:v])
            {
            if (pos < 4)
                {
                [self loadF:a
                       into:[NSString stringWithFormat:@"xmm%lu", (unsigned long)pos]
                         fn:fn
                       slot:slot
                        out:out];
                // The integer twin a variadic callee reads (bug 600; see the
                // direct call path).
                [out appendFormat:@"\tmovq\t%@, xmm%lu\n", [self argRegs64][pos], (unsigned long)pos];
                }
            else
                {
                [self loadZX:a into:'a' fn:fn slot:slot out:out];
                [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(32 + 8 * sstack)];
                sstack++;
                }
            pos++;
            }
        else if (pos < 4)
            {
            [self readArgOp:a into64:[self argRegs64][pos] into32:[self argRegs32][pos] fn:fn slot:slot out:out];
            pos++;
            }
        else
            {
            [self loadZX:a into:'a' fn:fn slot:slot out:out];
            [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(32 + 8 * sstack)];
            sstack++;
            pos++;
            }
        }
    return vShadow;
    }

+ (void)emitInsn:(XTIRInsn*)in fn:(XTIRFunction*)fn module:(XTIRModule*)mod
            slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
             out:(NSMutableString*)out
    {
    XTIROpcode op = in.opcode;
    XTIRValue* res = in.result;
    NSArray<XTIROperand*>* ops = in.operands;
    // An And whose one use is a Select-fused `== 0`: the Select tests its
    // operand against the mask itself (see sSelSkip).
    if (op == XTIROpAnd && res && sSelSkip && sSelSkip[@(res.valueId)])
        return;
    // A Select's true value, made after the Select's branch (see sSelSink).
    if ((op == XTIROpFAdd || op == XTIROpFSub || op == XTIROpFMul || op == XTIROpFDiv) && res && sSelSkip &&
        sSelSkip[@(res.valueId)])
        return;

    switch (op)
        {
    case XTIROpAddrOf:
        {
        // Symbol (string literal / global) → RIP-relative lea; a Use of a
        // pinned local → its frame slot address. The low 4 bytes (eax) is the
        // real address in a low-4GB static ELF, stored at the pointer IR width.
        if (!res || ops.count < 1)
            return;
        if (ops[0].kind == XTIROperandKindSym)
            {
            XTIRSymbol* sym = [mod symbolForId:ops[0].symbolId];
            // A function with no body in this module — a prototype, or a
            // method of a class imported from another library (Base$dealloc
            // for `new Base[N]`) — is imported too. A static link relaxes the
            // GOT load back to the lea when the image defines the symbol.
            // …and a definition every image carrying it shares (#1696): through
            // the GOT too, so the loader's choice is the one used. As the port.
            BOOL imported = sym.isExternalGlobal || [sym.attributes[@"interpose"] boolValue];
            if (!imported && sym.kind == XTIRSymbolKindFunction)
                {
                imported = YES;
                for (XTIRFunction* f in mod.functions)
                    if ([f.name isEqualToString:sym.name]) { imported = NO; break; }
                }
            // A data global of 1 GiB or more (#646): the linkers lay these after all
            // other data, where a 32-bit RIP-relative offset may not reach, so
            // its address comes from its GOT slot. As the port's symbolIsLarge.
            BOOL large = sym.kind == XTIRSymbolKindDataGlobal && sym.globalType.kind == XTIRTypeKindAgg
                && sym.globalType.layout.size64 >= 0x40000000ull;
            if ((imported || large) && !sWin64)
                {
                // Imported from another .so (e.g. an imported class's vtable): its
                // address isn't fixed at static-link time, so load it FROM the GOT
                // (SysV/ELF) rather than form a direct RIP-relative address. (win64
                // PE uses IAT/__imp_ indirection — not wired for cross-module class
                // casts yet; it keeps the plain lea.)
                [out appendFormat:@"\tmov\trax, [rip+%@@GOTPCREL]\n", [self safeSym:sym.name] ?: @"0"];
                }
            else if (sWin64 && [sym.attributes[@"interpose"] boolValue])
                {
                // State shared with every library that carries it (#1696): its
                // address is the content of this library's word for it, which
                // the DLL's entry point points at the copy the program uses. As
                // the port.
                [out appendFormat:@"\tmov\trax, [rip+__xcc_sh_%@]\n", [self safeSym:sym.name] ?: @"0"];
                }
            else if (imported && sWin64 && sym.kind == XTIRSymbolKindDataGlobal && [sym.attributes[@"dllimport"] boolValue])
                {
                // DATA from a DLL (a library's standard-library state): its
                // address is the content of its import-table slot, `__imp_X`.
                [out appendFormat:@"\tmov\trax, [rip+__imp_%@]\n", [self safeSym:sym.name] ?: @"0"];
                }
            else
                {
                // PARENTHESISE the symbol. In Intel syntax a bare name inside a
                // memory operand is resolved against the register/keyword table
                // FIRST, so a user global called `flags` (or es/cs/st/eflags/…)
                // parses as a register and the assembler rejects the whole
                // operand ("invalid base+index expression"). `[rip + (sym)]`
                // forces it to be read as an expression. (Found via the `sieve`
                // fixture, whose sieve array is named `flags` — it failed to
                // assemble at all on x86_64.)
                [out appendFormat:@"\tlea\trax, [rip+%@]\n", [self safeSym:sym.name] ?: @"0"];
                }
            }
        else if (ops[0].kind == XTIROperandKindUse)
            {
            NSNumber* s = slot[@(ops[0].valueId)];
            if (s)
                {
                [out appendFormat:@"\tlea\trax, [rbp-%@]\n", s];
                // A large array: rounded up to its 64-byte boundary (sAligned).
                if ([sAligned containsObject:@(ops[0].valueId)])
                    [out appendString:@"\tadd\trax, 63\n\tand\trax, -64\n"];
                }
            else
                [out appendString:@"\txor\teax, eax\n"];
            }
        [self store:'a' into:res slot:slot out:out];
        return;
        }
    case XTIROpElementAddr:
        {
        // addr = base + index * stride; stride = base pointee NATIVE width (a
        // pointer element is 8 bytes, not the FE layout's 2/4).
        if (!res || ops.count < 2)
            return;
        if (sFold[@(res.valueId)])
            return; // folded into its Load below
        XTIRValue* base = ops[0].kind == XTIROperandKindUse ? fn.values[@(ops[0].valueId)] : nil;
        NSUInteger stride = (base && base.type.pointeeType) ? [self fieldWidth:base.type.pointeeType] : 1;
        if (stride == 0)
            stride = 1;
        // A CONSTANT index folds into the displacement, and a HOMED base is
        // already in a register, so `p + 4` is one lea. It used to be four
        // instructions —
        //     mov rax, <base> ; mov rcx, 4 ; lea rax, [rax+rcx*4] ; mov <dst>, rax
        // — and mem_copy's vectorised body was mostly that: eight instructions
        // of addressing for four of work, twice per unrolled copy.
        NSString* rh = res ? sHome[@(res.valueId)] : nil;
        if (rh && [self isXmmHome:rh])
            rh = nil; // an address never lives in an xmm
        NSString* dst = rh ?: @"rax";
        NSString* bh = (ops[0].kind == XTIROperandKindUse) ? sHome[@(ops[0].valueId)] : nil;
        if (bh && [self isXmmHome:bh])
            bh = nil;
        NSString* bReg = bh;
        if (!bReg)
            {
            [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out]; // rax = base
            bReg = @"rax";
            }
        if (ops[1].kind == XTIROperandKindImmI)
            {
            long long disp = (long long)ops[1].intValue * (long long)stride;
            if (disp == 0)
                {
                if (![dst isEqualToString:bReg])
                    [out appendFormat:@"\tmov\t%@, %@\n", dst, bReg];
                }
            else
                [out appendFormat:@"\tlea\t%@, [%@%+lld]\n", dst, bReg, disp];
            }
        else
            {
            // rcx is emission scratch and never a home, so loading the index
            // into it cannot disturb a homed base.
            [self loadIndex:ops[1] into:'c' fn:fn slot:slot out:out];
            if (stride == 1 || stride == 2 || stride == 4 || stride == 8)
                [out appendFormat:@"\tlea\t%@, [%@ + rcx*%lu]\n", dst, bReg, (unsigned long)stride];
            else
                {
                [out appendFormat:@"\timul\trcx, rcx, %lu\n", (unsigned long)stride];
                [out appendFormat:@"\tlea\t%@, [%@ + rcx]\n", dst, bReg];
                }
            }
        if (!rh)
            [self store:'a' into:res slot:slot out:out];
        return;
        }
    case XTIROpFieldAddr:
        {
        // addr = base + field offset (struct member).
        if (!res || ops.count < 2)
            return;
        if (sFold[@(res.valueId)])
            return; // folded into its Load below
        XTIRValue* base = ops[0].kind == XTIROperandKindUse ? fn.values[@(ops[0].valueId)] : nil;
        XTIRType* pte = base ? base.type.pointeeType : nil;
        NSUInteger off = 0;
        if (pte && pte.kind == XTIRTypeKindAgg && pte.layout && ops[1].kind == XTIROperandKindImmI)
            {
            NSUInteger idx = (NSUInteger)ops[1].intValue;
            if (idx < pte.layout.fields.count)
                off = [self fieldOffset:pte.layout index:idx]; // native 8-byte ptrs
            }
        // Same as ElementAddr: a homed base needs no load, and the offset is a
        // displacement rather than a separate add.
        NSString* rh = res ? sHome[@(res.valueId)] : nil;
        if (rh && [self isXmmHome:rh])
            rh = nil;
        NSString* dst = rh ?: @"rax";
        NSString* bh = (ops[0].kind == XTIROperandKindUse) ? sHome[@(ops[0].valueId)] : nil;
        if (bh && [self isXmmHome:bh])
            bh = nil;
        NSString* bReg = bh;
        if (!bReg)
            {
            [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
            bReg = @"rax";
            }
        if (off)
            [out appendFormat:@"\tlea\t%@, [%@+%lu]\n", dst, bReg, (unsigned long)off];
        else if (![dst isEqualToString:bReg])
            [out appendFormat:@"\tmov\t%@, %@\n", dst, bReg];
        if (!rh)
            [self store:'a' into:res slot:slot out:out];
        return;
        }
    case XTIROpRetain:
        {
        // refcount (u32 @ obj-4) += 1, skipping null/sentinels/non-heap
        // (anything < 0x10000 — a real heap object is far above that).
        if (ops.count < 1)
            return;
        NSUInteger n = sArcLabel++;
        [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
        [self arcSmallTest:n release:NO into:out];
        // Zero means "already dying" — see the arm64 back end. Retaining an
        // object whose dealloc is running relaunches dealloc (bug 038).
        // The increment first, and the flags after it: a result of 1 or less
        // (signed) is a count that was 0 (destroying: retaining it would run
        // dealloc again, bug 038), one in the dying range, or a forward to an
        // owner (#636). The stub sorts them out of line, so a live count costs
        // the add and one branch. `lock` makes the read-modify-write
        // indivisible. As the port.
        [out appendString:sX86ThreadSafeARC
                              ? @"\tlock add\tdword ptr [rax-4], 1\n"
                              : @"\tadd\tdword ptr [rax-4], 1\n"];
        [out appendFormat:@"\tjle\t.L_arcf_%lu\n", (unsigned long)n];
        [self arcForward:n release:NO into:out];
        [out appendFormat:@".L_arc_%lu:\n", (unsigned long)n];
        return;
        }
    case XTIROpRelease:
    case XTIROpAutorelease:
        {
        // refcount-- ; free via _xtc_dealloc(obj) when it hits 0.
        if (ops.count < 1)
            return;
        NSUInteger n = sArcLabel++;
        [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
        [self arcSmallTest:n release:YES into:out];
        if (sX86ThreadSafeARC)
            {
            // XADD returns the PREVIOUS value in the source register, so
            // "I took the last reference" is old == 1 — decided from this
            // thread's own exchange, not from a re-read two threads could
            // both see as zero. cx = -1 makes the exchange a decrement.
            [out appendString:@"\tmov\tecx, -1\n"];
            [out appendString:@"\tlock xadd\tdword ptr [rax-4], ecx\n"];
            [out appendString:@"\tcmp\tecx, 1\n"];
            [out appendFormat:@"\tjg\t.L_arc_%lu\n\tjne\t.L_arcf_%lu\n", (unsigned long)n, (unsigned long)n];
            }
        else
            {
            [out appendString:@"\tsub\tdword ptr [rax-4], 1\n"];
            [out appendFormat:@"\tjg\t.L_arc_%lu\n\tjne\t.L_arcf_%lu\n", (unsigned long)n, (unsigned long)n];
            }
        // Past 1 is still referenced; exactly 1 was the last reference; below
        // it (a dying count, or a forward to an owner, #636) goes out of line.
        [self arcForward:n release:YES into:out];
        [out appendFormat:@"\tmov\t%@, rax\n", [self arg0Reg64]];
        [self emitRTCall:@"_xtc_dealloc" into:out];
        [out appendFormat:@".L_arc_%lu:\n", (unsigned long)n];
        return;
        }
    // [slotAddr, obj, mem] → _xtc_weak_register
    case XTIROpWeakRegister:
        {
        if (ops.count < 2)
            return;
        [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
        [self loadZX:ops[1] into:'c' fn:fn slot:slot out:out];
        // arg0 ← rax, arg1 ← rcx. On Win64 arg1 is rdx and arg0 is rcx, so
        // move arg1 FIRST (rcx→rdx) before arg0 clobbers rcx (rax→rcx).
        [out appendFormat:@"\tmov\t%@, rcx\n\tmov\t%@, rax\n", [self arg1Reg64], [self arg0Reg64]];
        [self emitRTCall:@"_xtc_weak_register" into:out];
        return;
        }
    // [slotAddr, mem] → _xtc_weak_unregister
    case XTIROpWeakUnregister:
        {
        if (ops.count < 1)
            return;
        [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
        [out appendFormat:@"\tmov\t%@, rax\n", [self arg0Reg64]];
        [self emitRTCall:@"_xtc_weak_unregister" into:out];
        return;
        }
    // [slotAddr, mem] → result (nil if pointee dead)
    case XTIROpWeakLoad:
        {
        if (!res || ops.count < 1)
            return;
        [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
        [out appendFormat:@"\tmov\t%@, rax\n", [self arg0Reg64]];
        [self emitRTCall:@"_xtc_weak_load" into:out];
        [self store:'a' into:res slot:slot out:out];
        return;
        }
    case XTIROpAggBuild:
        {
        // Assemble an aggregate (multi-return tuple / by-value struct) from its
        // field operands: store each into the result slot at its native offset.
        if (!res || !res.type || res.type.kind != XTIRTypeKindAgg || !res.type.layout)
            return;
        NSNumber* s = slot[@(res.valueId)];
        if (!s)
            return;
        NSInteger baseOff = s.integerValue;
        XTIRLayout* layout = res.type.layout;
        for (NSUInteger i = 0; i < ops.count && i < layout.fields.count; i++)
            {
            NSUInteger fw = [self fieldWidth:layout.fields[i].type];
            if (fw == 0)
                fw = 8;
            if (fw > 8)
                fw = 8;
            NSInteger addr = baseOff - (NSInteger)[self fieldOffset:layout index:i];
            [self loadZX:ops[i] into:'a' fn:fn slot:slot out:out];
            [out appendFormat:@"\tmov\t[rbp-%ld], %@\n", (long)addr, [self reg:'a' width:fw]];
            }
        return;
        }
    case XTIROpAggExtract:
        {
        // Extract field `index` from an aggregate — read it at the native offset.
        if (!res || ops.count < 2 || ops[1].kind != XTIROperandKindImmI)
            return;
        XTIRValue* aggV = ops[0].kind == XTIROperandKindUse ? fn.values[@(ops[0].valueId)] : nil;
        NSNumber* as = ops[0].kind == XTIROperandKindUse ? slot[@(ops[0].valueId)] : nil;
        if (!aggV || !aggV.type.layout || !as)
            return;
        NSInteger addr = as.integerValue - (NSInteger)[self fieldOffset:aggV.type.layout index:(NSUInteger)ops[1].intValue];
        NSUInteger rw = [self widthOf:res];
        [out appendFormat:@"\tmov\t%@, [rbp-%ld]\n", [self reg:'a' width:rw], (long)addr];
        [self store:'a' into:res slot:slot out:out];
        return;
        }
    // A volatile access is the plain one, one instruction, as written (#901):
    // no fold, fusion or merge matches it, since each looks for a Load or a
    // Store by name. As the port.
    case XTIROpLoad:
    case XTIROpLoadVolatile:
        {
        // [addr, memInput] → result. Deref through the (zero-extended) pointer.
        if (!res || ops.count < 1)
            return;
        if (sFold[@(res.valueId)])
            return; // read by the VSplat it feeds
        XTIRInsn* fea = sFold[@(ops[0].valueId)];
        // folded addr → memory operand
        if (fea && res.type.kind != XTIRTypeKindAgg)
            {
            NSString* memop = [self foldedMemOp:fea fn:fn slot:slot out:out]; // base→rax, idx→rcx
            // A FLOAT loads straight into an xmm. It used to go through a
            // general register and then `movd`/`movq` across — two instructions
            // and a domain crossing for what movss/movsd does in one.
            if ([self isFloatVal:res])
                {
                NSString* Df = [self fdstFor:res clobbering:nil as:nil];
                [out appendFormat:@"\tmov%@\t%@, %@\n",
                                  res.type.kind == XTIRTypeKindF64 ? @"sd" : @"ss", Df, memop];
                [self storeF:Df into:res slot:slot out:out];
                return;
                }
            NSUInteger w = [self widthOf:res];
            if ([self loadHome:res memop:memop width:w out:out])
                return;
            [out appendFormat:@"\tmov\t%@, %@\n", [self reg:'d' width:w], memop];
            [self store:'d' into:res slot:slot out:out];
            return;
            }
        [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out]; // rax = address
        // whole-struct copy
        if (res.type.kind == XTIRTypeKindAgg)
            {
            NSNumber* ds = slot[@(res.valueId)];
            if (ds)
                [self copyAgg:[self aggSize:res.type.layout]
                          ptr:@"rax"
                         slot:ds.integerValue
                       toSlot:YES
                          out:out];
            return;
            }
        if ([self isFloatVal:res])
            {
            NSString* Df = [self fdstFor:res clobbering:nil as:nil];
            [out appendFormat:@"\tmov%@\t%@, [rax]\n",
                              res.type.kind == XTIRTypeKindF64 ? @"sd" : @"ss", Df];
            [self storeF:Df into:res slot:slot out:out];
            return;
            }
        NSUInteger w = [self widthOf:res];
        if ([self loadHome:res memop:@"[rax]" width:w out:out])
            return;
        [out appendFormat:@"\tmov\t%@, [rax]\n", [self reg:'c' width:w]];
        [self store:'c' into:res slot:slot out:out];
        return;
        }
    case XTIROpStore:
    case XTIROpStoreVolatile:
        {
        // [addr, value, memInput]. Write value through the pointer.
        if (ops.count < 2)
            return;
        XTIRInsn* sea = sFold[@(ops[0].valueId)];
        // folded addr → dest memory operand
        if (sea)
            {
            XTIRValue* vv2 = ops[1].kind == XTIROperandKindUse ? fn.values[@(ops[1].valueId)] : nil;
            if (!(vv2 && vv2.type.kind == XTIRTypeKindAgg))
                {
                NSUInteger w = vv2 ? [self widthOf:vv2] : 4;
                // A FLOAT goes straight out of an xmm. Its source register is
                // chosen BEFORE the address is computed, for the same reason
                // rdx is loaded first below — though an xmm could not be
                // clobbered by foldedMemOp's rax/rcx in any case.
                if (vv2 && [self isFloatVal:vv2])
                    {
                    NSString* Sf = [self fsrcForStore:ops[1] fn:fn slot:slot out:out];
                    NSString* memop = [self foldedMemOp:sea fn:fn slot:slot out:out];
                    [out appendFormat:@"\tmov%@\t%@, %@\n",
                                      vv2.type.kind == XTIRTypeKindF64 ? @"sd" : @"ss", memop, Sf];
                    return;
                    }
                // Value → rdx FIRST (rdx is never a home reg nor foldedMemOp's
                // rax/rcx scratch, so the address computation can't clobber it).
                [self load:ops[1] into:'d' fn:fn slot:slot out:out];
                NSString* memop = [self foldedMemOp:sea fn:fn slot:slot out:out]; // base→rax/home, idx→rcx
                [out appendFormat:@"\tmov\t%@, %@\n", memop, [self reg:'d' width:w]];
                return;
                }
            }
        [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out]; // rax = address
        XTIRValue* vv = ops[1].kind == XTIROperandKindUse ? fn.values[@(ops[1].valueId)] : nil;
        // whole-struct copy
        if (vv && vv.type.kind == XTIRTypeKindAgg)
            {
            NSNumber* vs = slot[@(ops[1].valueId)];
            if (vs)
                [self copyAgg:[self aggSize:vv.type.layout]
                          ptr:@"rax"
                         slot:vs.integerValue
                       toSlot:NO
                          out:out];
            return;
            }
        if (vv && [self isFloatVal:vv])
            {
            NSString* Sf = [self fsrcForStore:ops[1] fn:fn slot:slot out:out];
            [out appendFormat:@"\tmov%@\t[rax], %@\n",
                              vv.type.kind == XTIRTypeKindF64 ? @"sd" : @"ss", Sf];
            return;
            }
        NSUInteger w = vv ? [self widthOf:vv] : 4;
        [self load:ops[1] into:'c' fn:fn slot:slot out:out]; // rcx = value
        [out appendFormat:@"\tmov\t[rax], %@\n", [self reg:'c' width:w]];
        return;
        }
    case XTIROpCall:
    case XTIROpCallBanked:
    case XTIROpCallCloaked:
    case XTIROpCallIndirect:
    case XTIROpCallBankedIndirect:
        {
        // Direct: operands [callee(Sym), arg0, …, mem]. Indirect: operands[0] is
        // a fn-pointer Use, not a Sym. Integer/pointer args fill rdi..r9 (System
        // V); banked/cloaked are 6502 concepts — plain calls on native x86-64.
        BOOL indirect = (op == XTIROpCallIndirect || op == XTIROpCallBankedIndirect);
        if (ops.count < 1 || (!indirect && ops[0].kind != XTIROperandKindSym))
            return;
        XTIRSymbol* callee = indirect ? nil : [mod symbolForId:ops[0].symbolId];
        NSUInteger argEnd = ops.count;
        if (argEnd > 1 && ops[argEnd - 1].kind == XTIROperandKindUse)
            {
            XTIRValue* lv = fn.values[@(ops[argEnd - 1].valueId)];
            if (lv && [self isMem:lv])
                argEnd--; // drop the mem token
            }
        if (sWin64)
            {
            // Win64: caller reserves a 32-byte shadow store, room for stack args
            // (positions ≥4), and a copy area for any >8-byte struct passed BY
            // REFERENCE. A single POSITIONAL counter spans int and float; each arg
            // — scalar or struct — takes exactly one slot. A >8-byte struct RESULT
            // uses a hidden sret pointer in rcx, shifting real args right by one.
            BOOL bigRet = (res && [self isBigAgg:res.type]);
            NSUInteger cpos = bigRet ? 1 : 0, wstack = 0, copyBytes = 0;
            for (NSUInteger i = 1; i < argEnd; i++)
                {
                XTIROperand* a = ops[i];
                XTIRValue* v = a.kind == XTIROperandKindUse ? fn.values[@(a.valueId)] : nil;
                if (v && [self isBigAgg:v.type])
                    copyBytes += ([self aggSize:v.type.layout] + 15) & ~(NSUInteger)15;
                if (cpos >= 4)
                    wstack++;
                cpos++;
                }
            NSUInteger copyBase = 32 + wstack * 8; // copies above shadow + stack args
            NSUInteger resv = ((copyBase + copyBytes) + 15) & ~(NSUInteger)15;
            [out appendFormat:@"\tsub\trsp, %lu\n", (unsigned long)resv];

            NSUInteger pos = bigRet ? 1 : 0, sstack = 0, copyOff = copyBase;
            for (NSUInteger i = 1; i < argEnd; i++)
                {
                XTIROperand* a = ops[i];
                XTIRValue* v = a.kind == XTIROperandKindUse ? fn.values[@(a.valueId)] : nil;
                // >8-byte struct → by reference
                if (v && [self isBigAgg:v.type])
                    {
                    NSNumber* s = slot[@(a.valueId)];
                    NSUInteger sz = [self aggSize:v.type.layout];
                    if (s)
                        [self copyQwords:sz
                                 fromReg:@"rbp"
                                    disp:-(long)s.integerValue
                                   toReg:@"rsp"
                                    disp:(long)copyOff
                                    into:out];
                    if (pos < 4)
                        {
                        [out appendFormat:@"\tlea\t%@, [rsp+%lu]\n", [self argRegs64][pos], (unsigned long)copyOff];
                        }
                    else
                        {
                        [out appendFormat:@"\tlea\trax, [rsp+%lu]\n", (unsigned long)copyOff];
                        [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(32 + 8 * sstack)];
                        sstack++;
                        }
                    copyOff += (sz + 15) & ~(NSUInteger)15;
                    pos++;
                    }
                // ≤8-byte struct → by value
                else if (v && v.type.kind == XTIRTypeKindAgg)
                    {
                    NSNumber* s = slot[@(a.valueId)];
                    if (pos < 4)
                        {
                        if (s)
                            [out appendFormat:@"\tmov\t%@, [rbp-%@]\n", [self argRegs64][pos], s];
                        }
                    else if (s)
                        {
                        [out appendFormat:@"\tmov\trax, [rbp-%@]\n", s];
                        [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(32 + 8 * sstack)];
                        sstack++;
                        }
                    pos++;
                    }
                else if ([self isFloatVal:v])
                    {
                    if (pos < 4)
                        {
                        [self loadF:a
                               into:[NSString stringWithFormat:@"xmm%lu", (unsigned long)pos]
                                 fn:fn
                               slot:slot
                                out:out];
                        // The Win64 ABI wants a floating argument to a VARIADIC
                        // callee in the matching integer register too, which is
                        // where msvcrt's printf reads it (bug 600: doubles
                        // printed 0.0). Slots are positional, so that register is
                        // free and a fixed-argument callee ignores it: always
                        // copying needs no knowledge of the callee.
                        [out appendFormat:@"\tmovq\t%@, xmm%lu\n", [self argRegs64][pos], (unsigned long)pos];
                        }
                    else
                        {
                        [self loadZX:a into:'a' fn:fn slot:slot out:out];
                        [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(32 + 8 * sstack)];
                        sstack++;
                        }
                    pos++;
                    }
                // int/pointer in a reg
                else if (pos < 4)
                    {
                    [self readArgOp:a into64:[self argRegs64][pos] into32:[self argRegs32][pos] fn:fn slot:slot out:out];
                    pos++;
                    }
                // int/pointer → stack (above shadow)
                else
                    {
                    [self loadZX:a into:'a' fn:fn slot:slot out:out];
                    [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(32 + 8 * sstack)];
                    sstack++;
                    pos++;
                    }
                }
            // load the fn pointer → r11
            if (indirect)
                {
                [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
                [out appendString:@"\tmov\tr11, rax\n"];
                }
            // hidden sret → rcx = &result slot
            if (bigRet)
                {
                NSNumber* rs = slot[@(res.valueId)];
                if (rs)
                    [out appendFormat:@"\tlea\trcx, [rbp-%@]\n", rs];
                }
            if (indirect)
                [out appendString:@"\tcall\tr11\n"];
            else
                [out appendFormat:@"\tcall\t%@\n", [self safeSym:callee.name] ?: @"0"];
            [out appendFormat:@"\tadd\trsp, %lu\n", (unsigned long)resv];
            // result already written through sret into its slot
            if (bigRet)
                {
                return;
                }
            }
        else
            {
            // Pre-pass: System V passes integer/pointer args past r9 on the stack.
            // Size that outgoing area so a single `sub rsp` reserves it (kept
            // 16-aligned): integers past r9, floats past xmm7 and structs past
            // the registers.
            // A >16-byte aggregate RESULT is MEMORY class: rdi carries a hidden
            // pointer to the result slot, shifting the GP args right by one.
            BOOL memRet = (res && [self isSysVMemRet:res.type]);
            NSUInteger cIreg = memRet ? 1 : 0, cFreg = 0, nstack = 0;
            for (NSUInteger i = 1; i < argEnd; i++)
                {
                XTIROperand* a = ops[i];
                XTIRValue* v = a.kind == XTIROperandKindUse ? fn.values[@(a.valueId)] : nil;
                if (v && v.type.kind == XTIRTypeKindAgg)
                    {
                    NSUInteger nr = ([self aggSize:v.type.layout] + 7) / 8;
                    if (cIreg + nr <= 6)
                        cIreg += nr;
                    else
                        nstack += nr; // whole, on the stack (#301)
                    }
                else if (v && [self isFloatVal:v])
                    {
                    // A float past xmm7 takes the next stack slot, as an integer
                    // past r9 does (#313).
                    if (cFreg < 8)
                        cFreg++;
                    else
                        nstack++;
                    }
                else if (cIreg < 6)
                    {
                    cIreg++;
                    }
                else
                    {
                    nstack++;
                    }
                }
            NSUInteger resv = ((nstack * 8) + 15) & ~(NSUInteger)15; // 16-align
            if (resv)
                [out appendFormat:@"\tsub\trsp, %lu\n", (unsigned long)resv];

            NSUInteger ireg = memRet ? 1 : 0, freg = 0, sidx = 0;
            for (NSUInteger i = 1; i < argEnd; i++)
                {
                XTIROperand* a = ops[i];
                XTIRValue* v = a.kind == XTIROperandKindUse ? fn.values[@(a.valueId)] : nil;
                // struct by value → N int regs
                if (v && v.type.kind == XTIRTypeKindAgg)
                    {
                    // Private xtc ABI (matches XTArm64Backend): a by-value struct
                    // occupies N = ceil(size/8) consecutive GP arg registers, one
                    // per 8-byte chunk; the callee spills them back into its slot.
                    // (Slots are padded to a multiple of 8 by slotSizeOf, so the
                    // tail chunk's over-read stays in-slot.) Past r9 it goes on the
                    // stack whole (#301).
                    NSNumber* s = slot[@(a.valueId)];
                    NSUInteger nregs = ([self aggSize:v.type.layout] + 7) / 8;
                    if (ireg + nregs <= 6)
                        {
                        for (NSUInteger k = 0; k < nregs; k++)
                            {
                            if (s)
                                [out appendFormat:@"\tmov\t%@, [rbp-%ld]\n", [self argRegs64][ireg],
                                                  (long)(s.integerValue - 8 * (long)k)];
                            ireg++;
                            }
                        }
                    else
                        {
                        // Past the registers it goes WHOLE on the stack, its words in order
                        // at the next outgoing slots, and the registers left stay for later
                        // arguments, as SysV passes it (#301; the port explains).
                        for (NSUInteger k = 0; k < nregs; k++)
                            {
                            if (s)
                                {
                                [out appendFormat:@"\tmov\trax, [rbp-%ld]\n", (long)(s.integerValue - 8 * (long)k)];
                                [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(8 * sidx)];
                                }
                            sidx++;
                            }
                        }
                    }
                // float arg → xmm
                else if (v && [self isFloatVal:v])
                    {
                    if (freg < 8)
                        {
                        [self loadF:a
                               into:[NSString stringWithFormat:@"xmm%lu", (unsigned long)freg]
                                 fn:fn
                               slot:slot
                                out:out];
                        freg++;
                        }
                    else
                        {
                        // Past xmm7 its bits go through rax, which is not an argument
                        // register, to the next outgoing stack slot in source order (#313).
                        [self loadZX:a into:'a' fn:fn slot:slot out:out];
                        [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(8 * sidx)];
                        sidx++;
                        }
                    }
                // int/pointer arg
                else if (ireg < 6)
                    {
                    [self readArgOp:a into64:[self argRegs64][ireg] into32:[self argRegs32][ireg] fn:fn slot:slot out:out];
                    ireg++;
                    }
                // int/pointer → stack
                else
                    {
                    // Materialise (zero-extended) through rax and store into the
                    // reserved area: [rsp+0], [rsp+8], … in source order. rax is
                    // free scratch here — it's reloaded as al=#vector-args below.
                    [self loadZX:a into:'a' fn:fn slot:slot out:out];
                    [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(8 * sidx)];
                    sidx++;
                    }
                }
            // load the fn pointer → r11
            if (indirect)
                {
                [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
                [out appendString:@"\tmov\tr11, rax\n"];
                }
            // hidden sret → rdi = &result slot
            if (memRet)
                {
                NSNumber* rs = slot[@(res.valueId)];
                if (rs)
                    [out appendFormat:@"\tlea\trdi, [rbp-%@]\n", rs];
                }
            [out appendFormat:@"\tmov\teax, %lu\n", (unsigned long)freg]; // al = # vector args (variadic ABI)
            if (indirect)
                [out appendString:@"\tcall\tr11\n"];
            else
                [out appendFormat:@"\tcall\t%@\n", [self safeSym:callee.name] ?: @"0"];
            if (resv)
                [out appendFormat:@"\tadd\trsp, %lu\n", (unsigned long)resv]; // reclaim stack args
            // result already written through sret into its slot
            if (memRet)
                {
                return;
                }
            }
        if (res && ![self isMem:res])
            {
            if (res.type.kind == XTIRTypeKindAgg)
                [self aggFromRetRegs:res slot:slot out:out]; // struct in rax:rdx
            else if ([self isFloatVal:res])
                [self storeF:@"xmm0" into:res slot:slot out:out];
            else
                [self store:'a' into:res slot:slot out:out];
            }
        return;
        }
    case XTIROpVTblDispatch:
        {
        // Operands: [receiver, ImmI(slot), arg0…, mem]. Callee = the receiver's
        // vtable[slot]: [recv] → vtable ptr, [vtbl + slot*8] → fn ptr. Marshal
        // receiver+args (System V), then indirect-call through r11.
        if (ops.count < 2 || ops[1].kind != XTIROperandKindImmI)
            return;
        NSMutableArray<XTIROperand*>* args = [NSMutableArray arrayWithObject:ops[0]];
        NSUInteger argEnd = ops.count;
        if (argEnd > 2 && ops[argEnd - 1].kind == XTIROperandKindUse)
            {
            XTIRValue* lv = fn.values[@(ops[argEnd - 1].valueId)];
            if (lv && [self isMem:lv])
                argEnd--;
            }
        for (NSUInteger i = 2; i < argEnd; i++)
            [args addObject:ops[i]];
        NSUInteger vShadow = 0, vFreg = 0; // Win64 stack reserve / SysV vector-arg count
        BOOL vBigRet = sWin64 && res && [self isBigAgg:res.type];
        BOOL vMemRet = (res && [self isSysVMemRet:res.type]); // SysV >16B: rdi sret
        if (sWin64)
            {
            // Win64: 32-byte shadow store + positional rcx/rdx/r8/r9 (shared with
            // xmm0-3), stack args above the shadow, >8-byte structs by reference,
            // and a hidden sret in rcx for a >8-byte struct result. Same rules as a
            // plain Call — VTblDispatch just computes the callee from the vtable.
            vShadow = [self marshalWin64Args:args bigRet:vBigRet fn:fn slot:slot out:out];
            }
        else
            {
            // A >16-byte aggregate result is MEMORY class: rdi carries the hidden
            // result pointer, so the receiver and every GP arg shift right by one
            // (the callee prologue shifts identically off hasSret).
            // uxkit/033: System V passes integer/pointer arguments past r9 on the
            // STACK, and this path used to marshal only what fitted in registers
            // — every argument from the 7th on (self included) was silently
            // dropped, along with the `sub rsp` that reserves room for them. The
            // callee then read its own caller's leftovers: `structAbsFrame(h, i,
            // x, y, w, ht)` is exactly seven with self, so it read a stale word
            // as `ht` and wrote through it.
            //
            // Only the INDIRECT path was wrong; the direct-call path above has
            // always reserved and stored. That is why it hid so long: a
            // class-typed call devirtualises to a direct Call, and at -O2+ the
            // inliner removes it outright. It needs a protocol receiver, seven
            // arguments and a real dispatch to show at all.
            //
            // Same pre-pass as the direct path, so the two agree by construction.
            NSUInteger cIreg = vMemRet ? 1 : 0, cFreg = 0, nstack = 0;
            for (XTIROperand* a in args)
                {
                XTIRValue* v = a.kind == XTIROperandKindUse ? fn.values[@(a.valueId)] : nil;
                if (v && v.type.kind == XTIRTypeKindAgg)
                    {
                    NSUInteger nr = ([self aggSize:v.type.layout] + 7) / 8;
                    if (cIreg + nr <= 6)
                        cIreg += nr;
                    else
                        nstack += nr; // whole, on the stack (#301)
                    }
                else if (v && [self isFloatVal:v])
                    {
                    // A float past xmm7 takes the next stack slot, as an integer
                    // past r9 does (#313).
                    if (cFreg < 8)
                        cFreg++;
                    else
                        nstack++;
                    }
                else if (cIreg < 6)
                    {
                    cIreg++;
                    }
                else
                    {
                    nstack++;
                    }
                }
            NSUInteger vResv = ((nstack * 8) + 15) & ~(NSUInteger)15; // 16-align
            if (vResv)
                [out appendFormat:@"\tsub\trsp, %lu\n", (unsigned long)vResv];
            vShadow = vResv; // reclaimed after the call

            NSUInteger ireg = vMemRet ? 1 : 0, freg = 0, sidx = 0;
            for (XTIROperand* a in args)
                {
                XTIRValue* v = a.kind == XTIROperandKindUse ? fn.values[@(a.valueId)] : nil;
                // struct/^ by value → N GP regs
                if (v && v.type.kind == XTIRTypeKindAgg)
                    {
                    // A by-value aggregate — including a 2-word bound-method `^`
                    // (recv, code) — occupies N = ceil(size/8) consecutive GP arg
                    // registers, the same private xtc ABI the plain Call path
                    // (above) and the callee prologue use. This loop USED to load a
                    // single register per arg, which truncated a 16-byte `^` to its
                    // receiver word and dropped the code word — the cross-`.so`
                    // bug, since an imported method is always vtable-dispatched
                    // (a local call devirtualises to a direct Call and was fine).
                    NSNumber* s = slot[@(a.valueId)];
                    NSUInteger nregs = ([self aggSize:v.type.layout] + 7) / 8;
                    if (ireg + nregs <= 6)
                        {
                        for (NSUInteger k = 0; k < nregs; k++)
                            {
                            if (s)
                                [out appendFormat:@"\tmov\t%@, [rbp-%ld]\n", [self argRegs64][ireg],
                                                  (long)(s.integerValue - 8 * (long)k)];
                            ireg++;
                            }
                        }
                    else
                        {
                        // Past the registers it goes WHOLE on the stack, its words in order
                        // at the next outgoing slots, and the registers left stay for later
                        // arguments, as SysV passes it (#301; the port explains).
                        for (NSUInteger k = 0; k < nregs; k++)
                            {
                            if (s)
                                {
                                [out appendFormat:@"\tmov\trax, [rbp-%ld]\n", (long)(s.integerValue - 8 * (long)k)];
                                [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(8 * sidx)];
                                }
                            sidx++;
                            }
                        }
                    }
                else if (v && [self isFloatVal:v])
                    {
                    if (freg < 8)
                        {
                        [self loadF:a
                               into:[NSString stringWithFormat:@"xmm%lu", (unsigned long)freg]
                                 fn:fn
                               slot:slot
                                out:out];
                        freg++;
                        }
                    else
                        {
                        // Past xmm7 its bits go through rax, which is not an argument
                        // register, to the next outgoing stack slot in source order (#313).
                        [self loadZX:a into:'a' fn:fn slot:slot out:out];
                        [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(8 * sidx)];
                        sidx++;
                        }
                    }
                else if (ireg < 6)
                    {
                    [self readArgOp:a into64:[self argRegs64][ireg] into32:[self argRegs32][ireg] fn:fn slot:slot out:out];
                    ireg++;
                    }
                // int/pointer → stack
                else
                    {
                    // Through rax into the reserved area — [rsp+0], [rsp+8], … in
                    // source order — exactly as the direct path does. rax is free
                    // scratch: it is reloaded with the receiver below.
                    [self loadZX:a into:'a' fn:fn slot:slot out:out];
                    [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(8 * sidx)];
                    sidx++;
                    }
                }
            vFreg = freg;
            }
        [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];                              // rax = receiver
        [out appendString:@"\tmov\tr11, [rax]\n"];                                          // vtable ptr @ object+0
        [out appendFormat:@"\tmov\tr11, [r11 + %lld]\n", (long long)(ops[1].intValue * 8)]; // fn ptr
        if (!sWin64)
            [out appendFormat:@"\tmov\teax, %lu\n", (unsigned long)vFreg]; // al = # vector args (SysV variadic)
        // hidden sret → rcx = &result slot
        if (vBigRet)
            {
            NSNumber* rs = slot[@(res.valueId)];
            if (rs)
                [out appendFormat:@"\tlea\trcx, [rbp-%@]\n", rs];
            }
        // hidden sret → rdi = &result slot
        if (vMemRet)
            {
            NSNumber* rs = slot[@(res.valueId)];
            if (rs)
                [out appendFormat:@"\tlea\trdi, [rbp-%@]\n", rs];
            }
        [out appendString:@"\tcall\tr11\n"];
        // Reclaim: Win64's shadow+stack area, or SysV's outgoing stack args
        // (uxkit/033 — this path used to reserve neither).
        if (vShadow)
            [out appendFormat:@"\tadd\trsp, %lu\n", (unsigned long)vShadow];
        if (vBigRet || vMemRet)
            return; // result already written through sret into its slot
        if (res && ![self isMem:res])
            {
            if (res.type.kind == XTIRTypeKindAgg)
                [self aggFromRetRegs:res slot:slot out:out]; // ≤8/≤16 in regs
            else if ([self isFloatVal:res])
                [self storeF:@"xmm0" into:res slot:slot out:out];
            else
                [self store:'a' into:res slot:slot out:out];
            }
        return;
        }
    case XTIROpProtoDispatch:
        {
        // Protocol dispatch through the per-class ITABLE (bug 201). Operands:
        // [receiver, ImmI protoId, ImmI methodIndex, args…, mem]. The itable
        // (vtable header entry 1 = a (protoId,&table) list, 0-terminated) is
        // laid out unit-independently — a method's INDEX depends only on the
        // protocol's own declaration — so a split build in which each object
        // numbers its vtables from source still agrees. Marshalling is the
        // SysV VTblDispatch path verbatim; only the callee resolution differs
        // (an inline itable walk instead of a fixed vtable slot). Mirror of
        // the self-hosted emitProtoDispatchX86.
        if (ops.count < 3 || ops[1].kind != XTIROperandKindImmI || ops[2].kind != XTIROperandKindImmI)
            return;
        NSMutableArray<XTIROperand*>* args = [NSMutableArray arrayWithObject:ops[0]];
        NSUInteger argEnd = ops.count;
        if (argEnd > 3 && ops[argEnd - 1].kind == XTIROperandKindUse)
            {
            XTIRValue* lv = fn.values[@(ops[argEnd - 1].valueId)];
            if (lv && [self isMem:lv])
                argEnd--;
            }
        for (NSUInteger i = 3; i < argEnd; i++)
            [args addObject:ops[i]];
        if (sWin64)
            {
            // The Win64 half (bug 255): a DLL and its client dispatch a
            // protocol through the itable as every other multi-module target
            // does. VTblDispatch's marshalling, the same walk as below, and no
            // vector-arg count, which the Microsoft ABI does not have.
            BOOL wBigRet = res && [self isBigAgg:res.type];
            NSUInteger wShadow = [self marshalWin64Args:args bigRet:wBigRet fn:fn slot:slot out:out];
            NSUInteger wl = sArcLabel++;
            [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
            [out appendString:@"\tmov\tr11, [rax]\n"];
            [out appendString:@"\tmov\tr11, [r11 + 8]\n"];
            [out appendFormat:@".L_it_%lu:\n", (unsigned long)wl];
            [out appendString:@"\tmov\tr10, [r11]\n"];
            [out appendFormat:@"\tcmp\tr10d, %lu\n", (unsigned long)(uint32_t)ops[1].intValue];
            [out appendFormat:@"\tje\t.L_ith_%lu\n", (unsigned long)wl];
            [out appendString:@"\ttest\tr10, r10\n"];
            [out appendFormat:@"\tjz\t.L_itm_%lu\n", (unsigned long)wl];
            [out appendString:@"\tadd\tr11, 16\n"];
            [out appendFormat:@"\tjmp\t.L_it_%lu\n", (unsigned long)wl];
            [out appendFormat:@".L_itm_%lu:\n", (unsigned long)wl];
            [out appendString:@"\txor\tr11d, r11d\n"];
            [out appendFormat:@"\tjmp\t.L_itc_%lu\n", (unsigned long)wl];
            [out appendFormat:@".L_ith_%lu:\n", (unsigned long)wl];
            [out appendString:@"\tmov\tr11, [r11 + 8]\n"];
            [out appendFormat:@"\tmov\tr11, [r11 + %lld]\n", (long long)(ops[2].intValue * 8)];
            [out appendFormat:@".L_itc_%lu:\n", (unsigned long)wl];
            if (wBigRet)
                {
                NSNumber* rs = slot[@(res.valueId)];
                if (rs)
                    [out appendFormat:@"\tlea\trcx, [rbp-%@]\n", rs];
                }
            [out appendString:@"\tcall\tr11\n"];
            [out appendFormat:@"\tadd\trsp, %lu\n", (unsigned long)wShadow];
            if (wBigRet)
                return;
            if (res && ![self isMem:res])
                {
                if (res.type.kind == XTIRTypeKindAgg)
                    [self aggFromRetRegs:res slot:slot out:out];
                else if ([self isFloatVal:res])
                    [self storeF:@"xmm0" into:res slot:slot out:out];
                else
                    [self store:'a' into:res slot:slot out:out];
                }
            return;
            }
        NSUInteger vFreg = 0;
        BOOL vMemRet = (res && [self isSysVMemRet:res.type]);
        NSUInteger cIreg = vMemRet ? 1 : 0, cFreg = 0, nstack = 0;
        for (XTIROperand* a in args)
            {
            XTIRValue* v = a.kind == XTIROperandKindUse ? fn.values[@(a.valueId)] : nil;
            if (v && v.type.kind == XTIRTypeKindAgg)
                {
                NSUInteger nr = ([self aggSize:v.type.layout] + 7) / 8;
                if (cIreg + nr <= 6)
                    cIreg += nr;
                else
                    nstack += nr; // whole, on the stack (#301)
                }
            else if (v && [self isFloatVal:v])
                {
                // A float past xmm7 takes the next stack slot, as an integer
                // past r9 does (#313).
                if (cFreg < 8)
                    cFreg++;
                else
                    nstack++;
                }
            else if (cIreg < 6)
                {
                cIreg++;
                }
            else
                {
                nstack++;
                }
            }
        NSUInteger vResv = ((nstack * 8) + 15) & ~(NSUInteger)15;
        if (vResv)
            [out appendFormat:@"\tsub\trsp, %lu\n", (unsigned long)vResv];
        NSUInteger ireg = vMemRet ? 1 : 0, freg = 0, sidx = 0;
        for (XTIROperand* a in args)
            {
            XTIRValue* v = a.kind == XTIROperandKindUse ? fn.values[@(a.valueId)] : nil;
            if (v && v.type.kind == XTIRTypeKindAgg)
                {
                NSNumber* sv = slot[@(a.valueId)];
                NSUInteger nregs = ([self aggSize:v.type.layout] + 7) / 8;
                if (ireg + nregs <= 6)
                    {
                    for (NSUInteger k = 0; k < nregs; k++)
                        {
                        if (sv)
                            [out appendFormat:@"\tmov\t%@, [rbp-%ld]\n", [self argRegs64][ireg],
                                              (long)(sv.integerValue - 8 * (long)k)];
                        ireg++;
                        }
                    }
                else
                    {
                    // Past the registers it goes WHOLE on the stack, its words in order
                    // at the next outgoing slots, and the registers left stay for later
                    // arguments, as SysV passes it (#301; the port explains).
                    for (NSUInteger k = 0; k < nregs; k++)
                        {
                        if (sv)
                            {
                            [out appendFormat:@"\tmov\trax, [rbp-%ld]\n", (long)(sv.integerValue - 8 * (long)k)];
                            [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(8 * sidx)];
                            }
                        sidx++;
                        }
                    }
                }
            else if (v && [self isFloatVal:v])
                {
                if (freg < 8)
                    {
                    [self loadF:a
                           into:[NSString stringWithFormat:@"xmm%lu", (unsigned long)freg]
                             fn:fn
                           slot:slot
                            out:out];
                    freg++;
                    }
                else
                    {
                    // Past xmm7 its bits go through rax, which is not an argument
                    // register, to the next outgoing stack slot in source order (#313).
                    [self loadZX:a into:'a' fn:fn slot:slot out:out];
                    [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(8 * sidx)];
                    sidx++;
                    }
                }
            else if (ireg < 6)
                {
                [self readArgOp:a into64:[self argRegs64][ireg] into32:[self argRegs32][ireg] fn:fn slot:slot out:out];
                ireg++;
                }
            else
                {
                [self loadZX:a into:'a' fn:fn slot:slot out:out];
                [out appendFormat:@"\tmov\t[rsp+%lu], rax\n", (unsigned long)(8 * sidx)];
                sidx++;
                }
            }
        vFreg = freg;
        NSUInteger lbl = sArcLabel++;
        [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
        [out appendString:@"\tmov\tr11, [rax]\n"];
        [out appendString:@"\tmov\tr11, [r11 + 8]\n"];
        [out appendFormat:@".L_it_%lu:\n", (unsigned long)lbl];
        [out appendString:@"\tmov\tr10, [r11]\n"];
        [out appendFormat:@"\tcmp\tr10d, %lu\n", (unsigned long)(uint32_t)ops[1].intValue];
        [out appendFormat:@"\tje\t.L_ith_%lu\n", (unsigned long)lbl];
        [out appendString:@"\ttest\tr10, r10\n"];
        [out appendFormat:@"\tjz\t.L_itm_%lu\n", (unsigned long)lbl];
        [out appendString:@"\tadd\tr11, 16\n"];
        [out appendFormat:@"\tjmp\t.L_it_%lu\n", (unsigned long)lbl];
        [out appendFormat:@".L_itm_%lu:\n", (unsigned long)lbl];
        [out appendString:@"\txor\tr11d, r11d\n"];
        [out appendFormat:@"\tjmp\t.L_itc_%lu\n", (unsigned long)lbl];
        [out appendFormat:@".L_ith_%lu:\n", (unsigned long)lbl];
        [out appendString:@"\tmov\tr11, [r11 + 8]\n"];
        [out appendFormat:@"\tmov\tr11, [r11 + %lld]\n", (long long)(ops[2].intValue * 8)];
        [out appendFormat:@".L_itc_%lu:\n", (unsigned long)lbl];
        [out appendFormat:@"\tmov\teax, %lu\n", (unsigned long)vFreg];
        if (vMemRet)
            {
            NSNumber* rs = slot[@(res.valueId)];
            if (rs)
                [out appendFormat:@"\tlea\trdi, [rbp-%@]\n", rs];
            }
        [out appendString:@"\tcall\tr11\n"];
        if (vResv)
            [out appendFormat:@"\tadd\trsp, %lu\n", (unsigned long)vResv];
        if (vMemRet)
            return;
        if (res && ![self isMem:res])
            {
            if (res.type.kind == XTIRTypeKindAgg)
                [self aggFromRetRegs:res slot:slot out:out];
            else if ([self isFloatVal:res])
                [self storeF:@"xmm0" into:res slot:slot out:out];
            else
                [self store:'a' into:res slot:slot out:out];
            }
        return;
        }
    case XTIROpProtoLoad:
        {
        // Take the address of a protocol method (&s.method) through the itable
        // (bug 201): the ProtoDispatch walk, but STORE table[index] instead of
        // calling it. Null receiver / absent itable / miss / null slot -> null,
        // which is what a &s.method null test relies on. Mirror of the
        // self-hosted emitProtoLoadX86.
        if (ops.count < 3 || ops[1].kind != XTIROperandKindImmI || ops[2].kind != XTIROperandKindImmI)
            return;
        if (!res || [self isMem:res])
            return;
        NSUInteger lbl = sArcLabel++;
        [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
        [out appendString:@"\txor\tedx, edx\n"];
        [out appendString:@"\ttest\trax, rax\n"];
        [out appendFormat:@"\tjz\t.L_pld_%lu\n", (unsigned long)lbl];
        [out appendString:@"\tmov\trcx, [rax]\n"];
        [out appendString:@"\tmov\trcx, [rcx + 8]\n"];
        [out appendString:@"\ttest\trcx, rcx\n"];
        [out appendFormat:@"\tjz\t.L_pld_%lu\n", (unsigned long)lbl];
        [out appendFormat:@".L_pli_%lu:\n", (unsigned long)lbl];
        [out appendString:@"\tmov\trax, [rcx]\n"];
        [out appendFormat:@"\tcmp\teax, %lu\n", (unsigned long)(uint32_t)ops[1].intValue];
        [out appendFormat:@"\tje\t.L_plh_%lu\n", (unsigned long)lbl];
        [out appendString:@"\ttest\trax, rax\n"];
        [out appendFormat:@"\tjz\t.L_pld_%lu\n", (unsigned long)lbl];
        [out appendString:@"\tadd\trcx, 16\n"];
        [out appendFormat:@"\tjmp\t.L_pli_%lu\n", (unsigned long)lbl];
        [out appendFormat:@".L_plh_%lu:\n", (unsigned long)lbl];
        [out appendString:@"\tmov\trcx, [rcx + 8]\n"];
        [out appendFormat:@"\tmov\trdx, [rcx + %lld]\n", (long long)(ops[2].intValue * 8)];
        [out appendFormat:@".L_pld_%lu:\n", (unsigned long)lbl];
        [out appendString:@"\tmov\trax, rdx\n"];
        [self store:'a' into:res slot:slot out:out];
        return;
        }
    case XTIROpVTblLoad:
        {
        // Operands: [receiver, ImmI(slot), mem] -> fn pointer.
        // VTblDispatch's address computation ([recv] -> vtbl,
        // [vtbl + slot*8] -> fn) without the call: the code word of
        // `&obj.method`.
        //
        // A null receiver yields 0 rather than faulting, so `&nullDel.m`
        // is falsy instead of a crash. An empty slot is already 0 in the
        // emitted vtable (`.quad 0`), which is what makes an unimplemented
        // `optional` method falsy.
        if (ops.count < 2 || ops[1].kind != XTIROperandKindImmI)
            return;
        if (!res || [self isMem:res])
            return;
        NSUInteger n = sArcLabel++;
        [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out]; // rax = receiver
        [out appendString:@"\txor\trdx, rdx\n"];               // default null
        [out appendString:@"\ttest\trax, rax\n"];
        [out appendFormat:@"\tjz\t.L_vtl_%lu\n", (unsigned long)n];
        [out appendString:@"\tmov\trdx, [rax]\n"]; // vtable ptr
        [out appendFormat:@"\tmov\trdx, [rdx + %lld]\n",
                          (long long)(ops[1].intValue * 8)];
        [out appendFormat:@".L_vtl_%lu:\n", (unsigned long)n];
        [out appendString:@"\tmov\trax, rdx\n"];
        [self store:'a' into:res slot:slot out:out];
        return;
        }
    case XTIROpConst:
        if (res && ops.count >= 1)
            {
            NSNumber* s = slot[@(res.valueId)];
            // A HOMED float constant has to reach its HOME. This used to write
            // the raw bits into the slot and stop — "it's read back via
            // movss/movsd", which stopped being true when floats got
            // registers. float_math's `double acc = 0.0` then started at
            // whatever the seeding loop had left in that xmm (b[4095] == 1.0),
            // and the benchmark came out exactly 1 too high.
            NSString* chome = sHome[@(res.valueId)];
            if ([self isFloatVal:res] && ops[0].kind == XTIROperandKindImmF &&
                chome && [self isXmmHome:chome])
                {
                union { uint64_t u; double d; } c;
                c.u = ops[0].floatRawBytes;
                if (res.type.kind == XTIRTypeKindF64)
                    [out appendFormat:@"\tmovabs\trax, %llu\n\tmovq\t%@, rax\n",
                                      (unsigned long long)c.u, chome];
                else
                    {
                    union { uint32_t u; float f; } f;
                    f.f = (float)c.d;
                    [out appendFormat:@"\tmov\teax, %u\n\tmovd\t%@, eax\n",
                                      (unsigned)f.u, chome];
                    }
                return;
                }
            if ([self isFloatVal:res] && ops[0].kind == XTIROperandKindImmF && s)
                {
                    // ImmF carries the raw IEEE *double* bits; store the slot's bits
                    // directly (it's read back via movss/movsd). F32 narrows first.
                    union {
                    uint64_t u;
                    double d;
                    } c;
                c.u = ops[0].floatRawBytes;
                if (res.type.kind == XTIRTypeKindF64)
                    [out appendFormat:@"\tmovabs\trax, %llu\n\tmov\t[rbp-%@], rax\n",
                                      (unsigned long long)c.u, s];
                else
                    {
                        union {
                        uint32_t u;
                        float f;
                        } f;
                    f.f = (float)c.d;
                    [out appendFormat:@"\tmov\tdword ptr [rbp-%@], %u\n", s, (unsigned)f.u];
                    }
                }
            else
                {
                [self load:ops[0] into:'a' fn:fn slot:slot out:out];
                [self store:'a' into:res slot:slot out:out];
                }
            }
        return;

    case XTIROpFAdd:
    case XTIROpFSub:
    case XTIROpFMul:
    case XTIROpFDiv:
        {
        if (!res || ops.count < 2)
            return;
        BOOL d = res.type.kind == XTIRTypeKindF64;
        XTIROperand* o0 = ops[0];
        XTIROperand* o1 = ops[1];
        // The operands stay in their order even where b already sits in the
        // result's home: with two NaNs, SSE returns the destination's, so
        // swapping them made a + b's NaN depend on register allocation, and so
        // on -O (#726). arm64 returns the first operand's; so does this now.
        // fdstFor computes in the scratch then, at the cost of a move.
        NSString* D = [self fdstFor:res clobbering:o1 as:o0];
        // An avx function writes the result's own home in one three-operand
        // instruction, which reads both sources before it writes, the operands
        // still in their order: no trip through the xmm0 scratch and back when
        // b sits in that home (perlin's lerps, #24). As the port.
        NSString* H = sHome[@(res.valueId)];
        NSString* A = nil;
        if (sVexOk && [D isEqualToString:@"xmm0"] && H && [self isXmmHome:H] && ![H isEqualToString:D])
            {
            NSString* h0 = o0.kind == XTIROperandKindUse ? sHome[@(o0.valueId)] : nil;
            A = (h0 && [self isXmmHome:h0]) ? h0 : nil;
            if (!A)
                {
                A = D;
                [self loadF:o0 into:A fn:fn slot:slot out:out];
                }
            D = H;
            }
        else
            [self loadF:o0 into:D fn:fn slot:slot out:out];
        // A second operand left in its slot is read from there, as SSE allows,
        // rather than through the xmm1 scratch.
        NSString* S;
        NSString* h1 = o1.kind == XTIROperandKindUse ? sHome[@(o1.valueId)] : nil;
        if (o1.kind == XTIROperandKindUse && !(h1 && [self isXmmHome:h1]) && slot[@(o1.valueId)])
            S = [NSString stringWithFormat:@"[rbp-%@]", slot[@(o1.valueId)]];
        else
            S = [self fsrcFor:o1 fn:fn slot:slot out:out];
        NSString* mn = op == XTIROpFAdd ? @"add" : op == XTIROpFSub ? @"sub"
                                               : op == XTIROpFMul   ? @"mul"
                                                                    : @"div";
        if (A)
            [out appendFormat:@"\tv%@%@\t%@, %@, %@\n", mn, d ? @"sd" : @"ss", D, A, S];
        else
            [out appendFormat:@"\t%@%@\t%@, %@\n", mn, d ? @"sd" : @"ss", D, S];
        [self storeF:D into:res slot:slot out:out];
        return;
        }
    case XTIROpFNeg:
        {
        if (!res || ops.count < 1)
            return;
        BOOL d = res.type.kind == XTIRTypeKindF64;
        // Flip the sign bit: all-ones shifted left to leave only the sign,
        // then xor. `0 - x` was wrong for x = +0.0, which gave +0.0 rather
        // than -0.0 (bug 525). The operand goes to the scratch FIRST, so
        // building the mask cannot destroy it when result and operand share
        // a home.
        [self loadF:ops[0] into:@"xmm0" fn:fn slot:slot out:out];
        NSString* Dn = res ? sHome[@(res.valueId)] : nil;
        if (!Dn || ![self isXmmHome:Dn] || [Dn isEqualToString:@"xmm0"])
            Dn = @"xmm1";
        [out appendFormat:@"\tpcmpeqd\t%@, %@\n\t%@\t%@, %d\n\txorps\t%@, xmm0\n",
                          Dn, Dn, d ? @"psllq" : @"pslld", Dn, d ? 63 : 31, Dn];
        [self storeF:Dn into:res slot:slot out:out];
        return;
        }
    case XTIROpFSqrt:
        {
        if (!res || ops.count < 1)
            return;
        BOOL d = res.type.kind == XTIRTypeKindF64;
        NSString* Sq = [self fsrcFor:ops[0] fn:fn slot:slot out:out];
        NSString* Dq = [self fdstFor:res clobbering:nil as:nil];
        [out appendFormat:@"\tsqrt%@\t%@, %@\n", d ? @"sd" : @"ss", Dq, Sq];
        [self storeF:Dq into:res slot:slot out:out];
        return;
        }
    case XTIROpSIToFp:
    case XTIROpUIToFp:
        {
        if (!res || ops.count < 1)
            return;
        BOOL d = res.type.kind == XTIRTypeKindF64;
        XTIRValue* sv = ops[0].kind == XTIROperandKindUse ? fn.values[@(ops[0].valueId)] : nil;
        NSUInteger w = (sv && [self widthOf:sv] >= 8) ? 8 : 4;
        NSString* sfx = d ? @"sd" : @"ss";
        // cvtsi2ss reads a signed reg, so a SIGNED source must be sign-extended
        // (zero-extend would turn a negative i8 into a large positive int).
        // Into the result's own xmm home where it has one (perlin's floor
        // paid a movaps out of xmm0 for each); the u64 form works in xmm0.
        NSString* D = (op == XTIROpSIToFp || w < 8) ? [self fdstFor:res clobbering:nil as:nil] : @"xmm0";
        if (op == XTIROpSIToFp)
            {
            [self loadExt:ops[0] into:'a' signed:YES width:w fn:fn slot:slot out:out];
            // Zeroed first: cvtsi2* writes only the low element and keeps the
            // rest of D, so it waits on D's last writer, an unrelated chain of
            // float maths. xorps D, D is a zero idiom the CPU executes for free
            // (perlin's floor, 2026-10-27). As the port.
            [out appendFormat:@"\txorps\t%@, %@\n", D, D];
            [out appendFormat:@"\tcvtsi2%@\t%@, %@\n", sfx, D, [self reg:'a' width:w]];
            }
        else
            {
            // AVX-512 converts a u32 as it is, from its own register: no
            // zero-extending copy into rax first (perlin's floor, #24). As the
            // port.
            NSString* uh = (sAvx512Ok && sv && [self widthOf:sv] == 4) ? sHome[@(sv.valueId)] : nil;
            if (uh && ![self isXmmHome:uh] && ![D isEqualToString:@"xmm0"])
                [out appendFormat:@"\txorps\t%@, %@\n\tvcvtusi2%@\t%@, %@, %@\n", D, D, sfx, D, D,
                                  [self regView:uh width:4]];
            else
                {
                [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
                if (w < 8)
                    [out appendFormat:@"\txorps\t%@, %@\n\tcvtsi2%@\t%@, rax\n", D, D, sfx, D];
                else
                    [out appendString:[self uintToFpText:sfx width:w]];
                }
            }
        [self storeF:D into:res slot:slot out:out];
        return;
        }
    case XTIROpFpToSI:
    case XTIROpFpToUI:
        {
        if (!res || ops.count < 1)
            return;
        XTIRValue* sv = ops[0].kind == XTIROperandKindUse ? fn.values[@(ops[0].valueId)] : nil;
        BOOL d = sv && sv.type.kind == XTIRTypeKindF64;
        NSUInteger rw = [self widthOf:res];
        // UNCHECKED (C's casts, whose out-of-range result is undefined): the
        // conversion alone, its low bits the result, as GCC and clang emit.
        // A u64 keeps its handling of 2^63 and up, which are in range.
        if (in.predicate == XTIRConvUnchecked && (rw < 8 || op == XTIROpFpToSI))
            {
            NSString* U = [self fsrcForStore:ops[0] fn:fn slot:slot out:out];
            [out appendFormat:@"\tcvtt%@2si\trax, %@\n", d ? @"sd" : @"ss", U];
            [self store:'a' into:res slot:slot out:out];
            return;
            }
        // Narrower than 64 bits the operand is only read, so from its own
        // home; the 64-bit forms subtract in xmm0.
        [self loadF:ops[0] into:@"xmm0" fn:fn slot:slot out:out];
        if (rw < 8)
            sFiN++;
        NSString* fiLab = [NSString stringWithFormat:@".L%@_fi_%lu", [self safeSym:fn.name], (unsigned long)sFiN];
        [out appendString:[self fpToIntText:(d ? @"sd" : @"ss") signed:(op == XTIROpFpToSI) width:rw from:@"xmm0" label:fiLab]];
        [self store:'a' into:res slot:slot out:out];
        return;
        }
    // f32 → f64
    case XTIROpFpExt:
        {
        if (!res || ops.count < 1)
            return;
        // An f16 pattern (a U16) to f32: F16C's vcvtph2ps, only ever made
        // under a fixed AVX2 or AVX-512 level (pack-native, float sizes F5a).
        // As the port.
        XTIRValue* hv = ops[0].kind == XTIROperandKindUse ? fn.values[@(ops[0].valueId)] : nil;
        if (hv && hv.type.kind == XTIRTypeKindU16)
            {
            [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
            NSString* Dh = [self fdstFor:res clobbering:nil as:nil];
            [out appendFormat:@"\tvmovd\txmm0, eax\n\tvcvtph2ps\t%@, xmm0\n", Dh];
            [self storeF:Dh into:res slot:slot out:out];
            return;
            }
        NSString* Sc = [self fsrcFor:ops[0] fn:fn slot:slot out:out];
        NSString* Dc = [self fdstFor:res clobbering:nil as:nil];
        [out appendFormat:@"\tcvtss2sd\t%@, %@\n", Dc, Sc];
        [self storeF:Dc into:res slot:slot out:out];
        return;
        }
    // f64 → f32
    case XTIROpFpTrunc:
        {
        if (!res || ops.count < 1)
            return;
        // f32 to an f16 pattern (a U16): vcvtps2ph, rounding to nearest even
        // (immediate 0). As the port.
        if (res.type.kind == XTIRTypeKindU16)
            {
            NSString* Sh = [self fsrcFor:ops[0] fn:fn slot:slot out:out];
            [out appendFormat:@"\tvcvtps2ph\txmm0, %@, 0\n\tvmovd\teax, xmm0\n", Sh];
            [self store:'a' into:res slot:slot out:out];
            return;
            }
        NSString* Sc = [self fsrcFor:ops[0] fn:fn slot:slot out:out];
        NSString* Dc = [self fdstFor:res clobbering:nil as:nil];
        [out appendFormat:@"\tcvtsd2ss\t%@, %@\n", Dc, Sc];
        [self storeF:Dc into:res slot:slot out:out];
        return;
        }
    case XTIROpFCmp:
        {
        // ucomisd sets CF/ZF like an unsigned compare. seta/setae are the
        // ORDERED >/>= (NaN → false); LT/LE swap operands to reuse them.
        if (!res || ops.count < 2)
            return;
        XTIRValue* lv = ops[0].kind == XTIROperandKindUse ? fn.values[@(ops[0].valueId)] : nil;
        BOOL d = lv && lv.type.kind == XTIRTypeKindF64;
        uint8_t p = in.predicate;
        BOOL swap = (p == XTIRFCmpOLT || p == XTIRFCmpOLE);
        [self loadF:ops[swap ? 1 : 0] into:@"xmm0" fn:fn slot:slot out:out];
        [self loadF:ops[swap ? 0 : 1] into:@"xmm1" fn:fn slot:slot out:out];
        [out appendFormat:@"\tucomi%@\txmm0, xmm1\n", d ? @"sd" : @"ss"];
        // An unordered compare (a NaN operand) sets ZF, PF and CF together,
        // so ZF alone reads as "equal". == also needs PF clear, and != is
        // true when PF is set (bug 526). seta/setae already need CF clear.
        if (p == XTIRFCmpOEQ)
            [out appendString:@"\tsete\tal\n\tsetnp\tcl\n\tand\tal, cl\n"];
        else if (p == XTIRFCmpONE)
            [out appendString:@"\tsetne\tal\n\tsetp\tcl\n\tor\tal, cl\n"];
        else
            [out appendFormat:@"\t%@\tal\n", (p == XTIRFCmpOGE || p == XTIRFCmpOLE) ? @"setae" : @"seta"];
        [out appendString:@"\tmovzx\teax, al\n"];
        [self store:'a' into:res slot:slot out:out];
        return;
        }

    // Width casts: load src, the destination width view writes the slot. movzx/
    // movsx widen a narrow source; a same/narrowing cast is just a re-store.
    case XTIROpZExt:
        if (res && sZxIdx[@(res.valueId)])
            return; // read as a folded index's source (sZxIdx)
        if (res && ops.count >= 1)
            {
            // A 32-bit value from one GPR home to another: a 32-bit mov clears
            // the upper half by itself (not `mov eax, src; mov dst, rax`, which
            // every u32 array index paid).
            NSString* rh = sHome[@(res.valueId)];
            NSString* sh = ops[0].kind == XTIROperandKindUse ? sHome[@(ops[0].valueId)] : nil;
            if (rh && ![self isXmmHome:rh] && sh && ![self isXmmHome:sh] &&
                [self widthOf:fn.values[@(ops[0].valueId)]] == 4)
                {
                [out appendFormat:@"\tmov\t%@, %@\n", [self regView:rh width:4], [self regView:sh width:4]];
                return;
                }
            [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out]; // home-aware zero-extend
            [self store:'a' into:res slot:slot out:out];
            }
        return;
    case XTIROpSExt:
        if (res && ops.count >= 1)
            {
            NSUInteger dw = [self widthOf:res];
            [self loadExt:ops[0]
                     into:'a'
                   signed:YES
                    width:(dw < 4 ? 4 : dw)
                       fn:fn
                     slot:slot
                      out:out]; // home-aware sign-extend
            [self store:'a' into:res slot:slot out:out];
            }
        return;
    case XTIROpTrunc:
    case XTIROpCopy:
    case XTIROpBitcast:
        if (res && ops.count >= 1)
            {
            // A 32- or 64-bit integer from one GPR home to another is one
            // move, not through eax (#1292); the 32-bit move zero-extends, as
            // the store through eax did. As the port's emitPlainCast.
            NSString* dh = sHome[@(res.valueId)];
            NSString* sh = ops[0].kind == XTIROperandKindUse ? sHome[@(ops[0].valueId)] : nil;
            NSUInteger gw = [self widthOf:res];
            if (dh && sh && ![self isXmmHome:dh] && ![self isXmmHome:sh] && gw >= 4 &&
                !(res.type && [self isFloatKind:res.type.kind]))
                {
                NSUInteger vw = gw >= 8 ? 8 : 4;
                if (!(vw == 8 && [dh isEqualToString:sh]))
                    [out appendFormat:@"\tmov\t%@, %@\n", [self regView:dh width:vw], [self regView:sh width:vw]];
                return;
                }
            [self load:ops[0] into:'a' fn:fn slot:slot out:out];
            [self store:'a' into:res slot:slot out:out];
            }
        return;

    case XTIROpIntToPtr:
        // An integer becomes a full 64-bit pointer (bug 360): a signed source
        // is sign-extended, an unsigned one zero-extended.
        if (res && ops.count >= 1)
            {
            [self loadIndex:ops[0] into:'a' fn:fn slot:slot out:out];
            [self store:'a' into:res slot:slot out:out];
            }
        return;
    case XTIROpPtrToInt:
        // Reinterpret — zero-extend so a width change leaves no stale high bits.
        if (res && ops.count >= 1)
            {
            [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
            [self store:'a' into:res slot:slot out:out];
            }
        return;

    // Binary integer ops: lhs→rax, rhs→rcx, op, store rax. Width from result.
    case XTIROpAdd:
    case XTIROpSub:
    case XTIROpMul:
    case XTIROpAnd:
    case XTIROpOr:
    case XTIROpXor:
        {
        if (!res || ops.count < 2)
            return;
        NSUInteger w = [self widthOf:res];
        if (w < 4)
            w = 4;
        NSString* mn = op == XTIROpAdd ? @"add" : op == XTIROpSub ? @"sub"
                                              : op == XTIROpAnd   ? @"and"
                                              : op == XTIROpOr    ? @"or"
                                              : op == XTIROpXor   ? @"xor"
                                                                  : @"imul";
        // imul accepts an immediate ONLY in its 3-operand form (`imul dst,src,imm`);
        // the 2-operand form the two-address path below emits cannot. Take a
        // constant multiplier here → one `imul dst, <src>, imm`.
        //
        // The immediate is an imm32, SIGN-EXTENDED to 64 — there is no
        // imul r64, r/m64, imm64. A wider multiplier silently lost its
        // top 32 bits here: `x * 0x100000001B3` (the FNV-1a 64 prime)
        // became `x * 0x1B3`, and every 64-bit content hash blewit
        // computed on x86_64 disagreed with arm64 (spike/
        // xtc_mul64_imm_bug.xc). Wide constants fall through to the
        // general path, whose srcOperand already stages them in a
        // register (mov r64, imm64 exists; imul r64, r64 does too).
        if (op == XTIROpMul && ops[1].kind == XTIROperandKindImmI && !(w == 8 && ((long long)ops[1].intValue > INT32_MAX || (long long)ops[1].intValue < INT32_MIN)))
            {
            NSString* rh = sHome[@(res.valueId)];
            NSString* dst = rh ? [self regView:rh width:w] : [self reg:'a' width:w];
            if (ops[0].kind == XTIROperandKindUse)
                {
                NSString* src = [self srcOperand:ops[0] width:w resReg:@"" fn:fn slot:slot out:out];
                [out appendFormat:@"\timul\t%@, %@, %lld\n", dst, src, (long long)ops[1].intValue];
                }
            // const*const (rare — normally already constant-folded)
            else
                {
                [self movOperand:ops[0] intoReg:dst width:w fn:fn slot:slot out:out];
                [out appendFormat:@"\timul\t%@, %@, %lld\n", dst, dst, (long long)ops[1].intValue];
                }
            if (!rh)
                [self store:'a' into:res slot:slot out:out];
            return;
            }
        NSString* resHome = sHome[@(res.valueId)];
        // Two-address form when the result is homed (i32/u32/ptr): compute
        // directly in the result register instead of round-tripping scratch.
        // `res = k <op> o`; for a commutative op we keep whichever operand
        // already sits in resR (or swap) so the produce-into is a no-op.
        if (resHome && (w == 4 || w == 8))
            {
            NSString* resR = [self regView:resHome width:w];
            BOOL commut = (op != XTIROpSub);
            XTIROperand *keep = ops[0], *other = ops[1];
            // Only a USE has a home. An immediate's operand shares the id
            // field with its value, so `#1` read as "value %1" here — and
            // whenever %1 happened to be homed in the result register the
            // immediate was kept and the real operand staged out, three
            // instructions where the port's one `add ebx, 1` is right
            // (bug 090's residue: Array$add, Stdio$_emitU32, …).
            if (commut && ops[1].kind == XTIROperandKindUse && [sHome[@(ops[1].valueId)] isEqualToString:resHome])
                {
                keep = ops[1];
                other = ops[0];
                }
            BOOL keepInRes = (keep.kind == XTIROperandKindUse && [sHome[@(keep.valueId)] isEqualToString:resHome]);
            // Stage `other` FIRST (into rcx if it currently lives in resR) so
            // producing `keep` into resR can't clobber it.
            NSString* os = [self srcOperand:other width:w resReg:resR fn:fn slot:slot out:out];
            if (!keepInRes)
                [self movOperand:keep intoReg:resR width:w fn:fn slot:slot out:out];
            [out appendFormat:@"\t%@\t%@, %@\n", mn, resR, os];
            return;
            }
        [self load:ops[0] into:'a' fn:fn slot:slot out:out];
        [self load:ops[1] into:'c' fn:fn slot:slot out:out];
        NSString *a = [self reg:'a' width:w], *c = [self reg:'c' width:w];
        [out appendFormat:@"\t%@\t%@, %@\n", mn, a, c];
        [self store:'a' into:res slot:slot out:out];
        return;
        }
    case XTIROpShl:
    case XTIROpLShr:
    case XTIROpAShr:
        {
        if (!res || ops.count < 2)
            return;
        NSUInteger w = [self widthOf:res];
        if (w < 4)
            w = 4;
        // Extend the operand to the full shift width first: a right shift pulls
        // the high bits down, so a narrow value loaded with stale high bits gives
        // garbage. AShr needs sign-extension (arithmetic), LShr/Shl zero.
        [self loadExt:ops[0] into:'a' signed:(op == XTIROpAShr) width:w fn:fn slot:slot out:out];
        NSString* mn = op == XTIROpShl ? @"shl" : op == XTIROpLShr ? @"shr"
                                                                   : @"sar";
        // constant count → immediate shift
        if (ops[1].kind == XTIROperandKindImmI)
            {
            long long cnt = ops[1].intValue & (w == 8 ? 63 : 31); // CPU masks cl the same way
            [out appendFormat:@"\t%@\t%@, %lld\n", mn, [self reg:'a' width:w], cnt];
            }
        else
            {
            [self load:ops[1] into:'c' fn:fn slot:slot out:out]; // shift count in cl
            [out appendFormat:@"\t%@\t%@, cl\n", mn, [self reg:'a' width:w]];
            }
        [self store:'a' into:res slot:slot out:out];
        return;
        }
    case XTIROpNeg:
    case XTIROpNot:
        if (res && ops.count >= 1)
            {
            NSUInteger w = [self widthOf:res];
            if (w < 4)
                w = 4;
            [self load:ops[0] into:'a' fn:fn slot:slot out:out];
            [out appendFormat:@"\t%@\t%@\n", op == XTIROpNeg ? @"neg" : @"not", [self reg:'a' width:w]];
            [self store:'a' into:res slot:slot out:out];
            }
        return;

    case XTIROpUDiv:
    case XTIROpURem:
    case XTIROpSDiv:
    case XTIROpSRem:
        {
        // x86 division: dividend in (e/r)ax, divisor in (e/r)cx; quotient → ax,
        // remainder → dx. Signed uses cdq/cqo + idiv; unsigned zeroes edx + div.
        if (!res || ops.count < 2)
            return;
        BOOL sgned = (op == XTIROpSDiv || op == XTIROpSRem);
        BOOL rem = (op == XTIROpURem || op == XTIROpSRem);
        NSUInteger w = [self widthOf:res];
        if (w < 4)
            w = 4;
        // Constant divisor → magic reciprocal multiply (mul/imul high half + a
        // couple of shifts), avoiding the ~20-40 cycle div/idiv. Every xtc integer
        // type is <=32-bit, so the dividend is extended to 32 and a W=32 magic
        // serves all widths. (Hacker's Delight §10-3/§10-9, same as arm64.)
        int64_t dC = 0;
        // 64 bits (#309): mul/imul by a 64-bit magic leave the high half in
        // rdx. As the port's emitMagicUnsigned64/emitMagicSigned64.
        if (w == 8 && [self x86ConstDivisor:ops[1] fn:fn out:&dC])
            {
            uint64_t ad = dC < 0 ? 0 - (uint64_t)dC : (uint64_t)dC;
            BOOL nonPow2 = (ad >= 2) && ((ad & (ad - 1)) != 0);
            if (nonPow2 && (sgned || dC > 0))
                {
                if (!sgned)
                    {
                    uint64_t M;
                    int aa, s;
                    xtMagicU64((uint64_t)dC, &M, &aa, &s);
                    [self loadExt:ops[0] into:'a' signed:NO width:8 fn:fn slot:slot out:out];
                    [out appendFormat:@"\tmovabs\trcx, %llu\n", (unsigned long long)M];
                    [out appendString:@"\tmul\trcx\n"];
                    if (aa == 0)
                        {
                        if (s > 0)
                            [out appendFormat:@"\tshr\trdx, %d\n", s];
                        }
                    else
                        {
                        [self loadExt:ops[0] into:'a' signed:NO width:8 fn:fn slot:slot out:out];
                        [out appendString:@"\tsub\trax, rdx\n"];
                        [out appendString:@"\tshr\trax, 1\n"];
                        [out appendString:@"\tadd\trdx, rax\n"];
                        if (s > 1)
                            [out appendFormat:@"\tshr\trdx, %d\n", s - 1];
                        }
                    }
                else
                    {
                    int64_t Ms;
                    int s;
                    xtMagicS64(dC, &Ms, &s);
                    [self loadExt:ops[0] into:'a' signed:YES width:8 fn:fn slot:slot out:out];
                    [out appendFormat:@"\tmovabs\trcx, %lld\n", (long long)Ms];
                    [out appendString:@"\timul\trcx\n"];
                    if (dC > 0 && Ms < 0)
                        {
                        [self loadExt:ops[0] into:'a' signed:YES width:8 fn:fn slot:slot out:out];
                        [out appendString:@"\tadd\trdx, rax\n"];
                        }
                    if (dC < 0 && Ms > 0)
                        {
                        [self loadExt:ops[0] into:'a' signed:YES width:8 fn:fn slot:slot out:out];
                        [out appendString:@"\tsub\trdx, rax\n"];
                        }
                    if (s > 0)
                        [out appendFormat:@"\tsar\trdx, %d\n", s];
                    [out appendString:@"\tmov\trax, rdx\n"];
                    [out appendString:@"\tshr\trax, 63\n"];
                    [out appendString:@"\tadd\trdx, rax\n"];
                    }
                if (rem)
                    {
                    if (dC >= INT32_MIN && dC <= INT32_MAX)
                        [out appendFormat:@"\timul\trcx, rdx, %lld\n", (long long)dC];
                    else
                        {
                        [out appendFormat:@"\tmovabs\trcx, %lld\n", (long long)dC];
                        [out appendString:@"\timul\trcx, rdx\n"];
                        }
                    [self loadExt:ops[0] into:'a' signed:sgned width:8 fn:fn slot:slot out:out];
                    [out appendString:@"\tsub\trax, rcx\n"];
                    [self store:'a' into:res slot:slot out:out];
                    }
                else
                    [self store:'d' into:res slot:slot out:out];
                return;
                }
            }
        if (w == 4 && [self x86ConstDivisor:ops[1] fn:fn out:&dC])
            {
            uint64_t ad = (uint64_t)(dC < 0 ? -dC : dC);
            BOOL nonPow2 = (ad >= 2) && ((ad & (ad - 1)) != 0);
            if (!sgned && nonPow2)
                {
                uint64_t ud = (uint64_t)(uint32_t)dC, M;
                int aa, s;
                xtMagicU(ud, 32, &M, &aa, &s);
                [self loadExt:ops[0] into:'a' signed:NO width:4 fn:fn slot:slot out:out];
                [out appendFormat:@"\tmov\tecx, %u\n", (uint32_t)M];
                [out appendString:@"\tmul\tecx\n"]; // edx = mulhu(x,M) = t
                if (aa == 0)
                    {
                    if (s > 0)
                        [out appendFormat:@"\tshr\tedx, %d\n", s];
                    }
                // t + ((x-t)>>1), >> (s-1)
                else
                    {
                    [self loadExt:ops[0] into:'a' signed:NO width:4 fn:fn slot:slot out:out];
                    [out appendString:@"\tsub\teax, edx\n"];
                    [out appendString:@"\tshr\teax, 1\n"];
                    [out appendString:@"\tadd\tedx, eax\n"];
                    if (s > 1)
                        [out appendFormat:@"\tshr\tedx, %d\n", s - 1];
                    }
                // r = x - q*d
                if (rem)
                    {
                    [out appendFormat:@"\timul\tecx, edx, %d\n", (int32_t)dC];
                    [self loadExt:ops[0] into:'a' signed:NO width:4 fn:fn slot:slot out:out];
                    [out appendString:@"\tsub\teax, ecx\n"];
                    [self store:'a' into:res slot:slot out:out];
                    }
                else
                    {
                    [self store:'d' into:res slot:slot out:out];
                    }
                return;
                }
            if (sgned && nonPow2)
                {
                int64_t Ms;
                int s;
                xtMagicS(dC, 32, &Ms, &s);
                [self loadExt:ops[0] into:'a' signed:YES width:4 fn:fn slot:slot out:out];
                [out appendFormat:@"\tmov\tecx, %u\n", (uint32_t)Ms];
                [out appendString:@"\timul\tecx\n"]; // edx = mulhs(x,M) = q0
                if (dC > 0 && Ms < 0)
                    {
                    [self loadExt:ops[0] into:'a' signed:YES width:4 fn:fn slot:slot out:out];
                    [out appendString:@"\tadd\tedx, eax\n"];
                    }
                if (dC < 0 && Ms > 0)
                    {
                    [self loadExt:ops[0] into:'a' signed:YES width:4 fn:fn slot:slot out:out];
                    [out appendString:@"\tsub\tedx, eax\n"];
                    }
                if (s > 0)
                    [out appendFormat:@"\tsar\tedx, %d\n", s];
                [out appendString:@"\tmov\teax, edx\n"]; // + sign bit: q0 + (q0>>u31)
                [out appendString:@"\tshr\teax, 31\n"];
                [out appendString:@"\tadd\tedx, eax\n"];
                if (rem)
                    {
                    [out appendFormat:@"\timul\tecx, edx, %d\n", (int32_t)dC];
                    [self loadExt:ops[0] into:'a' signed:YES width:4 fn:fn slot:slot out:out];
                    [out appendString:@"\tsub\teax, ecx\n"];
                    [self store:'a' into:res slot:slot out:out];
                    }
                else
                    {
                    [self store:'d' into:res slot:slot out:out];
                    }
                return;
                }
            }
        [self loadExt:ops[0] into:'a' signed:sgned width:w fn:fn slot:slot out:out];
        [self loadExt:ops[1] into:'c' signed:sgned width:w fn:fn slot:slot out:out];
        // The most negative value divided by -1 wraps (quotient = dividend,
        // remainder 0), where idiv would trap: a divisor of -1 negates
        // instead. A constant divisor other than -1 needs no check. As the
        // port's emitDivRem.
        int64_t cv = 0;
        BOOL isConst = sgned && [self x86ConstDivisor:ops[1] fn:fn out:&cv];
        if (isConst && w == 4)
            cv = (int32_t)cv;
        NSString* ra = [self reg:'a' width:w];
        NSString* rc = [self reg:'c' width:w];
        if (isConst && cv == -1)
            {
            if (rem)
                [out appendString:@"\txor\tedx, edx\n"];
            else
                [out appendFormat:@"\tneg\t%@\n", ra];
            [self store:(rem ? 'd' : 'a') into:res slot:slot out:out];
            return;
            }
        BOOL guard = sgned && !isConst;
        NSUInteger lbl = 0;
        if (guard)
            {
            lbl = sArcLabel++;
            [out appendFormat:@"\tcmp\t%@, -1\n\tjne\t.L_sdiv_%lu\n", rc, (unsigned long)lbl];
            if (rem)
                [out appendString:@"\txor\tedx, edx\n"];
            else
                [out appendFormat:@"\tneg\t%@\n", ra];
            [out appendFormat:@"\tjmp\t.L_sdivd_%lu\n.L_sdiv_%lu:\n", (unsigned long)lbl, (unsigned long)lbl];
            }
        if (sgned)
            [out appendFormat:@"\t%@\n", w == 8 ? @"cqo" : @"cdq"];
        else
            [out appendString:@"\txor\tedx, edx\n"];
        [out appendFormat:@"\t%@\t%@\n", sgned ? @"idiv" : @"div", rc];
        if (guard)
            [out appendFormat:@".L_sdivd_%lu:\n", (unsigned long)lbl];
        [self store:(rem ? 'd' : 'a') into:res slot:slot out:out];
        return;
        }
    case XTIROpICmp:
        {
        if (!res || ops.count < 2)
            return;
        // Fused into a Select: the compare is re-issued at the cmov so the
        // flags reach it directly. Nothing to emit here.
        if (sSelSkip && sSelSkip[@(res.valueId)])
            return;
        uint8_t p = in.predicate;
        BOOL sg = (p == XTIRICmpSLT || p == XTIRICmpSLE || p == XTIRICmpSGT || p == XTIRICmpSGE);
        XTIRValue* l = ops[0].kind == XTIROperandKindUse ? fn.values[@(ops[0].valueId)] : nil;
        XTIRValue* r = ops[1].kind == XTIROperandKindUse ? fn.values[@(ops[1].valueId)] : nil;
        NSUInteger wl = l ? [self widthOf:l] : 4, wr = r ? [self widthOf:r] : 4;
        NSUInteger w = (wl > wr ? wl : wr);
        if (w < 4)
            w = 4;
        // A left operand already in a GPR home at the compare's width is
        // compared where it sits (no `mov eax, home` first).
        NSString* A = [self reg:'a' width:w];
        NSString* h0 = l ? sHome[@(ops[0].valueId)] : nil;
        if (h0 && ![self isXmmHome:h0] && [self widthOf:l] == w)
            A = [self regView:h0 width:w];
        else
            [self loadExt:ops[0] into:'a' signed:sg width:w fn:fn slot:slot out:out];
        // FOLD A CONSTANT RIGHT-HAND SIDE. x86 has `cmp r32, imm32` and
        // `cmp r64, imm32` (sign-extended) and nothing was using either: every
        // comparison against a literal cost an extra `mov` into rcx first, in
        // every loop guard in every program. arm64 folds the same operand into
        // `cmp w10, #1, lsl #12` from the same IR, which already carries it as
        // an immediate (`ICmp ULT, %71, #8192:U32`).
        //
        // A 64-bit compare takes only a sign-extendable imm32, so a wider
        // literal still goes through the register.
        BOOL folded = NO;
        if (ops[1].kind == XTIROperandKindImmI)
            {
            long long k = (long long)ops[1].intValue;
            // A narrow left operand was loaded zero-extended for an equality
            // or unsigned test and sign-extended for a signed one: the
            // immediate is extended the same way from that width. `b == -5`
            // with b an i16 compared movzx'd 0xfffb against -5 and was never
            // true (2026-10-31, once the IR folded `-5` to a constant).
            if (wl < 4)
                {
                unsigned bits = (unsigned)wl * 8;
                long long mask = (1LL << bits) - 1;
                long long u = k & mask;
                k = (sg && u >= (1LL << (bits - 1))) ? u - (1LL << bits) : u;
                }
            BOOL fits = (w <= 4) || (k >= INT32_MIN && k <= INT32_MAX);
            if (fits)
                {
                // ...and against ZERO, `test r, r` sets the same flags in one
                // byte less and with no immediate at all. Only for equality and
                // the unsigned predicates: `test` clears CF and OF, so the
                // SIGNED less/greater tests would read the wrong flags.
                BOOL zeroOK = (k == 0) &&
                              (p == XTIRICmpEQ || p == XTIRICmpNE ||
                               p == XTIRICmpULT || p == XTIRICmpUGE);
                if (zeroOK)
                    {
                    [out appendFormat:@"\ttest\t%@, %@\n", A, A];
                    folded = YES;
                    }
                else
                    {
                    // Print a 32-bit immediate in its SIGNED reading. The bit
                    // pattern is what a 32-bit compare tests, and `cmp eax, -1`
                    // takes the sign-extended imm8 encoding (83 /7 ib, three
                    // bytes) where `cmp eax, 4294967295` takes imm32 (3d id,
                    // five). The assembler already has both forms; it chooses
                    // by whether the printed value fits a signed byte, so the
                    // spelling decides the encoding. clang emits the short one
                    // and vocab-diff flagged the difference.
                    long long pk = (w == 4) ? (long long)(int32_t)k : k;
                    [out appendFormat:@"\tcmp\t%@, %lld\n", A, pk];
                    folded = YES;
                    }
                }
            }
        if (!folded)
            {
            [self loadExt:ops[1] into:'c' signed:sg width:w fn:fn slot:slot out:out];
            [out appendFormat:@"\tcmp\t%@, %@\n", A, [self reg:'c' width:w]];
            }
        // Fused into the block's CondBranch: leave the flags set and let the
        // terminator branch on the predicate — no boolean materialisation.
        if (sFusedCmp && [sFusedCmp containsObject:@(res.valueId)])
            return;
        // Into a GPR home directly: a one-byte boolean home is only ever read
        // at its own width, so setcc alone is the whole store.
        NSString* rhm = sHome[@(res.valueId)];
        if (rhm && ![self isXmmHome:rhm] && [self widthOf:res] == 1)
            {
            [out appendFormat:@"\t%@\t%@\n", [self setccForICmp:p], [self regView:rhm width:1]];
            return;
            }
        [out appendFormat:@"\t%@\tal\n\tmovzx\teax, al\n", [self setccForICmp:p]];
        [self store:'a' into:res slot:slot out:out];
        return;
        }
    case XTIROpSelect:
        {
        // cond ? trueVal : falseVal — branchless cmov.
        if (!res || ops.count < 3)
            return;
        if (res.type && [self isFloatKind:res.type.kind])
            {
            if (fn.constantTime)
                [self emitSelectFCt:in fn:fn slot:slot out:out];
            else
                [self emitSelectF:in fn:fn slot:slot out:out];
            return;
            }
        NSUInteger w = [self widthOf:res];
        if (w < 4)
            w = 4;
        [self load:ops[1] into:'a' fn:fn slot:slot out:out];   // true → rax
        [self load:ops[2] into:'d' fn:fn slot:slot out:out];   // false → rdx
        // The condition is an ICmp used only here: re-issue its compare now
        // (rax/rdx already hold the two values, rcx is free) and let the cmov
        // read the flags. Take the FALSE value when the predicate does not hold.
        XTIRInsn* scmp = sSelCmp ? sSelCmp[@(res.valueId)] : nil;
        if (scmp && ops[0].kind == XTIROperandKindUse && sSelSkip &&
            sSelSkip[@(ops[0].valueId)])
            {
            [self emitSelCompare:scmp fn:fn slot:slot out:out];
            [out appendFormat:@"\t%@\t%@, %@\n", [self cmovForNegatedICmp:scmp.predicate],
                              [self reg:'a' width:w], [self reg:'d' width:w]];
            [self store:'a' into:res slot:slot out:out];
            return;
            }
        [self loadZX:ops[0] into:'c' fn:fn slot:slot out:out]; // cond → rcx (zero-extended)
        NSUInteger cw = [self condWidth:ops[0] fn:fn];
        [out appendFormat:@"\ttest\t%@, %@\n", [self reg:'c' width:cw], [self reg:'c' width:cw]];
        [out appendFormat:@"\tcmove\t%@, %@\n", [self reg:'a' width:(w < 4 ? 4 : w)], [self reg:'d' width:(w < 4 ? 4 : w)]];
        [self store:'a' into:res slot:slot out:out];
        return;
        }

    // %v:Vec <- [ptr] (128-bit unaligned)
    case XTIROpVLoad:
        {
        if (!res || ops.count < 1 || !sVec[@(res.valueId)])
            return;
        // A folded address is the memory operand itself.
        XTIRInsn* vea = ops[0].kind == XTIROperandKindUse ? sFold[@(ops[0].valueId)] : nil;
        NSString* memop;
        NSString* ph = ops[0].kind == XTIROperandKindUse ? sHome[@(ops[0].valueId)] : nil;
        if (vea)
            memop = [self foldedMemOp:vea fn:fn slot:slot out:out];
        else if (ph && ![self isXmmHome:ph])
            memop = [NSString stringWithFormat:@"[%@]", [self regView:ph width:8]]; // a homed pointer, as it is
        else
            {
            [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out]; // rax = pointer
            memop = @"[rax]";
            }
        BOOL flt = res.type.pointeeType && [self isFloatKind:res.type.pointeeType.kind];
        BOOL W = [sVec[@(res.valueId)] hasPrefix:@"ymm"];
        if ([sVec[@(res.valueId)] hasPrefix:@"zmm"])
            {
            // EVEX moves name their element size; an unmasked one ignores it.
            [out appendFormat:@"\t%@\t%@, zmmword ptr %@\n", flt ? @"vmovups" : @"vmovdqu32",
                              sVec[@(res.valueId)], memop];
            return;
            }
        [out appendFormat:@"\t%@%@\t%@, %@%@\n", W ? @"v" : @"", flt ? @"movups" : @"movdqu",
                          sVec[@(res.valueId)], W ? @"ymmword ptr " : @"", memop];
        return;
        }
    // [ptr] <- %v:Vec
    case XTIROpVStore:
        {
        if (ops.count < 2 || ops[1].kind != XTIROperandKindUse || !sVec[@(ops[1].valueId)])
            return;
        XTIRValue* vv = fn.values[@(ops[1].valueId)];
        BOOL flt = vv.type.pointeeType && [self isFloatKind:vv.type.pointeeType.kind];
        XTIRInsn* vea = ops[0].kind == XTIROperandKindUse ? sFold[@(ops[0].valueId)] : nil;
        NSString* memop;
        NSString* ph = ops[0].kind == XTIROperandKindUse ? sHome[@(ops[0].valueId)] : nil;
        if (vea)
            memop = [self foldedMemOp:vea fn:fn slot:slot out:out];
        else if (ph && ![self isXmmHome:ph])
            memop = [NSString stringWithFormat:@"[%@]", [self regView:ph width:8]]; // a homed pointer, as it is
        else
            {
            [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out]; // rax = pointer
            memop = @"[rax]";
            }
        BOOL W = [sVec[@(ops[1].valueId)] hasPrefix:@"ymm"];
        if ([sVec[@(ops[1].valueId)] hasPrefix:@"zmm"])
            {
            [out appendFormat:@"\t%@\tzmmword ptr %@, %@\n", flt ? @"vmovups" : @"vmovdqu32",
                              memop, sVec[@(ops[1].valueId)]];
            return;
            }
        [out appendFormat:@"\t%@%@\t%@%@, %@\n", W ? @"v" : @"", flt ? @"movups" : @"movdqu",
                          W ? @"ymmword ptr " : @"", memop, sVec[@(ops[1].valueId)]];
        return;
        }
    // %v:Vec <- broadcast(scalar)
    case XTIROpVSplat:
        {
        if (!res || ops.count < 1 || !sVec[@(res.valueId)])
            return;
        NSString* d = sVec[@(res.valueId)];
        XTIRType* lane = res.type.pointeeType;
        // 256- and 512-bit: the scalar into the register's low lane, then a
        // broadcast to the whole of it.
        if ([d hasPrefix:@"ymm"] || [d hasPrefix:@"zmm"])
            {
            NSString* x = [@"x" stringByAppendingString:[d substringFromIndex:1]];
            // zmm16-31 have no xmm name the assemblers take: stage the scalar
            // in the emission scratch instead.
            if ([d substringFromIndex:3].intValue >= 16)
                x = @"xmm1";
            XTIRInsn* sld = ops[0].kind == XTIROperandKindUse ? sFold[@(ops[0].valueId)] : nil;
            if (sld && sld.opcode == XTIROpLoad)
                {
                // The elided Load's memory operand: its own folded address, a
                // homed pointer, or the pointer in rax.
                NSString* memop = [self loadMemOp:sld fn:fn slot:slot out:out];
                NSString* bc = (lane && lane.kind == XTIRTypeKindF64) ? @"vbroadcastsd"
                             : (lane && lane.kind == XTIRTypeKindF32) ? @"vbroadcastss"
                             : (lane && lane.byteWidth == 8) ? @"vpbroadcastq" : @"vpbroadcastd";
                [out appendFormat:@"\t%@\t%@, %@ ptr %@\n", bc, d, (lane && lane.byteWidth == 8) ? @"qword" : @"dword", memop];
                return;
                }
            // A scalar that lives in a stack slot is broadcast straight from
            // it: one `vpbroadcastd zmm, dword ptr [rbp-N]` where a load into
            // a GPR, a zeroing, a movd and a register broadcast were four,
            // and a dependency chain, in the hot loop (md5_mask's per-prefix
            // words, #30). Only a lane no wider than the value: its low bytes
            // are the lane's value. The port's emitVSplat.
            XTIRValue* sv = ops[0].kind == XTIROperandKindUse ? fn.values[@(ops[0].valueId)] : nil;
            NSNumber* ss = ops[0].kind == XTIROperandKindUse ? slot[@(ops[0].valueId)] : nil;
            NSUInteger sbw = lane ? lane.byteWidth : 4;
            if (sv && ss && !sHome[@(ops[0].valueId)] && (sbw == 4 || sbw == 8) && [self widthOf:sv] >= sbw)
                {
                NSString* bc = (lane && lane.kind == XTIRTypeKindF64) ? @"vbroadcastsd"
                             : (lane && lane.kind == XTIRTypeKindF32) ? @"vbroadcastss"
                             : sbw == 8 ? @"vpbroadcastq" : @"vpbroadcastd";
                [out appendFormat:@"\t%@\t%@, %@ ptr [rbp-%@]\n", bc, d, sbw == 8 ? @"qword" : @"dword", ss];
                return;
                }
            if (lane && lane.kind == XTIRTypeKindF64)
                {
                [self loadF:ops[0] into:x fn:fn slot:slot out:out];
                [out appendFormat:@"\tvbroadcastsd\t%@, %@\n", d, x];
                }
            else if (lane && lane.kind == XTIRTypeKindF32)
                {
                [self loadF:ops[0] into:x fn:fn slot:slot out:out];
                [out appendFormat:@"\tvbroadcastss\t%@, %@\n", d, x];
                }
            else
                {
                [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
                // Zero the register first (a VEX zeroing idiom, which the CPU
                // resolves at rename): a legacy-SSE movd keeps the upper 128
                // bits, so on its own it waits for whatever last wrote the
                // whole ymm register, and in an unrolled loop that chains
                // every iteration to the one before (bug 613).
                [out appendFormat:@"\tvpxor\t%@, %@, %@\n\tmovd\t%@, eax\n", x, x, x, x];
                NSUInteger lw = lane ? lane.byteWidth : 4;
                NSString* bc = lw == 1 ? @"vpbroadcastb" : lw == 2 ? @"vpbroadcastw"
                             : lw == 8 ? @"vpbroadcastq" : @"vpbroadcastd";
                [out appendFormat:@"\t%@\t%@, %@\n", bc, d, x];
                }
            return;
            }
        // f64 ×2
        if (lane && lane.kind == XTIRTypeKindF64)
            {
            [self loadF:ops[0] into:d fn:fn slot:slot out:out];
            [out appendFormat:@"\tunpcklpd\t%@, %@\n", d, d];
            }
        // f32 ×4
        else if (lane && lane.kind == XTIRTypeKindF32)
            {
            [self loadF:ops[0] into:d fn:fn slot:slot out:out];
            [out appendFormat:@"\tshufps\t%@, %@, 0\n", d, d];
            }
        // integer lanes (via GP)
        else
            {
            [self loadZX:ops[0] into:'a' fn:fn slot:slot out:out];
            [out appendFormat:@"\tmovd\t%@, eax\n", d];
            NSUInteger lw = lane ? lane.byteWidth : 4;
            if (lw == 2)
                {
                // 16-bit lanes: a dword pshufd would splat the scalar as
                // [c,0,c,0,…] across the 8 word lanes (zeroing the odd ones).
                // Broadcast the low word to all 8 lanes instead.
                [out appendFormat:@"\tpshuflw\t%@, %@, 0\n\tpshufd\t%@, %@, 0\n", d, d, d, d];
                }
            else if (lw == 1)
                {
                // 8-bit lanes: broadcast the low byte to all 16 lanes.
                [out appendFormat:@"\tpunpcklbw\t%@, %@\n\tpshuflw\t%@, %@, 0\n"
                                  @"\tpshufd\t%@, %@, 0\n",
                                  d, d, d, d, d, d];
                }
            // 32-bit lanes ×4
            else
                {
                [out appendFormat:@"\tpshufd\t%@, %@, 0\n", d, d];
                }
            }
        return;
        }
    case XTIROpVAdd:
    case XTIROpVSub:
    case XTIROpVMul:
    case XTIROpVDiv:
    case XTIROpVAnd:
    case XTIROpVOr:
    case XTIROpVXor:
    case XTIROpVMax:
    case XTIROpVMin:
        {
        if (!res || ops.count < 2 || ops[0].kind != XTIROperandKindUse || ops[1].kind != XTIROperandKindUse)
            return;
        // A folded VLoad is the memory operand (fold step (d)); in operand 0
        // only of a commutative op, so the two swap.
        XTIROperand* o0 = ops[0];
        XTIROperand* o1 = ops[1];
        XTIRInsn* vl = sFold[@(o1.valueId)].opcode == XTIROpVLoad ? sFold[@(o1.valueId)] : nil;
        if (!vl && sFold[@(o0.valueId)].opcode == XTIROpVLoad)
            {
            vl = sFold[@(o0.valueId)];
            o0 = ops[1];
            o1 = ops[0];
            }
        NSString *d = sVec[@(res.valueId)], *a = sVec[@(o0.valueId)], *b = vl ? @"" : sVec[@(o1.valueId)];
        if (!d || !a || !b)
            return;
        XTIRType* lane = res.type.pointeeType;
        NSString* mn = [self sseMnemForVecOp:op lane:lane];
        if (!mn)
            return;
        if (vl && ([d hasPrefix:@"ymm"] || [d hasPrefix:@"zmm"]))
            {
            NSArray<XTIROperand*>* vops = vl.operands;
            XTIRInsn* vea = vops[0].kind == XTIROperandKindUse ? sFold[@(vops[0].valueId)] : nil;
            NSString* ph = vops[0].kind == XTIROperandKindUse ? sHome[@(vops[0].valueId)] : nil;
            NSString* memop;
            if (vea)
                memop = [self foldedMemOp:vea fn:fn slot:slot out:out];
            else if (ph && ![self isXmmHome:ph])
                memop = [NSString stringWithFormat:@"[%@]", [self regView:ph width:8]];
            else
                {
                [self loadZX:vops[0] into:'a' fn:fn slot:slot out:out];
                memop = @"[rax]";
                }
            BOOL z = [d hasPrefix:@"zmm"];
            if (z && ([mn isEqualToString:@"pand"] || [mn isEqualToString:@"por"] || [mn isEqualToString:@"pxor"]))
                mn = [mn stringByAppendingString:@"d"];
            [out appendFormat:@"\tv%@\t%@, %@, %@%@\n", mn, d, a, z ? @"zmmword ptr " : @"ymmword ptr ", memop];
            return;
            }
        BOOL flt = lane && [self isFloatKind:lane.kind];
        // 256-bit: the VEX three-operand form, which keeps both sources.
        if ([d hasPrefix:@"ymm"])
            {
            [out appendFormat:@"\tv%@\t%@, %@, %@\n", mn, d, a, b];
            return;
            }
        // 512-bit: EVEX, the same three operands. The integer logic ops name
        // their element size there (vpandd), and have no other spelling.
        if ([d hasPrefix:@"zmm"])
            {
            if ([mn isEqualToString:@"pand"] || [mn isEqualToString:@"por"] || [mn isEqualToString:@"pxor"])
                mn = [mn stringByAppendingString:@"d"];
            [out appendFormat:@"\tv%@\t%@, %@, %@\n", mn, d, a, b];
            return;
            }
        NSString* mov = flt ? @"movaps" : @"movdqa";
        // DIV and SUB are NOT commutative: only `d == a` may skip the copy
        // (`d = d op b` is `a op b`), and `d == b` must not be folded the
        // other way round.
        // A float lane keeps its operands in order: with NaNs SSE returns the
        // destination's (add, mul) or the second source (max, min), so a swap
        // made the result depend on register allocation (#767). Integer lanes
        // commute exactly.
        BOOL commut = (op != XTIROpVSub && op != XTIROpVDiv) && !flt;
        if ([d isEqualToString:a])
            [out appendFormat:@"\t%@\t%@, %@\n", mn, d, b];
        else if (commut && [d isEqualToString:b])
            [out appendFormat:@"\t%@\t%@, %@\n", mn, d, a];
        else if ([d isEqualToString:b])
            {
            // d holds b, which the copy of a would overwrite: computed in the
            // xmm0 scratch instead.
            [out appendFormat:@"\t%@\txmm0, %@\n", mov, a];
            [out appendFormat:@"\t%@\txmm0, %@\n", mn, b];
            [out appendFormat:@"\t%@\t%@, xmm0\n", mov, d];
            }
        else
            {
            [out appendFormat:@"\t%@\t%@, %@\n", mov, d, a];
            [out appendFormat:@"\t%@\t%@, %@\n", mn, d, b];
            }
        return;
        }
    // Lane-wise FLOAT square root, one source (`sqrtps d, a` / `vsqrtps d, a`).
    case XTIROpVSqrt:
        {
        if (!res || ops.count < 1 || ops[0].kind != XTIROperandKindUse)
            return;
        NSString *d = sVec[@(res.valueId)], *a = sVec[@(ops[0].valueId)];
        if (!d || !a)
            return;
        XTIRType* lane = res.type.pointeeType;
        if (!lane || ![self isFloatKind:lane.kind])
            return;
        NSString* mn = [self sseMnemForVecOp:op lane:lane];
        if (!mn)
            return;
        if ([d hasPrefix:@"ymm"] || [d hasPrefix:@"zmm"])
            {
            [out appendFormat:@"\tv%@\t%@, %@\n", mn, d, a];
            return;
            }
        [out appendFormat:@"\t%@\t%@, %@\n", mn, d, a];
        return;
        }
    // The HIGH half of a 32x32 lane product. SSE2 gives only pmuludq, which
    // multiplies the EVEN lanes (0 and 2) into two 64-bit results, so the four
    // high halves take two products and a re-interleave:
    //
    //   r0 = a0*b0, a2*b2             (64-bit; the high halves are dwords 1, 3)
    //   r1 = a1*b1, a3*b3             (pshufd 0xF5 moves lanes 1 and 3 down)
    //   shufps 0xDD gathers the odd dwords <h0,h2,h1,h3>, pshufd 0xD8 orders them.
    //
    // Taking the odd dwords is what makes the two psrlq of the first form
    // unneeded, and a splat `b` (a constant divisor's magic number, every
    // lane the same) is its own odd-lane shuffle: 5 instructions where there
    // were 8 (int_muldiv, 2026-11-01). The operand order matters for
    // aliasing: `a` is dead once both products have read it, and `b` is read
    // into the DESTINATION last, so d may alias either input.
    case XTIROpVMulHi:
        {
        if (!res || ops.count < 2 || ops[0].kind != XTIROperandKindUse || ops[1].kind != XTIROperandKindUse)
            return;
        NSString *d = sVec[@(res.valueId)], *a = sVec[@(ops[0].valueId)], *b = sVec[@(ops[1].valueId)];
        if (!d || !a || !b)
            return;
        BOOL bSplat = [sSplatVec containsObject:@(ops[1].valueId)];
        if ([d hasPrefix:@"ymm"] || [d hasPrefix:@"zmm"])
            {
            // The same sequence in VEX.256 or EVEX.512: pmuludq / pshufd /
            // shufps all work within each 128-bit lane, which is exactly the
            // per-pair shape. Register 0 and 1 at the same width are scratch.
            NSString* w = [d substringToIndex:1];
            [out appendFormat:@"\tvpmuludq\t%@mm0, %@, %@\n", w, a, b];
            [out appendFormat:@"\tvpshufd\t%@mm1, %@, 0xF5\n", w, a];
            if (bSplat)
                [out appendFormat:@"\tvpmuludq\t%@mm1, %@mm1, %@\n", w, w, b];
            else
                {
                [out appendFormat:@"\tvpshufd\t%@, %@, 0xF5\n", d, b];
                [out appendFormat:@"\tvpmuludq\t%@mm1, %@mm1, %@\n", w, w, d];
                }
            // The merge. AVX2: the even products' high halves shifted down to
            // the even dwords, the odd ones already in the odd dwords, and one
            // immediate blend, no shuffle. AVX-512 has no immediate dword
            // blend, and a masked one measured little better than the two
            // shuffles; one two-table permute is what clang emits, and was
            // 11.7% faster on int_muldiv's loop on Zen 5 (107.4 ms -> 94.9).
            // Its lane order is a constant, loaded into d: both products are
            // in scratch by then, so d may alias a or b. As the port.
            if ([d hasPrefix:@"zmm"])
                {
                sNeedMulHiIdx = YES;
                [out appendFormat:@"\tvmovdqu32\t%@, zmmword ptr [rip + __xc_vmulhi_idx]\n", d];
                [out appendFormat:@"\tvpermi2d\t%@, zmm0, zmm1\n", d];
                return;
                }
            [out appendString:@"\tvpsrlq\tymm0, ymm0, 32\n"];
            [out appendFormat:@"\tvpblendd\t%@, ymm0, ymm1, 0xAA\n", d];
            return;
            }
        [out appendFormat:@"\tmovdqa\txmm0, %@\n", a];
        [out appendFormat:@"\tpmuludq\txmm0, %@\n", b];
        [out appendFormat:@"\tpshufd\txmm1, %@, 0xF5\n", a];
        if (bSplat)
            [out appendFormat:@"\tpmuludq\txmm1, %@\n", b];
        else
            {
            [out appendFormat:@"\tpshufd\t%@, %@, 0xF5\n", d, b];
            [out appendFormat:@"\tpmuludq\txmm1, %@\n", d];
            }
        [out appendFormat:@"\tmovdqa\t%@, xmm0\n", d];
        [out appendFormat:@"\tshufps\t%@, xmm1, 0xDD\n", d];
        [out appendFormat:@"\tpshufd\t%@, %@, 0xD8\n", d, d];
        return;
        }
    // Lane-wise logical shift right by a CONSTANT. SSE2 spells this
    // psrlw/psrld/psrlq by lane width, all two-address and all taking the count
    // as an 8-bit immediate — there is no lane-wise variable shift below AVX2,
    // and the IR never asks for one.
    case XTIROpVLShr:
        {
        if (!res || ops.count < 2 || ops[0].kind != XTIROperandKindUse)
            return;
        NSString *d = sVec[@(res.valueId)], *a = sVec[@(ops[0].valueId)];
        if (!d || !a)
            return;
        XTIRType* lane = res.type.pointeeType;
        NSUInteger lw = lane ? [self fieldWidth:lane] : 4;
        NSString* mn = lw == 2 ? @"psrlw" : lw == 8 ? @"psrlq" : @"psrld";
        if (lw != 2 && lw != 4 && lw != 8)
            return; // no byte-lane shift in SSE
        if ([d hasPrefix:@"ymm"] || [d hasPrefix:@"zmm"])
            {
            [out appendFormat:@"\tv%@\t%@, %@, %lld\n", mn, d, a, (long long)ops[1].intValue];
            return;
            }
        if (![d isEqualToString:a])
            [out appendFormat:@"\tmovdqa\t%@, %@\n", d, a];
        [out appendFormat:@"\t%@\t%@, %lld\n", mn, d, (long long)ops[1].intValue];
        return;
        }
    // Lane-wise shift left by a constant: psllw/pslld/psllq by lane width, as
    // VLShr.
    case XTIROpVShl:
        {
        if (!res || ops.count < 2 || ops[0].kind != XTIROperandKindUse)
            return;
        NSString *d = sVec[@(res.valueId)], *a = sVec[@(ops[0].valueId)];
        if (!d || !a)
            return;
        XTIRType* lane = res.type.pointeeType;
        NSUInteger lw = lane ? [self fieldWidth:lane] : 4;
        NSString* mn = lw == 2 ? @"psllw" : lw == 8 ? @"psllq" : @"pslld";
        if (lw != 2 && lw != 4 && lw != 8)
            return; // no byte-lane shift in SSE
        if ([d hasPrefix:@"ymm"] || [d hasPrefix:@"zmm"])
            {
            [out appendFormat:@"\tv%@\t%@, %@, %lld\n", mn, d, a, (long long)ops[1].intValue];
            return;
            }
        if (![d isEqualToString:a])
            [out appendFormat:@"\tmovdqa\t%@, %@\n", d, a];
        [out appendFormat:@"\t%@\t%@, %lld\n", mn, d, (long long)ops[1].intValue];
        return;
        }
    // Lane-wise bitwise not: all ones in register 0 (emission scratch) at the
    // destination's width, xored in. EVEX has no all-ones compare into a
    // vector, so a 512-bit one comes from vpternlogd.
    case XTIROpVNot:
        {
        if (!res || ops.count < 1 || ops[0].kind != XTIROperandKindUse)
            return;
        NSString *d = sVec[@(res.valueId)], *a = sVec[@(ops[0].valueId)];
        if (!d || !a)
            return;
        if ([d hasPrefix:@"zmm"])
            {
            [out appendString:@"\tvpternlogd\tzmm0, zmm0, zmm0, 0xFF\n"];
            [out appendFormat:@"\tvpxord\t%@, %@, zmm0\n", d, a];
            return;
            }
        if ([d hasPrefix:@"ymm"])
            {
            [out appendString:@"\tvpcmpeqd\tymm0, ymm0, ymm0\n"];
            [out appendFormat:@"\tvpxor\t%@, %@, ymm0\n", d, a];
            return;
            }
        [out appendString:@"\tpcmpeqd\txmm0, xmm0\n"];
        if (![d isEqualToString:a])
            [out appendFormat:@"\tmovdqa\t%@, %@\n", d, a];
        [out appendFormat:@"\tpxor\t%@, xmm0\n", d];
        return;
        }
    // scalar <- horizontal add of 4 i32 lanes
    case XTIROpVReduceAdd:
        {
        if (!res || ops.count < 1 || ops[0].kind != XTIROperandKindUse || !sVec[@(ops[0].valueId)])
            return;
        NSString* v = sVec[@(ops[0].valueId)];
        // FLOAT lanes (an nbody-style reduction): fold to xmm with FP adds,
        // then a shuffle/sq 4-lane add. The result is lane 0 of the destination
        // float home. `v` is only ever READ (the mask scratch is xmm0), so d may
        // alias it.
        if (res.type.kind == XTIRTypeKindF32 || res.type.kind == XTIRTypeKindF64)
            {
            BOOL dq = res.type.kind == XTIRTypeKindF64;
            NSString* add = dq ? @"addpd" : @"addps";
            NSString* shf = dq ? @"shufpd" : @"shufps";
            if ([v hasPrefix:@"zmm"])
                {
                NSString* y = [@"y" stringByAppendingString:[v substringFromIndex:1]];
                [out appendFormat:@"\tvextractf64x4\tymm0, %@, 1\n\tv%@\t%@, %@, ymm0\n", v, add, y, y];
                v = y;
                }
            if ([v hasPrefix:@"ymm"])
                {
                NSString* x = [@"x" stringByAppendingString:[v substringFromIndex:1]];
                [out appendFormat:@"\tvextractf128\txmm0, %@, 1\n\tv%@\t%@, %@, xmm0\n", v, add, x, x];
                v = x;
                }
            NSString* Dq = [self fdstFor:res clobbering:nil as:nil];
            // Pair the lanes EXACTLY as arm64's `faddp` does — (l0+l1)+(l2+l3) —
            // so the two back ends round identically. `nbody` counts bodies
            // with a positive force and a handful sit within rounding of zero,
            // so a different pairing gave a different checksum on one machine;
            // matching the order keeps Mac and Linux in agreement. Two scratch
            // registers: `fdstFor` may place the destination in xmm0 itself.
            if (dq)
                {
                [out appendFormat:@"\tmovaps\txmm1, %@\n", v];
                [out appendFormat:@"\tshufpd\txmm1, xmm1, 0x1\n"];
                [out appendFormat:@"\t%@\txmm1, %@\n", add, v];
                [out appendFormat:@"\tmovaps\t%@, xmm1\n", Dq];
                }
            else
                {
                [out appendFormat:@"\tmovaps\txmm1, %@\n", v];
                [out appendFormat:@"\tshufps\txmm1, xmm1, 0xB1\n"];
                [out appendFormat:@"\t%@\txmm1, %@\n", add, v];
                [out appendFormat:@"\tmovaps\txmm0, xmm1\n"];
                [out appendFormat:@"\tshufps\txmm0, xmm0, 0x4E\n"];
                [out appendFormat:@"\t%@\txmm0, xmm1\n", add];
                [out appendFormat:@"\tmovaps\t%@, xmm0\n", Dq];
                }
            [self storeF:Dq into:res slot:slot out:out];
            return;
            }
        // From a ymm or zmm: VEX throughout (a legacy phaddd merges with the
        // live upper halves; the port explains).
        BOOL vex = [v hasPrefix:@"zmm"] || [v hasPrefix:@"ymm"];
        if ([v hasPrefix:@"zmm"])
            {
            // Fold the high 256 bits onto the low, then the 256-bit fold below.
            NSString* y = [@"y" stringByAppendingString:[v substringFromIndex:1]];
            [out appendFormat:@"\tvextracti64x4\tymm0, %@, 1\n\tvpaddd\t%@, %@, ymm0\n", v, y, y];
            v = y;
            }
        if ([v hasPrefix:@"ymm"])
            {
            // Fold the high 128 bits onto the low, then the 4-lane fold below.
            NSString* x = [@"x" stringByAppendingString:[v substringFromIndex:1]];
            [out appendFormat:@"\tvextracti128\txmm0, %@, 1\n\tvpaddd\t%@, %@, xmm0\n", v, x, x];
            v = x;
            }
        if (vex)
            {
            [out appendFormat:@"\tvpshufd\txmm0, %@, 0x4E\n\tvpaddd\t%@, %@, xmm0\n", v, v, v];
            [out appendFormat:@"\tvpshufd\txmm0, %@, 0xB1\n\tvpaddd\t%@, %@, xmm0\n", v, v, v];
            }
        else
            [out appendFormat:@"\tphaddd\t%@, %@\n\tphaddd\t%@, %@\n", v, v, v, v];
        [out appendFormat:@"\tmovd\teax, %@\n", v];
        [self store:'a' into:res slot:slot out:out];
        return;
        }
    case XTIROpVReduceMax:
    // horizontal max/min of 4 i32 lanes
    case XTIROpVReduceMin:
        {
        if (!res || ops.count < 1 || ops[0].kind != XTIROperandKindUse || !sVec[@(ops[0].valueId)])
            return;
        NSString* v = sVec[@(ops[0].valueId)];
        BOOL sgn = XTIRTypeKindIsSigned(res.type.kind);
        NSString* mn = (op == XTIROpVReduceMax) ? (sgn ? @"pmaxsd" : @"pmaxud") : (sgn ? @"pminsd" : @"pminud");
        BOOL vex = [v hasPrefix:@"zmm"] || [v hasPrefix:@"ymm"];
        if ([v hasPrefix:@"zmm"])
            {
            NSString* y = [@"y" stringByAppendingString:[v substringFromIndex:1]];
            [out appendFormat:@"\tvextracti64x4\tymm0, %@, 1\n\tv%@\t%@, %@, ymm0\n", v, mn, y, y];
            v = y;
            }
        if ([v hasPrefix:@"ymm"])
            {
            NSString* x = [@"x" stringByAppendingString:[v substringFromIndex:1]];
            [out appendFormat:@"\tvextracti128\txmm0, %@, 1\n\tv%@\t%@, %@, xmm0\n", v, mn, x, x];
            v = x;
            }
        // fold [3210]→pairwise via two shuffles (xmm0 is a free scratch here).
        if (vex)
            {
            [out appendFormat:@"\tvpshufd\txmm0, %@, 0x4E\n\tv%@\t%@, %@, xmm0\n", v, mn, v, v];
            [out appendFormat:@"\tvpshufd\txmm0, %@, 0xB1\n\tv%@\t%@, %@, xmm0\n", v, mn, v, v];
            }
        else
            {
            [out appendFormat:@"\tpshufd\txmm0, %@, 0x4E\n\t%@\t%@, xmm0\n", v, mn, v];
            [out appendFormat:@"\tpshufd\txmm0, %@, 0xB1\n\t%@\t%@, xmm0\n", v, mn, v];
            }
        [out appendFormat:@"\tmovd\teax, %@\n", v];
        [self store:'a' into:res slot:slot out:out];
        return;
        }
    // %v <- a lane rotate left by a constant (32-bit lanes): vprold at 64
    // bytes, shifts and an or below that (the port explains).
    case XTIROpVRotl:
        {
        if (!res || ops.count < 2 || ops[0].kind != XTIROperandKindUse || ops[1].kind != XTIROperandKindImmI)
            return;
        NSString *d = sVec[@(res.valueId)], *a = sVec[@(ops[0].valueId)];
        if (!d || !a || res.type.pointeeType.byteWidth != 4)
            return;
        long long c = ops[1].intValue;
        if ([d hasPrefix:@"zmm"])
            [out appendFormat:@"\tvprold\t%@, %@, %lld\n", d, a, c];
        else if ([d hasPrefix:@"ymm"])
            [out appendFormat:@"\tvpslld\tymm0, %@, %lld\n\tvpsrld\tymm1, %@, %lld\n\tvpor\t%@, ymm0, ymm1\n",
                              a, c, a, 32 - c, d];
        else
            [out appendFormat:@"\tmovdqa\txmm0, %@\n\tpslld\txmm0, %lld\n\tmovdqa\txmm1, %@\n\tpsrld\txmm1, %lld\n\tpor\txmm0, xmm1\n\tmovdqa\t%@, xmm0\n",
                              a, c, a, 32 - c, d];
        return;
        }
    // %v <- m ? a : b, bitwise: one vpternlogd at 64 bytes, its immediate by
    // which operand d already is; and/andn/or below that (the port explains).
    case XTIROpVBsl:
        {
        if (!res || ops.count < 3 || ops[0].kind != XTIROperandKindUse || ops[1].kind != XTIROperandKindUse
            || ops[2].kind != XTIROperandKindUse)
            return;
        NSString *d = sVec[@(res.valueId)], *m = sVec[@(ops[0].valueId)], *a = sVec[@(ops[1].valueId)],
                 *b = sVec[@(ops[2].valueId)];
        if (!d || !m || !a || !b)
            return;
        if ([d hasPrefix:@"zmm"])
            {
            if ([d isEqualToString:m])
                [out appendFormat:@"\tvpternlogd\t%@, %@, %@, 202\n", d, a, b];
            else if ([d isEqualToString:a])
                [out appendFormat:@"\tvpternlogd\t%@, %@, %@, 226\n", d, m, b];
            else if ([d isEqualToString:b])
                [out appendFormat:@"\tvpternlogd\t%@, %@, %@, 184\n", d, m, a];
            else
                [out appendFormat:@"\tvmovdqa64\t%@, %@\n\tvpternlogd\t%@, %@, %@, 202\n", d, m, d, a, b];
            return;
            }
        if ([d hasPrefix:@"ymm"])
            {
            [out appendFormat:@"\tvpandn\tymm0, %@, %@\n\tvpand\tymm1, %@, %@\n\tvpor\t%@, ymm0, ymm1\n", m, b, m, a, d];
            return;
            }
        [out appendFormat:@"\tmovdqa\txmm0, %@\n\tpandn\txmm0, %@\n\tmovdqa\txmm1, %@\n\tpand\txmm1, %@\n\tpor\txmm0, xmm1\n\tmovdqa\t%@, xmm0\n",
                          m, b, m, a, d];
        return;
        }
    // %v:Vec(I32) <- lane-wise float compare → 0/-1 mask: cmpps's predicate
    // immediate (0 eq, 1 lt, 2 le), `>` and `>=` as `<` and `<=` swapped
    // round, since SSE has no ordered gt/ge. At 64 bytes the compare writes an
    // opmask and vpmovm2d widens it back.
    case XTIROpVFCmp:
        {
        if (!res || ops.count < 2 || ops[0].kind != XTIROperandKindUse || ops[1].kind != XTIROperandKindUse)
            return;
        NSString *d = sVec[@(res.valueId)], *a = sVec[@(ops[0].valueId)], *b = sVec[@(ops[1].valueId)];
        if (!d || !a || !b)
            return;
        unsigned pr = 0;
        BOOL swap = NO;
        switch (in.predicate)
            {
        case XTIRFCmpOEQ:
            pr = 0;
            break;
        case XTIRFCmpOLT:
            pr = 1;
            break;
        case XTIRFCmpOLE:
            pr = 2;
            break;
        case XTIRFCmpOGT:
            pr = 1;
            swap = YES;
            break;
        case XTIRFCmpOGE:
            pr = 2;
            swap = YES;
            break;
        default:
            // No vcmpps predicate is wired for it (ONE needs an ordered test as
            // well). It emitted nothing, leaving the mask unwritten.
            fprintf(stderr, "xcc-cg-x86_64: error: unsupported: VFCmp predicate %d\n",
                    (int)in.predicate);
            exit(1);
            }
        NSString *lhs = swap ? b : a, *rhs = swap ? a : b;
        if ([d hasPrefix:@"zmm"])
            {
            [out appendFormat:@"\tvcmpps\tk1, %@, %@, %u\n\tvpmovm2d\t%@, k1\n", lhs, rhs, pr, d];
            return;
            }
        if ([d hasPrefix:@"ymm"])
            {
            [out appendFormat:@"\tvcmpps\t%@, %@, %@, %u\n", d, lhs, rhs, pr];
            return;
            }
        if ([d isEqualToString:lhs])
            [out appendFormat:@"\tcmpps\t%@, %@, %u\n", d, rhs, pr];
        else if ([d isEqualToString:rhs])
            [out appendFormat:@"\tmovdqa\txmm0, %@\n\tcmpps\txmm0, %@, %u\n\tmovdqa\t%@, xmm0\n", lhs, rhs, pr, d];
        else
            [out appendFormat:@"\tmovdqa\t%@, %@\n\tcmpps\t%@, %@, %u\n", d, lhs, d, rhs, pr];
        return;
        }
    // %v:Vec(F32) <- signed 32-bit lanes to float ones
    case XTIROpVSIToFp:
        {
        if (!res || ops.count < 1 || ops[0].kind != XTIROperandKindUse)
            return;
        NSString *d = sVec[@(res.valueId)], *a = sVec[@(ops[0].valueId)];
        if (!d || !a)
            return;
        if ([d hasPrefix:@"ymm"] || [d hasPrefix:@"zmm"])
            [out appendFormat:@"\tvcvtdq2ps\t%@, %@\n", d, a];
        else
            [out appendFormat:@"\tcvtdq2ps\t%@, %@\n", d, a];
        return;
        }
    // %v:Vec(I32) <- float lanes to signed 32-bit ones, truncating (#27)
    case XTIROpVFpToSI:
        {
        if (!res || ops.count < 1 || ops[0].kind != XTIROperandKindUse)
            return;
        NSString *d = sVec[@(res.valueId)], *a = sVec[@(ops[0].valueId)];
        if (!d || !a)
            return;
        if ([d hasPrefix:@"ymm"] || [d hasPrefix:@"zmm"])
            [out appendFormat:@"\tvcvttps2dq\t%@, %@\n", d, a];
        else
            [out appendFormat:@"\tcvttps2dq\t%@, %@\n", d, a];
        return;
        }
    // The 16-bit floats' lanes (float sizes P1): eight halves in an xmm beside
    // the eight 32-bit lanes in a ymm (the vectoriser makes them in 32-byte
    // code only). F16C converts; vpmovzxwd widens; a narrow is vpackusdw of
    // the two halves of the ymm (each lane is below 2^16, so the saturation
    // never acts). xmm0 is the emission scratch. As the port.
    case XTIROpVFpExt:
    case XTIROpVFpTrunc:
    case XTIROpVWiden:
    case XTIROpVNarrow:
        {
        if (!res || ops.count < 1 || ops[0].kind != XTIROperandKindUse)
            return;
        NSString *d = sVec[@(res.valueId)], *a = sVec[@(ops[0].valueId)];
        if (!d || !a)
            return;
        if (op == XTIROpVFpExt)
            [out appendFormat:@"\tvcvtph2ps\t%@, %@\n", d, a];
        else if (op == XTIROpVFpTrunc)
            [out appendFormat:@"\tvcvtps2ph\t%@, %@, 0\n", d, a];
        else if (op == XTIROpVWiden)
            {
            [out appendFormat:@"\tvpmovzxwd\t%@, %@\n", d, a];
            int64_t sh = ops.count > 1 ? ops[1].intValue : 0;
            if (sh)
                [out appendFormat:@"\tvpslld\t%@, %@, %lld\n", d, d, (long long)sh];
            }
        else
            {
            NSString* ax = [@"x" stringByAppendingString:[a substringFromIndex:1]];
            [out appendFormat:@"\tvextracti128\txmm0, %@, 1\n\tvpackusdw\t%@, %@, xmm0\n", a, d, ax];
            }
        return;
        }
    // %v:Vec <- lane-wise compare → 0/-1 mask (i32 lanes)
    case XTIROpVICmp:
        {
        if (!res || ops.count < 2 || ops[0].kind != XTIROperandKindUse || ops[1].kind != XTIROperandKindUse)
            return;
        NSString *d = sVec[@(res.valueId)], *a = sVec[@(ops[0].valueId)], *b = sVec[@(ops[1].valueId)];
        if (!d || !a || !b)
            return;
        BOOL useEq = NO, swap = NO, invert = NO, uns = NO;
        switch (in.predicate)
            {
        case XTIRICmpSGT:
            break;
        case XTIRICmpSLT:
            swap = YES;
            break;
        case XTIRICmpSGE:
            swap = YES;
            invert = YES;
            break;
        case XTIRICmpSLE:
            invert = YES;
            break;
        case XTIRICmpUGT:
            uns = YES;
            break;
        case XTIRICmpULT:
            uns = YES;
            swap = YES;
            break;
        case XTIRICmpUGE:
            uns = YES;
            swap = YES;
            invert = YES;
            break;
        case XTIRICmpULE:
            uns = YES;
            invert = YES;
            break;
        case XTIRICmpEQ:
            useEq = YES;
            break;
        case XTIRICmpNE:
            useEq = YES;
            invert = YES;
            break;
        default:
            return;
            }
        NSString *lhs = swap ? b : a, *rhs = swap ? a : b;
        // The compare must be taken at the LANE width. Every mnemonic here used
        // to be the `d` (32-bit) form whatever the lanes were, so a vector of
        // BYTES was compared four at a time as one dword and a match needed all
        // four to coincide: `if (buf[i] == 44) n++` counted 0 instead of 64,
        // silently, in string_scan. Every other vector op in this back end picks
        // its width through vecMnemonic; this one did not.
        XTIRType* lane = res.type ? res.type.pointeeType : nil;
        NSUInteger lw = lane ? [self fieldWidth:lane] : 4;
        if (lw != 1 && lw != 2 && lw != 4)
            return;         // 64-bit lanes need SSE4.2 pcmpgtq; not emitted today
        NSString* sfx = lw == 1 ? @"b" : lw == 2 ? @"w" : @"d";
        if ([d hasPrefix:@"zmm"])
            {
            // EVEX compares take the predicate and the signedness directly and
            // write an opmask; vpmovm2* turns it back into the 0/-1 lanes the
            // rest of the code expects. Predicates: 0 eq, 1 lt, 2 le, 4 ne,
            // 5 nlt (ge), 6 nle (gt).
            int pr = 0;
            BOOL un = NO;
            switch (in.predicate)
                {
            case XTIRICmpEQ: pr = 0; break;
            case XTIRICmpNE: pr = 4; break;
            case XTIRICmpSLT: pr = 1; break;
            case XTIRICmpSLE: pr = 2; break;
            case XTIRICmpSGE: pr = 5; break;
            case XTIRICmpSGT: pr = 6; break;
            case XTIRICmpULT: pr = 1; un = YES; break;
            case XTIRICmpULE: pr = 2; un = YES; break;
            case XTIRICmpUGE: pr = 5; un = YES; break;
            case XTIRICmpUGT: pr = 6; un = YES; break;
            default: return;
                }
            [out appendFormat:@"\tvpcmp%@%@\tk1, %@, %@, %d\n\tvpmovm2%@\t%@, k1\n",
                              un ? @"u" : @"", sfx, a, b, pr, sfx, d];
            return;
            }
        if ([d hasPrefix:@"ymm"])
            {
            // VEX.256: three-operand, so no copies; ymm0/ymm1 are the scratch.
            if (uns && !useEq)
                {
                if (lw == 1)
                    [out appendString:@"\tvpcmpeqd\tymm1, ymm1, ymm1\n\tvpabsb\tymm1, ymm1\n\tvpsllw\tymm1, ymm1, 7\n"];
                else if (lw == 2)
                    [out appendString:@"\tvpcmpeqd\tymm1, ymm1, ymm1\n\tvpsllw\tymm1, ymm1, 15\n"];
                else
                    [out appendString:@"\tvpcmpeqd\tymm1, ymm1, ymm1\n\tvpslld\tymm1, ymm1, 31\n"];
                [out appendFormat:@"\tvpxor\tymm0, %@, ymm1\n\tvpxor\tymm1, %@, ymm1\n", rhs, lhs];
                [out appendFormat:@"\tvpcmpgt%@\t%@, ymm1, ymm0\n", sfx, d];
                }
            else
                [out appendFormat:@"\tv%@%@\t%@, %@, %@\n", useEq ? @"pcmpeq" : @"pcmpgt", sfx, d, lhs, rhs];
            if (invert)
                [out appendFormat:@"\tvpcmpeqd\tymm0, ymm0, ymm0\n\tvpxor\t%@, %@, ymm0\n", d, d];
            return;
            }
        if (uns && !useEq)
            {
            // Bias both by the lane's sign bit, so an unsigned order becomes a
            // signed one. All-ones shifted into place gives the mask: for BYTES
            // that needs 0x01 per byte first (pabsb of all-ones), because
            // shifting all-ones left by 7 in 16-bit units leaves 0xFF80, not
            // 0x8080.
            if (lw == 1)
                [out appendString:@"\tpcmpeqd\txmm1, xmm1\n\tpabsb\txmm1, xmm1\n\tpsllw\txmm1, 7\n"];
            else if (lw == 2)
                [out appendString:@"\tpcmpeqd\txmm1, xmm1\n\tpsllw\txmm1, 15\n"];
            else
                [out appendString:@"\tpcmpeqd\txmm1, xmm1\n\tpslld\txmm1, 31\n"];
            // The result may share rhs's register (a swapped predicate puts
            // the vector there), so rhs is read first when it does.
            if ([d isEqualToString:rhs] && ![d isEqualToString:lhs])
                {
                [out appendFormat:@"\tmovdqa\txmm0, %@\n\tpxor\txmm0, xmm1\n", rhs];
                [out appendFormat:@"\tmovdqa\t%@, %@\n\tpxor\t%@, xmm1\n", d, lhs, d];
                }
            else
                {
                [out appendFormat:@"\tmovdqa\t%@, %@\n\tpxor\t%@, xmm1\n", d, lhs, d];
                [out appendFormat:@"\tmovdqa\txmm0, %@\n\tpxor\txmm0, xmm1\n", rhs];
                }
            [out appendFormat:@"\tpcmpgt%@\t%@, xmm0\n", sfx, d];
            }
        else
            {
            NSString* cmp = [NSString stringWithFormat:@"%@%@",
                                                       useEq ? @"pcmpeq" : @"pcmpgt", sfx];
            if ([d isEqualToString:lhs])
                [out appendFormat:@"\t%@\t%@, %@\n", cmp, d, rhs];
            else if (useEq && [d isEqualToString:rhs])
                [out appendFormat:@"\t%@\t%@, %@\n", cmp, d, lhs];
            else if ([d isEqualToString:rhs])
                {
                // pcmpgt is not symmetric: rhs, in the result's register,
                // goes to xmm0 before lhs is copied over it.
                [out appendFormat:@"\tmovdqa\txmm0, %@\n\tmovdqa\t%@, %@\n", rhs, d, lhs];
                [out appendFormat:@"\t%@\t%@, xmm0\n", cmp, d];
                }
            else
                {
                [out appendFormat:@"\tmovdqa\t%@, %@\n", d, lhs];
                [out appendFormat:@"\t%@\t%@, %@\n", cmp, d, rhs];
                }
            }
        if (invert)
            [out appendFormat:@"\tpcmpeqd\txmm0, xmm0\n\tpxor\t%@, xmm0\n", d]; // ^ all-ones
        return;
        }
    // widen pairwise add: u8→u16 (pmaddubsw, which multiplies unsigned bytes),
    // u16→u32 as each dword's high half shifted down plus its low half
    // (pmaddwd multiplies signed words: a u16 of 0x8000 or more would add as
    // negative)
    case XTIROpVAddLP:
        {
        if (!res || ops.count < 1 || ops[0].kind != XTIROperandKindUse || !sVec[@(ops[0].valueId)] || !sVec[@(res.valueId)])
            return;
        NSString *d = sVec[@(res.valueId)], *a = sVec[@(ops[0].valueId)];
        XTIRType* inLane = fn.values[@(ops[0].valueId)].type.pointeeType;
        NSUInteger iw = inLane ? [self fieldWidth:inLane] : 2;
        // u16 lanes that are themselves sums of u8 pairs are at most 510, so
        // pmaddwd's signed multiply adds them exactly, in one instruction.
        BOOL exact = NO;
        if (iw != 1)
            {
            XTIRInsn* w = [self x86DefInsnFor:ops[0].valueId inFn:fn];
            XTIRType* wl = (w && w.opcode == XTIROpVAddLP && w.operands.count >= 1 && w.operands[0].kind == XTIROperandKindUse)
                ? fn.values[@(w.operands[0].valueId)].type.pointeeType : nil;
            exact = !(wl && [self fieldWidth:wl] == 1);
            }
        // 256 and 512 bits (bug 644): the VEX/EVEX three-operand forms, the +1
        // constant built in ymm0/zmm0 (all-ones: vpcmpeqd, or vpternlogd 0xff
        // for a zmm, which vpcmpeqd cannot write).
        if (exact && ([d hasPrefix:@"ymm"] || [d hasPrefix:@"zmm"]))
            {
            NSString* k = [d hasPrefix:@"zmm"] ? @"zmm0" : @"ymm0";
            [out appendFormat:@"\tvpsrld\t%@, %@, 16\n\tvpslld\t%@, %@, 16\n\tvpsrld\t%@, %@, 16\n\tvpaddd\t%@, %@, %@\n",
                              k, a, d, a, d, d, d, d, k];
            return;
            }
        if ([d hasPrefix:@"ymm"] || [d hasPrefix:@"zmm"])
            {
            BOOL z = [d hasPrefix:@"zmm"];
            NSString* k = z ? @"zmm0" : @"ymm0";
            // All-ones for a zmm: vpternlogd 0xff READS zmm0, and a Zen 5 does
            // not treat it as dependency-free, so every constant waited on the
            // last and the whole loop ran at the base level's speed. Zeroing
            // zmm0 first (vpxord, a rename-time idiom) cuts the chain.
            if (z)
                [out appendString:@"\tvpxord\tzmm0, zmm0, zmm0\n\tvpternlogd\tzmm0, zmm0, zmm0, 0xff\n"];
            else
                [out appendString:@"\tvpcmpeqd\tymm0, ymm0, ymm0\n"];
            if (iw == 1)
                [out appendFormat:@"\tvpabsb\t%@, %@\n", k, k];
            else
                [out appendFormat:@"\tvpsrlw\t%@, %@, 15\n", k, k];
            if (iw == 1)
                [out appendFormat:@"\tvpmaddubsw\t%@, %@, %@\n", d, a, k];
            else
                [out appendFormat:@"\tvpmaddwd\t%@, %@, %@\n", d, a, k];
            return;
            }
        if (exact)
            [out appendFormat:@"\tmovdqa\txmm0, %@\n\tpsrld\txmm0, 16\n", a];
        if (![d isEqualToString:a])
            [out appendFormat:@"\tmovdqa\t%@, %@\n", d, a];
        // u8 pairs → u16 : pmaddubsw with +1 bytes (xmm0)
        if (iw == 1)
            {
            [out appendString:@"\tpcmpeqd\txmm0, xmm0\n\tpabsb\txmm0, xmm0\n"]; // 0x01×16
            [out appendFormat:@"\tpmaddubsw\t%@, xmm0\n", d];
            }
        // u16 pairs → u32 : the low halves, plus the high ones in xmm0
        else if (exact)
            [out appendFormat:@"\tpslld\t%@, 16\n\tpsrld\t%@, 16\n\tpaddd\t%@, xmm0\n", d, d, d];
        // sums of u8 pairs (at most 510): pmaddwd with +1 words
        else
            {
            [out appendString:@"\tpcmpeqd\txmm0, xmm0\n\tpsrlw\txmm0, 15\n"];
            [out appendFormat:@"\tpmaddwd\t%@, xmm0\n", d];
            }
        return;
        }

    case XTIROpMemCopy:
        {
        // Operands: [dst, src, size, memInput] → memcpy(arg0, arg1, arg2).
        // Arg regs are never home registers (pool is rbx/r12-r15), so
        // materialising in order can't clobber an earlier arg.
        if (in.operands.count < 3)
            return;
        NSArray<NSString*>*ir = [self argRegs64], *ir32 = [self argRegs32];
        [self readArgOp:in.operands[0] into64:ir[0] into32:ir32[0] fn:fn slot:slot out:out];
        [self readArgOp:in.operands[1] into64:ir[1] into32:ir32[1] fn:fn slot:slot out:out];
        [self readArgOp:in.operands[2] into64:ir[2] into32:ir32[2] fn:fn slot:slot out:out];
        [self emitRTCall:@"memcpy" into:out];
        return;
        }
    case XTIROpMemSet:
        {
        // Operands: [dst, byte:U8, size, memInput] → memset(arg0, arg1, arg2).
        if (in.operands.count < 3)
            return;
        NSArray<NSString*>*mr = [self argRegs64], *mr32 = [self argRegs32];
        [self readArgOp:in.operands[0] into64:mr[0] into32:mr32[0] fn:fn slot:slot out:out];
        [self readArgOp:in.operands[1] into64:mr[1] into32:mr32[1] fn:fn slot:slot out:out];
        [self readArgOp:in.operands[2] into64:mr[2] into32:mr32[2] fn:fn slot:slot out:out];
        [self emitRTCall:@"memset" into:out];
        return;
        }

    case XTIROpAsm:
        {
        // `asm { … }` — the body is emitted verbatim, as on arm64. The
        // backend already suppresses register homing and address folding for
        // any function containing one (see `hasAsm`), so a body may refer to
        // locals by their fixed rbp-relative slots.
        XTIRConstantId cid = NSNotFound;
        for (XTIROperand* op2 in in.operands)
            if (op2.kind == XTIROperandKindConstAgg)
                {
                cid = op2.constantId;
                break;
                }
        if (cid == NSNotFound)
            return;
        XTIRConstant* c = [mod constantForId:cid];
        if (!c.stringBytes)
            return;
        NSString* text = [[NSString alloc] initWithData:c.stringBytes
                                               encoding:NSUTF8StringEncoding];
        if (!text)
            return;
        if ([text containsString:@"{{XTLOCAL:"])
            {
            NSRegularExpression* re =
                [NSRegularExpression regularExpressionWithPattern:@"\\{\\{XTLOCAL:(\\d+)\\}\\}"
                                                          options:0
                                                            error:NULL];
            NSMutableString* resolved = [text mutableCopy];
            for (NSTextCheckingResult* m in [[re matchesInString:text
                                                         options:0
                                                           range:NSMakeRange(0, text.length)]
                     reverseObjectEnumerator])
                {
                XTIRValueId vid = (XTIRValueId)[[text substringWithRange:[m rangeAtIndex:1]] integerValue];
                NSNumber* s = slot[@(vid)];
                // A bare `rbp` would put the user's asm on the saved frame
                // pointer. Only pinned locals and __self make markers, so this
                // guards against a compiler bug.
                if (!s)
                    {
                    fprintf(stderr, "xcc-cg-x86_64: error: unsupported: inline asm local with "
                                    "no slot in '%s'\n", fn.name.UTF8String);
                    exit(1);
                    }
                [resolved replaceCharactersInRange:m.range
                                        withString:s ? [NSString stringWithFormat:@"rbp-%ld",
                                                                                  (long)s.integerValue]
                                                     : @"rbp"];
                }
            text = resolved;
            }
        [out appendString:@"\t# inline asm\n"];
        // A `;` ends a statement (XTAsmStatements); the rest of its line is a comment.
        for (NSString* line in XTAsmStatements(text))
            {
            NSString* t = [line stringByTrimmingCharactersInSet:
                                    [NSCharacterSet whitespaceCharacterSet]];
            if (t.length)
                [out appendFormat:@"\t%@\n", t];
            }
        [out appendString:@"\t# end inline asm\n"];
        return;
        }

    default:
        [out appendFormat:@"\t# TODO insn op=%d\n", (int)op];
        return;
        }
    }

+ (NSString*)setccForICmp:(uint8_t)p
    {
    switch (p)
        {
    case XTIRICmpEQ:
        return @"sete";
    case XTIRICmpNE:
        return @"setne";
    case XTIRICmpSLT:
        return @"setl";
    case XTIRICmpSGT:
        return @"setg";
    case XTIRICmpSLE:
        return @"setle";
    case XTIRICmpSGE:
        return @"setge";
    case XTIRICmpULT:
        return @"setb";
    case XTIRICmpUGT:
        return @"seta";
    case XTIRICmpULE:
        return @"setbe";
    case XTIRICmpUGE:
        return @"setae";
        }
    return @"sete";
    }

// The flags of a Select-fused compare (sSelCmp): `cmp`/`test` of the ICmp's
// left side, or for the stand-in And of a fused `(x & m) == 0`, `test x, m`
// on x where it is homed. rcx is the scratch; rax/rdx may hold the arms.
+ (void)emitSelCompare:(XTIRInsn*)scmp fn:(XTIRFunction*)fn
                  slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                   out:(NSMutableString*)out
    {
    uint8_t sp = scmp.predicate;
    XTIRValue* sl = scmp.operands[0].kind == XTIROperandKindUse
                        ? fn.values[@(scmp.operands[0].valueId)] : nil;
    NSUInteger cw = sl ? [self widthOf:sl] : 4;
    if (cw < 4)
        cw = 4;
    if (scmp.opcode == XTIROpAnd)
        {
        long long m = (long long)scmp.operands[1].intValue;
        NSString* h = sl ? sHome[@(sl.valueId)] : nil;
        NSString* r;
        if (h && ![self isXmmHome:h])
            r = [self regView:h width:cw];
        else
            {
            [self loadZX:scmp.operands[0] into:'c' fn:fn slot:slot out:out];
            r = [self reg:'c' width:cw];
            }
        [out appendFormat:@"\ttest\t%@, %lld\n", r, m];
        return;
        }
    BOOL ssg = (sp == XTIRICmpSLT || sp == XTIRICmpSLE ||
                sp == XTIRICmpSGT || sp == XTIRICmpSGE);
    [self loadExt:scmp.operands[0] into:'c' signed:ssg width:cw fn:fn slot:slot out:out];
    long long k = (long long)scmp.operands[1].intValue;
    // The immediate extended as the narrow left side was (the plain ICmp's
    // case explains): range_init's `b4[0] != -2` on an i8 behind a cmov.
    NSUInteger nw = sl ? [self widthOf:sl] : 4;
    if (nw < 4)
        {
        unsigned bits = (unsigned)nw * 8;
        long long u = k & ((1LL << bits) - 1);
        k = (ssg && u >= (1LL << (bits - 1))) ? u - (1LL << bits) : u;
        }
    BOOL zeroOK = (k == 0) && (sp == XTIRICmpEQ || sp == XTIRICmpNE ||
                               sp == XTIRICmpULT || sp == XTIRICmpUGE);
    if (zeroOK)
        [out appendFormat:@"\ttest\t%@, %@\n", [self reg:'c' width:cw], [self reg:'c' width:cw]];
    else
        [out appendFormat:@"\tcmp\t%@, %lld\n", [self reg:'c' width:cw],
                          (cw == 4) ? (long long)(int32_t)k : k];
    }

// Conditional jump taken when the ICmp predicate is FALSE (the fused CondBranch
// jumps to its false target on the negated condition).
// A float cond ? a : b. There is no cmov for xmm, and staging both values
// through rax/rdx cost three movd and a cmov per select — perlin's grad spent
// 16 of them per octave. Instead: the false value into the destination, the
// compare, and a branch around moving the true value in (what LLVM emits for
// an integer condition on SSE).
// A float select in a `:constantTime` function: branchless (#1040, rule 1),
// both values through rdx and rax and the integer select's cmov. As the port.
+ (void)emitSelectFCt:(XTIRInsn*)in fn:(XTIRFunction*)fn
                 slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                  out:(NSMutableString*)out
    {
    XTIRValue* res = in.result;
    NSArray<XTIROperand*>* ops = in.operands;
    BOOL d64 = res.type.kind == XTIRTypeKindF64;
    NSUInteger w = d64 ? 8 : 4;
    NSString* mv = d64 ? @"movq" : @"movd";
    [self loadF:ops[1] into:@"xmm0" fn:fn slot:slot out:out];
    [out appendFormat:@"\t%@\t%@, xmm0\n", mv, [self reg:'a' width:w]];
    [self loadF:ops[2] into:@"xmm0" fn:fn slot:slot out:out];
    [out appendFormat:@"\t%@\t%@, xmm0\n", mv, [self reg:'d' width:w]];
    XTIRInsn* scmp = sSelCmp ? sSelCmp[@(res.valueId)] : nil;
    if (scmp && ops[0].kind == XTIROperandKindUse && sSelSkip && sSelSkip[@(ops[0].valueId)])
        {
        [self emitSelCompare:scmp fn:fn slot:slot out:out];
        [out appendFormat:@"\t%@\t%@, %@\n", [self cmovForNegatedICmp:scmp.predicate],
                          [self reg:'a' width:w], [self reg:'d' width:w]];
        }
    else
        {
        [self loadZX:ops[0] into:'c' fn:fn slot:slot out:out];
        NSUInteger cw = [self condWidth:ops[0] fn:fn];
        [out appendFormat:@"\ttest\t%@, %@\n", [self reg:'c' width:cw], [self reg:'c' width:cw]];
        [out appendFormat:@"\tcmove\t%@, %@\n", [self reg:'a' width:w], [self reg:'d' width:w]];
        }
    [out appendFormat:@"\t%@\txmm0, %@\n", mv, [self reg:'a' width:w]];
    [self storeF:@"xmm0" into:res slot:slot out:out];
    }

+ (void)emitSelectF:(XTIRInsn*)in fn:(XTIRFunction*)fn
               slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                out:(NSMutableString*)out
    {
    XTIRValue* res = in.result;
    NSArray<XTIROperand*>* ops = in.operands;
    XTIROperand* tv = ops[1];
    XTIROperand* fv = ops[2];
    // The result's own home, unless the true value lives there (loading the
    // false value first would destroy it).
    NSString* d = sHome[@(res.valueId)];
    XTIRInsn* sink = sSelSink ? sSelSink[@(res.valueId)] : nil;
    if (!d || ![self isXmmHome:d])
        d = @"xmm0";
    else if (tv.kind == XTIROperandKindUse &&
             !(fv.kind == XTIROperandKindUse && fv.valueId == tv.valueId))
        {
        NSString* th = sHome[@(tv.valueId)];
        if (th && [self isXmmHome:th] && [th isEqualToString:d])
            d = @"xmm0";
        }
    // A sunk true value is computed into d after the branch: none of its
    // operands may live in d, which the false value is loaded into first.
    // An avx copy computes it in one three-operand instruction, which reads
    // before it writes, so there the false value itself may be one of them:
    // d already holds it. perlin's `g & 2 ? 0 - 2v : 2v` went through xmm0
    // and back, two copies a gradient.
    if (sink)
        for (XTIROperand* so in sink.operands)
            {
            BOOL held = sVexOk && fv.kind == XTIROperandKindUse && fv.valueId == so.valueId;
            if (so.kind == XTIROperandKindUse && [sHome[@(so.valueId)] isEqualToString:d] && !held)
                d = @"xmm0";
            }
    [self loadF:fv into:d fn:fn slot:slot out:out];
    NSUInteger lbl = sArcLabel++;
    [self emitSelBranch:in label:lbl fn:fn slot:slot out:out];
    if (sink)
        {
        XTIROperand* o0 = sink.operands[0];
        XTIROperand* o1 = sink.operands[1];
        // The three-operand form needs d to be a home of its own: its first
        // source goes through the xmm0 scratch when it has none.
        BOOL three = sVexOk && ![d isEqualToString:@"xmm0"];
        NSString* A = d;
        NSString* h0 = o0.kind == XTIROperandKindUse ? sHome[@(o0.valueId)] : nil;
        if (three && h0 && [self isXmmHome:h0])
            A = h0;
        else if (three)
            {
            A = @"xmm0";
            [self loadF:o0 into:A fn:fn slot:slot out:out];
            }
        else
            [self loadF:o0 into:d fn:fn slot:slot out:out];
        NSString* S;
        NSString* h1 = o1.kind == XTIROperandKindUse ? sHome[@(o1.valueId)] : nil;
        if (o1.kind == XTIROperandKindUse && !(h1 && [self isXmmHome:h1]) && slot[@(o1.valueId)])
            S = [NSString stringWithFormat:@"[rbp-%@]", slot[@(o1.valueId)]];
        else
            S = [self fsrcFor:o1 fn:fn slot:slot out:out];
        XTIROpcode sop = sink.opcode;
        NSString* mn = sop == XTIROpFAdd ? @"add" : sop == XTIROpFSub ? @"sub" : sop == XTIROpFMul ? @"mul" : @"div";
        if (three)
            [out appendFormat:@"\tv%@%@\t%@, %@, %@\n", mn, res.type.kind == XTIRTypeKindF64 ? @"sd" : @"ss", d, A, S];
        else
            [out appendFormat:@"\t%@%@\t%@, %@\n", mn, res.type.kind == XTIRTypeKindF64 ? @"sd" : @"ss", d, S];
        }
    else
        [self loadF:tv into:d fn:fn slot:slot out:out];
    [out appendFormat:@".L_fsel_%lu:\n", (unsigned long)lbl];
    [self storeF:d into:res slot:slot out:out];
    }

// The branch of a float select: past the move of the true value when the
// condition does not hold.
+ (void)emitSelBranch:(XTIRInsn*)in label:(NSUInteger)lbl fn:(XTIRFunction*)fn
                 slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                  out:(NSMutableString*)out
    {
    XTIRValue* res = in.result;
    NSArray<XTIROperand*>* ops = in.operands;
    XTIRInsn* scmp = sSelCmp ? sSelCmp[@(res.valueId)] : nil;
    if (scmp && ops[0].kind == XTIROperandKindUse && sSelSkip && sSelSkip[@(ops[0].valueId)])
        {
        [self emitSelCompare:scmp fn:fn slot:slot out:out];
        [out appendFormat:@"\t%@\t.L_fsel_%lu\n", [self jccForNegatedICmp:scmp.predicate], (unsigned long)lbl];
        }
    else
        {
        // A condition already in a GPR home is tested where it sits, at its
        // own width (a bool home has only its low byte written).
        NSString* ch = ops[0].kind == XTIROperandKindUse ? sHome[@(ops[0].valueId)] : nil;
        NSString* cr;
        if (ch && ![self isXmmHome:ch])
            {
            NSUInteger vw = [self widthOf:fn.values[@(ops[0].valueId)]];
            cr = [self regView:ch width:(vw >= 8 ? 8 : vw >= 4 ? 4 : vw >= 2 ? 2 : 1)];
            }
        else
            {
            [self loadZX:ops[0] into:'c' fn:fn slot:slot out:out];
            cr = [self reg:'c' width:[self condWidth:ops[0] fn:fn]];
            }
        [out appendFormat:@"\ttest\t%@, %@\n\tje\t.L_fsel_%lu\n", cr, cr, (unsigned long)lbl];
        }
    }

// Two float selects in a row on the same condition (perlin's grad() picks u
// and v on one `g < 4`) as one branch: both false values in, one test, both
// true values in. Only when each result has its own xmm home, the two differ,
// neither is where one of the four arms lives (an early write would destroy
// it), and the second does not read the first's result.
// ── Fused multiply-add (:goal(speed) only) ──────────────────────────────────
//
// A product used once, by the contract-marked FAdd/FSub straight after it
// (XTIROptFpContract: code under :goal(speed)), is one vfmadd231 / vfmsub231 /
// vfnmadd231 in a copy that has FMA, rounding once. Plain code is never
// marked, so its answer does not depend on the CPU (owner, 2026-10-26).
// Adjacent, so the product's operands are still in their homes at the add:
// nothing is emitted between. Its first operand must be in a register or a
// slot (loaded into xmm1), its second in a register or a slot (read from
// memory, as the instruction allows). As the port's fmaPair.
+ (BOOL)fmaPair:(XTIRInsn*)a with:(XTIRInsn*)b slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
    {
    if (!sFmaOk || !sFmaUc)
        return NO;
    if (sVRemat.count != 0 || sVSpill.count != 0)
        return NO;
    if (a.opcode != XTIROpFMul || !a.result || a.operands.count < 2)
        return NO;
    if (b.opcode != XTIROpFAdd && b.opcode != XTIROpFSub)
        return NO;
    if (b.predicate != XTIRFpContract)
        return NO;
    if (!b.result || b.operands.count < 2 || b.result.type.kind != a.result.type.kind)
        return NO;
    // Not an add a float Select computes after its branch (sSelSink): the
    // Select emits that add again in its arm, reading the product, which the
    // pair never wrote (#193: C's `c ? 0.0f - 2.0f * v : 2.0f * v`).
    if (sSelSkip && (sSelSkip[@(b.result.valueId)] || sSelSkip[@(a.result.valueId)]))
        return NO;
    if (sFmaUc[@(a.result.valueId)].integerValue != 1)
        return NO;
    XTIROperand* b0 = b.operands[0];
    XTIROperand* b1 = b.operands[1];
    BOOL p0 = b0.kind == XTIROperandKindUse && b0.valueId == a.result.valueId;
    BOOL p1 = b1.kind == XTIROperandKindUse && b1.valueId == a.result.valueId;
    if (p0 == p1)
        return NO;
    XTIROperand* c = p0 ? b1 : b0;
    if (c.kind != XTIROperandKindUse)
        return NO;
    NSString* ch = sHome[@(c.valueId)];
    if (!(ch && [self isXmmHome:ch]) && !slot[@(c.valueId)])
        return NO;
    for (NSUInteger k = 0; k < 2; k++)
        {
        XTIROperand* o = a.operands[k];
        if (o.kind != XTIROperandKindUse)
            return NO;
        NSString* h = sHome[@(o.valueId)];
        if (!(h && [self isXmmHome:h]) && !slot[@(o.valueId)])
            return NO;
        }
    return YES;
    }

// The vector form: a VMul over float lanes used once, by the contract-marked
// VAdd/VSub straight after it, as one vfmadd/vfmsub/vfnmadd (ps/pd) in a copy
// that has FMA, so a vectorised loop rounds as its scalar form does (owner,
// 2026-10-29). Every operand is in its vector register (no vector value of
// the function is spilled or rematerialised) and the addend is not a phi's,
// as for the scalar form. As the port's vfmaPair.
+ (BOOL)vfmaPair:(XTIRInsn*)a with:(XTIRInsn*)b
    {
    if (!sFmaOk || !sFmaUc || !sVec)
        return NO;
    if (sVRemat.count != 0 || sVSpill.count != 0)
        return NO;
    if (a.opcode != XTIROpVMul || !a.result || a.operands.count < 2)
        return NO;
    if (b.opcode != XTIROpVAdd && b.opcode != XTIROpVSub)
        return NO;
    if (b.predicate != XTIRFpContract)
        return NO;
    XTIRType* lane = b.result.type.pointeeType;
    if (!b.result || b.operands.count < 2 || !lane || (lane.kind != XTIRTypeKindF32 && lane.kind != XTIRTypeKindF64))
        return NO;
    if (!a.result.type.pointeeType || a.result.type.pointeeType.kind != lane.kind)
        return NO;
    if (sFmaUc[@(a.result.valueId)].integerValue != 1)
        return NO;
    XTIROperand* b0 = b.operands[0];
    XTIROperand* b1 = b.operands[1];
    BOOL p0 = b0.kind == XTIROperandKindUse && b0.valueId == a.result.valueId;
    BOOL p1 = b1.kind == XTIROperandKindUse && b1.valueId == a.result.valueId;
    if (p0 == p1)
        return NO;
    XTIROperand* c = p0 ? b1 : b0;
    if (c.kind != XTIROperandKindUse || !sVec[@(c.valueId)])
        return NO;
    if (!sVec[@(b.result.valueId)])
        return NO;
    for (NSUInteger k = 0; k < 2; k++)
        if (a.operands[k].kind != XTIROperandKindUse || !sVec[@(a.operands[k].valueId)])
            return NO;
    return YES;
    }

// d = c + A*B (vfmadd), A*B - c (vfmsub), c - A*B (vfnmadd). 231 accumulates
// into the addend: d holds c (copied when it is a fourth register). 213 when
// d is a factor: d = d*other ± c.
+ (void)emitVfmaPair:(XTIRInsn*)a with:(XTIRInsn*)b out:(NSMutableString*)out
    {
    NSString* sfx = b.result.type.pointeeType.kind == XTIRTypeKindF64 ? @"pd" : @"ps";
    XTIROperand* b0 = b.operands[0];
    BOOL p0 = b0.kind == XTIROperandKindUse && b0.valueId == a.result.valueId;
    XTIROperand* c = p0 ? b.operands[1] : b0;
    NSString* op = b.opcode == XTIROpVAdd ? @"vfmadd" : (p0 ? @"vfmsub" : @"vfnmadd");
    NSString* A = sVec[@(a.operands[0].valueId)];
    NSString* B = sVec[@(a.operands[1].valueId)];
    NSString* C = sVec[@(c.valueId)];
    NSString* D = sVec[@(b.result.valueId)];
    if ([D isEqualToString:C])
        [out appendFormat:@"\t%@231%@\t%@, %@, %@\n", op, sfx, D, A, B];
    else if ([D isEqualToString:A])
        [out appendFormat:@"\t%@213%@\t%@, %@, %@\n", op, sfx, D, B, C];
    else if ([D isEqualToString:B])
        [out appendFormat:@"\t%@213%@\t%@, %@, %@\n", op, sfx, D, A, C];
    else
        [out appendFormat:@"\tvmovaps\t%@, %@\n\t%@231%@\t%@, %@, %@\n", D, C, op, sfx, D, A, B];
    }

+ (void)emitFmaPair:(XTIRInsn*)a with:(XTIRInsn*)b fn:(XTIRFunction*)fn
               slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                out:(NSMutableString*)out
    {
    BOOL d = b.result.type.kind == XTIRTypeKindF64;
    NSString* sfx = d ? @"sd" : @"ss";
    XTIROperand* A = a.operands[0];
    XTIROperand* B = a.operands[1];
    XTIROperand* b0 = b.operands[0];
    BOOL p0 = b0.kind == XTIROperandKindUse && b0.valueId == a.result.valueId;
    XTIROperand* c = p0 ? b.operands[1] : b0;
    // a*b + c, a*b - c, c - a*b; the form's number says which operand the
    // destination is (231: the addend, 213: a factor).
    NSString* op = b.opcode == XTIROpFAdd ? @"vfmadd" : (p0 ? @"vfmsub" : @"vfnmadd");
    NSString* Ah = sHome[@(A.valueId)];
    NSString* Bh = sHome[@(B.valueId)];
    NSString* Ch = sHome[@(c.valueId)];
    NSString* R = sHome[@(b.result.valueId)];
    BOOL aR = Ah && [self isXmmHome:Ah];
    BOOL bR = Bh && [self isXmmHome:Bh];
    BOOL cR = Ch && [self isXmmHome:Ch];
    NSString* (^load)(XTIROperand*, NSString*) = ^NSString*(XTIROperand* o, NSString* x) {
      [self loadF:o into:x fn:fn slot:slot out:out];
      return x;
    };
    NSString* (^mem)(XTIROperand*) = ^NSString*(XTIROperand* o) {
      return [NSString stringWithFormat:@"[rbp-%@]", slot[@(o.valueId)]];
    };
    if (R && [self isXmmHome:R])
        {
        // The addend already in the result's register: R += A*B.
        if (cR && [Ch isEqualToString:R])
            {
            NSString* Ar = aR ? Ah : load(A, @"xmm1");
            NSString* Bs = bR ? Bh : mem(B);
            [out appendFormat:@"\t%@231%@\t%@, %@, %@\n", op, sfx, R, Ar, Bs];
            return;
            }
        // A factor's register is the result's (it dies here): R = R*other + C.
        if ((aR && [Ah isEqualToString:R]) || (bR && [Bh isEqualToString:R]))
            {
            XTIROperand* o = aR && [Ah isEqualToString:R] ? B : A;
            NSString* oh = sHome[@(o.valueId)];
            NSString* Or = oh && [self isXmmHome:oh] ? oh : load(o, @"xmm1");
            NSString* Cs = cR ? Ch : mem(c);
            [out appendFormat:@"\t%@213%@\t%@, %@, %@\n", op, sfx, R, Or, Cs];
            return;
            }
        // The addend in memory (a constant's slot): R = A, then R = R*B + [C].
        if (!cR)
            {
            [self loadF:A into:R fn:fn slot:slot out:out];
            NSString* Br = bR ? Bh : load(B, @"xmm1");
            [out appendFormat:@"\t%@213%@\t%@, %@, %@\n", op, sfx, R, Br, mem(c)];
            return;
            }
        // The addend in another register: R = C, then R += A*B.
        [self loadF:c into:R fn:fn slot:slot out:out];
        NSString* Ar2 = aR ? Ah : load(A, @"xmm1");
        NSString* Bs2 = bR ? Bh : mem(B);
        [out appendFormat:@"\t%@231%@\t%@, %@, %@\n", op, sfx, R, Ar2, Bs2];
        return;
        }
    // The result lives in a slot: through xmm0.
    NSString* Ar3 = aR ? Ah : load(A, @"xmm1");
    NSString* Bs3 = bR ? Bh : mem(B);
    [self loadF:c into:@"xmm0" fn:fn slot:slot out:out];
    [out appendFormat:@"\t%@231%@\t%@, %@, %@\n", op, sfx, @"xmm0", Ar3, Bs3];
    [self storeF:@"xmm0" into:b.result slot:slot out:out];
    }

+ (BOOL)selPair:(XTIRInsn*)a with:(XTIRInsn*)b fn:(XTIRFunction*)fn
    {
    if (sVRemat.count != 0 || sVSpill.count != 0)
        return NO;
    // A pair shares one branch: not in a `:constantTime` function (#1040).
    if (fn.constantTime)
        return NO;
    if (sSelSink && (sSelSink[@(a.result.valueId)] || sSelSink[@(b.result.valueId)]))
        return NO;
    if (a.opcode != XTIROpSelect || b.opcode != XTIROpSelect || !a.result || !b.result ||
        a.operands.count < 3 || b.operands.count < 3)
        return NO;
    if (![self isFloatKind:a.result.type.kind] || ![self isFloatKind:b.result.type.kind])
        return NO;
    XTIROperand* ca = a.operands[0];
    XTIROperand* cb = b.operands[0];
    if (ca.kind != XTIROperandKindUse || cb.kind != XTIROperandKindUse || ca.valueId != cb.valueId)
        return NO;
    NSString* d1 = sHome[@(a.result.valueId)];
    NSString* d2 = sHome[@(b.result.valueId)];
    if (!d1 || !d2 || ![self isXmmHome:d1] || ![self isXmmHome:d2] || [d1 isEqualToString:d2])
        return NO;
    NSArray<XTIROperand*>* arms = @[ a.operands[1], a.operands[2], b.operands[1], b.operands[2] ];
    for (NSUInteger k = 0; k < arms.count; k++)
        {
        XTIROperand* o = arms[k];
        if (o.kind != XTIROperandKindUse)
            continue;
        if (k >= 2 && o.valueId == a.result.valueId)
            return NO;
        NSString* h = sHome[@(o.valueId)];
        if (h && ([h isEqualToString:d1] || [h isEqualToString:d2]))
            return NO;
        }
    return YES;
    }

+ (void)emitSelectPair:(XTIRInsn*)a with:(XTIRInsn*)b fn:(XTIRFunction*)fn
                  slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                   out:(NSMutableString*)out
    {
    // Two selects on one condition: each path writes its pair once (#24).
    // As the port's emitSelectPair.
    NSString* d1 = sHome[@(a.result.valueId)];
    NSString* d2 = sHome[@(b.result.valueId)];
    NSUInteger lbl = sArcLabel++;
    [self emitSelBranch:a label:lbl fn:fn slot:slot out:out];
    [self loadF:a.operands[1] into:d1 fn:fn slot:slot out:out];
    [self loadF:b.operands[1] into:d2 fn:fn slot:slot out:out];
    [out appendFormat:@"\tjmp\t.L_fsel_%lu_j\n.L_fsel_%lu:\n", (unsigned long)lbl, (unsigned long)lbl];
    [self loadF:a.operands[2] into:d1 fn:fn slot:slot out:out];
    [self loadF:b.operands[2] into:d2 fn:fn slot:slot out:out];
    [out appendFormat:@".L_fsel_%lu_j:\n", (unsigned long)lbl];
    [self storeF:d1 into:a.result slot:slot out:out];
    [self storeF:d2 into:b.result slot:slot out:out];
    }

// cmov taken when the ICmp predicate is FALSE — a fused Select moves its
// FALSE value over the true one already in the destination.
+ (NSString*)cmovForNegatedICmp:(uint8_t)p
    {
    switch (p)
        {
    case XTIRICmpEQ:
        return @"cmovne";
    case XTIRICmpNE:
        return @"cmove";
    case XTIRICmpSLT:
        return @"cmovge";
    case XTIRICmpSGT:
        return @"cmovle";
    case XTIRICmpSLE:
        return @"cmovg";
    case XTIRICmpSGE:
        return @"cmovl";
    case XTIRICmpULT:
        return @"cmovae";
    case XTIRICmpUGT:
        return @"cmovbe";
    case XTIRICmpULE:
        return @"cmova";
    case XTIRICmpUGE:
        return @"cmovb";
        }
    return @"cmovne";
    }

// The jump taken when the ICmp predicate is TRUE.
+ (NSString*)jccForICmp:(uint8_t)p
    {
    switch (p)
        {
    case XTIRICmpEQ:
        return @"je";
    case XTIRICmpNE:
        return @"jne";
    case XTIRICmpSLT:
        return @"jl";
    case XTIRICmpSGT:
        return @"jg";
    case XTIRICmpSLE:
        return @"jle";
    case XTIRICmpSGE:
        return @"jge";
    case XTIRICmpULT:
        return @"jb";
    case XTIRICmpUGT:
        return @"ja";
    case XTIRICmpULE:
        return @"jbe";
    case XTIRICmpUGE:
        return @"jae";
        }
    return @"jne";
    }

+ (NSString*)jccForNegatedICmp:(uint8_t)p
    {
    switch (p)
        {
    case XTIRICmpEQ:
        return @"jne";
    case XTIRICmpNE:
        return @"je";
    case XTIRICmpSLT:
        return @"jge";
    case XTIRICmpSGT:
        return @"jle";
    case XTIRICmpSLE:
        return @"jg";
    case XTIRICmpSGE:
        return @"jl";
    case XTIRICmpULT:
        return @"jae";
    case XTIRICmpUGT:
        return @"jbe";
    case XTIRICmpULE:
        return @"ja";
    case XTIRICmpUGE:
        return @"jb";
        }
    return @"jne";
    }

// On the CFG edge from→to, copy each phi's incoming value (the one tagged with
// `from`) into the phi's own slot before the jump. These copies are PARALLEL
// (all read the pre-branch state), so a naive sequential emission is wrong when
// one copy's DEST location is another copy's SOURCE location — e.g. after an
// inner loop unrolls, `v0 <- lc4` runs alongside `lc4 <- lc4+1`, and writing
// lc4's slot first hands v0 the post-increment value (a lost copy). Detect that
// aliasing (register home OR frame slot) and, when present, snapshot every
// source onto the stack before writing any destination.
+ (NSString*)phiLocOf:(XTIRValueId)vid slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
    {
    NSString* home = sHome[@(vid)];
    if (home)
        return home; // 64-bit home reg name
    NSNumber* s = slot[@(vid)];
    return s ? [NSString stringWithFormat:@"[rbp-%@]", s] : nil;
    }

+ (void)phiEdgesFrom:(XTIRBlock*)from to:(XTIRBlock*)to fn:(XTIRFunction*)fn
                slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                 out:(NSMutableString*)out
    {
    NSMutableArray<XTIRValue*>* dests = [NSMutableArray array];
    NSMutableArray<XTIROperand*>* srcs = [NSMutableArray array];
    for (XTIRInsn* phi in to.phiNodes)
        {
        if (phi.opcode != XTIROpPhi || !phi.result)
            continue;
        for (NSUInteger i = 0; i + 1 < phi.operands.count; i += 2)
            {
            if (phi.operands[i].kind == XTIROperandKindBlock && phi.operands[i].blockRef == from)
                {
                XTIROperand* inc = phi.operands[i + 1];
                // vector phi
                if (phi.result.type.kind == XTIRTypeKindVec)
                    {
                    NSString* dst = sVec[@(phi.result.valueId)];
                    NSString* src = inc.kind == XTIROperandKindUse ? sVec[@(inc.valueId)] : nil;
                    if (dst && src && ![dst isEqualToString:src]) // coalesced ⇒ no-op
                        [out appendFormat:@"\t%@\t%@, %@\n", [dst hasPrefix:@"zmm"] ? @"vmovdqa64" : [dst hasPrefix:@"ymm"] ? @"vmovdqa" : @"movdqa", dst, src];
                    break;
                    }
                [dests addObject:phi.result];
                [srcs addObject:inc];
                break;
                }
            }
        }
    if (dests.count == 0)
        return;

    // Safe iff no copy's DEST location aliases a DIFFERENT copy's SOURCE location.
    BOOL safe = YES;
    for (NSUInteger i = 0; i < dests.count && safe; i++)
        {
        NSString* dloc = [self phiLocOf:dests[i].valueId slot:slot];
        if (!dloc)
            continue;
        for (NSUInteger j = 0; j < srcs.count; j++)
            {
            if (i == j || srcs[j].kind != XTIROperandKindUse)
                continue;
            NSString* sloc = [self phiLocOf:srcs[j].valueId slot:slot];
            if (sloc && [sloc isEqualToString:dloc])
                {
                safe = NO;
                break;
                }
            }
        }
    if (safe)
        {
        for (NSUInteger i = 0; i < dests.count; i++)
            {
            // xmm to xmm is one register move. Going through rax put two
            // GPR<->XMM transfers on every loop-carried float — the
            // accumulator of a reduction, whose chain is the loop's cost.
            NSString* dh = sHome[@(dests[i].valueId)];
            NSString* sh = srcs[i].kind == XTIROperandKindUse ? sHome[@(srcs[i].valueId)] : nil;
            // Coalesced: the phi and the value copied into it share a home.
            if (dh && sh && [dh isEqualToString:sh])
                continue;
            if (dh && sh && [self isXmmHome:dh] && [self isXmmHome:sh])
                {
                if (![dh isEqualToString:sh])
                    [out appendFormat:@"\tmovaps\t%@, %@\n", dh, sh];
                continue;
                }
            // A float between an xmm home and a slot is one movss/movsd, not
            // movd to eax and a mov.
            if (dests[i].type && [self isFloatKind:dests[i].type.kind] &&
                srcs[i].kind == XTIROperandKindUse)
                {
                if (sh && [self isXmmHome:sh] && !dh)
                    {
                    [self storeF:sh into:dests[i] slot:slot out:out];
                    continue;
                    }
                if (dh && [self isXmmHome:dh] && !sh)
                    {
                    [self loadF:srcs[i] into:dh fn:fn slot:slot out:out];
                    continue;
                    }
                }
            // An aggregate (a struct a `?:` chose, #1979) is its whole size,
            // slot to slot: through rax it was its first 8 bytes alone.
            if ([self isAggPhiCopy:dests[i] src:srcs[i] slot:slot])
                {
                NSInteger ds = slot[@(dests[i].valueId)].integerValue, ss = slot[@(srcs[i].valueId)].integerValue;
                if (ds != ss)
                    {
                    [out appendFormat:@"\tlea\trax, [rbp-%ld]\n", (long)ss];
                    [self copyAgg:[self aggSize:dests[i].type.layout] ptr:@"rax" slot:ds toSlot:YES out:out];
                    }
                continue;
                }
            // A 32- or 64-bit integer from one GPR home to another is one
            // move, not through eax (perlin's octave counter paid
            // `mov eax, edi; mov r15d, eax` on every back edge).
            NSUInteger gw = [self widthOf:dests[i]];
            if (dh && sh && ![self isXmmHome:dh] && ![self isXmmHome:sh] && gw >= 4 &&
                !(dests[i].type && [self isFloatKind:dests[i].type.kind]))
                {
                NSUInteger vw = gw >= 8 ? 8 : 4;
                [out appendFormat:@"\tmov\t%@, %@\n", [self regView:dh width:vw], [self regView:sh width:vw]];
                continue;
                }
            [self load:srcs[i] into:'a' fn:fn slot:slot out:out];
            [self store:'a' into:dests[i] slot:slot out:out];
            }
        return;
        }
    // Aliased: read EVERY source (push) before writing ANY dest (pop reverse).
    // push/pop are 64-bit and balanced, so branch-point rsp alignment is kept.
    // An aggregate goes in 8-byte pieces (its slot is a multiple of 8).
    for (NSUInteger i = 0; i < srcs.count; i++)
        {
        if ([self isAggPhiCopy:dests[i] src:srcs[i] slot:slot])
            {
            NSInteger ss = slot[@(srcs[i].valueId)].integerValue;
            NSUInteger n = ([self aggSize:dests[i].type.layout] + 7) & ~(NSUInteger)7;
            for (NSUInteger o = 0; o < n; o += 8)
                [out appendFormat:@"\tpush\tqword ptr [rbp-%ld]\n", (long)(ss - (NSInteger)o)];
            continue;
            }
        [self load:srcs[i] into:'a' fn:fn slot:slot out:out];
        [out appendString:@"\tpush\trax\n"];
        }
    for (NSInteger i = (NSInteger)dests.count - 1; i >= 0; i--)
        {
        if ([self isAggPhiCopy:dests[i] src:srcs[i] slot:slot])
            {
            NSInteger ds = slot[@(dests[i].valueId)].integerValue;
            NSUInteger n = ([self aggSize:dests[i].type.layout] + 7) & ~(NSUInteger)7;
            for (NSInteger o = (NSInteger)n - 8; o >= 0; o -= 8)
                [out appendFormat:@"\tpop\tqword ptr [rbp-%ld]\n", (long)(ds - o)];
            continue;
            }
        [out appendString:@"\tpop\trax\n"];
        [self store:'a' into:dests[i] slot:slot out:out];
        }
    }

// A phi copy of an aggregate held in frame slots on both sides (#1979).
+ (BOOL)isAggPhiCopy:(XTIRValue*)dst src:(XTIROperand*)src slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
    {
    return dst.type && dst.type.kind == XTIRTypeKindAgg && dst.type.layout && src.kind == XTIROperandKindUse
           && slot[@(dst.valueId)] && slot[@(src.valueId)];
    }

+ (void)emitTerminator:(XTIRInsn*)t fn:(XTIRFunction*)fn block:(XTIRBlock*)blk
                  slot:(NSDictionary<NSNumber*, NSNumber*>*)slot
                 frame:(NSUInteger)frame
                   out:(NSMutableString*)out
    {
    switch (t.opcode)
        {
    case XTIROpUnreachable:
        {
        // A failed CHECKED downcast `(T*)p` lands here, and it is
        // reachable — the comment this replaces claimed otherwise. Falling
        // through meant the cast silently succeeded with a mistyped pointer
        // and the program carried on; on the hosts it then exited 0, so a
        // failed cast looked like a clean run to any script checking status.
        // A checked cast failing is an assertion the programmer got wrong,
        // so it aborts — loudly, and with a non-zero status — everywhere.
        // Use `(T* ?)p` when failure is a possibility rather than a bug.
        [out appendString:@"\tud2\n"];
        return;
        }
    case XTIROpReturn:
        {
        for (XTIROperand* o in t.operands)
            {
            XTIRValue* v = o.kind == XTIROperandKindUse ? fn.values[@(o.valueId)] : nil;
            if (v && [self isMem:v])
                continue;
            if (v && v.type.kind == XTIRTypeKindAgg && sWin64SretOff)
                {
                // Hidden sret (Win64 >8B in rcx, System V >16B MEMORY class in
                // rdi): copy the result struct through the caller's pointer
                // (saved at entry), then return that pointer in rax — both
                // ABIs require rax = the sret pointer on return.
                NSNumber* s = slot[@(v.valueId)];
                [out appendFormat:@"\tmov\trax, [rbp-%ld]\n", (long)sWin64SretOff]; // dest ptr
                if (s)
                    {
                    NSUInteger q = ([self aggSize:v.type.layout] + 7) / 8;
                    for (NSUInteger k = 0; k < q; k++)
                        {
                        [out appendFormat:@"\tmov\tr10, [rbp-%ld]\n", (long)(s.integerValue - 8 * (long)k)];
                        [out appendFormat:@"\tmov\t[rax%+ld], r10\n", (long)(8 * k)];
                        }
                    }
                [out appendFormat:@"\tmov\trax, [rbp-%ld]\n", (long)sWin64SretOff]; // return the ptr
                }
            else if (v && v.type.kind == XTIRTypeKindAgg)
                [self aggToRetRegs:v slot:slot out:out]; // ≤8/≤16 in regs
            else if (v && [self isFloatVal:v])
                [self loadF:o into:@"xmm0" fn:fn slot:slot out:out];
            else
                [self load:o into:'a' fn:fn slot:slot out:out]; // → rax (xmm0 for float)
            break;
            }
        [self emitCanaryCheck:out];
        [self emitHomeRestore:out];
        [self emitFrameScrub:frame fn:fn out:out];
        if (frame)
            [out appendFormat:@"\tadd\trsp, %lu\n", (unsigned long)frame];
        [out appendString:@"\tpop\trbp\n\tret\n"];
        return;
        }
    case XTIROpBranch:
        if (t.operands.count >= 1 && t.operands[0].kind == XTIROperandKindBlock)
            {
            [self phiEdgesFrom:blk to:t.operands[0].blockRef fn:fn slot:slot out:out];
            [out appendFormat:@"\tjmp\t%@\n", [self blockLabel:t.operands[0].blockRef fn:fn]];
            }
        return;
    case XTIROpCondBranch:
        {
        XTIROperand* cond = nil;
        XTIRBlock *tb = nil, *fb = nil;
        for (XTIROperand* o in t.operands)
            {
            if (o.kind == XTIROperandKindBlock)
                {
                if (!tb)
                    tb = o.blockRef;
                else if (!fb)
                    fb = o.blockRef;
                }
            else if (!cond)
                cond = o;
            }
        // Phi copies per edge first: they decide where each edge may go.
        NSMutableString* tcopies = [NSMutableString string];
        NSMutableString* fcopies = [NSMutableString string];
        if (tb)
            [self phiEdgesFrom:blk to:tb fn:fn slot:slot out:tcopies];
        if (fb)
            [self phiEdgesFrom:blk to:fb fn:fn slot:slot out:fcopies];
        // ONE conditional jump, straight to its block (2026-11-01, sieve). It
        // was `jcc .Lf; jmp T; .Lf: jmp F`, so the path into the next block
        // took a branch either way. Which edge jumps:
        //   1. a BACK edge with copies (a loop latch) is the hot one: jump to
        //      the other edge, and the copies go inline before the jmp back
        //      (one taken branch per iteration, as before);
        //   2. otherwise, an edge to the NEXT block falls through with its
        //      copies inline, and the jump goes to the other (sort_small's
        //      inner while: the exit's copies must not put a jump on the
        //      way into the loop body);
        //   3. neither next: jump to the edge with no copies, the other's
        //      copies inline, then a jmp.
        // A jumped edge with copies goes through a stub after the function.
        // As the port.
        NSUInteger bi = [fn.blocks indexOfObjectIdenticalTo:blk];
        XTIRBlock* nxt = (bi != NSNotFound && bi + 1 < fn.blocks.count) ? fn.blocks[bi + 1] : nil;
        BOOL tc = tcopies.length > 0, fc = fcopies.length > 0;
        NSUInteger ti = tb ? [fn.blocks indexOfObjectIdenticalTo:tb] : NSNotFound;
        NSUInteger fi = fb ? [fn.blocks indexOfObjectIdenticalTo:fb] : NSNotFound;
        BOOL tBack = tc && ti != NSNotFound && bi != NSNotFound && ti <= bi;
        BOOL fBack = fc && fi != NSNotFound && bi != NSNotFound && fi <= bi;
        BOOL jumpToFalse;
        if (tBack != fBack)
            jumpToFalse = tBack;            // 1: the back edge's copies go inline
        else if (nxt == tb && tb != fb)
            jumpToFalse = YES;              // 2: fall into the true target
        else if (nxt == fb)
            jumpToFalse = NO;               // 2: fall into the false target
        else
            jumpToFalse = tc && !fc;        // 3: jump to the edge without copies
        if (!tb || !fb)
            jumpToFalse = NO;
        XTIRBlock* jb = jumpToFalse ? fb : tb;                  // the jump's target
        XTIRBlock* lb = jumpToFalse ? tb : fb;                  // the rest's
        NSString* jcopies = jumpToFalse ? fcopies : tcopies;
        NSString* lcopies = jumpToFalse ? tcopies : fcopies;
        NSString* jlab = jb ? [self blockLabel:jb fn:fn] : nil;
        if (jb && jcopies.length > 0)
            {
            NSString* stub = [NSString stringWithFormat:@".Le_%@_%@", fn.name, blk.name ?: @"b"];
            if (sEdgeStubs)
                [sEdgeStubs appendFormat:@"%@:\n%@\tjmp\t%@\n", stub, jcopies, jlab];
            jlab = stub;
            }
        XTIRInsn* fcmp = blk.instructions.lastObject;
        if (jb && cond && cond.kind == XTIROperandKindUse && sFusedCmp && [sFusedCmp containsObject:@(cond.valueId)] && fcmp && fcmp.opcode == XTIROpICmp && fcmp.result && fcmp.result.valueId == cond.valueId)
            {
            // The ICmp already emitted `cmp` and left the flags set: no
            // boolean, no test.
            NSString* j = jumpToFalse ? [self jccForNegatedICmp:fcmp.predicate] : [self jccForICmp:fcmp.predicate];
            [out appendFormat:@"\t%@\t%@\n", j, jlab];
            }
        else if (jb)
            {
            // Zero-extend the condition: a narrow (bool/u8) cond loaded as `mov al`
            // leaves stale high bits, and `test eax,eax` would then see a false
            // (0) condition as non-zero. loadZX cleans the full register first.
            NSUInteger cw = 4;
            if (cond)
                {
                [self loadZX:cond into:'a' fn:fn slot:slot out:out];
                cw = [self condWidth:cond fn:fn];
                }
            [out appendFormat:@"\ttest\t%@, %@\n", [self reg:'a' width:cw], [self reg:'a' width:cw]];
            [out appendFormat:@"\t%@\t%@\n", jumpToFalse ? @"je" : @"jne", jlab];
            }
        if (lb)
            {
            [out appendString:lcopies];
            // The fall-through peephole drops this when lb is next.
            [out appendFormat:@"\tjmp\t%@\n", [self blockLabel:lb fn:fn]];
            }
        return;
        }
    default:
        [self emitCanaryCheck:out];
        [self emitHomeRestore:out];
        [self emitFrameScrub:frame fn:fn out:out];
        if (frame)
            [out appendFormat:@"\tadd\trsp, %lu\n", (unsigned long)frame];
        [out appendString:@"\tpop\trbp\n\tret\n"];
        return;
        }
    }

@end
