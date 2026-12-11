#import "XTIRRuntimeEmitter.h"
#import "XTIRFunction.h"
#import "XTIRSymbol.h"
#import "XTMemoryModel.h"

// The resolved xtc home (from -H / $XTC_HOME / cwd / install dirs). Runtime
// harness + asm templates live under it (tests/corpus/…, xt6502/asm/…);
// resolving against it makes the xt6502 build CWD-independent. nil ⇒ fall back
// to the historical cwd-relative behaviour (the in-process corpus runs from the
// repo root, so that path still works untouched).
static NSString* sSupportRoot = nil;
// -Q loop: the startup spins after main returns instead of returning.
static BOOL sQuitLoop = NO;

@implementation XTIRRuntimeEmitter

+ (void)setSupportRoot:(nullable NSString*)root
    {
    sSupportRoot = [root copy];
    }

+ (void)setQuitLoop:(BOOL)loop
    {
    sQuitLoop = loop;
    }

// `relPath` is relative to the SUPPORT ROOT (the directory holding xt6502/,
// generic/, ...), not to the home above it — the two are the same thing in a
// source tree and different in an install, which is the whole reason the
// support root is resolved once and passed in.
// Whether the module calls the class-array banks' allocator (#636, ca.asm).
static BOOL usesClassArrayBanks(XTIRModule* mod)
{
    for (XTIRSymbol* sym in mod.symbols)
        if (sym.kind == XTIRSymbolKindRuntimeHelper && [sym.name hasPrefix:@"_xtc_alloc_classarray"])
            return YES;
    return NO;
}

// The class-array banks' hooks in heap.asm, retain.asm and weak.asm (#636,
// ca.asm): their code in a program that takes `&arr[i]` of a heap array of
// instances, otherwise nothing at all, lines and all. As the port's
// Runtime6502.caHooks.
static NSString* caHooks(NSString* src, XTIRModule* mod)
{
    BOOL on = usesClassArrayBanks(mod);
    NSString* kind = on ? @"    LDY _heap_bank_cur             ; the bank's kind (#636)\n"
                          @"    LDA _ca_bank,Y\n"
                          @"    CMP _heap_want_ca\n"
                          @"    BEQ _hak_ok\n"
                          @"    SEC                            ; the other kind: only if empty\n"
                          @"    LDA _hp_win_end_lo\n"
                          @"    SBC _hp_win_lo_lo\n"
                          @"    STA _ca_t\n"
                          @"    LDA _hp_win_end_hi\n"
                          @"    SBC _hp_win_lo_hi\n"
                          @"    ORA #$80\n"
                          @"    LDY #$01\n"
                          @"    CMP ({{zp.hp}}),Y\n"
                          @"    BNE _hak_skip\n"
                          @"    DEY\n"
                          @"    LDA _ca_t\n"
                          @"    CMP ({{zp.hp}}),Y\n"
                          @"    BNE _hak_skip\n"
                          @"    LDY _heap_bank_cur\n"
                          @"    LDA _heap_want_ca\n"
                          @"    STA _ca_bank,Y\n"
                          @"    JMP _hak_ok\n"
                          @"_hak_skip:\n"
                          @"    JMP _ha_next_bank\n"
                          @"_hak_ok:\n"
                       : @"";
    NSString* clear = on ? @"    LDA #$00                       ; the request and the cache (#636)\n    STA _heap_want_ca\n    STA _ca_e\n    STA _ca_e+5\n" : @"";
    NSString* ownR = on ? @"    LDA _ca_bank,Y                 ; into a class array: its array (#636)\n    BEQ _orc_n\n    JSR _ca_owner\n    LDY _obj_bank\n_orc_n:\n" : @"";
    NSString* ownD = on ? @"    LDA _ca_bank,Y                 ; into a class array: its array (#636)\n    BEQ _odc_n\n    JSR _ca_owner\n    LDY _obj_bank\n_odc_n:\n" : @"";
    NSString* ownW = on ? @"    LDY _weak_obj_bank             ; an element: its array's chain (#636)\n"
                          @"    LDA _ca_bank,Y\n"
                          @"    BEQ _wrc_n\n"
                          @"    LDA _weak_obj\n    STA _obj_ptr\n    LDA _weak_obj+1\n    STA _obj_ptr+1\n    STY _obj_bank\n"
                          @"    JSR _ca_owner\n"
                          @"    LDA _obj_ptr\n    STA _weak_obj\n    LDA _obj_ptr+1\n    STA _weak_obj+1\n"
                          @"_wrc_n:\n"
                       : @"";
    src = [src stringByReplacingOccurrencesOfString:@"    {{heap.caKind}}\n" withString:kind];
    src = [src stringByReplacingOccurrencesOfString:@"    {{heap.caClear}}\n" withString:clear];
    src = [src stringByReplacingOccurrencesOfString:@"    {{heap.caOwnerR}}\n" withString:ownR];
    src = [src stringByReplacingOccurrencesOfString:@"    {{heap.caOwnerD}}\n" withString:ownD];
    src = [src stringByReplacingOccurrencesOfString:@"    {{weak.caOwner}}\n" withString:ownW];
    return src;
}

+ (NSString*)readTemplateAtPath:(NSString*)relPath
    {
    NSFileManager* fm = [NSFileManager defaultManager];
    // 1) under the resolved support root (CWD-independent).
    if (sSupportRoot.length)
        {
        NSString* p = [sSupportRoot stringByAppendingPathComponent:relPath];
        if ([fm isReadableFileAtPath:p])
            {
            NSString* s = [NSString stringWithContentsOfFile:p
                                                    encoding:NSUTF8StringEncoding
                                                       error:NULL];
            if (s)
                return s;
            }
        }
    // 2) cwd-relative under support/, then a one-level-up fallback — the
    //    development tree, where the support root IS ./support.
    NSString* cwdRel = [@"support" stringByAppendingPathComponent:relPath];
    NSString* s = [NSString stringWithContentsOfFile:cwdRel
                                            encoding:NSUTF8StringEncoding
                                               error:NULL];
    if (!s)
        {
        s = [NSString stringWithContentsOfFile:
                          [@"../support" stringByAppendingPathComponent:relPath]
                                      encoding:NSUTF8StringEncoding
                                         error:NULL];
        }
    return s ?: @"";
    }

+ (void)appendBankedRuntimeThunksInto:(NSMutableString*)out
                           entryNames:(NSArray<NSString*>*)entryNames
                           bankSymbol:(NSString*)bankSymbol
    {
    for (NSString* n in entryNames)
        {
        [out appendFormat:
                 @"_%@:\n"
                 @"    LDA #<%@\n    STA _xcall_vec\n"
                 @"    LDA #>%@\n    STA _xcall_vec+1\n"
                 @"    LDA #%@\n    STA _xc_bank\n"
                 @"    JMP _xcall\n",
                 n, n, n, bankSymbol];
        }
    }

+ (NSString*)wrapXt6502Asm:(NSString*)generatedAsm
                 forModule:(XTIRModule*)mod
               memoryModel:(XTMemoryModel*)model
               harnessPath:(NSString*)harnessPath
    {
    NSMutableString* out = [NSMutableString string];
    NSString* harness = [self readTemplateAtPath:harnessPath];
    // The base harness ships degenerate weak no-op stubs. When the program
    // actually uses weak refs, strip them so the real side-table adapters
    // emitted below (gated on the same condition) don't collide. (#6)
    if ([generatedAsm containsString:@"JSR __xtc_weak_register"] || [generatedAsm containsString:@"JSR __xtc_weak_unregister"])
        {
        harness = [harness stringByReplacingOccurrencesOfString:
                               @"__xtc_weak_register:\n    RTS\n__xtc_weak_unregister:\n    RTS\n"
                               @"__xtc_weak_load:\n    LDA #0\n    LDX #0\n    TAY\n    RTS\n"
                                                     withString:@"; (weak no-op stubs replaced by the real side-table)\n"];
        }
    // -Q loop: the startup's return to the loader becomes a jump to itself.
    if (sQuitLoop)
        {
        harness = [harness stringByReplacingOccurrencesOfString:@"    JSR _xt_main\n    RTS\n"
                                                     withString:@"    JSR _xt_main\n_xt_quit:\n    JMP _xt_quit\n"];
        }
    [out appendString:harness];
    [out appendString:@"\n"];
    if ([generatedAsm containsString:@"JSR __xt_div_zero"])
        [out appendString:@"; runtime: _xt_div_zero(site): an integer divide by zero ends the program with\n; status 70. There is no stderr here, and no OS output in the simulator, so the\n; site is not printed. The code goes to $02FD/$02FE as System.exit leaves it, and\n; the loop is the shape main's end takes, with the status in A.\n__xt_div_zero:\n    LDA #0\n    STA $02FE\n    LDA #70\n    STA $02FD\n_xt_div_zero_halt:\n    JMP _xt_div_zero_halt\n\n"];
    if ([generatedAsm containsString:@"JSR __xt_stack_overflow"])
        [out appendString:@"; runtime: a software-stack frame past the end of the layout's [stack] region\n; ends the program with status 70, as a divide by zero does: past the region is\n; memory the program uses for other things (#1127).\n__xt_stack_overflow:\n    LDA #0\n    STA $02FE\n    LDA #70\n    STA $02FD\n_xt_stack_overflow_halt:\n    JMP _xt_stack_overflow_halt\n\n"];

    static NSDictionary<NSString*, NSNumber*>* primElemWidths;
    static dispatch_once_t onceXt;
    dispatch_once(&onceXt, ^{
      primElemWidths = @{
          @"bool" : @1,
          @"i8" : @1,
          @"u8" : @1,
          @"i16" : @2,
          @"u16" : @2,
          @"i32" : @4,
          @"u32" : @4,
          @"pointer" : @3,
          @"string" : @3,
          // FOUR, not five. Five was the width of the bespoke float
          // format retired when the language moved to IEEE binary32 on
          // every target; the back end was updated and this table was
          // not (private:docs/bugs/073). It over-allocated by 25%.
          @"float" : @4,
          @"double" : @8,
      };
    });
    // ── Allocators ─────────────────────────────────────────────────────
    // Every heap allocation made by `new` is sized to its contents:
    // count * stride payload bytes, plus a 7-byte TRAILER at the end of the
    // heap block:
    //
    //   block end - 7  dealloc descriptor [bank, addr-lo, addr-hi]
    //                  (all zero: no destructor)
    //   block end - 4  element stride (lo, hi)
    //   block end - 2  element count  (lo, hi)
    //
    // __xtc_release finds it again from the block size in the heap header
    // (`_heap_trailer`), so the header never overlaps the payload whatever the
    // object's size. (It used to sit at payload+56..62 of a fixed 64-byte
    // block, which any class over 56 bytes overwrote: private:docs/bugs/510.)
    //
    // One allocator core serves every shape. `_xa_args` holds the trailer to
    // write, in trailer order; the core takes the stride in A/X and the count
    // from the caller's stack (+3,+4 — every stub reaches it by JMP, so the
    // stack is the caller's own).
    //   __xtc_alloc(count, stride, deallocPtr)  a class `new` (IR `_xtc_alloc`):
    //       count @+3,+4, stride @+5,+6, deallocPtr lo@+7 hi@+8 bank@+9.
    //   _xtc_new_<prim>(count)                  a primitive array: the stride is
    //       the element width, baked into the stub; no destructor.
    //   _xtc_new_<T>(count, stride)             a struct array: no destructor
    //       unless the module defines <T>$dealloc.
    // A primitive or struct array carries a zero descriptor too, so releasing
    // one through __xtc_release frees it without dispatching anything.
    BOOL usesAlloc = NO;
    // An array of instances in a program that takes `&arr[i]` comes from the
    // class-array banks (#636, ca.asm). As the port.
    BOOL usesCa = usesClassArrayBanks(mod);
    BOOL needNoDesc = NO;
    NSMutableString* stubs = [NSMutableString string];
    for (XTIRSymbol* sym in mod.symbols)
        {
        if (sym.kind != XTIRSymbolKindRuntimeHelper)
            continue;
        if ([sym.name isEqualToString:@"_xtc_alloc"])
            usesAlloc = YES;
        if (![sym.name hasPrefix:@"_xtc_new_"])
            continue;
        NSString* suffix = [sym.name substringFromIndex:@"_xtc_new_".length];
        NSNumber* widthNum = primElemWidths[suffix];
        if (widthNum)
            {
            [stubs appendFormat:@"_%@:\n"
                                @"    LDA #$%02lX\n"
                                @"    LDX #$00\n"
                                @"    JMP __xa_nodesc\n",
                                sym.name, (unsigned long)widthNum.unsignedIntegerValue];
            needNoDesc = YES;
            continue;
            }
        NSString* deallocName = [NSString stringWithFormat:@"%@$dealloc", suffix];
        BOOL hasDealloc = NO;
        for (XTIRFunction* fn in mod.functions)
            {
            if ([fn.name isEqualToString:deallocName])
                {
                hasDealloc = YES;
                break;
                }
            }
        if (hasDealloc)
            {
            [stubs appendFormat:@"_%@:\n"
                                @"    LDA #__dbank_%@\n"
                                @"    STA _xa_args\n"
                                @"    LDA #<_%@\n"
                                @"    STA _xa_args+1\n"
                                @"    LDA #>_%@\n"
                                @"    STA _xa_args+2\n"
                                @"    LDA +5,SP\n"
                                @"    LDX +6,SP\n"
                                @"    JMP __xa_stride\n",
                                sym.name, deallocName, deallocName, deallocName];
            }
        else
            {
            [stubs appendFormat:@"_%@:\n"
                                @"    LDA +5,SP\n"
                                @"    LDX +6,SP\n"
                                @"    JMP __xa_nodesc\n",
                                sym.name];
            needNoDesc = YES;
            }
        }
    [out appendString:stubs];
    if (usesCa)
        [out appendString:@"__xtc_alloc_classarray:\n    LDA #$01\n    STA _heap_want_ca\n"];
    if (usesAlloc || usesCa)
        {
        [out appendString:@"__xtc_alloc:\n"
                          @"    LDA +9,SP\n"
                          @"    STA _xa_args\n"
                          @"    LDA +7,SP\n"
                          @"    STA _xa_args+1\n"
                          @"    LDA +8,SP\n"
                          @"    STA _xa_args+2\n"
                          @"    LDA +5,SP\n"
                          @"    LDX +6,SP\n"];
        if (needNoDesc)
            [out appendString:@"    JMP __xa_stride\n"];
        }
    if (needNoDesc)
        {
        [out appendString:@"__xa_nodesc:\n"
                          @"    LDY #$00\n"
                          @"    STY _xa_args\n"
                          @"    STY _xa_args+1\n"
                          @"    STY _xa_args+2\n"];
        }
    if (usesAlloc || usesCa || stubs.length)
        {
        // size = count * stride + 7, by shift-and-add (the count in $90/$91 is
        // the multiplier, the stride in _tmp the multiplicand, the sum in $98).
        [out appendString:@"__xa_stride:\n"
                          @"    STA _xa_args+3\n"
                          @"    STX _xa_args+4\n"
                          @"    STA _tmp\n"
                          @"    STX _tmp+1\n"
                          @"    LDA +3,SP\n"
                          @"    STA _xa_args+5\n"
                          @"    STA $90\n"
                          @"    LDA +4,SP\n"
                          @"    STA _xa_args+6\n"
                          @"    STA $91\n"
                          @"    LDA #$07\n"
                          @"    STA $98\n"
                          @"    LDA #$00\n"
                          @"    STA $99\n"
                          @"__xa_mul:\n"
                          @"    LSR $91\n"
                          @"    ROR $90\n"
                          @"    BCC __xa_dbl\n"
                          @"    CLC\n"
                          @"    LDA $98\n"
                          @"    ADC _tmp\n"
                          @"    STA $98\n"
                          @"    LDA $99\n"
                          @"    ADC _tmp+1\n"
                          @"    STA $99\n"
                          @"__xa_dbl:\n"
                          @"    ASL _tmp\n"
                          @"    ROL _tmp+1\n"
                          @"    LDA $90\n"
                          @"    ORA $91\n"
                          @"    BNE __xa_mul\n"
                          @"    LDA $98\n"
                          @"    LDX $99\n"
                          @"    JSR _heap_alloc16\n"
                          @"    STA $90\n"
                          @"    STX $91\n"
                          @"    STY $92\n"
                          @"    ORA $91\n"
                          @"    BEQ __xa_ret\n" // out of memory: null, nothing to write
                          @"    STY __bank_data_reg\n"
                          @"    LDA $90\n"
                          @"    LDX $91\n"
                          @"    JSR _heap_trailer\n"
                          @"    LDY #$06\n"
                          @"__xa_copy:\n"
                          @"    LDA _xa_args,Y\n"
                          @"    STA ($98),Y\n"
                          @"    DEY\n"
                          @"    BPL __xa_copy\n"
                          @"    LDA #$00\n"
                          @"    STA __bank_data_reg\n"
                          @"__xa_ret:\n"
                          @"    LDA $90\n"
                          @"    LDX $91\n"
                          @"    LDY $92\n"
                          @"    RTS\n"
                          @"_xa_args: .byte $00, $00, $00, $00, $00, $00, $00\n"];
        }
    for (XTIRSymbol* sym in mod.symbols)
        {
        if (sym.kind != XTIRSymbolKindRuntimeHelper)
            continue;
        if (![sym.name isEqualToString:@"_xtc_bank"])
            continue;
        // bank(type, idx) → 3-byte banked pointer (A=lo, X=hi, Y=idx) to
        // byte 0 of the data ($D5C1) or code ($D5C0) window in bank `idx`.
        // Window high bytes come from the layout, not hardcoded. For a
        // DATA bank, also mark `idx` claimed in the shared bitmap (when the
        // heap is on-demand) so the heap never hands out the same page —
        // this is how bank() and the heap coexist.
        uint8_t dataWinHi = (uint8_t)(model.dataWindowStart >> 8);
        uint8_t codeWinHi = (uint8_t)(model.bankWindowStart >> 8);
        [out appendFormat:
                 @"__xtc_bank:\n"
                 @"    LDA +4,SP\n"
                 @"    TAY\n" // Y = idx (bank byte)
                 @"    LDA +3,SP\n"
                 @"    BEQ __xb_data\n"
                 @"    CMP #$01\n"
                 @"    BEQ __xb_code\n"
                 @"    LDA #$00\n"
                 @"    LDX #$00\n"
                 @"    LDY #$00\n"
                 @"    RTS\n"
                 @"__xb_data:\n"
                 @"    LDA #heap_bank_dynamic\n" // shared bitmap present?
                 @"    BEQ __xb_data_ret\n"
                 @"    TYA\n" // reserve data bank idx so the
                 @"    PHA\n" //   on-demand heap avoids it
                 @"    JSR _bank_set\n"
                 @"    PLA\n"
                 @"    TAY\n"
                 @"__xb_data_ret:\n"
                 @"    LDA #$00\n"
                 @"    LDX #$%02X\n"
                 @"    RTS\n"
                 @"__xb_code:\n"
                 @"    LDA #$00\n"
                 @"    LDX #$%02X\n"
                 @"    RTS\n",
                 dataWinHi, codeWinHi];
        break;
        }

    // Heap config — sourced from the layout (xt.lnk [heap] + [banking]
    // dataPageSize), never hardcoded. heap_total_bytes = page count ×
    // page size, as a 32-bit little-endian value (Heap.totalSize()).
    uint32_t heapPages = (model.heapBankEnd >= model.heapBank && model.heapBank)
                             ? (uint32_t)(model.heapBankEnd - model.heapBank + 1)
                             : 0;
    uint32_t heapTotal = heapPages * (uint32_t)model.dataPageSize;
    [out appendString:@"\n; ── banked free-list heap config (from layout) ──\n"];
    [out appendFormat:
             @"heap_bank_first = $%02X\n"
             @"heap_bank_last  = $%02X\n"
             @"heap_bank_dynamic = $%02X\n" // 1 = claim banks on demand
             @"regC_heap_bank_first = $00\n"
             @"regC_heap_bank_last  = $00\n"
             @"heap_low  = $%04X\n"
             @"heap_end  = $%04X\n"
             @"regC_heap_low = $0000\n"
             @"regC_heap_end = $0000\n"
             @"heap_total_bytes    = $%04X\n"
             @"heap_total_bytes_b2 = $%02X\n"
             @"heap_total_bytes_b3 = $%02X\n",
             model.heapBank, model.heapBankEnd,
             model.heapBankDynamic ? 1 : 0,
             model.heapLow, model.heapTop,
             (unsigned)(heapTotal & 0xFFFF),
             (unsigned)((heapTotal >> 16) & 0xFF),
             (unsigned)((heapTotal >> 24) & 0xFF)];
    [out appendString:
             @"_tmp: .byte $00, $00\n"];

    // ── Lazy-link gate (size). Only embed the heap + ARC + bank runtime
    // when the program actually reaches it. A pure-computation program
    // (no new/delete, no retain/release) drops ~1.4 KB of unreferenced
    // runtime, matching the legacy path's lazy linking. The harness's own
    // _heap_init call and ARC retain/release/dealloc stubs are stripped to
    // match (markers @@LL-...@@, removed at the end of this method).
    // `generatedAsm` is the user backend code; the per-class / primitive
    // `new` stubs emitted above call _heap_alloc16, so any `new` symbol in
    // the module forces the heap in even when the user code only JSRs the
    // class stub (which lives outside generatedAsm). ARC's release path
    // frees through the heap, so usesARC implies usesHeap.
    BOOL (^refs)(NSString*) = ^BOOL(NSString* s) {
      return [generatedAsm rangeOfString:s].location != NSNotFound;
    };
    // The class-array banks (#636) stand on retain.asm's _obj_ptr/_obj_bank
    // and its hooks. As the port.
    BOOL usesARC = refs(@"JSR __xtc_retain") || refs(@"JSR __xtc_release") || refs(@"JSR __xtc_dealloc") || refs(@"JSR _obj_")
                   || usesClassArrayBanks(mod);
    BOOL hasNewSymbol = NO;
    for (XTIRSymbol* s in mod.symbols)
        if (s.kind == XTIRSymbolKindRuntimeHelper && [s.name hasPrefix:@"_xtc_new_"])
            {
            hasNewSymbol = YES;
            break;
            }
    BOOL usesHeap = usesARC || hasNewSymbol || refs(@"JSR _heap_alloc") || refs(@"JSR _heap_free") || refs(@"JSR _xtc_new_")
                    // `new` for a class local lowers to the generic `_xtc_alloc`
                    // (asm `JSR __xtc_alloc`); a program that calls it needs the
                    // heap even if it takes NO retain/release (e.g. a bare class
                    // local `C c = new C()` that ARC doesn't strong-manage). Without
                    // this, the heap runtime + `_heap_init` were stripped and `new`
                    // ran on an uninitialised free-list → garbage pointer → crash
                    // (bug 019, xt6502; masked on arm64 which always links libxt).
                    || refs(@"JSR __xtc_alloc");
    // The bank() intrinsic claims data banks through the same bitmap
    // allocator the heap uses (__xtc_bank → _bank_set), so it needs the
    // bank allocator even with no heap.
    BOOL usesBank = refs(@"JSR __xtc_bank") || refs(@"JSR _bank_");
    // Weak references: the backend emits JSR __xtc_weak_register/unregister
    // for `weak:T@` ivar stores. When present, link weak.asm's side-table
    // and arm retain.asm's zero-on-dealloc hook (private:docs/bugs/011 #6).
    BOOL usesWeak = refs(@"JSR __xtc_weak_register") || refs(@"JSR __xtc_weak_unregister");

    // {{zp.hp}}/{{zp.tmp}} live inside the layout's arc-scratch window
    // ($90-$99): the heap walk pointer at arc+6, the secondary pointer
    // at arc+8 (see xt.lnk's arc-scratch breakdown).
    uint16_t zpHp = model.zpArcScratchStart + 6;
    uint16_t zpTmp = model.zpArcScratchStart + 8;

    if (usesHeap || usesBank)
        {
        // Shared data-bank ownership bitmap — _bank_init / _bank_claim /
        // _bank_free that the on-demand heap and bank() use, plus the xt
        // bank driver.
        NSString* bankAlloc = [self readTemplateAtPath:@"xt6502/asm/heap/bank-alloc.asm"];
        [out appendString:bankAlloc];
        [out appendString:@"\n"];
        NSString* bankXt = [self readTemplateAtPath:@"xt6502/asm/heap/bank-xt.asm"];
        [out appendString:bankXt];
        [out appendString:@"\n"];
        }
    if (usesHeap)
        {
        NSString* heapSrc = caHooks([self readTemplateAtPath:@"xt6502/asm/heap/heap.asm"], mod);
        heapSrc = [heapSrc stringByReplacingOccurrencesOfString:@"{{zp.hp}}"
                                                     withString:[NSString stringWithFormat:@"$%02X", zpHp]];
        heapSrc = [heapSrc stringByReplacingOccurrencesOfString:@"{{zp.tmp}}"
                                                     withString:[NSString stringWithFormat:@"$%02X", zpTmp]];
        [out appendString:@"\n"];
        [out appendString:heapSrc];
        [out appendString:@"\n"];
        }
    if (usesARC)
        {
        NSString* retainSrc = [self readTemplateAtPath:@"xt6502/asm/heap/retain.asm"];
        retainSrc = [retainSrc stringByReplacingOccurrencesOfString:@"{{zp.tmp}}"
                                                         withString:[NSString stringWithFormat:@"$%02X", zpTmp]];
        retainSrc = [retainSrc stringByReplacingOccurrencesOfString:@"{{weak.zeroAllHook}}"
                                                         withString:usesWeak ? @"JSR _weak_zero_all_for"
                                                                             : @"; (driver: no weak side-table)"];
        retainSrc = [retainSrc stringByReplacingOccurrencesOfString:@"{{heap.objBankStash}}"
                                                         withString:@"STY _obj_bank"];
        retainSrc = caHooks(retainSrc, mod);
        [out appendString:retainSrc];
        [out appendString:@"\n"];
        if (usesClassArrayBanks(mod))
            {
            NSString* caSrc = [self readTemplateAtPath:@"xt6502/asm/heap/ca.asm"];
            caSrc = [caSrc stringByReplacingOccurrencesOfString:@"{{zp.tmp}}"
                                                     withString:[NSString stringWithFormat:@"$%02X", zpTmp]];
            [out appendString:caSrc];
            [out appendString:@"\n"];
            }
        }

        // ── NaN-aware float compare, linked only when referenced ─────────
        // MECH CMP gives 0 for an unordered pair as well as an equal one. Called with
        // the math page still mapped (operands in S0 at $4040 and S1 at $4048, the
        // result's low byte at $4050), these return that result, or $02 when it is 0
        // and either operand is a NaN — an all-ones exponent with a nonzero mantissa
        // (#695). Linked only when the code calls them.
        // The port's Runtime6502, byte for byte.
        if (refs(@"JSR __xtc_fpcmp4"))
            [out appendString:
            @"__xtc_fpcmp4:\n"
            @"    LDA $4050\n"
            @"    BNE __xtc_fpcmp4_r\n"
            @"    LDA $4043\n"
            @"    AND #$7F\n"
            @"    CMP #$7F\n"
            @"    BNE __xtc_fpcmp4_b\n"
            @"    LDA $4042\n"
            @"    BPL __xtc_fpcmp4_b\n"
            @"    AND #$7F\n"
            @"    ORA $4041\n"
            @"    ORA $4040\n"
            @"    BNE __xtc_fpcmp4_n\n"
            @"__xtc_fpcmp4_b:\n"
            @"    LDA $404B\n"
            @"    AND #$7F\n"
            @"    CMP #$7F\n"
            @"    BNE __xtc_fpcmp4_e\n"
            @"    LDA $404A\n"
            @"    BPL __xtc_fpcmp4_e\n"
            @"    AND #$7F\n"
            @"    ORA $4049\n"
            @"    ORA $4048\n"
            @"    BNE __xtc_fpcmp4_n\n"
            @"__xtc_fpcmp4_e:\n"
            @"    LDA #$00\n"
            @"    RTS\n"
            @"__xtc_fpcmp4_n:\n"
            @"    LDA #$02\n"
            @"__xtc_fpcmp4_r:\n"
            @"    RTS\n"
            ];
        if (refs(@"JSR __xtc_fpcmp8"))
            [out appendString:
            @"__xtc_fpcmp8:\n"
            @"    LDA $4050\n"
            @"    BNE __xtc_fpcmp8_r\n"
            @"    LDA $4047\n"
            @"    AND #$7F\n"
            @"    CMP #$7F\n"
            @"    BNE __xtc_fpcmp8_b\n"
            @"    LDA $4046\n"
            @"    AND #$F0\n"
            @"    CMP #$F0\n"
            @"    BNE __xtc_fpcmp8_b\n"
            @"    LDA $4046\n"
            @"    AND #$0F\n"
            @"    ORA $4045\n"
            @"    ORA $4044\n"
            @"    ORA $4043\n"
            @"    ORA $4042\n"
            @"    ORA $4041\n"
            @"    ORA $4040\n"
            @"    BNE __xtc_fpcmp8_n\n"
            @"__xtc_fpcmp8_b:\n"
            @"    LDA $404F\n"
            @"    AND #$7F\n"
            @"    CMP #$7F\n"
            @"    BNE __xtc_fpcmp8_e\n"
            @"    LDA $404E\n"
            @"    AND #$F0\n"
            @"    CMP #$F0\n"
            @"    BNE __xtc_fpcmp8_e\n"
            @"    LDA $404E\n"
            @"    AND #$0F\n"
            @"    ORA $404D\n"
            @"    ORA $404C\n"
            @"    ORA $404B\n"
            @"    ORA $404A\n"
            @"    ORA $4049\n"
            @"    ORA $4048\n"
            @"    BNE __xtc_fpcmp8_n\n"
            @"__xtc_fpcmp8_e:\n"
            @"    LDA #$00\n"
            @"    RTS\n"
            @"__xtc_fpcmp8_n:\n"
            @"    LDA #$02\n"
            @"__xtc_fpcmp8_r:\n"
            @"    RTS\n"
            ];

        // ── 64-bit integer pack, linked ONLY when referenced ──────────────
        // The i8/i16/i32 mul/div/mod pack above is included unconditionally: it is
        // small and nearly every program touches some of it. The 64-bit routines
        // are neither — a shift-and-add multiply and a restoring divide at eight
        // bytes are several hundred bytes each, and a program that never says i64
        // should not carry them. So they are pulled in the same way the heap and
        // ARC runtimes are: by scanning the generated asm for the calls.
        {
        NSArray<NSString*>* pack64 = @[
            @"u64/u64Add",
            @"u64/u64Sub",
            @"u64/u64Mul",
            @"u64/u64Div",
            @"u64/u64Mod",
            @"i64/i64Add",
            @"i64/i64Sub",
            @"i64/i64Mul",
            @"i64/i64Div",
            @"i64/i64Mod",
            @"i64/i64Abs",
        ];
        // The three shifts share one file — the back end calls them by the
        // unsigned name at every width, and they are useless separately.
        NSArray<NSString*>* shift64 = @[ @"u64Shl", @"u64LShr", @"u64AShr" ];
        NSMutableString* inc = [NSMutableString string];
        NSMutableString* alias = [NSMutableString string];
        for (NSString* rel in pack64)
            {
            NSString* name = rel.pathComponents.lastObject; // e.g. u64Mul
            if (!refs([NSString stringWithFormat:@"JSR _%@", name]))
                continue;
            [inc appendFormat:@".include \"xt6502/asm/%@.asm\"\n", rel];
            [alias appendFormat:@"_%@ = %@\n", name, name];
            }
        // The signed routines defer to their unsigned siblings, and Mod defers
        // to Div, so pull those in whenever a caller was found even if the
        // generated code never names them directly.
        for (NSString* name in shift64)
            {
            if (!refs([NSString stringWithFormat:@"JSR _%@", name]))
                continue;
            if ([inc rangeOfString:@"u64Shifts"].location == NSNotFound)
                [inc appendString:@".include \"xt6502/asm/u64/u64Shifts.asm\"\n"];
            // No alias: unlike the arithmetic routines, these are already
            // labelled `_u64Shl` etc., exactly as the back end calls them.
            }
        if (inc.length)
            {
            // CLOSE THE DEPENDENCY GRAPH. A routine reaches its siblings by
            // their BARE label — `i64Mod` does `JSR i64Div`, and the signed
            // add/sub/mul TAIL-CALL their unsigned twin with `JMP u64Add` —
            // so scanning the generated asm can never see those edges, and a
            // callee left out resolves to $0000. This used to be a flat
            // force-include of the four unsigned routines, which happened to
            // cover the JMP edges and missed i64Mod -> i64Div entirely: `i64 %`
            // linked i64Mod.asm whose `JSR i64Div` dangled, and the program
            // BRK'd at the first modulo, printing nothing at all. Found by the
            // differential fuzzer (seeds 960075, 960203).
            //
            // The edges are a TABLE, not a scan of the .asm files: this method
            // runs both in-process (the corpus sweep) and in xcc-cg-6502, and
            // sSupportRoot is not the same in both, so a file read that works
            // in one silently returns nil in the other — which is exactly how
            // the first version of this fix passed the subprocess path and
            // regressed int64_ops in-process. Re-derive the table with:
            //   grep -oE "J(SR|MP) _?[a-zA-Z][a-zA-Z0-9_]*" support/xt6502/asm/{i,u}64/*.asm
            NSDictionary<NSString*, NSArray<NSString*>*>* callees = @{
                @"i64/i64Add" : @[ @"u64/u64Add" ], // JMP
                @"i64/i64Sub" : @[ @"u64/u64Sub" ], // JMP
                @"i64/i64Mul" : @[ @"u64/u64Mul" ], // JMP
                @"i64/i64Div" : @[ @"u64/u64Div" ], // JSR
                @"i64/i64Mod" : @[ @"i64/i64Div" ], // JSR (which pulls u64Div in turn)
                @"u64/u64Mod" : @[ @"u64/u64Div" ], // JSR
            };
            NSMutableSet<NSString*>* have = [NSMutableSet set];
            for (NSString* rel in pack64)
                if ([inc rangeOfString:rel].location != NSNotFound)
                    [have addObject:rel];
            BOOL grew = YES;
            while (grew)
                {
                grew = NO;
                for (NSString* rel in [have copy])
                    {
                    for (NSString* cand in callees[rel] ?: @[])
                        {
                        if ([have containsObject:cand])
                            continue;
                        [have addObject:cand];
                        [inc appendFormat:@".include \"xt6502/asm/%@.asm\"\n", cand];
                        [alias appendFormat:@"_%@ = %@\n", cand.pathComponents.lastObject,
                                            cand.pathComponents.lastObject];
                        grew = YES;
                        }
                    }
                }
            [out appendString:inc];
            [out appendString:alias];
            }
        }

    if (usesWeak)
        {
        // weak.asm's intrusive list + the adapters that bridge the backend's
        // $84/$85/$86 (slot lo/hi/bank) + $87/$88/$89 (obj lo/hi/bank)
        // staging ABI to _weak_register's A/X/Y + _weak_slot/_weak_slot_bank
        // ABI. There is no table any more, so nothing to size and no arrays
        // to emit: the chain lives in the slots themselves and its head in
        // the object's heap-block header.
        NSString* weakSrc = [self readTemplateAtPath:@"xt6502/asm/weak/weak.asm"];
        weakSrc = [weakSrc stringByReplacingOccurrencesOfString:@"{{zp.tmp}}"
                                                     withString:[NSString stringWithFormat:@"$%02X", zpTmp]];
        weakSrc = caHooks(weakSrc, mod);
        [out appendString:weakSrc];
        [out appendString:
                 @"__xtc_weak_register:\n"
                 @"    LDA $84\n    STA _weak_slot\n"
                 @"    LDA $85\n    STA _weak_slot+1\n"
                 @"    LDA $86\n    STA _weak_slot_bank\n"
                 @"    LDA $87\n    LDX $88\n    LDY $89\n"
                 @"    JMP _weak_register\n"
                 // The slot's BANK matters to unregister now: it walks the links
                 // that live in front of the slot, so the slot's bank has to be
                 // mapped. The side-table version only ever compared main-RAM
                 // bytes and could get away with ignoring it.
                 @"__xtc_weak_unregister:\n"
                 @"    LDA $84\n    STA _weak_slot\n"
                 @"    LDA $85\n    STA _weak_slot+1\n"
                 @"    LDA $86\n    STA _weak_slot_bank\n"
                 @"    JMP _weak_unregister\n"
                 @"__xtc_weak_load:\n"
                 @"    LDY #$00\n    LDA ($84),Y\n    PHA\n"
                 @"    INY\n    LDA ($84),Y\n    TAX\n"
                 @"    INY\n    LDA ($84),Y\n    TAY\n"
                 @"    PLA\n    RTS\n\n"];
        }

    BOOL (^uses)(NSString*) = ^BOOL(NSString* rt) {
      return [generatedAsm containsString:
                               [NSString stringWithFormat:@"JSR _%@", rt]] ||
             [generatedAsm containsString:
                               [NSString stringWithFormat:@"JSR %@", rt]];
    };

    NSMutableSet<NSString*>* neededFloatExtras = [NSMutableSet set];
    if (uses(@"fpSin") || uses(@"fpCos") || uses(@"fpTan") || uses(@"fpAtan"))
        [neededFloatExtras addObject:@"fpTrig"];
    if (uses(@"fpSqrt"))
        [neededFloatExtras addObject:@"fpSqrt"];
    if (uses(@"fpAbs"))
        [neededFloatExtras addObject:@"fpAbs"];
    if (uses(@"fpMod"))
        [neededFloatExtras addObject:@"fpMod"];

    BOOL needDouble =
        [generatedAsm containsString:@"JSR _dp"] ||
        [generatedAsm containsString:@"JSR dp"] ||
        uses(@"u32ToDp") || uses(@"i32ToDp") || uses(@"u16ToDp") ||
        uses(@"i16ToDp") || uses(@"u8ToDp") || uses(@"i8ToDp") ||
        uses(@"dpToFp") || uses(@"fpToDp") || uses(@"asc2dp");

    NSArray<NSString*>* floatNames = @[
        @"u32ToFp", @"i32ToFp", @"i16ToFp", @"i8ToFp", @"u16ToFp", @"u8ToFp",
        @"fpToI32", @"fpAdd", @"fpSub", @"fpMul", @"fpDiv", @"fpCmp", @"fp2Asc",
        @"asc2fp"
    ];
    BOOL needFloat = needDouble || neededFloatExtras.count > 0;
    if (!needFloat)
        for (NSString* n in floatNames)
            if (uses(n))
                {
                needFloat = YES;
                break;
                }
    NSArray<NSString*>* doubleNames = @[
        @"dpAdd", @"dpSub", @"dpMul", @"dpDiv", @"dpCmp", @"dp2Asc",
        @"dpToFp", @"fpToDp", @"i8ToDp", @"i16ToDp", @"i32ToDp",
        @"u8ToDp", @"u16ToDp", @"u32ToDp", @"dpSqrt", @"dpMod", @"asc2dp"
    ];

    NSMutableArray<NSString*>* extrasLinked = [NSMutableArray array];
    if ([neededFloatExtras containsObject:@"fpTrig"])
        [extrasLinked addObjectsFromArray:@[ @"fpSin", @"fpCos", @"fpTan", @"fpAtan" ]];
    if ([neededFloatExtras containsObject:@"fpSqrt"])
        [extrasLinked addObject:@"fpSqrt"];
    if ([neededFloatExtras containsObject:@"fpAbs"])
        [extrasLinked addObject:@"fpAbs"];
    if ([neededFloatExtras containsObject:@"fpMod"])
        [extrasLinked addObject:@"fpMod"];

    if (needFloat || needDouble)
        {
        [out appendString:@"\n; ── Banked-runtime thunks (task #121) ──\n"];
        if (needFloat)
            {
            [self appendBankedRuntimeThunksInto:out
                                     entryNames:floatNames
                                     bankSymbol:@"__bank_fpRuntime"];
            [self appendBankedRuntimeThunksInto:out
                                     entryNames:extrasLinked
                                     bankSymbol:@"__bank_fpRuntime"];
            }
        if (needDouble)
            [self appendBankedRuntimeThunksInto:out
                                     entryNames:doubleNames
                                     bankSymbol:@"__bank_dpRuntime"];
        }

    [out appendString:@"\n"];
    [out appendString:generatedAsm];

    if (needFloat || needDouble)
        [out appendString:@"\n; ── Banked float/double runtime (task #121) ──\n"];
    if (needFloat)
        {
        [out appendString:@".bank fpRuntime\n"];
        for (NSString* name in floatNames)
            [out appendFormat:@".include \"xt6502/asm/float/%@.asm\"\n", name];
        if ([neededFloatExtras containsObject:@"fpTrig"])
            {
            [out appendString:@".include \"xt6502/asm/float/fpTrig.asm\"\n"];
            [out appendString:@".include \"xt6502/asm/float/fpTrigReduce.asm\"\n"];
            }
        if ([neededFloatExtras containsObject:@"fpSqrt"])
            [out appendString:@".include \"xt6502/asm/float/fpSqrt.asm\"\n"];
        if ([neededFloatExtras containsObject:@"fpAbs"])
            [out appendString:@".include \"xt6502/asm/float/fpAbs.asm\"\n"];
        if ([neededFloatExtras containsObject:@"fpMod"])
            [out appendString:@".include \"xt6502/asm/float/fpMod.asm\"\n"];
        }
    if (needDouble)
        {
        [out appendString:@".bank dpRuntime\n"];
        for (NSString* name in doubleNames)
            [out appendFormat:@".include \"xt6502/asm/double/%@.asm\"\n", name];
        }

    // Strip the harness's heap-init call / ARC stubs the program doesn't
    // reach, so the prepended startup matches the embedded runtime above.
    // Both are bracketed by @@LL-...@@ marker comments in the harness.
    void (^strip)(NSString*, NSString*) = ^(NSString* b, NSString* e) {
      NSRange rb = [out rangeOfString:b];
      NSRange re = [out rangeOfString:e];
      if (rb.location != NSNotFound && re.location != NSNotFound && re.location >= rb.location)
          {
          [out deleteCharactersInRange:
                   NSMakeRange(rb.location, NSMaxRange(re) - rb.location)];
          }
    };
    if (!usesHeap)
        strip(@"; @@LL-HEAPINIT-BEGIN@@", @"; @@LL-HEAPINIT-END@@");
    if (!usesARC)
        strip(@"; @@LL-ARC-BEGIN@@", @"; @@LL-ARC-END@@");
    return out;
    }

@end
