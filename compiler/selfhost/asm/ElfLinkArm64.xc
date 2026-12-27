// ElfLinkArm64.xc — merge ELF aarch64 objects and archive members into the
// arm64 assembler's model for the android link.
// =================================================================
//
// The android twin of MachOLink (bug 138): a C library built by the NDK's
// clang — Mbed TLS behind libtls, say — joins an `-A android` image the way a
// Mach-O archive joins a macOS one. ElfObject reads each member (the x86-64
// link's reader; it is machine-independent), the blobs are appended to the
// text and data the assembler produced, the symbols land at their merged
// offsets, and each RELA becomes one of the six fixup kinds ElfArm64 already
// resolves: a branch, an adrp page, a lo12 offset (scaled by the access size
// the relocation type names), a GOT page or offset, or a pointer word.
//
// The rules carried from the two merges this mirrors:
//
//   * A LOCAL definition is tagged per object (`__L<n>$name`), a SECTION
//     symbol, which has no name, as `__L<n>$sec<index>`; an external keeps its
//     name. Every relocation against either is tagged the same way.
//   * Archive members join only when something still undefined needs them,
//     to a fixpoint; a .o named on the command line joins regardless.
//   * STRONG beats WEAK whatever the order; between strong definitions the
//     FIRST stands (#663): the program's own image, then the objects, then
//     archive members. A category-chain table defined twice is an error.
//   * A GOT reference to a symbol the image defines is relaxed to adrp/add
//     after the pull settles, as MachOLink does: the writer makes GOT slots
//     for imports alone.
//   * `.eh_frame` travels in the data blob, ended by a zero word, its
//     PC-relative words settled like any other: C++'s unwinder reads it,
//     registered at start-up (__xc_eh_frame_start). A PC-relative word
//     anywhere else (a switch's jump table in .rodata) is a FIXUP_PREL32 the
//     writer settles too, both ends being in the image.

#import "Foundation.xc"
#import <Arm64Asm>
#import <SectionBytes>
#import "Arm64AsmDefs.xc"
#import <ElfObject>
#import <DupCheck>
#import <ArArchive>
#import <ElfArm64>
#import "ElfArm64Defs.xc"

#import "ElfLinkArm64Defs.xc"

class ElfLinkArm64
    {
    String* _why;
    u32 _rc;            // 0 merged; 1 error (reported in why)
    Array* _gotFixups;  // Arm64Fixup@ — GOT refs, relaxed after the pull settles
    Set* _keepGot;      // names whose GOT loads stay: state every image shares (#1696)
    // The pulled objects' load-time constructors (their .init_array), in the
    // order the objects joined: pointer bytes (Number@) and their Pointer64
    // fixups, for the caller to put after the program's own (appendModInit),
    // as MachOLink hands over the __mod_init_func of Mach-O objects.
    SectionBytes* _objModInit;
    Array* _objModInitFix;
    // Thread-local storage: the objects' templates one after another, each
    // on its alignment; each thread-local's offset there; the text
    // relocations against them (ElfReloc@ with merged offsets, resolved once
    // the template is placed); and the pointers inside the template.
    SectionBytes* _tls;
    u32 _tlsAlign;
    u32 _dataAlign;     // the largest alignment the merged data was laid out to
    Map* _tlsSyms;
    Array* _tlsRefs;
    Array* _tlsRefSyms;
    Array* _tlsAbs;
    Array* _tlsAbsSyms;

    void init(void)
        {
        _rc = (u32)0;
        _tls = new SectionBytes();
        _tlsAlign = (u32)16;
        _dataAlign = (u32)16;
        _tlsSyms = new Map();
        _tlsRefs = new Array();
        _tlsRefSyms = new Array();
        _tlsAbs = new Array();
        _tlsAbsSyms = new Array();
        _gotFixups = new Array();
        _objModInit = new SectionBytes();
        _objModInitFix = new Array();
        }
    SectionBytes* objModInit(void) { return _objModInit; }
    // The image's data address must keep it (the thread-local template's
    // included), or a 64-byte-aligned global lands 16 bytes off.
    u32 dataAlign(void) { return _dataAlign > _tlsAlign ? _dataAlign : _tlsAlign; }
    Array* objModInitFix(void) { return _objModInitFix; }
    u32 rc(void)
        {
        return _rc;
        }
    String* why(void)
        {
        return _why;
        }
    void fail(String* m)
        {
        if (_rc == (u32)0)
            {
            _rc = (u32)1;
            _why = m;
            }
        }

    static String* taggedSym(ElfSymDef* sd, u32 oi, u32 si)
        {
        bool localDef = !sd.ext() && sd.where() != (u32)0;
        if (!localDef)
            return sd.name();
        String* t = String.withCString("__L");
        t.append(Number.withU32(oi).description());
        t.appendCString("$");
        if (sd.name() == (String*)0 || sd.name().byteLength() == (u32)0)
            {
            t.appendCString("sec");
            t.append(Number.withU32(si).description());
            }
        else
            t.append(sd.name());
        return t;
        }

    static void padArray(SectionBytes* a, u32 mask)
        {
        while ((a.length() & mask) != (u32)0)
            a.appendByte((u8)0);
        }
    static void appendData(SectionBytes* a, Data* d)
        {
        a.appendData(d);
        }
    // Whether the object defines something still wanted: wanted at the
    // start of this pass AND not defined by a member pulled earlier in it,
    // or two archives holding the same member (Mbed TLS ships libmbedcrypto
    // and libtfpsacrypto as one) would both be pulled, and clash.
    static bool definesAny(ElfObject* o, Map* needed, Map* msyms)
        {
        Array* names = o.definedNames();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            if (needed.get((Hashable*)names.get(i)) != (Object*)0 && msyms.get((Hashable*)names.get(i)) == (Object*)0)
                return true;
        return false;
        }

    // The fixup kind and lo12 scale a text relocation type maps to; kind
    // $FFFFFFFF for one the writer cannot express.
    static u32 kindOf(u32 type)
        {
        if (type == (u32)RA64_CALL26 || type == (u32)RA64_JUMP26)
            return (u32)FIXUP_BRANCH26;
        if (type == (u32)RA64_ADR_PREL_PG_HI21)
            return (u32)FIXUP_PAGE21;
        if (type == (u32)RA64_ADD_ABS_LO12_NC || type == (u32)RA64_LDST8_ABS_LO12_NC
            || type == (u32)RA64_LDST16_ABS_LO12_NC || type == (u32)RA64_LDST32_ABS_LO12_NC
            || type == (u32)RA64_LDST64_ABS_LO12_NC || type == (u32)RA64_LDST128_ABS_LO12_NC)
            return (u32)FIXUP_PAGEOFF12;
        if (type == (u32)RA64_ADR_GOT_PAGE)
            return (u32)FIXUP_GOTPAGE21;
        if (type == (u32)RA64_LD64_GOT_LO12_NC)
            return (u32)FIXUP_GOTPAGEOFF12;
        return (u32)$FFFFFFFF;
        }
    static u32 scaleOf(u32 type)
        {
        if (type == (u32)RA64_LDST16_ABS_LO12_NC) return (u32)1;
        if (type == (u32)RA64_LDST32_ABS_LO12_NC) return (u32)2;
        if (type == (u32)RA64_LDST64_ABS_LO12_NC) return (u32)3;
        if (type == (u32)RA64_LDST128_ABS_LO12_NC) return (u32)4;
        return (u32)0;
        }

    // The merge: `objectFiles` (paths) join first and forced, archive members
    // as something needs them. Symbols land in `msyms` (data ones also in
    // `mdataSyms`), fixups in `mfix`.
    // A C or C++ program's heap (CAlloc.xc, #326): the objects' undefined
    // allocator references bind to the heap's names, as on x86-64.
    Map* _redirect;
    // The definitions every image carrying them shares (the assembler's
    // weak definitions, #1696): reached through the GOT so the loader binds
    // every image's uses to one copy, so their GOT loads are not relaxed
    // even though this image defines them.
    void setKeepGot(Set* names)
        {
        _keepGot = names;
        }
    void setRedirect(Map* to)
        {
        _redirect = to;
        }

    void merge(Array* objectFiles, Array* archives,
               SectionBytes* mtext, SectionBytes* mdata, Map* msyms, Array* mdataSyms, Array* mfix)
        {
        _rc = (u32)0;
        if (objectFiles.count() == (u32)0 && archives.count() == (u32)0)
            return;
        // mdataSyms as a set too, kept in step with it below: whether a data
        // symbol is already listed, without a scan per symbol (#335).
        Map* mdataSet = new Map();
        for (u32 q = (u32)0; q < mdataSyms.count(); q = q + (u32)1)
            mdataSet.set((Hashable*)mdataSyms.get(q), mdataSyms.get(q));
        // The program's own GOT references too: xcc reaches what another
        // file defines through the GOT (a C program's globals, which clang's
        // half defines), and once an object here defines it the image does.
        // Left as a GOT load, the writer resolved its ldr to the symbol
        // itself and loaded the variable's first word as its address.
        for (u32 i = (u32)0; i < mfix.count(); i = i + (u32)1)
            {
            Arm64Fixup* pf = (Arm64Fixup*)mfix.get(i);
            if (pf.kind() == (u32)FIXUP_GOTPAGE21 || pf.kind() == (u32)FIXUP_GOTPAGEOFF12)
                _gotFixups.add((Object*)pf);
            }
        Array* allObjs = new Array();
        Array* labels = new Array();
        Map* forced = new Map();
        for (u32 i = (u32)0; i < objectFiles.count(); i = i + (u32)1)
            {
            String* op = (String*)objectFiles.get(i);
            ElfObject* o = ElfObject.parse(Files.readData(op));
            if (o == (ElfObject*)0 || !o.ok())
                {
                fail(String.withCString("'").appending(op).appending(String.withCString("' is not a readable aarch64 ELF object")));
                return;
                }
            if (_redirect != (Map*)0)
                o.redirectUndefined(_redirect);
            forced.set((Hashable*)Number.withU32(allObjs.count()), (Object*)Number.withU32((u32)1));
            allObjs.add((Object*)o);
            labels.add((Object*)op);
            }
        for (u32 i = (u32)0; i < archives.count(); i = i + (u32)1)
            {
            String* ap = (String*)archives.get(i);
            Array* ms = ArArchive.membersOfFile(ap);
            if (ms == (Array*)0)
                {
                Stdio.printf("xcc: note: '%s' is not a parseable archive\n", ap.cString());
                continue;
                }
            for (u32 k = (u32)0; k < ms.count(); k = k + (u32)1)
                {
                ArMember* m = (ArMember*)ms.get(k);
                ElfObject* o = ElfObject.parse(m.data());
                if (o == (ElfObject*)0 || !o.ok())
                    continue;   // the symbol index, or a member with no code
                allObjs.add((Object*)o);
                String* lb = String.withString(ap);
                lb.appendCString("(");
                lb.append(m.name());
                lb.appendCString(")");
                labels.add((Object*)lb);
                }
            }
        // The objects' frame tables when gathered (elfSetEhGather), end to end,
        // and their fixups (offsets into ehw): placed after the pull.
        SectionBytes* ehw = new SectionBytes();
        Array* ehf = new Array();
        Map* pulled = new Map();
        Map* strongDefs = new Map();
        Map* weakDefs = new Map();
        Map* firstOrigin = new Map();   // name -> [object, origin]: a named object's first definition (#663)
        Map* firstTable = new Map();    // name -> [object, slots]: a class table's first copy (#1559)
        bool progress = true;
        while (progress)
            {
            Map* needed = new Map();
            for (u32 i = (u32)0; i < mfix.count(); i = i + (u32)1)
                {
                Arm64Fixup* f = (Arm64Fixup*)mfix.get(i);
                if (f.symbol() == (String*)0 || f.symbol().byteLength() == (u32)0)
                    continue;
                if (msyms.get((Hashable*)f.symbol()) != (Object*)0)
                    continue;
                needed.set((Hashable*)f.symbol(), (Object*)Number.withU32((u32)1));
                }
            for (u32 i = (u32)0; i < _tlsRefSyms.count(); i = i + (u32)1)
                {
                String* s = (String*)_tlsRefSyms.get(i);
                if (_tlsSyms.get((Hashable*)s) == (Object*)0)
                    needed.set((Hashable*)s, (Object*)Number.withU32((u32)1));
                }
            if (needed.count() == (u32)0 && forced.count() == (u32)0)
                break;
            progress = false;
            for (u32 oi = (u32)0; oi < allObjs.count(); oi = oi + (u32)1)
                {
                Number* key = Number.withU32(oi);
                if (pulled.get((Hashable*)key) != (Object*)0)
                    continue;
                ElfObject* obj = (ElfObject*)allObjs.get(oi);
                bool defines = forced.get((Hashable*)key) != (Object*)0;
                if (!defines)
                    defines = ElfLinkArm64.definesAny(obj, needed, msyms);
                if (!defines)
                    continue;
                bool named = forced.get((Hashable*)key) != (Object*)0;   // on the command line, not an archive member
                forced.remove((Hashable*)key);
                pulled.set((Hashable*)key, (Object*)Number.withU32((u32)1));
                String* label = (String*)labels.get(oi);
                // Where this named object's definitions came from (#663).
                Map* org = named ? DupCheck.originsFor(label) : (Map*)0;
                // Its thread-local template after the others', on its alignment.
                u32 lbase = (u32)0;
                if (obj.tls().length() > (u32)0)
                    {
                    u32 la = obj.tlsAlign() < (u32)1 ? (u32)1 : obj.tlsAlign();
                    if (la > _tlsAlign)
                        _tlsAlign = la;
                    ElfLinkArm64.padArray(_tls, la - (u32)1);
                    lbase = _tls.length();
                    ElfLinkArm64.appendData(_tls, obj.tls());
                    }
                // The blobs: text 16-aligned, data at the largest alignment
                // any of its sections asked for.
                ElfLinkArm64.padArray(mtext, (u32)15);
                u32 base = mtext.length();
                ElfLinkArm64.appendData(mtext, obj.text());
                u32 dalign = obj.dataAlign() < (u32)16 ? (u32)16 : obj.dataAlign();
                if (dalign > _dataAlign)
                    _dataAlign = dalign;
                ElfLinkArm64.padArray(mdata, dalign - (u32)1);
                u32 dbase = mdata.length();
                ElfLinkArm64.appendData(mdata, obj.data());
                // The first object's frame table (clang's C++ half), which the
                // C++ start-up code hands __register_frame.
                String* ehName = String.withCString("__xc_eh_frame_start");
                if (obj.ehFrameOff() != (u32)0 && msyms.get((Hashable*)ehName) == (Object*)0)
                    {
                    msyms.set((Hashable*)ehName, (Object*)Number.withU32(dbase + obj.ehFrameOff() - (u32)1));
                    mdataSyms.add((Object*)ehName);
                    mdataSet.set((Hashable*)ehName, (Object*)ehName);
                    strongDefs.set((Hashable*)ehName, (Object*)Number.withU32((u32)1));
                    }
                // Every definition at its merged offset.
                Array* sdefs = obj.symdefs();
                for (u32 si = (u32)0; si < sdefs.count(); si = si + (u32)1)
                    {
                    ElfSymDef* sd = (ElfSymDef*)sdefs.get(si);
                    if (sd.where() == (u32)0)
                        continue;
                    String* nm = ElfLinkArm64.taggedSym(sd, oi, si);
                    if (nm.byteLength() == (u32)0)
                        continue;
                    // A class table's copies must match, the first standing (#1559).
                    if (sd.where() == (u32)2 && !sd.weak() && DupCheck.isClassTable(nm))
                        {
                        String* te = DupCheck.checkTable(firstTable, nm, label,
                                                         DupCheck.elfSlots(sdefs, obj.dataRelocs(), si, obj.data().length()));
                        if (te != (String*)0)
                            {
                            fail(te);
                            return;
                            }
                        }
                    bool have = msyms.get((Hashable*)nm) != (Object*)0;
                    if (have && sd.ext())
                        {
                        if (sd.weak())
                            continue;                                   // a definition stands already
                        // The FIRST definition stands (#663), as in every
                        // in-house linker: the program's own image, then the
                        // objects, then archive members. xcc's own objects (a
                        // split build's modules) each carry a copy of the
                        // standard library. A class's category table twice is
                        // still the class compiled into two modules.
                        if (strongDefs.get((Hashable*)nm) != (Object*)0 && nm.contains(String.withCString("$cat$")))
                            {
                            fail(String.withCString("'").appending(nm).appending(String.withCString("' is defined twice, the second time in ")).appending(label));
                            return;
                            }
                        // Only a WEAK definition gives way to a strong one; the
                        // program's own (which no object may replace) and every
                        // earlier strong one stand.
                        if (weakDefs.get((Hashable*)nm) == (Object*)0)
                            {
                            // The first stands — when both come from the same
                            // source. Two modules each defining the name is a
                            // clash, refused naming both objects and origins.
                            Array* fo = sd.weak() ? (Array*)0 : (Array*)firstOrigin.get((Hashable*)nm);
                            String* o2 = DupCheck.originOf(org, nm, false);
                            if (fo != (Array*)0 && o2 != (String*)0 && !o2.equals((String*)fo.get((u32)1)))
                                {
                                fail(DupCheck.message(nm, (String*)fo.get((u32)0), (String*)fo.get((u32)1), label, o2));
                                return;
                                }
                            continue;
                            }
                        weakDefs.remove((Hashable*)nm);
                        }
                    if (sd.where() == (u32)3)
                        {
                        // A thread-local: its offset in the template.
                        if (!have || _tlsSyms.get((Hashable*)nm) == (Object*)0)
                            _tlsSyms.set((Hashable*)nm, (Object*)Number.withU32(lbase + sd.off()));
                        if (sd.ext() && !sd.weak())
                            strongDefs.set((Hashable*)nm, (Object*)Number.withU32((u32)1));
                        continue;
                        }
                    if (sd.where() == (u32)5)
                        {
                        // COMMON: one zeroed slot per name, where the first
                        // request puts it.
                        if (have)
                            continue;
                        u32 al = sd.align() < (u32)1 ? (u32)1 : sd.align();
                        if (al > _dataAlign)
                            _dataAlign = al;
                        ElfLinkArm64.padArray(mdata, al - (u32)1);
                        msyms.set((Hashable*)nm, (Object*)Number.withU32(mdata.length()));
                        mdata.appendZeros(sd.size());
                        mdataSyms.add((Object*)nm);
                        mdataSet.set((Hashable*)nm, (Object*)nm);
                        weakDefs.set((Hashable*)nm, (Object*)Number.withU32((u32)1));
                        continue;
                        }
                    bool inData = sd.where() == (u32)2;
                    msyms.set((Hashable*)nm, (Object*)Number.withU32((inData ? dbase : base) + sd.off()));
                    if (sd.ext() && !sd.weak())
                        {
                        String* o1 = DupCheck.originOf(org, nm, false);
                        if (o1 != (String*)0)
                            {
                            Array* fa = new Array();
                            fa.add((Object*)label);
                            fa.add((Object*)o1);
                            firstOrigin.set((Hashable*)nm, (Object*)fa);
                            }
                        }
                    if (inData && mdataSet.get((Hashable*)nm) == (Object*)0)
                        {
                        mdataSyms.add((Object*)nm);
                        mdataSet.set((Hashable*)nm, (Object*)nm);
                        }
                    if (sd.ext() && !sd.weak())
                        strongDefs.set((Hashable*)nm, (Object*)Number.withU32((u32)1));
                    else if (sd.ext())
                        weakDefs.set((Hashable*)nm, (Object*)Number.withU32((u32)1));
                    }
                // Text relocations → fixups.
                Array* rl = obj.relocs();
                for (u32 k = (u32)0; k < rl.count(); k = k + (u32)1)
                    {
                    ElfReloc* r = (ElfReloc*)rl.get(k);
                    if (r.sym() >= sdefs.count())
                        {
                        fail(String.withCString("a relocation names no symbol in ").appending(label));
                        return;
                        }
                    if (ElfLinkArm64.isTlsReloc(r.type()))
                        {
                        ElfSymDef* td = (ElfSymDef*)sdefs.get(r.sym());
                        ElfReloc* mr = new ElfReloc();
                        mr.set(base + r.off(), r.sym(), r.type(), r.addend());
                        _tlsRefs.add((Object*)mr);
                        _tlsRefSyms.add((Object*)ElfLinkArm64.taggedSym(td, oi, r.sym()));
                        continue;
                        }
                    u32 kind = ElfLinkArm64.kindOf(r.type());
                    if (kind == (u32)$FFFFFFFF)
                        {
                        String* m = String.withCString("unhandled aarch64 relocation type ");
                        m.append(Number.withU32(r.type()).description());
                        m.appendCString(" in ");
                        m.append(label);
                        fail(m);
                        return;
                        }
                    ElfSymDef* sd = (ElfSymDef*)sdefs.get(r.sym());
                    Arm64Fixup* f = Arm64Fixup.make(base + r.off(), kind,
                                                    ElfLinkArm64.taggedSym(sd, oi, r.sym()),
                                                    ElfLinkArm64.scaleOf(r.type()));
                    f.setAddend((i32)r.addend());
                    mfix.add((Object*)f);
                    if (kind == (u32)FIXUP_GOTPAGE21 || kind == (u32)FIXUP_GOTPAGEOFF12)
                        _gotFixups.add((Object*)f);
                    }
                // Pointers inside the thread-local template.
                Array* tl = obj.tlsRelocs();
                for (u32 k = (u32)0; k < tl.count(); k = k + (u32)1)
                    {
                    ElfReloc* r = (ElfReloc*)tl.get(k);
                    if (r.type() != (u32)RA64_ABS64 || r.sym() >= sdefs.count())
                        {
                        fail(String.withCString("a thread-local initialiser that is not a pointer in ").appending(label));
                        return;
                        }
                    ElfReloc* mr = new ElfReloc();
                    mr.set(lbase + r.off(), r.sym(), r.type(), r.addend());
                    _tlsAbs.add((Object*)mr);
                    _tlsAbsSyms.add((Object*)ElfLinkArm64.taggedSym((ElfSymDef*)sdefs.get(r.sym()), oi, r.sym()));
                    }
                // Data relocations: a pointer word, or an .eh_frame entry
                // left alone.
                Array* dl = obj.dataRelocs();
                for (u32 k = (u32)0; k < dl.count(); k = k + (u32)1)
                    {
                    ElfReloc* r = (ElfReloc*)dl.get(k);
                    if (r.sym() >= sdefs.count())
                        {
                        fail(String.withCString("a data relocation names no symbol in ").appending(label));
                        return;
                        }
                    if (r.type() == (u32)RA64_ABS64)
                        {
                        ElfSymDef* sd = (ElfSymDef*)sdefs.get(r.sym());
                        Arm64Fixup* f = Arm64Fixup.make(dbase + r.off(), (u32)FIXUP_POINTER64,
                                                        ElfLinkArm64.taggedSym(sd, oi, r.sym()), (u32)0);
                        f.setAddend((i32)r.addend());
                        mfix.add((Object*)f);
                        continue;
                        }
                    if (r.type() == (u32)RA64_PREL64)
                        {
                        // A 64-bit `target - here` word: a C++ exception
                        // table's reference to a type's information.
                        ElfSymDef* sd = (ElfSymDef*)sdefs.get(r.sym());
                        Arm64Fixup* f = Arm64Fixup.make(dbase + r.off(), (u32)FIXUP_PREL64,
                                                        ElfLinkArm64.taggedSym(sd, oi, r.sym()), (u32)0);
                        f.setAddend((i32)r.addend());
                        mfix.add((Object*)f);
                        continue;
                        }
                    if (r.type() == (u32)RA64_PREL32)
                        {
                        // A jump table's `target - here` word, or an
                        // .eh_frame entry's (a function's start, an LSDA):
                        // both ends are in this image, so the writer settles
                        // it, and the C++ unwinder can read the table.
                        ElfSymDef* sd = (ElfSymDef*)sdefs.get(r.sym());
                        Arm64Fixup* f = Arm64Fixup.make(dbase + r.off(), (u32)FIXUP_PREL32,
                                                        ElfLinkArm64.taggedSym(sd, oi, r.sym()), (u32)0);
                        f.setAddend((i32)r.addend());
                        mfix.add((Object*)f);
                        continue;
                        }
                    String* sec = obj.dataSectionNameAt(r.off());
                    String* m = String.withCString("unhandled aarch64 data relocation type ");
                    m.append(Number.withU32(r.type()).description());
                    m.appendCString(" in ");
                    m.append(label);
                    if (sec != (String*)0)
                        {
                        m.appendCString(" section ");
                        m.append(sec);
                        }
                    fail(m);
                    return;
                    }
                // The object's frame table, gathered, with its PC-relative words.
                Data* eht = obj.eh();
                u32 ehb = ehw.length();
                for (u32 b = (u32)0; b < eht.length(); b = b + (u32)1)
                    ehw.appendByte(eht.byteAt(b));
                Array* el = obj.ehRelocs();
                for (u32 k = (u32)0; k < el.count(); k = k + (u32)1)
                    {
                    ElfReloc* r = (ElfReloc*)el.get(k);
                    // PREL32 / PREL64: a function's start, an LSDA, a personality.
                    bool p64 = r.type() == (u32)RA64_PREL64;
                    if ((r.type() != (u32)RA64_PREL32 && !p64) || r.sym() >= sdefs.count())
                        {
                        fail(String.withFormat("an .eh_frame relocation of type %u in %s", r.type(), label.cString()));
                        return;
                        }
                    ElfSymDef* sd = (ElfSymDef*)sdefs.get(r.sym());
                    Arm64Fixup* f = Arm64Fixup.make(ehb + r.off(), p64 ? (u32)FIXUP_PREL64 : (u32)FIXUP_PREL32,
                                                    ElfLinkArm64.taggedSym(sd, oi, r.sym()), (u32)0);
                    f.setAddend((i32)r.addend());
                    ehf.add((Object*)f);
                    }
                // The object's constructors: each pointer word a Pointer64
                // fixup at its place in the list.
                Data* ia = obj.initArray();
                u32 ibase = _objModInit.length();
                for (u32 b = (u32)0; b < ia.length(); b = b + (u32)1)
                    _objModInit.appendByte(ia.byteAt(b));
                Array* il = obj.initRelocs();
                for (u32 k = (u32)0; k < il.count(); k = k + (u32)1)
                    {
                    ElfReloc* r = (ElfReloc*)il.get(k);
                    if (r.type() != (u32)RA64_ABS64 || r.sym() >= sdefs.count())
                        {
                        fail(String.withCString("an .init_array entry that is not a pointer in ").appending(label));
                        return;
                        }
                    ElfSymDef* sd = (ElfSymDef*)sdefs.get(r.sym());
                    Arm64Fixup* f = Arm64Fixup.make(ibase + r.off(), (u32)FIXUP_POINTER64,
                                                    ElfLinkArm64.taggedSym(sd, oi, r.sym()), (u32)0);
                    f.setAddend((i32)r.addend());
                    _objModInitFix.add((Object*)f);
                    }
                progress = true;
                }
            }
        // The gathered tables after the data, one terminator: the one
        // __register_frame of __xc_eh_frame_start covers every object's.
        if (ehw.length() > (u32)0)
            {
            ElfLinkArm64.padArray(mdata, (u32)7);
            u32 base = mdata.length();
            for (u32 b = (u32)0; b < ehw.length(); b = b + (u32)1)
                mdata.appendByte(ehw.byteAt(b));
            for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
                mdata.appendByte((u8)0);
            for (u32 i = (u32)0; i < ehf.count(); i = i + (u32)1)
                {
                Arm64Fixup* ef = (Arm64Fixup*)ehf.get(i);
                Arm64Fixup* f = Arm64Fixup.make(base + ef.offset(), ef.kind(), ef.symbol(), (u32)0);
                f.setAddend(ef.addend());
                mfix.add((Object*)f);
                }
            String* ehName = String.withCString("__xc_eh_frame_start");
            msyms.set((Hashable*)ehName, (Object*)Number.withU32(base));
            mdataSyms.add((Object*)ehName);
            }
        // GOT references to what the image defines: adrp/ldr → adrp/add.
        for (u32 i = (u32)0; i < _gotFixups.count(); i = i + (u32)1)
            {
            Arm64Fixup* gf = (Arm64Fixup*)_gotFixups.get(i);
            if (_keepGot != (Set*)0 && _keepGot.contains((Hashable*)gf.symbol()))
                continue;
            if (msyms.get((Hashable*)gf.symbol()) == (Object*)0)
                continue;
            if (gf.kind() == (u32)FIXUP_GOTPAGE21)
                {
                gf.setKind((u32)FIXUP_PAGE21);
                continue;
                }
            gf.setKind((u32)FIXUP_PAGEOFF12);
            gf.setScale((u32)0);
            u32 o = gf.offset();
            u32 insn = (u32)mtext.byteAt(o) | ((u32)mtext.byteAt(o + (u32)1) << (u32)8) | ((u32)mtext.byteAt(o + (u32)2) << (u32)16) | ((u32)mtext.byteAt(o + (u32)3) << (u32)24);
            u32 add = (u32)$91000000 | (((insn >> (u32)5) & (u32)$1F) << (u32)5) | (insn & (u32)$1F);
            mtext.setByteAt(o, (u8)(add & (u32)$FF));
            mtext.setByteAt(o + (u32)1, (u8)((add >> (u32)8) & (u32)$FF));
            mtext.setByteAt(o + (u32)2, (u8)((add >> (u32)16) & (u32)$FF));
            mtext.setByteAt(o + (u32)3, (u8)((add >> (u32)24) & (u32)$FF));
            }
        placeTls(mtext, mdata, mfix);
        }

    static bool isTlsReloc(u32 type)
        {
        return type == (u32)RA64_TLSIE_ADR_GOTTPREL_PAGE21 || type == (u32)RA64_TLSIE_LD64_GOTTPREL_LO12_NC
               || (type >= (u32)RA64_TLSLE_MOVW_TPREL_G2 && type <= (u32)RA64_TLSLE_LDST128_TPREL_LO12_NC);
        }

    static u32 rdw(SectionBytes* t, u32 o)
        {
        return (u32)t.byteAt(o) | ((u32)t.byteAt(o + (u32)1) << (u32)8) | ((u32)t.byteAt(o + (u32)2) << (u32)16) | ((u32)t.byteAt(o + (u32)3) << (u32)24);
        }
    static void wrw(SectionBytes* t, u32 o, u32 w)
        {
        t.setByteAt(o, (u8)(w & (u32)$FF));
        t.setByteAt(o + (u32)1, (u8)((w >> (u32)8) & (u32)$FF));
        t.setByteAt(o + (u32)2, (u8)((w >> (u32)16) & (u32)$FF));
        t.setByteAt(o + (u32)3, (u8)((w >> (u32)24) & (u32)$FF));
        }

    // The thread-local template at the end of the data, on its alignment,
    // with a PT_TLS (ElfTlsPending) the loader copies for each thread. The
    // executable's block sits at tp + 16 rounded up to that alignment
    // (variant I: the thread pointer addresses a 16-byte control block), so a
    // thread-local's tp-relative offset is a constant, written straight into
    // its instructions: local-exec as they ask, and initial-exec relaxed to
    // local-exec as other linkers do (`adrp x, :gottprel:v` / `ldr x, [x,
    // :gottprel_lo12:v]` become `movz x, #hi, lsl 16` / `movk x, #lo`).
    void placeTls(SectionBytes* mtext, SectionBytes* mdata, Array* mfix)
        {
        ElfTlsPending.setPending((Array*)0);
        if (_tls.length() == (u32)0 && _tlsRefs.count() == (u32)0)
            return;
        ElfLinkArm64.padArray(mdata, _tlsAlign - (u32)1);
        u32 t0 = mdata.length();
        ElfLinkArm64.appendData(mdata, _tls.toData());
        u32 tcb = ((u32)16 + _tlsAlign - (u32)1) & ~(_tlsAlign - (u32)1);
        for (u32 i = (u32)0; i < _tlsRefs.count(); i = i + (u32)1)
            {
            ElfReloc* r = (ElfReloc*)_tlsRefs.get(i);
            String* s = (String*)_tlsRefSyms.get(i);
            Object* lo = _tlsSyms.get((Hashable*)s);
            if (lo == (Object*)0)
                {
                fail(String.withCString("thread-local '").appending(s).appending(String.withCString("' is not defined in this image")));
                return;
                }
            u32 v = tcb + ((Number*)lo).asU32() + (u32)r.addend();
            u32 o = r.off();
            u32 w = ElfLinkArm64.rdw(mtext, o);
            u32 ty = r.type();
            if (ty == (u32)RA64_TLSIE_ADR_GOTTPREL_PAGE21)
                w = (u32)$D2A00000 | (((v >> (u32)16) & (u32)$FFFF) << (u32)5) | (w & (u32)$1F);
            else if (ty == (u32)RA64_TLSIE_LD64_GOTTPREL_LO12_NC)
                w = (u32)$F2800000 | ((v & (u32)$FFFF) << (u32)5) | (w & (u32)$1F);
            else if (ty >= (u32)RA64_TLSLE_MOVW_TPREL_G2 && ty <= (u32)RA64_TLSLE_MOVW_TPREL_G0_NC)
                {
                u32 g = ty == (u32)RA64_TLSLE_MOVW_TPREL_G2 ? (u32)2 : (ty <= (u32)RA64_TLSLE_MOVW_TPREL_G1_NC ? (u32)1 : (u32)0);
                u32 imm = g == (u32)2 ? (u32)0 : ((v >> ((u32)16 * g)) & (u32)$FFFF);
                w = (w & ~((u32)$FFFF << (u32)5)) | (imm << (u32)5);
                }
            else if (ty == (u32)RA64_TLSLE_ADD_TPREL_HI12)
                w = (w & ~((u32)$FFF << (u32)10)) | (((v >> (u32)12) & (u32)$FFF) << (u32)10);
            else if (ty == (u32)RA64_TLSLE_ADD_TPREL_LO12 || ty == (u32)RA64_TLSLE_ADD_TPREL_LO12_NC)
                w = (w & ~((u32)$FFF << (u32)10)) | ((v & (u32)$FFF) << (u32)10);
            else
                {
                // LDST8..LDST64 (552..559) and LDST128 (570, 571): the low
                // 12 bits scaled by the access size.
                u32 sc = ty >= (u32)570 ? (u32)4 : (ty - (u32)RA64_TLSLE_LDST8_TPREL_LO12) / (u32)2;
                if (ty > (u32)559 && ty < (u32)570)
                    {
                    fail(String.withCString("unhandled aarch64 thread-local relocation ").appending(Number.withU32(ty).description()));
                    return;
                    }
                w = (w & ~((u32)$FFF << (u32)10)) | (((v & (u32)$FFF) >> sc) << (u32)10);
                }
            ElfLinkArm64.wrw(mtext, o, w);
            }
        for (u32 i = (u32)0; i < _tlsAbs.count(); i = i + (u32)1)
            {
            ElfReloc* r = (ElfReloc*)_tlsAbs.get(i);
            Arm64Fixup* f = Arm64Fixup.make(t0 + r.off(), (u32)FIXUP_POINTER64, (String*)_tlsAbsSyms.get(i), (u32)0);
            f.setAddend((i32)r.addend());
            mfix.add((Object*)f);
            }
        Array* p = new Array();
        p.add((Object*)Number.withU32(t0));
        p.add((Object*)Number.withU32(_tls.length()));
        p.add((Object*)Number.withU32(_tlsAlign));
        ElfTlsPending.setPending(p);
        }
    }
