// Pe.xc — write a Windows x86-64 PE/COFF executable.
// =================================================================
//
// self-hosting M22, a port of `XTPEWriter`. The instruction encoder is shared
// with the Linux target — `xtc -A win64` uses the same back end and the same
// directive set — so what is new here is only the container.
//
// How PE differs from ELF, in the ways that matter:
//
//   * Everything is an RVA, an offset from ImageBase, and file offsets are a
//     SEPARATE alignment (512 against the section alignment's 4096). ELF lets
//     p_offset and p_vaddr be congruent and largely interchange; PE does not,
//     so each section carries both independently.
//   * There is no GOT. Imports go through an Import Directory Table naming each
//     DLL, with a parallel ILT/IAT pair of thunks the loader overwrites, so a
//     `call foo` has to become `call <stub>` where the stub is a jump through
//     the IAT slot.
//   * Windows has no stable syscall ABI, so unlike Linux a freestanding binary
//     CANNOT avoid imports: kernel32.dll is the floor.
//
// ImageBase is 0x1_4000_0000, the one address here that does not fit 32 bits.
// Every relative calculation cancels it, so the port works in RVA space and
// splits the base into its two halves only where a 64-bit VA is actually
// written.

#import "Foundation.xc"
#import <SortStable>
#import <X86Asm>
#import "X86AsmDefs.xc"
#import <CoffObject>
#import "CoffObjectDefs.xc"
#import "Files.xc"

#import "PeDefs.xc"
#import <DwarfWriter>
#import <SectionBytes>

class Pe
    {
    Data* _out;
    Array* _directives; // String@: the libraries the next object asks its link for (.drectve)
    Array* _seh;        // win64 unwind entries for the next object (X86Asm.sehFunctions)
    bool _failed;
    String* _why;

    void init(void)
        {
        _out = new Data();
        _failed = false;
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
    void p64(u32 lo, u32 hi)
        {
        p32(lo);
        p32(hi);
        }
    void padTo(u32 off)
        {
        if (_out.length() < off)
            _out.increaseLengthBy(off - _out.length());
        }

    static u32 alignUp(u32 v, u32 a)
        {
        return (v + a - (u32)1) & ~(a - (u32)1);
        }

    // Trailing zeros need no file bytes: a section whose VirtualSize exceeds its
    // SizeOfRawData is zero-filled by the loader.
    static u32 rawSizeOf(SectionBytes* d)
        {
        return d.fileLength();
        }

    static bool inArray(Array* a, String* nm)
        {
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if (((String*)a.get(i)).equals(nm))
                return true;
        return false;
        }

    // ── Import collection ────────────────────────────────────────────────
    //
    // Only what is actually referenced gets a descriptor: an unused DLL in the
    // import table is a load-time dependency the program does not need.
    Array* _dllOrder; // String@
    Array* _usedSyms; // Array@ of String@, parallel to _dllOrder
    Map* _iatIndex;   // symbol -> its STUB number (order of discovery)
    Map* _iatSlot;    // symbol -> its IAT slot (per-DLL, terminators counted)
    Array* _stubSym;  // stub i -> its symbol
    u32 _nImports;

    // ── COFF relocatable: the write direction (`xcc -c`, bug 139/141) ────
    // The text and data verbatim, every fixup a relocation with its addend
    // stored IN the section bytes (COFF keeps it there; a REL32 carries an
    // implied +4), every symbol it names an entry — defined text, defined
    // data, then undefined, each group sorted so two builds of one input
    // cannot differ by enumeration order. A defined name that was never
    // `.globl` stays STATIC. Mirrors XTPEWriter's objectFromText.
    static void sortStrings(Array* a)
        {
        // Stable and n log n (#335): ties keep their order.
        SortStable.byString(a);
        }
    // The next object's unwind entries (`.seh_proc` … `.seh_endproc`, C/C++
    // input): written as its .xdata and .pdata. None, and the object is as
    // before.
    void setSeh(Array* funcs)
        {
        _seh = funcs;
        }

    static void slot(Data* x, u32 off, u32 op, u32 info)
        {
        x.appendByte((u8)(off > (u32)255 ? (u32)255 : off));
        x.appendByte((u8)(op | (info << (u32)4)));
        }

    static void slot16(Data* x, u32 v)
        {
        x.appendByte((u8)(v & (u32)$FF));
        x.appendByte((u8)((v >> (u32)8) & (u32)$FF));
        }

    // One function's UNWIND_INFO (version 1): its codes, latest prologue
    // step first, each in the shortest form that holds its value. handler:
    // an exception and termination handler follows (UNW_FLAG_EHANDLER |
    // UNW_FLAG_UHANDLER), its RVA and data written by the caller.
    static void unwindInfo(Data* x, Array* f, bool handler)
        {
        Array* codes = (Array*)f.get((u32)4);
        Data* sl = new Data();
        u32 nslots = (u32)0;
        for (u32 i = codes.count(); i >= (u32)4; i = i - (u32)4)
            {
            u32 off = ((Number*)codes.get(i - (u32)4)).asU32();
            u32 op = ((Number*)codes.get(i - (u32)3)).asU32();
            u32 reg = ((Number*)codes.get(i - (u32)2)).asU32();
            u32 v = ((Number*)codes.get(i - (u32)1)).asU32();
            if (op == (u32)0)
                { Pe.slot(sl, off, (u32)0, reg); nslots = nslots + (u32)1; }
            else if (op == (u32)1)
                {
                if (v >= (u32)8 && v <= (u32)128)
                    { Pe.slot(sl, off, (u32)2, (v - (u32)8) / (u32)8); nslots = nslots + (u32)1; }
                else if (v / (u32)8 <= (u32)$FFFF)
                    { Pe.slot(sl, off, (u32)1, (u32)0); Pe.slot16(sl, v / (u32)8); nslots = nslots + (u32)2; }
                else
                    { Pe.slot(sl, off, (u32)1, (u32)1); Pe.slot16(sl, v & (u32)$FFFF); Pe.slot16(sl, v >> (u32)16); nslots = nslots + (u32)3; }
                }
            else
                {
                // op 4 SAVE_NONVOL (scaled by 8) / 5 its FAR form, op 8
                // SAVE_XMM128 (scaled by 16) / 9 its FAR form.
                u32 scale = op == (u32)4 ? (u32)8 : (u32)16;
                if (v % scale == (u32)0 && v / scale <= (u32)$FFFF)
                    { Pe.slot(sl, off, op, reg); Pe.slot16(sl, v / scale); nslots = nslots + (u32)2; }
                else
                    { Pe.slot(sl, off, op + (u32)1, reg); Pe.slot16(sl, v & (u32)$FFFF); Pe.slot16(sl, v >> (u32)16); nslots = nslots + (u32)3; }
                }
            }
        u32 prolog = ((Number*)f.get((u32)2)).asU32();
        x.appendByte((u8)(handler ? (u32)$19 : (u32)1));
        x.appendByte((u8)(prolog > (u32)255 ? (u32)255 : prolog));
        x.appendByte((u8)nslots);
        x.appendByte((u8)0);
        for (u32 b = (u32)0; b < sl.length(); b = b + (u32)1)
            x.appendByte(sl.bytes()[b]);
        if (nslots % (u32)2 != (u32)0)
            Pe.slot16(x, (u32)0);
        }

    // The libraries the next object asks its link for (`/DEFAULTLIB:c++`), as
    // a .drectve section: a C/C++ object's. None, and the object is as before.
    void setDirectives(Array* libs)
        {
        _directives = libs;
        }

    Data* objectFromText(SectionBytes* text, SectionBytes* data, Map* symbols, Array* dataSyms,
                         Array* globalSyms, Array* fixups)
        {
        // The module's load-time constructors (the back end's table between
        // __xt_ctors_start and __xt_ctors_end): in an object without main they
        // are its .CRT$XCU section, which a link adds to the program's table
        // after the program's own entries, in link order. The bounds are not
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
        // The name lists as sets (#335): each was scanned once per symbol.
        NameSet* dataSet = NameSet.of(dataSyms);
        NameSet* globalSet = NameSet.of(globalSyms);
        SectionBytes* mtext = text.copy();
        SectionBytes* mdata = data.copy();
        Array* defText = new Array();
        Array* defData = new Array();
        Array* names = symbols.allKeys();
        Pe.sortStrings(names);
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* n = (String*)names.get(i);
            if (n.hasPrefix(String.withCString(".L")))
                continue;
            if (dataSet.has(n))
                defData.add((Object*)n);
            else
                defText.add((Object*)n);
            }
        Array* undef = new Array();
        Map* undefSeen = new Map();
        // C++ handlers (X86Asm's LSDAs): each its function's handler data in
        // .xdata, after the RVA of __gxx_personality_seh0, as clang writes
        // them for mingw; the type entries 8-byte absolute (0x00).
        Array* lsdas = X86Asm.takeLsdas((u32)0);
        Map* lsdaOf = new Map();
        for (u32 i = (u32)0; lsdas != (Array*)0 && i < lsdas.count(); i = i + (u32)1)
            {
            Array* rec = (Array*)lsdas.get(i);
            lsdaOf.set((Hashable*)rec.get((u32)0), (Object*)rec);
            Array* want = new Array();
            want.add((Object*)String.withCString("__gxx_personality_seh0"));
            Array* refs = (Array*)rec.get((u32)2);
            for (u32 k = (u32)1; k < refs.count(); k = k + (u32)2)
                want.add(refs.get(k));
            for (u32 k = (u32)0; k < want.count(); k = k + (u32)1)
                {
                String* w = (String*)want.get(k);
                if (symbols.get((Hashable*)w) != (Object*)0 || undefSeen.get((Hashable*)w) != (Object*)0)
                    continue;
                undefSeen.set((Hashable*)w, (Object*)Number.withU32((u32)1));
                undef.add((Object*)w);
                }
            }
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fixups.get(i);
            if (f.symbol() == (String*)0 || symbols.get((Hashable*)f.symbol()) != (Object*)0)
                continue;
            if (undefSeen.get((Hashable*)f.symbol()) != (Object*)0)
                continue;
            undefSeen.set((Hashable*)f.symbol(), (Object*)Number.withU32((u32)1));
            undef.add((Object*)f.symbol());
            }
        Pe.sortStrings(undef);
        Array* order = new Array();
        for (u32 i = (u32)0; i < defText.count(); i = i + (u32)1)
            order.add(defText.get(i));
        for (u32 i = (u32)0; i < defData.count(); i = i + (u32)1)
            order.add(defData.get(i));
        for (u32 i = (u32)0; i < undef.count(); i = i + (u32)1)
            order.add(undef.get(i));
        Map* symIndex = new Map();
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            symIndex.set((Hashable*)order.get(i), (Object*)Number.withU32(i + (u32)1)); // +1: 0 = absent
        Data* textRel = new Data();
        Data* dataRel = new Data();
        u32 nTextRel = (u32)0;
        u32 nDataRel = (u32)0;
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fixups.get(i);
            Object* si = f.symbol() == (String*)0 ? (Object*)0 : symIndex.get((Hashable*)f.symbol());
            if (si == (Object*)0)
                continue;
            u32 sidx = ((Number*)si).asU32() - (u32)1;
            if (f.kind() == (u32)X86FIX_ABS64)
                {
                if (f.offset() + (u32)8 > mdata.length())
                    {
                    failWith(String.withCString("abs64 fixup past end of data"), f.symbol());
                    return (Data*)0;
                    }
                u32 v = (u32)f.addend();
                u32 hi = f.addend() < (i32)0 ? (u32)$FFFFFFFF : (u32)0;
                for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
                    mdata.setByteAt(f.offset() + b, (u8)((v >> (b * (u32)8)) & (u32)$FF));
                for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
                    mdata.setByteAt(f.offset() + (u32)4 + b, (u8)((hi >> (b * (u32)8)) & (u32)$FF));
                Pe.rel(dataRel, f.offset(), sidx, (u32)COFF_REL_ADDR64);
                nDataRel = nDataRel + (u32)1;
                continue;
                }
            if (f.offset() + (u32)4 > mtext.length())
                {
                failWith(String.withCString("rel32 fixup past end of text"), f.symbol());
                return (Data*)0;
                }
            u32 inl = (u32)(f.addend() + (i32)4);
            for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
                mtext.setByteAt(f.offset() + b, (u8)((inl >> (b * (u32)8)) & (u32)$FF));
            Pe.rel(textRel, f.offset(), sidx, (u32)COFF_REL_REL32);
            nTextRel = nTextRel + (u32)1;
            }
        // String table: names of 8 bytes or fewer are inlined, longer ones live here.
        Data* strtab = new Data();
        for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
            strtab.appendByte((u8)0);
        Array* strx = new Array();
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            {
            String* n = (String*)order.get(i);
            if (n.byteLength() <= (u32)8)
                {
                strx.add((Object*)Number.withU32((u32)0));
                continue;
                }
            strx.add((Object*)Number.withU32(strtab.length()));
            for (u32 b = (u32)0; b < n.byteLength(); b = b + (u32)1)
                strtab.appendByte(n.byteAt(b));
            strtab.appendByte((u8)0);
            }
        u32 stsz = strtab.length();
        for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
            strtab.setByteAt(b, (u8)((stsz >> (b * (u32)8)) & (u32)$FF));
        // .drectve: the linker's directives, a third section when there are
        // any (the symbols name sections 1 and 2 as before).
        Data* drectve = new Data();
        for (u32 i = (u32)0; _directives != (Array*)0 && i < _directives.count(); i = i + (u32)1)
            {
            String* dv = String.withFormat(" /DEFAULTLIB:%s", ((String*)_directives.get(i)).cString());
            for (u32 b = (u32)0; b < dv.byteLength(); b = b + (u32)1)
                drectve.appendByte(dv.byteAt(b));
            }
        _directives = (Array*)0;
        // .xdata and .pdata: each function's UNWIND_INFO, and its
        // RUNTIME_FUNCTION (start, end, info), three ADDR32NB relocations
        // against the function and the .xdata section's symbol.
        Data* xdata = new Data();
        Data* pdata = new Data();
        Data* pRel = new Data();
        u32 nPRel = (u32)0;
        Data* xRel = new Data();
        u32 nXRel = (u32)0;
        u32 xdataSym = order.count();
        for (u32 i = (u32)0; _seh != (Array*)0 && i < _seh.count(); i = i + (u32)1)
            {
            Array* f = (Array*)_seh.get(i);
            Object* fs = symIndex.get((Hashable*)f.get((u32)0));
            if (fs == (Object*)0)
                continue;
            u32 fsi = ((Number*)fs).asU32() - (u32)1;
            u32 start = ((Number*)f.get((u32)1)).asU32();
            u32 end = ((Number*)f.get((u32)3)).asU32();
            Object* fv = symbols.get((Hashable*)f.get((u32)0));
            if (fv == (Object*)0 || ((Number*)fv).asU32() != start || end <= start)
                continue;
            while (xdata.length() % (u32)4 != (u32)0)
                xdata.appendByte((u8)0);
            u32 xoff = xdata.length();
            Array* lrec = (Array*)lsdaOf.get((Hashable*)f.get((u32)0));
            Pe.unwindInfo(xdata, f, lrec != (Array*)0);
            if (lrec != (Array*)0)
                {
                // The handler's RVA, then its data: the LSDA.
                Pe.rel(xRel, xdata.length(), ((Number*)symIndex.get((Hashable*)String.withCString("__gxx_personality_seh0"))).asU32() - (u32)1, (u32)3);
                nXRel = nXRel + (u32)1;
                for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1) xdata.appendByte((u8)0);
                u32 lat = xdata.length();
                Data* lb = (Data*)lrec.get((u32)1);
                for (u32 b = (u32)0; b < lb.length(); b = b + (u32)1) xdata.appendByte(lb.bytes()[b]);
                Array* refs = (Array*)lrec.get((u32)2);
                for (u32 k = (u32)0; k + (u32)1 < refs.count(); k = k + (u32)2)
                    {
                    Object* ti = symIndex.get((Hashable*)refs.get(k + (u32)1));
                    if (ti == (Object*)0) continue;
                    Pe.rel(xRel, lat + ((Number*)refs.get(k)).asU32(), ((Number*)ti).asU32() - (u32)1, (u32)COFF_REL_ADDR64);
                    nXRel = nXRel + (u32)1;
                    }
                }
            u32 at = pdata.length();
            u32 words[3];
            words[0] = (u32)0;
            words[1] = end - start;
            words[2] = xoff;
            for (u32 w = (u32)0; w < (u32)3; w = w + (u32)1)
                for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
                    pdata.appendByte((u8)((words[w] >> (b * (u32)8)) & (u32)$FF));
            Pe.rel(pRel, at, fsi, (u32)3);
            Pe.rel(pRel, at + (u32)4, fsi, (u32)3);
            Pe.rel(pRel, at + (u32)8, xdataSym, (u32)3);
            nPRel = nPRel + (u32)3;
            }
        _seh = (Array*)0;
        bool hasSeh = pdata.length() > (u32)0;
        // The constructors' pointers, each an ADDR64 against its function with
        // the addend in place.
        Data* initRel = new Data();
        u32 nInitRel = (u32)0;
        for (u32 i = (u32)0; i < ctorFix.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)ctorFix.get(i);
            Object* si = symIndex.get((Hashable*)f.symbol());
            if (si == (Object*)0)
                continue;
            u32 v = (u32)f.addend();
            u32 hi = f.addend() < (i32)0 ? (u32)$FFFFFFFF : (u32)0;
            for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
                {
                ctors.setByteAt(f.offset() + b, (u8)((v >> (b * (u32)8)) & (u32)$FF));
                ctors.setByteAt(f.offset() + (u32)4 + b, (u8)((hi >> (b * (u32)8)) & (u32)$FF));
                }
            Pe.rel(initRel, f.offset(), ((Number*)si).asU32() - (u32)1, (u32)COFF_REL_ADDR64);
            nInitRel = nInitRel + (u32)1;
            }
        bool hasInit = ctors.length() > (u32)0;
        u32 nsect = drectve.length() > (u32)0 ? (u32)3 : (u32)2;
        u32 secXdata = nsect + (u32)1;
        if (hasSeh)
            nsect = nsect + (u32)2;
        if (hasInit)
            nsect = nsect + (u32)1;
        // More than 65535 relocations in one section (a large program's
        // .text): the count field holds $FFFF, the section is flagged
        // IMAGE_SCN_LNK_NRELOC_OVFL, and a first relocation record carries the
        // real count, itself included (#1209). The count was truncated to 16
        // bits, and the link left the rest of the references unpatched.
        textRel = Pe.relOverflow(textRel, nTextRel);
        dataRel = Pe.relOverflow(dataRel, nDataRel);
        pRel = Pe.relOverflow(pRel, nPRel);
        xRel = Pe.relOverflow(xRel, nXRel);
        initRel = Pe.relOverflow(initRel, nInitRel);
        u32 off = (u32)20 + nsect * (u32)PE_SECT_HDR_SIZE;
        u32 textOff = off;
        off = off + mtext.length();
        u32 dataOff = off;
        off = off + mdata.length();
        u32 drOff = off;
        off = off + drectve.length();
        u32 xOff = off;
        off = off + xdata.length();
        u32 pOff = off;
        off = off + pdata.length();
        u32 trelOff = off;
        off = off + textRel.length();
        u32 drelOff = off;
        off = off + dataRel.length();
        u32 prelOff = off;
        off = off + pRel.length();
        u32 xrelOff = off;
        off = off + xRel.length();
        u32 initOff = off;
        off = off + ctors.length();
        u32 irelOff = off;
        off = off + initRel.length();
        u32 symOff = off;
        _out = new Data();
        p16((u32)COFF_MACHINE_AMD64);
        p16(nsect);
        p32((u32)0); // TimeDateStamp: zero keeps it reproducible
        p32(symOff);
        p32(order.count() + (hasSeh ? (u32)1 : (u32)0));
        p16((u32)0);
        p16((u32)0);
        Pe.sectHdr(self, String.withCString(".text"), mtext.length(), textOff, trelOff, nTextRel,
                   (u32)COFF_SCN_CODE | (u32)$20000000 | (u32)$40000000 | (u32)$00500000);
        Pe.sectHdr(self, String.withCString(".data"), mdata.length(), dataOff, drelOff, nDataRel,
                   (u32)COFF_SCN_INIT_DATA | (u32)$40000000 | (u32)$80000000 | (u32)$00400000);
        // IMAGE_SCN_LNK_INFO | IMAGE_SCN_LNK_REMOVE | IMAGE_SCN_ALIGN_1BYTES
        if (drectve.length() > (u32)0)
            Pe.sectHdr(self, String.withCString(".drectve"), drectve.length(), drOff, (u32)0, (u32)0,
                       (u32)$00100A00);
        // IMAGE_SCN_CNT_INITIALIZED_DATA | MEM_READ | ALIGN_4BYTES
        if (hasSeh)
            {
            Pe.sectHdr(self, String.withCString(".xdata"), xdata.length(), xOff, nXRel > (u32)0 ? xrelOff : (u32)0, nXRel,
                       (u32)$40300040);
            Pe.sectHdr(self, String.withCString(".pdata"), pdata.length(), pOff, prelOff, nPRel,
                       (u32)$40300040);
            }
        // IMAGE_SCN_CNT_INITIALIZED_DATA | MEM_READ | ALIGN_8BYTES
        if (hasInit)
            Pe.sectHdr(self, String.withCString(".CRT$XCU"), ctors.length(), initOff, irelOff, nInitRel,
                       (u32)$40400040);
        appendSection(mtext);
        appendSection(mdata);
        appendAll(drectve);
        appendAll(xdata);
        appendAll(pdata);
        appendAll(textRel);
        appendAll(dataRel);
        appendAll(pRel);
        appendAll(xRel);
        appendAll(ctors);
        appendAll(initRel);
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            {
            String* n = (String*)order.get(i);
            Object* val = symbols.get((Hashable*)n);
            bool isUndef = val == (Object*)0;
            bool inData = dataSet.has(n);
            u32 sx = ((Number*)strx.get(i)).asU32();
            if (sx == (u32)0)
                {
                for (u32 b = (u32)0; b < (u32)8; b = b + (u32)1)
                    p8(b < n.byteLength() ? (u32)n.byteAt(b) : (u32)0);
                }
            else
                {
                p32((u32)0);
                p32(sx);
                }
            p32(isUndef ? (u32)0 : ((Number*)val).asU32());
            p16(isUndef ? (u32)0 : (inData ? (u32)2 : (u32)1));
            p16((u32)0);
            p8((isUndef || globalSet.has(n)) ? (u32)2 : (u32)3);
            p8((u32)0);
            }
        // .xdata's section symbol (static), named by .pdata's relocations.
        if (hasSeh)
            {
            String* xn = String.withCString(".xdata");
            for (u32 b = (u32)0; b < (u32)8; b = b + (u32)1)
                p8(b < xn.byteLength() ? (u32)xn.byteAt(b) : (u32)0);
            p32((u32)0);
            p16(secXdata);
            p16((u32)0);
            p8((u32)3);
            p8((u32)0);
            }
        appendAll(strtab);
        return _out;
        }
    static void rel(Data* into, u32 off, u32 si, u32 type)
        {
        for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
            into.appendByte((u8)((off >> (b * (u32)8)) & (u32)$FF));
        for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
            into.appendByte((u8)((si >> (b * (u32)8)) & (u32)$FF));
        into.appendByte((u8)(type & (u32)$FF));
        into.appendByte((u8)((type >> (u32)8) & (u32)$FF));
        }
    // A section's relocations with the overflow record in front when there
    // are more than a 16-bit count holds (see sectHdr).
    static Data* relOverflow(Data* rel, u32 n)
        {
        if (n <= (u32)$FFFF)
            return rel;
        Data* out = new Data();
        Pe.rel(out, n + (u32)1, (u32)0, (u32)0);
        for (u32 i = (u32)0; i < rel.length(); i = i + (u32)1)
            out.appendByte(rel.byteAt(i));
        return out;
        }
    static void sectHdr(Pe* w, String* nm, u32 sz, u32 raw, u32 rl, u32 nrel, u32 chars)
        {
        if (nrel > (u32)$FFFF)
            {
            chars = chars | (u32)$01000000; // IMAGE_SCN_LNK_NRELOC_OVFL
            nrel = (u32)$FFFF;
            }
        for (u32 b = (u32)0; b < (u32)8; b = b + (u32)1)
            w.p8(b < nm.byteLength() ? (u32)nm.byteAt(b) : (u32)0);
        w.p32((u32)0);
        w.p32((u32)0);
        w.p32(sz);
        w.p32(sz != (u32)0 ? raw : (u32)0);
        w.p32(nrel != (u32)0 ? rl : (u32)0);
        w.p32((u32)0);
        w.p16(nrel);
        w.p16((u32)0);
        w.p32(chars);
        }

    void executable(SectionBytes* textIn, SectionBytes* dataIn, Map* symbols, Array* dataSyms,
                    Array* fixups, String* entrySymbol,
                    Array* importDlls, Array* importSyms)
        {
        _isDll = false;
        _baseLo = (u32)PE_BASE_LO;
        link(textIn, dataIn, symbols, dataSyms, fixups, entrySymbol, importDlls, importSyms);
        }

    // The same inputs as a DLL named `dllName` (bug 255): IMAGE_FILE_DLL, a
    // relocatable ImageBase with a `.reloc` section for every absolute data
    // word, an export directory naming every defined name in `globals` (the
    // `.globl` names), and the interface, when there is one, in an `xtciface`
    // section. `entrySymbol` is the DllMain the loader calls. Mirrors
    // XTPEWriter's dllFromText.
    void dll(SectionBytes* textIn, SectionBytes* dataIn, Map* symbols, Array* dataSyms,
             Array* fixups, String* entrySymbol,
             Array* importDlls, Array* importSyms,
             String* dllName, Array* globals, Data* iface)
        {
        _isDll = true;
        _baseLo = (u32)PE_DLL_BASE_LO;
        _dllName = dllName;
        _iface = iface;
        // Every defined `.globl` name, in byte order (the loader binary-searches
        // the name pointer table). The constructor-table bounds stay private,
        // as they do in an ELF library.
        _exports = new Array();
        Map* seen = new Map();
        for (u32 i = (u32)0; globals != (Array*)0 && i < globals.count(); i = i + (u32)1)
            {
            String* n = (String*)globals.get(i);
            if (symbols.get((Hashable*)n) == (Object*)0)
                continue;
            if (n.equals(String.withCString("__xt_ctors_start")) || n.equals(String.withCString("__xt_ctors_end")))
                continue;
            if (seen.get((Hashable*)n) != (Object*)0)
                continue;
            seen.set((Hashable*)n, (Object*)n);
            _exports.add((Object*)n);
            }
        Pe.sortStrings(_exports);
        link(textIn, dataIn, symbols, dataSyms, fixups, entrySymbol, importDlls, importSyms);
        }

    bool _isDll;
    u32 _baseLo; // ImageBase's low half; the high half is PE_BASE_HI either way
    String* _dllName;
    Data* _iface;
    Array* _exports;

    void link(SectionBytes* textIn, SectionBytes* dataIn, Map* symbols, Array* dataSyms,
              Array* fixups, String* entrySymbol,
              Array* importDlls, Array* importSyms)
        {
        Object* entry = symbols.get((Hashable*)entrySymbol);
        if (entry == (Object*)0 || inArray(dataSyms, entrySymbol))
            {
            failWith(String.withCString("entry symbol is not defined in the text section"),
                     entrySymbol);
            return;
            }
        _dllOrder = new Array();
        _usedSyms = new Array();
        _iatIndex = new Map();
        _iatSlot = new Map();
        _stubSym = new Array();
        _nImports = (u32)0;
        _exportAs = new Map();
        // Which DLL lists a name, and the entry that names it, indexed once:
        // the first DLL (in order) with a matching entry, and its first such
        // entry, as a walk of every list per fixup found them (#335).
        Map* importOwner = new Map();
        Map* importEntry = new Map();
        Pe.indexImports(importSyms, importOwner, importEntry);
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fixups.get(i);
            // `__imp_X` is not a symbol in its own right — it is the ADDRESS
            // OF X's IAT slot, which is how a real toolchain's objects reach
            // an import they call indirectly (`call [rip + __imp_X]`) or
            // store. It needs X imported, resolves to the slot rather than a
            // stub, and is legitimately a DATA reference (bug 141: mingw's
            // snprintf reaches ucrtbase this way).
            String* viaImp = Pe.impTarget(f.symbol());
            String* want = viaImp != (String*)0 ? viaImp : f.symbol();
            if (symbols.get((Hashable*)f.symbol()) != (Object*)0)
                continue;
            if (_iatIndex.get((Hashable*)want) != (Object*)0)
                continue;
            Object* ownerNum = importOwner.get((Hashable*)want);
            i32 owner = ownerNum != (Object*)0 ? (i32)((Number*)ownerNum).asU32() : (i32)-1;
            if (owner < (i32)0)
                {
                failWith(String.withCString("undefined symbol — it is neither defined here nor listed as a DLL import"),
                         f.symbol());
                return;
                }
            // A call reaches an import through its stub, a `lea` through its
            // IAT slot, and a data word through a pseudo-relocation. Nothing
            // else can reach one.
            if (f.kind() != (u32)X86FIX_REL32 && f.kind() != (u32)X86FIX_PC32
                && f.kind() != (u32)X86FIX_ABS64 && viaImp == (String*)0)
                {
                failWith(String.withCString("undefined DATA symbol; only function imports are supported (a data import would need the referencing instruction rewritten to an indirection)"),
                         f.symbol());
                return;
                }
            String* dll = (String*)importDlls.get((u32)owner);
            String* ent = (String*)importEntry.get((Hashable*)want);
            if (ent != (String*)0 && ent.byteLength() > want.byteLength())
                _exportAs.set((Hashable*)want, (Object*)ent.substringFromByte(want.byteLength() + (u32)1));
            // One descriptor per DLL, matched case-INSENSITIVELY: Windows loads
            // a library once however it is spelled, and two descriptors for
            // `kernel32.dll` and `KERNEL32.dll` (which an imports map and a
            // hand-written extern between them produce) double the IAT for
            // nothing. The first spelling seen is the one written.
            i32 slot = indexOfStringNoCase(_dllOrder, dll);
            if (slot < (i32)0)
                {
                _dllOrder.add((Object*)dll);
                _usedSyms.add((Object*)new Array());
                slot = (i32)(_dllOrder.count() - (u32)1);
                }
            ((Array*)_usedSyms.get((u32)slot)).add((Object*)want);
            _iatIndex.set((Hashable*)want, (Object*)Number.withU32(_nImports));
            _stubSym.add((Object*)want);
            _nImports = _nImports + (u32)1;
            }
            // A symbol's IAT SLOT is not its stub number. The IAT is written per
            // DLL with a null terminator after each, so slot n of the whole array
            // is not import n — every symbol of the second DLL sits one slot
            // further on than its discovery order suggests. Indexing by the stub
            // number was invisible while programs imported a single DLL, and made
            // the FIRST import of the second DLL resolve to the first DLL's
            // terminator: a `call` straight through a null IAT entry, to address 0.
            {
            u32 slotNo = (u32)0;
            for (u32 d = (u32)0; d < _dllOrder.count(); d = d + (u32)1)
                {
                Array* syms = (Array*)_usedSyms.get(d);
                for (u32 k = (u32)0; k < syms.count(); k = k + (u32)1)
                    {
                    _iatSlot.set((Hashable*)(String*)syms.get(k),
                                 (Object*)Number.withU32(slotNo));
                    slotNo = slotNo + (u32)1;
                    }
                slotNo = slotNo + (u32)1; // this DLL's terminator
                }
            }
        buildImage(textIn.copy(), dataIn.copy(), symbols, dataSyms, fixups,
                   ((Number*)entry).asU32());
        }

    static i32 indexOfStringNoCase(Array* a, String* want)
        {
        String* w = want.lowercased();
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if (((String*)a.get(i)).lowercased().equals(w))
                return (i32)i;
        return (i32)-1;
        }

    // `importDlls[i]` names a DLL and `importSyms[i]` is the Array of symbols
    // taken from it, so the two run in parallel rather than needing a map of
    // arrays.
    static String* impTarget(String* n)
        {
        return n != (String*)0 && n.hasPrefix(String.withCString("__imp_")) ? n.substringFromByte((u32)6) : (String*)0;
        }
    // The import lists indexed by the names they import. An entry names
    // `name` itself, or `name=export` when the symbol binds to a DLL export of
    // another name (an import library's alias, close -> _close), so it is
    // filed under the whole entry and under each prefix that ends at an `=`.
    // The first DLL to list a name, and its first entry for it, win.
    static void indexImports(Array* syms, Map* owner, Map* entry)
        {
        for (u32 i = (u32)0; i < syms.count(); i = i + (u32)1)
            {
            Array* list = (Array*)syms.get(i);
            for (u32 k = (u32)0; k < list.count(); k = k + (u32)1)
                {
                String* e = (String*)list.get(k);
                for (u32 c = (u32)0; c <= e.byteLength(); c = c + (u32)1)
                    {
                    if (c < e.byteLength() && e.byteAt(c) != (u8)'=')
                        continue;
                    String* key = c == e.byteLength() ? e : e.substringBytes((u32)0, c);
                    if (owner.get((Hashable*)key) == (Object*)0)
                        {
                        owner.set((Hashable*)key, (Object*)Number.withU32(i));
                        entry.set((Hashable*)key, (Object*)e);
                        }
                    }
                }
            }
        }

    // The name an import is looked up by in its DLL.
    String* exportName(String* sym)
        {
        String* e = _exportAs != (Map*)0 ? (String*)_exportAs.get((Hashable*)sym) : (String*)0;
        return e != (String*)0 ? e : sym;
        }

    // Offsets in ascending order (the base-relocation blocks are per page).
    static void sortU32(Array* a)
        {
        // Stable and n log n (#335): ties keep their order.
        SortStable.byU32(a, a);
        }

    // ── Layout ───────────────────────────────────────────────────────────
    //
    // Nothing below depends on an address, so the whole layout is fixed before
    // a byte is written.
    u32 _thunkOff;
    u32 _textLen;
    u32 _nDesc;
    u32 _descSz;
    u32 _iltSz;
    u32 _iatSz;
    u32 _nSect;
    u32 _hdrSz;
    u32 _textRVA;
    u32 _textRaw;
    u32 _rdataRVA;
    u32 _rdataRaw;
    u32 _descRVA;
    u32 _iltRVA;
    u32 _iatRVA;
    u32 _namesRVA;
    u32 _rdataLen;
    u32 _dataRVA;
    u32 _dataRaw;
    u32 _thunkRVA;
    u32 _dataFileSz;
    Map* _nameRVA; // imported symbol -> the RVA of its hint/name entry
    Map* _exportAs; // imported symbol -> the DLL export it binds to, when the names differ
    Map* _dllNameRVA;
    // The pseudo-relocation stub, the export directory, and the DLL-only
    // sections after .data.
    Array* _pseudo; // X86Fixup@: the data words naming an import
    u32 _stubOff;
    u32 _stubSz;
    u32 _entryRVA;
    u32 _expRVA;
    u32 _expEnd;
    u32 _eatRVA;
    u32 _nptRVA;
    u32 _ordRVA;
    u32 _expNamesRVA;
    u32 _expDllNameRVA;
    Array* _relocOffs; // Number@: data offsets of words needing a base relocation
    Data* _reloc;     // the .reloc bytes
    // The class tables' run (#34): an `.xtvt` section of two RVAs, the run's
    // start and end inside .data, which a checked build's vtable check reads.
    Array* _vtRun;    // (lo, hi) data offsets, or null
    u32 _vtRVA;
    u32 _vtRaw;
    bool _hasIface;
    u32 _ifaceRVA;
    u32 _ifaceRaw;
    u32 _relocRVA;
    u32 _pdataRVA;    // the exception directory: the merged .pdata (C++), sorted
    u32 _pdataSz;
    u32 _tlsDirRVA;   // the TLS directory (PeLink.placeTls), 0 when none
    u32 _relocRaw;
    u32 _afterRVA;
    // -g: the five debug sections, named through the COFF string table, and
    // the COFF symbol table every image now carries.
    DwarfWriter* _dwarf;
    Array* _dwarfRVA;     // Number@
    Array* _dwarfRaw;     // Number@
    Array* _dwarfNameOff; // Number@
    Data* _coffStr;      // the string table's strings (its size word excluded)
    Data* _coffSyms;     // the 18-byte symbol records
    u32 _nCoffSyms;
    u32 _symTabRaw;

    // A long name's place in the COFF string table: its offset, counting the
    // table's own 4-byte size word.
    u32 coffName(String* n)
        {
        u32 at = (u32)4 + _coffStr.length();
        for (u32 i = (u32)0; i < n.byteLength(); i = i + (u32)1)
            _coffStr.appendByte(n.byteAt(i));
        _coffStr.appendByte((u8)0);
        return at;
        }

    // The symbol table: every function and data symbol, so a debugger and a
    // crash report name what they show. With -g, also the debug sections, laid
    // out after everything the loader maps; their long names live in the
    // string table that follows the symbols. `afterRaw` is where the file's
    // mapped sections end.
    // The class tables' run (#34): the back end puts every vtable and itable
    // of a module between `__xt_vtbl_lo` and `__xt_vtbl_hi`; a merged object's
    // labels carry its tag (`__xt_vtbl_lo$o<n>`). The run is the span of them
    // all, as data offsets (lo, hi), or null when the image has none.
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

    void layoutDebugAndSymbols(Map* symbols, Array* dataSyms, SectionBytes* data, u32 afterRaw0)
        {
        u32 afterRaw = afterRaw0;
        _coffStr = new Data();
        _dwarfRVA = new Array();
        _dwarfRaw = new Array();
        _dwarfNameOff = new Array();
        if (_dwarf != (DwarfWriter*)0)
            {
            Array* fnNames = new Array();
            Array* fnOffs = new Array();
            DwarfWriter.functionsOf(symbols, dataSyms, String.withCString(""), (u32)$FFFF_FFFF,
                                    fnNames, fnOffs);
            u64 imageBase = ((u64)PE_BASE_HI << (u64)32) + (u64)_baseLo;
            _dwarf.build(imageBase + (u64)_textRVA, _textLen, fnNames, fnOffs, (u32)1, (u32)6);
            Array* order = DwarfWriter.order();
            for (u32 k = (u32)0; k < (u32)5; k = k + (u32)1)
                {
                u32 len = _dwarf.section(k).length();
                u32 rva = alignUp(_afterRVA, (u32)PE_SECT_ALIGN);
                _dwarfRVA.add((Object*)Number.withU32(rva));
                _dwarfRaw.add((Object*)Number.withU32(afterRaw));
                String* sn = String.withCString(".");
                sn.append((String*)order.get(k));
                _dwarfNameOff.add((Object*)Number.withU32(coffName(sn)));
                _afterRVA = rva + len;
                afterRaw = afterRaw + alignUp(len, (u32)PE_FILE_ALIGN);
                }
            }
        Map* dataSet = new Map();
        for (u32 i = (u32)0; i < dataSyms.count(); i = i + (u32)1)
            dataSet.set((Hashable*)dataSyms.get(i), (Object*)Number.withU32((u32)1));
        _coffSyms = new Data();
        _nCoffSyms = (u32)0;
        Array* names = symbols.allKeys();
        names.sort();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* nm = (String*)names.get(i);
            bool inData = dataSet.get((Hashable*)nm) != (Object*)0;
            if (nm.hasPrefix(String.withCString(".")) || (inData && data.length() == (u32)0))
                continue;
            if (nm.byteLength() <= (u32)8)
                {
                for (u32 k = (u32)0; k < (u32)8; k = k + (u32)1)
                    _coffSyms.appendByte((u8)(k < nm.byteLength() ? (u32)nm.byteAt(k) : (u32)0));
                }
            else
                {
                Pe.put32(_coffSyms, (u32)0);
                Pe.put32(_coffSyms, coffName(nm));
                }
            Pe.put32(_coffSyms, ((Number*)symbols.get((Hashable*)nm)).asU32());
            u32 secNo = inData ? (u32)3 : (u32)1;   // .data is the third section when present
            _coffSyms.appendByte((u8)(secNo));
            _coffSyms.appendByte((u8)0);
            _coffSyms.appendByte((u8)(inData ? (u32)0 : (u32)$20)); // DT_FUNCTION
            _coffSyms.appendByte((u8)0);
            _coffSyms.appendByte((u8)2); // IMAGE_SYM_CLASS_EXTERNAL
            _coffSyms.appendByte((u8)0);
            _nCoffSyms = _nCoffSyms + (u32)1;
            }
        _symTabRaw = afterRaw;
        }

    void buildImage(SectionBytes* text, SectionBytes* data, Map* symbols, Array* dataSyms,
                    Array* fixups, u32 entryOffset)
        {
        // Data words naming an import: each is filled at startup from the
        // import's IAT slot by the stub in front of the entry point.
        _pseudo = new Array();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fixups.get(i);
            if (f.kind() == (u32)X86FIX_ABS64 && symbols.get((Hashable*)f.symbol()) == (Object*)0
                && Pe.impTarget(f.symbol()) == (String*)0)
                _pseudo.add((Object*)f);
            }
        _thunkOff = text.length(); // the stubs append to .text
        // The pseudo-relocation stub: in a DLL `cmp edx, 1; jne entry` first
        // (the loader calls the entry again for every thread and at unload),
        // then per word `mov rax, [rip + slot]; add [rip + word], rax`, then
        // `jmp entry`.
        _stubOff = _thunkOff + _nImports * (u32)PE_THUNK_SZ;
        _stubSz = (u32)0;
        if (_pseudo.count() > (u32)0)
            _stubSz = (_isDll ? (u32)9 : (u32)0) + _pseudo.count() * (u32)14 + (u32)5;
        _textLen = text.length() + _nImports * (u32)PE_THUNK_SZ + _stubSz;

        // .rdata holds the import machinery: descriptors, then per-DLL ILT and
        // IAT (two identical arrays — the loader overwrites the IAT), then the
        // hint/name entries, then the DLL name strings.
        _nDesc = _dllOrder.count() + (u32)1; // + the null terminator
        _descSz = _nDesc * (u32)20;
        u32 thunkArraySz = (u32)0;
        for (u32 i = (u32)0; i < _dllOrder.count(); i = i + (u32)1)
            thunkArraySz = thunkArraySz + (((Array*)_usedSyms.get(i)).count() + (u32)1) * (u32)8;
        _iltSz = thunkArraySz;
        _iatSz = thunkArraySz;

        // Base relocations: every absolute data word whose target is in this
        // image. A word a pseudo-relocation fills is not one — the IAT value it
        // takes is already the final address.
        _relocOffs = new Array();
        if (_isDll)
            {
            for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
                {
                X86Fixup* f = (X86Fixup*)fixups.get(i);
                if (f.kind() == (u32)X86FIX_ABS64
                    && (symbols.get((Hashable*)f.symbol()) != (Object*)0 || Pe.impTarget(f.symbol()) != (String*)0))
                    _relocOffs.add((Object*)Number.withU32(f.offset()));
                }
            Pe.sortU32(_relocOffs);
            }
        _hasIface = _isDll && _iface != (Data*)0 && _iface.length() > (u32)0;

        // -g: the DWARF the assembler recorded becomes five more sections,
        // named through the COFF string table (".debug_abbrev" does not fit in
        // eight bytes).
        _dwarf = _isDll ? (DwarfWriter*)0 : DwarfWriter.pending();
        // Frame records alone (the unwind tables' saves) are not -g.
        if (_dwarf != (DwarfWriter*)0)
            DwarfWriter.setPending((DwarfWriter*)0);
        if (_dwarf != (DwarfWriter*)0 && !_dwarf.hasRows())
            _dwarf = (DwarfWriter*)0;
        _vtRun = data.length() > (u32)0 ? Pe.vtblRun(symbols) : (Array*)0;
        _nSect = (data.length() > (u32)0 ? (u32)3 : (u32)2) + (_vtRun != (Array*)0 ? (u32)1 : (u32)0)
                 + (_hasIface ? (u32)1 : (u32)0)
                 + (_relocOffs.count() > (u32)0 ? (u32)1 : (u32)0)
                 + (_dwarf != (DwarfWriter*)0 ? (u32)5 : (u32)0);
        _hdrSz = alignUp((u32)$40 + (u32)$40 + (u32)4 + (u32)20 + (u32)PE_OPT_HDR_SIZE + _nSect * (u32)PE_SECT_HDR_SIZE, (u32)PE_FILE_ALIGN);
        _textRVA = (u32)PE_SECT_ALIGN;
        _textRaw = _hdrSz;
        _rdataRVA = alignUp(_textRVA + _textLen, (u32)PE_SECT_ALIGN);
        _rdataRaw = alignUp(_textRaw + _textLen, (u32)PE_FILE_ALIGN);
        _descRVA = _rdataRVA;
        _iltRVA = _descRVA + _descSz;
        _iatRVA = _iltRVA + _iltSz;
        _namesRVA = _iatRVA + _iatSz;

        // Hint/name entries: a u16 hint then the NUL-terminated name, 2-byte
        // aligned.
        _nameRVA = new Map();
        u32 cur = _namesRVA;
        for (u32 i = (u32)0; i < _dllOrder.count(); i = i + (u32)1)
            {
            Array* syms = (Array*)_usedSyms.get(i);
            for (u32 k = (u32)0; k < syms.count(); k = k + (u32)1)
                {
                String* sym = (String*)syms.get(k);
                _nameRVA.set((Hashable*)sym, (Object*)Number.withU32(cur));
                cur = alignUp(cur + (u32)2 + exportName(sym).byteLength() + (u32)1, (u32)2);
                }
            }
        _dllNameRVA = new Map();
        for (u32 i = (u32)0; i < _dllOrder.count(); i = i + (u32)1)
            {
            String* dll = (String*)_dllOrder.get(i);
            _dllNameRVA.set((Hashable*)dll, (Object*)Number.withU32(cur));
            cur = cur + dll.byteLength() + (u32)1;
            }
        // The export directory follows, 4-aligned: the directory table, the
        // address table, the name pointer table, the ordinal table, the names,
        // and the DLL's own name. Address i and name i are the same symbol, so
        // ordinal i is simply i.
        if (_isDll)
            {
            u32 ne = _exports.count();
            _expRVA = alignUp(cur, (u32)4);
            _eatRVA = _expRVA + (u32)40;
            _nptRVA = _eatRVA + ne * (u32)4;
            _ordRVA = _nptRVA + ne * (u32)4;
            _expNamesRVA = _ordRVA + ne * (u32)2;
            u32 e = _expNamesRVA;
            for (u32 i = (u32)0; i < ne; i = i + (u32)1)
                e = e + ((String*)_exports.get(i)).byteLength() + (u32)1;
            _expDllNameRVA = e;
            _expEnd = e + _dllName.byteLength() + (u32)1;
            cur = _expEnd;
            }
        _rdataLen = cur - _rdataRVA;
        _dataRVA = alignUp(_rdataRVA + _rdataLen, (u32)PE_SECT_ALIGN);
        _dataRaw = alignUp(_rdataRaw + _rdataLen, (u32)PE_FILE_ALIGN);
        _thunkRVA = _textRVA + _thunkOff;

        // Import stubs: jmp qword ptr [rip + IAT slot].
        for (u32 i = (u32)0; i < _nImports; i = i + (u32)1)
            {
            u32 here = _thunkRVA + i * (u32)PE_THUNK_SZ;
            u32 slotNo = ((Number*)_iatSlot.get((Hashable*)(String*)_stubSym.get(i))).asU32();
            i32 rel = (i32)(_iatRVA + slotNo * (u32)8) - (i32)(here + (u32)PE_THUNK_SZ);
            text.appendByte((u8)((u32)$FF));
            text.appendByte((u8)((u32)$25));
            for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                text.appendByte((u8)(((u32)rel >> ((u32)8 * k)) & (u32)$FF));
            }

        // The pseudo-relocation stub.
        _entryRVA = _textRVA + entryOffset;
        if (_pseudo.count() > (u32)0)
            {
            if (_isDll)
                {
                Pe.b3(text, (u32)$83, (u32)$FA, (u32)$01); // cmp edx, 1 (DLL_PROCESS_ATTACH)
                text.appendByte((u8)((u32)$0F));
                text.appendByte((u8)((u32)$85)); // jne entry
                ripRel(text, _entryRVA);
                }
            for (u32 i = (u32)0; i < _pseudo.count(); i = i + (u32)1)
                {
                X86Fixup* f = (X86Fixup*)_pseudo.get(i);
                Pe.b3(text, (u32)$48, (u32)$8B, (u32)$05); // mov rax, [rip + slot]
                ripRel(text, _iatRVA + ((Number*)_iatSlot.get((Hashable*)f.symbol())).asU32() * (u32)8);
                Pe.b3(text, (u32)$48, (u32)$01, (u32)$05); // add [rip + word], rax
                ripRel(text, _dataRVA + f.offset());
                }
            text.appendByte((u8)((u32)$E9)); // jmp entry
            ripRel(text, _entryRVA);
            }

        if (!resolveFixups(text, data, symbols, dataSyms, fixups))
            return;
        // The exception directory: the link's one .pdata table (PeLink),
        // sorted by function start as RtlLookupFunctionEntry's search needs.
        _pdataRVA = (u32)0;
        _pdataSz = (u32)0;
        Object* td = symbols.get((Hashable*)String.withCString("__xc_tls_dir"));
        _tlsDirRVA = td != (Object*)0 ? _dataRVA + ((Number*)td).asU32() : (u32)0;
        Object* ps = symbols.get((Hashable*)String.withCString("__xc_pdata_start"));
        Object* pe = symbols.get((Hashable*)String.withCString("__xc_pdata_end"));
        if (ps != (Object*)0 && pe != (Object*)0)
            {
            u32 s0 = ((Number*)ps).asU32();
            u32 s1 = ((Number*)pe).asU32();
            Pe.sortPdata(data, s0, (s1 - s0) / (u32)12);
            _pdataRVA = _dataRVA + s0;
            _pdataSz = ((s1 - s0) / (u32)12) * (u32)12;
            }

        // Measure the file size AFTER patching: a vtable slot holding a
        // symbolic .quad was zero until the abs64 fixup wrote its address.
        // Measuring first would count it as a trailing zero, drop it from the
        // file, and the slot would read back null — a virtual call to zero.
        _dataFileSz = rawSizeOf(data);

        // The DLL-only sections after .data: the interface, then the
        // relocations.
        _afterRVA = data.length() > (u32)0 ? _dataRVA + data.length() : _rdataRVA + _rdataLen;
        u32 afterRaw = data.length() > (u32)0 ? _dataRaw + alignUp(_dataFileSz, (u32)PE_FILE_ALIGN)
                                             : _rdataRaw + alignUp(_rdataLen, (u32)PE_FILE_ALIGN);
        if (_vtRun != (Array*)0)
            {
            _vtRVA = alignUp(_afterRVA, (u32)PE_SECT_ALIGN);
            _vtRaw = afterRaw;
            _afterRVA = _vtRVA + (u32)8;
            afterRaw = _vtRaw + alignUp((u32)8, (u32)PE_FILE_ALIGN);
            }
        if (_hasIface)
            {
            _ifaceRVA = alignUp(_afterRVA, (u32)PE_SECT_ALIGN);
            _ifaceRaw = afterRaw;
            _afterRVA = _ifaceRVA + _iface.length();
            afterRaw = _ifaceRaw + alignUp(_iface.length(), (u32)PE_FILE_ALIGN);
            }
        // One block per 4 KB page: {page RVA, block size}, then a u16 per word
        // — type 10 (DIR64) in the top four bits, the offset in the page below
        // — padded to a multiple of four with an absolute (type 0) entry.
        _reloc = new Data();
        u32 i = (u32)0;
        while (i < _relocOffs.count())
            {
            u32 page = (_dataRVA + ((Number*)_relocOffs.get(i)).asU32()) & ~(u32)$FFF;
            u32 j = i;
            while (j < _relocOffs.count()
                   && ((_dataRVA + ((Number*)_relocOffs.get(j)).asU32()) & ~(u32)$FFF) == page)
                j = j + (u32)1;
            u32 n = j - i;
            Pe.put32(_reloc, page);
            Pe.put32(_reloc, (u32)8 + (n + (n & (u32)1)) * (u32)2);
            for (u32 k = i; k < j; k = k + (u32)1)
                {
                u32 e = (u32)$A000 | ((_dataRVA + ((Number*)_relocOffs.get(k)).asU32()) & (u32)$FFF);
                _reloc.appendByte((u8)(e & (u32)$FF));
                _reloc.appendByte((u8)((e >> (u32)8) & (u32)$FF));
                }
            if ((n & (u32)1) != (u32)0)
                {
                _reloc.appendByte((u8)0);
                _reloc.appendByte((u8)0);
                }
            i = j;
            }
        if (_reloc.length() > (u32)0)
            {
            _relocRVA = alignUp(_afterRVA, (u32)PE_SECT_ALIGN);
            _relocRaw = afterRaw;
            _afterRVA = _relocRVA + _reloc.length();
            afterRaw = _relocRaw + alignUp(_reloc.length(), (u32)PE_FILE_ALIGN);
            }
        layoutDebugAndSymbols(symbols, dataSyms, data, afterRaw);

        emitFile(text, data, symbols, dataSyms);
        }

    static void b3(SectionBytes* a, u32 x, u32 y, u32 z)
        {
        a.appendByte((u8)x);
        a.appendByte((u8)y);
        a.appendByte((u8)z);
        }
    static void put32(Data* a, u32 v)
        {
        for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
            a.appendByte((u8)((v >> ((u32)8 * k)) & (u32)$FF));
        }
    // The rel32 of an instruction whose displacement is its last four bytes,
    // appended at the end of `text`.
    void ripRel(SectionBytes* text, u32 targetRVA)
        {
        i32 r = (i32)targetRVA - (i32)(_textRVA + text.length() + (u32)4);
        text.appendLE((u32)r, (u32)4);
        }

    // Sort n 12-byte RUNTIME_FUNCTION entries at `at` by their first word,
    // stably (equal keys keep their order), as the insertion sort this
    // replaces did, in n log n (#335).
    static void sortPdata(SectionBytes* d, u32 at, u32 n)
        {
        if (n < (u32)2)
            return;
        Array* idx = new Array();
        Array* keys = new Array();
        Data* was = new Data();
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            {
            idx.add((Object*)Number.withU32(i));
            keys.add((Object*)Number.withU32(Pe.rd32s(d, at + i * (u32)12)));
            }
        for (u32 b = (u32)0; b < n * (u32)12; b = b + (u32)1)
            was.appendByte(d.byteAt(at + b));
        SortStable.byU32(idx, keys);
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            {
            u32 from = ((Number*)idx.get(i)).asU32() * (u32)12;
            for (u32 b = (u32)0; b < (u32)12; b = b + (u32)1)
                d.setByteAt(at + i * (u32)12 + b, was.byteAt(from + b));
            }
        }
    static u32 rd32s(SectionBytes* d, u32 o)
        {
        return (u32)d.byteAt(o) | ((u32)d.byteAt(o + (u32)1) << (u32)8) | ((u32)d.byteAt(o + (u32)2) << (u32)16) | ((u32)d.byteAt(o + (u32)3) << (u32)24);
        }
    static void wr32s(SectionBytes* d, u32 o, u32 v)
        {
        for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
            d.setByteAt(o + k, (u8)((v >> ((u32)8 * k)) & (u32)$FF));
        }

    bool resolveFixups(SectionBytes* text, SectionBytes* data, Map* symbols, Array* dataSyms, Array* fixups)
        {
        NameSet* dataSet = NameSet.of(dataSyms);   // #335: was a scan per fixup
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fixups.get(i);
            Object* off = symbols.get((Hashable*)f.symbol());
            String* viaImp = Pe.impTarget(f.symbol());
            u32 target;
            if (off != (Object*)0)
                target = (dataSet.has(f.symbol()) ? _dataRVA : _textRVA) + ((Number*)off).asU32();
            else if (viaImp != (String*)0)
                target = _iatRVA + ((Number*)_iatSlot.get((Hashable*)viaImp)).asU32() * (u32)8;
            else if (f.kind() == (u32)X86FIX_ABS64)
                {
                // A pseudo-relocation: the word holds the addend until the stub
                // adds the import's address to it.
                if (f.offset() + (u32)8 > data.length())
                    {
                    failWith(String.withCString("abs64 fixup past the end of data"), f.symbol());
                    return false;
                    }
                u32 lo = (u32)f.addend();
                u32 hi = f.addend() < (i32)0 ? (u32)$FFFF_FFFF : (u32)0;
                for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                    data.setByteAt(f.offset() + k, (u8)((lo >> ((u32)8 * k)) & (u32)$FF));
                for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                    data.setByteAt(f.offset() + (u32)4 + k, (u8)((hi >> ((u32)8 * k)) & (u32)$FF));
                continue;
                }
            else if (f.kind() == (u32)X86FIX_PC32)
                {
                // `lea reg, [rip + import]` becomes `mov reg, [rip + slot]`:
                // REX.W, 8D -> 8B, and a ModRM of [rip + disp32]. Anything else
                // would need a longer instruction.
                u32 o = f.offset();
                bool isLea = o >= (u32)3 && o + (u32)4 <= text.length()
                             && ((u32)text.byteAt(o - (u32)3) & (u32)$F8) == (u32)$48
                             && (u32)text.byteAt(o - (u32)2) == (u32)$8D
                             && ((u32)text.byteAt(o - (u32)1) & (u32)$C7) == (u32)$05
                             && f.addend() == (i32)-4;
                if (!isLea)
                    {
                    failWith(String.withCString("an imported symbol reached by an instruction other than `lea` (only a `lea` can be rewritten to load the address from the import table)"),
                             f.symbol());
                    return false;
                    }
                text.setByteAt(o - (u32)2, (u8)((u32)$8B));
                target = _iatRVA + ((Number*)_iatSlot.get((Hashable*)f.symbol())).asU32() * (u32)8;
                }
            else
                target = _thunkRVA + ((Number*)_iatIndex.get((Hashable*)f.symbol())).asU32() * (u32)PE_THUNK_SZ;

            if (f.kind() == (u32)X86FIX_ABS64)
                {
                if (f.offset() + (u32)8 > data.length())
                    {
                    failWith(String.withCString("abs64 fixup past the end of data"), f.symbol());
                    return false;
                    }
                // A full virtual address. An executable keeps DYNAMIC_BASE off
                // so ImageBase holds; a DLL carries a base relocation for it.
                u32 lo = _baseLo + target + (u32)f.addend();
                u32 hi = (u32)PE_BASE_HI;
                if (lo < target)
                    hi = hi + (u32)1; // carry out of the low half
                for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                    data.setByteAt(f.offset() + k, (u8)((lo >> ((u32)8 * k)) & (u32)$FF));
                for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                    data.setByteAt(f.offset() + (u32)4 + k, (u8)((hi >> ((u32)8 * k)) & (u32)$FF));
                continue;
                }
            // An image-relative address in data (.pdata, .xdata): the
            // target's RVA. Needs no base relocation either.
            if (f.kind() == (u32)X86FIX_RVA32)
                {
                if (off == (Object*)0 || f.offset() + (u32)4 > data.length())
                    {
                    failWith(String.withCString("an image-relative address of a symbol not in the image"), f.symbol());
                    return false;
                    }
                u32 rva = target + (u32)f.addend();
                for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                    data.setByteAt(f.offset() + k, (u8)((rva >> ((u32)8 * k)) & (u32)$FF));
                continue;
                }
            // A slot in data holding the distance from itself to the target
            // (a C switch's jump table). Relative, so a DLL needs no base
            // relocation for it.
            if (f.kind() == (u32)X86FIX_PC32DATA)
                {
                if (f.offset() + (u32)4 > data.length())
                    {
                    failWith(String.withCString("pc32 fixup past the end of data"), f.symbol());
                    return false;
                    }
                i32 drel = (i32)target - (i32)(_dataRVA + f.offset()) + f.addend();
                for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                    data.setByteAt(f.offset() + k, (u8)(((u32)drel >> ((u32)8 * k)) & (u32)$FF));
                continue;
                }
            if (f.offset() + (u32)4 > text.length())
                {
                failWith(String.withCString("pc32 fixup past the end of text"), f.symbol());
                return false;
                }
            // A thread-local's offset in the TLS template.
            if (f.kind() == (u32)X86FIX_SECREL32)
                {
                Object* ts = symbols.get((Hashable*)String.withCString("__xc_tls_start"));
                if (off == (Object*)0 || ts == (Object*)0)
                    {
                    failWith(String.withCString("a thread-local offset (SECREL) with no TLS template in the image:"), f.symbol());
                    return false;
                    }
                u32 sr = target - (_dataRVA + ((Number*)ts).asU32()) + (u32)f.addend();
                for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                    text.setByteAt(f.offset() + k, (u8)((sr >> ((u32)8 * k)) & (u32)$FF));
                continue;
                }
            // Both sides carry ImageBase, so it cancels and this is RVA
            // arithmetic.
            i32 rel = (i32)target - (i32)(_textRVA + f.offset()) + f.addend();
            for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                text.setByteAt(f.offset() + k, (u8)(((u32)rel >> ((u32)8 * k)) & (u32)$FF));
            }
        return true;
        }

    void emitFile(SectionBytes* text, SectionBytes* data, Map* symbols, Array* dataSyms)
        {
        // DOS header. Windows does not care about the stub, but it must be
        // there and e_lfanew must point PAST it — pointing at 0x40 puts the
        // stub where the PE header is claimed to be, and the loader spins on
        // the garbage it finds.
        p8((u32)'M');
        p8((u32)'Z');
        for (u32 i = (u32)2; i < (u32)$3C; i = i + (u32)1)
            p8((u32)0);
        p32((u32)$80);
        emitDosStub();
        padTo((u32)$80);

        p32((u32)$00004550); // "PE\0\0"
        p16((u32)$8664);     // AMD64
        p16(_nSect);
        p32((u32)0); // TimeDateStamp — 0 keeps the output reproducible
        p32(_nCoffSyms > (u32)0 ? _symTabRaw : (u32)0); // PointerToSymbolTable
        p32(_nCoffSyms);                                // NumberOfSymbols
        p16((u32)PE_OPT_HDR_SIZE);
        p16((u32)$0002 | (u32)$0020 | (_isDll ? (u32)$2000 : (u32)0)); // EXECUTABLE | LARGE_ADDRESS [| DLL]

        u32 ifaceLen = _hasIface ? _iface.length() : (u32)0;
        // Optional header (PE32+).
        p16((u32)$20B);
        p8((u32)14);
        p8((u32)0);                                 // linker version
        p32(alignUp(_textLen, (u32)PE_FILE_ALIGN)); // SizeOfCode
        p32(alignUp(_rdataLen + _dataFileSz + (_vtRun != (Array*)0 ? (u32)8 : (u32)0) + ifaceLen + _reloc.length(), (u32)PE_FILE_ALIGN));
        p32((u32)0);                           // SizeOfUninitializedData
        p32(_pseudo.count() > (u32)0 ? _textRVA + _stubOff : _entryRVA); // AddressOfEntryPoint
        p32(_textRVA);                         // BaseOfCode
        p64(_baseLo, (u32)PE_BASE_HI);         // ImageBase
        p32((u32)PE_SECT_ALIGN);
        p32((u32)PE_FILE_ALIGN);
        p16((u32)6);
        p16((u32)0); // OS version 6.0
        p16((u32)0);
        p16((u32)0); // image version
        p16((u32)6);
        p16((u32)0); // subsystem version 6.0
        p32((u32)0); // Win32VersionValue
        p32(alignUp(_afterRVA, (u32)PE_SECT_ALIGN)); // SizeOfImage
        p32(_hdrSz);
        p32((u32)0); // CheckSum — only drivers and boot-time DLLs need one
        p16((u32)3); // console subsystem
        // An executable leaves DYNAMIC_BASE off, so ImageBase holds. A DLL is
        // relocatable: DYNAMIC_BASE | HIGH_ENTROPY_VA | NX_COMPAT.
        p16(_isDll ? (u32)$0160 : (u32)0);
        p64((u32)$100000, (u32)0);
        p64((u32)$1000, (u32)0); // stack reserve / commit
        p64((u32)$100000, (u32)0);
        p64((u32)$1000, (u32)0); // heap  reserve / commit
        p32((u32)0);             // LoaderFlags
        p32((u32)16);            // NumberOfRvaAndSizes
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            {
            if (i == (u32)0 && _isDll)
                {
                p32(_expRVA);
                p32(_expEnd - _expRVA);
                }
            else if (i == (u32)1 && _nImports != (u32)0)
                {
                p32(_descRVA);
                p32(_descSz);
                }
            else if (i == (u32)9 && _tlsDirRVA != (u32)0)
                {
                p32(_tlsDirRVA);
                p32((u32)40);
                }
            else if (i == (u32)3 && _pdataSz > (u32)0)
                {
                p32(_pdataRVA);
                p32(_pdataSz);
                }
            else if (i == (u32)5 && _reloc.length() > (u32)0)
                {
                p32(_relocRVA);
                p32(_reloc.length());
                }
            else if (i == (u32)12 && _nImports != (u32)0)
                {
                p32(_iatRVA);
                p32(_iatSz);
                }
            else
                {
                p32((u32)0);
                p32((u32)0);
                }
            }

        sect(String.withCString(".text"), _textLen, _textRVA, _textLen, _textRaw,
             (u32)$20 | (u32)$20000000 | (u32)$40000000);
        sect(String.withCString(".rdata"), _rdataLen, _rdataRVA, _rdataLen, _rdataRaw,
             (u32)$40 | (u32)$40000000);
        if (data.length() > (u32)0)
            sect(String.withCString(".data"), data.length(), _dataRVA, _dataFileSz, _dataRaw,
                 (u32)$40 | (u32)$40000000 | (u32)$80000000);
        if (_vtRun != (Array*)0)
            sect(String.withCString(".xtvt"), (u32)8, _vtRVA, (u32)8, _vtRaw, (u32)$40 | (u32)$40000000);
        // The interface is read out of the FILE by a compiler, never by the
        // program, so the loader may discard it.
        if (_hasIface)
            sect(String.withCString("xtciface"), ifaceLen, _ifaceRVA, ifaceLen, _ifaceRaw,
                 (u32)$40 | (u32)$40000000 | (u32)$02000000);
        if (_reloc.length() > (u32)0)
            sect(String.withCString(".reloc"), _reloc.length(), _relocRVA, _reloc.length(), _relocRaw,
                 (u32)$40 | (u32)$40000000 | (u32)$02000000);
        for (u32 di = (u32)0; _dwarf != (DwarfWriter*)0 && di < (u32)5; di = di + (u32)1)
            {
            String* nm = String.withCString("/");
            nm.appendFormat("%lu", ((Number*)_dwarfNameOff.get(di)).asU32());
            u32 len = _dwarf.section(di).length();
            sect(nm, len, ((Number*)_dwarfRVA.get(di)).asU32(), len,
                 ((Number*)_dwarfRaw.get(di)).asU32(),
                 (u32)$40 | (u32)$40000000 | (u32)$02000000);
            }

        padTo(_textRaw);
        appendSection(text);
        padTo(_rdataRaw);
        emitImportTables();
        if (_isDll)
            emitExports(symbols, dataSyms);
        if (data.length() > (u32)0)
            {
            padTo(_dataRaw);
            data.appendRangeTo(_out, (u32)0, _dataFileSz);
            }
        if (_vtRun != (Array*)0)
            {
            padTo(_vtRaw);
            p32(_dataRVA + ((Number*)_vtRun.get((u32)0)).asU32());
            p32(_dataRVA + ((Number*)_vtRun.get((u32)1)).asU32());
            }
        if (_hasIface)
            {
            padTo(_ifaceRaw);
            for (u32 i = (u32)0; i < ifaceLen; i = i + (u32)1)
                p8((u32)_iface.byteAt(i));
            }
        if (_reloc.length() > (u32)0)
            {
            padTo(_relocRaw);
            appendAll(_reloc);
            }
        for (u32 di = (u32)0; _dwarf != (DwarfWriter*)0 && di < (u32)5; di = di + (u32)1)
            {
            padTo(((Number*)_dwarfRaw.get(di)).asU32());
            _out.append(_dwarf.section(di));
            }
        // Every section's raw data is FileAlignment-padded; a short final
        // section makes some loaders reject the image.
        while (_out.length() % (u32)PE_FILE_ALIGN != (u32)0)
            p8((u32)0);
        if (_nCoffSyms > (u32)0)
            {
            padTo(_symTabRaw);
            appendAll(_coffSyms);
            p32((u32)4 + _coffStr.length());
            appendAll(_coffStr);
            }
        }

    void emitExports(Map* symbols, Array* dataSyms)
        {
        NameSet* dataSet = NameSet.of(dataSyms);   // #335: was a scan per export
        padTo(_rdataRaw + (_expRVA - _rdataRVA));
        u32 ne = _exports.count();
        p32((u32)0); // ExportFlags
        p32((u32)0); // TimeDateStamp
        p16((u32)0);
        p16((u32)0); // version
        p32(_expDllNameRVA);
        p32((u32)1); // OrdinalBase
        p32(ne);
        p32(ne);
        p32(_eatRVA);
        p32(_nptRVA);
        p32(_ordRVA);
        for (u32 i = (u32)0; i < ne; i = i + (u32)1)
            {
            String* n = (String*)_exports.get(i);
            p32((dataSet.has(n) ? _dataRVA : _textRVA)
                + ((Number*)symbols.get((Hashable*)n)).asU32());
            }
        u32 nm = _expNamesRVA;
        for (u32 i = (u32)0; i < ne; i = i + (u32)1)
            {
            p32(nm);
            nm = nm + ((String*)_exports.get(i)).byteLength() + (u32)1;
            }
        for (u32 i = (u32)0; i < ne; i = i + (u32)1)
            p16(i);
        for (u32 i = (u32)0; i < ne; i = i + (u32)1)
            {
            String* n = (String*)_exports.get(i);
            for (u32 c = (u32)0; c < n.byteLength(); c = c + (u32)1)
                p8((u32)n.byteAt(c));
            p8((u32)0);
            }
        for (u32 c = (u32)0; c < _dllName.byteLength(); c = c + (u32)1)
            p8((u32)_dllName.byteAt(c));
        p8((u32)0);
        }

    // The names a DLL exports, in its name-pointer-table order — the client
    // side of a DLL link, which needs no import library. Null when the file is
    // not a PE32+ image with an export directory. Mirrors XTPEWriter's
    // exportNamesOfDLL.
    static Array* dllExports(String* path)
        {
        Data* d = Files.readData(path);
        if (d == (Data*)0)
            return (Array*)0;
        u32 n = d.length();
        if (n < (u32)$40 || d.byteAt((u32)0) != (u8)'M' || d.byteAt((u32)1) != (u8)'Z')
            return (Array*)0;
        u32 pe = Pe.le32(d, (u32)$3C);
        if (Pe.le32(d, pe) != (u32)$00004550 || Pe.le16(d, pe + (u32)24) != (u32)$20B)
            return (Array*)0;
        u32 nsect = Pe.le16(d, pe + (u32)6);
        u32 opt = pe + (u32)24;
        u32 secTab = opt + Pe.le16(d, pe + (u32)20);
        u32 expRVA = Pe.le32(d, opt + (u32)112); // data directory 0 in a PE32+ header
        if (expRVA == (u32)0)
            return (Array*)0;
        i32 e = Pe.fileOff(d, nsect, secTab, expRVA);
        if (e < (i32)0)
            return (Array*)0;
        u32 nNames = Pe.le32(d, (u32)e + (u32)24);
        i32 npt = Pe.fileOff(d, nsect, secTab, Pe.le32(d, (u32)e + (u32)32));
        if (npt < (i32)0)
            return (Array*)0;
        Array* out = new Array();
        for (u32 i = (u32)0; i < nNames; i = i + (u32)1)
            {
            i32 s = Pe.fileOff(d, nsect, secTab, Pe.le32(d, (u32)npt + (u32)4 * i));
            if (s < (i32)0)
                return (Array*)0;
            String* nm = new String();
            u32 k = (u32)s;
            while (k < n && d.byteAt(k) != (u8)0)
                {
                nm.appendByte(d.byteAt(k));
                k = k + (u32)1;
                }
            out.add((Object*)nm);
            }
        return out;
        }

    // The name a DLL's export directory gives itself (`libUXKit-1-1.dll`), or
    // null when it has none: what a program that links it imports it by, as
    // a Windows import library names it, not the name the file was found
    // under, which may be a link to the versioned file (#1699). Mirrors
    // XTPEWriter's exportedNameOfDLL.
    static String* dllName(String* path)
        {
        Data* d = Files.readData(path);
        if (d == (Data*)0)
            return (String*)0;
        u32 n = d.length();
        if (n < (u32)$40 || d.byteAt((u32)0) != (u8)'M' || d.byteAt((u32)1) != (u8)'Z')
            return (String*)0;
        u32 pe = Pe.le32(d, (u32)$3C);
        if (Pe.le32(d, pe) != (u32)$00004550 || Pe.le16(d, pe + (u32)24) != (u32)$20B)
            return (String*)0;
        u32 nsect = Pe.le16(d, pe + (u32)6);
        u32 opt = pe + (u32)24;
        u32 secTab = opt + Pe.le16(d, pe + (u32)20);
        u32 expRVA = Pe.le32(d, opt + (u32)112);
        if (expRVA == (u32)0)
            return (String*)0;
        i32 e = Pe.fileOff(d, nsect, secTab, expRVA);
        if (e < (i32)0)
            return (String*)0;
        u32 nameRVA = Pe.le32(d, (u32)e + (u32)12);
        if (nameRVA == (u32)0)
            return (String*)0;
        i32 s = Pe.fileOff(d, nsect, secTab, nameRVA);
        if (s < (i32)0)
            return (String*)0;
        String* nm = new String();
        for (u32 k = (u32)s; k < n && d.byteAt(k) != (u8)0; k = k + (u32)1)
            nm.appendByte(d.byteAt(k));
        return nm.byteLength() > (u32)0 ? nm : (String*)0;
        }

    static i32 fileOff(Data* d, u32 nsect, u32 secTab, u32 rva)
        {
        for (u32 i = (u32)0; i < nsect; i = i + (u32)1)
            {
            u32 s = secTab + i * (u32)PE_SECT_HDR_SIZE;
            u32 va = Pe.le32(d, s + (u32)12);
            u32 vsz = Pe.le32(d, s + (u32)8);
            u32 raw = Pe.le32(d, s + (u32)20);
            if (rva >= va && rva < va + vsz)
                return (i32)(raw + (rva - va));
            }
        return (i32)-1;
        }
    static u32 le16(Data* d, u32 at)
        {
        if (at + (u32)2 > d.length())
            return (u32)0;
        return (u32)d.byteAt(at) | ((u32)d.byteAt(at + (u32)1) << (u32)8);
        }
    static u32 le32(Data* d, u32 at)
        {
        if (at + (u32)4 > d.length())
            return (u32)0;
        return (u32)d.byteAt(at) | ((u32)d.byteAt(at + (u32)1) << (u32)8)
             | ((u32)d.byteAt(at + (u32)2) << (u32)16) | ((u32)d.byteAt(at + (u32)3) << (u32)24);
        }

    // A stub that prints the usual message if the program is run under DOS.
    void emitDosStub(void)
        {
        p8((u32)$0E);
        p8((u32)$1F);
        p8((u32)$BA);
        p8((u32)$0E);
        p8((u32)$00);
        p8((u32)$B4);
        p8((u32)$09);
        p8((u32)$CD);
        p8((u32)$21);
        p8((u32)$B8);
        p8((u32)$01);
        p8((u32)$4C);
        p8((u32)$CD);
        p8((u32)$21);
        String* msg = String.withCString("This program cannot be run in DOS mode.");
        for (u32 i = (u32)0; i < msg.byteLength(); i = i + (u32)1)
            p8((u32)msg.byteAt(i));
        p8((u32)13);
        p8((u32)13);
        p8((u32)10);
        p8((u32)'$');
        }

    void sect(String* nm, u32 vsize, u32 rva, u32 rawsz, u32 rawptr, u32 chars)
        {
        for (u32 i = (u32)0; i < (u32)8; i = i + (u32)1)
            p8(i < nm.byteLength() ? (u32)nm.byteAt(i) : (u32)0);
        p32(vsize);
        p32(rva);
        p32(alignUp(rawsz, (u32)PE_FILE_ALIGN));
        p32(rawptr);
        p32((u32)0);
        p32((u32)0);
        p16((u32)0);
        p16((u32)0);
        p32(chars);
        }

    void emitImportTables(void)
        {
        u32 iltCur = _iltRVA;
        u32 iatCur = _iatRVA;
        for (u32 i = (u32)0; i < _dllOrder.count(); i = i + (u32)1)
            {
            String* dll = (String*)_dllOrder.get(i);
            Array* syms = (Array*)_usedSyms.get(i);
            p32(iltCur); // OriginalFirstThunk (ILT)
            p32((u32)0);
            p32((u32)0); // TimeDateStamp, ForwarderChain
            p32(((Number*)_dllNameRVA.get((Hashable*)dll)).asU32());
            p32(iatCur); // FirstThunk (IAT)
            iltCur = iltCur + (syms.count() + (u32)1) * (u32)8;
            iatCur = iatCur + (syms.count() + (u32)1) * (u32)8;
            }
        for (u32 i = (u32)0; i < (u32)5; i = i + (u32)1)
            p32((u32)0); // null descriptor

        // The ILT and the IAT are identical on disk; the loader replaces the
        // IAT in memory.
        for (u32 pass = (u32)0; pass < (u32)2; pass = pass + (u32)1)
            for (u32 i = (u32)0; i < _dllOrder.count(); i = i + (u32)1)
                {
                Array* syms = (Array*)_usedSyms.get(i);
                for (u32 k = (u32)0; k < syms.count(); k = k + (u32)1)
                    p64(((Number*)_nameRVA.get((Hashable*)(String*)syms.get(k))).asU32(), (u32)0);
                p64((u32)0, (u32)0); // terminator
                }
        for (u32 i = (u32)0; i < _dllOrder.count(); i = i + (u32)1)
            {
            Array* syms = (Array*)_usedSyms.get(i);
            for (u32 k = (u32)0; k < syms.count(); k = k + (u32)1)
                {
                String* sym = exportName((String*)syms.get(k));
                p16((u32)0); // hint 0 means "search by name"
                for (u32 c = (u32)0; c < sym.byteLength(); c = c + (u32)1)
                    p8((u32)sym.byteAt(c));
                p8((u32)0);
                if ((_out.length() & (u32)1) != (u32)0)
                    p8((u32)0); // 2-byte aligned
                }
            }
        for (u32 i = (u32)0; i < _dllOrder.count(); i = i + (u32)1)
            {
            String* dll = (String*)_dllOrder.get(i);
            for (u32 c = (u32)0; c < dll.byteLength(); c = c + (u32)1)
                p8((u32)dll.byteAt(c));
            p8((u32)0);
            }
        }

    void appendAll(Data* a)
        {
        _out.append(a);
        }
    void appendSection(SectionBytes* s)
        {
        s.appendRangeTo(_out, (u32)0, s.length());
        }
    }
