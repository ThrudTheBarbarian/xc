// MachOObject.xc — a BARE arm64 MH_OBJECT (or an archive member), read into
// the shape the linker merges: one __text blob, one data blob concatenating
// every __DATA / __TEXT-literal section, the symbol table with each entry
// classified (undefined / text / data), and the relocations of both blobs.
//
// The mirror of XTMachOWriter's objectAtPath: / objectsInArchive: /
// parseObject: (bug 138: the shipped driver could not consume an object at
// all — a `.o` on its line was parsed as source, and `-Xlinker x.o` became an
// LC_LOAD_DYLIB). Same blob layout, same alignment rules, same section
// classification, so an object the reference emitted and one clang emitted
// arrive in this linker in exactly the shape they arrive in that one.

#import "Foundation.xc"
#import <ArArchive>

#import "MachOObjectDefs.xc"

// One symbol-table entry, PARALLEL to the object's nlist order so a
// relocation's r_symbolnum indexes it. where: 0 undefined, 1 text, 2 data.
class MachOSymDef
    {
    String* _name;
    bool _ext;
    u32 _where;
    u32 _off;
    void init(void)
        {
        _ext = false;
        _where = (u32)0;
        _off = (u32)0;
        }
    String* name(void)
        {
        return _name;
        }
    bool ext(void)
        {
        return _ext;
        }
    u32 where(void)
        {
        return _where;
        }
    u32 off(void)
        {
        return _off;
        }
    void set(String* n, bool e, u32 w, u32 o)
        {
        _name = n;
        _ext = e;
        _where = w;
        _off = o;
        }
    }

    // One relocation entry, fields straight out of relocation_info.
    class MachOReloc
    {
    u32 _off; // r_address — blob-relative for data relocs
    u32 _symnum;
    u32 _pcrel;
    u32 _len;
    u32 _ext;
    u32 _type;
    void init(void)
        {
        }
    u32 off(void)
        {
        return _off;
        }
    u32 symnum(void)
        {
        return _symnum;
        }
    u32 pcrel(void)
        {
        return _pcrel;
        }
    u32 len(void)
        {
        return _len;
        }
    u32 ext(void)
        {
        return _ext;
        }
    u32 type(void)
        {
        return _type;
        }
    void set(u32 o, u32 info)
        {
        _off = o;
        _symnum = info & (u32)$FFFFFF;
        _pcrel = (info >> (u32)24) & (u32)1;
        _len = (info >> (u32)25) & (u32)3;
        _ext = (info >> (u32)27) & (u32)1;
        _type = (info >> (u32)28) & (u32)$F;
        }
    }

    // A run of ObjC metadata inside a data blob (bug 069): where an `__objc_*`
    // section landed, with the segment and flags its object gave it. The reader
    // records them in OBJECT-blob coordinates; the merge rebases them to the
    // image; the repartition regroups them; the writer turns each group into a
    // section header so the runtime can find its metadata by section identity.
    class MachOObjcRange
    {
    String* _name;
    String* _seg;
    u32 _flags;
    u32 _off;
    u32 _size;
    void init(void)
        {
        _flags = (u32)0;
        _off = (u32)0;
        _size = (u32)0;
        }
    String* name(void)
        {
        return _name;
        }
    String* seg(void)
        {
        return _seg;
        }
    u32 flags(void)
        {
        return _flags;
        }
    u32 off(void)
        {
        return _off;
        }
    u32 size(void)
        {
        return _size;
        }
    void setOff(u32 o)
        {
        _off = o;
        }
    static MachOObjcRange* with(String* n, String* sg, u32 fl, u32 o, u32 sz)
        {
        MachOObjcRange* r = new MachOObjcRange();
        r._name = n;
        r._seg = sg;
        r._flags = fl;
        r._off = o;
        r._size = sz;
        return r;
        }
    }

    class MachOSectHdr
    {
    String* _name;
    String* _seg;
    u64 _addr;
    u32 _size;
    u32 _foff;
    u32 _reloff;
    u32 _nreloc;
    u32 _flags;
    u32 _align;   // log2
    void init(void)
        {
        }
    }

    // One __compact_unwind entry of an object: its function by text offset,
    // the personality by symbol (its nlist index + 1, 0 for none) and the
    // LSDA by blob offset (+ 1, 0 for none). The link names both, and the
    // writer builds __unwind_info from them, as ld64 does.
    class MachOUnwindRec
    {
    u32 _fn;
    u32 _len;
    u32 _enc;
    u32 _pers;
    u32 _lsda;
    String* _persSym;   // the link's: the personality's pointer slot
    String* _lsdaSym;   // the link's: the LSDA, as a data symbol
    u32 _fde;           // a DWARF-mode entry's FDE in the image's list, plus one (0: none)

    void init(void)
        {
        }
    u32 fde(void) { return _fde; }
    void setFde(u32 f) { _fde = f; }
    void setEnc(u32 e) { _enc = e; }
    u32 fn(void) { return _fn; }
    u32 len(void) { return _len; }
    u32 enc(void) { return _enc; }
    u32 pers(void) { return _pers; }
    u32 lsda(void) { return _lsda; }
    String* persSym(void) { return _persSym; }
    String* lsdaSym(void) { return _lsdaSym; }
    void setFn(u32 f) { _fn = f; }
    void setPersSym(String* s) { _persSym = s; }
    void setLsdaSym(String* s) { _lsdaSym = s; }
    static MachOUnwindRec* with(u32 fn, u32 len, u32 enc, u32 pers, u32 lsda)
        {
        MachOUnwindRec* r = new MachOUnwindRec();
        r._fn = fn;
        r._len = len;
        r._enc = enc;
        r._pers = pers;
        r._lsda = lsda;
        return r;
        }
    }

// C and C++ input (the driver sets it): the link merges the objects' FDEs
// into the image's __eh_frame. Off, an image is as it always was, whatever
// its objects carry (an xc program linking a clang object stays byte for byte).
bool gMachOEhMerge;
void machoSetEhMerge(bool on) { gMachOEhMerge = on; }
bool machoEhMerge(void) { return gMachOEhMerge; }

    // One FDE of an object's __eh_frame: its function by text offset, and the
    // call-frame rules of it and of its CIE (augmentation "zR" only: a CIE
    // naming a personality or an LSDA is left out).
    class MachOFde
    {
    u32 _fn;
    u32 _len;
    u32 _codeAlign;
    i64 _dataAlign;
    u32 _ra;
    Data* _cieIns;   // the CIE's initial instructions
    Data* _ins;      // the FDE's instructions
    u32 _objOff;     // its offset in its object's __eh_frame (what a DWARF-mode entry names)
    u32 _pers;       // its CIE's personality (zPLR): nlist index + 1, 0 for none
    u32 _lsda;       // its LSDA: blob offset + 1, 0 for none
    String* _persSym; // the link's: the personality's pointer slot
    String* _lsdaSym; // the link's: the LSDA, as a data symbol

    void init(void)
        {
        }
    u32 objOff(void) { return _objOff; }
    u32 fn(void) { return _fn; }
    u32 len(void) { return _len; }
    u32 codeAlign(void) { return _codeAlign; }
    i64 dataAlign(void) { return _dataAlign; }
    u32 ra(void) { return _ra; }
    Data* cieIns(void) { return _cieIns; }
    Data* ins(void) { return _ins; }
    u32 pers(void) { return _pers; }
    u32 lsda(void) { return _lsda; }
    String* persSym(void) { return _persSym; }
    String* lsdaSym(void) { return _lsdaSym; }
    void setPersSym(String* s) { _persSym = s; }
    void setLsdaSym(String* s) { _lsdaSym = s; }
    MachOFde* moved(u32 by)
        {
        MachOFde* f = new MachOFde();
        f._pers = _pers;
        f._lsda = _lsda;
        f._persSym = _persSym;
        f._lsdaSym = _lsdaSym;
        f._fn = _fn + by;
        f._len = _len;
        f._codeAlign = _codeAlign;
        f._dataAlign = _dataAlign;
        f._ra = _ra;
        f._cieIns = _cieIns;
        f._ins = _ins;
        f._objOff = _objOff;
        return f;
        }
    }

    // The merged image's FDEs (MachOFde@, functions at image text offsets),
    // from the link to the writer; 0 when no object had any.
    // A reading position in a Data, for LEB128 and byte fields.
    class LebCursor
    {
    Data* _d;
    u32 _at;

    void init(void)
        {
        }
    static LebCursor* at(Data* d, u32 at)
        {
        LebCursor* c = new LebCursor();
        c._d = d;
        c._at = at;
        return c;
        }
    u32 where(void) { return _at; }
    u32 u8v(void)
        {
        u32 v = (u32)_d.byteAt(_at);
        _at = _at + (u32)1;
        return v;
        }
    u64 uleb(void)
        {
        u64 v = (u64)0;
        u32 shift = (u32)0;
        for (u32 g = (u32)0; g < (u32)10; g = g + (u32)1)
            {
            u32 byte = self.u8v();
            v = v | ((u64)(byte & (u32)$7F) << (u64)shift);
            shift = shift + (u32)7;
            if ((byte & (u32)$80) == (u32)0)
                break;
            }
        return v;
        }
    i64 sleb(void)
        {
        i64 v = (i64)0;
        u32 shift = (u32)0;
        u32 byte = (u32)0;
        for (u32 g = (u32)0; g < (u32)10; g = g + (u32)1)
            {
            byte = self.u8v();
            v = v | ((i64)(byte & (u32)$7F) << (i64)shift);
            shift = shift + (u32)7;
            if ((byte & (u32)$80) == (u32)0)
                break;
            }
        if (shift < (u32)64 && (byte & (u32)$40) != (u32)0)
            v = v | ((i64)-1 << (i64)shift);
        return v;
        }
    }

    class MachOFdes
    {
    static Array* _pending;

    void init(void)
        {
        }
    static Array* pending(void) { return _pending; }
    static void setPending(Array* a) { _pending = a; }
    }

    // The merged image's unwind entries, from the link to the writer (as
    // DwarfWriter.pending carries -g's tables): 0 when no object had any.
    class MachOUnwind
    {
    static Array* _pending;

    void init(void)
        {
        }
    static Array* pending(void) { return _pending; }
    static void setPending(Array* a) { _pending = a; }
    }

    class MachOObject
    {
    Data* _text;
    Data* _data;
    Map* _symbols;      // EXTERNAL text definitions: name -> Number(offset in text)
    Map* _dataSyms;     // EXTERNAL data definitions: name -> Number(offset in blob)
    Array* _symnames;   // String@, nlist order
    Array* _symdefs;    // MachOSymDef@, nlist order
    Array* _relocs;     // MachOReloc@ against __text
    Array* _dataRelocs; // MachOReloc@ against the data blob (blob-relative)
    Data* _modInit;       // the load-time constructor lists, one after another
    Array* _modInitRelocs; // MachOReloc@ against _modInit
    Array* _objcRanges; // MachOObjcRange@
    Map* _commons;      // common (tentative) NAME -> Number(size), for bug 177
    u32 _dataPageMask;  // the largest section alignment (16 bytes and more) in the blob, less one; 0 when none
    Array* _unwind;     // MachOUnwindRec@, from __LD,__compact_unwind
    Array* _fdes;       // MachOFde@, from __TEXT,__eh_frame
    Array* _symvals;    // Number@ (i64), each symbol's n_value, nlist order
    Array* _linkerOpts; // Array@ of String@: each LC_LINKER_OPTION's arguments
    bool _ok;

    void init(void)
        {
        _text = new Data();
        _data = new Data();
        _symbols = new Map();
        _dataSyms = new Map();
        _symnames = new Array();
        _symdefs = new Array();
        _relocs = new Array();
        _dataRelocs = new Array();
        _modInit = new Data();
        _modInitRelocs = new Array();
        _objcRanges = new Array();
        _commons = new Map();
        _dataPageMask = (u32)0;
        _unwind = new Array();
        _linkerOpts = new Array();
        _fdes = new Array();
        _symvals = new Array();
        _ok = false;
        }

    Array* linkerOpts(void) { return _linkerOpts; }
    Array* fdes(void) { return _fdes; }

    Array* unwind(void)
        {
        return _unwind;
        }

    u32 dataPageMask(void)
        {
        return _dataPageMask;
        }

    bool ok(void)
        {
        return _ok;
        }
    Data* text(void)
        {
        return _text;
        }
    Data* data(void)
        {
        return _data;
        }
    Map* symbols(void)
        {
        return _symbols;
        }
    Map* dataSyms(void)
        {
        return _dataSyms;
        }
    Array* symnames(void)
        {
        return _symnames;
        }
    Array* symdefs(void)
        {
        return _symdefs;
        }
    Array* relocs(void)
        {
        return _relocs;
        }
    Data* modInit(void)
        {
        return _modInit;
        }

    Array* modInitRelocs(void)
        {
        return _modInitRelocs;
        }

    Array* dataRelocs(void)
        {
        return _dataRelocs;
        }
    Array* objcRanges(void)
        {
        return _objcRanges;
        }
    Map* commons(void)
        {
        return _commons;
        }

    // A bare MH_OBJECT file, or nothing.
    static MachOObject* atPath(String* path)
        {
        Data* d = Files.readData(path);
        if (d == (Data*)0 || d.length() < (u32)32)
            return (MachOObject*)0;
        if (MachOObject.rd32(d, (u32)0) != (u32)MACHO_MAGIC_64)
            return (MachOObject*)0;
        MachOObject* o = MachOObject.parse(d, (u32)0, d.length());
        return o.ok() ? o : (MachOObject*)0;
        }

    // Every MH_OBJECT member of a `!<arch>` archive, in archive order. The
    // symbol index (`__.SYMDEF`) and anything that is not an object are
    // skipped — a real archive carries those.
    // A universal file's arm64 slice (cputype ARM64, subtype ALL: not
    // arm64e), or the file itself when it is not universal; 0 when it has
    // no such slice. The fat header is big-endian.
    static Data* arm64Slice(Data* d)
        {
        if (d == (Data*)0 || d.length() < (u32)8 || MachOObject.rd32be(d, (u32)0) != (u32)$CAFEBABE)
            return d;
        u32 n = MachOObject.rd32be(d, (u32)4);
        for (u32 i = (u32)0; i < n && (u32)8 + (i + (u32)1) * (u32)20 <= d.length(); i = i + (u32)1)
            {
            u32 e = (u32)8 + i * (u32)20;
            if (MachOObject.rd32be(d, e) != (u32)$0100000C || (MachOObject.rd32be(d, e + (u32)4) & (u32)$00FFFFFF) != (u32)0)
                continue;
            u32 off = MachOObject.rd32be(d, e + (u32)8);
            u32 sz = MachOObject.rd32be(d, e + (u32)12);
            if (off + sz > d.length())
                return (Data*)0;
            return d.subdata(off, sz);
            }
        return (Data*)0;
        }

    static u32 rd32be(Data* b, u32 o)
        {
        return ((u32)b.byteAt(o) << (u32)24) | ((u32)b.byteAt(o + (u32)1) << (u32)16)
             | ((u32)b.byteAt(o + (u32)2) << (u32)8) | (u32)b.byteAt(o + (u32)3);
        }

    static Array* inArchive(String* path)
        {
        Data* whole = MachOObject.arm64Slice(Files.readData(path));
        Array* ms = whole != (Data*)0 ? ArArchive.members(whole) : (Array*)0;
        if (ms == (Array*)0)
            return (Array*)0;
        Array* out = new Array();
        for (u32 i = (u32)0; i < ms.count(); i = i + (u32)1)
            {
            ArMember* m = (ArMember*)ms.get(i);
            Data* md = m.data();
            if (md == (Data*)0 || md.length() < (u32)32)
                continue;
            if (MachOObject.rd32(md, (u32)0) != (u32)MACHO_MAGIC_64)
                continue;
            MachOObject* o = MachOObject.parse(md, (u32)0, md.length());
            if (o.ok())
                out.add((Object*)o);
            }
        return out;
        }

    // Parse one MH_OBJECT at `base`. Mirrors parseObject: in the reference —
    // the blob layout it produces is what the merge's byte positions depend on.
    static MachOObject* parse(Data* b, u32 base, u32 len)
        {
        MachOObject* o = new MachOObject();
        if (MachOObject.rd32(b, base + (u32)12) != (u32)1)
            return o; // MH_OBJECT
        u32 ncmds = MachOObject.rd32(b, base + (u32)16);
        u32 symoff = (u32)0;
        u32 nsyms = (u32)0;
        u32 stroff = (u32)0;
        Array* sects = new Array(); // 1-based like n_sect
        sects.add((Object*)new MachOSectHdr());
        u32 p = base + (u32)32;
        for (u32 i = (u32)0; i < ncmds; i = i + (u32)1)
            {
            u32 cmd = MachOObject.rd32(b, p);
            u32 csz = MachOObject.rd32(b, p + (u32)4);
            if (cmd == (u32)MACHO_LC_SEG64)
                {
                u32 nsects = MachOObject.rd32(b, p + (u32)64);
                u32 so = p + (u32)72;
                for (u32 s = (u32)0; s < nsects; s = s + (u32)1)
                    {
                    MachOSectHdr* h = new MachOSectHdr();
                    h._name = MachOObject.fixed(b, so, (u32)16);
                    h._seg = MachOObject.fixed(b, so + (u32)16, (u32)16);
                    h._addr = MachOObject.rd64(b, so + (u32)32);
                    h._size = (u32)MachOObject.rd64(b, so + (u32)40);
                    h._foff = base + MachOObject.rd32(b, so + (u32)48);
                    h._reloff = base + MachOObject.rd32(b, so + (u32)56);
                    h._nreloc = MachOObject.rd32(b, so + (u32)60);
                    h._align = MachOObject.rd32(b, so + (u32)52);
                    h._flags = MachOObject.rd32(b, so + (u32)64);
                    sects.add((Object*)h);
                    so = so + (u32)80;
                    }
                }
            else if (cmd == (u32)$2D)
                {
                // LC_LINKER_OPTION: what the object asks the link for, as
                // arguments (`-framework Metal`, `-lc++`), each group one entry.
                u32 cnt = MachOObject.rd32(b, p + (u32)8);
                Array* grp = new Array();
                u32 q = p + (u32)12;
                for (u32 k = (u32)0; k < cnt && q < p + csz; k = k + (u32)1)
                    {
                    String* a = MachOObject.str(b, q);
                    grp.add((Object*)a);
                    q = q + a.byteLength() + (u32)1;
                    }
                o._linkerOpts.add((Object*)grp);
                }
            else if (cmd == (u32)MACHO_LC_SYMTAB)
                {
                symoff = MachOObject.rd32(b, p + (u32)8);
                nsyms = MachOObject.rd32(b, p + (u32)12);
                stroff = MachOObject.rd32(b, p + (u32)16);
                }
            p = p + csz;
            }
        u32 textIdx = (u32)0;
        for (u32 i = (u32)1; i < sects.count(); i = i + (u32)1)
            if (((MachOSectHdr*)sects.get(i))._name.equals(String.withCString("__text")))
                {
                textIdx = i;
                break;
                }
        if (textIdx == (u32)0)
            return o;
        MachOSectHdr* ts = (MachOSectHdr*)sects.get(textIdx);
        MachOObject.copyInto(o._text, b, ts._foff, ts._size);
        // Every other code section of __TEXT (S_ATTR_PURE_INSTRUCTIONS, a
        // regular section: clang's __StaticInit for C++ global constructors,
        // __text_* from hot/cold splitting) after __text, at its alignment.
        Map* codeOff = new Map(); // sect index -> Number(offset in text + 1)
        codeOff.set((Hashable*)Number.withU32(textIdx), (Object*)Number.withU32((u32)1));
        Array* codeIdx = new Array();
        codeIdx.add((Object*)Number.withU32(textIdx));
        for (u32 i = (u32)1; i < sects.count(); i = i + (u32)1)
            {
            MachOSectHdr* cs = (MachOSectHdr*)sects.get(i);
            if (i == textIdx || !cs._seg.equals(String.withCString("__TEXT")) || (cs._flags & (u32)$80000000) == (u32)0
                || (cs._flags & (u32)$FF) != (u32)0)
                continue;
            u32 am = cs._align >= (u32)2 && cs._align <= (u32)12 ? ((u32)1 << cs._align) - (u32)1 : (u32)3;
            while ((o._text.length() & am) != (u32)0)
                o._text.appendByte((u8)0);
            codeOff.set((Hashable*)Number.withU32(i), (Object*)Number.withU32(o._text.length() + (u32)1));
            codeIdx.add((Object*)Number.withU32(i));
            MachOObject.copyInto(o._text, b, cs._foff, cs._size);
            }

        // The data blob: every __DATA / __DATA_CONST section and every __TEXT
        // literal pool (by section TYPE — clang parks float constants in
        // __literal4/8/16 and addresses them through private labels), each
        // at 8 (16 for 16-byte literals) relative to the blob start.
        Map* blobOff = new Map(); // sect index -> Number(off + 1)
        Array* dataSectIdx = new Array();
        Array* modSectIdx = new Array();
        for (u32 i = (u32)1; i < sects.count(); i = i + (u32)1)
            {
            if (codeOff.get((Hashable*)Number.withU32(i)) != (Object*)0)
                continue;
            MachOSectHdr* s = (MachOSectHdr*)sects.get(i);
            u32 stype = s._flags & (u32)$FF;
            bool isText = s._seg.equals(String.withCString("__TEXT"));
            bool textLiteral = isText && (stype == (u32)2 || stype == (u32)3 || stype == (u32)4 || stype == (u32)$E || stype == (u32)5 || s._name.equals(String.withCString("__const")) || s._name.equals(String.withCString("__cstring"))
                                         || s._name.equals(String.withCString("__gcc_except_tab")));
            bool dataLike = s._seg.equals(String.withCString("__DATA")) || s._seg.equals(String.withCString("__DATA_CONST")) || textLiteral;
            if (!dataLike)
                continue; // __compact_unwind / __LD / debug
            // A load-time constructor list (S_MOD_INIT_FUNC_POINTERS) is not
            // data: merged into the blob it would never run. It goes to the
            // image's own constructor list instead (_modInit below).
            if (stype == (u32)9)
                {
                modSectIdx.add((Object*)Number.withU32(i));
                continue;
                }
            u32 alignTo = stype == (u32)$E ? (u32)15 : (u32)7;
            // A section's own alignment from 16 bytes up is kept, and one above
            // 16 starts the blob on it. clang lays out its half's data to that
            // alignment and relies on it: at -O2 it stores a 16-byte array with
            // one `str q0, [x, _g@PAGEOFF]`, which needs the array 16-aligned,
            // and the blob packed every section on 8 (Csmith seed 3652). A page
            // (4 KB and more: a gpu-globals array) is the largest case. As the
            // reference.
            if (s._align >= (u32)4 && s._align <= (u32)16)
                {
                alignTo = ((u32)1 << s._align) - (u32)1;
                if (alignTo > o._dataPageMask)
                    o._dataPageMask = alignTo;
                }
            while ((o._data.length() & alignTo) != (u32)0)
                o._data.appendByte((u8)0);
            blobOff.set((Hashable*)Number.withU32(i), (Object*)Number.withU32(o._data.length() + (u32)1));
            dataSectIdx.add((Object*)Number.withU32(i));
            if (s._name.hasPrefix(String.withCString("__objc_")))
                o._objcRanges.add((Object*)MachOObjcRange.with(s._name, s._seg, s._flags,
                                                               o._data.length(), s._size));
            // Thread-local storage keeps its sections too: the descriptors
            // (S_THREAD_LOCAL_VARIABLES) dyld initialises, and the per-thread
            // template. The template's zero-fill part joins its initialised
            // part as one S_THREAD_LOCAL_REGULAR section (its zeros are in
            // the blob already), so a variable's offset in the template is
            // its offset in that one section.
            if (stype == (u32)$13)
                o._objcRanges.add((Object*)MachOObjcRange.with(String.withCString("__thread_vars"), String.withCString("__DATA"),
                                                               (u32)$13, o._data.length(), s._size));
            if (stype == (u32)$11 || stype == (u32)$12)
                o._objcRanges.add((Object*)MachOObjcRange.with(String.withCString("__thread_data"), String.withCString("__DATA"),
                                                               (u32)$11, o._data.length(), s._size));
            if (stype == (u32)1 || stype == (u32)$C || stype == (u32)$12)
                MachOObject.zeros(o._data, s._size); // zero-fill
            else
                MachOObject.copyInto(o._data, b, s._foff, s._size);
            }

        // Common (tentative) symbols get zero-filled blob space of their own:
        // N_UNDF|N_EXT, n_sect 0, n_value = the SIZE, alignment in n_desc.
        Map* commonOff = new Map(); // name -> Number(off + 1)
        for (u32 i = (u32)0; i < nsyms; i = i + (u32)1)
            {
            u32 e = base + symoff + i * (u32)16;
            u32 type = (u32)b.byteAt(e + (u32)4);
            u32 sect = (u32)b.byteAt(e + (u32)5);
            u32 desc = (u32)b.byteAt(e + (u32)6) | ((u32)b.byteAt(e + (u32)7) << (u32)8);
            u64 val = MachOObject.rd64(b, e + (u32)8);
            if ((type & (u32)$E) != (u32)0 || (type & (u32)1) == (u32)0 || sect != (u32)0 || val == (u64)0)
                continue;
            String* n = MachOObject.str(b, base + stroff + MachOObject.rd32(b, e));
            if (n.byteLength() == (u32)0 || commonOff.get((Hashable*)n) != (Object*)0)
                continue;
            u32 align = (desc >> (u32)8) & (u32)$F;
            u32 amask = ((u32)1 << (align != (u32)0 ? align : (u32)3)) - (u32)1;
            if (amask < (u32)7)
                amask = (u32)7;
            if (amask >= (u32)4095 && amask > o._dataPageMask)
                o._dataPageMask = amask;
            while ((o._data.length() & amask) != (u32)0)
                o._data.appendByte((u8)0);
            commonOff.set((Hashable*)n, (Object*)Number.withU32(o._data.length() + (u32)1));
            o._commons.set((Hashable*)n, (Object*)Number.withU32((u32)val)); // bug 177
            MachOObject.zeros(o._data, (u32)val);
            }

        // Every symbol, classified. Externals also join the two maps the
        // archive pull keys off.
        for (u32 i = (u32)0; i < nsyms; i = i + (u32)1)
            {
            u32 e = base + symoff + i * (u32)16;
            u32 strx = MachOObject.rd32(b, e);
            u32 type = (u32)b.byteAt(e + (u32)4);
            u32 sect = (u32)b.byteAt(e + (u32)5);
            u64 val = MachOObject.rd64(b, e + (u32)8);
            String* n = MachOObject.str(b, base + stroff + strx);
            u32 where = (u32)0;
            u32 off = (u32)0;
            bool ext = (type & (u32)1) != (u32)0;
            // N_SECT
            if ((type & (u32)$E) == (u32)$E)
                {
                Object* co = codeOff.get((Hashable*)Number.withU32(sect));
                if (co != (Object*)0)
                    {
                    where = (u32)1;
                    off = ((Number*)co).asU32() - (u32)1 + (u32)(val - ((MachOSectHdr*)sects.get(sect))._addr);
                    }
                else
                    {
                    Object* bo = blobOff.get((Hashable*)Number.withU32(sect));
                    if (bo != (Object*)0)
                        {
                        MachOSectHdr* sh = (MachOSectHdr*)sects.get(sect);
                        where = (u32)2;
                        off = (((Number*)bo).asU32() - (u32)1) + (u32)(val - sh._addr);
                        }
                    }
                }
            else
                {
                Object* co = commonOff.get((Hashable*)n);
                if (co != (Object*)0)
                    {
                    where = (u32)2;
                    off = ((Number*)co).asU32() - (u32)1;
                    }
                }
            MachOSymDef* sd = new MachOSymDef();
            sd.set(n, ext, where, off);
            o._symvals.add((Object*)Number.withI64((i64)val));
            o._symnames.add((Object*)n);
            o._symdefs.add((Object*)sd);
            if (n.byteLength() > (u32)0 && ext && where == (u32)1)
                o._symbols.set((Hashable*)n, (Object*)Number.withU32(off));
            else if (n.byteLength() > (u32)0 && ext && where == (u32)2)
                o._dataSyms.set((Hashable*)n, (Object*)Number.withU32(off));
            }

        // __text relocations, then each data section's, the latter rebased
        // from section-relative to blob-relative.
        for (u32 c = (u32)0; c < codeIdx.count(); c = c + (u32)1)
            {
            u32 ci = ((Number*)codeIdx.get(c)).asU32();
            MachOSectHdr* cs = (MachOSectHdr*)sects.get(ci);
            u32 cb = ((Number*)codeOff.get((Hashable*)Number.withU32(ci))).asU32() - (u32)1;
            for (u32 i = (u32)0; i < cs._nreloc; i = i + (u32)1)
                {
                u32 r = cs._reloff + i * (u32)8;
                MachOReloc* rl = new MachOReloc();
                rl.set(cb + MachOObject.rd32(b, r), MachOObject.rd32(b, r + (u32)4));
                o._relocs.add((Object*)rl);
                }
            }
        for (u32 k = (u32)0; k < dataSectIdx.count(); k = k + (u32)1)
            {
            u32 si = ((Number*)dataSectIdx.get(k)).asU32();
            MachOSectHdr* s = (MachOSectHdr*)sects.get(si);
            u32 bo = ((Number*)blobOff.get((Hashable*)Number.withU32(si))).asU32() - (u32)1;
            for (u32 i = (u32)0; i < s._nreloc; i = i + (u32)1)
                {
                u32 r = s._reloff + i * (u32)8;
                MachOReloc* rl = new MachOReloc();
                rl.set(bo + MachOObject.rd32(b, r), MachOObject.rd32(b, r + (u32)4));
                o._dataRelocs.add((Object*)rl);
                }
            }
        // The constructor lists, 8-aligned one after another, their
        // relocations relative to that run.
        for (u32 k = (u32)0; k < modSectIdx.count(); k = k + (u32)1)
            {
            MachOSectHdr* s = (MachOSectHdr*)sects.get(((Number*)modSectIdx.get(k)).asU32());
            while ((o._modInit.length() & (u32)7) != (u32)0)
                o._modInit.appendByte((u8)0);
            u32 mo = o._modInit.length();
            MachOObject.copyInto(o._modInit, b, s._foff, s._size);
            for (u32 i = (u32)0; i < s._nreloc; i = i + (u32)1)
                {
                u32 r = s._reloff + i * (u32)8;
                MachOReloc* rl = new MachOReloc();
                rl.set(mo + MachOObject.rd32(b, r), MachOObject.rd32(b, r + (u32)4));
                o._modInitRelocs.add((Object*)rl);
                }
            }
        // __compact_unwind: 32-byte entries (function, length, encoding,
        // personality, LSDA), the pointers by relocation, each holding its
        // addend (a section-relative one the address itself).
        for (u32 si = (u32)1; si < sects.count(); si = si + (u32)1)
            {
            MachOSectHdr* cs = (MachOSectHdr*)sects.get(si);
            if (!cs._name.equals(String.withCString("__compact_unwind")))
                continue;
            Map* at = new Map(); // entry offset -> MachOReloc
            for (u32 i = (u32)0; i < cs._nreloc; i = i + (u32)1)
                {
                u32 r = cs._reloff + i * (u32)8;
                MachOReloc* rl = new MachOReloc();
                rl.set(MachOObject.rd32(b, r), MachOObject.rd32(b, r + (u32)4));
                at.set((Hashable*)Number.withU32(rl.off()), (Object*)rl);
                }
            for (u32 e = (u32)0; e + (u32)32 <= cs._size; e = e + (u32)32)
                {
                u32 fe = cs._foff + e;
                MachOReloc* fr = (MachOReloc*)at.get((Hashable*)Number.withU32(e));
                if (fr == (MachOReloc*)0)
                    continue;
                u64 fv = MachOObject.rd64(b, fe);
                u32 fn = (u32)0;
                Object* fco = fr.ext() == (u32)0 ? codeOff.get((Hashable*)Number.withU32(fr.symnum())) : (Object*)0;
                if (fco != (Object*)0)
                    fn = ((Number*)fco).asU32() - (u32)1 + (u32)(fv - ((MachOSectHdr*)sects.get(fr.symnum()))._addr);
                else if (fr.ext() != (u32)0 && fr.symnum() < o._symdefs.count()
                         && ((MachOSymDef*)o._symdefs.get(fr.symnum())).where() == (u32)1)
                    fn = ((MachOSymDef*)o._symdefs.get(fr.symnum())).off() + (u32)fv;
                else
                    continue;
                u32 len = MachOObject.rd32(b, fe + (u32)8);
                u32 enc = MachOObject.rd32(b, fe + (u32)12);
                u32 pers = (u32)0;
                MachOReloc* pr = (MachOReloc*)at.get((Hashable*)Number.withU32(e + (u32)16));
                if (pr != (MachOReloc*)0 && pr.ext() != (u32)0)
                    pers = pr.symnum() + (u32)1;
                u32 lsda = (u32)0;
                MachOReloc* lr = (MachOReloc*)at.get((Hashable*)Number.withU32(e + (u32)24));
                if (lr != (MachOReloc*)0)
                    {
                    u64 lv = MachOObject.rd64(b, fe + (u32)24);
                    if (lr.ext() == (u32)0)
                        {
                        Object* bo = blobOff.get((Hashable*)Number.withU32(lr.symnum()));
                        if (bo != (Object*)0)
                            lsda = ((Number*)bo).asU32() + (u32)(lv - ((MachOSectHdr*)sects.get(lr.symnum()))._addr);
                        }
                    else if (lr.symnum() < o._symdefs.count()
                             && ((MachOSymDef*)o._symdefs.get(lr.symnum())).where() == (u32)2)
                        lsda = ((MachOSymDef*)o._symdefs.get(lr.symnum())).off() + (u32)lv + (u32)1;
                    }
                o._unwind.add((Object*)MachOUnwindRec.with(fn, len, enc, pers, lsda));
                }
            }
        // __eh_frame: each FDE of a "zR" CIE whose address resolves into the
        // object's code without a relocation (xcc's, pc-relative in the
        // object's own addresses), for the image's __eh_frame.
        for (u32 si = (u32)1; si < sects.count(); si = si + (u32)1)
            {
            MachOSectHdr* es = (MachOSectHdr*)sects.get(si);
            // With relocations too (a `clang -r` object): the addresses are
            // still written pc-relative in the object's own addresses; an
            // FDE whose address does not resolve into code is left out.
            if (!es._name.equals(String.withCString("__eh_frame")))
                continue;
            // `clang -r` writes an FDE's address against a global function as a
            // SUBTRACTOR / UNSIGNED pair, the UNSIGNED naming the function's
            // symbol: by field offset, that symbol's text offset.
            // A field with a SUBTRACTOR (A) / UNSIGNED (B) pair holds
            // B - A + its stored value (both symbols' object addresses):
            // by field offset, B - A.
            Map* gotAt = new Map();  // field offset -> Number(symbol index): ARM64_RELOC_POINTER_TO_GOT
            Map* subSym = new Map(); // field offset -> Number(A's address)
            Map* pairAt = new Map(); // field offset -> Number(B - A, as i64)
            for (u32 i = (u32)0; i < es._nreloc; i = i + (u32)1)
                {
                u32 r = es._reloff + i * (u32)8;
                MachOReloc* rl = new MachOReloc();
                rl.set(MachOObject.rd32(b, r), MachOObject.rd32(b, r + (u32)4));
                if (rl.ext() == (u32)0 || rl.symnum() >= o._symvals.count())
                    continue;
                i64 sv = ((Number*)o._symvals.get(rl.symnum())).asI64();
                if (rl.type() == (u32)7)
                    gotAt.set((Hashable*)Number.withU32(rl.off()), (Object*)Number.withU32(rl.symnum()));
                if (rl.type() == (u32)1)
                    subSym.set((Hashable*)Number.withU32(rl.off()), (Object*)Number.withI64(sv));
                else if (rl.type() == (u32)0)
                    {
                    Number* a = (Number*)subSym.get((Hashable*)Number.withU32(rl.off()));
                    if (a != (Number*)0)
                        pairAt.set((Hashable*)Number.withU32(rl.off()), (Object*)Number.withI64(sv - a.asI64()));
                    }
                }
            Map* cies = new Map(); // offset -> MachOFde (a template: its CIE's fields), absent when not taken
            Map* encs = new Map(); // offset -> Number(pointer encoding)
            Map* lencs = new Map(); // offset -> Number(LSDA encoding), a zPLR CIE's
            u32 pos = (u32)0;
            while (pos + (u32)8 <= es._size)
                {
                u32 len = MachOObject.rd32(b, es._foff + pos);
                if (len == (u32)0 || len == (u32)$FFFFFFFF || pos + (u32)4 + len > es._size)
                    break;
                u32 id = MachOObject.rd32(b, es._foff + pos + (u32)4);
                u32 end = pos + (u32)4 + len;
                LebCursor* c = LebCursor.at(b, es._foff + pos + (u32)8);
                if (id == (u32)0)
                    {
                    u32 version = c.u8v();
                    String* aug = new String();
                    for (u32 g = (u32)0; g < (u32)16; g = g + (u32)1)
                        {
                        u32 ch = c.u8v();
                        if (ch == (u32)0)
                            break;
                        aug.appendByte((u8)ch);
                        }
                    MachOFde* t = new MachOFde();
                    t._codeAlign = (u32)c.uleb();
                    t._dataAlign = c.sleb();
                    t._ra = version == (u32)1 ? c.u8v() : (u32)c.uleb();
                    bool ok = aug.equals(String.withCString("zR"));
                    u32 enc = (u32)0;
                    if (ok)
                        {
                        c.uleb();          // augmentation data length (1)
                        enc = c.u8v();
                        ok = enc == (u32)$1B || enc == (u32)$10 || enc == (u32)0;
                        }
                    // "zPLR" (C++ handlers: xcc's, clang's): the personality
                    // through its GOT slot (4-byte, its symbol by relocation),
                    // the LSDA's encoding, the addresses'.
                    else if (aug.equals(String.withCString("zPLR")))
                        {
                        c.uleb();
                        u32 penc = c.u8v();
                        u32 pf = c.where() - es._foff;
                        Number* ps = (Number*)gotAt.get((Hashable*)Number.withU32(pf));
                        u32 psz = (penc & (u32)$0F) == (u32)$0B ? (u32)4 : (u32)8;
                        for (u32 q = (u32)0; q < psz; q = q + (u32)1) c.u8v();
                        u32 lenc = c.u8v();
                        enc = c.u8v();
                        ok = ps != (Number*)0 && (penc & (u32)$80) != (u32)0
                             && (lenc == (u32)$10 || lenc == (u32)$1B) && (enc == (u32)$1B || enc == (u32)$10);
                        if (ok)
                            {
                            t._pers = ps.asU32() + (u32)1;
                            lencs.set((Hashable*)Number.withU32(pos), (Object*)Number.withU32(lenc));
                            }
                        }
                    if (ok)
                        {
                        t._cieIns = new Data();
                        for (u32 q = c.where() - es._foff; q < end; q = q + (u32)1)
                            t._cieIns.appendByte(b.byteAt(es._foff + q));
                        cies.set((Hashable*)Number.withU32(pos), (Object*)t);
                        encs.set((Hashable*)Number.withU32(pos), (Object*)Number.withU32(enc));
                        }
                    }
                else
                    {
                    Number* ip = (Number*)pairAt.get((Hashable*)Number.withU32(pos + (u32)4));
                    u32 cieAt = pos + (u32)4 - (ip != (Number*)0 ? (u32)(ip.asI64() + (i64)id) : id);
                    MachOFde* t = (MachOFde*)cies.get((Hashable*)Number.withU32(cieAt));
                    if (t != (MachOFde*)0)
                        {
                        u32 enc = ((Number*)encs.get((Hashable*)Number.withU32(cieAt))).asU32();
                        u32 field = pos + (u32)8;
                        i64 v = (i64)0;
                        u32 range = (u32)0;
                        u32 after = field;
                        if (enc == (u32)$1B)
                            {
                            v = (i64)(i32)MachOObject.rd32(b, es._foff + field);
                            range = MachOObject.rd32(b, es._foff + field + (u32)4);
                            after = field + (u32)8;
                            }
                        else
                            {
                            v = (i64)MachOObject.rd64(b, es._foff + field);
                            range = (u32)MachOObject.rd64(b, es._foff + field + (u32)8);
                            after = field + (u32)16;
                            }
                        Number* pv = (Number*)pairAt.get((Hashable*)Number.withU32(field));
                        if (pv != (Number*)0)
                            v = v + pv.asI64();
                        i64 target = (enc & (u32)$70) == (u32)$10 ? (i64)es._addr + (i64)field + v : v;
                        i64 fn = (i64)-1;
                        for (u32 k = (u32)1; k < sects.count() && fn < (i64)0; k = k + (u32)1)
                            {
                            Object* co = codeOff.get((Hashable*)Number.withU32(k));
                            MachOSectHdr* ks = (MachOSectHdr*)sects.get(k);
                            if (co != (Object*)0 && target >= (i64)ks._addr && target < (i64)ks._addr + (i64)ks._size)
                                fn = (i64)(((Number*)co).asU32() - (u32)1) + (target - (i64)ks._addr);
                            }
                        if (fn >= (i64)0)
                            {
                            LebCursor* fc = LebCursor.at(b, es._foff + after);
                            u32 al = (u32)fc.uleb();   // augmentation data ("z")
                            MachOFde* f = t.moved((u32)0);
                            f._fn = (u32)fn;
                            // Its LSDA (a zPLR CIE's FDE): resolved as the
                            // address is, to the blob offset of what it names.
                            Number* le = (Number*)lencs.get((Hashable*)Number.withU32(cieAt));
                            if (le != (Number*)0 && al > (u32)0)
                                {
                                u32 lf = fc.where() - es._foff;
                                i64 lv = le.asU32() == (u32)$1B ? (i64)(i32)MachOObject.rd32(b, es._foff + lf) : (i64)MachOObject.rd64(b, es._foff + lf);
                                Number* lp = (Number*)pairAt.get((Hashable*)Number.withU32(lf));
                                if (lp != (Number*)0)
                                    lv = lv + lp.asI64();
                                i64 lt = (i64)es._addr + (i64)lf + lv;
                                for (u32 k = (u32)1; k < sects.count(); k = k + (u32)1)
                                    {
                                    Object* bo = blobOff.get((Hashable*)Number.withU32(k));
                                    MachOSectHdr* ks = (MachOSectHdr*)sects.get(k);
                                    if (bo != (Object*)0 && lt >= (i64)ks._addr && lt < (i64)ks._addr + (i64)ks._size)
                                        f._lsda = ((Number*)bo).asU32() + (u32)(lt - (i64)ks._addr);
                                    }
                                }
                            f._objOff = pos;
                            f._len = range;
                            f._ins = new Data();
                            for (u32 q = fc.where() - es._foff + al; q < end; q = q + (u32)1)
                                f._ins.appendByte(b.byteAt(es._foff + q));
                            o._fdes.add((Object*)f);
                            }
                        }
                    }
                pos = end;
                }
            }
        o._ok = true;
        return o;
        }

    // Does this object define any name in `needed` (a Map of name -> 1)?
    // Each undefined symbol the map names takes the name it maps to (as
    // ElfObject.redirectUndefined): a C program's own malloc calls reach the
    // heap's _xc_malloc (CAlloc.xc). Definitions keep their names.
    void redirectUndefined(Map* to)
        {
        for (u32 i = (u32)0; i < _symdefs.count(); i = i + (u32)1)
            {
            MachOSymDef* s = (MachOSymDef*)_symdefs.get(i);
            if (s.where() != (u32)0 || s.name() == (String*)0)
                continue;
            String* n = (String*)to.get((Hashable*)s.name());
            if (n != (String*)0)
                s.set(n, s.ext(), s.where(), s.off());
            }
        }
    bool definesAny(Map* needed)
        {
        Array* ks = _symbols.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            if (needed.get((Hashable*)ks.get(i)) != (Object*)0)
                return true;
        ks = _dataSyms.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            if (needed.get((Hashable*)ks.get(i)) != (Object*)0)
                return true;
        return false;
        }

    // ── byte helpers ─────────────────────────────────────────────────────
    static u32 rd32(Data* d, u32 o)
        {
        return (u32)d.byteAt(o) | ((u32)d.byteAt(o + (u32)1) << (u32)8) | ((u32)d.byteAt(o + (u32)2) << (u32)16) | ((u32)d.byteAt(o + (u32)3) << (u32)24);
        }
    static u64 rd64(Data* d, u32 o)
        {
        u64 v = (u64)0;
        for (u32 i = (u32)0; i < (u32)8; i = i + (u32)1)
            v = v | ((u64)d.byteAt(o + i) << (u64)((u64)8 * (u64)i));
        return v;
        }
    static String* str(Data* d, u32 o)
        {
        String* s = new String();
        for (u32 i = o; i < d.length(); i = i + (u32)1)
            {
            u8 c = d.byteAt(i);
            if (c == (u8)0)
                break;
            s.appendByte(c);
            }
        return s;
        }
    static String* fixed(Data* d, u32 o, u32 n)
        {
        String* s = new String();
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            {
            u8 c = d.byteAt(o + i);
            if (c == (u8)0)
                break;
            s.appendByte(c);
            }
        return s;
        }
    static void copyInto(Data* dst, Data* src, u32 off, u32 n)
        {
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            dst.appendByte(src.byteAt(off + i));
        }
    static void zeros(Data* dst, u32 n)
        {
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            dst.appendByte((u8)0);
        }
    }
