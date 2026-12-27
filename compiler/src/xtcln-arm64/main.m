/****************************************************************************\
|* xtcln-arm64 — the self-hosted arm64/macOS linker.
|*
|* The last stage of the `--self-host` pipeline (private:docs/Design/native-toolchain.md):
|* assembles an arm64 `.s`, lays it out into a signed Mach-O MH_EXECUTE, and
|* writes it — with NO external toolchain (no clang, no system as, no codesign).
|* The `xtc` dispatcher spawns this in place of clang, exactly as it spawns `xta`
|* for the 6502 target.
|*
|* Usage:  xtcln-arm64 <input.s> <output>
|*
|* The input `.s` already has the hand-written runtime (crt-macos.s) prepended by
|* the driver, so its entry symbol is `_xtc_start` (falling back to `_main`).
\****************************************************************************/

#import <Foundation/Foundation.h>
#import "XAArm64Assembler.h"
#import "XTMachOWriter.h"
#import "XTElfArm64Writer.h"
#import "XTDupCheck.h"

// A symbol reference in a pulled object resolves to: its real name if external or
// undefined (cross-object / import), or a per-object-unique name if it's a LOCAL
// definition (e.g. `l_.str` — Mach-O emits its relocs as r_extern with a symtab
// index, but the symbol itself is non-external and would clash across members).
static NSString *taggedSym(NSDictionary *symdef, NSString *realName, NSUInteger oi) {
    BOOL localDef = ![symdef[@"ext"] boolValue] && [symdef[@"where"] intValue] != 0;
    return localDef ? [NSString stringWithFormat:@"__L%lu$%@", (unsigned long)oi, realName] : realName;
}

// Translate one __text relocation of a pulled static-archive object (index `oi`)
// into an XAArm64Fixup against the merged image. `base` is where the object's
// __text was appended. Returns nil for a reloc kind we don't handle yet (→ the
// caller fails the link so the driver retries with clang).
static XAArm64Fixup *objectRelocFixup(NSDictionary *r, uint64_t base, NSDictionary *obj, NSUInteger oi) {
    int type = [r[@"type"] intValue], ext = [r[@"extern"] intValue];
    NSArray<NSString *> *names = obj[@"symnames"];
    NSArray<NSDictionary *> *defs = obj[@"symdefs"];
    uint32_t symnum = (uint32_t)[r[@"symnum"] unsignedIntValue];
    // Only symbol-indexed (r_extern) BRANCH26/PAGE21/PAGEOFF12 are handled — they
    // map straight onto the assembler's own fixup kinds. Section-relative relocs
    // (r_extern=0) and GOT/UNSIGNED are not, and force the clang fallback.
    if (!ext || symnum >= names.count) return nil;
    XAArm64FixupKind kind;
    switch (type) {
        case 2: kind = XAArm64FixupBranch26;   break;   // ARM64_RELOC_BRANCH26
        case 3: kind = XAArm64FixupPage21;     break;   // ARM64_RELOC_PAGE21
        case 4: kind = XAArm64FixupPageOff12;  break;   // ARM64_RELOC_PAGEOFF12
        default: return nil;                            // GOT/UNSIGNED/ADDEND/… → later
    }
    XAArm64Fixup *f = [XAArm64Fixup new];
    f.offset = base + (uint64_t)[r[@"off"] longLongValue];
    f.kind = kind; f.symbol = taggedSym(defs[symnum], names[symnum], oi); f.scale = 0;
    // PAGEOFF12 patches an instruction's imm12: an unsigned-offset load/store
    // scales it by the access size (so `ldr x,[b,#off]` needs off>>3), while an
    // `add` is unscaled. Read the target instruction to pick the scale.
    if (kind == XAArm64FixupPageOff12) {
        NSData *t = obj[@"text"]; uint64_t off = (uint64_t)[r[@"off"] longLongValue];
        if (off + 4 <= t.length) {
            const uint8_t *p = (const uint8_t *)t.bytes + off;
            uint32_t insn = p[0]|(p[1]<<8)|(p[2]<<16)|((uint32_t)p[3]<<24);
            if ((insn & 0x3B000000u) == 0x39000000u) {          // LDR/STR unsigned offset
                f.scale = insn >> 30;                           // size field (0..3)
                if (f.scale==0 && ((insn>>26)&1) && ((insn>>23)&1)) f.scale = 4;  // 128-bit SIMD
            }
        }
    }
    return f;
}

// Merge explicit objects and pull archive members, into the assembler's own
// model. Shared by the EXECUTABLE and the DYLIB paths — a second copy of
// relocation merging is the kind that drifts, and the dylib path having no
// copy at all is what made `--emit-lib` silently ignore -Wl objects.
//   0 = merged, 1 = error already reported, 2 = something the in-house link
//   cannot express (the driver falls back to clang).

// Bug 066: place the assembler's __mod_init_func pointer array at the END of
// the merged __data and shift its fixups to match. It goes last because every
// object and archive appends its own data during the merge — a range recorded
// at assembly time would stop being the tail as soon as anything else
// contributed. Returns its byte length, which the writer needs to know how much
// of the tail gets the S_MOD_INIT_FUNC_POINTERS section.

// Bug 069: give the ObjC metadata its section identity back.
//
// The object reader concatenates every __DATA/__TEXT-literal section of an
// input object into one anonymous blob — which is why the runtime never uniqued
// a selector: it locates __objc_selrefs BY SECTION, and a selref arriving as
// plain __data keeps its build-time pointer, so every message send misses.
//
// A Mach-O section is a contiguous range, and the blob interleaves ObjC runs
// with ordinary data, so identity cannot simply be asserted over the existing
// layout: the bytes have to be REGROUPED — all ordinary data first, then each
// __objc_* section gathered from every object it came from. Everything that
// names a byte position then has to move with it, which is every data symbol
// and every Pointer64 fixup (the only kind that addresses data; the rest patch
// instructions in __text).
//
// Returns the section table for the writer: name → {seg, flags, off, size} in
// FINAL blob coordinates. Empty when the link has no ObjC content, in which
// case nothing moves and the image is byte-identical to before.
static NSArray<NSDictionary *> *repartitionObjcSections(
        NSMutableData *mdata, NSArray<NSDictionary *> *ranges,
        NSMutableDictionary<NSString *, NSNumber *> *msyms,
        NSSet<NSString *> *mdataSyms,
        NSMutableArray<XAArm64Fixup *> *mfix) {
    // The merge's alignment marks are not sections: set them aside.
    NSMutableArray<NSDictionary *> *anchors = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *real = [NSMutableArray array];
    for (NSDictionary *r in ranges)
        [([r[@"name"] isEqualToString:@"@align"] ? anchors : real) addObject:r];
    ranges = real;
    if (ranges.count == 0) return @[];

    // 1. Sort the ObjC runs by position and mark the bytes they own.
    NSArray<NSDictionary *> *sorted = [ranges sortedArrayUsingComparator:
        ^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"off"] compare:b[@"off"]];
        }];
    NSUInteger total = mdata.length;
    NSMutableIndexSet *owned = [NSMutableIndexSet indexSet];
    for (NSDictionary *r in sorted) {
        NSUInteger off = [r[@"off"] unsignedIntegerValue], sz = [r[@"size"] unsignedIntegerValue];
        if (off + sz > total) return @[];                 // malformed; leave it alone
        if (sz) [owned addIndexesInRange:NSMakeRange(off, sz)];
    }

    // 2. Lay the new blob out: ordinary data in its original order, then each
    //    named section with all of its runs adjacent.
    const uint8_t *src = mdata.bytes;
    NSMutableData *out = [NSMutableData data];
    // old offset -> new offset, as (oldStart, len, newStart) moves.
    NSMutableArray<NSArray<NSNumber *> *> *moves = [NSMutableArray array];
    NSUInteger i = 0;
    while (i < total) {
        if ([owned containsIndex:i]) { i++; continue; }
        NSUInteger run = i;
        while (i < total && ![owned containsIndex:i]) i++;
        // Bug 140: keep every byte's alignment class. Pulling an odd-sized
        // ObjC run (__objc_methname is a string pool) out from between two
        // ordinary runs slid everything after it by that odd amount, so a
        // __cfstring constant landed on an odd address and UIApplicationMain
        // died in CFStringGetLength2 with EXC_ARM_DA_ALIGN — in BOTH linkers,
        // identically. A run is re-laid at the same offset modulo 16 it had.
        //
        // More than 16 where an object the run holds asked for it: an object
        // whose data holds a page-aligned global array (gpu-globals) was put
        // on a page by the merge, and must stay on one, or Metal copies the
        // array instead of sharing it. The merge leaves an "@align" mark at
        // each such object's base. Every image's class tables made a run
        // before such an object the common case (#34).
        NSUInteger al = 16;
        for (NSDictionary *r in anchors) {
            NSUInteger a = [r[@"off"] unsignedIntegerValue], need = [r[@"flags"] unsignedIntegerValue];
            if (a >= run && a < i && need > al) al = need;
        }
        while ((out.length & (al - 1)) != (run & (al - 1))) { uint8_t z = 0; [out appendBytes:&z length:1]; }
        [moves addObject:@[@(run), @(i - run), @(out.length)]];
        [out appendBytes:src + run length:i - run];
    }

    NSMutableArray<NSString *> *order = [NSMutableArray array];   // first-seen order
    NSMutableDictionary<NSString *, NSMutableArray<NSDictionary *> *> *byName =
        [NSMutableDictionary dictionary];
    for (NSDictionary *r in sorted) {
        NSString *nm = r[@"name"];
        if (!byName[nm]) { byName[nm] = [NSMutableArray array]; [order addObject:nm]; }
        [byName[nm] addObject:r];
    }

    NSMutableArray<NSDictionary *> *sections = [NSMutableArray array];
    for (NSString *nm in order) {
        while (out.length & 7) { uint8_t z = 0; [out appendBytes:&z length:1]; }
        NSUInteger start = out.length;
        NSDictionary *first = byName[nm].firstObject;
        for (NSDictionary *r in byName[nm]) {
            NSUInteger off = [r[@"off"] unsignedIntegerValue], sz = [r[@"size"] unsignedIntegerValue];
            if (!sz) continue;
            [moves addObject:@[@(off), @(sz), @(out.length)]];
            [out appendBytes:src + off length:sz];
        }
        [sections addObject:@{@"name":nm, @"seg":first[@"seg"], @"flags":first[@"flags"],
                              @"off":@(start), @"size":@(out.length - start)}];
    }

    // 3. Move everything that names a byte position.
    NSNumber *(^remap)(NSUInteger) = ^NSNumber *(NSUInteger old) {
        for (NSArray<NSNumber *> *m in moves) {
            NSUInteger st = m[0].unsignedIntegerValue, len = m[1].unsignedIntegerValue;
            if (old >= st && old < st + len)
                return @(m[2].unsignedIntegerValue + (old - st));
        }
        return nil;                                       // not in the blob
    };
    for (NSString *nm in msyms.allKeys) {
        if (![mdataSyms containsObject:nm]) continue;
        NSNumber *n = remap(msyms[nm].unsignedIntegerValue);
        if (n) msyms[nm] = n;
    }
    for (XAArm64Fixup *f in mfix) {
        if (f.kind != XAArm64FixupPointer64) continue;    // the only data-addressing kind
        NSNumber *n = remap((NSUInteger)f.offset);
        if (n) f.offset = n.unsignedLongLongValue;
    }

    [mdata setData:out];
    return sections;
}

// The class tables' runs (#34). Each module's back end puts its vtables and
// itables between `___xt_vtbl_lo` and `___xt_vtbl_hi`: the unit's own pair is
// as named, a merged object's carries its tag (`__L<n>$___xt_vtbl_lo`). Each
// run becomes a range of the __xt_vtbl section, which the repartition then
// gathers into one: a checked build's vtable check finds every loaded image's
// tables by that section.
static void addVtblRuns(NSMutableDictionary<NSString *, NSNumber *> *msyms,
                        NSMutableArray<NSDictionary *> *mObjc) {
    NSString *lo = @"___xt_vtbl_lo", *hi = @"___xt_vtbl_hi";
    NSMutableDictionary<NSString *, NSNumber *> *hiFix = [NSMutableDictionary dictionary];
    for (NSString *l in msyms) {
        if (![l isEqualToString:lo] && !([l hasPrefix:@"__L"] && [l hasSuffix:[@"$" stringByAppendingString:lo]]))
            continue;
        NSString *h = [[l substringToIndex:l.length - lo.length] stringByAppendingString:hi];
        if (!msyms[h]) continue;
        NSUInteger a = msyms[l].unsignedIntegerValue, b = msyms[h].unsignedIntegerValue;
        if (b <= a) continue;
        [mObjc addObject:@{@"name":@"__xt_vtbl", @"seg":@"__DATA", @"flags":@(0),
                           @"off":@(a), @"size":@(b - a)}];
        // The end label sits just past the run, often at the very end of the
        // data, where no move of the repartition covers it. It has done its
        // job; put it at the run's start, which moves with the run.
        hiFix[h] = @(a);
    }
    [msyms addEntriesFromDictionary:hiFix];
}

// Bug 642: the program's COMMON symbols (its zero-initialised globals) get
// their storage AFTER everything in `mdata`, as offsets past its end, and the
// writer lays that run out as a __bss zero-fill section — in memory, not in
// the file. Called after appendModInit, so the mod-init array stays the data
// tail the writer expects. A name a merged object defined strongly keeps that
// definition (a strong def beats a common). Returns the run's length.
static NSUInteger allocateBss(NSArray<NSDictionary *> *commons, NSMutableData *mdata,
                              NSMutableDictionary<NSString *, NSNumber *> *msyms,
                              NSMutableSet<NSString *> *mdataSyms) {
    NSUInteger cursor = 0;
    for (NSDictionary *c in commons) {
        NSString *nm = c[@"name"];
        if (msyms[nm]) continue;
        uint64_t sz = [c[@"size"] unsignedLongLongValue], al = 1ull << [c[@"align"] unsignedLongLongValue];
        if (al < 8) al = 8;
        while (cursor % al) cursor++;
        msyms[nm] = @(mdata.length + cursor); [mdataSyms addObject:nm];
        cursor += sz;
    }
    return cursor;
}

// The program's own constructors, then the linked objects' (objMi, its fixups
// against objMi), in the order the port's merge leaves them.
static NSUInteger appendModInit(XAArm64Assembler *as, NSMutableData *mdata,
                                NSMutableArray<XAArm64Fixup *> *mfix,
                                NSData *objMi, NSArray<XAArm64Fixup *> *objMiFix) {
    NSData *mi = as.modInitData;
    if (mi.length + objMi.length == 0) return 0;
    while (mdata.length & 7) { uint8_t z = 0; [mdata appendBytes:&z length:1]; }
    uint64_t base = mdata.length;
    [mdata appendData:mi];
    for (XAArm64Fixup *f in as.modInitFixups) {
        XAArm64Fixup *g = [XAArm64Fixup new];
        g.offset = base + f.offset; g.symbol = f.symbol;
        g.kind = f.kind; g.scale = f.scale; g.addend = f.addend;
        [mfix addObject:g];
    }
    uint64_t obase = base + mi.length;
    if (objMi.length) [mdata appendData:objMi];
    for (XAArm64Fixup *f in objMiFix) {
        XAArm64Fixup *g = [XAArm64Fixup new];
        g.offset = obase + f.offset; g.symbol = f.symbol;
        g.kind = f.kind; g.scale = f.scale; g.addend = f.addend;
        [mfix addObject:g];
    }
    // The large globals' constructors first (#646): each object's
    // ___xt_large_init (`__L<n>$___xt_large_init` once merged) ahead of every
    // other constructor, one 8-byte slot with one fixup each; a list of any
    // other shape, or with none, is left as it is. As the port's
    // largeInitsFirst.
    NSUInteger total = mi.length + objMi.length;
    NSMutableArray<XAArm64Fixup *> *mine = [NSMutableArray array];
    for (XAArm64Fixup *f in mfix)
        if (f.offset >= base && f.offset < base + total) [mine addObject:f];
    BOOL (^isLarge)(NSString *) = ^BOOL(NSString *nm) {
        return [nm isEqualToString:@"___xt_large_init"] || [nm hasSuffix:@"$___xt_large_init"];
    };
    if (mine.count >= 2 && total == mine.count * 8) {
        NSMutableArray<XAArm64Fixup *> *order = [NSMutableArray array];
        for (int pass = 0; pass < 2; pass++)
            for (XAArm64Fixup *f in mine)
                if (isLarge(f.symbol) == (pass == 0)) [order addObject:f];
        if (isLarge(order[0].symbol)) {
            NSData *old = [mdata subdataWithRange:NSMakeRange(base, total)];
            uint8_t *dst = (uint8_t *)mdata.mutableBytes + base;
            for (NSUInteger k = 0; k < order.count; k++) {
                memcpy(dst + k * 8, (const uint8_t *)old.bytes + (order[k].offset - base), 8);
                order[k].offset = base + k * 8;
            }
            // In the list too, in the new order, as the port's.
            [mfix removeObjectsInArray:mine];
            [mfix addObjectsFromArray:order];
        }
    }
    return total;
}

static XAArm64Fixup *stubFixup(uint64_t off, XAArm64FixupKind kind, NSString *sym, uint32_t scale) {
    XAArm64Fixup *f = [XAArm64Fixup new];
    f.offset = off; f.kind = kind; f.symbol = sym; f.scale = scale;
    return f;
}

static void appendWord(NSMutableData *t, uint32_t w) {
    uint8_t b[4] = { (uint8_t)w, (uint8_t)(w >> 8), (uint8_t)(w >> 16), (uint8_t)(w >> 24) };
    [t appendBytes:b length:4];
}

// clang's Objective-C selector stubs (#40): a call to `_objc_msgSend$sel` that
// nothing defines is a stub Apple's linker makes, so this one makes it too.
// Each selector gets its name in __objc_methname, a slot in __objc_selrefs
// pointing at the name (the runtime registers it at load and writes the
// selector back), and a stub under the call's name: `adrp x1, ref@PAGE;
// ldr x1, [x1, ref@PAGEOFF]; b _objc_msgSend`. Selectors go in the order their
// first call appears among the fixups (the port's MachOLink.selectorStubs).
static void makeSelectorStubs(NSMutableData *mtext, NSMutableData *mdata,
                              NSMutableDictionary<NSString *, NSNumber *> *msyms,
                              NSMutableSet<NSString *> *mdataSyms,
                              NSMutableArray<XAArm64Fixup *> *mfix,
                              NSMutableArray<NSDictionary *> *mObjc) {
    NSString *pre = @"_objc_msgSend$";
    NSMutableArray<NSString *> *stubs = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (XAArm64Fixup *f in mfix) {
        NSString *s = f.symbol;
        if (!s || s.length <= pre.length || ![s hasPrefix:pre]) continue;
        if (msyms[s] || [seen containsObject:s]) continue;
        [seen addObject:s]; [stubs addObject:s];
    }
    if (!stubs.count) return;
    uint8_t z = 0;
    NSMutableArray<NSString *> *names = [NSMutableArray array], *refs = [NSMutableArray array];
    while (mdata.length & 15) [mdata appendBytes:&z length:1];
    uint64_t nbase = mdata.length;
    for (NSString *s in stubs) {
        NSString *sel = [s substringFromIndex:pre.length];
        NSString *nm = [@"__xc_selname$" stringByAppendingString:sel];
        msyms[nm] = @(mdata.length); [mdataSyms addObject:nm]; [names addObject:nm];
        const char *c = sel.UTF8String;
        [mdata appendBytes:c length:strlen(c) + 1];
        [refs addObject:[@"__xc_selref$" stringByAppendingString:sel]];
    }
    [mObjc addObject:@{@"name":@"__objc_methname", @"seg":@"__TEXT", @"flags":@(2),
                       @"off":@(nbase), @"size":@(mdata.length - nbase)}];
    while (mdata.length & 7) [mdata appendBytes:&z length:1];
    uint64_t rbase = mdata.length;
    for (NSUInteger k = 0; k < stubs.count; k++) {
        msyms[refs[k]] = @(mdata.length); [mdataSyms addObject:refs[k]];
        [mfix addObject:stubFixup(mdata.length, XAArm64FixupPointer64, names[k], 0)];
        uint8_t slot[8] = {0};
        [mdata appendBytes:slot length:8];
    }
    // S_LITERAL_POINTERS, no dead strip: what clang gives its own selrefs.
    [mObjc addObject:@{@"name":@"__objc_selrefs", @"seg":@"__DATA", @"flags":@(0x10000005),
                       @"off":@(rbase), @"size":@(mdata.length - rbase)}];
    while (mtext.length & 3) [mtext appendBytes:&z length:1];
    for (NSUInteger k = 0; k < stubs.count; k++) {
        uint64_t at = mtext.length;
        msyms[stubs[k]] = @(at);
        [mfix addObject:stubFixup(at, XAArm64FixupPage21, refs[k], 0)];
        [mfix addObject:stubFixup(at + 4, XAArm64FixupPageOff12, refs[k], 3)];
        [mfix addObject:stubFixup(at + 8, XAArm64FixupBranch26, @"_objc_msgSend", 0)];
        appendWord(mtext, 0x90000001u);   // adrp x1, ref@PAGE
        appendWord(mtext, 0xF9400021u);   // ldr x1, [x1, ref@PAGEOFF]
        appendWord(mtext, 0x14000000u);   // b _objc_msgSend
    }
}

// The definitions every image carrying them shares (the assembler's weak
// definitions, #1696): reached through the GOT so dyld binds every image's
// uses to one copy, so the merge leaves their GOT loads as they are even
// though the image defines them. As the port's MachOLink.setKeepGot.
static NSSet<NSString *> *gKeepGot;

static int mergeMachOInputs(NSArray<NSString *> *objectFiles,
                            NSArray<NSString *> *archives,
                            NSMutableData *mtext, NSMutableData *mdata,
                            NSMutableDictionary<NSString *, NSNumber *> *msyms,
                            NSMutableSet<NSString *> *mdataSyms,
                            NSMutableArray<XAArm64Fixup *> *mfix,
                            NSMutableArray<NSDictionary *> *mObjc,
                            NSMutableArray<XAArm64Fixup *> *gotFixups,
                            NSMutableData *objMi,
                            NSMutableArray<XAArm64Fixup *> *objMiFix) {
    if (!archives.count && !objectFiles.count) return 0;
        NSMutableArray<NSDictionary *> *allObjs = [NSMutableArray array];
        // Explicit objects go in FIRST and are marked forced, so they merge
        // whether or not anything references them: a .o on the command line
        // is a statement that it belongs in the image.
        NSMutableSet<NSNumber *> *forced = [NSMutableSet set];
        // A named object's first definition of each name and where it came
        // from (#663): name -> @[object, origin].
        NSMutableDictionary<NSString *, NSArray *> *firstOrigin = [NSMutableDictionary dictionary];
        for (NSString *op in objectFiles) {
            NSDictionary *o = [XTMachOWriter objectAtPath:op];
            if (!o) {
                fprintf(stderr, "xcc-ln-arm64: error: '%s' is not a readable arm64 object\n",
                        op.UTF8String);
                return 1;
            }
            [forced addObject:@(allObjs.count)];
            [allObjs addObject:o];
        }
        for (NSString *ap in archives) {
            NSArray<NSDictionary *> *o = [XTMachOWriter objectsInArchive:ap];
            if (o) [allObjs addObjectsFromArray:o];
            else fprintf(stderr, "xcc-ln-arm64: note: '%s' is not a parseable archive\n", ap.UTF8String);
        }
        NSMutableSet<NSString *> *needed = [NSMutableSet set];
        void (^refresh)(void) = ^{
            [needed removeAllObjects];
            for (XAArm64Fixup *f in mfix) if (f.symbol && !msyms[f.symbol]) [needed addObject:f.symbol];
        };
        refresh();
        NSMutableSet<NSNumber *> *pulled = [NSMutableSet set];
        // Common-symbol resolution across objects (bug 177): the size of the
        // common currently registered for a name, and the names a STRONG data
        // def has claimed (a strong def wins over any common).
        NSMutableDictionary<NSString *, NSNumber *> *commonSizes = [NSMutableDictionary dictionary];
        NSMutableSet<NSString *> *strongDataDefs = [NSMutableSet set];
        BOOL progress = YES;
        // `forced.count` keeps the loop entered even when nothing is undefined
        // yet — an explicit object still has to be merged.
        while (progress && (needed.count || forced.count)) {
            progress = NO;
            for (NSUInteger oi = 0; oi < allObjs.count; oi++) {
                if ([pulled containsObject:@(oi)]) continue;
                NSDictionary *obj = allObjs[oi];
                NSDictionary<NSString *, NSNumber *> *osyms = obj[@"symbols"];
                NSDictionary<NSString *, NSNumber *> *odsyms = obj[@"datasyms"];
                BOOL defines = [forced containsObject:@(oi)];
                if (!defines) for (NSString *s in osyms)  if ([needed containsObject:s]) { defines = YES; break; }
                if (!defines) for (NSString *s in odsyms) if ([needed containsObject:s]) { defines = YES; break; }
                if (!defines) continue;
                [forced removeObject:@(oi)];
                [pulled addObject:@(oi)];
                (void)osyms; (void)odsyms;
                // Append __text (4-aligned) and the __data blob (16-aligned).
                // 16, not 8: the blob concatenates each section at its own
                // alignment RELATIVE to the blob start, and a 16-byte literal
                // (S_16BYTE_LITERALS — clang parks SIMD constant vectors there,
                // e.g. mbedtls's constant-time base64 range bounds) is only
                // truly 16-aligned if the blob itself starts 16-aligned. An
                // `ldr q,[x,#off]` encodes off>>4, so a blob landing 8-but-not-
                // 16-aligned makes the vector load read 16 bytes off — garbage
                // constants, and layout-dependent (it aligned by luck before).
                while (mtext.length & 3) { uint8_t z=0; [mtext appendBytes:&z length:1]; }
                uint64_t base = mtext.length;
                [mtext appendData:obj[@"text"]];
                NSData *odata = obj[@"data"]; uint64_t dbase = mdata.length;
                if (odata.length) {
                    uint64_t pm = [obj[@"pagemask"] unsignedLongLongValue];
                    if (pm < 15) pm = 15;
                    while (mdata.length & pm) { uint8_t z=0; [mdata appendBytes:&z length:1]; }
                    dbase = mdata.length; [mdata appendData:odata];
                }
                // Bug 069: remember where this object's __objc_* sections landed,
                // in MERGED coordinates — recorded after the append, so `dbase`
                // is the padded base actually used. The repartition below puts
                // their section identity back; the runtime finds its metadata by
                // that identity and does nothing without it.
                // An object that asked for more than 16-byte alignment (a page,
                // for a gpu-globals array): the repartition keeps its base on
                // that boundary when it moves the data (#34).
                if (odata.length && [obj[@"pagemask"] unsignedLongLongValue] > 15)
                    [mObjc addObject:@{@"name":@"@align", @"seg":@"", @"flags":@([obj[@"pagemask"] unsignedLongLongValue] + 1),
                                       @"off":@(dbase), @"size":@(0)}];
                for (NSDictionary *r in obj[@"objcranges"])
                    [mObjc addObject:@{@"name":r[@"name"], @"seg":r[@"seg"], @"flags":r[@"flags"],
                                       @"off":@(dbase + [r[@"off"] unsignedLongLongValue]),
                                       @"size":r[@"size"]}];
                // Register EVERY defined symbol at its merged address: external
                // names as-is (cross-object / for the program), local names under
                // a per-object tag (unique). Data symbols also join mdataSyms so
                // symAddr uses the __DATA base.
                NSArray<NSString *> *snames = obj[@"symnames"];
                NSArray<NSDictionary *> *sdefs = obj[@"symdefs"];
                // Where this named object's definitions came from (#663);
                // archive members are a pool, where the first stands.
                BOOL named = oi < objectFiles.count;
                NSString *label = named ? objectFiles[oi] : @"an archive member";
                NSDictionary<NSString *, NSString *> *org = named ? XTDupOrigins(label) : nil;
                for (NSUInteger si=0; si<snames.count; si++) {
                    NSDictionary *sd = sdefs[si]; int where=[sd[@"where"] intValue];
                    NSString *rn = snames[si];
                    if (where==0 || !rn.length) continue;      // undef
                    NSString *nm = taggedSym(sd, rn, oi);
                    // Category-chain tables (§4.3b). Two shapes, two errors:
                    // `C$cat$Names` is an OWNER ANCHOR — a duplicate means two
                    // modules defined the same-NAMED category on one class
                    // (the name is the extender's identity; independent
                    // extenders with different names no longer collide).
                    // Bare `X$cat` is a family table — a duplicate means the
                    // CLASS itself is compiled into two modules. Either way a
                    // silent first-wins is a wrong CALL, not a missing symbol.
                    NSRange catr = [nm rangeOfString:@"$cat$"];
                    if (catr.location != NSNotFound && msyms[nm] != nil) {
                        NSString *cn = [nm substringToIndex:catr.location];
                        if ([cn hasPrefix:@"_"]) cn = [cn substringFromIndex:1];
                        fprintf(stderr, "xcc-ln-arm64: error: two modules define "
                                "category '%s' on class '%s' ('%s' defined twice). "
                                "The category name is the extender's identity "
                                "(separate-compilation §4.3b) — rename one, or "
                                "compile both from one module\n",
                                [nm substringFromIndex:catr.location + 5].UTF8String,
                                cn.UTF8String, nm.UTF8String);
                        return 1;
                    }
                    if ([nm hasSuffix:@"$cat"] && msyms[nm] != nil) {
                        // Report the SOURCE name: these are Mach-O symbols, so
                        // `_B$cat` is class B, and naming it `_B` sends the
                        // reader looking for a class that does not exist.
                        NSString *cn = [nm substringToIndex:nm.length - 4];
                        if ([cn hasPrefix:@"_"]) cn = [cn substringFromIndex:1];
                        fprintf(stderr, "xcc-ln-arm64: error: class '%s' is "
                                "compiled into two modules ('%s', its "
                                "category-chain table, defined twice)\n",
                                cn.UTF8String, nm.UTF8String);
                        return 1;
                    }
                    uint64_t off = [sd[@"off"] unsignedLongLongValue];
                    // FIRST definition wins (#663), as in every in-house
                    // linker: the program's own image, then the objects in
                    // command-line order, then archive members. A common
                    // still yields to a strong definition (bug 177).
                    BOOL taken = msyms[nm] != nil && commonSizes[nm] == nil;
                    if ([sd[@"ext"] boolValue] && !((NSDictionary *)obj[@"commons"])[rn]) {
                        NSString *o2 = XTDupOriginOf(org, nm, YES);
                        NSArray *fo = firstOrigin[nm];
                        // The first stands — when both come from the same
                        // source. Two modules each defining the name is a
                        // clash, refused naming both objects and origins (#663).
                        if (taken && fo && o2 && ![o2 isEqualToString:fo[1]]) {
                            fprintf(stderr, "xcc-ln-arm64: error: %s\n",
                                    XTDupMessage([nm hasPrefix:@"_"] ? [nm substringFromIndex:1] : nm,
                                                 fo[0], fo[1], label, o2).UTF8String);
                            return 1;
                        }
                        if (!taken && o2)
                            firstOrigin[nm] = @[label, o2];
                    }
                    if (where==1) { if (!taken) msyms[nm] = @(base + off); }
                    else if (taken) {
                        // a strong definition (text, data or the program's) stands
                    } else {
                        // Common (tentative) vs strong resolution (bug 177). A
                        // STRONG data def beats any common; among commons the
                        // LARGEST size wins whatever the link ORDER (a C linker
                        // merges commons that way — def.o then use.o must not
                        // shrink a table to the smaller common). obj[commons][rn]
                        // gives this def's size when it is itself a common.
                        NSNumber *csz = ((NSDictionary *)obj[@"commons"])[rn];
                        if (csz) {
                            if ([strongDataDefs containsObject:nm]) {
                                // a strong def already claimed it — commons yield
                            } else if (commonSizes[nm] &&
                                       [commonSizes[nm] unsignedLongLongValue]
                                           >= csz.unsignedLongLongValue) {
                                // a same-or-larger common already registered
                            } else {
                                msyms[nm] = @(dbase + off); [mdataSyms addObject:nm];
                                commonSizes[nm] = csz;
                            }
                        } else {
                            msyms[nm] = @(dbase + off); [mdataSyms addObject:nm];
                            [strongDataDefs addObject:nm];
                            [commonSizes removeObjectForKey:nm];
                        }
                    }
                }
                // __text relocations → fixups against the merged image. An
                // unhandled reloc kind (section-relative / UNSIGNED / GOT) must
                // FAIL the in-house link — not silently leave the instruction at
                // its placeholder — so the driver cleanly retries with clang.
                int64_t pendAddend = 0;      // ARM64_RELOC_ADDEND applies to the NEXT reloc
                for (NSDictionary *r in obj[@"relocs"]) {
                    int rt = [r[@"type"] intValue];
                    if (rt == 10) {          // ARM64_RELOC_ADDEND — `sym + N` for the next one
                        pendAddend = (int64_t)[r[@"symnum"] unsignedIntValue];
                        continue;
                    }
                    // GOT_LOAD_PAGE21/PAGEOFF12: `adrp x,sym@GOTPAGE; ldr x,[x,
                    // sym@GOTPAGEOFF]` loads sym's ADDRESS out of a GOT slot. When
                    // sym ends up defined in our image we can RELAX that to
                    // `adrp x,sym@PAGE; add x,x,sym@PAGEOFF` — same result, no GOT
                    // entry. (Verified after the merge: a still-undefined target
                    // would need a real data GOT entry, so we defer to clang.)
                    if ((rt==5 || rt==6) && [r[@"extern"] intValue]) {
                        uint32_t sn=(uint32_t)[r[@"symnum"] unsignedIntValue];
                        if (sn >= snames.count) { fprintf(stderr,"xcc-ln-arm64: bad GOT symnum\n"); return 2; }
                        XAArm64Fixup *gf = [XAArm64Fixup new];
                        gf.offset = base + (uint64_t)[r[@"off"] longLongValue];
                        gf.symbol = taggedSym(sdefs[sn], snames[sn], oi); gf.scale = 0;
                        gf.kind = (rt==5) ? XAArm64FixupGotPage21 : XAArm64FixupGotPageOff12;
                        gf.addend = pendAddend; pendAddend = 0;
                        [mfix addObject:gf]; [gotFixups addObject:gf];
                        continue;
                    }
                    XAArm64Fixup *f = objectRelocFixup(r, base, obj, oi);
                    if (f) { f.addend = pendAddend; pendAddend = 0; [mfix addObject:f]; continue; }
                    fprintf(stderr, "xcc-ln-arm64: unhandled static-archive relocation "
                            "(type %ld, extern %ld) — deferring to clang\n",
                            (long)[r[@"type"] integerValue], (long)[r[@"extern"] integerValue]);
                    return 2;   // in-house link can't handle it → driver falls back to clang
                }
                // DATA relocations: an ARM64_RELOC_UNSIGNED slot is a `.quad
                // <symbol>` pointer (a function-pointer table, a static pointer),
                // which is exactly the assembler's Pointer64 fixup — the writer
                // patches the slot and emits a rebase for it.
                for (NSDictionary *r in obj[@"datarelocs"]) {
                    int rt=[r[@"type"] intValue], rext=[r[@"extern"] intValue];
                    uint32_t sn=(uint32_t)[r[@"symnum"] unsignedIntValue];
                    if (rt==0 && rext && sn<snames.count) {         // UNSIGNED → Pointer64
                        XAArm64Fixup *pf = [XAArm64Fixup new];
                        pf.offset = dbase + (uint64_t)[r[@"off"] unsignedLongLongValue];
                        pf.kind = XAArm64FixupPointer64;
                        pf.symbol = taggedSym(sdefs[sn], snames[sn], oi);
                        pf.scale = 0;
                        // The slot holds the addend (clang's `&&label` table, `buf + 4`).
                        const uint8_t* ob = (const uint8_t*)[obj[@"data"] bytes];
                        uint64_t ro = [r[@"off"] unsignedLongLongValue];
                        pf.addend = (int32_t)((uint32_t)ob[ro] | ((uint32_t)ob[ro+1] << 8) | ((uint32_t)ob[ro+2] << 16) | ((uint32_t)ob[ro+3] << 24));
                        [mfix addObject:pf];
                        continue;
                    }
                    fprintf(stderr, "xcc-ln-arm64: unhandled static-archive DATA relocation "
                            "(type %d, extern %d) — deferring to clang\n", rt, rext);
                    return 2;
                }
                // The object's load-time constructors join the image's own list
                // (the port's mergeModInit).
                NSData *omi = obj[@"modinit"];
                if (omi.length) {
                    while (objMi.length & 7) { uint8_t z = 0; [objMi appendBytes:&z length:1]; }
                    uint64_t mbase = objMi.length;
                    [objMi appendData:omi];
                    for (NSDictionary *r in obj[@"modrelocs"]) {
                        int rt=[r[@"type"] intValue], rext=[r[@"extern"] intValue];
                        uint32_t sn=(uint32_t)[r[@"symnum"] unsignedIntValue];
                        if (rt==0 && rext && sn<snames.count) {
                            XAArm64Fixup *pf = [XAArm64Fixup new];
                            pf.offset = mbase + (uint64_t)[r[@"off"] unsignedLongLongValue];
                            pf.kind = XAArm64FixupPointer64;
                            pf.symbol = taggedSym(sdefs[sn], snames[sn], oi);
                            pf.scale = 0;
                            [objMiFix addObject:pf];
                            continue;
                        }
                        fprintf(stderr, "xcc-ln-arm64: unhandled constructor relocation "
                                "(type %d, extern %d)\n", rt, rext);
                        return 2;
                    }
                }
                progress = YES;
            }
            refresh();
        }
        makeSelectorStubs(mtext, mdata, msyms, mdataSyms, mfix, mObjc);
        // GOT references: now that the fixpoint has settled we know what ended up
        // in the image. A target DEFINED here needs no GOT indirection — relax
        // `adrp x,s@GOTPAGE; ldr x,[x,s@GOTPAGEOFF]` to `adrp x,s@PAGE;
        // add x,x,s@PAGEOFF` (rewriting the ldr into an add). A target that
        // stayed external keeps its GOT kind, so the writer gives it a real
        // __got slot + bind like any other import.
        for (XAArm64Fixup *gf in gotFixups) {
            if ([gKeepGot containsObject:gf.symbol]) continue;   // shared state (#1696)
            if (!msyms[gf.symbol]) continue;                 // stays a data import
            if (gf.kind == XAArm64FixupGotPage21) { gf.kind = XAArm64FixupPage21; continue; }
            gf.kind = XAArm64FixupPageOff12; gf.scale = 0;   // and turn the ldr into an add
            uint8_t *tb = (uint8_t *)mtext.mutableBytes + gf.offset;
            uint32_t insn = tb[0]|(tb[1]<<8)|(tb[2]<<16)|((uint32_t)tb[3]<<24);
            uint32_t add = 0x91000000u | (((insn>>5)&0x1F)<<5) | (insn&0x1F);
            tb[0]=(uint8_t)add; tb[1]=(uint8_t)(add>>8); tb[2]=(uint8_t)(add>>16); tb[3]=(uint8_t)(add>>24);
        }
    return 0;
}

// How a dylib's directory is recorded as an LC_RPATH (#1746): the output's
// own directory, which the first entry (@loader_path) already covers; under
// one of the compiler's own roots, absolute; otherwise under the output's
// directory, relative to the image (@loader_path/<rel>); /usr/lib, which dyld searches anyway, none (""); anywhere
// else, absolute from the working directory. The driver's libDirEntry rule.
// The compiler's own library directories, from `-own-root <dir>` (#1746): a
// dylib under one belongs to the install, not to the program, so it is
// recorded absolute even when the output sits above it.
static NSMutableArray<NSString *> *gOwnRoots;
// `-own-root-beside` (--portable-rpath, #1919): such a dylib is recorded as
// beside the image, which @loader_path already covers.
static BOOL gOwnRootBeside;

static NSString *machoRpathEntry(NSString *dylib, NSString *outPath) {
    NSString *(^absDir)(NSString *) = ^NSString *(NSString *dir) {
        if (!dir.length) dir = @".";
        if (![dir hasPrefix:@"/"])
            dir = [[[NSFileManager defaultManager] currentDirectoryPath] stringByAppendingPathComponent:dir];
        return [dir stringByStandardizingPath];
    };
    NSString *abs = absDir([dylib stringByDeletingLastPathComponent]);
    NSString *od = absDir([outPath stringByDeletingLastPathComponent]);
    if ([abs isEqualToString:od]) return @"@loader_path";
    for (NSString *r in gOwnRoots) {
        NSString *ra = absDir(r);
        if ([abs isEqualToString:ra] || [abs hasPrefix:[ra hasSuffix:@"/"] ? ra : [ra stringByAppendingString:@"/"]])
            return gOwnRootBeside ? @"@loader_path" : abs;
    }
    NSString *pre = [od hasSuffix:@"/"] ? od : [od stringByAppendingString:@"/"];
    if ([abs hasPrefix:pre])
        return [@"@loader_path/" stringByAppendingString:[abs substringFromIndex:pre.length]];
    if ([abs isEqualToString:@"/usr/lib"]) return @"";
    return abs;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        // `-platform macos|ios|ios-sim` may appear anywhere on the line and
        // applies to every image this invocation writes (the LC_BUILD_VERSION
        // stamp); so may `-own-root <dir>` (machoRpathEntry). Stripped here so
        // the mode parsers below never see them.
        {
            NSMutableArray<NSString *> *kept = [NSMutableArray array];
            for (int i = 0; i < argc; i++) {
                if (strcmp(argv[i], "-platform") == 0 && i + 1 < argc) {
                    [XTMachOWriter setApplePlatform:@(argv[++i])];
                    continue;
                }
                if (strcmp(argv[i], "-own-root-beside") == 0) { gOwnRootBeside = YES; continue; }
                if (strcmp(argv[i], "-own-root") == 0 && i + 1 < argc) {
                    if (!gOwnRoots) gOwnRoots = [NSMutableArray array];
                    [gOwnRoots addObject:@(argv[++i])];
                    continue;
                }
                [kept addObject:@(argv[i])];
            }
            if ((int)kept.count != argc) {
                // Sized to the line: a fixed 256 dropped the inputs after it.
                const char **newArgv = (const char **)calloc(kept.count + 1, sizeof(char *));
                argc = (int)kept.count;
                for (int i = 0; i < argc; i++) newArgv[i] = [kept[i] UTF8String];
                argv = newArgv;
            }
        }
        // Shared-library mode:
        //   xtcln-arm64 --dylib <install-name> <iface|-> <exports|-> <in.s> <out>
        // <exports> is a newline-separated list of the public symbols to export
        // (the library's .globl API, gathered by the driver); <iface> is the
        // module-interface JSON to embed in __XTC,__iface (or - for none).
        // Object mode (`xcc -c`):
        //   xcc-ln-arm64 --object <in.s> <out.o>
        // Assemble and STOP. Nothing is bound: every unresolved fixup becomes a
        // relocation and every symbol it names becomes an undefined entry, which
        // is precisely the difference between an object and an executable.
        // Stage 1 of private:docs/Design/separate-compilation.md.
        if (argc >= 2 && strcmp(argv[1], "--object") == 0) {
            if (argc < 4) {
                fprintf(stderr, "usage: %s --object <in.s> <out.o>\n", argv[0]);
                return 2;
            }
            NSString *inPath = @(argv[2]), *outPath = @(argv[3]);
            NSError *err = nil;
            NSString *src = [NSString stringWithContentsOfFile:inPath
                                                      encoding:NSUTF8StringEncoding error:&err];
            if (!src) {
                fprintf(stderr, "xcc-ln-arm64: cannot read '%s': %s\n",
                        argv[2], err.localizedDescription.UTF8String);
                return 1;
            }
            XAArm64Assembler *as = [[XAArm64Assembler alloc] init];
            NSData *text = [as assemble:src error:&err];
            if (!text) {
                fprintf(stderr, "xcc-ln-arm64: assembly failed: %s\n",
                        err.localizedDescription.UTF8String);
                return 1;
            }
            NSData *obj = [XTMachOWriter objectFromText:text symbols:as.symbols
                                                   data:as.data dataSymbols:as.dataSymbols
                                                 fixups:as.fixups
                                                exports:as.globalSymbols
                                                commons:as.commonSymbols
                                                modInit:as.modInitData
                                          modInitFixups:as.modInitFixups];
            if (![obj writeToFile:outPath atomically:YES]) {
                fprintf(stderr, "xcc-ln-arm64: cannot write '%s'\n", argv[3]);
                return 1;
            }
            return 0;
        }

        // Android mode:
        //   xcc-ln-arm64 --android exe <entry> <exports|-> <needed-csv> <in.s> <out>
        //   xcc-ln-arm64 --android so  <soname> <exports|-> <needed-csv> <in.s> <out> [iface|-]
        // Same assembler, different last stage: XTElfArm64Writer instead of
        // XTMachOWriter. Android runs ET_DYN only — an app is a PIE, a
        // NativeActivity payload is a .so — so both shapes come out of one call,
        // separated by whether an entry symbol was given.
        //
        // The input is normalised from the GNU/ELF dialect first, because the
        // Android runtime is generated by the NDK clang and arrives spelled
        // `:lo12:` rather than `@PAGEOFF`. The pass is idempotent, so the
        // compiler's own Mach-O-flavoured asm in the same file is untouched.
        if (argc >= 2 && strcmp(argv[1], "--android") == 0) {
            if (argc < 8) {
                fprintf(stderr, "usage: %s --android <exe|so> <entry|soname> <exports|-> "
                                "<needed-csv> <in.s> <out>\n", argv[0]);
                return 2;
            }
            BOOL isExe = (strcmp(argv[2], "exe") == 0);
            NSString *entryOrSoname = @(argv[3]);
            NSString *exportsPath = @(argv[4]);
            NSString *neededCsv = @(argv[5]);
            NSString *inPath = @(argv[6]), *outPath = @(argv[7]);
            // The library's serialised interface, for its `.xtc.iface` section
            // (bug 460). Optional, so the six-argument form still links.
            NSData *iface = nil;
            if (argc >= 9 && strcmp(argv[8], "-") != 0) {
                iface = [NSData dataWithContentsOfFile:@(argv[8])];
                if (!iface) {
                    fprintf(stderr, "xcc-ln-arm64: cannot read '%s'\n", argv[8]);
                    return 1;
                }
            }
            // The executable's interpreter, optional (Android's linker64 when
            // absent or "-"): arm64 Linux names glibc's.
            if (argc >= 10 && strcmp(argv[9], "-") != 0)
                [XTElfArm64Writer setInterpreter:@(argv[9])];
            // A DT_RUNPATH, optional (none when absent or "-").
            if (argc >= 11 && strcmp(argv[10], "-") != 0)
                [XTElfArm64Writer setRunpath:@(argv[10])];
            // The symbols an executable may import, a file of symbol-tab-anything
            // lines (# comments), optional: none checked when absent or "-".
            if (argc >= 12 && strcmp(argv[11], "-") != 0)
                {
                NSString* text = [NSString stringWithContentsOfFile:@(argv[11])
                                                           encoding:NSUTF8StringEncoding error:NULL];
                if (!text)
                    {
                    fprintf(stderr, "xcc-ln-arm64: cannot read %s\n", argv[11]);
                    return 1;
                    }
                NSMutableSet<NSString*>* names = [NSMutableSet set];
                for (NSString* line in [text componentsSeparatedByString:@"\n"])
                    {
                    if (!line.length || [line hasPrefix:@"#"]) continue;
                    [names addObject:[line componentsSeparatedByString:@"\t"][0]];
                    }
                [XTElfArm64Writer setKnownImports:names];
                }
            NSError *err = nil;
            NSString *src = [NSString stringWithContentsOfFile:inPath
                                                      encoding:NSUTF8StringEncoding error:&err];
            if (!src) {
                fprintf(stderr, "xcc-ln-arm64: cannot read '%s': %s\n",
                        argv[6], err.localizedDescription.UTF8String);
                return 1;
            }
            XAArm64Assembler *as = [[XAArm64Assembler alloc] init];
            NSData *text = [as assemble:[XAArm64Assembler machoDialectFromElf:src] error:&err];
            [as demoteCommonsToLocalData];
            if (text && as.demoteError) {
                fprintf(stderr, "xcc-ln-arm64: assembly failed: %s\n", as.demoteError.UTF8String);
                return 1;
            }
            if (!text) {
                fprintf(stderr, "xcc-ln-arm64: assembly failed: %s\n",
                        err.localizedDescription.UTF8String);
                return 1;
            }
            NSMutableSet<NSString *> *exports = [NSMutableSet set];
            if (![exportsPath isEqualToString:@"-"]) {
                NSString *e = [NSString stringWithContentsOfFile:exportsPath
                                                        encoding:NSUTF8StringEncoding error:NULL];
                for (NSString *n in [(e ?: @"") componentsSeparatedByString:@"\n"])
                    if (n.length) [exports addObject:n];
            }
            NSMutableArray<NSString *> *needed = [NSMutableArray array];
            for (NSString *n in [neededCsv componentsSeparatedByString:@","])
                if (n.length && ![n isEqualToString:@"-"]) [needed addObject:n];
            if (isExe && !as.symbols[entryOrSoname]) {
                fprintf(stderr, "xcc-ln-arm64: entry symbol '%s' is not defined\n", argv[3]);
                return 1;
            }
            // Bug 124: the constructor pointer array is kept OUT of `_data` by
            // the assembler (bug 066), so a caller that passes `as.data` alone
            // drops it on the floor — which is what this branch did, and why no
            // load-time constructor had ever run on android. Append it and hand
            // the writer its length, exactly as the Mach-O links below do.
            NSMutableData *dataM = [as.data mutableCopy];
            NSMutableArray<XAArm64Fixup *> *fixM = [as.fixups mutableCopy];
            NSUInteger miLen = appendModInit(as, dataM, fixM, nil, nil);
            [XTElfArm64Writer setDataAlignment:as.dataAlignment];
            [XTElfArm64Writer setLargeTail:[as largeCommons]];   // over 4 GB, after all other data (#646)
            [XTElfArm64Writer setInterposed:as.weakDefinitionSymbols];   // state every image carrying it shares (#1696)
            NSData *img = [XTElfArm64Writer sharedObjectFromText:text
                                                            data:dataM
                                                         symbols:as.symbols
                                                     dataSymbols:as.dataSymbols
                                                   globalSymbols:exports
                                                          fixups:fixM
                                                          soname:isExe ? nil : entryOrSoname
                                                          needed:needed
                                                     entrySymbol:isExe ? entryOrSoname : nil
                                                   modInitLength:miLen
                                                           iface:iface
                                                           error:&err];
            if (!img) {
                fprintf(stderr, "xcc-ln-arm64: ELF link failed: %s\n",
                        err.localizedDescription.UTF8String);
                return 1;
            }
            if (![img writeToFile:outPath atomically:YES]) {
                fprintf(stderr, "xcc-ln-arm64: cannot write '%s'\n", argv[7]);
                return 1;
            }
            // The loader will not map a file it cannot execute, and a .so that
            // ends up non-executable is a confusing "not found" at dlopen.
            [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions: @0755}
                                             ofItemAtPath:outPath error:NULL];
            return 0;
        }

        if (argc >= 2 && strcmp(argv[1], "--dylib") == 0) {
            if (argc < 7) {
                fprintf(stderr, "usage: %s --dylib <install-name> <iface|-> <exports|-> "
                        "<in.s> <out> [obj.o|lib.a|dep.dylib]...\n", argv[0]);
                return 2;
            }
            NSString *installName = @(argv[2]);
            NSString *ifacePath = @(argv[3]), *exportsPath = @(argv[4]);
            NSString *inPath = @(argv[5]), *outPath = @(argv[6]);
            NSError *err = nil;
            NSString *src = [NSString stringWithContentsOfFile:inPath encoding:NSUTF8StringEncoding error:&err];
            if (!src) { fprintf(stderr, "xcc-ln-arm64: cannot read '%s': %s\n", argv[5], err.localizedDescription.UTF8String); return 1; }
            XAArm64Assembler *as = [[XAArm64Assembler alloc] init];
            NSData *text = [as assemble:src error:&err];
            NSArray<NSDictionary *> *bssCommons = [as takeCommons]; // bug 642: __bss, not __data
            if (!text) { fprintf(stderr, "xcc-ln-arm64: assembly failed: %s\n", err.localizedDescription.UTF8String); return 1; }
            NSData *iface = nil;
            if (![ifacePath isEqualToString:@"-"]) iface = [NSData dataWithContentsOfFile:ifacePath];
            NSMutableArray<NSString *> *wanted = [NSMutableArray array];
            if (![exportsPath isEqualToString:@"-"]) {
                NSString *el = [NSString stringWithContentsOfFile:exportsPath encoding:NSUTF8StringEncoding error:NULL];
                for (NSString *ln in [el componentsSeparatedByString:@"\n"]) {
                    NSString *s = [ln stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                    if (s.length) [wanted addObject:s];
                }
            }
            // Extra inputs after <out> — the SAME kinds the executable link
            // takes. A library that wraps external C (a shim plus a static
            // archive) is only self-contained if those actually land in the
            // .dylib; before this they were accepted by the driver and silently
            // dropped here, so the library built, was the same size whatever
            // was passed, and aborted at load on the first wrapped symbol.
            NSMutableArray<NSString *> *dObjs = [NSMutableArray array];
            NSMutableArray<NSString *> *dArchives = [NSMutableArray array];
            // Bug 440: a .dylib is a library this one imports (`#import <X>`).
            // It gets an LC_LOAD_DYLIB here, so a client that imports only
            // this library still loads it. A .tbd (a -l or framework the
            // library uses, CoreFoundation for Settings' native store) is one
            // too: left to the client, a library whose client did not happen
            // to link the framework could not bind its symbols (bug 591).
            NSMutableArray<NSDictionary *> *dDylibs = [NSMutableArray array];
            NSMutableSet<NSString *> *dSeen = [NSMutableSet set];
            NSMutableArray<NSString *> *dRpaths = [NSMutableArray array];
            for (int i = 7; i < argc; i++) {
                NSString *p = @(argv[i]);
                if ([p hasPrefix:@"-"]) continue;          // ld directives: not ours to honour here
                NSString *e = p.pathExtension;
                if      ([e isEqualToString:@"o"]) [dObjs addObject:p];
                else if ([e isEqualToString:@"a"]) [dArchives addObject:p];
                else if ([e isEqualToString:@"dylib"] || [e isEqualToString:@"tbd"]) {
                    NSDictionary *info = [e isEqualToString:@"tbd"] ? [XTMachOWriter inspectTbd:p]
                                                                   : [XTMachOWriter inspectDylib:p];
                    if (!info) {
                        fprintf(stderr, "xcc-ln-arm64: note: skipping unreadable arg '%s'\n", argv[i]);
                        continue;
                    }
                    if ([dSeen containsObject:info[@"install"]]) continue;
                    [dSeen addObject:info[@"install"]];
                    [dDylibs addObject:info];
                    // Its directory a run path after @loader_path, as an
                    // executable's (#620): libRuntime's among them, so the
                    // library loads into a program linked from objects, which
                    // keeps the runtime its own. A .tbd names a shared-cache
                    // library and a library in the current directory is found
                    // through @loader_path already: neither adds one.
                    NSString *dir = machoRpathEntry(p, outPath);
                    if ([e isEqualToString:@"dylib"] && dir.length
                        && ![dir isEqualToString:@"@loader_path"]
                        && ![dRpaths containsObject:dir])
                        [dRpaths addObject:dir];
                }
            }
            [XTMachOWriter setDylibRpaths:dRpaths];
            NSMutableData *mtext = [text mutableCopy];
            NSMutableDictionary<NSString *, NSNumber *> *msyms = [as.symbols mutableCopy];
            NSMutableArray<XAArm64Fixup *> *mfix = [as.fixups mutableCopy];
            NSMutableData *mdata = [as.data mutableCopy] ?: [NSMutableData data];
            NSMutableSet<NSString *> *mdataSyms = [as.dataSymbols mutableCopy] ?: [NSMutableSet set];
            NSMutableArray<XAArm64Fixup *> *gotFixups = [NSMutableArray array];
            NSMutableArray<NSDictionary *> *mObjc = [NSMutableArray array];   // 069
            NSMutableData *dObjMi = [NSMutableData data];
            NSMutableArray<XAArm64Fixup *> *dObjMiFix = [NSMutableArray array];
            if (dObjs.count || dArchives.count) {
                gKeepGot = as.weakDefinitionSymbols;
                int mrc = mergeMachOInputs(dObjs, dArchives, mtext, mdata,
                                           msyms, mdataSyms, mfix, mObjc, gotFixups, dObjMi, dObjMiFix);
                if (mrc) return mrc;
                text = mtext;
            }
            addVtblRuns(msyms, mObjc);
            // 069 first: it MOVES data bytes, and the mod-init array must be
            // placed at the final tail, after everything else has settled.
            NSArray<NSDictionary *> *objcSects =
                repartitionObjcSections(mdata, mObjc, msyms, mdataSyms, mfix);
            NSUInteger miLen = appendModInit(as, mdata, mfix, dObjMi, dObjMiFix);
            NSUInteger bssLen = allocateBss(bssCommons, mdata, msyms, mdataSyms);
            // A library's code reaches its data with adrp, within 4 GB, so its
            // data stays under 3.75 GB, as on arm64 Linux (#1519, #1780). As
            // the port's machoDataFits.
            if ((uint64_t)mdata.length + (uint64_t)bssLen > 0xF0000000ull) {
                fprintf(stderr, "xcc-ln-arm64: the program's global data is %llu bytes; arm64 code reaches its data "
                                "within 4 GB, so it must stay under 3.75 GB: allocate the largest arrays with new T[n]\n",
                        (unsigned long long)((uint64_t)mdata.length + (uint64_t)bssLen));
                return 1;
            }
            // Defined here, or not exported. Read after the __bss is allocated:
            // a COMMON (zero-initialised `.comm` storage, such as a library's
            // standard-library state) is defined only from then on.
            NSMutableSet<NSString *> *exports = [NSMutableSet set];
            for (NSString *s in wanted)
                if (msyms[s]) [exports addObject:s];
            // The standard-library state another library may carry too (#1696).
            [XTMachOWriter setInterposed:as.weakDefinitionSymbols];
            NSData *dylib = [XTMachOWriter dylibFromText:text installName:installName
                                exports:exports iface:iface symbols:msyms
                                data:mdata dataSymbols:mdataSyms fixups:mfix
                          modInitLength:miLen
                            objcSections:objcSects
                                  dylibs:dDylibs
                               bssLength:bssLen];
            // Fixups that do not fit their instruction (#285).
            if ([XTMachOWriter lastLinkErrors].count) {
                for (NSString *e in [XTMachOWriter lastLinkErrors])
                    fprintf(stderr, "xcc: error: %s\n", e.UTF8String);
                return 1;
            }
            if (![dylib writeToFile:outPath atomically:YES]) {
                fprintf(stderr, "xcc-ln-arm64: cannot write '%s'\n", argv[6]); return 1;
            }
            [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions:@0755}
                                             ofItemAtPath:outPath error:NULL];
            return 0;
        }

        // Assembler-only dump mode:
        //   xtcln-arm64 --dump <input.s>
        // Prints a canonical listing of everything the assembler produced —
        // section bytes, symbol offsets, fixups — so a second implementation
        // can be compared against this one byte for byte. The same idiom as
        // `xtc-fe --dump-ast`; it exists to be an ORACLE, so it prints the
        // whole state and nothing derived from it.
        if (argc >= 3 && strcmp(argv[1], "--dump") == 0) {
            NSError *derr = nil;
            NSString *dsrc = [NSString stringWithContentsOfFile:@(argv[2])
                                     encoding:NSUTF8StringEncoding error:&derr];
            if (!dsrc) { fprintf(stderr, "xcc-ln-arm64: cannot read '%s'\n", argv[2]); return 1; }
            XAArm64Assembler *das = [[XAArm64Assembler alloc] init];
            // Normalised first, so --dump can be pointed at ELF-dialect asm (the
            // Android runtime) as well as Mach-O. The pass is a no-op on Mach-O
            // input — nothing there matches `:lo12:` or a bare adrp operand — so
            // the self-host as64-diff oracle is unchanged.
            NSData *dtext = [das assemble:[XAArm64Assembler machoDialectFromElf:dsrc]
                                    error:&derr];
            if (!dtext) {
                fprintf(stderr, "xcc-ln-arm64: assembly failed: %s\n",
                        derr.localizedDescription.UTF8String);
                return 1;
            }
            NSMutableString *o = [NSMutableString string];
            void (^hex)(NSString *, NSData *) = ^(NSString *tag, NSData *d) {
                [o appendFormat:@"%@ %lu\n", tag, (unsigned long)d.length];
                const uint8_t *p = d.bytes;
                for (NSUInteger i = 0; i < d.length; i += 16) {
                    [o appendFormat:@"%08lx ", (unsigned long)i];
                    for (NSUInteger j = i; j < d.length && j < i + 16; j++)
                        [o appendFormat:@"%02x", p[j]];
                    [o appendString:@"\n"];
                }
            };
            hex(@"text", dtext);
            hex(@"data", das.data);
            NSArray *keys = [das.symbols.allKeys sortedArrayUsingSelector:@selector(compare:)];
            [o appendFormat:@"symbols %lu\n", (unsigned long)keys.count];
            for (NSString *k in keys)
                [o appendFormat:@"  %@ %llu %@\n", k,
                 (unsigned long long)das.symbols[k].unsignedLongLongValue,
                 [das.dataSymbols containsObject:k] ? @"data" : @"text"];
            [o appendFormat:@"fixups %lu\n", (unsigned long)das.fixups.count];
            for (XAArm64Fixup *f in das.fixups)
                [o appendFormat:@"  %llu %d %@ %u %lld\n",
                 (unsigned long long)f.offset, (int)f.kind, f.symbol,
                 (unsigned)f.scale, (long long)f.addend];
            fputs(o.UTF8String, stdout);
            return 0;
        }

        if (argc < 3) {
            fprintf(stderr, "usage: %s <input.s> <output>\n", argv[0]);
            return 2;
        }
        NSString *asmPath = @(argv[1]);
        NSString *outPath = @(argv[2]);
        NSError *err = nil;
        NSString *src = [NSString stringWithContentsOfFile:asmPath
                                                  encoding:NSUTF8StringEncoding error:&err];
        if (!src) {
            fprintf(stderr, "xcc-ln-arm64: cannot read '%s': %s\n",
                    argv[1], err.localizedDescription.UTF8String);
            return 1;
        }

        XAArm64Assembler *as = [[XAArm64Assembler alloc] init];
        NSData *text = [as assemble:src error:&err];
        NSArray<NSDictionary *> *bssCommons = [as takeCommons]; // bug 642: __bss, not __data
        if (!text) {
            fprintf(stderr, "xcc-ln-arm64: assembly failed: %s\n",
                    err.localizedDescription.UTF8String);
            return 1;
        }

        // Entry is the runtime crt (`_xtc_start`); a program without the runtime
        // falls back to `_main`.
        NSNumber *entry = as.symbols[@"_xtc_start"] ?: as.symbols[@"_main"];
        if (!entry) {
            fprintf(stderr, "xcc-ln-arm64: no entry symbol (_xtc_start / _main)\n");
            return 1;
        }

        // Extra args are dylib/.tbd paths to link against and forwarded ld
        // directives (the driver unwraps -Xlinker/-Wl, into raw args). We honour
        // `-rpath <path>`; other `-flags` we don't (yet) implement are ignored with
        // a warning — a dropped flag that mattered is then a fixable linker bug, not
        // a silent clang divergence. A non-flag arg is a dylib/.tbd to inspect.
        NSMutableArray<NSDictionary *> *dylibs = [NSMutableArray array];
        NSMutableArray<NSString *> *archives = [NSMutableArray array];   // static .a paths
        NSMutableArray<NSString *> *objectFiles = [NSMutableArray array]; // explicit .o paths
        NSMutableArray<NSString *> *rpaths = [NSMutableArray array];
        NSMutableSet<NSString *> *rpSeen = [NSMutableSet set];
        void (^addRpath)(NSString *) = ^(NSString *dir) {
            if (dir.length && ![rpSeen containsObject:dir]) { [rpaths addObject:dir]; [rpSeen addObject:dir]; }
        };
        addRpath(@"@loader_path");
        for (int i=3;i<argc;i++) {
            NSString *dp = @(argv[i]);
            if ([dp isEqualToString:@"-rpath"] && i+1 < argc) { addRpath(@(argv[++i])); continue; }
            if ([dp hasPrefix:@"-"]) {          // an ld directive we don't implement
                fprintf(stderr, "xcc-ln-arm64: note: ignoring unrecognised linker flag '%s'\n", argv[i]);
                continue;
            }
            if ([dp.pathExtension isEqualToString:@"a"]) { [archives addObject:dp]; continue; }  // static archive
            // An explicitly-listed .o links UNCONDITIONALLY — that is the whole
            // difference between naming an object and naming an archive, which
            // is searched only for what is still undefined.
            if ([dp.pathExtension isEqualToString:@"o"]) { [objectFiles addObject:dp]; continue; }
            BOOL isTbd = [dp.pathExtension isEqualToString:@"tbd"];
            NSDictionary *info = isTbd ? [XTMachOWriter inspectTbd:dp]
                                       : [XTMachOWriter inspectDylib:dp];
            if (!info) {                        // stray/unreadable → warn + skip (tolerant)
                fprintf(stderr, "xcc-ln-arm64: note: skipping unreadable %s '%s'\n",
                        isTbd ? "tbd stub" : "arg", argv[i]);
                continue;
            }
            [dylibs addObject:info];
            // A .tbd names a shared-cache library by an absolute install-name (e.g.
            // /usr/lib/libz.1.dylib) that dyld finds without help — no rpath. An
            // on-disk .dylib is @rpath-relative, so add its directory.
            if (!isTbd) addRpath(machoRpathEntry(dp, outPath));
        }

        // Static-archive linking: pull each `.a` member that DEFINES a symbol the
        // program references but doesn't define locally, append its __text after the
        // program text (4-aligned), register its symbols as local, and translate its
        // __text relocations into fixups. Iterates to a fixpoint so an object that
        // references a symbol defined in another member pulls it in too. Whatever
        // stays undefined is a real dylib/libSystem import.
        NSMutableData *mtext = [text mutableCopy];
        NSMutableDictionary<NSString *, NSNumber *> *msyms = [as.symbols mutableCopy];
        NSMutableArray<XAArm64Fixup *> *mfix = [as.fixups mutableCopy];
        NSMutableData *mdata = [as.data mutableCopy] ?: [NSMutableData data];
        NSMutableSet<NSString *> *mdataSyms = [as.dataSymbols mutableCopy] ?: [NSMutableSet set];
        NSMutableArray<XAArm64Fixup *> *gotFixups = [NSMutableArray array];  // GOT refs, resolved after the merge
        NSMutableArray<NSDictionary *> *mObjc = [NSMutableArray array];      // 069: ObjC section ranges
        NSMutableData *objMi = [NSMutableData data];
        NSMutableArray<XAArm64Fixup *> *objMiFix = [NSMutableArray array];
        {
            gKeepGot = as.weakDefinitionSymbols;
            int mrc = mergeMachOInputs(objectFiles, archives, mtext, mdata,
                                       msyms, mdataSyms, mfix, mObjc, gotFixups, objMi, objMiFix);
            if (mrc) return mrc;
        }

        // Diagnose DIRECT-addressing references (adrp/add PAGE21/PAGEOFF12)
        // to symbols that are neither defined nor GOT-indirected — the
        // incomplete-archive case used to link SILENTLY and crash at the
        // first use (blewit finding #7). Calls stub-bind and pointer slots
        // data-bind, so those resolve at load; a direct page reference to a
        // missing symbol has nothing to bind and must fail HERE, by name.
        addVtblRuns(msyms, mObjc);
        NSArray<NSDictionary *> *objcSects =
            repartitionObjcSections(mdata, mObjc, msyms, mdataSyms, mfix);
        NSUInteger miLen = appendModInit(as, mdata, mfix, objMi, objMiFix);
        // After the mod-init tail, so the __bss symbols sit past the data —
        // and before the check below, which must see them defined (bug 642).
        NSUInteger bssLen = allocateBss(bssCommons, mdata, msyms, mdataSyms);
        {
            NSMutableSet<NSString *> *missing = [NSMutableSet set];
            for (XAArm64Fixup *f in mfix) {
                if ((f.kind == XAArm64FixupPage21 || f.kind == XAArm64FixupPageOff12)
                    && !msyms[f.symbol])
                    [missing addObject:f.symbol];
            }
            if (missing.count) {
                for (NSString *s in [missing.allObjects sortedArrayUsingSelector:@selector(compare:)])
                    fprintf(stderr, "xcc-ln-arm64: error: undefined symbol '%s' "
                                    "(directly addressed; not resolvable at load)\n",
                            s.UTF8String);
                return 1;
            }
        }
        NSData *macho = [XTMachOWriter executableFromText:mtext
                                              entryOffset:entry.unsignedLongLongValue
                                                  symbols:msyms
                                                     data:mdata
                                              dataSymbols:mdataSyms
                                                   fixups:mfix
                                                   dylibs:dylibs
                                                   rpaths:rpaths
                                            modInitLength:miLen
                                             objcSections:objcSects
                                                bssLength:bssLen];
        // Bug 580: a call no linked library exports, and libSystem does not
        // have, is a link error rather than a launch-time `Symbol not found`.
        // Fixups that do not fit their instruction (#285).
        if ([XTMachOWriter lastLinkErrors].count) {
            for (NSString *e in [XTMachOWriter lastLinkErrors])
                fprintf(stderr, "xcc: error: %s\n", e.UTF8String);
            return 1;
        }
        NSArray<NSString *> *unexported = [XTMachOWriter lastUnexportedSystemImports];
        if (unexported.count) {
            for (NSString *s in unexported) {
                NSString *shown = [s hasPrefix:@"_"] ? [s substringFromIndex:1] : s;
                fprintf(stderr, "xcc: error: undefined symbol '%s': no linked library exports it, and "
                                "libSystem does not have it. If it lives in a framework, #import <Framework> "
                                "or pass -framework <Framework>\n", shown.UTF8String);
            }
            return 1;
        }
        // macOS and iOS map the shared library cache at 6 GB: an image that
        // reaches within about 96 MB of it cannot start once slid (#1390).
        {
            const uint8_t* b = macho.bytes;
            uint64_t end = 0;
            if (macho.length >= 32 && *(const uint32_t*)b == 0xFEEDFACFu && *(const uint32_t*)(b + 12) == 2) {
                uint32_t ncmds = *(const uint32_t*)(b + 16);
                NSUInteger at = 32;
                for (uint32_t c = 0; c < ncmds && at + 8 <= macho.length; c++) {
                    uint32_t cmd = *(const uint32_t*)(b + at), size = *(const uint32_t*)(b + at + 4);
                    if (size == 0) break;
                    if (cmd == 0x19 && at + 40 <= macho.length) {
                        uint64_t vmaddr = *(const uint64_t*)(b + at + 24), vmsize = *(const uint64_t*)(b + at + 32);
                        if (vmaddr != 0 && vmaddr + vmsize > end) end = vmaddr + vmsize;
                    }
                    at += size;
                }
            }
            const uint64_t limit = 0x17A000000ull;
            if (end > limit) {
                fprintf(stderr, "xcc: error: the program's code and global data reach 0x%llx, past 0x%llx: too close "
                                "to the shared library region macOS and iOS map at 6 GB, so it could not start. Keep "
                                "global data under about 1.9 GB here and allocate larger arrays with new T[n] "
                                "(large globals: #646)\n", (unsigned long long)end, (unsigned long long)limit);
                return 1;
            }
        }
        if (![macho writeToFile:outPath atomically:YES]) {
            fprintf(stderr, "xcc-ln-arm64: cannot write '%s'\n", argv[2]);
            return 1;
        }
        // Make it executable (the writer signs it in-house; no chmod-from-shell).
        [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions:@0755}
                                         ofItemAtPath:outPath error:NULL];
        return 0;
    }
}
