// Elf64.xc — write a statically-linked x86-64 ELF executable.
// =================================================================
//
// self-hosting M21, a port of `XTElfWriter`'s static-executable path. It takes
// what the assembler produced, resolves every fixup against the final layout,
// and emits a runnable ET_EXEC — so a Mac builds a Linux binary with no Linux
// tooling anywhere in the chain.
//
// As in the Mach-O writer, addresses are kept as 32-bit FILE OFFSETS and the
// load base is added only when one is written. ELF_VBASE is 0x400000, well
// inside 32 bits, so here even the whole address fits — but the high half of
// every 64-bit field still has to be emitted, and saying so once is clearer
// than repeating a zero at forty call sites.

#import "Foundation.xc"
#import <ElfDyn>
#import <SortStable>
#import <X86Asm>
#import <SectionBytes>
#import "X86AsmDefs.xc"
#import "Files.xc" // sharedInfo reads a .so back off disk

#import "Elf64Defs.xc"
#import <DwarfWriter>
#import <ElfRead>
// ── ET_DYN (shared object) ───────────────────────────────────────────────

// What a `.so` tells an app that wants to link against it.
class ElfSharedInfo
    {
    String* _soname;
    Array* _undefined; // String@ — what the library needs from its loader
    Array* _exported;  // String@ — what an app may bind to

    void init(void)
        {
        _soname = String.withCString("");
        _undefined = new Array();
        _exported = new Array();
        }
    String* soname(void)
        {
        return _soname;
        }
    void setSoname(String* s)
        {
        _soname = s;
        }
    Array* undefined(void)
        {
        return _undefined;
        }
    Array* exported(void)
        {
        return _exported;
        }
    }

    class Elf64
    {
    Data* _out;
    bool _failed;
    String* _why;
    // Commons over 2 GB (#646): [name, size u64, align] each, laid after the
    // zero-filled data in memory only, reached through their GOT slots.
    Array* _largeTail;
    Map* _largeOff;     // name -> Number(u64 offset from the data's start)
    u64 _tailExtent;    // the bytes the tail adds to the data's memory size
    Array* _depLibs;    // String@: the libraries an object asks its link for (.deplibs)
    // A dynamic executable's thread-local template (setTls): where it lies in
    // the data, its size and alignment. The loader gives each thread a copy.
    u32 _tlsOff;
    u32 _tlsSize;
    u32 _tlsAlign;

    void init(void)
        {
        _out = new Data();
        _failed = false;
        _tlsSize = (u32)0;
        }

    // The thread-local template of the executable sharedObject writes next:
    // `size` bytes at data offset `off`, aligned to `align`. It gets a PT_TLS.
    void setTls(u32 off, u32 size, u32 align)
        {
        _tlsOff = off;
        _tlsSize = size;
        _tlsAlign = align;
        }

    // The libraries the next object asks its link for, each as `-l` would
    // name it (`Runtime`, `:libstdc++.so.6`): a `.deplibs` section, LLD's
    // convention, written only when there are some. A C/C++ object's.
    void setDepLibs(Array* names)
        {
        _depLibs = names;
        }

    // The bytes of a `.deplibs` section: each name and its NUL.
    static Data* depLibsBytes(Array* names)
        {
        Data* d = new Data();
        for (u32 i = (u32)0; names != (Array*)0 && i < names.count(); i = i + (u32)1)
            {
            String* n = (String*)names.get(i);
            for (u32 k = (u32)0; k < n.byteLength(); k = k + (u32)1)
                d.appendByte(n.byteAt(k));
            d.appendByte((u8)0);
            }
        return d;
        }

    Data* bytes(void)
        {
        return _out;
        }
    bool failed(void)
        {
        return _failed;
        }
    String* why(void)
        {
        return _why;
        }

    void fail(String* m)
        {
        if (!_failed)
            {
            _failed = true;
            _why = m;
            }
        }

    void failWith(String* what, String* detail)
        {
        String* m = new String();
        m.append(what);
        if (detail != (String*)0)
            {
            m.appendCString(" '");
            m.append(detail);
            m.appendCString("'");
            }
        fail(m);
        }

    void p8(u32 v)
        {
        _out.appendByte((u8)(v & (u32)$FF));
        }
    void p16(u32 v)
        {
        p8(v);
        p8(v >> (u32)8);
        }
    void p32(u32 v)
        {
        p8(v);
        p8(v >> (u32)8);
        p8(v >> (u32)16);
        p8(v >> (u32)24);
        }
    void p64(u32 v)
        {
        p32(v);
        p32((u32)0);
        }
    void p64w(u64 v)
        {
        p32((u32)v);
        p32((u32)(v >> (u64)32));
        }

    void setLargeTail(Array* t)
        {
        _largeTail = t;
        }

    bool isLarge(String* name)
        {
        return _largeOff != (Map*)0 && _largeOff.get((Hashable*)name) != (Object*)0;
        }

    void padTo(u32 off)
        {
        while (_out.length() < off)
            p8((u32)0);
        }

    static u32 roundUpTo(u32 v, u32 a)
        {
        return (v + a - (u32)1) & ~(a - (u32)1);
        }

    // The trailing zeros of a data section are not stored in the file — the
    // kernel zero-fills to p_memsz — so p_filesz stops at the last non-zero
    // byte.
    static u32 fileSizeOf(SectionBytes* d)
        {
        return d.fileLength();
        }

    // text, [data], GNU_STACK, [the class tables' run]
    static u32 phdrCountFor(bool hasData, bool hasVtbl)
        {
        return (hasData ? (u32)3 : (u32)2) + (hasData && hasVtbl ? (u32)1 : (u32)0);
        }

    // The class tables' run (#34): the back end puts every vtable and itable
    // of a module between `__xt_vtbl_lo` and `__xt_vtbl_hi`; a merged object's
    // labels carry its tag (`__xt_vtbl_lo$o<n>`). The run is the span of them
    // all, as data offsets (lo, hi), or null when the image has none. Its own
    // program header (PT_XT_VTBL, in the PT_LOOS range) is where a checked
    // build's vtable check reads each loaded image's run from.
    static Array* vtblRun(Map* symbols)
        {
        if (symbols == (Map*)0)
            return (Array*)0;
        String* lo = String.withCString("__xt_vtbl_lo");
        String* hi = String.withCString("__xt_vtbl_hi");
        String* loP = String.withCString("__xt_vtbl_lo$");
        String* loS = String.withCString("$__xt_vtbl_lo");
        bool any = false;
        u32 a = (u32)0;
        u32 b = (u32)0;
        Array* ks = symbols.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            {
            String* n = (String*)ks.get(i);
            String* h = (String*)0;
            if (n.equals(lo))
                h = hi;
            else if (n.hasPrefix(loP))
                {
                h = String.withString(hi);
                h.append(n.substringFromByte(lo.byteLength()));
                }
            else if (n.hasSuffix(loS))
                {
                h = n.substringBytes((u32)0, n.byteLength() - lo.byteLength());
                h.append(hi);
                }
            if (h == (String*)0)
                continue;
            Object* hv = symbols.get((Hashable*)h);
            if (hv == (Object*)0)
                continue;
            u32 x = ((Number*)symbols.get((Hashable*)n)).asU32();
            u32 y = ((Number*)hv).asU32();
            if (y <= x)
                continue;
            if (!any || x < a)
                a = x;
            if (!any || y > b)
                b = y;
            any = true;
            }
        if (!any)
            return (Array*)0;
        Array* r = new Array();
        r.add((Object*)Number.withU32(a));
        r.add((Object*)Number.withU32(b));
        return r;
        }

    // The headers share the first page with the code, so the text segment maps
    // from file offset 0 — p_offset and p_vaddr are then congruent modulo the
    // page size, which the kernel requires.
    static u32 textOffsetFor(u32 nphdr)
        {
        // 64, not 16. A .p2align inside .text pads relative to the START of the
        // section, so a section-relative boundary is an absolute one only when the
        // section itself is that aligned. At 16 the text base landed at 16 mod 32
        // for every program header count we emit, which put every 32-byte-aligned
        // loop head in the middle of a fetch window — measurably worse than no
        // alignment at all. 64 covers both the 32- and 64-byte fetch units, and
        // costs at most 48 bytes once per file. private:docs/bugs/232.
        return roundUpTo((u32)EHDR_SZ + nphdr * (u32)PHDR_SZ, (u32)64);
        }

    static u32 dataOffsetFor(bool hasData, bool hasVtbl, u32 textLen)
        {
        return roundUpTo(textOffsetFor(phdrCountFor(hasData, hasVtbl)) + textLen, (u32)ELF_PAGE);
        }

    // ── Fixup resolution ─────────────────────────────────────────────────
    //
    // Both section bases are known up front — the layout does not depend on the
    // fixups — so one pass resolves everything.
    // The original entry point: no ABSOLUTE symbols, which is every link that
    // uses only our own objects.
    void staticExecutable(SectionBytes* textIn, SectionBytes* dataIn, Map* symbols,
                          Array* dataSyms, Array* fixups, String* entrySymbol)
        {
        staticExecutableAbs(textIn.toData(), dataIn, symbols, dataSyms, new Array(),
                            fixups, entrySymbol,
                            new SectionBytes(), new Array(), (u32)1);
        }

    // `absSyms` are names whose recorded value is the WHOLE answer rather than
    // an offset from a section base — a weak undefined that nothing in the link
    // defined, resolved to absolute 0. They only arise when foreign objects are
    // merged (task #47), which is also where the GOT and TLS kinds below come
    // from; nothing this assembler emits needs any of it.
    void staticExecutableAbs(Data* textIn, SectionBytes* dataIn, Map* symbols,
                             Array* dataSyms, Array* absSyms,
                             Array* fixups, String* entrySymbol,
                             SectionBytes* bss, Array* bssSyms, u32 bssAlign)
        {
        Map* dataSet = Elf64.setOf(dataSyms);
        Map* absSet = Elf64.setOf(absSyms);
        Object* entry = symbols.get((Hashable*)entrySymbol);
        if (entry == (Object*)0 || Elf64.inSet(dataSet, entrySymbol))
            {
            failWith(String.withCString("entry symbol is not defined in the text section"),
                     entrySymbol);
            return;
            }
        Data* text = Data.withData(textIn);
        SectionBytes* data = dataIn.copy();

        // ── link-time GOT ──
        // A GOTPCREL (type 9) reads its slot's 8 bytes AS DATA, so the mov→lea
        // relaxation cannot apply; it needs a real slot. A GOTPCRELX whose
        // opcode is not the relaxable `mov` (0x8b) takes one too, rather than
        // being an error. Slots are 8 bytes at the end of DATA in FIRST-SEEN
        // order — that order IS the layout, so it must not depend on hash
        // iteration.
        // The large tail's names first, so the slots below can tell them.
        _largeOff = new Map();
        if (_largeTail != (Array*)0)
            for (u32 i = (u32)0; i < _largeTail.count(); i = i + (u32)1)
                _largeOff.set((Hashable*)((Array*)_largeTail.get(i)).get((u32)0), (Object*)Number.with((u64)0));
        Map* gotSlot = new Map();
        Array* gotOrder = new Array();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fixups.get(i);
            // A large symbol keeps a real slot: it may lie past rel32 reach.
            bool wants = f.kind() == (u32)X86FIX_GOTREF || (f.kind() == (u32)X86FIX_GOTLOAD && isLarge(f.symbol()));
            if (f.kind() == (u32)X86FIX_GOTLOAD)
                {
                if (f.offset() < (u32)2 || f.offset() > text.length())
                    wants = true;
                else if ((u32)text.byteAt(f.offset() - (u32)2) != (u32)$8B)
                    wants = true;
                }
            if (!wants)
                continue;
            if (gotSlot.get((Hashable*)f.symbol()) != (Object*)0)
                continue;
            gotSlot.set((Hashable*)f.symbol(), (Object*)Number.withU32((u32)0));
            gotOrder.add((Object*)f.symbol());
            }
        if (gotOrder.count() > (u32)0)
            {
            while (data.length() % (u32)8 != (u32)0)
                data.appendByte((u8)((u32)0));
            for (u32 i = (u32)0; i < gotOrder.count(); i = i + (u32)1)
                {
                gotSlot.set((Hashable*)gotOrder.get(i), (Object*)Number.withU32(data.length()));
                for (u32 k = (u32)0; k < (u32)8; k = k + (u32)1)
                    data.appendByte((u8)((u32)0));
                }
            }

        // Fold COMMON (NOBITS) storage onto the END of data, AFTER the GOT, so
        // its trailing zeros stay trailing and fileSizeOf keeps them out of
        // p_filesz (they cost memory, not file size). The bss syms were
        // classified as data syms; rebase them from bss-relative to
        // data-relative now, before any fixup reads their address.
        if (bss.length() > (u32)0)
            {
            u32 bal = bssAlign < (u32)8 ? (u32)8 : bssAlign;
            while (data.length() % bal != (u32)0)
                data.appendByte((u8)((u32)0));
            u32 bbase = data.length();
            for (u32 bi = (u32)0; bi < bssSyms.count(); bi = bi + (u32)1)
                {
                String* bnm = (String*)bssSyms.get(bi);
                Object* bo = symbols.get((Hashable*)bnm);
                if (bo != (Object*)0)
                    symbols.set((Hashable*)bnm, (Object*)Number.withU32(bbase + ((Number*)bo).asU32()));
                }
            data.append(bss);
            }
        // The large tail: after everything else, in memory only.
        _tailExtent = (u64)0;
        if (_largeTail != (Array*)0 && _largeTail.count() > (u32)0)
            {
            u64 cur = (u64)data.length();
            for (u32 i = (u32)0; i < _largeTail.count(); i = i + (u32)1)
                {
                Array* e = (Array*)_largeTail.get(i);
                u64 al = (u64)((Number*)e.get((u32)2)).asU32();
                if (al < (u64)4096)
                    al = (u64)4096;
                cur = (cur + al - (u64)1) & ~(al - (u64)1);
                _largeOff.set((Hashable*)e.get((u32)0), (Object*)Number.with(cur));
                cur = cur + ((Number*)e.get((u32)1)).asU64();
                }
            _tailExtent = cur - (u64)data.length();
            }

        bool hasData = data.length() > (u32)0;
        bool hasVtbl = Elf64.vtblRun(symbols) != (Array*)0;
        u32 textAddr = (u32)ELF_VBASE + textOffsetFor(phdrCountFor(hasData, hasVtbl));
        u32 dataAddr = (u32)ELF_VBASE + dataOffsetFor(hasData, hasVtbl, text.length()) + (u32)ELF_PAGE;

        // TPOFF32 first and on its own: the addend already IS the final
        // %fs-relative offset (the caller resolved it once the thread block's
        // size was known), so there is no symbol to look up at all.
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fixups.get(i);
            if (f.kind() != (u32)X86FIX_TPOFF32)
                continue;
            if (f.offset() + (u32)4 > text.length())
                {
                failWith(String.withCString("tpoff fixup past the end of text"), f.symbol());
                return;
                }
            for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                text.setByteAt(f.offset() + k,
                               (u8)(((u32)f.addend() >> ((u32)8 * k)) & (u32)$FF));
            }

        // Fill each GOT slot with its symbol's absolute address. A static,
        // non-PIE image needs no runtime relocation to do it.
        for (u32 i = (u32)0; i < gotOrder.count(); i = i + (u32)1)
            {
            String* sym = (String*)gotOrder.get(i);
            if (isLarge(sym))
                {
                u64 lv = (u64)dataAddr + ((Number*)_largeOff.get((Hashable*)sym)).asU64();
                u32 lso = ((Number*)gotSlot.get((Hashable*)sym)).asU32();
                for (u32 k = (u32)0; k < (u32)8; k = k + (u32)1)
                    data.setByteAt(lso + k, (u8)((lv >> ((u64)8 * (u64)k)) & (u64)$FF));
                continue;
                }
            Object* off = symbols.get((Hashable*)sym);
            if (off == (Object*)0)
                {
                failWith(String.withCString("undefined symbol (a static link resolves everything in-house — is the runtime missing?)"),
                         sym);
                return;
                }
            u32 v = Elf64.inSet(absSet, sym) ? ((Number*)off).asU32()
                                             : (Elf64.inSet(dataSet, sym) ? dataAddr : textAddr) + ((Number*)off).asU32();
            u32 so = ((Number*)gotSlot.get((Hashable*)sym)).asU32();
            for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                data.setByteAt(so + k, (u8)((v >> ((u32)8 * k)) & (u32)$FF));
            for (u32 k = (u32)4; k < (u32)8; k = k + (u32)1)
                data.setByteAt(so + k, (u8)((u32)0));
            }

        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fixups.get(i);
            if (f.kind() == (u32)X86FIX_TPOFF32)
                continue; // patched above
            // A symbol in the large tail (#646): through its GOT slot, or as
            // a whole 64-bit address in data; nothing reaches it by rel32.
            if (isLarge(f.symbol()))
                {
                u64 la = (u64)dataAddr + ((Number*)_largeOff.get((Hashable*)f.symbol())).asU64() + (u64)(i64)f.addend();
                if (f.kind() == (u32)X86FIX_ABS64 && f.offset() + (u32)8 <= data.length())
                    {
                    for (u32 k = (u32)0; k < (u32)8; k = k + (u32)1)
                        data.setByteAt(f.offset() + k, (u8)((la >> ((u64)8 * (u64)k)) & (u64)$FF));
                    continue;
                    }
                if ((f.kind() == (u32)X86FIX_GOTLOAD || f.kind() == (u32)X86FIX_GOTREF) && f.offset() + (u32)4 <= text.length())
                    {
                    u32 gt = dataAddr + ((Number*)gotSlot.get((Hashable*)f.symbol())).asU32();
                    i32 grel = (i32)gt - (i32)(textAddr + f.offset()) + f.addend();
                    for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                        text.setByteAt(f.offset() + k, (u8)(((u32)grel >> ((u32)8 * k)) & (u32)$FF));
                    continue;
                    }
                failWith(String.withCString("a global of 1 GiB or more is reached only through its GOT slot or a 64-bit address"), f.symbol());
                return;
                }
            Object* off = symbols.get((Hashable*)f.symbol());
            if (off == (Object*)0)
                {
                failWith(String.withCString("undefined symbol (a static link resolves everything in-house — is the runtime missing?)"),
                         f.symbol());
                return;
                }
            bool inData = Elf64.inSet(dataSet, f.symbol());
            // An ABSOLUTE symbol's recorded value is the whole answer — it is
            // not an offset from any section.
            u32 target = Elf64.inSet(absSet, f.symbol())
                             ? ((Number*)off).asU32()
                             : (inData ? dataAddr : textAddr) + ((Number*)off).asU32();
            // a PC-relative slot in DATA
            if (f.kind() == (u32)X86FIX_PC32DATA)
                {
                if (f.offset() + (u32)4 > data.length())
                    {
                    failWith(String.withCString("pc32 fixup past the end of data"), f.symbol());
                    return;
                    }
                i32 drel = (i32)target - (i32)(dataAddr + f.offset()) + f.addend();
                for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                    data.setByteAt(f.offset() + k,
                                   (u8)(((u32)drel >> ((u32)8 * k)) & (u32)$FF));
                continue;
                }
            // .quad <symbol>, in data
            if (f.kind() == (u32)X86FIX_ABS64)
                {
                if (f.offset() + (u32)8 > data.length())
                    {
                    failWith(String.withCString("abs64 fixup past the end of data"), f.symbol());
                    return;
                    }
                u32 v = target + (u32)f.addend();
                for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                    data.setByteAt(f.offset() + k, (u8)((v >> ((u32)8 * k)) & (u32)$FF));
                for (u32 k = (u32)4; k < (u32)8; k = k + (u32)1)
                    data.setByteAt(f.offset() + k, (u8)((u32)0));
                continue;
                }
            // Rel32 and PC32, both in text and both measured from the field.
            if (f.offset() + (u32)4 > text.length())
                {
                failWith(String.withCString("pc32 fixup past the end of text"), f.symbol());
                return;
                }
            // A RELAXABLE GOT load — the opcode two bytes back is `mov` —
            // becomes `lea` and takes S + A - P directly, with no slot at all.
            // Anything else that named the GOT resolves against its slot
            // instead, so the field takes G + A - P.
            if (f.kind() == (u32)X86FIX_GOTLOAD && f.offset() >= (u32)2 && (u32)text.byteAt(f.offset() - (u32)2) == (u32)$8B
                && !isLarge(f.symbol()))
                {
                text.setByteAt(f.offset() - (u32)2, (u8)((u32)$8D));
                }
            else if (f.kind() == (u32)X86FIX_GOTLOAD || f.kind() == (u32)X86FIX_GOTREF)
                {
                Object* g = gotSlot.get((Hashable*)f.symbol());
                // unreachable by construction — refuse, don't mis-patch
                if (g == (Object*)0)
                    {
                    failWith(String.withCString("no GOT slot allocated for"), f.symbol());
                    return;
                    }
                target = dataAddr + ((Number*)g).asU32();
                }
            i32 rel = (i32)target - (i32)(textAddr + f.offset()) + f.addend();
            for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                text.setByteAt(f.offset() + k, (u8)(((u32)rel >> ((u32)8 * k)) & (u32)$FF));
            }
        emitExec(text, data, symbols, dataSyms, ((Number*)entry).asU32());
        }


    // ── Reading a shared object back ─────────────────────────────────────
    //
    // What an app needs to link against a `.so`: its SONAME (which becomes a
    // DT_NEEDED) and the names it leaves UNDEFINED (which the app must then
    // provide, because a single-libc image is the provider — see
    // docs/bugs/x86_64 cross-.so notes).
    //
    // Read through the SECTION headers. ld.so itself reads program headers, but
    // our own writer emits sections for exactly this kind of reader, and a
    // stripped `.so` with none is not something this toolchain produces.
    //
    // Returns null when the file is not an ET_DYN x86-64 ELF, so the caller can
    // say which of the two it was rather than guessing.
    // The file offset of address `a` in an image, through the PT_LOAD segment
    // that holds it; 0 when none does.
    static u32 loadOffset(Data* d, u32 a)
        {
        u32 phoff = Elf64.rd32(d, (u32)32);
        u32 phentsize = Elf64.rd16(d, (u32)54);
        u32 phnum = Elf64.rd16(d, (u32)56);
        for (u32 i = (u32)0; i < phnum; i = i + (u32)1)
            {
            u32 p = phoff + i * phentsize;
            if (p + (u32)56 > d.length() || Elf64.rd32(d, p) != (u32)1)
                continue;   // PT_LOAD
            u32 off = Elf64.rd32(d, p + (u32)8);
            u32 va = Elf64.rd32(d, p + (u32)16);
            u32 fsz = Elf64.rd32(d, p + (u32)32);
            if (a >= va && a < va + fsz)
                return off + (a - va);
            }
        return (u32)0;
        }

    static ElfSharedInfo* sharedInfo(String* path)
        {
        Data* d = Files.readData(path);
        if (d == (Data*)0 || d.length() < (u32)EHDR_SZ)
            return (ElfSharedInfo*)0;
        if (d.byteAt((u32)0) != (u8)$7F || d.byteAt((u32)1) != (u8)'E' || d.byteAt((u32)2) != (u8)'L' || d.byteAt((u32)3) != (u8)'F')
            return (ElfSharedInfo*)0;
        if (d.byteAt((u32)4) != (u8)2 || d.byteAt((u32)5) != (u8)1)
            return (ElfSharedInfo*)0;
        if (Elf64.rd16(d, (u32)16) != (u32)ET_DYN)
            return (ElfSharedInfo*)0;

        // The section table through the one reader, offsets checked at their
        // full width (#336).
        Array* secs = ElfRead.sections(d);
        if (secs == (Array*)0)
            return (ElfSharedInfo*)0;
        u32 shnum = secs.count();
        u32 dynsymOff = (u32)0;
        u32 dynsymSz = (u32)0;
        u32 dynsymLink = (u32)0;
        u32 dynOff = (u32)0;
        u32 dynSz = (u32)0;
        u32 dynLink = (u32)0;
        for (u32 i = (u32)0; i < shnum; i = i + (u32)1)
            {
            ElfSec* sh = (ElfSec*)secs.get(i);
            // SHT_DYNSYM
            if (sh.type() == (u32)11)
                {
                dynsymOff = (u32)sh.off();
                dynsymSz = (u32)sh.size();
                dynsymLink = sh.link();
                }
            // SHT_DYNAMIC
            else if (sh.type() == (u32)6)
                {
                dynOff = (u32)sh.off();
                dynSz = (u32)sh.size();
                dynLink = sh.link();
                }
            }
        // The android writer emits .dynamic and .dynstr but no .dynsym section
        // (its symbols reach the loader through the dynamic segment alone), so
        // a library of its has a soname to read and its symbols through
        // DT_SYMTAB (below): the string table is then the one .dynamic links
        // (bug 635). A file with neither is not a shared library we can read.
        u32 strLink = dynsymOff != (u32)0 ? dynsymLink : dynLink;
        if ((dynsymOff == (u32)0 && dynOff == (u32)0) || strLink >= shnum)
            return (ElfSharedInfo*)0;
        u32 strOff = (u32)((ElfSec*)secs.get(strLink)).off();
        u32 strSz = (u32)((ElfSec*)secs.get(strLink)).size();
        // No .dynsym section: the symbol table is where the dynamic segment
        // says, DT_SYMTAB, and DT_HASH's chain count is how many entries it
        // has, as the loader finds them (the reference does the same). An
        // address becomes a file offset through the PT_LOAD that holds it.
        if (dynsymOff == (u32)0 && dynOff != (u32)0)
            {
            u32 symAddr = (u32)0;
            u32 hashAddr = (u32)0;
            for (u32 o = dynOff; o + (u32)16 <= dynOff + dynSz && o + (u32)16 <= d.length(); o = o + (u32)16)
                {
                u32 tag = Elf64.rd32(d, o);
                u32 val = Elf64.rd32(d, o + (u32)8);
                if (tag == (u32)6) symAddr = val;        // DT_SYMTAB
                else if (tag == (u32)4) hashAddr = val;  // DT_HASH
                }
            u32 so = symAddr != (u32)0 ? Elf64.loadOffset(d, symAddr) : (u32)0;
            u32 ho = hashAddr != (u32)0 ? Elf64.loadOffset(d, hashAddr) : (u32)0;
            if (so != (u32)0 && ho != (u32)0 && ho + (u32)8 <= d.length())
                {
                dynsymOff = so;
                dynsymSz = Elf64.rd32(d, ho + (u32)4) * (u32)24;   // nchain = the symbol count
                }
            }

        ElfSharedInfo* info = new ElfSharedInfo();
        // Every GLOBAL or WEAK symbol with SHN_UNDEF: what the library needs
        // from whoever loads it.
        for (u32 o = dynsymOff; o + (u32)24 <= dynsymOff + dynsymSz && o + (u32)24 <= d.length(); o = o + (u32)24)
            {
            u32 stName = Elf64.rd32(d, o);
            u32 bind = ((u32)d.byteAt(o + (u32)4)) >> (u32)4;
            u32 shndx = Elf64.rd16(d, o + (u32)6);
            if (shndx != (u32)0 || stName == (u32)0)
                continue;
            if (bind != (u32)1 && bind != (u32)2)
                continue; // GLOBAL / WEAK
            String* n = Elf64.strAt(d, strOff, strSz, stName);
            if (n.byteLength() > (u32)0)
                info.undefined().add((Object*)n);
            continue;
            }
        // …and every DEFINED global, which is what an app links AGAINST.
        for (u32 o = dynsymOff; o + (u32)24 <= dynsymOff + dynsymSz && o + (u32)24 <= d.length(); o = o + (u32)24)
            {
            u32 stName = Elf64.rd32(d, o);
            u32 bind = ((u32)d.byteAt(o + (u32)4)) >> (u32)4;
            u32 shndx = Elf64.rd16(d, o + (u32)6);
            if (shndx == (u32)0 || stName == (u32)0)
                continue;
            // STB_GNU_UNIQUE (10) is a global too.
            if (bind != (u32)1 && bind != (u32)2 && bind != (u32)10)
                continue;
            String* n = Elf64.strAt(d, strOff, strSz, stName);
            if (n.byteLength() > (u32)0)
                info.exported().add((Object*)n);
            }
        info.setSoname(path.lastPathComponent());
        for (u32 o = dynOff; dynOff != (u32)0 && o + (u32)16 <= dynOff + dynSz && o + (u32)16 <= d.length(); o = o + (u32)16)
            {
            u32 tag = Elf64.rd32(d, o);
            u32 val = Elf64.rd32(d, o + (u32)8);
            if (tag == (u32)DT_NULL)
                break;
            if (tag == (u32)DT_SONAME)
                {
                String* n = Elf64.strAt(d, strOff, strSz, val);
                if (n.byteLength() > (u32)0)
                    info.setSoname(n);
                }
            }
        return info;
        }

    static u32 rd16(Data* d, u32 at)
        {
        return (u32)d.byteAt(at) | ((u32)d.byteAt(at + (u32)1) << (u32)8);
        }

    static u32 rd32(Data* d, u32 at)
        {
        return (u32)d.byteAt(at) | ((u32)d.byteAt(at + (u32)1) << (u32)8) | ((u32)d.byteAt(at + (u32)2) << (u32)16) | ((u32)d.byteAt(at + (u32)3) << (u32)24);
        }

    static String* strAt(Data* d, u32 base, u32 size, u32 off)
        {
        String* out = new String();
        if (off >= size)
            return out;
        u32 i = base + off;
        while (i < d.length() && i < base + size && d.byteAt(i) != (u8)0)
            {
            out.appendByte(d.byteAt(i));
            i = i + (u32)1;
            }
        return out;
        }

    // ── The SHARED OBJECT (ET_DYN) ───────────────────────────────────────
    //
    // The Linux analogue of MachO.dylib: `soname` names the library, `exports`
    // are the `.globl` names it publishes, `needed` its DT_NEEDEDs, `iface` the
    // serialised module interface that rides in a `.xtc.iface` section so
    // `#import <Lib>` can read the types out of the binary.
    //
    // `entry` non-empty makes a dynamically-linked EXECUTABLE instead — the
    // same file plus PT_PHDR, PT_INTERP and an e_entry, because ld.so processes
    // exactly the PT_DYNAMIC either way.
    // `absSyms` are names whose recorded value is the WHOLE answer rather than
    // an offset from a section base — the linker-synthesised init/fini array
    // bounds, and weak undefineds that resolved to absolute zero. They only
    // arise on the dynamic-EXECUTABLE path, where foreign objects are merged;
    // a library link passes none and the output is unchanged.
    // The definitions every image carrying them shares (#1696): `.weak` ones,
    // a library's copy of a standard-library file's state. Each is exported
    // and reached as an import is: through a GOT slot the loader fills by
    // symbol (GLOB_DAT) and, in data, by R_X86_64_64, both against the
    // export's own dynamic symbol. The loader resolves them to the first
    // definition in its search order, so every image uses one copy.
    Set* _interposed;
    void setInterposed(Set* s)
        {
        _interposed = s;
        }
    bool interposedDef(Map* symbols, Map* absSet, String* n)
        {
        return _interposed != (Set*)0 && _interposed.contains((Hashable*)n)
            && symbols.get((Hashable*)n) != (Object*)0 && !Elf64.inSet(absSet, n);
        }

    void sharedObject(Data* textIn, SectionBytes* dataIn, Map* symbols, Array* dataSyms,
                      Array* exportsIn, Array* fixups, String* soname,
                      Array* needed, String* entry, String* runpath, Array* iface,
                      Array* absSyms, SectionBytes* bss, Array* bssSyms, u32 bssAlign)
        {
        // The large tail's names, so the imports and GOT slots below can tell
        // them; their offsets follow the bss fold (#646).
        _largeOff = new Map();
        _tailExtent = (u64)0;
        if (_largeTail != (Array*)0)
            for (u32 i = (u32)0; i < _largeTail.count(); i = i + (u32)1)
                _largeOff.set((Hashable*)((Array*)_largeTail.get(i)).get((u32)0), (Object*)Number.with((u64)0));
        // O(1) membership sets for the per-fixup / per-symbol loops below
        // (were O(n^2) linear scans of dataSyms/absSyms per fixup).
        Map* dataSet = Elf64.setOf(dataSyms);
        Map* absSet = Elf64.setOf(absSyms);
        bool isExec = entry != (String*)0 && entry.byteLength() > (u32)0;
        if (isExec && (symbols.get((Hashable*)entry) == (Object*)0 || Elf64.inSet(dataSet, entry)))
            {
            failWith(String.withCString("entry symbol is not defined in .text:"), entry);
            return;
            }
        bool hasIface = iface != (Array*)0 && iface.count() > (u32)0;

        // ── 1. imports ───────────────────────────────────────────────────
        // A call (Rel32) import is reached through a thunk; a GOT-loaded DATA
        // import through a slot the loader fills. A `.quad` data word naming an
        // import (a vtable word for another module's class or method) takes an
        // R_X86_64_64 against the symbol, which the loader fills with its
        // address. Anything else undefined cannot be imported at all — the
        // referencing instruction would have to be rewritten — so it is refused
        // rather than relocated against zero, which would be a null call at run
        // time.
        Array* imports = new Array();
        Array* dataImports = new Array();
        Map* importsSet = new Map();
        Map* dataImportsSet = new Map();
        Array* wordCand = new Array();
        Map* wordCandSet = new Map();
        Array* interpGot = new Array();   // interposed definitions GOT-loaded, first-seen order
        Map* interpGotSet = new Map();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fixups.get(i);
            if (f.kind() == (u32)X86FIX_TPOFF32)
                continue; // a constant (setTls), no symbol
            if (interposedDef(symbols, absSet, f.symbol()))
                {
                bool g = f.kind() == (u32)X86FIX_GOTLOAD || f.kind() == (u32)X86FIX_GOTREF;
                if (g && !Elf64.inSet(interpGotSet, f.symbol()))
                    {
                    interpGot.add((Object*)f.symbol());
                    interpGotSet.set((Hashable*)f.symbol(), (Object*)Number.withU32((u32)1));
                    }
                else if (!g && f.kind() != (u32)X86FIX_ABS64)
                    {
                    failWith(String.withCString(
                                 "a definition every image shares is reached without a GOT load "
                                 "(it would bind to this image's copy):"),
                             f.symbol());
                    return;
                    }
                continue;
                }
            if (symbols.get((Hashable*)f.symbol()) != (Object*)0 || isLarge(f.symbol()))
                continue;
            bool isGot = f.kind() == (u32)X86FIX_GOTLOAD || f.kind() == (u32)X86FIX_GOTREF;
            if (f.kind() == (u32)X86FIX_ABS64)
                {
                if (!Elf64.inSet(wordCandSet, f.symbol()))
                    {
                    wordCand.add((Object*)f.symbol());
                    wordCandSet.set((Hashable*)f.symbol(), (Object*)Number.withU32((u32)1));
                    }
                continue;
                }
            if (f.kind() != (u32)X86FIX_REL32 && !isGot)
                {
                failWith(String.withCString(
                             "undefined symbol reached without a GOT load (a shared object "
                             "imports only through a GOT indirection, a call or a data word):"),
                         f.symbol());
                return;
                }
            if (isGot && !Elf64.inSet(dataImportsSet, f.symbol()))
                {
                dataImports.add((Object*)f.symbol());
                dataImportsSet.set((Hashable*)f.symbol(), (Object*)Number.withU32((u32)1));
                }
            if (!Elf64.inSet(importsSet, f.symbol()))
                {
                imports.add((Object*)f.symbol());
                importsSet.set((Hashable*)f.symbol(), (Object*)Number.withU32((u32)1));
                }
            }
        // A symbol named only by data words needs a dynamic symbol but no GOT
        // slot or thunk; one also called or GOT-loaded is already an import.
        Array* wordImports = new Array();
        for (u32 i = (u32)0; i < wordCand.count(); i = i + (u32)1)
            if (!Elf64.inSet(importsSet, (String*)wordCand.get(i)))
                wordImports.add(wordCand.get(i));

        // ── 2. exports ───────────────────────────────────────────────────
        // SORTED, not in `.globl` order: the symbol table's order is part of
        // the file, and leaving it to the order the assembler happened to see
        // the directives would make the output depend on the source's layout.
        // A library's constructor-table bounds stay private: its table reaches
        // the program through its init entry (below), and an exported
        // `__xt_ctors_start` is only something another image could bind to.
        Array* exports = new Array();
        Map* exportsSet = new Map();
        for (u32 i = (u32)0; exportsIn != (Array*)0 && i < exportsIn.count(); i = i + (u32)1)
            {
            String* n = (String*)exportsIn.get(i);
            if (!isExec && (n.equals(String.withCString("__xt_ctors_start"))
                            || n.equals(String.withCString("__xt_ctors_end"))))
                continue;
            if (symbols.get((Hashable*)n) != (Object*)0 && !Elf64.inSet(exportsSet, n))
                {
                exports.add((Object*)n);
                exportsSet.set((Hashable*)n, (Object*)Number.withU32((u32)1));
                }
            }
        Elf64.sortStrings(exports);

        // ── 3. sizes, then addresses ─────────────────────────────────────
        Data* text = Data.withData(textIn);
        SectionBytes* data = dataIn.copy();

        // Fold COMMON (NOBITS) storage onto the END of data. Here .got/.dynamic
        // precede .data in the RW segment, so .data stays last and its trailing
        // bss zeros are trimmed from p_filesz by fileSizeOf below. Rebase the bss
        // syms (classified as data syms) from bss-relative to data-relative.
        if (bss.length() > (u32)0)
            {
            u32 bal = bssAlign < (u32)8 ? (u32)8 : bssAlign;
            while (data.length() % bal != (u32)0)
                data.appendByte((u8)((u32)0));
            u32 bbase = data.length();
            for (u32 bi = (u32)0; bi < bssSyms.count(); bi = bi + (u32)1)
                {
                String* bnm = (String*)bssSyms.get(bi);
                Object* bo = symbols.get((Hashable*)bnm);
                if (bo != (Object*)0)
                    symbols.set((Hashable*)bnm, (Object*)Number.withU32(bbase + ((Number*)bo).asU32()));
                }
            data.append(bss);
            }
        // The large tail: after everything else, in memory only.
        if (_largeTail != (Array*)0 && _largeTail.count() > (u32)0)
            {
            u64 cur = (u64)data.length();
            for (u32 i = (u32)0; i < _largeTail.count(); i = i + (u32)1)
                {
                Array* e = (Array*)_largeTail.get(i);
                u64 al = (u64)((Number*)e.get((u32)2)).asU32();
                if (al < (u64)4096)
                    al = (u64)4096;
                cur = (cur + al - (u64)1) & ~(al - (u64)1);
                _largeOff.set((Hashable*)e.get((u32)0), (Object*)Number.with(cur));
                cur = cur + ((Number*)e.get((u32)1)).asU64();
                }
            _tailExtent = cur - (u64)data.length();
            }

        // A GOT reference to an ABSOLUTE symbol — a linker-synthesised init/fini
        // bound, or a weak undefined resolved to zero — cannot be relaxed to
        // `lea`: lea computes a PC-relative ADDRESS, and the point of an
        // absolute symbol is that its value IS the answer. Each gets a real GOT
        // slot holding that value, with no relocation, because there is no load
        // bias to add to it. Only the dynamic-executable path produces any.
        Array* absGot = new Array();
        Map* absGotSet = new Map();
        for (u32 i = (u32)0; absSyms != (Array*)0 && i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* fx = (X86Fixup*)fixups.get(i);
            if (fx.kind() != (u32)X86FIX_GOTLOAD && fx.kind() != (u32)X86FIX_GOTREF)
                continue;
            if (symbols.get((Hashable*)fx.symbol()) == (Object*)0)
                continue;
            if (!Elf64.inSet(absSet, fx.symbol()))
                continue;
            if (!Elf64.inSet(absGotSet, fx.symbol()))
                {
                absGot.add((Object*)fx.symbol());
                absGotSet.set((Hashable*)fx.symbol(), (Object*)Number.withU32((u32)1));
                }
            }
        // A GOT reference to a symbol this image DEFINES that cannot be relaxed
        // to `lea` — a plain GOTPCREL, which reads the slot as data, or a
        // GOTPCRELX on an instruction other than `mov` (musl's exit code
        // compares against `__fini_array_start@GOTPCREL`) — gets a real slot
        // holding the symbol's address, with a RELATIVE relocation for the load
        // bias. First-seen order.
        Array* localGot = new Array();
        Map* localGotSet = new Map();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* fx = (X86Fixup*)fixups.get(i);
            bool largeGot = (fx.kind() == (u32)X86FIX_GOTLOAD || fx.kind() == (u32)X86FIX_GOTREF) && isLarge(fx.symbol());
            if (interposedDef(symbols, absSet, fx.symbol()))
                continue;
            if (!largeGot && !Elf64.needsLocalGotSlot(fx, symbols, absSet, text))
                continue;
            if (!Elf64.inSet(localGotSet, fx.symbol()))
                {
                localGot.add((Object*)fx.symbol());
                localGotSet.set((Hashable*)fx.symbol(), (Object*)Number.withU32((u32)1));
                }
            }
        u32 ngot = imports.count() + absGot.count() + localGot.count() + interpGot.count();
        // Positions by name, for the fixups below (#335).
        NameIndex* importsAt = NameIndex.of(imports);
        NameIndex* absGotAt = NameIndex.of(absGot);
        NameIndex* localGotAt = NameIndex.of(localGot);
        NameIndex* wordImportsAt = NameIndex.of(wordImports);
        NameIndex* interpGotAt = NameIndex.of(interpGot);
        NameIndex* exportsAt = NameIndex.of(exports);
        // An interposed definition is relocated against its export.
        for (u32 i = (u32)0; _interposed != (Set*)0 && i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fixups.get(i);
            if (f.kind() != (u32)X86FIX_TPOFF32 && interposedDef(symbols, absSet, f.symbol())
                && !Elf64.inSet(exportsSet, f.symbol()))
                {
                failWith(String.withCString("a definition every image shares is not exported:"), f.symbol());
                return;
                }
            }

        u32 thunkOff = text.length(); // thunks are appended to .text
        u32 nsym = (u32)1 + exports.count() + imports.count() + wordImports.count();

        Array* symOrder = ElfDyn.symbolOrder(exports, imports, wordImports);
        Map* strOff = new Map();
        Data* dynstr = ElfDyn.stringTable(symOrder, strOff);
        u32 sonameOff = (u32)0;
        if (soname != (String*)0 && soname.byteLength() > (u32)0)
            sonameOff = ElfDyn.intern(dynstr, strOff, soname);
        Array* neededOff = new Array();
        if (needed != (Array*)0)
            for (u32 i = (u32)0; i < needed.count(); i = i + (u32)1)
                neededOff.add((Object*)Number.withU32(
                    ElfDyn.intern(dynstr, strOff, (String*)needed.get(i))));
        bool hasRunpath = runpath != (String*)0 && runpath.byteLength() > (u32)0;
        u32 runpathOff = hasRunpath ? ElfDyn.intern(dynstr, strOff, runpath) : (u32)0;

        u32 hashSz = ElfDyn.hashSize(nsym);
        // A library's init entry (bug 470): libinit-linux.s lays out one
        // pointer between __xt_init_array_start and __xt_init_array_end, the
        // function that registers the library's constructor table with the
        // program. It becomes DT_INIT_ARRAY; its word already has a RELATIVE
        // relocation.
        String* iaS = String.withCString("__xt_init_array_start");
        String* iaE = String.withCString("__xt_init_array_end");
        bool hasInit = !isExec && Elf64.inSet(dataSet, iaS) && Elf64.inSet(dataSet, iaE)
                       && symbols.get((Hashable*)iaS) != (Object*)0
                       && symbols.get((Hashable*)iaE) != (Object*)0
                       && ((Number*)symbols.get((Hashable*)iaE)).asU32()
                              > ((Number*)symbols.get((Hashable*)iaS)).asU32();
        u32 nDyn = (u32)8 + (isExec ? (u32)0 : (u32)1) + (hasRunpath ? (u32)1 : (u32)0)
                   + (hasInit ? (u32)2 : (u32)0) + neededOff.count() + (u32)1;

        // Only an ABS64 needs a dynamic relocation: RELATIVE for a symbol this
        // image defines, R_X86_64_64 for an import. A PC32Data slot — a jump
        // table's `.long target - base` — is a difference of two in-image
        // addresses, invariant under the load bias, so it is resolved here and
        // gets none. (Lumping it in emitted an 8-byte RELATIVE over a 4-byte
        // slot and left the table zero.) A `.quad` of an ABSOLUTE symbol is
        // its value, which no load bias changes, so it gets none either.
        Array* absFixups = new Array();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fixups.get(i);
            if (f.kind() != (u32)X86FIX_ABS64)
                continue;
            if (symbols.get((Hashable*)f.symbol()) != (Object*)0 && Elf64.inSet(absSet, f.symbol()))
                continue;
            absFixups.add((Object*)f);
            }
        u32 nRela = absFixups.count() + imports.count() + localGot.count() + interpGot.count();

        // The class tables' run (#34) adds one more.
        Array* vt = Elf64.vtblRun(symbols);
        u32 nphdr = (isExec ? (u32)7 : (u32)5) + (vt != (Array*)0 ? (u32)1 : (u32)0) + (_tlsSize > (u32)0 ? (u32)1 : (u32)0);
        u32 interpOff = roundUpTo((u32)EHDR_SZ + nphdr * (u32)PHDR_SZ, (u32)8);
        u32 interpSz = isExec ? (u32)28 : (u32)0; // "/lib64/ld-linux-x86-64.so.2" + NUL
        u32 roOff = roundUpTo(interpOff + interpSz, (u32)8);
        u32 symOffB = roOff;
        u32 strOffB = symOffB + nsym * (u32)SYM_SZ;
        u32 hashOff = roundUpTo(strOffB + dynstr.length(), (u32)8);
        u32 relaOff = hashOff + hashSz;
        u32 roEnd = relaOff + nRela * (u32)RELA_SZ;

        u32 textOff = roundUpTo(roEnd, (u32)ELF_PAGE) + (u32)ELF_PAGE;
        u32 textLen = text.length() + imports.count() * (u32)THUNK_SZ;
        // .got and .dynamic precede .data in the RW segment so .data stays last
        // and its trailing zeros can be left out of the file.
        u32 rwOff = roundUpTo(textOff + textLen, (u32)ELF_PAGE) + (u32)ELF_PAGE;
        u32 gotOff = rwOff;
        u32 dynOff = gotOff + ngot * (u32)8;
        // On a page, as the static image's .data is: a gpu-globals array is
        // 16 KB-aligned within .data, so it lands on a page only if .data does.
        u32 dataAddr = roundUpTo(dynOff + nDyn * (u32)DYN_SZ, (u32)ELF_PAGE);
        u32 rwEnd = dataAddr + data.length();

        u32 textAddr = textOff; // ET_DYN vaddr == file offset
        u32 thunkAddr = textOff + thunkOff;

        // ── 4. thunks: jmp qword ptr [rip + <got slot>] ──────────────────
        for (u32 i = (u32)0; i < imports.count(); i = i + (u32)1)
            {
            u32 here = thunkAddr + i * (u32)THUNK_SZ;
            i32 rel = (i32)(gotOff + i * (u32)8) - (i32)(here + (u32)THUNK_SZ);
            text.appendByte((u8)((u32)$FF));
            text.appendByte((u8)((u32)$25));
            for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
                text.appendByte((u8)(((u32)rel >> ((u32)8 * b)) & (u32)$FF));
            }

        // ── 5. resolve the fixups ────────────────────────────────────────
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fixups.get(i);
            // TPOFF32: the addend is already the %fs-relative offset.
            if (f.kind() == (u32)X86FIX_TPOFF32)
                {
                if (f.offset() + (u32)4 > text.length())
                    {
                    failWith(String.withCString("tpoff fixup past the end of text"), f.symbol());
                    return;
                    }
                for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
                    text.setByteAt(f.offset() + b, (u8)(((u32)f.addend() >> ((u32)8 * b)) & (u32)$FF));
                continue;
                }
            Object* off = symbols.get((Hashable*)f.symbol());
            bool isGot = f.kind() == (u32)X86FIX_GOTLOAD || f.kind() == (u32)X86FIX_GOTREF;
            // A symbol in the large tail (#646): only through its local GOT
            // slot, which a RELATIVE relocation fills at load time.
            if (isLarge(f.symbol()))
                {
                if (!isGot || f.offset() + (u32)4 > text.length())
                    {
                    failWith(String.withCString("a global of 1 GiB or more is reached only through its GOT slot:"), f.symbol());
                    return;
                    }
                u32 lt = gotOff + (imports.count() + absGot.count() + localGotAt.at(f.symbol())) * (u32)8;
                i32 lrel = (i32)lt - (i32)(textAddr + f.offset()) + f.addend();
                for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
                    text.setByteAt(f.offset() + b, (u8)(((u32)lrel >> ((u32)8 * b)) & (u32)$FF));
                continue;
                }
            u32 target;
            if (off != (Object*)0)
                target = (absSyms != (Array*)0 && Elf64.inSet(absSet, f.symbol()))
                             ? ((Number*)off).asU32()
                             : (Elf64.inSet(dataSet, f.symbol()) ? dataAddr : textAddr) + ((Number*)off).asU32();
            else if (isGot)
                target = gotOff + importsAt.at(f.symbol()) * (u32)8;
            else if (f.kind() == (u32)X86FIX_ABS64)
                target = (u32)0; // an import: the loader writes S + A
            else
                target = thunkAddr + importsAt.at(f.symbol()) * (u32)THUNK_SZ;

            if (f.kind() == (u32)X86FIX_ABS64)
                {
                if (f.offset() + (u32)8 > data.length())
                    {
                    failWith(String.withCString("abs64 fixup past end of data:"), f.symbol());
                    return;
                    }
                u32 v = off == (Object*)0 ? (u32)0 : target + (u32)f.addend();
                for (u32 b = (u32)0; b < (u32)8; b = b + (u32)1)
                    data.setByteAt(f.offset() + b, (u8)(b < (u32)4 ? ((v >> ((u32)8 * b)) & (u32)$FF) : (u32)0));
                continue;
                }
            if (f.kind() == (u32)X86FIX_PC32DATA)
                {
                if (f.offset() + (u32)4 > data.length())
                    {
                    failWith(String.withCString("pc32 fixup past end of data:"), f.symbol());
                    return;
                    }
                i32 drel = (i32)target - (i32)(dataAddr + f.offset()) + f.addend();
                for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
                    data.setByteAt(f.offset() + b,
                                   (u8)(((u32)drel >> ((u32)8 * b)) & (u32)$FF));
                continue;
                }
            if (f.offset() + (u32)4 > text.length())
                {
                failWith(String.withCString("fixup past end of text:"), f.symbol());
                return;
                }
            // A GOTPCRELX `mov` to a symbol we DEFINE has no GOT slot: relax
            // mov→lea and resolve directly. Any other GOT reference to one we
            // define reads its local slot. One to an IMPORT keeps the load,
            // because its displacement must point at the loader-filled slot.
            bool isAbsSym = off != (Object*)0 && absSyms != (Array*)0 && Elf64.inSet(absSet, f.symbol());
            if (isGot && interposedDef(symbols, absSet, f.symbol()))
                {
                // The loader fills its slot: never relaxed to `lea`.
                target = gotOff + (imports.count() + absGot.count() + localGot.count()
                                   + interpGotAt.at(f.symbol())) * (u32)8;
                }
            else if (isGot && isAbsSym)
                {
                target = gotOff + (imports.count() + absGotAt.at(f.symbol())) * (u32)8;
                }
            else if (Elf64.needsLocalGotSlot(f, symbols, absSet, text))
                {
                target = gotOff + (imports.count() + absGot.count() + localGotAt.at(f.symbol())) * (u32)8;
                }
            else if (f.kind() == (u32)X86FIX_GOTLOAD && off != (Object*)0)
                {
                text.setByteAt(f.offset() - (u32)2, (u8)((u32)$8D));
                }
            i32 rel = (i32)target - (i32)(textAddr + f.offset()) + f.addend();
            for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
                text.setByteAt(f.offset() + b,
                               (u8)(((u32)rel >> ((u32)8 * b)) & (u32)$FF));
            }
        u32 dataFileSz = fileSizeOf(data);
        u32 rwFileEnd = dataAddr + dataFileSz;

        // ── 6. the file ──────────────────────────────────────────────────
        p8((u32)$7F);
        p8((u32)'E');
        p8((u32)'L');
        p8((u32)'F');
        p8((u32)2);
        p8((u32)1);
        p8((u32)1);
        p8((u32)0);
        p8((u32)0);
        for (u32 i = (u32)0; i < (u32)7; i = i + (u32)1)
            p8((u32)0);
        p16((u32)ET_DYN);
        p16((u32)EM_X86_64);
        p32((u32)1);
        u32 entryField = _out.length();
        p64((u32)0); // e_entry — patched below
        p64((u32)EHDR_SZ);
        u32 shoffField = _out.length();
        p64((u32)0); // e_shoff — patched below
        p32((u32)0);
        p16((u32)EHDR_SZ);
        p16((u32)PHDR_SZ);
        p16(nphdr);
        p16((u32)SHDR_SZ);
        u32 shnumField = _out.length();
        p16((u32)0);
        p16((u32)0); // e_shnum / e_shstrndx — patched

        if (isExec)
            {
            phdr((u32)PT_PHDR, (u32)PF_R, (u32)EHDR_SZ, nphdr * (u32)PHDR_SZ, (u32)8);
            phdr((u32)PT_INTERP, (u32)PF_R, interpOff, interpSz, (u32)1);
            }
        phdr((u32)PT_LOAD, (u32)PF_R, (u32)0, roEnd, (u32)ELF_PAGE);
        phdr((u32)PT_LOAD, (u32)PF_R | (u32)PF_X, textOff, textLen, (u32)ELF_PAGE);
        // By hand: the one segment whose file and memory sizes differ.
        p32((u32)PT_LOAD);
        p32((u32)PF_R | (u32)PF_W);
        p64(rwOff);
        p64(rwOff);
        p64(rwOff);
        p64(rwFileEnd - rwOff);
        p64w((u64)(rwEnd - rwOff) + _tailExtent); // the large tail in memory too (#646)
        p64((u32)ELF_PAGE);
        phdr((u32)PT_DYNAMIC, (u32)PF_R | (u32)PF_W, dynOff, nDyn * (u32)DYN_SZ, (u32)8);
        // Present with no PF_X: without it the loader assumes an executable
        // stack is wanted and refuses to map the image.
        p32((u32)PT_GNU_STACK);
        p32((u32)PF_R | (u32)PF_W);
        p64((u32)0);
        p64((u32)0);
        p64((u32)0);
        p64((u32)0);
        p64((u32)0);
        p64((u32)$10);
        // The class tables' run (#34), inside the RW segment.
        if (vt != (Array*)0)
            {
            u32 vlo = ((Number*)vt.get((u32)0)).asU32();
            u32 vhi = ((Number*)vt.get((u32)1)).asU32();
            phdr((u32)$60787476, (u32)PF_R, dataAddr + vlo, vhi - vlo, (u32)8);
            }
        // The thread-local template (setTls), inside the RW segment.
        if (_tlsSize > (u32)0)
            phdr((u32)7, (u32)PF_R, dataAddr + _tlsOff, _tlsSize, _tlsAlign); // PT_TLS

        if (isExec)
            {
            padTo(interpOff);
            String* it = String.withCString("/lib64/ld-linux-x86-64.so.2");
            for (u32 i = (u32)0; i < it.byteLength(); i = i + (u32)1)
                p8((u32)it.byteAt(i));
            p8((u32)0);
            }
        padTo(symOffB);
        // Data symbols' sizes (#2155): see ElfDyn.dataSizes.
        Map* dataSizeOf = ElfDyn.dataSizes(symbols, dataSyms, absSet, data.length() + (u32)_tailExtent);
        for (u32 i = (u32)0; i < symOrder.count(); i = i + (u32)1)
            {
            String* n = (String*)symOrder.get(i);
            bool isNull = i == (u32)0;
            Object* off = isNull ? (Object*)0 : symbols.get((Hashable*)n);
            // A defined data symbol, or an undefined DATA import, is
            // STT_OBJECT; everything else a function. Advisory for GLOB_DAT,
            // but it keeps `nm` and the loader's diagnostics honest. An import
            // named only by data words may be either, and is STT_NOTYPE.
            bool inData = off != (Object*)0 ? Elf64.inSet(dataSet, n)
                                            : (!isNull && Elf64.inSet(dataImportsSet, n));
            bool wordOnly = !isNull && off == (Object*)0 && i >= (u32)1 + exports.count() + imports.count();
            u32 stt = wordOnly ? (u32)STT_NOTYPE : (inData ? (u32)STT_OBJECT : (u32)STT_FUNC);
            p32(isNull ? (u32)0 : ElfDyn.lookup(strOff, n));
            p8(isNull ? (u32)0 : (((u32)STB_GLOBAL << (u32)4) | stt));
            p8((u32)0);
            bool isAbs = off != (Object*)0 && Elf64.inSet(absSet, n);
            // SHN_ABS: the value is the answer, and the loader must not add a
            // section base to it. Else the section the symbol is in: .text,
            // .data, or the .bss past the data's file bytes (5, 6 and 7 in the
            // section list below): a linker copying a data symbol makes its
            // copy in a section like it, which .dynsym's index 1 made
            // read-only (#2155). As the reference.
            u32 shx = !inData ? (u32)5
                              : (off != (Object*)0 && ((Number*)off).asU32() >= dataFileSz && data.length() > dataFileSz ? (u32)7 : (u32)6);
            p16(isNull || off == (Object*)0 ? (u32)0
                                            : (isAbs ? (u32)$FFF1 : shx));
            p64(off == (Object*)0 ? (u32)0
                                  : (isAbs ? ((Number*)off).asU32()
                                           : (inData ? dataAddr : textAddr) + ((Number*)off).asU32()));
            Object* dsz = off != (Object*)0 && inData && !isAbs ? dataSizeOf.get((Hashable*)n) : (Object*)0;
            p64(dsz != (Object*)0 ? ((Number*)dsz).asU32() : (u32)0); // st_size
            }
        padTo(strOffB);
        _out.append(dynstr);

        padTo(hashOff);
        _out.append(ElfDyn.hashTable(symOrder));

        padTo(relaOff);
        // R_X86_64_RELATIVE, or R_X86_64_64 against an import
        for (u32 i = (u32)0; i < absFixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)absFixups.get(i);
            if (symbols.get((Hashable*)f.symbol()) == (Object*)0)
                {
                u32 wi = importsAt.at(f.symbol());
                u32 symIdx = wi < imports.count()
                                 ? (u32)1 + exports.count() + wi
                                 : (u32)1 + exports.count() + imports.count() + wordImportsAt.at(f.symbol());
                p64(dataAddr + f.offset());
                p32((u32)R_X86_64_64);
                p32(symIdx);
                p32((u32)f.addend()); // r_addend, sign-extended
                p32(f.addend() < 0 ? (u32)$FFFFFFFF : (u32)0);
                continue;
                }
            if (interposedDef(symbols, absSet, f.symbol()))
                {
                p64(dataAddr + f.offset());
                p32((u32)R_X86_64_64);
                p32((u32)1 + exportsAt.at(f.symbol()));
                p32((u32)f.addend());
                p32(f.addend() < 0 ? (u32)$FFFFFFFF : (u32)0);
                continue;
                }
            u32 target = (Elf64.inSet(dataSet, f.symbol()) ? dataAddr : textAddr) + ((Number*)symbols.get((Hashable*)f.symbol())).asU32() + (u32)f.addend();
            p64(dataAddr + f.offset());
            p64((u32)R_X86_64_RELATIVE);
            p64(target);
            }
        // R_X86_64_GLOB_DAT
        for (u32 i = (u32)0; i < imports.count(); i = i + (u32)1)
            {
            u32 symIdx = (u32)1 + exports.count() + i;
            p64(gotOff + i * (u32)8);
            // r_info is (sym << 32) | type; p64 writes a 32-bit low half and a
            // zero high half, so the two words go out by hand.
            p32((u32)R_X86_64_GLOB_DAT);
            p32(symIdx);
            p64((u32)0);
            }
        // R_X86_64_RELATIVE for the local GOT slots
        for (u32 i = (u32)0; i < localGot.count(); i = i + (u32)1)
            {
            String* lg = (String*)localGot.get(i);
            p64(gotOff + (imports.count() + absGot.count() + i) * (u32)8);
            p64((u32)R_X86_64_RELATIVE);
            if (isLarge(lg))
                p64w((u64)dataAddr + ((Number*)_largeOff.get((Hashable*)lg)).asU64());
            else
                p64(Elf64.localAddr(symbols, dataSet, lg, textAddr, dataAddr));
            }
        // R_X86_64_GLOB_DAT for the interposed definitions' slots, against
        // their exports (#1696).
        for (u32 i = (u32)0; i < interpGot.count(); i = i + (u32)1)
            {
            p64(gotOff + (imports.count() + absGot.count() + localGot.count() + i) * (u32)8);
            p32((u32)R_X86_64_GLOB_DAT);
            p32((u32)1 + exportsAt.at((String*)interpGot.get(i)));
            p64((u32)0);
            }

        padTo(textOff);
        _out.append(text);
        padTo(gotOff);
        for (u32 i = (u32)0; i < imports.count(); i = i + (u32)1)
            p64((u32)0);
        for (u32 i = (u32)0; i < absGot.count(); i = i + (u32)1)
            {
            Object* v = symbols.get((Hashable*)absGot.get(i));
            p64(v == (Object*)0 ? (u32)0 : ((Number*)v).asU32());
            }
        for (u32 i = (u32)0; i < localGot.count(); i = i + (u32)1)
            {
            String* lg = (String*)localGot.get(i);
            if (isLarge(lg))
                p64w((u64)dataAddr + ((Number*)_largeOff.get((Hashable*)lg)).asU64());
            else
                p64(Elf64.localAddr(symbols, dataSet, lg, textAddr, dataAddr));
            }
        for (u32 i = (u32)0; i < interpGot.count(); i = i + (u32)1)
            p64((u32)0);

        padTo(dynOff);
        for (u32 i = (u32)0; i < neededOff.count(); i = i + (u32)1)
            dyn((u32)DT_NEEDED, ((Number*)neededOff.get(i)).asU32());
        if (!isExec)
            dyn((u32)DT_SONAME, sonameOff);
        if (hasRunpath)
            dyn((u32)DT_RUNPATH, runpathOff);
        dyn((u32)DT_HASH, hashOff);
        dyn((u32)DT_STRTAB, strOffB);
        dyn((u32)DT_SYMTAB, symOffB);
        dyn((u32)DT_STRSZ, dynstr.length());
        dyn((u32)DT_SYMENT, (u32)SYM_SZ);
        dyn((u32)DT_RELA, relaOff);
        dyn((u32)DT_RELASZ, nRela * (u32)RELA_SZ);
        dyn((u32)DT_RELAENT, (u32)RELA_SZ);
        if (hasInit)
            {
            u32 ia = ((Number*)symbols.get((Hashable*)iaS)).asU32();
            dyn((u32)DT_INIT_ARRAY, dataAddr + ia);
            dyn((u32)DT_INIT_ARRAYSZ, ((Number*)symbols.get((Hashable*)iaE)).asU32() - ia);
            }
        dyn((u32)DT_NULL, (u32)0);

        padTo(dataAddr);
        data.appendRangeTo(_out, (u32)0, dataFileSz);

        // ── section headers ──────────────────────────────────────────────
        // ld.so reads program headers only and never looks at these, but
        // without them `readelf -S`, `nm` and gdb see an object with no
        // sections at all. They cost a few hundred bytes at the end.
        //
        // .symtab lists every DEFINED symbol, not just the exported ones
        // .dynsym carries — the difference between `nm` showing an API and
        // showing the internals you need when something faults inside.
        Array* defNames = new Array();
        Array* dk = symbols.allKeys();
        for (u32 i = (u32)0; i < dk.count(); i = i + (u32)1)
            if (!Elf64.isAsmLabel((String*)dk.get(i)))
                defNames.add(dk.get(i));
        Elf64.sortStrings(defNames);
        Data* strtab = new Data();
        strtab.appendByte((u8)0);
        Data* symtab = new Data();
        for (u32 i = (u32)0; i < (u32)SYM_SZ; i = i + (u32)1)
            symtab.appendByte((u8)0); // the null symbol
        for (u32 i = (u32)0; i < defNames.count(); i = i + (u32)1)
            {
            String* n = (String*)defNames.get(i);
            bool inData = Elf64.inSet(dataSet, n);
            Elf64.u32Into(symtab, strtab.length());
            for (u32 b = (u32)0; b < n.byteLength(); b = b + (u32)1)
                strtab.appendByte(n.byteAt(b));
            strtab.appendByte((u8)0);
            symtab.appendByte((u8)(((u32)STB_GLOBAL << (u32)4) | (inData ? (u32)STT_OBJECT : (u32)STT_FUNC)));
            symtab.appendByte((u8)0);
            // .text and .data are sections 5 and 6 in the list built below; the
            // two are named together rather than left as bare numbers in two
            // places that have to be kept in step.
            u32 sect = inData ? (u32)6 : (u32)5;
            symtab.appendByte((u8)(sect & (u32)$FF));
            symtab.appendByte((u8)(sect >> (u32)8));
            Elf64.u32Into(symtab, (inData ? dataAddr : textAddr) + ((Number*)symbols.get((Hashable*)n)).asU32());
            Elf64.u32Into(symtab, (u32)0);
            Elf64.u32Into(symtab, (u32)0);
            Elf64.u32Into(symtab, (u32)0); // st_size
            }

        // The non-allocated section CONTENTS, then their offsets.
        u32 symtabOff = roundUpTo(_out.length(), (u32)8);
        padTo(symtabOff);
        _out.append(symtab);
        u32 strtabOff = _out.length();
        _out.append(strtab);
        u32 ifaceOff = _out.length();
        if (hasIface)
            for (u32 i = (u32)0; i < iface.count(); i = i + (u32)1)
                p8(((Number*)iface.get(i)).asU32());
        // -g: the DWARF the assembler recorded, as non-allocated sections gdb
        // and lldb read from the executable (an executable only).
        DwarfWriter* dwarf = isExec ? Elf64.dwarfSections(textAddr, textLen, symbols, dataSyms)
                                    : (DwarfWriter*)0;
        Array* dwarfOffs = new Array();
        if (dwarf != (DwarfWriter*)0)
            for (u32 k = (u32)0; k < (u32)5; k = k + (u32)1)
                {
                dwarfOffs.add((Object*)Number.withU32(_out.length()));
                _out.append(dwarf.section(k));
                }

        // The section-name table, then the headers themselves.
        Array* names = new Array();
        names.add((Object*)String.withCString(""));
        names.add((Object*)String.withCString(".dynsym"));
        names.add((Object*)String.withCString(".dynstr"));
        names.add((Object*)String.withCString(".hash"));
        names.add((Object*)String.withCString(".rela.dyn"));
        names.add((Object*)String.withCString(".text"));
        names.add((Object*)String.withCString(".data"));
        // .bss (SHT_NOBITS) describes the trailing zero run of .data, and has a
        // header, and so a name and an index, only when there is such a run.
        u32 bssSz = data.length() > dataFileSz ? data.length() - dataFileSz : (u32)0;
        if (bssSz > (u32)0)
            names.add((Object*)String.withCString(".bss"));
        names.add((Object*)String.withCString(".got"));
        names.add((Object*)String.withCString(".dynamic"));
        names.add((Object*)String.withCString(".symtab"));
        names.add((Object*)String.withCString(".strtab"));
        if (hasIface)
            names.add((Object*)String.withCString(".xtc.iface"));
        u32 dwarfIdx = names.count();
        Array* order = DwarfWriter.order();
        if (dwarf != (DwarfWriter*)0)
            for (u32 k = (u32)0; k < (u32)5; k = k + (u32)1)
                {
                String* sn = String.withCString(".");
                sn.append((String*)order.get(k));
                names.add((Object*)sn);
                }
        names.add((Object*)String.withCString(".shstrtab"));
        Data* shstr = new Data();
        shstr.appendByte((u8)0);
        Map* shName = new Map();
        for (u32 i = (u32)1; i < names.count(); i = i + (u32)1)
            ElfDyn.intern(shstr, shName, (String*)names.get(i));
        u32 shstrOff = _out.length();
        _out.append(shstr);

        u32 shOff = roundUpTo(_out.length(), (u32)8);
        padTo(shOff);
        u32 nsec = names.count();
        u32 shstrIdx = nsec - (u32)1;
        // name, type, flags, addr, offset, size, link, info, align, entsize.
        shdrE((u32)0, (u32)0, (u32)0, (u32)0, (u32)0, (u32)0, (u32)0, (u32)0, (u32)0, (u32)0);
        // sh_link of .dynsym is its string table; sh_info the first global
        // index — everything we export is global, so that is 1.
        shdrE(ElfDyn.lookup(shName, (String*)names.get((u32)1)), (u32)11, (u32)2,
              symOffB, symOffB, nsym * (u32)SYM_SZ, (u32)2, (u32)1, (u32)8, (u32)SYM_SZ);
        shdrE(ElfDyn.lookup(shName, (String*)names.get((u32)2)), (u32)3, (u32)2,
              strOffB, strOffB, dynstr.length(), (u32)0, (u32)0, (u32)1, (u32)0);
        shdrE(ElfDyn.lookup(shName, (String*)names.get((u32)3)), (u32)5, (u32)2,
              hashOff, hashOff, hashSz, (u32)1, (u32)0, (u32)8, (u32)4);
        shdrE(ElfDyn.lookup(shName, (String*)names.get((u32)4)), (u32)4, (u32)2,
              relaOff, relaOff, nRela * (u32)RELA_SZ, (u32)1, (u32)0, (u32)8, (u32)RELA_SZ);
        shdrE(ElfDyn.lookup(shName, (String*)names.get((u32)5)), (u32)1, (u32)6,
              textOff, textOff, textLen, (u32)0, (u32)0, (u32)16, (u32)0);
        shdrE(ElfDyn.lookup(shName, (String*)names.get((u32)6)), (u32)1, (u32)3,
              dataAddr, dataAddr, dataFileSz, (u32)0, (u32)0, (u32)16, (u32)0);
        // .bss (SHT_NOBITS) describes the trailing zero run: .data holds only
        // the bytes in the file, so its header no longer counts bytes past the
        // file (the x86-64 half of 642). Emitted only when there are such bytes,
        // and then the sections after it are one index further on; the headers
        // are written in the names' order, so each is found by its name.
        u32 bssAt = bssSz > (u32)0 ? (u32)1 : (u32)0;
        if (bssSz > (u32)0)
            shdrE(ElfDyn.lookup(shName, String.withCString(".bss")), (u32)8, (u32)3,
                  dataAddr + dataFileSz, dataAddr + dataFileSz, bssSz, (u32)0, (u32)0, (u32)16, (u32)0);
        shdrE(ElfDyn.lookup(shName, String.withCString(".got")), (u32)1, (u32)3,
              gotOff, gotOff, ngot * (u32)8, (u32)0, (u32)0, (u32)8, (u32)8);
        shdrE(ElfDyn.lookup(shName, String.withCString(".dynamic")), (u32)6, (u32)3,
              dynOff, dynOff, nDyn * (u32)DYN_SZ, (u32)2, (u32)0, (u32)8, (u32)DYN_SZ);
        u32 strtabIdx = (u32)10 + bssAt;
        shdrE(ElfDyn.lookup(shName, String.withCString(".symtab")), (u32)2, (u32)0,
              (u32)0, symtabOff, symtab.length(), strtabIdx, (u32)1, (u32)8, (u32)SYM_SZ);
        shdrE(ElfDyn.lookup(shName, String.withCString(".strtab")), (u32)3, (u32)0,
              (u32)0, strtabOff, strtab.length(), (u32)0, (u32)0, (u32)1, (u32)0);
        if (hasIface)
            shdrE(ElfDyn.lookup(shName, String.withCString(".xtc.iface")), (u32)1, (u32)0,
                  (u32)0, ifaceOff, iface.count(), (u32)0, (u32)0, (u32)1, (u32)0);
        if (dwarf != (DwarfWriter*)0)
            for (u32 k = (u32)0; k < (u32)5; k = k + (u32)1)
                shdrE(ElfDyn.lookup(shName, (String*)names.get(dwarfIdx + k)), (u32)1, (u32)0,
                      (u32)0, ((Number*)dwarfOffs.get(k)).asU32(), dwarf.section(k).length(),
                      (u32)0, (u32)0, (u32)1, (u32)0);
        shdrE(ElfDyn.lookup(shName, (String*)names.get(shstrIdx)), (u32)3, (u32)0,
              (u32)0, shstrOff, shstr.length(), (u32)0, (u32)0, (u32)1, (u32)0);

        // Patch the header fields that could only be known at the end.
        if (isExec)
            patch32(entryField, textAddr + ((Number*)symbols.get((Hashable*)entry)).asU32());
        patch32(shoffField, shOff);
        patch16(shnumField, nsec);
        patch16(shnumField + (u32)2, shstrIdx);
        }

    // Whether a GOT reference to a symbol this image defines needs a real
    // slot: a plain GOTPCREL, or a GOTPCRELX whose instruction is not the
    // relaxable `mov` (0x8b). An absolute symbol has its own slots (absGot).
    static bool needsLocalGotSlot(X86Fixup* f, Map* symbols, Map* absSet, Data* text)
        {
        if (f.kind() != (u32)X86FIX_GOTLOAD && f.kind() != (u32)X86FIX_GOTREF)
            return false;
        if (symbols.get((Hashable*)f.symbol()) == (Object*)0 || Elf64.inSet(absSet, f.symbol()))
            return false;
        if (f.kind() == (u32)X86FIX_GOTREF)
            return true;
        return f.offset() < (u32)2 || f.offset() > text.length()
               || (u32)text.byteAt(f.offset() - (u32)2) != (u32)$8B;
        }

    // The link-time address of a symbol this image defines.
    static u32 localAddr(Map* symbols, Map* dataSet, String* n, u32 textAddr, u32 dataAddr)
        {
        return (Elf64.inSet(dataSet, n) ? dataAddr : textAddr) + ((Number*)symbols.get((Hashable*)n)).asU32();
        }

    void phdr(u32 type, u32 flags, u32 off, u32 sz, u32 align)
        {
        p32(type);
        p32(flags);
        p64(off);
        p64(off);
        p64(off); // vaddr == paddr == offset
        p64(sz);
        p64(sz);
        p64(align);
        }

    void dyn(u32 tag, u32 val)
        {
        p64(tag);
        p64(val);
        }

    // A section header, in the gABI's field order.
    void shdrE(u32 name, u32 type, u32 flags, u32 addr, u32 off, u32 size,
               u32 link, u32 info, u32 align, u32 entsize)
        {
        p32(name);
        p32(type);
        p64(flags);
        p64(addr);
        p64(off);
        p64(size);
        p32(link);
        p32(info);
        p64(align);
        p64(entsize);
        }

    // Overwrite a 32-bit field already emitted — e_entry and e_shoff cannot be
    // known until the file is laid out.
    void patch32(u32 at, u32 v)
        {
        for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
            _out.setByteAt(at + i, (u8)((v >> ((u32)8 * i)) & (u32)$FF));
        }
    void patch16(u32 at, u32 v)
        {
        _out.setByteAt(at, (u8)(v & (u32)$FF));
        _out.setByteAt(at + (u32)1, (u8)((v >> (u32)8) & (u32)$FF));
        }

    // ── ET_REL: the object `-c` writes ───────────────────────────────────
    //
    // Separate compilation, x86-64. The mirror of `objectFromData` next door,
    // which READS one: what this writes is what that has to be able to read,
    // and what a foreign linker has to accept.
    //
    // Only two sections carry content — .text and .data — because that is all
    // the assembler produces. Everything else is bookkeeping: two relocation
    // tables (one per patched section), the symbol table, and two string
    // tables.
    Data* objectFromText(SectionBytes* text, SectionBytes* data, Map* symbols, Array* dataSyms,
                         Array* globalSyms, Map* commons, Array* fixups)
        {
        if (data == (SectionBytes*)0)
            data = new SectionBytes();
        if (commons == (Map*)0)
            commons = new Map();
        // The module's load-time constructors (the back end's table between
        // __xt_ctors_start and __xt_ctors_end): in an object without main they
        // are its .init_array, which a link adds to the program's table after
        // the program's own entries, in link order. The bounds are not
        // written, so they cannot stand in for the program's. The entry
        // module keeps its table in .data, where its start-up code finds it.
        Data* ctors = new Data();
        Array* ctorFix = new Array();
        Object* cso = symbols.get((Hashable*)String.withCString("__xt_ctors_start"));
        Object* ceo = symbols.get((Hashable*)String.withCString("__xt_ctors_end"));
        if (cso != (Object*)0 && ceo != (Object*)0 && symbols.get((Hashable*)String.withCString("main")) == (Object*)0)
            {
            u32 c0 = ((Number*)cso).asU32();
            u32 c1 = ((Number*)ceo).asU32();
            for (u32 b = c0; b < c1; b = b + (u32)1)
                ctors.appendByte(data.byteAt(b));
            // The table ends the data (the back end emits it last): cut it off.
            bool atEnd = c1 == data.length();
            Map* syms2 = new Map();
            Array* ks = symbols.allKeys();
            for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
                {
                String* k = (String*)ks.get(i);
                if (!k.equals(String.withCString("__xt_ctors_start")) && !k.equals(String.withCString("__xt_ctors_end")))
                    syms2.set((Hashable*)k, symbols.get((Hashable*)k));
                }
            symbols = syms2;
            Array* fx2 = new Array();
            for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
                {
                X86Fixup* f = (X86Fixup*)fixups.get(i);
                bool inTable = f.kind() == (u32)X86FIX_ABS64 && f.offset() >= c0 && f.offset() < c1;
                if (inTable)
                    ctorFix.add((Object*)X86Fixup.make(f.offset() - c0, f.kind(), f.symbol(), f.addend()));
                if (!inTable || !atEnd)
                    fx2.add((Object*)f);
                }
            fixups = fx2;
            if (atEnd)
                data = data.subrange((u32)0, c0);
            }
        // C++ handlers (X86Asm's LSDAs): as on arm64 ELF, each LSDA in .data
        // under a local symbol (xc.lsda.<n>), a data word per typeinfo the
        // type table names (xc.ti.<name>, its entries 4-byte pc-relative to
        // it, 0x9b) and one holding __gxx_personality_v0 (xc.pers).
        Array* lsdas = X86Asm.takeLsdas((u32)$9B);
        Map* lsdaFns = new Map();
        if (lsdas != (Array*)0 && lsdas.count() > (u32)0)
            {
            data = data.copy();
            Map* syms2 = new Map();
            Array* ks = symbols.allKeys();
            for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
                syms2.set((Hashable*)ks.get(i), symbols.get((Hashable*)ks.get(i)));
            symbols = syms2;
            Array* ds2 = new Array();
            ds2.addAll(dataSyms);
            dataSyms = ds2;
            Array* fx2 = new Array();
            fx2.addAll(fixups);
            fixups = fx2;
            data.padTo((u32)8);
            String* ps = String.withCString("xc.pers");
            symbols.set((Hashable*)ps, (Object*)Number.withU32(data.length()));
            dataSyms.add((Object*)ps);
            fixups.add((Object*)X86Fixup.make(data.length(), (u32)X86FIX_ABS64, String.withCString("__gxx_personality_v0"), (i32)0));
            data.appendZeros((u32)8);
            for (u32 i = (u32)0; i < lsdas.count(); i = i + (u32)1)
                {
                Array* rec = (Array*)lsdas.get(i);
                lsdaFns.set((Hashable*)rec.get((u32)0), (Object*)Number.withU32(i));
                data.padTo((u32)8);
                u32 off = data.length();
                String* ln = String.withFormat("xc.lsda.%u", i);
                symbols.set((Hashable*)ln, (Object*)Number.withU32(off));
                dataSyms.add((Object*)ln);
                Data* b = (Data*)rec.get((u32)1);
                for (u32 k = (u32)0; k < b.length(); k = k + (u32)1) data.appendByte(b.bytes()[k]);
                Array* refs = (Array*)rec.get((u32)2);
                for (u32 k = (u32)0; k + (u32)1 < refs.count(); k = k + (u32)2)
                    {
                    String* ti = (String*)refs.get(k + (u32)1);
                    String* st = String.withFormat("xc.ti.%s", ti.cString());
                    if (symbols.get((Hashable*)st) == (Object*)0)
                        {
                        data.padTo((u32)8);
                        symbols.set((Hashable*)st, (Object*)Number.withU32(data.length()));
                        dataSyms.add((Object*)st);
                        fixups.add((Object*)X86Fixup.make(data.length(), (u32)X86FIX_ABS64, ti, (i32)0));
                        data.appendZeros((u32)8);
                        }
                    fixups.add((Object*)X86Fixup.make(off + ((Number*)refs.get(k)).asU32(), (u32)X86FIX_PC32DATA, st, (i32)0));
                    }
                }
            }

        // ELF requires every STB_LOCAL symbol to precede every global, and
        // `sh_info` of .symtab to be the index of the FIRST global — so the
        // order is locals, defined globals (text then data), undefined. Sorted
        // within each group, so two builds of one input cannot differ by a
        // map's enumeration order.
        Array* locals = new Array();
        Array* defText = new Array();
        Array* defData = new Array();
        Array* names = symbols.allKeys();
        Elf64.sortStrings(names);
        // The name lists as sets (#335): each was scanned once per symbol.
        // Built here, after the exception tables above have added theirs.
        NameSet* globalSet = NameSet.of(globalSyms);
        NameSet* dataSet = NameSet.of(dataSyms);
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* n = (String*)names.get(i);
            if (n.hasPrefix(String.withCString(".L")))
                continue; // already resolved
            if (!globalSet.has(n))
                {
                locals.add((Object*)n);
                continue;
                }
            if (dataSet.has(n))
                defData.add((Object*)n);
            else
                defText.add((Object*)n);
            }
        Array* undef = new Array();
        NameSet* undefSet = new NameSet();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fixups.get(i);
            if (f.symbol() == (String*)0)
                continue;
            if (symbols.get((Hashable*)f.symbol()) != (Object*)0)
                continue;
            if (undefSet.add(f.symbol()))
                undef.add((Object*)f.symbol());
            }
        Elf64.sortStrings(undef);

        Array* commonNames = commons.allKeys();
        Elf64.sortStrings(commonNames);
        Array* order = new Array();
        for (u32 i = (u32)0; i < locals.count(); i = i + (u32)1)
            order.add(locals.get(i));
        u32 firstGlobal = order.count() + (u32)1; // +1 for the null symbol
        for (u32 i = (u32)0; i < defText.count(); i = i + (u32)1)
            order.add(defText.get(i));
        for (u32 i = (u32)0; i < defData.count(); i = i + (u32)1)
            order.add(defData.get(i));
        for (u32 i = (u32)0; i < commonNames.count(); i = i + (u32)1)
            order.add(commonNames.get(i));
        for (u32 i = (u32)0; i < undef.count(); i = i + (u32)1)
            order.add(undef.get(i));

        Data* strtab = new Data();
        strtab.appendByte((u8)0);
        // Function sizes (st_size) for defined TEXT symbols, so the linker can
        // GC unreferenced functions (bug 196 Stage B). Functions are the non-.L
        // text symbols; sorted by offset they delimit one another, and the last
        // runs to the end of .text. clang objects already carry st_size — this
        // gives OUR objects the same, uniformly readable at link.
        Array* fsOff = new Array();
        Array* fsName = new Array();
        for (u32 i = (u32)0; i < defText.count(); i = i + (u32)1)
            {
            String* n = (String*)defText.get(i);
            Object* o = symbols.get((Hashable*)n);
            if (o == (Object*)0)
                continue;
            fsOff.add((Object*)Number.withU32(((Number*)o).asU32()));
            fsName.add((Object*)n);
            }
        for (u32 i = (u32)0; i < locals.count(); i = i + (u32)1)
            {
            String* n = (String*)locals.get(i);
            if (dataSet.has(n))
                continue;
            Object* o = symbols.get((Hashable*)n);
            if (o == (Object*)0)
                continue;
            fsOff.add((Object*)Number.withU32(((Number*)o).asU32()));
            fsName.add((Object*)n);
            }
        // By offset, stably (#335: it was an insertion sort over every
        // function of the object).
        SortStable.byU32(fsName, fsOff);
        Map* funcSize = new Map();
        for (u32 i = (u32)0; i < fsOff.count(); i = i + (u32)1)
            {
            u32 o0 = ((Number*)fsOff.get(i)).asU32();
            u32 o1 = (u32)text.length();
            for (u32 j = i + (u32)1; j < fsOff.count(); j = j + (u32)1) // next DISTINCT offset (aliases share one)
                if (((Number*)fsOff.get(j)).asU32() > o0)
                    {
                    o1 = ((Number*)fsOff.get(j)).asU32();
                    break;
                    }
            funcSize.set((Hashable*)(String*)fsName.get(i), (Object*)Number.withU32(o1 >= o0 ? o1 - o0 : (u32)0));
            }
        // The same for DATA symbols, so the linker's dead-data GC can split an
        // object's .data at every symbol (a size-0 data symbol is never a unit
        // boundary — it cannot say where it ends).
        Array* dsOff = new Array();
        Array* dsName = new Array();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* n = (String*)names.get(i);
            if (n.hasPrefix(String.withCString(".L")) || !dataSet.has(n))
                continue;
            Object* o = symbols.get((Hashable*)n);
            if (o == (Object*)0)
                continue;
            dsOff.add((Object*)Number.withU32(((Number*)o).asU32()));
            dsName.add((Object*)n);
            }
        SortStable.byU32(dsName, dsOff);
        for (u32 i = (u32)0; i < dsOff.count(); i = i + (u32)1)
            {
            u32 o0 = ((Number*)dsOff.get(i)).asU32();
            u32 o1 = (u32)data.length();
            for (u32 j = i + (u32)1; j < dsOff.count(); j = j + (u32)1)
                if (((Number*)dsOff.get(j)).asU32() > o0)
                    {
                    o1 = ((Number*)dsOff.get(j)).asU32();
                    break;
                    }
            funcSize.set((Hashable*)(String*)dsName.get(i), (Object*)Number.withU32(o1 >= o0 ? o1 - o0 : (u32)0));
            }

        Data* symtab = new Data();
        for (u32 i = (u32)0; i < (u32)SYM_SZ; i = i + (u32)1)
            symtab.appendByte((u8)0); // the null symbol
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            {
            String* n = (String*)order.get(i);
            Object* com = commons.get((Hashable*)n);
            Elf64.put32In(symtab, strtab.length());
            Elf64.putStr(strtab, n);
            if (com != (Object*)0)
                {
                // A COMMON (tentative def): SHN_COMMON (0xFFF2), st_value =
                // required alignment, st_size = byte size; GLOBAL / OBJECT. The
                // linker allocates one slot and every unit binds to it.
                Array* info = (Array*)com;
                symtab.appendByte((u8)(((u32)1 << (u32)4) | (u32)1)); // GLOBAL|OBJECT
                symtab.appendByte((u8)0);                      // st_other
                Elf64.put16In(symtab, (u32)$FFF2);                                // SHN_COMMON
                Elf64.put64In(symtab, ((Number*)info.get((u32)1)).asU32());       // st_value = align
                Elf64.put64In(symtab, ((Number*)info.get((u32)0)).asU32());       // st_size  = size
                continue;
                }
            Object* defAt = symbols.get((Hashable*)n);
            bool isUndef = defAt == (Object*)0;
            bool inData = dataSet.has(n);
            u32 bind = (isUndef || globalSet.has(n)) ? (u32)1 : (u32)0;
            u32 kind = isUndef ? (u32)0 : (inData ? (u32)1 : (u32)2); // NOTYPE/OBJECT/FUNC
            symtab.appendByte((u8)((bind << (u32)4) | kind));
            symtab.appendByte((u8)0); // st_other
            Elf64.put16In(symtab, isUndef ? (u32)0 : (inData ? (u32)2 : (u32)1));
            Elf64.put64In(symtab, isUndef ? (u32)0 : ((Number*)defAt).asU32());
            Object* fsz = isUndef ? (Object*)0 : funcSize.get((Hashable*)n);
            Elf64.put64In(symtab, fsz != (Object*)0 ? ((Number*)fsz).asU32() : (u32)0); // st_size (symbol extent, bug 196)
            }
        Map* symIndex = new Map();
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            symIndex.set((Hashable*)(String*)order.get(i), (Object*)Number.withU32(i + (u32)1));

        // Relocations, split by the section the fixup patches. An Abs64 fixup
        // is a `.quad <symbol>` inside .data; the PC-relative kinds patch an
        // instruction in .text.
        Data* textRel = new Data();
        Data* dataRel = new Data();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fixups.get(i);
            if (f.symbol() == (String*)0)
                continue;
            Object* si = symIndex.get((Hashable*)f.symbol());
            if (si == (Object*)0)
                continue; // nothing names it
            u32 idx = ((Number*)si).asU32();
            if (f.kind() == (u32)X86FIX_ABS64)
                {
                if (f.offset() + (u32)8 > data.length())
                    {
                    fail(String.withCString("abs64 fixup past the end of .data: ")
                             .appending(f.symbol()));
                    return (Data*)0;
                    }
                Elf64.put64In(dataRel, f.offset());
                Elf64.put32In(dataRel, (u32)R_X86_64_64);
                Elf64.put32In(dataRel, idx);
                Elf64.putI64In(dataRel, f.addend());
                continue;
                }
            // A pc-relative word in .data (an LSDA's type-table entry).
            if (f.kind() == (u32)X86FIX_PC32DATA)
                {
                Elf64.put64In(dataRel, f.offset());
                Elf64.put32In(dataRel, (u32)R_X86_64_PC32);
                Elf64.put32In(dataRel, idx);
                Elf64.putI64In(dataRel, f.addend());
                continue;
                }
            if (f.offset() + (u32)4 > text.length())
                {
                fail(String.withCString("pc32 fixup past the end of .text: ")
                         .appending(f.symbol()));
                return (Data*)0;
                }
            // PLT32 for a call/jmp target, PC32 for a data reference — what
            // clang emits. Both resolve identically for a DEFINED symbol, and a
            // linker that treats them differently expects the distinction. A
            // GOT load stays one: REX_GOTPCRELX (relaxable to lea), or a plain
            // GOTPCREL. Written as PC32, the link pointed the load at the
            // symbol itself, and loaded its contents as its address (a global
            // another object defines: the C path's clang-compiled globals).
            u32 rt = f.kind() == (u32)X86FIX_REL32 ? (u32)R_X86_64_PLT32
                   : f.kind() == (u32)X86FIX_GOTLOAD ? (u32)42
                   : f.kind() == (u32)X86FIX_GOTREF ? (u32)9
                   : (u32)R_X86_64_PC32;
            Elf64.put64In(textRel, f.offset());
            Elf64.put32In(textRel, rt);
            Elf64.put32In(textRel, idx);
            Elf64.putI64In(textRel, f.addend());
            }

        // C/C++ input: xcc's functions' unwind tables (the back end's saves,
        // .xc_saves) as the object's .eh_frame, each FDE's start a PC32
        // against its function; without its terminator, which the link adds
        // once after every object's table (ElfMerge.placeEh, gathered).
        Data* eh = new Data();
        Data* ehRel = new Data();
        DwarfWriter* dwEh = DwarfWriter.pending();
        if (dwEh != (DwarfWriter*)0 && dwEh.hasSaves())
            {
            DwarfWriter.setPending((DwarfWriter*)0);
            Array* ehNames = new Array();
            Array* ehOffs = new Array();
            Array* fdeOffs = new Array();
            DwarfWriter.functionsOf(symbols, dataSyms, String.withCString(""), text.length(), ehNames, ehOffs);
            if (lsdaFns.count() > (u32)0)
                dwEh.setLsdaFunctions(lsdaFns);
            eh = dwEh.buildEhFrame((u64)0, (u64)0, text.length(), ehNames, ehOffs, (u32)1, fdeOffs);
            if (lsdaFns.count() > (u32)0)
                {
                dwEh.setLsdaFunctions((Map*)0);
                // The zPLR CIE's personality word and each FDE's LSDA: PC32.
                Object* pso = symIndex.get((Hashable*)String.withCString("xc.pers"));
                if (dwEh.persField() >= (i64)0 && pso != (Object*)0)
                    {
                    Elf64.put64In(ehRel, (u32)dwEh.persField());
                    Elf64.put32In(ehRel, (u32)R_X86_64_PC32);
                    Elf64.put32In(ehRel, ((Number*)pso).asU32());
                    Elf64.putI64In(ehRel, (i64)0);
                    }
                Array* lf = dwEh.lsdaFields();
                for (u32 q = (u32)0; lf != (Array*)0 && q + (u32)1 < lf.count(); q = q + (u32)2)
                    {
                    Object* lso = symIndex.get((Hashable*)String.withFormat("xc.lsda.%u", (u32)((Number*)lf.get(q + (u32)1)).asI64()));
                    if (lso == (Object*)0) continue;
                    Elf64.put64In(ehRel, (u32)((Number*)lf.get(q)).asI64());
                    Elf64.put32In(ehRel, (u32)R_X86_64_PC32);
                    Elf64.put32In(ehRel, ((Number*)lso).asU32());
                    Elf64.putI64In(ehRel, (i64)0);
                    }
                }
            eh.setLength(eh.length() - (u32)4);
            for (u32 i = (u32)0; i < fdeOffs.count(); i = i + (u32)1)
                {
                i64 fo = ((Number*)fdeOffs.get(i)).asI64();
                Object* sio = symIndex.get((Hashable*)ehNames.get(i));
                if (fo < (i64)0 || sio == (Object*)0)
                    continue;
                u32 si = ((Number*)sio).asU32();
                DwarfWriter.patchU32(eh, (u32)fo + (u32)8, (u32)0);
                Elf64.put64In(ehRel, (u32)fo + (u32)8);
                Elf64.put32In(ehRel, (u32)R_X86_64_PC32);
                Elf64.put32In(ehRel, si);
                Elf64.putI64In(ehRel, (i64)0);
                }
            }
        bool hasEh = eh.length() > (u32)0;

        // The constructors' pointers, each an R_X86_64_64 against its function.
        Data* initRel = new Data();
        for (u32 i = (u32)0; i < ctorFix.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)ctorFix.get(i);
            Object* si = symIndex.get((Hashable*)f.symbol());
            if (si == (Object*)0)
                continue;
            Elf64.put64In(initRel, f.offset());
            Elf64.put32In(initRel, (u32)R_X86_64_64);
            Elf64.put32In(initRel, ((Number*)si).asU32());
            Elf64.putI64In(initRel, f.addend());
            }
        bool hasInit = ctors.length() > (u32)0;

        Array* secNames = new Array();
        secNames.add((Object*)String.withCString(""));
        secNames.add((Object*)String.withCString(".text"));
        secNames.add((Object*)String.withCString(".data"));
        secNames.add((Object*)String.withCString(".rela.text"));
        secNames.add((Object*)String.withCString(".rela.data"));
        secNames.add((Object*)String.withCString(".symtab"));
        secNames.add((Object*)String.withCString(".strtab"));
        u32 secShstr = secNames.count();
        secNames.add((Object*)String.withCString(".shstrtab"));
        // .eh_frame and .deplibs last, so no other section's index moves.
        u32 secEh = secNames.count();
        if (hasEh)
            {
            secNames.add((Object*)String.withCString(".eh_frame"));
            secNames.add((Object*)String.withCString(".rela.eh_frame"));
            }
        Data* dep = Elf64.depLibsBytes(_depLibs);
        bool hasDep = dep.length() > (u32)0;
        u32 secDep = secNames.count();
        if (hasDep)
            secNames.add((Object*)String.withCString(".deplibs"));
        u32 secInit = secNames.count();
        if (hasInit)
            {
            secNames.add((Object*)String.withCString(".init_array"));
            secNames.add((Object*)String.withCString(".rela.init_array"));
            }
        Data* shstr = new Data();
        shstr.appendByte((u8)0);
        Array* shName = new Array();
        for (u32 i = (u32)0; i < secNames.count(); i = i + (u32)1)
            {
            String* n = (String*)secNames.get(i);
            if (n.byteLength() == (u32)0)
                {
                shName.add((Object*)Number.withU32((u32)0));
                continue;
                }
            shName.add((Object*)Number.withU32(shstr.length()));
            Elf64.putStr(shstr, n);
            }

        u32 off = (u32)EHDR_SZ;
        u32 textOff = Elf64.roundUpTo(off, (u32)16);
        off = textOff + text.length();
        u32 dataOff = Elf64.roundUpTo(off, (u32)8);
        off = dataOff + data.length();
        u32 trelOff = Elf64.roundUpTo(off, (u32)8);
        off = trelOff + textRel.length();
        u32 drelOff = Elf64.roundUpTo(off, (u32)8);
        off = drelOff + dataRel.length();
        u32 symOff = Elf64.roundUpTo(off, (u32)8);
        off = symOff + symtab.length();
        u32 strOff = off;
        off = strOff + strtab.length();
        u32 shstOff = off;
        off = shstOff + shstr.length();
        u32 ehOff = off;
        u32 erelOff = off;
        if (hasEh)
            {
            ehOff = Elf64.roundUpTo(off, (u32)8);
            erelOff = Elf64.roundUpTo(ehOff + eh.length(), (u32)8);
            off = erelOff + ehRel.length();
            }
        u32 depOff = off;
        off = depOff + dep.length();
        u32 initOff = off;
        u32 irelOff = off;
        if (hasInit)
            {
            initOff = Elf64.roundUpTo(off, (u32)8);
            irelOff = Elf64.roundUpTo(initOff + ctors.length(), (u32)8);
            off = irelOff + initRel.length();
            }
        u32 shOff = Elf64.roundUpTo(off, (u32)8);

        _out = new Data();
        p8((u32)$7F);
        p8((u32)'E');
        p8((u32)'L');
        p8((u32)'F');
        p8((u32)2);
        p8((u32)1);
        p8((u32)1);
        for (u32 i = (u32)0; i < (u32)9; i = i + (u32)1)
            p8((u32)0);
        p16((u32)1); // ET_REL
        p16((u32)EM_X86_64);
        p32((u32)1); // EV_CURRENT
        p64((u32)0);
        p64((u32)0); // e_entry, e_phoff
        p64(shOff);
        p32((u32)0); // e_flags
        p16((u32)EHDR_SZ);
        p16((u32)0);
        p16((u32)0); // no program headers
        p16((u32)64);
        p16(secNames.count());
        p16(secShstr);

        padTo(textOff);
        text.appendRangeTo(_out, (u32)0, text.length());
        padTo(dataOff);
        data.appendRangeTo(_out, (u32)0, data.length());
        padTo(trelOff);
        Elf64.appendAll(_out, textRel);
        padTo(drelOff);
        Elf64.appendAll(_out, dataRel);
        padTo(symOff);
        Elf64.appendAll(_out, symtab);
        padTo(strOff);
        Elf64.appendAll(_out, strtab);
        padTo(shstOff);
        Elf64.appendAll(_out, shstr);
        if (hasEh)
            {
            padTo(ehOff);
            Elf64.appendAll(_out, eh);
            padTo(erelOff);
            Elf64.appendAll(_out, ehRel);
            }
        Elf64.appendAll(_out, dep);
        if (hasInit)
            {
            padTo(initOff);
            Elf64.appendAll(_out, ctors);
            padTo(irelOff);
            Elf64.appendAll(_out, initRel);
            }
        padTo(shOff);

        objShdr(shName, (u32)0, (u32)0, (u32)0, (u32)0, (u32)0, (u32)0, (u32)0, (u32)0, (u32)0);
        // SHF_ALLOC|SHF_EXECINSTR, SHF_ALLOC|SHF_WRITE
        objShdr(shName, (u32)1, (u32)1, (u32)6, textOff, text.length(), (u32)0, (u32)0, (u32)16, (u32)0);
        objShdr(shName, (u32)2, (u32)1, (u32)3, dataOff, data.length(), (u32)0, (u32)0, (u32)8, (u32)0);
        objShdr(shName, (u32)3, (u32)4, (u32)0, trelOff, textRel.length(),
                (u32)5, (u32)1, (u32)8, (u32)RELA_SZ);
        objShdr(shName, (u32)4, (u32)4, (u32)0, drelOff, dataRel.length(),
                (u32)5, (u32)2, (u32)8, (u32)RELA_SZ);
        objShdr(shName, (u32)5, (u32)2, (u32)0, symOff, symtab.length(),
                (u32)6, firstGlobal, (u32)8, (u32)SYM_SZ);
        objShdr(shName, (u32)6, (u32)3, (u32)0, strOff, strtab.length(), (u32)0, (u32)0, (u32)1, (u32)0);
        objShdr(shName, (u32)7, (u32)3, (u32)0, shstOff, shstr.length(), (u32)0, (u32)0, (u32)1, (u32)0);
        // SHT_LLVM_DEPENDENT_LIBRARIES, SHF_MERGE|SHF_STRINGS.
        // SHT_X86_64_UNWIND (as clang's), SHF_ALLOC; its RELA table.
        if (hasEh)
            {
            objShdr(shName, secEh, (u32)$70000001, (u32)2, ehOff, eh.length(), (u32)0, (u32)0, (u32)8, (u32)0);
            objShdr(shName, secEh + (u32)1, (u32)4, (u32)$40, erelOff, ehRel.length(), (u32)5, secEh, (u32)8, (u32)RELA_SZ);
            }
        if (hasDep)
            objShdr(shName, secDep, (u32)$6FFF4C04, (u32)$30, depOff, dep.length(), (u32)0, (u32)0, (u32)1, (u32)1);
        // SHT_INIT_ARRAY, SHF_ALLOC|SHF_WRITE; its RELA table (SHF_INFO_LINK).
        if (hasInit)
            {
            objShdr(shName, secInit, (u32)14, (u32)3, initOff, ctors.length(), (u32)0, (u32)0, (u32)8, (u32)8);
            objShdr(shName, secInit + (u32)1, (u32)4, (u32)$40, irelOff, initRel.length(), (u32)5, secInit, (u32)8, (u32)RELA_SZ);
            }
        _depLibs = (Array*)0;
        return _out;
        }

    // name, type, flags, addr(always 0 in an object), offset, size, link, info,
    // align, entsize.
    void objShdr(Array* shName, u32 nameIdx, u32 kind, u32 flags, u32 offset, u32 size,
                 u32 link, u32 info, u32 align, u32 entsz)
        {
        p32(((Number*)shName.get(nameIdx)).asU32());
        p32(kind);
        p64(flags);
        p64((u32)0);
        p64(offset);
        p64(size);
        p32(link);
        p32(info);
        p64(align);
        p64(entsz);
        }

    static bool hasName(Array* a, String* n)
        {
        for (u32 i = (u32)0; a != (Array*)0 && i < a.count(); i = i + (u32)1)
            if (((String*)a.get(i)).equals(n))
                return true;
        return false;
        }

    static void appendAll(Data* dst, Data* src)
        {
        dst.append(src);
        }

    static void putStr(Data* blob, String* s)
        {
        for (u32 i = (u32)0; i < s.byteLength(); i = i + (u32)1)
            blob.appendByte(s.byteAt(i));
        blob.appendByte((u8)0);
        }

    static void put16In(Data* b, u32 v)
        {
        b.appendByte((u8)(v & (u32)$FF));
        b.appendByte((u8)((v >> (u32)8) & (u32)$FF));
        }

    static void put32In(Data* b, u32 v)
        {
        Elf64.put16In(b, v);
        Elf64.put16In(b, v >> (u32)16);
        }

    static void put64In(Data* b, u32 v)
        {
        Elf64.put32In(b, v);
        Elf64.put32In(b, (u32)0);
        }

    // A SIGNED 64-bit addend: an r_addend of -4 is 0xFFFFFFFFFFFFFFFC, so the
    // high word is all ones rather than zero. Writing it as an unsigned 32 and
    // padding turned every PC-relative relocation into +4294967292.
    static void putI64In(Data* b, i32 v)
        {
        Elf64.put32In(b, (u32)v);
        Elf64.put32In(b, v < (i32)0 ? (u32)$FFFF_FFFF : (u32)0);
        }

    static void sortStrings(Array* a)
        {
        // O(n log n) quicksort by String.compare (was insertion sort). Equal
        // strings are byte-identical, so reordering them cannot change output.
        a.sort();
        }

    // A name-set for O(1) membership — a linear scan is O(n) per
    // check, so scanning it once per symbol/fixup is O(n^2) and dominated a big
    // static link (blewit: minutes of String.equals). Build the set once.
    static Map* setOf(Array* a)
        {
        Map* m = new Map();
        for (u32 i = (u32)0; a != (Array*)0 && i < a.count(); i = i + (u32)1)
            m.set((Hashable*)(String*)a.get(i), (Object*)Number.withU32((u32)1));
        return m;
        }
    static bool inSet(Map* m, String* nm)
        {
        return m.get((Hashable*)nm) != (Object*)0;
        }

    // ── The image ────────────────────────────────────────────────────────
    void emitExec(Data* text, SectionBytes* data, Map* symbols, Array* dataSyms, u32 entryOffset)
        {
        bool hasData = data.length() > (u32)0;
        Array* vt = Elf64.vtblRun(symbols);
        bool hasVtbl = vt != (Array*)0;
        u32 nphdr = phdrCountFor(hasData, hasVtbl);
        u32 textOff = textOffsetFor(nphdr);
        u32 textAddr = (u32)ELF_VBASE + textOff;
        u32 textEnd = textOff + text.length();
        u32 dataOff = dataOffsetFor(hasData, hasVtbl, text.length());
        u32 dataAddr = (u32)ELF_VBASE + dataOff + (u32)ELF_PAGE;
        u32 dataFileSz = fileSizeOf(data);

        // ELF header.
        p8((u32)$7F);
        p8((u32)'E');
        p8((u32)'L');
        p8((u32)'F');
        p8((u32)2); // ELFCLASS64
        p8((u32)1); // ELFDATA2LSB
        p8((u32)1); // EI_VERSION
        p8((u32)0); // SYSV
        p8((u32)0);
        for (u32 i = (u32)0; i < (u32)7; i = i + (u32)1)
            p8((u32)0);
        p16((u32)2);  // ET_EXEC
        p16((u32)62); // EM_X86_64
        p32((u32)1);
        p64(textAddr + entryOffset); // e_entry
        p64((u32)EHDR_SZ);           // e_phoff
        p64((u32)0);                 // e_shoff, patched below
        p32((u32)0);
        p16((u32)EHDR_SZ);
        p16((u32)PHDR_SZ);
        p16(nphdr);
        p16((u32)SHDR_SZ);
        p16((u32)0);
        p16((u32)0);

        // Program headers. The text segment maps from file offset 0 so it also
        // covers the headers.
        p32((u32)1);
        p32((u32)4 | (u32)1); // PT_LOAD, R+X
        p64((u32)0);
        p64((u32)ELF_VBASE);
        p64((u32)ELF_VBASE);
        p64(textEnd);
        p64(textEnd);
        p64((u32)ELF_PAGE);
        if (hasData)
            {
            p32((u32)1);
            p32((u32)4 | (u32)2); // PT_LOAD, R+W
            p64(dataOff);
            p64(dataAddr);
            p64(dataAddr);
            p64(dataFileSz);    // p_filesz: trailing zeros unstored
            p64w((u64)data.length() + _tailExtent); // p_memsz: the kernel zero-fills, the large tail too
            p64((u32)ELF_PAGE);
            }
        // PT_GNU_STACK, present with no PF_X so the stack is non-executable.
        p32((u32)$6474E551);
        p32((u32)4 | (u32)2);
        p64((u32)0);
        p64((u32)0);
        p64((u32)0);
        p64((u32)0);
        p64((u32)0);
        p64((u32)$10);
        // The class tables' run (#34), inside the data segment.
        if (hasData && hasVtbl)
            {
            u32 vlo = ((Number*)vt.get((u32)0)).asU32();
            u32 vhi = ((Number*)vt.get((u32)1)).asU32();
            p32((u32)$60787476);
            p32((u32)4); // PF_R
            p64(dataOff + vlo);
            p64(dataAddr + vlo);
            p64(dataAddr + vlo);
            p64(vhi - vlo);
            p64(vhi - vlo);
            p64((u32)8);
            }

        padTo(textOff);
        _out.append(text);
        if (hasData)
            {
            padTo(dataOff);
            data.appendRangeTo(_out, (u32)0, dataFileSz);
            }
        if (symbols.allKeys().count() == (u32)0)
            return;
        emitSymbolSections(text, data, symbols, dataSyms, textAddr, dataAddr,
                           textOff, dataOff);
        }

    // Split out for the arm64 frame budget: the section-name temporaries and
    // the table building together want more stack than one frame can address.
    void emitSymbolSections(Data* text, SectionBytes* data, Map* symbols, Array* dataSyms,
                            u32 textAddr, u32 dataAddr, u32 textOff, u32 dataOff)
        {
        // .symtab lists every defined symbol. Neither the kernel nor ld.so
        // reads any of it — but debugging a fault in a stripped binary means
        // disassembling by hand, which is exactly how long the sil/dil bug took
        // to find.
        Array* names = sortedNames(symbols);
        Map* dataSet = Elf64.setOf(dataSyms); // O(1) membership, was O(n^2)
        Data* strtab = new Data();
        strtab.appendByte((u8)0);
        Data* symtab = new Data();
        for (u32 i = (u32)0; i < (u32)24; i = i + (u32)1)
            symtab.appendByte((u8)0); // the null symbol
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* n = (String*)names.get(i);
            if (Elf64.isAsmLabel(n))
                continue;
            bool inData = Elf64.inSet(dataSet, n);
            u32 nameOff = strtab.length();
            strInto(strtab, n);
            u32Into(symtab, nameOff);
            symtab.appendByte((u8)(((u32)1 << (u32)4) | (inData ? (u32)1 : (u32)2)));
            symtab.appendByte((u8)0);
            symtab.appendByte((u8)(inData ? (u32)2 : (u32)1)); // .data : .text
            symtab.appendByte((u8)0);
            u32 addr = (inData ? dataAddr : textAddr) + ((Number*)symbols.get((Hashable*)n)).asU32();
            u32Into(symtab, addr);
            u32Into(symtab, (u32)0);
            u32Into(symtab, (u32)0);
            u32Into(symtab, (u32)0);
            }

        Data* shstr = new Data();
        shstr.appendByte((u8)0);
        u32 nText = shstr.length();
        strInto(shstr, String.withCString(".text"));
        u32 nData = shstr.length();
        strInto(shstr, String.withCString(".data"));
        u32 nBss = shstr.length();
        strInto(shstr, String.withCString(".bss"));
        u32 nSymtab = shstr.length();
        strInto(shstr, String.withCString(".symtab"));
        u32 nStrtab = shstr.length();
        strInto(shstr, String.withCString(".strtab"));
        u32 nShstr = shstr.length();
        strInto(shstr, String.withCString(".shstrtab"));
        // -g: the DWARF the assembler recorded, as non-allocated sections gdb
        // and lldb read from the executable.
        DwarfWriter* dwarf = Elf64.dwarfSections(textAddr, text.length(), symbols, dataSyms);
        Array* dwarfNames = new Array();
        Array* dwarfOffs = new Array();
        Array* order = DwarfWriter.order();
        if (dwarf != (DwarfWriter*)0)
            for (u32 k = (u32)0; k < (u32)5; k = k + (u32)1)
                {
                dwarfNames.add((Object*)Number.withU32(shstr.length()));
                String* sn = String.withCString(".");
                sn.append((String*)order.get(k));
                strInto(shstr, sn);
                }

        u32 symOff = roundUpTo(_out.length(), (u32)8);
        padTo(symOff);
        appendAll(symtab);
        u32 strOff = _out.length();
        appendAll(strtab);
        u32 shstrOff = _out.length();
        appendAll(shstr);
        if (dwarf != (DwarfWriter*)0)
            for (u32 k = (u32)0; k < (u32)5; k = k + (u32)1)
                {
                dwarfOffs.add((Object*)Number.withU32(_out.length()));
                _out.append(dwarf.section(k));
                }
        u32 shOff = roundUpTo(_out.length(), (u32)8);
        padTo(shOff);

        shdr((u32)0, (u32)0, (u32)0, (u32)0, (u32)0, (u32)0, (u32)0, (u32)0, (u32)0, (u32)0);
        shdr(nText, (u32)1, (u32)2 | (u32)4, textAddr, textOff, text.length(),
             (u32)0, (u32)0, (u32)64, (u32)0);
        // .data holds only the bytes in the file; the trailing zero run is
        // described by .bss (SHT_NOBITS), so .data's header never counts bytes
        // past the file. Mirrors the dynamic writer and the reference.
        u32 dataFileSz = fileSizeOf(data);
        u32 bssSzS = data.length() > dataFileSz ? data.length() - dataFileSz : (u32)0;
        shdr(nData, (u32)1, (u32)2 | (u32)1, dataAddr, dataOff, dataFileSz,
             (u32)0, (u32)0, (u32)16, (u32)0);
        if (bssSzS > (u32)0)
            shdr(nBss, (u32)8, (u32)2 | (u32)1, dataAddr + dataFileSz, dataOff + dataFileSz,
                 bssSzS, (u32)0, (u32)0, (u32)16, (u32)0);
        // sh_info is the index of the first non-local symbol; every symbol here
        // is global, so that is 1 — the entry straight after the null one. The
        // shdr call order is the section index, so .bss shifts .symtab's own
        // link (its .strtab) from 4 to 5.
        shdr(nSymtab, (u32)2, (u32)0, (u32)0, symOff, symtab.length(),
             bssSzS > (u32)0 ? (u32)5 : (u32)4, (u32)1, (u32)8, (u32)24);
        shdr(nStrtab, (u32)3, (u32)0, (u32)0, strOff, strtab.length(),
             (u32)0, (u32)0, (u32)1, (u32)0);
        shdr(nShstr, (u32)3, (u32)0, (u32)0, shstrOff, shstr.length(),
             (u32)0, (u32)0, (u32)1, (u32)0);
        // 6..: -g's debug sections.
        u32 di = (u32)0;
        if (dwarf != (DwarfWriter*)0)
            for (u32 k = (u32)0; k < (u32)5; k = k + (u32)1)
                {
                shdr(((Number*)dwarfNames.get(k)).asU32(), (u32)1, (u32)0, (u32)0,
                     ((Number*)dwarfOffs.get(k)).asU32(), dwarf.section(k).length(),
                     (u32)0, (u32)0, (u32)1, (u32)0);
                di = di + (u32)1;
                }

        // e_shoff, e_shnum and e_shstrndx were written as zero above.
        for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
            _out.setByteAt((u32)$28 + i, (u8)((shOff >> ((u32)8 * i)) & (u32)$FF));
        _out.setByteAt((u32)$3C, (u8)((u32)(bssSzS > (u32)0 ? 7 : 6) + di));
        _out.setByteAt((u32)$3D, (u8)((u32)0));
        _out.setByteAt((u32)$3E, (u8)(bssSzS > (u32)0 ? (u32)6 : (u32)5));
        _out.setByteAt((u32)$3F, (u8)((u32)0));
        }

    void shdr(u32 name, u32 type, u32 flags, u32 addr, u32 off, u32 size,
              u32 link, u32 info, u32 align, u32 entsz)
        {
        p32(name);
        p32(type);
        p64(flags);
        p64(addr);
        p64(off);
        p64(size);
        p32(link);
        p32(info);
        p64(align);
        p64(entsz);
        }

    void appendAll(Data* a)
        {
        _out.append(a);
        }

    static void strInto(Data* a, String* s)
        {
        for (u32 i = (u32)0; i < s.byteLength(); i = i + (u32)1)
            a.appendByte(s.byteAt(i));
        a.appendByte((u8)0);
        }

    static void u32Into(Data* a, u32 v)
        {
        for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
            a.appendByte((u8)((v >> ((u32)8 * i)) & (u32)$FF));
        }

    // -g: the debug sections of an executable, from the DWARF the assembler
    // recorded (0 without -g), consumed here. Function names are the text
    // symbols that are not local labels.
    static DwarfWriter* dwarfSections(u32 textAddr, u32 textLen, Map* symbols, Array* dataSyms)
        {
        DwarfWriter* dwarf = DwarfWriter.pending();
        if (dwarf == (DwarfWriter*)0)
            return dwarf;
        DwarfWriter.setPending((DwarfWriter*)0);
        // Frame records alone (the unwind tables' saves) are not -g.
        if (!dwarf.hasRows())
            return (DwarfWriter*)0;
        Array* names = new Array();
        Array* offs = new Array();
        DwarfWriter.functionsOf(symbols, dataSyms, String.withCString(""), textLen, names, offs);
        dwarf.build((u64)textAddr, textLen, names, offs, (u32)1, (u32)6);
        return dwarf;
        }

    // An assembler-local label: `.L…`, and a split build's `__L<n>$…`. A
    // linked image's symbol table leaves them out (#1708): nothing reads a
    // label once the image is linked, and they were most of the table, four
    // to an inline retain or release. Not a bare `L…`, which in the ELF
    // spelling is also a class's (`Log$Codable$itab`).
    static bool isAsmLabel(String* nm)
        {
        if (nm.hasPrefix(String.withCString(".L")))
            return true;
        if (!nm.hasPrefix(String.withCString("__L")))
            return false;
        u32 i = (u32)3;
        while (i < nm.byteLength() && nm.byteAt(i) >= (u8)'0' && nm.byteAt(i) <= (u8)'9')
            i = i + (u32)1;
        return i > (u32)3 && i < nm.byteLength() && nm.byteAt(i) == (u8)'$';
        }

    static Array* sortedNames(Map* symbols)
        {
        // O(n log n) quicksort by String.compare (was an O(n^2) insertion
        // sort; the blewit symtab has thousands of names). Map keys are
        // unique, so the comparator never returns 0 for distinct elements
        // and the sorted order -- hence the emitted bytes -- is unchanged.
        Array* keys = symbols.allKeys();
        keys.sort();
        return keys;
        }
    }
