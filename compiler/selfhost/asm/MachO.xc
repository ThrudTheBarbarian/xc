// MachO.xc — serialise a laid-out arm64 image into a Mach-O executable.
// =================================================================
//
// self-hosting M19, a port of `XTMachOWriter`. It takes what the assembler
// produced — text bytes, data bytes, symbol offsets, fixups — and writes a
// complete, ad-hoc-signed MH_EXECUTE with no external toolchain: no clang, no
// system `as`, no `codesign`.
//
// One representation choice runs through the whole file. Every virtual address
// here is VMBASE + a file offset, and VMBASE (0x1_0000_0000) is page-aligned —
// so the port keeps addresses as 32-bit FILE OFFSETS and adds the base only
// when it writes one out. Page deltas subtract, so the base cancels and never
// has to exist as a 64-bit quantity at all. That is what lets a language with
// no 64-bit integer write a 64-bit object format without arithmetic gymnastics.

#import "Foundation.xc"
#import <SortStable>
#import <MachOObject>
#import "MachOObjectDefs.xc"
#import <Arm64Asm>
#import "Arm64AsmDefs.xc"

#import "MachODefs.xc"
#import <DwarfWriter>
#import <SectionBytes>

// Bug 642: a data symbol whose offset is at or past gMachOBssFrom lives in the
// __bss zero-fill section, at gMachOBssBase + (offset - gMachOBssFrom), and
// its nlist names section gMachOBssSect. The writers set these per image; with
// no bss gMachOBssFrom is $FFFFFFFF and nothing maps.
u32 gMachOBssFrom;
// The image's data symbols and exports as sets, made when executable() or
// dylib() starts: a link asks about them once per fixup and once per symbol,
// and scanning the lists each time made linking xcc itself quadratic (#63).
Set* gMachODataSet;
Set* gMachOExportSet;
u32 gMachOBssBase;
u32 gMachOBssSect;
// Sections __TEXT carries past __text and __stubs (__unwind_info), which
// every later section's ordinal moves up by.
u32 gMachOTextExtra;

class MachOSha256
    {
    u32 _s[8];
    u32 _len; // bytes hashed so far; a Mach-O here is far under 4 GB
    u32 _buf[64];
    u32 _n;

    void init(void)
        {
        _s[0] = (u32)$6a09e667;
        _s[1] = (u32)$bb67ae85;
        _s[2] = (u32)$3c6ef372;
        _s[3] = (u32)$a54ff53a;
        _s[4] = (u32)$510e527f;
        _s[5] = (u32)$9b05688c;
        _s[6] = (u32)$1f83d9ab;
        _s[7] = (u32)$5be0cd19;
        _len = (u32)0;
        _n = (u32)0;
        }

    static u32 ror32(u32 x, u32 r)
        {
        return (x >> r) | (x << ((u32)32 - r));
        }

    static u32 k(u32 i)
        {
        // The round constants: the fractional parts of the cube roots of the
        // first 64 primes. Spelled out rather than computed — a table this
        // size is clearer than the derivation and cannot drift.
        u32 t[64];
        t[0] = (u32)$428a2f98;
        t[1] = (u32)$71374491;
        t[2] = (u32)$b5c0fbcf;
        t[3] = (u32)$e9b5dba5;
        t[4] = (u32)$3956c25b;
        t[5] = (u32)$59f111f1;
        t[6] = (u32)$923f82a4;
        t[7] = (u32)$ab1c5ed5;
        t[8] = (u32)$d807aa98;
        t[9] = (u32)$12835b01;
        t[10] = (u32)$243185be;
        t[11] = (u32)$550c7dc3;
        t[12] = (u32)$72be5d74;
        t[13] = (u32)$80deb1fe;
        t[14] = (u32)$9bdc06a7;
        t[15] = (u32)$c19bf174;
        t[16] = (u32)$e49b69c1;
        t[17] = (u32)$efbe4786;
        t[18] = (u32)$0fc19dc6;
        t[19] = (u32)$240ca1cc;
        t[20] = (u32)$2de92c6f;
        t[21] = (u32)$4a7484aa;
        t[22] = (u32)$5cb0a9dc;
        t[23] = (u32)$76f988da;
        t[24] = (u32)$983e5152;
        t[25] = (u32)$a831c66d;
        t[26] = (u32)$b00327c8;
        t[27] = (u32)$bf597fc7;
        t[28] = (u32)$c6e00bf3;
        t[29] = (u32)$d5a79147;
        t[30] = (u32)$06ca6351;
        t[31] = (u32)$14292967;
        t[32] = (u32)$27b70a85;
        t[33] = (u32)$2e1b2138;
        t[34] = (u32)$4d2c6dfc;
        t[35] = (u32)$53380d13;
        t[36] = (u32)$650a7354;
        t[37] = (u32)$766a0abb;
        t[38] = (u32)$81c2c92e;
        t[39] = (u32)$92722c85;
        t[40] = (u32)$a2bfe8a1;
        t[41] = (u32)$a81a664b;
        t[42] = (u32)$c24b8b70;
        t[43] = (u32)$c76c51a3;
        t[44] = (u32)$d192e819;
        t[45] = (u32)$d6990624;
        t[46] = (u32)$f40e3585;
        t[47] = (u32)$106aa070;
        t[48] = (u32)$19a4c116;
        t[49] = (u32)$1e376c08;
        t[50] = (u32)$2748774c;
        t[51] = (u32)$34b0bcb5;
        t[52] = (u32)$391c0cb3;
        t[53] = (u32)$4ed8aa4a;
        t[54] = (u32)$5b9cca4f;
        t[55] = (u32)$682e6ff3;
        t[56] = (u32)$748f82ee;
        t[57] = (u32)$78a5636f;
        t[58] = (u32)$84c87814;
        t[59] = (u32)$8cc70208;
        t[60] = (u32)$90befffa;
        t[61] = (u32)$a4506ceb;
        t[62] = (u32)$bef9a3f7;
        t[63] = (u32)$c67178f2;
        return t[i];
        }

    void block(void)
        {
        u32 w[64];
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            w[i] = (_buf[i * (u32)4] << (u32)24) | (_buf[i * (u32)4 + (u32)1] << (u32)16) | (_buf[i * (u32)4 + (u32)2] << (u32)8) | _buf[i * (u32)4 + (u32)3];
        for (u32 i = (u32)16; i < (u32)64; i = i + (u32)1)
            {
            u32 a = w[i - (u32)15];
            u32 b = w[i - (u32)2];
            u32 s0 = ror32(a, (u32)7) ^ ror32(a, (u32)18) ^ (a >> (u32)3);
            u32 s1 = ror32(b, (u32)17) ^ ror32(b, (u32)19) ^ (b >> (u32)10);
            w[i] = w[i - (u32)16] + s0 + w[i - (u32)7] + s1;
            }
        u32 a = _s[0];
        u32 b = _s[1];
        u32 c = _s[2];
        u32 d = _s[3];
        u32 e = _s[4];
        u32 f = _s[5];
        u32 g = _s[6];
        u32 h = _s[7];
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1)
            {
            u32 S1 = ror32(e, (u32)6) ^ ror32(e, (u32)11) ^ ror32(e, (u32)25);
            u32 ch = (e & f) ^ (~e & g);
            u32 t1 = h + S1 + ch + k(i) + w[i];
            u32 S0 = ror32(a, (u32)2) ^ ror32(a, (u32)13) ^ ror32(a, (u32)22);
            u32 maj = (a & b) ^ (a & c) ^ (b & c);
            u32 t2 = S0 + maj;
            h = g;
            g = f;
            f = e;
            e = d + t1;
            d = c;
            c = b;
            b = a;
            a = t1 + t2;
            }
        _s[0] = _s[0] + a;
        _s[1] = _s[1] + b;
        _s[2] = _s[2] + c;
        _s[3] = _s[3] + d;
        _s[4] = _s[4] + e;
        _s[5] = _s[5] + f;
        _s[6] = _s[6] + g;
        _s[7] = _s[7] + h;
        }

    void updateData(Data* bytes, u32 from, u32 len)
        {
        _len = _len + len;
        u8* p = bytes.bytes();
        for (u32 i = (u32)0; i < len; i = i + (u32)1)
            {
            _buf[_n] = (u32)p[from + i];
            _n = _n + (u32)1;
            if (_n == (u32)64)
                {
                block();
                _n = (u32)0;
                }
            }
        }

    // The length is appended as a 64-bit BIT count. Only the low 35 bits can be
    // non-zero for anything this writes, but the field is still eight bytes.
    void finaliseInto(Data* out)
        {
        u32 bitsLo = _len << (u32)3;
        u32 bitsHi = _len >> (u32)29;
        _buf[_n] = (u32)$80;
        _n = _n + (u32)1;
        if (_n == (u32)64)
            {
            block();
            _n = (u32)0;
            }
        while (_n != (u32)56)
            {
            _buf[_n] = (u32)0;
            _n = _n + (u32)1;
            if (_n == (u32)64)
                {
                block();
                _n = (u32)0;
                }
            }
        _buf[56] = (u32)0;
        _buf[57] = (u32)0;
        _buf[58] = (u32)0;
        _buf[59] = (u32)0;
        _buf[56] = (bitsHi >> (u32)24) & (u32)$FF;
        _buf[57] = (bitsHi >> (u32)16) & (u32)$FF;
        _buf[58] = (bitsHi >> (u32)8) & (u32)$FF;
        _buf[59] = bitsHi & (u32)$FF;
        _buf[60] = (bitsLo >> (u32)24) & (u32)$FF;
        _buf[61] = (bitsLo >> (u32)16) & (u32)$FF;
        _buf[62] = (bitsLo >> (u32)8) & (u32)$FF;
        _buf[63] = bitsLo & (u32)$FF;
        block();
        for (u32 i = (u32)0; i < (u32)8; i = i + (u32)1)
            for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
                out.appendByte((u8)((_s[i] >> ((u32)8 * ((u32)3 - b))) & (u32)$FF));
        }
    }

    // ── The dyld EXPORT TRIE ─────────────────────────────────────────────────
    //
    // A dylib publishes its symbols here, not in the symbol table: dyld resolves a
    // client's import by WALKING this, and a name absent from it does not exist as
    // far as the loader is concerned however many nlist entries name it.
    //
    // The shape is a radix tree over the names. Each node carries an optional
    // terminal payload (flags + the symbol's image-relative address) and a list of
    // (edge-string, child-offset) pairs. Offsets are ULEB, so a node's SIZE depends
    // on its children's offsets and their offsets depend on the sizes ahead of
    // them — which is why the layout below is solved rather than computed once.
    class ExportTrieNode
    {
    bool _terminal;
    u32 _addr;
    Array* _edges; // String@
    Array* _kids;  // ExportTrieNode@
    u32 _offset;
    u32 _size;

    void init(void)
        {
        _terminal = false;
        _addr = (u32)0;
        _edges = new Array();
        _kids = new Array();
        _offset = (u32)0;
        _size = (u32)0;
        }
    bool terminal(void)
        {
        return _terminal;
        }
    u32 addr(void)
        {
        return _addr;
        }
    Array* edges(void)
        {
        return _edges;
        }
    Array* kids(void)
        {
        return _kids;
        }
    u32 offset(void)
        {
        return _offset;
        }
    void setTerminal(u32 a)
        {
        _terminal = true;
        _addr = a;
        }
    void setOffset(u32 o)
        {
        _offset = o;
        }
    void setSize(u32 z)
        {
        _size = z;
        }
    }

    class ExportTrie
    {
    // One node and everything below it. `idxs` are indices into `names`;
    // `depth` is how many bytes of those names the walk has already spent.
    static ExportTrieNode* build(Array* names, Array* addrs, Array* idxs, u32 depth)
        {
        ExportTrieNode* node = new ExportTrieNode();
        Array* rest = new Array();
        for (u32 i = (u32)0; i < idxs.count(); i = i + (u32)1)
            {
            u32 ix = ((Number*)idxs.get(i)).asU32();
            String* nm = (String*)names.get(ix);
            if (nm.byteLength() == depth) // this name ENDS here
                node.setTerminal(((Number*)addrs.get(ix)).asU32());
            else
                rest.add((Object*)Number.withU32(ix));
            }
        // Partitioned by the next byte in FIRST-SEEN order, so the output is a
        // function of the input and not of how a map happened to hash.
        Array* order = new Array();  // Number@ (the byte)
        Array* groups = new Array(); // Array@ of Number@
        for (u32 i = (u32)0; i < rest.count(); i = i + (u32)1)
            {
            u32 ix = ((Number*)rest.get(i)).asU32();
            u32 c = (u32)((String*)names.get(ix)).byteAt(depth);
            i32 at = (i32)-1;
            for (u32 k = (u32)0; k < order.count(); k = k + (u32)1)
                if (((Number*)order.get(k)).asU32() == c)
                    at = (i32)k;
            if (at < (i32)0)
                {
                order.add((Object*)Number.withU32(c));
                groups.add((Object*)new Array());
                at = (i32)(order.count() - (u32)1);
                }
            ((Array*)groups.get((u32)at)).add((Object*)Number.withU32(ix));
            }
        for (u32 k = (u32)0; k < order.count(); k = k + (u32)1)
            {
            Array* g = (Array*)groups.get(k);
            // The group's longest common prefix past `depth` becomes ONE edge,
            // so a chain of single-child nodes never appears.
            String* first = (String*)names.get(((Number*)g.get((u32)0)).asU32());
            u32 lcp = depth + (u32)1;
            while (lcp < first.byteLength())
                {
                bool all = true;
                for (u32 i = (u32)0; i < g.count(); i = i + (u32)1)
                    {
                    String* c = (String*)names.get(((Number*)g.get(i)).asU32());
                    if (c.byteLength() <= lcp || c.byteAt(lcp) != first.byteAt(lcp))
                        all = false;
                    }
                if (!all)
                    break;
                lcp = lcp + (u32)1;
                }
            node.edges().add((Object*)first.substringBytes(depth, lcp - depth));
            node.kids().add((Object*)ExportTrie.build(names, addrs, g, lcp));
            }
        return node;
        }

    static void flatten(ExportTrieNode* n, Array* out)
        {
        out.add((Object*)n);
        for (u32 i = (u32)0; i < n.kids().count(); i = i + (u32)1)
            ExportTrie.flatten((ExportTrieNode*)n.kids().get(i), out);
        }

    static u32 nodeSize(ExportTrieNode* n)
        {
        u32 sz = (u32)0;
        if (n.terminal())
            {
            u32 term = (u32)1 + MachO.ulebLen(n.addr()); // flags + address
            sz = sz + MachO.ulebLen(term) + term;
            }
        else
            {
            sz = sz + (u32)1; // terminalSize = 0
            }
        sz = sz + (u32)1; // childCount
        for (u32 i = (u32)0; i < n.kids().count(); i = i + (u32)1)
            {
            sz = sz + ((String*)n.edges().get(i)).byteLength() + (u32)1;
            sz = sz + MachO.ulebLen(((ExportTrieNode*)n.kids().get(i)).offset());
            }
        return sz;
        }

    // The trie's bytes, or an empty array when nothing is exported.
    static Data* build(Array* names, Array* addrs)
        {
        Data* out = new Data();
        if (names.count() == (u32)0)
            return out;
        Array* all = new Array();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            all.add((Object*)Number.withU32(i));
        ExportTrieNode* root = ExportTrie.build(names, addrs, all, (u32)0);
        Array* nodes = new Array();
        ExportTrie.flatten(root, nodes);

        // Sizes only ever GROW as offsets grow, so iterating to a fixed point
        // converges. Capped and then checked: a trie that silently did not
        // settle is a truncated export list, which reads as "the library does
        // not have that symbol" — the failure mode of private:docs/bugs/042.
        bool settled = false;
        for (u32 iter = (u32)0; iter < (u32)16 && !settled; iter = iter + (u32)1)
            {
            u32 off = (u32)0;
            for (u32 i = (u32)0; i < nodes.count(); i = i + (u32)1)
                {
                ExportTrieNode* nd = (ExportTrieNode*)nodes.get(i);
                nd.setOffset(off);
                off = off + ExportTrie.nodeSize(nd);
                }
            settled = true;
            u32 chk = (u32)0;
            for (u32 i = (u32)0; i < nodes.count(); i = i + (u32)1)
                {
                ExportTrieNode* nd = (ExportTrieNode*)nodes.get(i);
                if (nd.offset() != chk)
                    {
                    settled = false;
                    i = nodes.count();
                    }
                else
                    chk = chk + ExportTrie.nodeSize(nd);
                }
            }

        for (u32 i = (u32)0; i < nodes.count(); i = i + (u32)1)
            {
            ExportTrieNode* nd = (ExportTrieNode*)nodes.get(i);
            if (nd.terminal())
                {
                u32 term = (u32)1 + MachO.ulebLen(nd.addr());
                ExportTrie.putULEB(out, term);
                out.appendByte((u8)0); // flags = REGULAR
                ExportTrie.putULEB(out, nd.addr());
                }
            else
                {
                out.appendByte((u8)0); // terminalSize = 0
                }
            out.appendByte((u8)(nd.kids().count()));
            for (u32 k = (u32)0; k < nd.kids().count(); k = k + (u32)1)
                {
                String* e = (String*)nd.edges().get(k);
                for (u32 b = (u32)0; b < e.byteLength(); b = b + (u32)1)
                    out.appendByte(e.byteAt(b));
                out.appendByte((u8)0); // NUL
                ExportTrie.putULEB(out, ((ExportTrieNode*)nd.kids().get(k)).offset());
                }
            }
        return out;
        }

    static void putULEB(Data* out, u32 v)
        {
        while (true)
            {
            u32 b = v & (u32)$7F;
            v = v >> (u32)7;
            if (v != (u32)0)
                b = b | (u32)$80;
            out.appendByte((u8)(b));
            if (v == (u32)0)
                return;
            }
        }
    }

    // A shared library this image LINKS AGAINST: its install path, and the names
    // it exports. Both halves are needed — the path becomes an LC_LOAD_DYLIB, and
    // the export set decides which of this image's imports bind to it rather than
    // to libSystem. Binding a library's symbol at libSystem's ordinal is a file
    // that links and then will not load, naming libSystem for a symbol libSystem
    // never had.
    class MachODep
    {
    String* _path;
    Array* _syms; // String@
    void init(void)
        {
        _path = (String*)0;
        _syms = new Array();
        }
    static MachODep* with(String* path, Array* syms)
        {
        MachODep* d = new MachODep();
        d._path = path;
        d._syms = syms == (Array*)0 ? new Array() : syms;
        return d;
        }
    String* path(void)
        {
        return _path;
        }
    Array* syms(void)
        {
        return _syms;
        }
    // Whether the library exports `sym`, from a set built on first use
    // (#335): ordinalFor asked it for every import, by a scan of every
    // symbol the library exports (libRuntime's, in every program).
    Map* _set;
    bool exports(String* sym)
        {
        if (_set == (Map*)0)
            {
            _set = new Map();
            for (u32 i = (u32)0; i < _syms.count(); i = i + (u32)1)
                _set.set((Hashable*)_syms.get(i), _syms.get(i));
            }
        return _set.get((Hashable*)sym) != (Object*)0;
        }
    }

    // Everything the layout pass decided, in one place. It exists so the emitters
    // take ONE argument instead of forty: a long parameter list is not just hard to
    // read, it also spills a frame far past what a single stack slot can address.
    class MachOLayout
    {
    u32 textOffset;
    u32 unwindOffset; // __TEXT,__unwind_info, after __stubs (0 size: none)
    u32 unwindSize;
    u32 ehOffset;     // __TEXT,__eh_frame, after __unwind_info (0 size: none)
    u32 ehSize;
    Data* ehBytes;
    Data* unwindBytes;
    u32 stubsOffset;
    u32 stubsSize;
    u32 textSegEnd;
    u32 dataSegFileOff;
    u32 dataProgOffset;
    u32 gotOffset;
    u32 gotSize;
    u32 dataSegEnd;
    u32 gotOffInSeg;
    u32 linkeditOff;
    u32 linkeditFilesz;
    u32 linkeditVmsz;
    u32 rebaseOff;
    u32 rebaseLen;
    u32 bindOff;
    u32 bindLen;
    u32 symoff;
    u32 nsyms;
    u32 stroff;
    u32 strsizeRaw;
    u32 indOff;
    u32 ndef;
    u32 nimp;
    u32 sigOffset;
    u32 sigSize;
    u32 entryOffset;
    u32 ncmds;
    u32 sizeofcmds;
    u32 nDataSects;
    u32 szPagezero;
    u32 szTextSeg;
    u32 szDataSeg;
    u32 szLink;
    u32 szDyldInfo;
    u32 szDyld;
    u32 szMain;
    u32 szDylib;
    u32 szSym;
    u32 szDysym;
    u32 szBuild;
    u32 szUUID;
    u32 szCodeSig;
    u32 szRpath;
    u32 szExtraRpaths;
    u32 szDeps;
    u32 textLen;
    u32 dataLen;
    bool hasData;
    bool hasImp;
    bool hasDataSeg;
    bool hasRebase;
    bool hasDyldInfo;
    // Bug 066: the __mod_init_func tail of __data, and the part that is not it.
    bool hasModInit;
    bool hasDataSect;
    u32 miLen;
    // -g: the __DWARF segment between __DATA and __LINKEDIT, or no writer.
    DwarfWriter* dwarf;
    u32 dwarfOff;
    u32 dwarfSize;
    u32 szDwarfSeg;
    u32 dOnly;
    u32 miOff;  // where the __mod_init_func tail starts: after any section the blob carries
    // bug 642: the __bss zero-fill run after __got
    bool hasBss;
    u32 bssOff;
    u32 bssLength;
    u32 dataSegVmEnd; // __DATA's vm end, __bss included (its file end is dataSegEnd)
    u32 vmShift;      // what later segments' vmaddr move up by

    void init(void)
        {
        }
    }

    class MachO
    {
    Data* _out;
    // LC_BUILD_VERSION stamp — mirrors XTMachOWriter's sPlatform* statics:
    // macos (1, 11.0) by default; setApplePlatform("ios"/"ios-sim") switches
    // to 2/7 with minos 15.0. One image per process, exactly as in the ref.
    u32 _platformId;
    u32 _platformVer;
    // The segment and section names are fixed, so they are built once. Doing
    // it at the call sites instead put a String temporary in every emitter's
    // frame, which is how a load-command writer ended up wanting ten kilobytes
    // of stack.
    Array* _names; // String@, indexed by the NM_* constants below
    // What differs between an EXECUTABLE and a DYLIB, held rather than
    // branched on at forty sites. An executable has a __PAGEZERO, so __DATA is
    // segment 2 and its addresses carry VMBASE; a dylib has neither, so __DATA
    // is segment 1 and its addresses ARE its file offsets. And a dylib binds
    // an import no library it imports exports FLAT: it may come from a
    // dependency recorded on the client, so naming libSystem's ordinal sends
    // dyld to the one place the symbol is not.
    u32 _dataSegIdx;
    u32 _baseHi;
    bool _flatBind;
    bool _twoLevel;       // a plugin image: imports bind by the library that exports them, never flat
    Array* _deps; // MachODep@ — the dylibs this image loads
    Array* _rpaths; // String@ — LC_RPATH entries after @loader_path (-rpath)

    void init(void)
        {
        _rpaths = new Array();
        _objcSects = (Array*)0;
        _out = new Data();
        _dataSegIdx = (u32)2;
        _baseHi = (u32)1;
        _flatBind = false;
        _twoLevel = false;
        _deps = new Array();
        _platformId = (u32)1;
        _platformVer = (u32)11 << (u32)16;
        _names = new Array();
        _names.add((Object*)String.withCString("__PAGEZERO"));                 // 0
        _names.add((Object*)String.withCString("__TEXT"));                     // 1
        _names.add((Object*)String.withCString("__text"));                     // 2
        _names.add((Object*)String.withCString("__stubs"));                    // 3
        _names.add((Object*)String.withCString("__DATA"));                     // 4
        _names.add((Object*)String.withCString("__data"));                     // 5
        _names.add((Object*)String.withCString("__got"));                      // 6
        _names.add((Object*)String.withCString("__LINKEDIT"));                 // 7
        _names.add((Object*)String.withCString("/usr/lib/dyld"));              // 8
        _names.add((Object*)String.withCString("/usr/lib/libSystem.B.dylib")); // 9
        _names.add((Object*)String.withCString("xtc"));                        // 10
        _names.add((Object*)String.withCString("@loader_path"));               // 11
        _names.add((Object*)String.withCString("__mod_init_func"));            // 12 (bug 066)
        _names.add((Object*)String.withCString("__XTC"));                      // 13
        _names.add((Object*)String.withCString("__iface"));                    // 14
        _names.add((Object*)String.withCString("__unwind_info"));              // 15
        _names.add((Object*)String.withCString("__eh_frame"));                 // 16
        }

    // The dylibs an EXECUTABLE links against, or the libraries a DYLIB
    // imports (bug 440). Set before executable() / dylib(); empty (the
    // default) leaves the output exactly as it was, which is what lets
    // ld64-diff and lddylib-diff keep gating the ordinary path.
    void setDeps(Array* deps)
        {
        _deps = deps == (Array*)0 ? new Array() : deps;
        }

    // Search paths an EXECUTABLE carries after `@loader_path`, one LC_RPATH
    // each, in order: a `-rpath <dir>` handed to the link. Empty (the default)
    // leaves the output exactly as it was.
    void setRpaths(Array* rp)
        {
        _rpaths = rp == (Array*)0 ? new Array() : rp;
        }

    // libSystem is ordinal 1 and each dep follows: 2, 3, … A symbol none of
    // them exports stays with libSystem, which is where the C runtime calls
    // live — or, in a dylib, binds by flat lookup ($FE).
    u32 ordinalFor(String* sym)
        {
        // Interposed state (#1696) binds FLAT whatever a dependency exports:
        // dyld then takes the first image in load order that defines it, the
        // copy the program binds to, and not a dependency's own copy.
        if (_interposed != (Set*)0 && _interposed.contains((Hashable*)sym))
            return (u32)$FE;
        for (u32 i = (u32)0; i < _deps.count(); i = i + (u32)1)
            if (((MachODep*)_deps.get(i)).exports(sym))
                return (u32)2 + i;
        return _flatBind ? (u32)$FE : (u32)1;
        }

    // The imports no linked library claims and that therefore bind to
    // libSystem (ordinal 1), minus those libSystem really exports (bug 580).
    // Whatever is left would link and then stop dyld at launch with "Symbol
    // not found"; the driver makes it a link error instead. Empty for a
    // flat-bound dylib, which resolves at load by design.
    Array* unexportedSystemImports(Map* systemSyms)
        {
        Array* out = new Array();
        if (_flatBind || _imports == (Array*)0)
            return out;
        for (u32 i = (u32)0; i < _imports.count(); i = i + (u32)1)
            {
            String* s = (String*)_imports.get(i);
            if (ordinalFor(s) == (u32)1 && systemSyms.get((Hashable*)s) == (Object*)0)
                out.add((Object*)s);
            }
        return out;
        }

    // The bind opcode that selects `ord`: SET_DYLIB_SPECIAL_IMM FLAT_LOOKUP
    // for $FE, else SET_DYLIB_ORDINAL_IMM.
    static u32 setDylibOp(u32 ord)
        {
        return ord == (u32)$FE ? ((u32)$30 | (u32)$0E) : ((u32)$10 | ord);
        }

    void setApplePlatform(String* p)
        {
        if (p.equals(String.withCString("ios")))
            {
            _platformId = (u32)2;
            _platformVer = (u32)15 << (u32)16;
            }
        else if (p.equals(String.withCString("ios-sim")))
            {
            _platformId = (u32)7;
            _platformVer = (u32)15 << (u32)16;
            }
        else
            {
            _platformId = (u32)1;
            _platformVer = (u32)11 << (u32)16;
            }
        }

    void putName(u32 idx, u32 width)
        {
        putFixed((String*)_names.get(idx), width);
        }
    String* name(u32 idx)
        {
        return (String*)_names.get(idx);
        }

    Data* bytes(void)
        {
        return _out;
        }

    // ── Byte emission ────────────────────────────────────────────────────
    void put8(u32 v)
        {
        _out.appendByte((u8)(v & (u32)$FF));
        }

    void put32(u32 v)
        {
        put8(v);
        put8(v >> (u32)8);
        put8(v >> (u32)16);
        put8(v >> (u32)24);
        }

    // A 64-bit little-endian field written as two halves.
    void put64(u32 lo, u32 hi)
        {
        put32(lo);
        put32(hi);
        }

    // A virtual address: VMBASE + the file offset. VMBASE is 0x1_0000_0000, so
    // an executable's high half is exactly 1 and the low half is the offset
    // unchanged. A DYLIB is based at 0 — the loader picks where it goes — so
    // its high half is 0 and the address IS the offset.
    void putAddr(u32 off)
        {
        put64(off, _baseHi);
        }

    void put32be(u32 v)
        {
        put8(v >> (u32)24);
        put8(v >> (u32)16);
        put8(v >> (u32)8);
        put8(v);
        }

    void put64be(u32 lo, u32 hi)
        {
        put32be(hi);
        put32be(lo);
        }

    void putFixed(String* s, u32 n)
        {
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            put8(i < s.byteLength() ? (u32)s.byteAt(i) : (u32)0);
        }

    void putULEB(u32 v)
        {
        while (true)
            {
            u32 b = v & (u32)$7F;
            v = v >> (u32)7;
            if (v != (u32)0)
                b = b | (u32)$80;
            put8(b);
            if (v == (u32)0)
                return;
            }
        }

    static u32 ulebLen(u32 v)
        {
        u32 n = (u32)1;
        while (v >= (u32)$80)
            {
            v = v >> (u32)7;
            n = n + (u32)1;
            }
        return n;
        }

    static u32 roundUp(u32 v, u32 a)
        {
        return (v + a - (u32)1) & ~(a - (u32)1);
        }

    void padTo(u32 off)
        {
        if (_out.length() < off)
            _out.increaseLengthBy(off - _out.length());
        }

    // ── MH_OBJECT: the object `-c` writes ────────────────────────────────
    //
    // Separate compilation, arm64. One UNNAMED segment holding both sections —
    // the MH_OBJECT convention — plus a symbol table, a dysymtab that says
    // where the undefined run starts, and LC_BUILD_VERSION (without it `ld`
    // warns "no platform load command found, assuming: macOS"; it is assuming
    // correctly, but a real object says so).
    // The module's load-time constructors for the next objectFromText: bytes
    // and their Pointer64 fixups, written as a __mod_init_func
    // section the linker runs. Unset, the object is as it always was.
    SectionBytes* _objModInit;
    Array* _objModInitFix;

    // The link arguments the next object asks for (LC_LINKER_OPTION, one
    // command per group: [`-framework`, `Metal`], [`-lc++`]): the frameworks
    // its runtime imports and its language's libraries, so a link of objects
    // alone knows them. Unset or empty, the object is as it always was.
    Array* _objLinkerOpts;

    void setLinkerOptions(Array* groups)
        {
        _objLinkerOpts = groups;
        }

    void setModInit(SectionBytes* bytes, Array* fixups)
        {
        _objModInit = bytes;
        _objModInitFix = fixups;
        }

    Data* objectFromText(SectionBytes* text, SectionBytes* data, Map* symbols, Array* dataSyms,
                         Array* fixups, Array* exports, Map* commons)
        {
        // The name lists as sets (#335): each was scanned once per symbol.
        NameSet* exportSet = exports != (Array*)0 ? NameSet.of(exports) : (NameSet*)0;
        NameSet* dataSet = NameSet.of(dataSyms);
        if (data == (SectionBytes*)0)
            data = new SectionBytes();
        SectionBytes* mi = _objModInit != (SectionBytes*)0 ? _objModInit : new SectionBytes();
        if (commons == (Map*)0)
            commons = new Map();
        // [locals][externs][undefs], as LC_DYSYMTAB requires. `exports` (the
        // assembler's .globl set) decides which defined symbol is external;
        // null keeps everything external. A local is private to its object,
        // so two objects' `_str_N` literals no longer collide (bug 136).
        // Mirrors XTMachOWriter.objectFromText.

        // Sorted within each group so the file is reproducible: two builds of
        // one input must not differ because a map enumerated differently.
        Array* defText = new Array();
        Array* defData = new Array();
        Array* locText = new Array();
        Array* locData = new Array();
        Array* names = symbols.allKeys();
        MachO.sortNames(names);
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* n = (String*)names.get(i);
            if (n.hasPrefix(String.withCString("L")))
                continue; // assembler-local
            bool ext = exports == (Array*)0 || exportSet.has(n);
            if (dataSet.has(n))
                {
                if (ext)
                    defData.add((Object*)n);
                else
                    locData.add((Object*)n);
                }
            else
                {
                if (ext)
                    defText.add((Object*)n);
                else
                    locText.add((Object*)n);
                }
            }
        // C/C++ input: xcc's functions' unwind tables as the object's
        // __eh_frame, after everything else, each FDE's address relocated as
        // clang's are (a SUBTRACTOR / UNSIGNED pair against `ltmp_eh`, the
        // table's start, and the function), so a relocatable link (`clang
        // -r`) and the in-house one both read it.
        DwarfWriter* dwEh = DwarfWriter.pending();
        bool hasEh = dwEh != (DwarfWriter*)0 && dwEh.hasSaves();
        Array* ehNames = new Array();
        Array* ehOffs = new Array();
        Array* ehFields = new Array();
        if (hasEh)
            DwarfWriter.functionsOf(symbols, dataSyms, String.withCString("_"), text.length(), ehNames, ehOffs);
        bool hasMi0 = mi.length() > (u32)0;
        u32 ehAddr = MachO.roundUp(hasMi0 ? MachO.roundUp(text.length() + data.length(), (u32)8) + mi.length()
                                          : text.length() + data.length(), (u32)8);
        // Functions with C++ handlers (Arm64Asm's LSDAs): __gcc_except_tab
        // after __eh_frame, each LSDA 4-aligned, named by its FDE (under the
        // zPLR CIE, the personality __gxx_personality_v0 through its GOT
        // slot); each type-table entry a typeinfo's GOT slot, pc-relative.
        Array* lsdas = hasEh ? Arm64Asm.takeLsdas() : (Array*)0;
        Data* gcc = new Data();
        Map* lsdaFns = new Map();
        Array* lsdaOffs = new Array();   // Number@: each LSDA's offset in __gcc_except_tab
        Array* typeRefs = new Array();
        for (u32 i = (u32)0; lsdas != (Array*)0 && i < lsdas.count(); i = i + (u32)1)
            {
            Array* rec = (Array*)lsdas.get(i);
            while (gcc.length() % (u32)4 != (u32)0) gcc.appendByte((u8)0);
            u32 off = gcc.length();
            String* fl = (String*)rec.get((u32)0);
            lsdaFns.set((Hashable*)(fl.hasPrefix(String.withCString("_")) ? fl.substringFromByte((u32)1) : fl), (Object*)Number.withU32(lsdaOffs.count()));
            lsdaOffs.add((Object*)Number.withU32(off));
            Data* b = (Data*)rec.get((u32)1);
            for (u32 k = (u32)0; k < b.length(); k = k + (u32)1) gcc.appendByte(b.bytes()[k]);
            Array* refs = (Array*)rec.get((u32)2);
            for (u32 k = (u32)0; k + (u32)1 < refs.count(); k = k + (u32)2)
                {
                typeRefs.add((Object*)Number.withU32(off + ((Number*)refs.get(k)).asU32()));
                typeRefs.add(refs.get(k + (u32)1));
                }
            }
        bool hasGcc = gcc.length() > (u32)0;
        if (hasGcc)
            dwEh.setLsdaFunctions(lsdaFns);
        Data* eh = hasEh ? dwEh.buildEhFrameAs((u64)ehAddr, (u64)0, text.length(), ehNames, ehOffs, (u32)4, new Array(), ehFields)
                         : (Data*)0;
        if (hasGcc)
            dwEh.setLsdaFunctions((Map*)0);
        u32 gccAddr = hasGcc ? MachO.roundUp(ehAddr + eh.length(), (u32)4) : (u32)0;
        String* ehSym = String.withCString("ltmp_eh");
        String* gccSym = String.withCString("ltmp_gcc");
        String* persSym = String.withCString("___gxx_personality_v0");
        if (hasEh)
            locData.add((Object*)ehSym);
        if (hasGcc)
            {
            locData.add((Object*)gccSym);
            for (u32 i = (u32)0; i < lsdaOffs.count(); i = i + (u32)1)
                locData.add((Object*)String.withFormat("GCC_except_table_xc%u", i));
            }
        u32 nLocals = locText.count() + locData.count();
        Array* undef = new Array();
        NameSet* undefSet = new NameSet();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            Arm64Fixup* f = (Arm64Fixup*)fixups.get(i);
            if (f.symbol() == (String*)0)
                continue;
            if (symbols.get((Hashable*)f.symbol()) != (Object*)0)
                continue;
            if (undefSet.add(f.symbol()))
                undef.add((Object*)f.symbol());
            }
        // COMMON (`.comm`) symbols are external undefined-with-size — they sit
        // with the undefined externals whether or not this object references
        // them, so the linker sees the size and gives one shared slot (bug 169).
        Array* cks = commons.allKeys();
        for (u32 i = (u32)0; i < cks.count(); i = i + (u32)1)
            if (undefSet.add((String*)cks.get(i)))
                undef.add(cks.get(i));
        if (hasGcc)
            {
            if (!undefSet.has(persSym) && symbols.get((Hashable*)persSym) == (Object*)0 && undefSet.add(persSym))
                undef.add((Object*)persSym);
            for (u32 i = (u32)1; i < typeRefs.count(); i = i + (u32)2)
                {
                String* ts = (String*)typeRefs.get(i);
                if (!undefSet.has(ts) && symbols.get((Hashable*)ts) == (Object*)0 && undefSet.add(ts))
                    undef.add((Object*)ts);
                }
            }
        MachO.sortNames(undef);

        Array* order = new Array();
        for (u32 i = (u32)0; i < locText.count(); i = i + (u32)1)
            order.add(locText.get(i));
        for (u32 i = (u32)0; i < locData.count(); i = i + (u32)1)
            order.add(locData.get(i));
        for (u32 i = (u32)0; i < defText.count(); i = i + (u32)1)
            order.add(defText.get(i));
        for (u32 i = (u32)0; i < defData.count(); i = i + (u32)1)
            order.add(defData.get(i));
        for (u32 i = (u32)0; i < undef.count(); i = i + (u32)1)
            order.add(undef.get(i));
        Map* symIndex = new Map();
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            symIndex.set((Hashable*)(String*)order.get(i), (Object*)Number.withU32(i));

        // Relocations, split by the section the fixup lives in. A Pointer64
        // fixup patches a `.quad sym` inside __data; every other kind patches
        // an instruction in __text.
        Data* textRel = new Data();
        Data* dataRel = new Data();
        u32 nTextRel = (u32)0;
        u32 nDataRel = (u32)0;
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            Arm64Fixup* f = (Arm64Fixup*)fixups.get(i);
            if (f.symbol() == (String*)0)
                continue;
            Object* si = symIndex.get((Hashable*)f.symbol());
            if (si == (Object*)0)
                continue; // nothing names it
            u32 kind = f.kind();
            u32 rt = (u32)0;
            u32 pcrel = (u32)0;
            u32 len = (u32)2;
            if (kind == (u32)FIXUP_BRANCH26)
                {
                rt = (u32)2;
                pcrel = (u32)1;
                }
            else if (kind == (u32)FIXUP_PAGE21)
                {
                rt = (u32)3;
                pcrel = (u32)1;
                }
            else if (kind == (u32)FIXUP_PAGEOFF12)
                {
                rt = (u32)4;
                pcrel = (u32)0;
                }
            else if (kind == (u32)FIXUP_GOTPAGE21)
                {
                rt = (u32)5;
                pcrel = (u32)1;
                }
            else if (kind == (u32)FIXUP_GOTPAGEOFF12)
                {
                rt = (u32)6;
                pcrel = (u32)0;
                }
            else if (kind == (u32)FIXUP_POINTER64)
                {
                rt = (u32)0;
                pcrel = (u32)0;
                len = (u32)3;
                }
            else
                continue;
            bool inData = kind == (u32)FIXUP_POINTER64;
            Data* into = inData ? dataRel : textRel;
            // An ARM64_RELOC_ADDEND must PRECEDE the pair it applies to, and
            // its "symbolnum" field carries the addend VALUE, not an index.
            if (f.addend() != (i32)0 && !inData)
                {
                MachO.put32In(into, f.offset());
                MachO.put32In(into, ((u32)10 << (u32)28) | ((u32)1 << (u32)27) | ((u32)2 << (u32)25) | ((u32)f.addend() & (u32)$FFFFFF));
                nTextRel = nTextRel + (u32)1;
                }
            MachO.put32In(into, f.offset());
            MachO.put32In(into, (rt << (u32)28) | ((u32)1 << (u32)27) | (len << (u32)25) | (pcrel << (u32)24) | (((Number*)si).asU32() & (u32)$FFFFFF));
            if (inData)
                nDataRel = nDataRel + (u32)1;
            else
                nTextRel = nTextRel + (u32)1;
            }
        // The load-time constructors' pointers: ARM64_RELOC_UNSIGNED, 8 bytes,
        // each against its function's symbol.
        Data* miRel = new Data();
        u32 nMiRel = (u32)0;
        for (u32 i = (u32)0; _objModInitFix != (Array*)0 && i < _objModInitFix.count(); i = i + (u32)1)
            {
            Arm64Fixup* f = (Arm64Fixup*)_objModInitFix.get(i);
            if (f.symbol() == (String*)0)
                continue;
            Object* si = symIndex.get((Hashable*)f.symbol());
            if (si == (Object*)0)
                continue;
            MachO.put32In(miRel, f.offset());
            MachO.put32In(miRel, ((u32)1 << (u32)27) | ((u32)3 << (u32)25) | (((Number*)si).asU32() & (u32)$FFFFFF));
            nMiRel = nMiRel + (u32)1;
            }

        // A __mod_init_func section (S_MOD_INIT_FUNC_POINTERS) after __data
        // when there are constructors; without them the object is as before.
        bool hasMi = mi.length() > (u32)0;
        u32 nsects = (hasMi ? (u32)3 : (u32)2) + (hasEh ? (u32)1 : (u32)0) + (hasGcc ? (u32)1 : (u32)0);
        u32 hdrSize = (u32)32;
        u32 segCmd = (u32)72 + (u32)80 * nsects;
        // LC_LINKER_OPTION commands: count, then the NUL-ended arguments,
        // padded to 8.
        Array* lo = _objLinkerOpts != (Array*)0 ? _objLinkerOpts : new Array();
        u32 loCmds = (u32)0;
        for (u32 i = (u32)0; i < lo.count(); i = i + (u32)1)
            {
            Array* g = (Array*)lo.get(i);
            u32 n = (u32)12;
            for (u32 k = (u32)0; k < g.count(); k = k + (u32)1)
                n = n + ((String*)g.get(k)).byteLength() + (u32)1;
            loCmds = loCmds + MachO.roundUp(n, (u32)8);
            }
        u32 symCmd = (u32)24;
        u32 dysymCmd = (u32)80;
        u32 buildCmd = (u32)24;
        u32 sizeofcmds = segCmd + symCmd + dysymCmd + buildCmd + loCmds;
        u32 textOff = MachO.roundUp(hdrSize + sizeofcmds, (u32)16);
        u32 dataOff = MachO.roundUp(textOff + text.length(), (u32)16);
        u32 miOff = MachO.roundUp(dataOff + data.length(), (u32)8);
        u32 miAddr = MachO.roundUp(text.length() + data.length(), (u32)8);
        u32 ehOff = MachO.roundUp(hasMi ? miOff + mi.length() : dataOff + data.length(), (u32)8);
        // Each FDE's address: SUBTRACTOR (ltmp_eh) then UNSIGNED (the
        // function), 8 bytes, external, at the field.
        Data* ehRel = new Data();
        u32 nEhRel = (u32)0;
        for (u32 i = (u32)0; hasEh && i < ehNames.count(); i = i + (u32)1)
            {
            i64 fo = ((Number*)ehFields.get(i)).asI64();
            Number* fs = (Number*)symIndex.get((Hashable*)String.withFormat("_%s", ((String*)ehNames.get(i)).cString()));
            if (fo < (i64)0 || fs == (Number*)0)
                continue;
            u32 es = ((Number*)symIndex.get((Hashable*)ehSym)).asU32();
            MachO.put32In(ehRel, (u32)fo);
            MachO.put32In(ehRel, ((u32)1 << (u32)28) | ((u32)1 << (u32)27) | ((u32)3 << (u32)25) | (es & (u32)$FFFFFF));
            MachO.put32In(ehRel, (u32)fo);
            MachO.put32In(ehRel, ((u32)1 << (u32)27) | ((u32)3 << (u32)25) | (fs.asU32() & (u32)$FFFFFF));
            nEhRel = nEhRel + (u32)2;
            }
        // The zPLR CIE's personality: ARM64_RELOC_POINTER_TO_GOT, pc-relative,
        // 4 bytes; each LSDA field: SUBTRACTOR (ltmp_eh) then UNSIGNED (the
        // LSDA's own symbol, GCC_except_table_xc<n>, as clang names each),
        // 8 bytes, the field holding minus its offset, as the address does.
        if (hasGcc)
            {
            Number* ps = (Number*)symIndex.get((Hashable*)persSym);
            if (dwEh.persField() >= (i64)0 && ps != (Number*)0)
                {
                MachO.put32In(ehRel, (u32)dwEh.persField());
                MachO.put32In(ehRel, ((u32)7 << (u32)28) | ((u32)1 << (u32)27) | ((u32)2 << (u32)25) | ((u32)1 << (u32)24) | (ps.asU32() & (u32)$FFFFFF));
                nEhRel = nEhRel + (u32)1;
                }
            u32 es = ((Number*)symIndex.get((Hashable*)ehSym)).asU32();
            Array* lf = dwEh.lsdaFields();
            for (u32 i = (u32)0; lf != (Array*)0 && i + (u32)1 < lf.count(); i = i + (u32)2)
                {
                u32 fo = (u32)((Number*)lf.get(i)).asI64();
                u32 gs = ((Number*)symIndex.get((Hashable*)String.withFormat("GCC_except_table_xc%u", (u32)((Number*)lf.get(i + (u32)1)).asI64()))).asU32();
                MachO.put32In(ehRel, fo);
                MachO.put32In(ehRel, ((u32)1 << (u32)28) | ((u32)1 << (u32)27) | ((u32)3 << (u32)25) | (es & (u32)$FFFFFF));
                MachO.put32In(ehRel, fo);
                MachO.put32In(ehRel, ((u32)1 << (u32)27) | ((u32)3 << (u32)25) | (gs & (u32)$FFFFFF));
                nEhRel = nEhRel + (u32)2;
                }
            }
        Data* gccRel = new Data();
        u32 nGccRel = (u32)0;
        for (u32 i = (u32)0; i + (u32)1 < typeRefs.count(); i = i + (u32)2)
            {
            Number* ts = (Number*)symIndex.get((Hashable*)(String*)typeRefs.get(i + (u32)1));
            if (ts == (Number*)0) continue;
            MachO.put32In(gccRel, ((Number*)typeRefs.get(i)).asU32());
            MachO.put32In(gccRel, ((u32)7 << (u32)28) | ((u32)1 << (u32)27) | ((u32)2 << (u32)25) | ((u32)1 << (u32)24) | (ts.asU32() & (u32)$FFFFFF));
            nGccRel = nGccRel + (u32)1;
            }
        u32 gccOff = hasGcc ? MachO.roundUp(ehOff + eh.length(), (u32)4) : (u32)0;
        u32 textRelOff = hasGcc ? gccOff + gcc.length() : (hasEh ? ehOff + eh.length() : (hasMi ? miOff + mi.length() : dataOff + data.length()));
        u32 dataRelOff = textRelOff + textRel.length();
        u32 miRelOff = dataRelOff + dataRel.length();
        u32 ehRelOff = miRelOff + miRel.length();
        u32 gccRelOff = ehRelOff + ehRel.length();
        u32 symOff = MachO.roundUp(gccRelOff + gccRel.length(), (u32)8);
        u32 segSize = hasGcc ? gccAddr + gcc.length() : (hasEh ? ehAddr + eh.length() : (hasMi ? miAddr + mi.length() : text.length() + data.length()));
        u32 strOff = symOff + order.count() * (u32)16;

        Data* strtab = new Data();
        strtab.appendByte((u8)0); // index 0 is the empty string
        Array* strx = new Array();
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            {
            strx.add((Object*)Number.withU32(strtab.length()));
            String* n = (String*)order.get(i);
            for (u32 k = (u32)0; k < n.byteLength(); k = k + (u32)1)
                strtab.appendByte(n.byteAt(k));
            strtab.appendByte((u8)0);
            }
        while ((strtab.length() & (u32)7) != (u32)0)
            strtab.appendByte((u8)0);

        _out = new Data();
        put32(MachO.MH_MAGIC_64());
        put32(MachO.CPU_TYPE_ARM64());
        put32((u32)0);
        put32((u32)1); // MH_OBJECT
        put32((u32)4 + lo.count()); // ncmds
        put32(sizeofcmds);
        put32((u32)0);
        put32((u32)0);

        put32((u32)$19);
        put32(segCmd); // LC_SEGMENT_64
        putFixed(String.withCString(""), (u32)16);
        put64((u32)0, (u32)0);
        put64(segSize, (u32)0);
        put64(textOff, (u32)0);
        put64(segSize, (u32)0);
        put32((u32)7);
        put32((u32)7);
        put32(nsects);
        put32((u32)0);

        putFixed(String.withCString("__text"), (u32)16);
        putFixed(String.withCString("__TEXT"), (u32)16);
        put64((u32)0, (u32)0);
        put64(text.length(), (u32)0);
        put32(textOff);
        put32((u32)2); // align 4
        put32(nTextRel != (u32)0 ? textRelOff : (u32)0);
        put32(nTextRel);
        put32((u32)$80000400); // PURE|SOME_INSTRUCTIONS
        put32((u32)0);
        put32((u32)0);
        put32((u32)0);

        putFixed(String.withCString("__data"), (u32)16);
        putFixed(String.withCString("__DATA"), (u32)16);
        put64(text.length(), (u32)0);
        put64(data.length(), (u32)0);
        put32(data.length() != (u32)0 ? dataOff : (u32)0);
        put32((u32)3); // align 8
        put32(nDataRel != (u32)0 ? dataRelOff : (u32)0);
        put32(nDataRel);
        put32((u32)0);
        put32((u32)0);
        put32((u32)0);
        put32((u32)0);

        if (hasMi)
            {
            putFixed(String.withCString("__mod_init_func"), (u32)16);
            putFixed(String.withCString("__DATA"), (u32)16);
            put64(miAddr, (u32)0);
            put64(mi.length(), (u32)0);
            put32(miOff);
            put32((u32)3); // align 8
            put32(nMiRel != (u32)0 ? miRelOff : (u32)0);
            put32(nMiRel);
            put32((u32)9); // S_MOD_INIT_FUNC_POINTERS
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            }
        if (hasEh)
            {
            putFixed(String.withCString("__eh_frame"), (u32)16);
            putFixed(String.withCString("__TEXT"), (u32)16);
            put64(ehAddr, (u32)0);
            put64(eh.length(), (u32)0);
            put32(ehOff);
            put32((u32)3); // align 8
            put32(nEhRel != (u32)0 ? ehRelOff : (u32)0);
            put32(nEhRel);
            put32((u32)$6800000B); // S_COALESCED, no TOC, strip static syms, live support (as clang's)
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            }
        if (hasGcc)
            {
            putFixed(String.withCString("__gcc_except_tab"), (u32)16);
            putFixed(String.withCString("__TEXT"), (u32)16);
            put64(gccAddr, (u32)0);
            put64(gcc.length(), (u32)0);
            put32(gccOff);
            put32((u32)2); // align 4
            put32(nGccRel != (u32)0 ? gccRelOff : (u32)0);
            put32(nGccRel);
            put32((u32)0); // S_REGULAR
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            }

        put32((u32)2);
        put32(symCmd); // LC_SYMTAB
        put32(symOff);
        put32(order.count());
        put32(strOff);
        put32(strtab.length());

        put32((u32)$32);
        put32(buildCmd); // LC_BUILD_VERSION
        // Objects keep their historical macOS 14.0 stamp; an iOS platform set
        // by the caller overrides it, so the default output is unchanged.
        if (_platformId == (u32)1)
            {
            put32((u32)1);
            put32((u32)$000E0000);
            put32((u32)$000E0000);
            }
        else
            {
            put32(_platformId);
            put32(_platformVer);
            put32(_platformVer);
            }
        put32((u32)0); // ntools

        for (u32 i = (u32)0; i < lo.count(); i = i + (u32)1)
            {
            Array* g = (Array*)lo.get(i);
            u32 n = (u32)12;
            for (u32 k = (u32)0; k < g.count(); k = k + (u32)1)
                n = n + ((String*)g.get(k)).byteLength() + (u32)1;
            u32 sz = MachO.roundUp(n, (u32)8);
            put32((u32)$2D);
            put32(sz);          // LC_LINKER_OPTION
            put32(g.count());
            for (u32 k = (u32)0; k < g.count(); k = k + (u32)1)
                {
                String* a = (String*)g.get(k);
                for (u32 c = (u32)0; c < a.byteLength(); c = c + (u32)1)
                    put8((u32)a.byteAt(c));
                put8((u32)0);
                }
            for (u32 c = n; c < sz; c = c + (u32)1)
                put8((u32)0);
            }

        put32((u32)$B);
        put32(dysymCmd); // LC_DYSYMTAB
        put32((u32)0);
        put32(nLocals); // ilocalsym, nlocalsym
        put32(nLocals);
        put32(defText.count() + defData.count());
        put32(nLocals + defText.count() + defData.count());
        put32(undef.count());
        for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
            put32((u32)0);

        padTo(textOff);
        appendSection(text);
        padTo(dataOff);
        appendSection(data);
        if (hasMi)
            {
            padTo(miOff);
            appendSection(mi);
            }
        if (hasEh)
            {
            padTo(ehOff);
            _out.append(eh);
            }
        if (hasGcc)
            {
            padTo(gccOff);
            _out.append(gcc);
            }
        _out.append(textRel);
        _out.append(dataRel);
        _out.append(miRel);
        _out.append(ehRel);
        _out.append(gccRel);
        padTo(symOff);
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            {
            String* n = (String*)order.get(i);
            // ltmp_eh: the __eh_frame's start, a local of that section.
            // ltmp_gcc: __gcc_except_tab's start, a local of that section.
            if (hasGcc && n.hasPrefix(String.withCString("GCC_except_table_xc")))
                {
                u32 li = (u32)0;
                for (u32 k = (u32)19; k < n.byteLength(); k = k + (u32)1) li = li * (u32)10 + (u32)(n.byteAt(k) - (u8)'0');
                put32(((Number*)strx.get(i)).asU32());
                put8((u32)$0E);
                put8((hasMi ? (u32)4 : (u32)3) + (u32)1);
                put8((u32)0);
                put8((u32)0);
                put64(gccAddr + ((Number*)lsdaOffs.get(li)).asU32(), (u32)0);
                continue;
                }
            if (hasGcc && n.equals(gccSym))
                {
                put32(((Number*)strx.get(i)).asU32());
                put8((u32)$0E);
                put8((hasMi ? (u32)4 : (u32)3) + (u32)1);
                put8((u32)0);
                put8((u32)0);
                put64(gccAddr, (u32)0);
                continue;
                }
            if (hasEh && n.equals(ehSym))
                {
                put32(((Number*)strx.get(i)).asU32());
                put8((u32)$0E);
                put8(hasMi ? (u32)4 : (u32)3);
                put8((u32)0);
                put8((u32)0);
                put64(ehAddr, (u32)0);
                continue;
                }
            Object* at = symbols.get((Hashable*)n);
            bool isUndef = at == (Object*)0;
            bool inData = dataSet.has(n);
            bool isExt = exports == (Array*)0 || exportSet.has(n);
            Array* common = (Array*)commons.get((Hashable*)n); // [size, log2align] or 0
            put32(((Number*)strx.get(i)).asU32());
            put8(isUndef ? (u32)$01 : (isExt ? (u32)$0F : (u32)$0E)); // N_UNDF|N_EXT : N_SECT[|N_EXT]
            put8(isUndef ? (u32)0 : (inData ? (u32)2 : (u32)1));      // section, 1-based
            // A COMMON carries its alignment in n_desc (GET_COMM_ALIGN: log2
            // align in bits 8-11) and its SIZE in n_value; a plain undef zeroes.
            u32 desc = (common != (Array*)0) ? ((((Number*)common.get((u32)1)).asU32() & (u32)$0F) << (u32)8) : (u32)0;
            put8(desc & (u32)$FF);
            put8((desc >> (u32)8) & (u32)$FF); // n_desc
            u32 value = (u32)0;
            if (common != (Array*)0)
                {
                value = ((Number*)common.get((u32)0)).asU32();
                }
            else if (!isUndef)
                {
                value = ((Number*)at).asU32();
                // A __data symbol's value is an offset into the SEGMENT, and
                // __data follows __text in it.
                if (inData)
                    value = value + text.length();
                }
            put64(value, (u32)0);
            }
        _out.append(strtab);
        return _out;
        }

    static void put32In(Data* b, u32 v)
        {
        b.appendByte((u8)(v & (u32)$FF));
        b.appendByte((u8)((v >> (u32)8) & (u32)$FF));
        b.appendByte((u8)((v >> (u32)16) & (u32)$FF));
        b.appendByte((u8)((v >> (u32)24) & (u32)$FF));
        }

    // Byte order of the name, what `compare:` gives and what makes the file
    // reproducible. The library's quicksort, not an insertion sort: an object
    // with tens of thousands of symbols spent minutes here. Equal names are
    // byte-identical, so their relative order cannot show in the output.
    static void sortNames(Array* a)
        {
        a.sort();
        }

    // ── Mach-O constants ─────────────────────────────────────────────────
    //
    // Spelled here so the writer needs no system header — the whole point of
    // the exercise is that nothing outside this tree is consulted.
    static u32 MH_MAGIC_64(void)
        {
        return (u32)$FEEDFACF;
        }
    static u32 CPU_TYPE_ARM64(void)
        {
        return (u32)$0100000C;
        }
    static u32 VM_READ(void)
        {
        return (u32)1;
        }
    static u32 VM_WRITE(void)
        {
        return (u32)2;
        }
    static u32 VM_EXEC(void)
        {
        return (u32)4;
        }

    // ── The executable ───────────────────────────────────────────────────
    //
    // `text`, `data`, `symbols`, `dataSyms` and `fixups` are exactly what the
    // assembler produced. A Branch26 fixup whose target is not a defined
    // symbol becomes a libSystem import: a __stubs entry jumping through a
    // __got slot, bound at load by the LC_DYLD_INFO bind stream.
    Array* _imports;   // String@
    Map* _importIndex; // name -> index
    // A direct @PAGE/@PAGEOFF pair naming a symbol a library defines (#350).
    // Where every PAGEOFF use is an `add` (the address is taken), the pair
    // goes through the import's GOT slot: the adrp names the slot's page and
    // the add becomes a load of the slot. A load or store straight from the
    // symbol has no room for that extra load, so it is refused, named.
    Map* _pageGot;      // symbol -> symbol, the pairs rewritten through the GOT
    Array* _badPage;    // [symbol, function]@ for the refused ones

    Array* unreachableImports(void)
        {
        return _badPage == (Array*)0 ? new Array() : _badPage;
        }

    // Fixups that do not fit the instruction they patch (#285): a branch out
    // of range or unaligned, a page offset not aligned to the access. They
    // were written masked, which loads the wrong bytes or jumps elsewhere;
    // the driver now refuses the link with these messages.
    Array* _linkErrors;
    Array* linkErrors(void)
        {
        return _linkErrors == (Array*)0 ? new Array() : _linkErrors;
        }
    void linkError(String* what, String* sym)
        {
        if (_linkErrors == (Array*)0)
            _linkErrors = new Array();
        String* m = String.withString(what);
        m.appendCString(" '");
        m.append(sym != (String*)0 && sym.hasPrefix(String.withCString("_")) ? sym.substringFromByte((u32)1) : sym);
        m.appendCString("'");
        _linkErrors.add((Object*)m);
        }

    // A b/bl displacement in bytes: 4-aligned, within the 26-bit word range.
    bool branchFits(i32 delta, String* sym)
        {
        if ((delta & (i32)3) != (i32)0)
            {
            linkError(String.withCString("unaligned branch to"), sym);
            return false;
            }
        i32 imm = delta >> (i32)2;
        if (imm < (i32)-33554432 || imm >= (i32)33554432)
            {
            linkError(String.withCString("branch out of the +-128 MB range to"), sym);
            return false;
            }
        return true;
        }

    // A load or store's page offset must be a multiple of its access size
    // (2^scale), or the scaled imm12 drops the low bits.
    bool lo12Aligned(u32 target, u32 scale, String* sym)
        {
        if (scale == (u32)0 || ((target & (u32)$FFF) & (((u32)1 << scale) - (u32)1)) == (u32)0)
            return true;
        String* w = String.withFormat("a load or store of %u bytes through @PAGEOFF is not aligned to", (u32)1 << scale);
        linkError(w, sym);
        return false;
        }

    // `add Xd, Xn, #imm` (64-bit, unshifted): the address form of PAGEOFF.
    static bool isAddImm64(u32 w)
        {
        return (w & (u32)$FFC00000) == (u32)$91000000;
        }

    void classifyPageImports(Array* fixups, Map* symbols, Array* dataSyms, SectionBytes* text)
        {
        _pageGot = new Map();
        _badPage = new Array();
        Map* bad = new Map();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            Arm64Fixup* f = (Arm64Fixup*)fixups.get(i);
            if (f.kind() != (u32)FIXUP_PAGE21 && f.kind() != (u32)FIXUP_PAGEOFF12)
                continue;
            if (symbols.get((Hashable*)f.symbol()) != (Object*)0 || isDsoHandle(f.symbol()))
                continue;
            if (f.kind() == (u32)FIXUP_PAGEOFF12 && !isAddImm64(rdw(text, f.offset())))
                {
                if (bad.get((Hashable*)f.symbol()) == (Object*)0)
                    {
                    bad.set((Hashable*)f.symbol(), (Object*)f.symbol());
                    // The symbol, then the function the reference is in.
                    Array* pair = new Array();
                    pair.add((Object*)f.symbol());
                    String* fn = MachO.functionAt(symbols, dataSyms, f.offset());
                    pair.add((Object*)(fn != (String*)0 ? fn : String.withCString("")));
                    _badPage.add((Object*)pair);
                    }
                continue;
                }
            _pageGot.set((Hashable*)f.symbol(), (Object*)f.symbol());
            }
        // A symbol with any refused use is not rewritten at all.
        Array* names = bad.allKeys();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            _pageGot.remove((Hashable*)names.get(i));
        }

    // The text symbol whose code holds `off`: the one at the greatest
    // offset not past it.
    static String* functionAt(Map* symbols, Array* dataSyms, u32 off)
        {
        Map* data = new Map();
        for (u32 i = (u32)0; i < dataSyms.count(); i = i + (u32)1)
            data.set((Hashable*)dataSyms.get(i), dataSyms.get(i));
        Array* names = symbols.allKeys();
        String* best = (String*)0;
        u32 at = (u32)0;
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* n = (String*)names.get(i);
            // A data symbol, or an assembler-local label (`L…`), is not a function.
            if (data.get((Hashable*)n) != (Object*)0 || n.hasPrefix(String.withCString("L")))
                continue;
            u32 o = ((Number*)symbols.get((Hashable*)n)).asU32();
            if (o <= off && (best == (String*)0 || o > at || (o == at && n.compare(best) < (i32)0)))
                {
                best = n;
                at = o;
                }
            }
        return best;
        }

    // `___dso_handle`: ld64 defines it in every image as the image's own
    // Mach-O header, and a C++ global constructor passes its address to
    // __cxa_atexit. It is never an import (libSystem has none to give); a
    // reference to it is the header, offset 0 of the image.
    static bool isDsoHandle(String* name)
        {
        return name != (String*)0 && name.equals(String.withCString("___dso_handle"));
        }

    // A fixup to ___dso_handle that this image does not define itself.
    static bool dsoFixup(Arm64Fixup* f, Map* symbols)
        {
        return isDsoHandle(f.symbol()) && symbols.get((Hashable*)f.symbol()) == (Object*)0;
        }

    bool pageImport(Arm64Fixup* f)
        {
        return (f.kind() == (u32)FIXUP_PAGE21 || f.kind() == (u32)FIXUP_PAGEOFF12)
            && _pageGot != (Map*)0 && _pageGot.get((Hashable*)f.symbol()) != (Object*)0;
        }
    Array* _dataBinds; // Arm64Fixup@ — undefined-symbol __data slots (finding #7)
    Set* _interposed;  // a library's standard-library state another library may carry too (#1696)
    // Bug 069 / 138: the ObjC metadata sections carved out of the data blob
    // by the linker's repartition (MachOObjcRange@, FINAL blob coordinates).
    // Each gets its own section header inside __DATA, name and flags carried
    // from the input object, so the runtime finds its metadata by section
    // identity. Empty for a link with no ObjC content — nothing changes.
    Array* _objcSects;

    void executable(SectionBytes* text, u32 entryOffset, Map* symbols,
                    SectionBytes* data, Array* dataSyms, Array* fixups)
        {
        executable(text, entryOffset, symbols, data, dataSyms, fixups, (u32)0, (Array*)0);
        }
    void executable(SectionBytes* text, u32 entryOffset, Map* symbols,
                    SectionBytes* data, Array* dataSyms, Array* fixups, u32 modInitLength)
        {
        executable(text, entryOffset, symbols, data, dataSyms, fixups, modInitLength, (Array*)0);
        }
    u32 objcSectCount(void)
        {
        return _objcSects == (Array*)0 ? (u32)0 : _objcSects.count();
        }
    // MH_HAS_TLV_DESCRIPTORS when the image has thread-local descriptors:
    // dyld sets up thread-local storage only for an image that says so.
    u32 tlvHeaderFlag(void)
        {
        for (u32 i = (u32)0; _objcSects != (Array*)0 && i < _objcSects.count(); i = i + (u32)1)
            if ((((MachOObjcRange*)_objcSects.get(i)).flags() & (u32)$FF) == (u32)$13)
                return (u32)$800000;
        return (u32)0;
        }
    // A thread-local descriptor's offset word (FIXUP_TLVOFF64): the target's
    // offset from the start of the per-thread template, the __thread_data
    // section. Written as is; dyld does not slide it.
    void putTlvOffset(SectionBytes* dat, Arm64Fixup* f, u32 s, u32 dataProgOffset)
        {
        u32 t0 = (u32)0;
        for (u32 i = (u32)0; _objcSects != (Array*)0 && i < _objcSects.count(); i = i + (u32)1)
            {
            MachOObjcRange* r = (MachOObjcRange*)_objcSects.get(i);
            if ((r.flags() & (u32)$FF) == (u32)$11)
                {
                t0 = dataProgOffset + r.off();
                break;
                }
            }
        u32 v = s - t0;
        for (u32 b = (u32)0; b < (u32)8; b = b + (u32)1)
            dat.setByteAt(f.offset() + b, (u8)(b < (u32)4 ? ((v >> ((u32)8 * b)) & (u32)$FF) : (u32)0));
        }

    // The ObjC sections sit between the ordinary data and the mod-init tail,
    // so __data ends where the first of them begins.
    u32 dataOnlyBefore(u32 dOnly)
        {
        for (u32 i = (u32)0; _objcSects != (Array*)0 && i < _objcSects.count(); i = i + (u32)1)
            {
            MachOObjcRange* r = (MachOObjcRange*)_objcSects.get(i);
            if (r.off() < dOnly)
                dOnly = r.off();
            }
        return dOnly;
        }
    // One section header per ObjC section, emitted inside __DATA's span
    // (the blob lives there; the runtime keys on the section NAME).
    // `base` is the address of blob offset 0 for this image kind.
    void putObjcSects(u64 base, u32 dataProgOffset, bool addr)
        {
        for (u32 i = (u32)0; _objcSects != (Array*)0 && i < _objcSects.count(); i = i + (u32)1)
            {
            MachOObjcRange* r = (MachOObjcRange*)_objcSects.get(i);
            putFixed(r.name(), (u32)16);
            putName((u32)4, (u32)16); // name, __DATA
            if (addr)
                putAddr(dataProgOffset + r.off());
            else
                put64(dataProgOffset + r.off(), (u32)0);
            put64(r.size(), (u32)0);
            put32(dataProgOffset + r.off());
            put32((u32)3);
            put32((u32)0);
            put32((u32)0);
            put32(r.flags());
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            }
        }

    // `modInitLength` is how many bytes at the END of `data` are the
    // __mod_init_func pointer array (bug 066). They get their own
    // S_MOD_INIT_FUNC_POINTERS section: the bytes and addresses do not move,
    // but without that section type dyld treats them as inert data and no
    // load-time constructor ever runs.
    void executable(SectionBytes* text, u32 entryOffset, Map* symbols,
                    SectionBytes* data, Array* dataSyms, Array* fixups, u32 modInitLength,
                    Array* objcSects)
        {
        executable(text, entryOffset, symbols, data, dataSyms, fixups, modInitLength, objcSects, (u32)0);
        }
    // bssLength (bug 642): bytes of zero-initialised storage (the COMMON
    // symbols) that take no room in the file — a __bss zero-fill section after
    // __got. Its symbols are data symbols whose offsets lie past data.length().
    void executable(SectionBytes* text, u32 entryOffset, Map* symbols,
                    SectionBytes* data, Array* dataSyms, Array* fixups, u32 modInitLength,
                    Array* objcSects, u32 bssLength)
        {
        _objcSects = objcSects;
        gMachODataSet = Set.withArray(dataSyms);
        gMachOExportSet = new Set();
        bool hasData = data.length() > (u32)0;
        bool hasBss = bssLength > (u32)0;
        gMachOBssFrom = hasBss ? data.length() : (u32)$FFFFFFFF;
        u32 miLen = modInitLength <= data.length() ? modInitLength : (u32)0;
        u32 dOnly = dataOnlyBefore(data.length() - miLen);
        bool hasModInit = miLen > (u32)0;
        bool hasDataSect = dOnly > (u32)0;

        // 1. Imports — the calls this image cannot resolve itself.
        classifyPageImports(fixups, symbols, dataSyms, text);
        _imports = new Array();
        _importIndex = new Map();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            Arm64Fixup* f = (Arm64Fixup*)fixups.get(i);
            // A pointer slot in __data holding an UNDEFINED symbol's address
            // needs an import too — it binds in place (finding #7; the slot
            // used to link as null with no diagnostic).
            bool wants = f.kind() == (u32)FIXUP_BRANCH26 || f.kind() == (u32)FIXUP_GOTPAGE21 || f.kind() == (u32)FIXUP_GOTPAGEOFF12 || f.kind() == (u32)FIXUP_POINTER64
                      || pageImport(f);
            if (!wants || dsoFixup(f, symbols))
                continue;
            if (symbols.get((Hashable*)f.symbol()) != (Object*)0)
                continue;
            if (_importIndex.get((Hashable*)f.symbol()) != (Object*)0)
                continue;
            _importIndex.set((Hashable*)f.symbol(), (Object*)Number.withU32(_imports.count()));
            _imports.add((Object*)f.symbol());
            }
        u32 nimp = _imports.count();
        bool hasImp = nimp > (u32)0;
        bool hasDataSeg = hasData || hasImp || hasBss;
        // The objects' FDEs (MachOLink: xcc's own functions from C/C++ input,
        // whose frame keeps its saves above the frame record, which the
        // compact encodings cannot say): each goes in __eh_frame, and its
        // function gets a DWARF-mode __unwind_info entry pointing at it.
        Array* ehFdes = MachOFdes.pending();
        MachOFdes.setPending((Array*)0);
        bool ehOn = ehFdes != (Array*)0;
        Array* ehAt = new Array();
        u32 ehSize = ehOn ? MachO.ehFrameFrom(ehFdes, (u64)0, (u64)0, ehAt).length() : (u32)0;
        // The objects' unwind entries (MachOLink), which __unwind_info holds.
        Array* uw = MachOUnwind.pending();
        MachOUnwind.setPending((Array*)0);
        // The objects' own DWARF-mode entries: their FDE's offset in this
        // image's table.
        for (u32 i = (u32)0; uw != (Array*)0 && i < uw.count(); i = i + (u32)1)
            {
            MachOUnwindRec* r = (MachOUnwindRec*)uw.get(i);
            if (r.fde() != (u32)0 && ehOn && r.fde() - (u32)1 < ehAt.count())
                r.setEnc((u32)$03000000 | (((Number*)ehAt.get(r.fde() - (u32)1)).asU32() & (u32)$00FFFFFF));
            else if (r.fde() != (u32)0)
                r.setEnc((u32)0);
            }
        if (ehOn)
            {
            if (uw == (Array*)0)
                uw = new Array();
            u32 nObj = uw.count();
            // The objects' entries by start, each with the furthest end of
            // those up to it: an FDE's function is covered when the last
            // entry starting at or before it has that end past it (#335; each
            // FDE used to be checked against every entry).
            Array* cover = new Array();
            Array* starts = new Array();
            for (u32 k = 0; k < nObj; k = k + 1)
                {
                MachOUnwindRec* r = (MachOUnwindRec*)uw.get(k);
                cover.add((Object*)Number.withU32(r.fn() + r.len()));
                starts.add((Object*)Number.withU32(r.fn()));
                }
            SortStable.byU32(cover, starts);
            u32 reach = 0;
            for (u32 k = 0; k < nObj; k = k + 1)
                {
                u32 e = ((Number*)cover.get(k)).asU32();
                if (k == 0 || e > reach)
                    reach = e;
                cover.set(k, (Object*)Number.withU32(reach));
                }
            for (u32 i = (u32)0; i < ehFdes.count(); i = i + (u32)1)
                {
                MachOFde* f = (MachOFde*)ehFdes.get(i);
                u32 lo = 0;
                u32 hi = nObj;
                while (lo < hi)
                    {
                    u32 mid = lo + (hi - lo) / 2;
                    if (((Number*)starts.get(mid)).asU32() <= f.fn())
                        lo = mid + 1;
                    else
                        hi = mid;
                    }
                bool covered = lo > 0 && f.fn() < ((Number*)cover.get(lo - 1)).asU32();
                if (!covered && f.len() > (u32)0)
                    uw.add((Object*)MachOUnwindRec.with(f.fn(), f.len(),
                                                         (u32)$03000000 | (((Number*)ehAt.get(i)).asU32() & (u32)$00FFFFFF), (u32)0, (u32)0));
                }
            }
        Array* uwRows = uw != (Array*)0 ? MachO.unwindRows(uw, text.length()) : (Array*)0;
        Array* uwPers = uw != (Array*)0 ? MachO.unwindPersonalities(uw) : (Array*)0;
        u32 unwindSize = uwRows != (Array*)0 ? MachO.unwindInfoSize(uwRows, uwPers) : (u32)0;
        gMachOTextExtra = (unwindSize > (u32)0 ? (u32)1 : (u32)0) + (ehSize > (u32)0 ? (u32)1 : (u32)0);

        // 2. Layout. The vmaddr of everything is VMBASE + its file offset, so
        //    a single set of offsets describes both.
        u32 textOffset = (u32)MACHO_PAGE; // header slack for the signature
        u32 stubsOffset = roundUp(textOffset + text.length(), (u32)4);
        u32 stubsSize = nimp * (u32)STUB_SZ;
        u32 unwindOffset = roundUp(stubsOffset + stubsSize, (u32)4);
        u32 ehOffset = roundUp(unwindOffset + unwindSize, (u32)8);
        u32 textSegEnd = roundUp(ehSize > (u32)0 ? ehOffset + ehSize : unwindOffset + unwindSize, (u32)MACHO_PAGE);
        u32 dataSegFileOff = textSegEnd;
        u32 dataProgOffset = dataSegFileOff;
        u32 gotOffset = roundUp(dataProgOffset + (hasData ? data.length() : (u32)0), (u32)8);
        u32 gotSize = nimp * (u32)GOT_SZ;
        u32 dataSegEnd = hasDataSeg ? roundUp(gotOffset + gotSize, (u32)MACHO_PAGE) : textSegEnd;
        u32 gotOffInSeg = gotOffset - dataSegFileOff;
        // __bss follows __got in memory and takes no file bytes: the segment's
        // vmsize grows past its filesize, and every later segment's vmaddr
        // moves up by the same page-rounded amount (bug 642).
        // On a page: a common's alignment is kept from the start of the run
        // (Arm64Asm.allocateBss), and a 16 KB one (a gpu-globals array) must
        // land on a 16 KB address. Zero-fill, so no file bytes.
        u32 bssOff = roundUp(gotOffset + gotSize, (u32)MACHO_PAGE);
        u32 dataSegVmEnd = hasBss ? roundUp(bssOff + bssLength, (u32)MACHO_PAGE) : dataSegEnd;
        u32 vmShift = dataSegVmEnd - dataSegEnd;
        gMachOBssBase = bssOff;
        // __bss is the LAST section of __DATA, so its ordinal is the count.
        gMachOBssSect = (u32)1 + (hasImp ? (u32)1 : (u32)0) + gMachOTextExtra + (hasDataSect ? (u32)1 : (u32)0) + objcSectCount()
                      + (hasModInit ? (u32)1 : (u32)0) + (hasImp ? (u32)1 : (u32)0) + (u32)1;
        // -g: the DWARF the assembler recorded goes in a __DWARF segment
        // between __DATA and __LINKEDIT, where lldb reads it from the
        // executable itself.
        DwarfWriter* dwarf = DwarfWriter.pending();
        DwarfWriter.setPending((DwarfWriter*)0);
        // Frame records alone (C/C++ input without -g) are for the unwind
        // tables, not debug information.
        if (dwarf != (DwarfWriter*)0 && !dwarf.hasRows())
            dwarf = (DwarfWriter*)0;
        u32 dwarfOff = dataSegEnd;
        u32 dwarfSize = (u32)0;
        if (dwarf != (DwarfWriter*)0)
            {
            Array* fnNames = new Array();
            Array* fnOffs = new Array();
            DwarfWriter.functionsOf(symbols, dataSyms, String.withCString("_"), (u32)$FFFF_FFFF,
                                    fnNames, fnOffs);
            dwarf.build(((u64)1 << (u64)32) + (u64)textOffset, text.length(), fnNames, fnOffs,
                        (u32)4, (u32)29);
            dwarfSize = dwarf.totalSize();
            }
        u32 linkeditOff = dwarf != (DwarfWriter*)0 ? roundUp(dwarfOff + dwarfSize, (u32)MACHO_PAGE) : dataSegEnd;

        // 3. Patch the fixups. Both the target and the reference site carry the
        //    same VMBASE, so page deltas cancel it and this is all 32-bit.
        SectionBytes* txt = text.copy();
        SectionBytes* dat = data.copy();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            Arm64Fixup* f = (Arm64Fixup*)fixups.get(i);
            bool defined = symbols.get((Hashable*)f.symbol()) != (Object*)0;
            u32 site = textOffset + f.offset();
            if (dsoFixup(f, symbols))
                {
                // The image's own header, at offset 0 (see isDsoHandle). A GOT
                // pair is relaxed to the address, as for any symbol the image
                // defines.
                u32 s = (u32)f.addend();
                if (f.kind() == (u32)FIXUP_PAGE21 || f.kind() == (u32)FIXUP_GOTPAGE21)
                    patchAdrp(txt, f.offset(), s, site);
                else if (f.kind() == (u32)FIXUP_PAGEOFF12)
                    wrw(txt, f.offset(), (rdw(txt, f.offset()) & ~((u32)$FFF << (u32)10)) | (((s & (u32)$FFF) >> f.scale()) << (u32)10));
                else if (f.kind() == (u32)FIXUP_GOTPAGEOFF12)
                    wrw(txt, f.offset(), (u32)$91000000 | ((s & (u32)$FFF) << (u32)10) | (rdw(txt, f.offset()) & (u32)$3FF));
                continue;
                }
            if (f.kind() == (u32)FIXUP_BRANCH26 && !defined)
                {
                u32 idx = ((Number*)_importIndex.get((Hashable*)f.symbol())).asU32();
                u32 stub = stubsOffset + idx * (u32)STUB_SZ;
                i32 rel = ((i32)stub - (i32)site) >> (i32)2;
                if (branchFits((i32)stub - (i32)site, f.symbol()))
                    wrw(txt, f.offset(), (rdw(txt, f.offset()) & (u32)$FC000000) | ((u32)rel & (u32)$03FFFFFF));
                }
            else if (f.kind() == (u32)FIXUP_BRANCH26)
                {
                u32 s = symOffset(symbols, dataSyms, f.symbol(), textOffset, dataProgOffset);
                i32 rel = (((i32)s + f.addend()) - (i32)site) >> (i32)2;
                if (branchFits(((i32)s + f.addend()) - (i32)site, f.symbol()))
                    wrw(txt, f.offset(), (rdw(txt, f.offset()) & (u32)$FC000000) | ((u32)rel & (u32)$03FFFFFF));
                }
            else if (f.kind() == (u32)FIXUP_PAGE21 && defined)
                {
                u32 s = symOffset(symbols, dataSyms, f.symbol(), textOffset, dataProgOffset) + (u32)f.addend();
                patchAdrp(txt, f.offset(), s, site);
                }
            else if (f.kind() == (u32)FIXUP_PAGEOFF12 && defined)
                {
                u32 s = symOffset(symbols, dataSyms, f.symbol(), textOffset, dataProgOffset) + (u32)f.addend();
                u32 imm12 = (s & (u32)$FFF) >> f.scale();
                if (lo12Aligned(s, f.scale(), f.symbol()))
                    wrw(txt, f.offset(), (rdw(txt, f.offset()) & ~((u32)$FFF << (u32)10)) | (imm12 << (u32)10));
                }
            else if (f.kind() == (u32)FIXUP_PAGE21 && pageImport(f))
                {
                // Through the GOT (#350): the slot's page.
                u32 slot = gotOffset + ((Number*)_importIndex.get((Hashable*)f.symbol())).asU32() * (u32)GOT_SZ;
                patchAdrp(txt, f.offset(), slot, site);
                }
            else if (f.kind() == (u32)FIXUP_PAGEOFF12 && pageImport(f))
                {
                // `add Xd, Xn, #off` becomes `ldr Xd, [Xn, #slot]`: the
                // address the add would have formed, read from the slot.
                u32 slot = gotOffset + ((Number*)_importIndex.get((Hashable*)f.symbol())).asU32() * (u32)GOT_SZ;
                u32 w = rdw(txt, f.offset());
                u32 ld = (u32)$F9400000 | (((slot & (u32)$FFF) >> (u32)3) << (u32)10) | (w & (u32)$3FF);
                wrw(txt, f.offset(), ld);
                }
            else if (f.kind() == (u32)FIXUP_GOTPAGE21 && defined)
                {
                // A GOT pair naming a symbol this image defines is relaxed to
                // the symbol itself, as ld64 does: the adrp takes its page and
                // the load (below) becomes an add. It used to be left zero,
                // reading the start of the code page (#350).
                u32 s = symOffset(symbols, dataSyms, f.symbol(), textOffset, dataProgOffset) + (u32)f.addend();
                patchAdrp(txt, f.offset(), s, site);
                }
            else if (f.kind() == (u32)FIXUP_GOTPAGEOFF12 && defined)
                {
                // `ldr Xt, [Xn, #off]` becomes `add Xt, Xn, #pageoff(sym)`.
                u32 s = symOffset(symbols, dataSyms, f.symbol(), textOffset, dataProgOffset) + (u32)f.addend();
                u32 w = rdw(txt, f.offset());
                wrw(txt, f.offset(), (u32)$91000000 | ((s & (u32)$FFF) << (u32)10) | (w & (u32)$3FF));
                }
            else if (f.kind() == (u32)FIXUP_GOTPAGE21 && !defined)
                {
                u32 slot = gotOffset + ((Number*)_importIndex.get((Hashable*)f.symbol())).asU32() * (u32)GOT_SZ;
                patchAdrp(txt, f.offset(), slot, site);
                }
            else if (f.kind() == (u32)FIXUP_GOTPAGEOFF12 && !defined)
                {
                u32 slot = gotOffset + ((Number*)_importIndex.get((Hashable*)f.symbol())).asU32() * (u32)GOT_SZ;
                wrw(txt, f.offset(), (rdw(txt, f.offset()) & ~((u32)$FFF << (u32)10)) | (((slot & (u32)$FFF) >> (u32)3) << (u32)10));
                }
            }

        // 3b. `.quad <symbol>` slots in __data hold an UNSLID address; dyld
        //     adds the slide, which is what the rebase stream asks it to do.
        //     An UNDEFINED symbol's slot stays zero and gets a dyld BIND
        //     instead (finding #7) — dyld writes the address at load.
        Array* rebaseOffs = new Array();
        _dataBinds = new Array();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            Arm64Fixup* f = (Arm64Fixup*)fixups.get(i);
            if (f.kind() == (u32)FIXUP_PREL32 && symbols.get((Hashable*)f.symbol()) != (Object*)0)
                {
                // `target - here` in data (an exception table's type entry
                // to its pointer slot): both in the image, no slide.
                u32 t = symOffset(symbols, dataSyms, f.symbol(), textOffset, dataProgOffset) + (u32)f.addend();
                u32 v = t - (dataProgOffset + f.offset());
                for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
                    dat.setByteAt(f.offset() + b, (u8)((v >> ((u32)8 * b)) & (u32)$FF));
                continue;
                }
            if (f.kind() == (u32)FIXUP_TLVOFF64)
                {
                putTlvOffset(dat, f, symOffset(symbols, dataSyms, f.symbol(), textOffset, dataProgOffset) + (u32)f.addend(), dataProgOffset);
                continue;
                }
            if (f.kind() != (u32)FIXUP_POINTER64)
                continue;
            bool dso = dsoFixup(f, symbols);
            if (symbols.get((Hashable*)f.symbol()) == (Object*)0 && !dso)
                {
                if (_importIndex.get((Hashable*)f.symbol()) != (Object*)0)
                    _dataBinds.add((Object*)f);
                continue;
                }
            // ___dso_handle: the image's header, offset 0 (isDsoHandle).
            u32 s = dso ? (u32)f.addend() : symOffset(symbols, dataSyms, f.symbol(), textOffset, dataProgOffset) + (u32)f.addend();
            for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
                dat.setByteAt(f.offset() + b, (u8)((s >> ((u32)8 * b)) & (u32)$FF));
            dat.setByteAt(f.offset() + (u32)4, (u8)((u32)1)); // VMBASE high half
            for (u32 b = (u32)5; b < (u32)8; b = b + (u32)1)
                dat.setByteAt(f.offset() + b, (u8)((u32)0));
            rebaseOffs.add((Object*)Number.withU32(f.offset()));
            }
        bool hasRebase = rebaseOffs.count() > (u32)0;
        sortNumbers(rebaseOffs);
        sortBindsByOffset(_dataBinds);

        MachOLayout* L = new MachOLayout();
        L.unwindOffset = unwindOffset;
        L.unwindSize = unwindSize;
        L.ehOffset = ehOffset;
        L.ehSize = ehSize;
        L.ehBytes = ehSize > (u32)0
                  ? MachO.ehFrameWith(ehFdes, ((u64)1 << (u64)32) + (u64)ehOffset, ((u64)1 << (u64)32) + (u64)textOffset, new Array(),
                                      symbols, dataSyms, textOffset, dataProgOffset)
                  : (Data*)0;
        L.unwindBytes = unwindSize > (u32)0
                      ? MachO.unwindInfo(uwRows, uwPers, symbols, dataSyms, textOffset, dataProgOffset, text.length())
                      : (Data*)0;
        L.textOffset = textOffset;
        L.stubsOffset = stubsOffset;
        L.stubsSize = stubsSize;
        L.textSegEnd = textSegEnd;
        L.dataSegFileOff = dataSegFileOff;
        L.dataProgOffset = dataProgOffset;
        L.gotOffset = gotOffset;
        L.gotSize = gotSize;
        L.dataSegEnd = dataSegEnd;
        L.gotOffInSeg = gotOffInSeg;
        L.linkeditOff = linkeditOff;
        L.dwarf = dwarf;
        L.dwarfOff = dwarfOff;
        L.dwarfSize = dwarfSize;
        L.entryOffset = entryOffset;
        L.hasData = hasData;
        L.hasImp = hasImp;
        L.hasModInit = hasModInit;
        L.hasDataSect = hasDataSect;
        L.miLen = miLen;
        L.dOnly = dOnly;
        L.miOff = data.length() - miLen;
        L.hasDataSeg = hasDataSeg;
        L.hasRebase = hasRebase;
        L.hasBss = hasBss;
        L.bssOff = bssOff;
        L.bssLength = bssLength;
        L.dataSegVmEnd = dataSegVmEnd;
        L.vmShift = vmShift;
        buildImage(txt, dat, symbols, dataSyms, rebaseOffs, L);
        }

    // A library's standard-library state another library may carry too
    // (#1696; its `.weak_definition` names). The library still defines and
    // exports it, but uses it as an import: its code through a GOT slot, a
    // pointer in its data bound in place, each bound FLAT, so dyld finds the
    // first copy in load order and every library carrying it uses that one.
    void setInterposed(Set* names) { _interposed = names; }

    // Defined here, and used as the image's own: not interposed (#1696).
    bool ownDef(Map* symbols, String* name)
        {
        if (symbols.get((Hashable*)name) == (Object*)0)
            return false;
        return _interposed == (Set*)0 || !_interposed.contains((Hashable*)name);
        }

    // ── The DYLIB ────────────────────────────────────────────────────────
    //
    // The same image as an executable with four differences that matter, and
    // one that is the whole point:
    //   * based at 0, not VMBASE, and with no __PAGEZERO — so __DATA is
    //     segment 1 and every address IS its file offset;
    //   * MH_DYLIB with LC_ID_DYLIB in place of LC_MAIN — no entry point;
    //   * an import binds to the library it imports that exports it (setDeps,
    //     bug 440), and otherwise FLAT, because it may come from a dependency
    //     whose LC_LOAD_DYLIB lives on the client, not here;
    //   * an optional read-only `__XTC,__iface` section carrying the module
    //     interface, so `#import <X>` reads the types out of the binary
    //     rather than a side file that can go missing.
    // …and the point: an EXPORT TRIE. dyld resolves a client's import by
    // walking it, so a name missing from it does not exist however many nlist
    // entries mention it.
    void dylib(SectionBytes* text, String* installName, Array* exports, Array* iface,
               Map* symbols, SectionBytes* data, Array* dataSyms, Array* fixups,
               u32 modInitLength)
        {
        dylib(text, installName, exports, iface, symbols, data, dataSyms, fixups,
              modInitLength, (Array*)0);
        }
    void dylib(SectionBytes* text, String* installName, Array* exports, Array* iface,
               Map* symbols, SectionBytes* data, Array* dataSyms, Array* fixups,
               u32 modInitLength, Array* objcSects)
        {
        dylib(text, installName, exports, iface, symbols, data, dataSyms, fixups,
              modInitLength, objcSects, (u32)0);
        }
    void setTwoLevel(bool b)    { _twoLevel = b; }
    // bssLength: as the executable's (bug 642).
    void dylib(SectionBytes* text, String* installName, Array* exports, Array* iface,
               Map* symbols, SectionBytes* data, Array* dataSyms, Array* fixups,
               u32 modInitLength, Array* objcSects, u32 bssLength)
        {
        _objcSects = objcSects;
        gMachODataSet = Set.withArray(dataSyms);
        gMachOExportSet = Set.withArray(exports);
        _dataSegIdx = (u32)1; // no __PAGEZERO: __TEXT=0, __DATA=1
        gMachOTextExtra = (u32)0;
        _baseHi = (u32)0;     // based at 0; the loader slides it
        _flatBind = !_twoLevel;

        bool hasData = data.length() > (u32)0;
        bool hasBss = bssLength > (u32)0;
        gMachOBssFrom = hasBss ? data.length() : (u32)$FFFFFFFF;
        u32 miLen = modInitLength <= data.length() ? modInitLength : (u32)0;
        u32 dOnly = dataOnlyBefore(data.length() - miLen);
        bool hasModInit = miLen > (u32)0;
        bool hasDataSect = dOnly > (u32)0;
        bool hasIface = iface != (Array*)0 && iface.count() > (u32)0;

        // 1. Imports — identical rule to the executable's.
        classifyPageImports(fixups, symbols, dataSyms, text);
        _imports = new Array();
        _importIndex = new Map();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            Arm64Fixup* f = (Arm64Fixup*)fixups.get(i);
            bool wants = f.kind() == (u32)FIXUP_BRANCH26 || f.kind() == (u32)FIXUP_GOTPAGE21 || f.kind() == (u32)FIXUP_GOTPAGEOFF12 || f.kind() == (u32)FIXUP_POINTER64
                      || pageImport(f);
            if (!wants || dsoFixup(f, symbols))
                continue;
            if (ownDef(symbols, f.symbol()))
                continue;
            if (_importIndex.get((Hashable*)f.symbol()) != (Object*)0)
                continue;
            _importIndex.set((Hashable*)f.symbol(), (Object*)Number.withU32(_imports.count()));
            _imports.add((Object*)f.symbol());
            }
        u32 nimp = _imports.count();
        bool hasImp = nimp > (u32)0;
        bool hasDataSeg = hasData || hasImp || hasBss;

        // 2. Layout — base 0, so vmaddr == file offset throughout.
        u32 textOffset = (u32)MACHO_PAGE;
        u32 stubsOffset = roundUp(textOffset + text.length(), (u32)4);
        u32 stubsSize = nimp * (u32)STUB_SZ;
        u32 textSegEnd = roundUp(stubsOffset + stubsSize, (u32)MACHO_PAGE);
        u32 dataSegFileOff = textSegEnd;
        u32 dataProgOffset = dataSegFileOff;
        u32 gotOffset = roundUp(dataProgOffset + (hasData ? data.length() : (u32)0), (u32)8);
        u32 gotSize = nimp * (u32)GOT_SZ;
        u32 dataSegEnd = hasDataSeg ? roundUp(gotOffset + gotSize, (u32)MACHO_PAGE) : textSegEnd;
        u32 gotOffInSeg = gotOffset - dataSegFileOff;
        // __bss after __got, in memory only; later segments' vmaddr move past
        // it by the page-rounded amount (bug 642).
        // On a page: a common's alignment is kept from the start of the run
        // (Arm64Asm.allocateBss), and a 16 KB one (a gpu-globals array) must
        // land on a 16 KB address. Zero-fill, so no file bytes.
        u32 bssOff = roundUp(gotOffset + gotSize, (u32)MACHO_PAGE);
        u32 dataSegVmEnd = hasBss ? roundUp(bssOff + bssLength, (u32)MACHO_PAGE) : dataSegEnd;
        u32 vmShift = dataSegVmEnd - dataSegEnd;
        gMachOBssBase = bssOff;
        gMachOBssSect = (u32)1 + (hasImp ? (u32)1 : (u32)0) + gMachOTextExtra + (hasDataSect ? (u32)1 : (u32)0) + objcSectCount()
                      + (hasModInit ? (u32)1 : (u32)0) + (hasImp ? (u32)1 : (u32)0) + (u32)1;
        u32 xtcSegFileOff = dataSegEnd;
        u32 xtcSegEnd = hasIface ? roundUp(xtcSegFileOff + iface.count(), (u32)MACHO_PAGE)
                                 : dataSegEnd;
        u32 linkeditOff = xtcSegEnd;

        // 3. Patch the fixups — the same maths as the executable, base 0.
        SectionBytes* txt = text.copy();
        SectionBytes* dat = data.copy();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            Arm64Fixup* f = (Arm64Fixup*)fixups.get(i);
            bool defined = ownDef(symbols, f.symbol());
            u32 site = textOffset + f.offset();
            if (dsoFixup(f, symbols))
                {
                // The image's own header, at offset 0 (see isDsoHandle). A GOT
                // pair is relaxed to the address, as for any symbol the image
                // defines.
                u32 s = (u32)f.addend();
                if (f.kind() == (u32)FIXUP_PAGE21 || f.kind() == (u32)FIXUP_GOTPAGE21)
                    patchAdrp(txt, f.offset(), s, site);
                else if (f.kind() == (u32)FIXUP_PAGEOFF12)
                    wrw(txt, f.offset(), (rdw(txt, f.offset()) & ~((u32)$FFF << (u32)10)) | (((s & (u32)$FFF) >> f.scale()) << (u32)10));
                else if (f.kind() == (u32)FIXUP_GOTPAGEOFF12)
                    wrw(txt, f.offset(), (u32)$91000000 | ((s & (u32)$FFF) << (u32)10) | (rdw(txt, f.offset()) & (u32)$3FF));
                continue;
                }
            if (f.kind() == (u32)FIXUP_BRANCH26 && !defined)
                {
                u32 idx = ((Number*)_importIndex.get((Hashable*)f.symbol())).asU32();
                u32 stub = stubsOffset + idx * (u32)STUB_SZ;
                i32 rel = ((i32)stub - (i32)site) >> (i32)2;
                if (branchFits((i32)stub - (i32)site, f.symbol()))
                    wrw(txt, f.offset(), (rdw(txt, f.offset()) & (u32)$FC000000) | ((u32)rel & (u32)$03FFFFFF));
                }
            else if (f.kind() == (u32)FIXUP_BRANCH26)
                {
                u32 s = symOffset(symbols, dataSyms, f.symbol(), textOffset, dataProgOffset);
                i32 rel = (((i32)s + f.addend()) - (i32)site) >> (i32)2;
                if (branchFits(((i32)s + f.addend()) - (i32)site, f.symbol()))
                    wrw(txt, f.offset(), (rdw(txt, f.offset()) & (u32)$FC000000) | ((u32)rel & (u32)$03FFFFFF));
                }
            else if (f.kind() == (u32)FIXUP_PAGE21 && defined)
                {
                u32 s = symOffset(symbols, dataSyms, f.symbol(), textOffset, dataProgOffset) + (u32)f.addend();
                patchAdrp(txt, f.offset(), s, site);
                }
            else if (f.kind() == (u32)FIXUP_PAGEOFF12 && defined)
                {
                u32 s = symOffset(symbols, dataSyms, f.symbol(), textOffset, dataProgOffset) + (u32)f.addend();
                u32 imm12 = (s & (u32)$FFF) >> f.scale();
                if (lo12Aligned(s, f.scale(), f.symbol()))
                    wrw(txt, f.offset(), (rdw(txt, f.offset()) & ~((u32)$FFF << (u32)10)) | (imm12 << (u32)10));
                }
            else if (f.kind() == (u32)FIXUP_PAGE21 && pageImport(f))
                {
                // Through the GOT (#350): the slot's page.
                u32 slot = gotOffset + ((Number*)_importIndex.get((Hashable*)f.symbol())).asU32() * (u32)GOT_SZ;
                patchAdrp(txt, f.offset(), slot, site);
                }
            else if (f.kind() == (u32)FIXUP_PAGEOFF12 && pageImport(f))
                {
                // `add Xd, Xn, #off` becomes `ldr Xd, [Xn, #slot]`: the
                // address the add would have formed, read from the slot.
                u32 slot = gotOffset + ((Number*)_importIndex.get((Hashable*)f.symbol())).asU32() * (u32)GOT_SZ;
                u32 w = rdw(txt, f.offset());
                u32 ld = (u32)$F9400000 | (((slot & (u32)$FFF) >> (u32)3) << (u32)10) | (w & (u32)$3FF);
                wrw(txt, f.offset(), ld);
                }
            else if (f.kind() == (u32)FIXUP_GOTPAGE21 && defined)
                {
                // A GOT pair naming a symbol this image defines is relaxed to
                // the symbol itself, as ld64 does: the adrp takes its page and
                // the load (below) becomes an add. It used to be left zero,
                // reading the start of the code page (#350).
                u32 s = symOffset(symbols, dataSyms, f.symbol(), textOffset, dataProgOffset) + (u32)f.addend();
                patchAdrp(txt, f.offset(), s, site);
                }
            else if (f.kind() == (u32)FIXUP_GOTPAGEOFF12 && defined)
                {
                // `ldr Xt, [Xn, #off]` becomes `add Xt, Xn, #pageoff(sym)`.
                u32 s = symOffset(symbols, dataSyms, f.symbol(), textOffset, dataProgOffset) + (u32)f.addend();
                u32 w = rdw(txt, f.offset());
                wrw(txt, f.offset(), (u32)$91000000 | ((s & (u32)$FFF) << (u32)10) | (w & (u32)$3FF));
                }
            else if (f.kind() == (u32)FIXUP_GOTPAGE21 && !defined)
                {
                u32 slot = gotOffset + ((Number*)_importIndex.get((Hashable*)f.symbol())).asU32() * (u32)GOT_SZ;
                patchAdrp(txt, f.offset(), slot, site);
                }
            else if (f.kind() == (u32)FIXUP_GOTPAGEOFF12 && !defined)
                {
                u32 slot = gotOffset + ((Number*)_importIndex.get((Hashable*)f.symbol())).asU32() * (u32)GOT_SZ;
                wrw(txt, f.offset(), (rdw(txt, f.offset()) & ~((u32)$FFF << (u32)10)) | (((slot & (u32)$FFF) >> (u32)3) << (u32)10));
                }
            }

        // 3b. `.quad <symbol>` slots: a DEFINED symbol's address is written and
        //     rebased; an undefined one stays zero and gets a bind.
        Array* rebaseOffs = new Array();
        _dataBinds = new Array();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            Arm64Fixup* f = (Arm64Fixup*)fixups.get(i);
            if (f.kind() == (u32)FIXUP_TLVOFF64)
                {
                putTlvOffset(dat, f, symOffset(symbols, dataSyms, f.symbol(), textOffset, dataProgOffset) + (u32)f.addend(), dataProgOffset);
                continue;
                }
            if (f.kind() != (u32)FIXUP_POINTER64)
                continue;
            bool dso = dsoFixup(f, symbols);
            if (!ownDef(symbols, f.symbol()) && !dso)
                {
                if (_importIndex.get((Hashable*)f.symbol()) != (Object*)0)
                    _dataBinds.add((Object*)f);
                continue;
                }
            // ___dso_handle: the image's header, offset 0 (isDsoHandle).
            u32 s = dso ? (u32)f.addend() : symOffset(symbols, dataSyms, f.symbol(), textOffset, dataProgOffset) + (u32)f.addend();
            for (u32 b = (u32)0; b < (u32)8; b = b + (u32)1)
                dat.setByteAt(f.offset() + b, (u8)(b < (u32)4
                                                                    ? ((s >> ((u32)8 * b)) & (u32)$FF)
                                                                    : (u32)0));
            rebaseOffs.add((Object*)Number.withU32(f.offset()));
            }
        bool hasRebase = rebaseOffs.count() > (u32)0;
        sortNumbers(rebaseOffs);
        sortBindsByOffset(_dataBinds);

        // 4. __LINKEDIT: rebase | bind | export trie | nlist | indirect | strtab
        Data* rebase = buildRebase(rebaseOffs, hasRebase);
        Data* bind = buildBind(gotOffInSeg, hasImp);

        Array* defNames = sortedByOffsetThenName(symbols);
        Array* locals = new Array();
        Array* externs = new Array();
        for (u32 i = (u32)0; i < defNames.count(); i = i + (u32)1)
            {
            String* nm = (String*)defNames.get(i);
            if (gMachOExportSet.contains((Hashable*)nm))
                externs.add((Object*)nm);
            else
                locals.add((Object*)nm);
            }
        Data* strtab = new Data();
        Data* nlist = new Data();
        Data* indirect = new Data();
        dylibSymbolTables(symbols, dataSyms, locals, externs, exports,
                          strtab, nlist, indirect, textOffset, dataProgOffset, hasImp);

        Array* expNames = new Array();
        Array* expAddrs = new Array();
        for (u32 i = (u32)0; i < externs.count(); i = i + (u32)1)
            {
            String* nm = (String*)externs.get(i);
            expNames.add((Object*)nm);
            expAddrs.add((Object*)Number.withU32(
                symOffset(symbols, dataSyms, nm, textOffset, dataProgOffset)));
            }
        Data* trie = ExportTrie.build(expNames, expAddrs);
        bool hasExport = trie.length() > (u32)0;
        // 8-aligned so the symbol table that follows it is aligned.
        while ((trie.length() & (u32)7) != (u32)0)
            trie.appendByte((u8)0);

        u32 nloc = locals.count();
        u32 nexp = externs.count();
        // An interposed import (#1696) has its definition's entry, not an
        // undefined one of its own.
        u32 nundef = nimp;
        for (u32 i = (u32)0; _interposed != (Set*)0 && i < _imports.count(); i = i + (u32)1)
            if (_interposed.contains((Hashable*)_imports.get(i)))
                nundef = nundef - (u32)1;
        u32 nsyms = defNames.count() + nundef;

        u32 rebaseOff = linkeditOff;
        u32 bindOff = rebaseOff + rebase.length();
        u32 exportOff = bindOff + bind.length();
        u32 symoff = exportOff + trie.length();
        u32 indOff = symoff + nlist.length();
        u32 stroff = indOff + indirect.length();
        // LC_SYMTAB states the PADDED size — the padding is part of the table
        // as far as the loader is concerned, and stating the unpadded length
        // leaves the last few names outside what dyld will read.
        u32 strsize = roundUp(strtab.length(), (u32)8);
        while (strtab.length() < strsize)
            strtab.appendByte((u8)0);

        String* sigIdent = installName.lastPathComponent();
        if (sigIdent == (String*)0 || sigIdent.byteLength() == (u32)0)
            sigIdent = String.withCString("xtclib");
        u32 sigOffset = roundUp(stroff + strsize, (u32)16);
        u32 nCodeSlots = (sigOffset + (u32)4095) / (u32)4096;
        u32 sigSize = (u32)12 + (u32)8 + (u32)88 + sigIdent.byteLength() + (u32)1 + nCodeSlots * (u32)32;
        // The signature must be the file's LAST bytes (iOS/codesign reject
        // trailing bytes; macOS load tolerates them — bug 148). Exact
        // filesize, page-rounded vmsize (in-memory only).
        u32 linkeditFilesz = (sigOffset + sigSize) - linkeditOff;
        u32 linkeditVmsz = roundUp(linkeditFilesz, (u32)MACHO_PAGE);

        // 5. Command sizes.
        u32 nDataSects = (hasDataSect ? (u32)1 : (u32)0) + (hasModInit ? (u32)1 : (u32)0) + (hasImp ? (u32)1 : (u32)0) + objcSectCount() + (hasBss ? (u32)1 : (u32)0); // bug 069, 642
        u32 szTextSeg = (u32)72 + (u32)80 * ((u32)1 + (hasImp ? (u32)1 : (u32)0));
        u32 szDataSeg = (u32)72 + (u32)80 * nDataSects;
        u32 szXtcSeg = (u32)72 + (u32)80;
        u32 szLink = (u32)72;
        u32 szDyldInfo = (u32)48;
        u32 szDyld = roundUp((u32)12 + name((u32)8).byteLength() + (u32)1, (u32)8);
        u32 szId = roundUp((u32)24 + installName.byteLength() + (u32)1, (u32)8);
        u32 szDylib = roundUp((u32)24 + name((u32)9).byteLength() + (u32)1, (u32)8);
        u32 szSym = (u32)24;
        u32 szDysym = (u32)80;
        u32 szBuild = (u32)24;
        u32 szUUID = (u32)24;
        u32 szCodeSig = (u32)16;
        bool hasDyldInfo = hasImp || hasRebase || hasExport;
        // Bug 440: an LC_LOAD_DYLIB per imported library, and an LC_RPATH of
        // @loader_path so its @rpath install name resolves beside this one.
        // Neither is written for a library that imports none.
        u32 nDeps = _deps.count();
        u32 szDeps = (u32)0;
        for (u32 i = (u32)0; i < nDeps; i = i + (u32)1)
            szDeps = szDeps + roundUp((u32)24 + ((MachODep*)_deps.get(i)).path().byteLength() + (u32)1, (u32)8);
        u32 szRpath = nDeps > (u32)0 ? roundUp((u32)12 + name((u32)11).byteLength() + (u32)1, (u32)8) : (u32)0;
        // …then the setRpaths list, as an executable's (#620): a library that
        // takes libRuntime names its directory, so the library loads into a
        // program that keeps the runtime its own (an object link) too.
        u32 nRp = nDeps > (u32)0 ? _rpaths.count() : (u32)0;
        for (u32 i = (u32)0; i < nRp; i = i + (u32)1)
            szRpath = szRpath + roundUp((u32)12 + ((String*)_rpaths.get(i)).byteLength() + (u32)1, (u32)8);
        u32 ncmds = (u32)1 + (hasDataSeg ? (u32)1 : (u32)0) + (hasIface ? (u32)1 : (u32)0) + (u32)1 + (hasDyldInfo ? (u32)1 : (u32)0) + (u32)1 + (u32)1 + (u32)1 + nDeps + (nDeps > (u32)0 ? (u32)1 : (u32)0) + nRp + (u32)1 + (u32)1 + (u32)1 + (u32)1 + (u32)1;
        u32 sizeofcmds = szTextSeg + (hasDataSeg ? szDataSeg : (u32)0) + (hasIface ? szXtcSeg : (u32)0) + szLink + (hasDyldInfo ? szDyldInfo : (u32)0) + szDyld + szId + szDylib + szDeps + szRpath + szSym + szDysym + szBuild + szUUID + szCodeSig;

        // 6. Header and commands. A segment_command_64 is cmd, cmdsize,
        //    segname[16], vmaddr, vmsize, fileoff, filesize, maxprot,
        //    initprot, nsects, flags; a section_64 is sectname[16],
        //    segname[16], addr, size, offset, align, reloff, nreloc, flags,
        //    reserved1..3. Written out longhand, in that order, because a
        //    field written in the wrong place produces a file that loads
        //    until something reads the field that moved.
        put32(MachO.MH_MAGIC_64());
        put32(MachO.CPU_TYPE_ARM64());
        put32((u32)0);
        put32((u32)6); // MH_DYLIB
        put32(ncmds);
        put32(sizeofcmds);
        put32((u32)4 | (u32)$80 | tlvHeaderFlag()); // MH_DYLDLINK | MH_TWOLEVEL [| MH_HAS_TLV_DESCRIPTORS]
        put32((u32)0);

        // __TEXT (+ __text [+ __stubs])
        put32((u32)$19);
        put32(szTextSeg);
        putName((u32)1, (u32)16);
        put64((u32)0, (u32)0);
        put64(textSegEnd, (u32)0); // vmaddr, vmsize
        put64((u32)0, (u32)0);
        put64(textSegEnd, (u32)0); // fileoff, filesize
        put32(MachO.VM_READ() | MachO.VM_EXEC());
        put32(MachO.VM_READ() | MachO.VM_EXEC());
        put32(hasImp ? (u32)2 : (u32)1);
        put32((u32)0);
        putName((u32)2, (u32)16);
        putName((u32)1, (u32)16); // __text, __TEXT
        put64(textOffset, (u32)0);
        put64(txt.length(), (u32)0);
        put32(textOffset);
        put32((u32)2);
        put32((u32)0);
        put32((u32)0);
        put32((u32)$80000400); // PURE|SOME_INSTR
        put32((u32)0);
        put32((u32)0);
        put32((u32)0);
        if (hasImp)
            {
            putName((u32)3, (u32)16);
            putName((u32)1, (u32)16); // __stubs, __TEXT
            put64(stubsOffset, (u32)0);
            put64(stubsSize, (u32)0);
            put32(stubsOffset);
            put32((u32)2);
            put32((u32)0);
            put32((u32)0);
            put32((u32)$80000400);
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            }
        // __DATA (+ __data [+ __mod_init_func] [+ __got])
        if (hasDataSeg)
            {
            u32 segSz = dataSegEnd - dataSegFileOff;
            put32((u32)$19);
            put32(szDataSeg);
            putName((u32)4, (u32)16);
            put64(dataSegFileOff, (u32)0);
            put64(dataSegVmEnd - dataSegFileOff, (u32)0); // vmsize: __bss included; filesize below excludes it
            put64(dataSegFileOff, (u32)0);
            put64(segSz, (u32)0);
            put32(MachO.VM_READ() | MachO.VM_WRITE());
            put32(MachO.VM_READ() | MachO.VM_WRITE());
            put32(nDataSects);
            put32((u32)0);
            if (hasDataSect)
                {
                putName((u32)5, (u32)16);
                putName((u32)4, (u32)16); // __data, __DATA
                put64(dataProgOffset, (u32)0);
                put64(dOnly, (u32)0);
                put32(dataProgOffset);
                put32((u32)3);
                put32((u32)0);
                put32((u32)0);
                put32((u32)0); // S_REGULAR
                put32((u32)0);
                put32((u32)0);
                put32((u32)0);
                }
            putObjcSects((u64)0, dataProgOffset, false); // bug 069
            // Bug 066: a LIBRARY's load-time constructors. Nothing can call a
            // library's copy of the runner, so this section is the only way
            // they run at all.
            if (hasModInit)
                {
                putName((u32)12, (u32)16);
                putName((u32)4, (u32)16);
                put64(dataProgOffset + (data.length() - miLen), (u32)0);
                put64(miLen, (u32)0);
                put32(dataProgOffset + (data.length() - miLen));
                put32((u32)3);
                put32((u32)0);
                put32((u32)0);
                put32((u32)9); // S_MOD_INIT_FUNC_POINTERS
                put32((u32)0);
                put32((u32)0);
                put32((u32)0);
                }
            if (hasImp)
                {
                putName((u32)6, (u32)16);
                putName((u32)4, (u32)16); // __got, __DATA
                put64(gotOffset, (u32)0);
                put64(gotSize, (u32)0);
                put32(gotOffset);
                put32((u32)3);
                put32((u32)0);
                put32((u32)0);
                put32((u32)6); // S_NON_LAZY_SYMBOL_POINTERS
                put32((u32)0);
                put32((u32)0);
                put32((u32)0);
                }
            if (hasBss)
                {
                // Zero-fill: an address and a size, no file offset (bug 642).
                putFixed(String.withCString("__bss"), (u32)16);
                putName((u32)4, (u32)16);
                put64(bssOff, (u32)0);
                put64(bssLength, (u32)0);
                put32((u32)0);
                put32((u32)4); // align 16
                put32((u32)0);
                put32((u32)0);
                put32((u32)1); // S_ZEROFILL
                put32((u32)0);
                put32((u32)0);
                put32((u32)0);
                }
            }
        // __XTC,__iface — the module interface, read-only.
        if (hasIface)
            {
            u32 segSz = xtcSegEnd - xtcSegFileOff;
            put32((u32)$19);
            put32(szXtcSeg);
            putName((u32)13, (u32)16);
            put64(xtcSegFileOff + vmShift, (u32)0); // vmaddr: past __bss (bug 642)
            put64(segSz, (u32)0);
            put64(xtcSegFileOff, (u32)0);
            put64(segSz, (u32)0);
            put32(MachO.VM_READ());
            put32(MachO.VM_READ());
            put32((u32)1);
            put32((u32)0);
            putName((u32)14, (u32)16);
            putName((u32)13, (u32)16);
            put64(xtcSegFileOff + vmShift, (u32)0);
            put64(iface.count(), (u32)0);
            put32(xtcSegFileOff);
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            put32((u32)0); // S_REGULAR
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            }
        // __LINKEDIT
        put32((u32)$19);
        put32(szLink);
        putName((u32)7, (u32)16);
        put64(linkeditOff + vmShift, (u32)0); // vmaddr: past __bss (bug 642)
        put64(linkeditVmsz, (u32)0);
        put64(linkeditOff, (u32)0);
        put64(linkeditFilesz, (u32)0);
        put32(MachO.VM_READ());
        put32(MachO.VM_READ());
        put32((u32)0);
        put32((u32)0);
        if (hasDyldInfo)
            {
            put32((u32)$80000022);
            put32(szDyldInfo); // LC_DYLD_INFO_ONLY
            put32(hasRebase ? rebaseOff : (u32)0);
            put32(rebase.length());
            put32(hasImp ? bindOff : (u32)0);
            put32(bind.length());
            put32((u32)0);
            put32((u32)0); // weak bind
            put32((u32)0);
            put32((u32)0); // lazy bind
            put32(hasExport ? exportOff : (u32)0);
            put32(trie.length());
            }
        put32((u32)$0E);
        put32(szDyld);
        put32((u32)12); // LC_LOAD_DYLINKER
        putFixed(name((u32)8), szDyld - (u32)12);
        put32((u32)$0D);
        put32(szId);
        put32((u32)24); // LC_ID_DYLIB
        put32((u32)1);
        put32((u32)$10000);
        put32((u32)$10000);
        putFixed(installName, szId - (u32)24);
        put32((u32)$0C);
        put32(szDylib);
        put32((u32)24); // LC_LOAD_DYLIB
        put32((u32)2);
        put32((u32)$510000);
        put32((u32)$10000);
        putFixed(name((u32)9), szDylib - (u32)24);
        for (u32 i = (u32)0; i < nDeps; i = i + (u32)1)
            {
            String* dp = ((MachODep*)_deps.get(i)).path();
            u32 sz = roundUp((u32)24 + dp.byteLength() + (u32)1, (u32)8);
            put32((u32)$0C);
            put32(sz);
            put32((u32)24); // LC_LOAD_DYLIB, ordinal 2 + i
            put32((u32)2);
            put32((u32)$10000);
            put32((u32)$10000);
            putFixed(dp, sz - (u32)24);
            }
        if (nDeps > (u32)0)
            {
            u32 lsz = roundUp((u32)12 + name((u32)11).byteLength() + (u32)1, (u32)8);
            put32((u32)$1C | (u32)$80000000);
            put32(lsz); // LC_RPATH @loader_path
            put32((u32)12);
            putName((u32)11, lsz - (u32)12);
            for (u32 i = (u32)0; i < nRp; i = i + (u32)1)
                {
                String* rp = (String*)_rpaths.get(i);
                u32 rsz = roundUp((u32)12 + rp.byteLength() + (u32)1, (u32)8);
                put32((u32)$1C | (u32)$80000000);
                put32(rsz);
                put32((u32)12);
                putFixed(rp, rsz - (u32)12);
                }
            }
        put32((u32)2);
        put32(szSym); // LC_SYMTAB
        put32(symoff);
        put32(nsyms);
        put32(stroff);
        put32(strsize);
        put32((u32)$0B);
        put32(szDysym); // LC_DYSYMTAB
        put32((u32)0);
        put32(nloc);
        put32(nloc);
        put32(nexp);
        put32(nloc + nexp);
        put32(nundef);
        put32((u32)0);
        put32((u32)0);
        put32((u32)0);
        put32((u32)0);
        put32((u32)0);
        put32((u32)0);
        put32(hasImp ? indOff : (u32)0);
        put32(nimp);
        put32((u32)0);
        put32((u32)0);
        put32((u32)0);
        put32((u32)0);
        put32((u32)$32);
        put32(szBuild); // LC_BUILD_VERSION
        put32(_platformId);
        put32(_platformVer);
        put32(_platformVer);
        put32((u32)0);
        put32((u32)$1B);
        put32(szUUID); // LC_UUID
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            put8((u32)0);
        put32((u32)$1D);
        put32(szCodeSig); // LC_CODE_SIGNATURE
        put32(sigOffset);
        put32(sigSize);

        // 7. The body.
        padTo(textOffset);
        appendSection(txt);
        padTo(stubsOffset);
        for (u32 i = (u32)0; i < nimp; i = i + (u32)1)
            emitStub(stubsOffset + i * (u32)STUB_SZ, gotOffset + i * (u32)GOT_SZ);
        if (hasData)
            {
            padTo(dataProgOffset);
            appendSection(dat);
            }
        if (hasImp)
            {
            padTo(gotOffset);
            for (u32 i = (u32)0; i < gotSize; i = i + (u32)1)
                put8((u32)0);
            }
        if (hasIface)
            {
            padTo(xtcSegFileOff);
            appendArray(iface);
            }
        padTo(linkeditOff);
        appendAll(rebase);
        appendAll(bind);
        appendAll(trie);
        _out.append(nlist);
        appendAll(indirect);
        _out.append(strtab);
        padTo(sigOffset);
        appendAll(adhocSignature(sigOffset, sigIdent, textSegEnd));
        padTo(linkeditOff + linkeditFilesz);
        }

    // A dylib's symbol table: [locals][exported externs][undefined imports].
    // Three things differ from the executable's — an exported name carries
    // N_EXT, an address is base-0, and an import's library ordinal is
    // DYNAMIC_LOOKUP (0xFE) rather than libSystem's 1, which is the nlist half
    // of the flat binding the bind stream asks for — or the ordinal of the
    // imported library that exports it.
    void dylibSymbolTables(Map* symbols, Array* dataSyms, Array* locals,
                           Array* externs, Array* exports, Data* strtab,
                           Data* nlist, Data* indirect,
                           u32 textOffset, u32 dataProgOffset, bool hasImp)
        {
        strtab.appendByte((u8)0);
        u32 dataSect = (u32)1 + (hasImp ? (u32)1 : (u32)0) + gMachOTextExtra + (u32)1;
        for (u32 pass = (u32)0; pass < (u32)2; pass = pass + (u32)1)
            {
            Array* list = pass == (u32)0 ? locals : externs;
            for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
                {
                String* nm = (String*)list.get(i);
                u32 strx = strtab.length();
                strInto(strtab, nm);
                u32Into(nlist, strx);
                nlist.appendByte((u8)(
                    (u32)$0E | (gMachOExportSet.contains((Hashable*)nm) ? (u32)$01 : (u32)0))); // N_SECT [| N_EXT]
                nlist.appendByte((u8)(gMachODataSet.contains((Hashable*)nm)
                    ? (((Number*)symbols.get((Hashable*)nm)).asU32() >= gMachOBssFrom ? gMachOBssSect : dataSect)
                    : (u32)1));
                nlist.appendByte((u8)((u32)0));
                nlist.appendByte((u8)((u32)0));
                u32Into(nlist, symOffset(symbols, dataSyms, nm, textOffset, dataProgOffset));
                u32Into(nlist, (u32)0); // base 0
                }
            }
        // An interposed name (#1696) is defined here: no undefined entry of
        // its own, and its GOT slot's indirect entry names the definition, as
        // a slot for a weak definition the image carries does.
        u32 nundef = (u32)0;
        for (u32 i = (u32)0; i < _imports.count(); i = i + (u32)1)
            {
            if (_interposed != (Set*)0 && _interposed.contains((Hashable*)_imports.get(i)))
                continue;
            u32 strx = strtab.length();
            strInto(strtab, (String*)_imports.get(i));
            u32Into(nlist, strx);
            nlist.appendByte((u8)((u32)$01)); // N_UNDF | N_EXT
            nlist.appendByte((u8)((u32)0));
            nlist.appendByte((u8)((u32)0));
            nlist.appendByte((u8)(ordinalFor((String*)_imports.get(i)))); // $FE: DYNAMIC_LOOKUP
            u32Into(nlist, (u32)0);
            u32Into(nlist, (u32)0);
            nundef = nundef + (u32)1;
            }
        u32 ndef = locals.count() + externs.count();
        u32 undefAt = (u32)0;
        for (u32 i = (u32)0; i < _imports.count(); i = i + (u32)1)
            {
            String* nm = (String*)_imports.get(i);
            if (_interposed != (Set*)0 && _interposed.contains((Hashable*)nm))
                {
                u32 at = (u32)0;
                bool found = false;
                for (u32 k = (u32)0; !found && k < locals.count(); k = k + (u32)1)
                    if (((String*)locals.get(k)).equals(nm)) { at = k; found = true; }
                for (u32 k = (u32)0; !found && k < externs.count(); k = k + (u32)1)
                    if (((String*)externs.get(k)).equals(nm)) { at = locals.count() + k; found = true; }
                u32Into(indirect, at);
                continue;
                }
            u32Into(indirect, ndef + undefAt);
            undefAt = undefAt + (u32)1;
            }
        }

    static u32 rdw(SectionBytes* b, u32 o)
        {
        return (u32)b.byteAt(o) | ((u32)b.byteAt(o + (u32)1) << (u32)8) | ((u32)b.byteAt(o + (u32)2) << (u32)16) | ((u32)b.byteAt(o + (u32)3) << (u32)24);
        }

    static void wrw(SectionBytes* b, u32 o, u32 w)
        {
        for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
            b.setByteAt(o + i, (u8)((w >> ((u32)8 * i)) & (u32)$FF));
        }

    // The page-relative displacement an adrp encodes. VMBASE is page-aligned,
    // so page numbers of file offsets give the same answer as of addresses.
    // Pages, not masked offsets: an offset past 2 GB went negative as an i32,
    // and an adrp to data more than 2 GB away pointed backwards (#1780).
    static void patchAdrp(SectionBytes* txt, u32 off, u32 target, u32 site)
        {
        i32 imm = (i32)(target >> (u32)12) - (i32)(site >> (u32)12);
        u32 w = rdw(txt, off) & ~(((u32)3 << (u32)29) | ((u32)$7FFFF << (u32)5));
        wrw(txt, off, w | (((u32)imm & (u32)3) << (u32)29) | ((((u32)imm >> (u32)2) & (u32)$7FFFF) << (u32)5));
        }

    static u32 symOffset(Map* symbols, Array* dataSyms, String* nm,
                         u32 textOffset, u32 dataProgOffset)
        {
        Object* o = symbols.get((Hashable*)nm);
        u32 off = o == (Object*)0 ? (u32)0 : ((Number*)o).asU32();
        if (!gMachODataSet.contains((Hashable*)nm))
            return textOffset + off;
        // past the data blob: a __bss symbol (bug 642)
        return off >= gMachOBssFrom ? gMachOBssBase + (off - gMachOBssFrom) : dataProgOffset + off;
        }

    static void sortNumbers(Array* a)
        {
        // Stable and n log n (#335): ties keep their order.
        SortStable.byU32(a, a);
        }

    // ── The image ────────────────────────────────────────────────────────
    // ── __eh_frame ───────────────────────────────────────────────────────
    //
    // The image's FDEs (MachOFde@, functions at text offsets): a "zR" CIE for
    // each distinct set of CIE rules, then each FDE after its CIE, addresses
    // pc-relative in 4 bytes, a zero word at the end. ehAddr and textAddr are
    // where the table and the text land. Each FDE's offset in the table goes
    // into fdeAt (Number@, parallel to fdes), which __unwind_info names.
    static Data* ehFrameFrom(Array* fdes, u64 ehAddr, u64 textAddr, Array* fdeAt)
        {
        return MachO.ehFrameWith(fdes, ehAddr, textAddr, fdeAt, (Map*)0, (Array*)0, (u32)0, (u32)0);
        }

    // The same, an FDE with a personality (C++ handlers) under a "zPLR" CIE
    // for that personality: its pointer slot indirect pc-relative 4-byte, the
    // LSDA's address pc-relative 4-byte in the FDE. The symbols' places come
    // from symbols / dataSyms as the image lays them (0: the sizing pass).
    static Data* ehFrameWith(Array* fdes, u64 ehAddr, u64 textAddr, Array* fdeAt,
                             Map* symbols, Array* dataSyms, u32 textOffset, u32 dataProgOffset)
        {
        Data* out = new Data();
        Map* cieAt = new Map(); // key -> Number(offset)
        for (u32 i = (u32)0; i < fdes.count(); i = i + (u32)1)
            {
            MachOFde* f = (MachOFde*)fdes.get(i);
            bool eh = f.persSym() != (String*)0;
            String* key = String.withFormat("%u/%ld/%u/%s/", f.codeAlign(), f.dataAlign(), f.ra(), eh ? f.persSym().cString() : "");
            for (u32 q = (u32)0; q < f.cieIns().length(); q = q + (u32)1)
                key.appendFormat("%02x", (u32)f.cieIns().byteAt(q));
            Number* ca = (Number*)cieAt.get((Hashable*)key);
            if (ca == (Number*)0)
                {
                u32 at = out.length();
                ca = Number.withU32(at);
                cieAt.set((Hashable*)key, (Object*)ca);
                DwarfWriter.putU32(out, (u32)0);
                DwarfWriter.putU32(out, (u32)0);
                DwarfWriter.putU8(out, (u32)1);
                DwarfWriter.putU8(out, (u32)'z');
                if (eh) { DwarfWriter.putU8(out, (u32)'P'); DwarfWriter.putU8(out, (u32)'L'); }
                DwarfWriter.putU8(out, (u32)'R');
                DwarfWriter.putU8(out, (u32)0);
                DwarfWriter.putULEB(out, (u64)f.codeAlign());
                DwarfWriter.putSLEB(out, f.dataAlign());
                DwarfWriter.putULEB(out, (u64)f.ra());
                if (eh)
                    {
                    DwarfWriter.putULEB(out, (u64)7);
                    DwarfWriter.putU8(out, (u32)$9B);   // the personality's slot, indirect pcrel sdata4
                    i64 slot = symbols != (Map*)0
                             ? (i64)((u64)1 << (u64)32) + (i64)MachO.symOffset(symbols, dataSyms, f.persSym(), textOffset, dataProgOffset)
                             : (i64)0;
                    i64 pf = (i64)ehAddr + (i64)out.length();
                    DwarfWriter.putU32(out, symbols != (Map*)0 ? (u32)(slot - pf) : (u32)0);
                    DwarfWriter.putU8(out, (u32)$1B);   // LSDA: pcrel sdata4
                    DwarfWriter.putU8(out, (u32)$1B);   // addresses
                    }
                else
                    {
                    DwarfWriter.putULEB(out, (u64)1);
                    DwarfWriter.putU8(out, (u32)$1B);
                    }
                out.append(f.cieIns());
                while ((out.length() - at) % (u32)4 != (u32)0)
                    DwarfWriter.putU8(out, (u32)0);
                DwarfWriter.patchU32(out, at, out.length() - at - (u32)4);
                }
            u32 fa = out.length();
            fdeAt.add((Object*)Number.withU32(fa));
            DwarfWriter.putU32(out, (u32)0);
            DwarfWriter.putU32(out, fa + (u32)4 - ca.asU32());
            i64 pc = (i64)(textAddr + (u64)f.fn()) - (i64)(ehAddr + (u64)fa + (u64)8);
            DwarfWriter.putU32(out, (u32)pc);
            DwarfWriter.putU32(out, f.len());
            if (eh)
                {
                DwarfWriter.putULEB(out, (u64)4);
                i64 la = (symbols != (Map*)0 && f.lsdaSym() != (String*)0)
                       ? (i64)((u64)1 << (u64)32) + (i64)MachO.symOffset(symbols, dataSyms, f.lsdaSym(), textOffset, dataProgOffset)
                       : (i64)0;
                i64 lf = (i64)ehAddr + (i64)out.length();
                DwarfWriter.putU32(out, la != (i64)0 ? (u32)(la - lf) : (u32)0);
                }
            else
                DwarfWriter.putULEB(out, (u64)0);
            out.append(f.ins());
            while ((out.length() - fa) % (u32)4 != (u32)0)
                DwarfWriter.putU8(out, (u32)0);
            DwarfWriter.patchU32(out, fa, out.length() - fa - (u32)4);
            }
        DwarfWriter.putU32(out, (u32)0);
        return out;
        }

    // ── __unwind_info ────────────────────────────────────────────────────
    //
    // What ld64 makes from the objects' __compact_unwind and Darwin's
    // unwinder reads (it has no use for __compact_unwind itself): a header,
    // the personalities (image offsets of pointer slots), a first-level
    // index of second-level pages, the LSDA index, then the pages, each a
    // REGULAR one of up to 511 (function, encoding) pairs. Code with no
    // entry (xcc's own) gets encoding 0 so it never takes on the entry
    // before it.

    // The entries in address order with the gaps between them filled: an
    // Array of MachOUnwindRec, the fillers with encoding 0 and no symbols.
    static Array* unwindRows(Array* uw, u32 textLen)
        {
        Array* recs = new Array();
        for (u32 i = (u32)0; i < uw.count(); i = i + (u32)1)
            recs.add(uw.get(i));
        // Sorted by function offset, stably (#335): equal offsets keep the
        // order given, as the insertion sort this replaces left them.
        Array* fns = new Array();
        for (u32 i = 0; i < recs.count(); i = i + 1)
            fns.add((Object*)Number.withU32(((MachOUnwindRec*)recs.get(i)).fn()));
        SortStable.byU32(recs, fns);
        Array* rows = new Array();
        u32 at = (u32)0;
        for (u32 i = (u32)0; i < recs.count(); i = i + (u32)1)
            {
            MachOUnwindRec* r = (MachOUnwindRec*)recs.get(i);
            if (r.fn() > at)
                rows.add((Object*)MachOUnwindRec.with(at, r.fn() - at, (u32)0, (u32)0, (u32)0));
            rows.add((Object*)r);
            at = r.fn() + r.len();
            }
        if (at < textLen)
            rows.add((Object*)MachOUnwindRec.with(at, textLen - at, (u32)0, (u32)0, (u32)0));
        return rows;
        }

    // The distinct personality slots, in first-use order (at most three: the
    // encoding has two bits for the index).
    static Array* unwindPersonalities(Array* uw)
        {
        Array* p = new Array();
        for (u32 i = (u32)0; i < uw.count(); i = i + (u32)1)
            {
            String* s = ((MachOUnwindRec*)uw.get(i)).persSym();
            if (s == (String*)0)
                continue;
            bool have = false;
            for (u32 k = (u32)0; k < p.count(); k = k + (u32)1)
                if (((String*)p.get(k)).equals(s))
                    have = true;
            if (!have)
                p.add((Object*)s);
            }
        return p;
        }

    static u32 unwindLsdaCount(Array* rows)
        {
        u32 n = (u32)0;
        for (u32 i = (u32)0; i < rows.count(); i = i + (u32)1)
            if (((MachOUnwindRec*)rows.get(i)).lsdaSym() != (String*)0)
                n = n + (u32)1;
        return n;
        }

    static u32 unwindInfoSize(Array* rows, Array* pers)
        {
        u32 pages = (rows.count() + (u32)510) / (u32)511;
        return (u32)28 + (u32)4 * pers.count() + (u32)12 * (pages + (u32)1)
             + (u32)8 * MachO.unwindLsdaCount(rows) + (u32)8 * pages + (u32)8 * rows.count();
        }

    static void put32At(Data* d, u32 v)
        {
        for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
            d.appendByte((u8)((v >> ((u32)8 * b)) & (u32)$FF));
        }

    static Data* unwindInfo(Array* rows, Array* pers, Map* symbols, Array* dataSyms,
                            u32 textOffset, u32 dataProgOffset, u32 textLen)
        {
        u32 pages = (rows.count() + (u32)510) / (u32)511;
        u32 nlsda = MachO.unwindLsdaCount(rows);
        u32 persOff = (u32)28;
        u32 indexOff = persOff + (u32)4 * pers.count();
        u32 lsdaOff = indexOff + (u32)12 * (pages + (u32)1);
        u32 pagesOff = lsdaOff + (u32)8 * nlsda;
        Data* d = new Data();
        MachO.put32At(d, (u32)1);           // version
        MachO.put32At(d, persOff);          // common encodings: none
        MachO.put32At(d, (u32)0);
        MachO.put32At(d, persOff);
        MachO.put32At(d, pers.count());
        MachO.put32At(d, indexOff);
        MachO.put32At(d, pages + (u32)1);
        for (u32 k = (u32)0; k < pers.count(); k = k + (u32)1)
            MachO.put32At(d, symOffset(symbols, dataSyms, (String*)pers.get(k), textOffset, dataProgOffset));
        // first-level index
        u32 lsdaSeen = (u32)0;
        u32 pageAt = pagesOff;
        for (u32 p = (u32)0; p < pages; p = p + (u32)1)
            {
            u32 first = p * (u32)511;
            MachO.put32At(d, textOffset + ((MachOUnwindRec*)rows.get(first)).fn());
            MachO.put32At(d, pageAt);
            MachO.put32At(d, lsdaOff + (u32)8 * lsdaSeen);
            u32 n = rows.count() - first < (u32)511 ? rows.count() - first : (u32)511;
            for (u32 i = first; i < first + n; i = i + (u32)1)
                if (((MachOUnwindRec*)rows.get(i)).lsdaSym() != (String*)0)
                    lsdaSeen = lsdaSeen + (u32)1;
            pageAt = pageAt + (u32)8 + (u32)8 * n;
            }
        MachO.put32At(d, textOffset + textLen);
        MachO.put32At(d, (u32)0);
        MachO.put32At(d, lsdaOff + (u32)8 * nlsda);
        // LSDA index
        for (u32 i = (u32)0; i < rows.count(); i = i + (u32)1)
            {
            MachOUnwindRec* r = (MachOUnwindRec*)rows.get(i);
            if (r.lsdaSym() == (String*)0)
                continue;
            MachO.put32At(d, textOffset + r.fn());
            MachO.put32At(d, symOffset(symbols, dataSyms, r.lsdaSym(), textOffset, dataProgOffset));
            }
        // second-level pages
        for (u32 p = (u32)0; p < pages; p = p + (u32)1)
            {
            u32 first = p * (u32)511;
            u32 n = rows.count() - first < (u32)511 ? rows.count() - first : (u32)511;
            MachO.put32At(d, (u32)2);                      // UNWIND_SECOND_LEVEL_REGULAR
            MachO.put32At(d, (u32)8 | (n << (u32)16));     // entryPageOffset, entryCount
            for (u32 i = first; i < first + n; i = i + (u32)1)
                {
                MachOUnwindRec* r = (MachOUnwindRec*)rows.get(i);
                u32 enc = r.enc() & (u32)$0FFFFFFF;
                if (r.persSym() != (String*)0)
                    for (u32 k = (u32)0; k < pers.count(); k = k + (u32)1)
                        if (((String*)pers.get(k)).equals(r.persSym()))
                            enc = enc | ((k + (u32)1) << (u32)28);
                if (r.lsdaSym() != (String*)0)
                    enc = enc | (u32)$40000000;
                MachO.put32At(d, textOffset + r.fn());
                MachO.put32At(d, enc);
                }
            }
        return d;
        }

    void buildImage(SectionBytes* txt, SectionBytes* dat, Map* symbols, Array* dataSyms,
                    Array* rebaseOffs, MachOLayout* L)
        {
        u32 nimp = _imports.count();

        Data* rebase = buildRebase(rebaseOffs, L.hasRebase);
        Data* bind = buildBind(L.gotOffInSeg, L.hasImp);
        Array* defNames = sortedByOffsetThenName(symbols);
        Data* strtab = new Data();
        Data* nlist = new Data();
        Data* indirect = new Data();
        buildSymbolTables(symbols, dataSyms, defNames, strtab, nlist, indirect,
                          L.textOffset, L.dataProgOffset, L.hasImp);
        u32 ndef = defNames.count();
        u32 nsyms = ndef + nimp;

        L.rebaseOff = L.linkeditOff;
        L.rebaseLen = rebase.length();
        L.bindOff = L.rebaseOff + L.rebaseLen;
        L.bindLen = bind.length();
        L.symoff = L.bindOff + L.bindLen;
        L.nsyms = ndef + nimp;
        L.indOff = L.symoff + nlist.length();
        L.stroff = L.indOff + indirect.length();
        L.strsizeRaw = roundUp(strtab.length(), (u32)8); // the PADDED size is what LC_SYMTAB states
        L.ndef = ndef;
        L.nimp = nimp;
        L.textLen = txt.length();
        L.dataLen = dat.length();
        while (strtab.length() < L.strsizeRaw)
            strtab.appendByte((u8)0);

        // The signature sits at the end of __LINKEDIT and everything before it
        // is hashed, so its size has to be known BEFORE it is built.
        String* sigIdent = name((u32)10);
        L.sigOffset = roundUp(L.stroff + L.strsizeRaw, (u32)16);
        u32 nCodeSlots = (L.sigOffset + (u32)4095) / (u32)4096;
        L.sigSize = (u32)12 + (u32)8 + (u32)88 + sigIdent.byteLength() + (u32)1 + nCodeSlots * (u32)32;
        L.linkeditFilesz = (L.sigOffset + L.sigSize) - L.linkeditOff; // exact — sig is last (148)
        L.linkeditVmsz = roundUp(L.linkeditFilesz, (u32)MACHO_PAGE);

        computeCommandSizes(L);
        emitHeaderAndCommands(L);

        padTo(L.textOffset);
        appendSection(txt);
        padTo(L.stubsOffset);
        for (u32 i = (u32)0; i < nimp; i = i + (u32)1)
            emitStub(L.stubsOffset + i * (u32)STUB_SZ, L.gotOffset + i * (u32)GOT_SZ);
        if (L.unwindSize > (u32)0)
            {
            padTo(L.unwindOffset);
            appendAll(L.unwindBytes);
            }
        if (L.ehSize > (u32)0)
            {
            padTo(L.ehOffset);
            appendAll(L.ehBytes);
            }
        if (L.hasData)
            {
            padTo(L.dataProgOffset);
            appendSection(dat);
            }
        if (L.hasImp)
            {
            padTo(L.gotOffset);
            for (u32 i = (u32)0; i < L.gotSize; i = i + (u32)1)
                put8((u32)0);
            }
        if (L.dwarf != (DwarfWriter*)0)
            {
            padTo(L.dwarfOff);
            for (u32 k = (u32)0; k < (u32)5; k = k + (u32)1)
                _out.append(L.dwarf.section(k));
            }
        padTo(L.linkeditOff);
        appendAll(rebase);
        appendAll(bind);
        _out.append(nlist);
        appendAll(indirect);
        _out.append(strtab);

        // The ad-hoc signature hashes [0, sigOffset) a page at a time.
        padTo(L.sigOffset);
        appendAll(adhocSignature(L.sigOffset, sigIdent, L.textSegEnd));
        padTo(L.linkeditOff + L.linkeditFilesz);
        }

    // The load-command sizes, which the header must state before any of them
    // is written.
    void computeCommandSizes(MachOLayout* L)
        {
        u32 dyldLen = (u32)14;                                                                                                                // "/usr/lib/dyld"
        u32 libSysLen = (u32)26;                                                                                                              // "/usr/lib/libSystem.B.dylib"
        L.nDataSects = (L.hasDataSect ? (u32)1 : (u32)0) + (L.hasModInit ? (u32)1 : (u32)0) + (L.hasImp ? (u32)1 : (u32)0) + objcSectCount() + (L.hasBss ? (u32)1 : (u32)0); // bug 642, 069
        L.szPagezero = (u32)72;
        L.szTextSeg = (u32)72 + (u32)80 * ((u32)1 + (L.hasImp ? (u32)1 : (u32)0) + (L.unwindSize > (u32)0 ? (u32)1 : (u32)0)
                                           + (L.ehSize > (u32)0 ? (u32)1 : (u32)0));
        L.szDataSeg = (u32)72 + (u32)80 * L.nDataSects;
        L.szLink = (u32)72;
        L.szDyldInfo = (u32)48;
        L.szDyld = roundUp((u32)12 + dyldLen, (u32)8);
        L.szMain = (u32)24;
        L.szDylib = roundUp((u32)24 + libSysLen, (u32)8);
        L.szSym = (u32)24;
        L.szDysym = (u32)80;
        L.szBuild = (u32)24;
        L.szUUID = (u32)24;
        L.szCodeSig = (u32)16;
        // `@loader_path` is always searched, so a program finds a shared library
        // sitting beside it without the caller having to say so.
        L.szRpath = roundUp((u32)12 + (u32)13, (u32)8); // "@loader_path" + NUL
        L.szExtraRpaths = (u32)0;
        for (u32 i = (u32)0; i < _rpaths.count(); i = i + (u32)1)
            L.szExtraRpaths = L.szExtraRpaths + roundUp((u32)12 + ((String*)_rpaths.get(i)).byteLength() + (u32)1, (u32)8);
        // One LC_LOAD_DYLIB per linked library, after libSystem's — the order
        // IS the ordinal numbering the bind stream refers to.
        L.szDeps = (u32)0;
        for (u32 i = (u32)0; i < _deps.count(); i = i + (u32)1)
            L.szDeps = L.szDeps + roundUp((u32)24 + ((MachODep*)_deps.get(i)).path().byteLength() + (u32)1, (u32)8);
        L.hasDyldInfo = L.hasImp || L.hasRebase;
        L.szDwarfSeg = L.dwarf != (DwarfWriter*)0 ? (u32)72 + (u32)5 * (u32)80 : (u32)0;
        L.ncmds = (u32)10 + (L.hasDataSeg ? (u32)1 : (u32)0) + (L.hasDyldInfo ? (u32)1 : (u32)0) + (u32)1 + (u32)1 // +LC_RPATH
                  + _deps.count() + _rpaths.count() + (L.dwarf != (DwarfWriter*)0 ? (u32)1 : (u32)0);
        L.sizeofcmds = L.szDwarfSeg + L.szPagezero + L.szTextSeg + (L.hasDataSeg ? L.szDataSeg : (u32)0) + L.szLink + (L.hasDyldInfo ? L.szDyldInfo : (u32)0) + L.szDeps + L.szDyld + L.szMain + L.szDylib + L.szSym + L.szDysym + L.szBuild + L.szUUID + L.szCodeSig + L.szRpath + L.szExtraRpaths;
        }

    void emitHeaderAndCommands(MachOLayout* L)
        {
        // Header.
        put32(MH_MAGIC_64());
        put32(CPU_TYPE_ARM64());
        put32((u32)0);
        put32((u32)2); // MH_EXECUTE
        put32(L.ncmds);
        put32(L.sizeofcmds);
        put32((u32)$1 | (u32)$4 | (u32)$80 | (u32)$200000 | tlvHeaderFlag()); // NOUNDEFS|DYLDLINK|TWOLEVEL|PIE[|HAS_TLV_DESCRIPTORS]
        put32((u32)0);

        // __PAGEZERO — the whole low 4 GB, unmapped.
        put32((u32)$19);
        put32(L.szPagezero);
        putName((u32)0, (u32)16);
        put64((u32)0, (u32)0);
        put64((u32)0, (u32)1);
        put64((u32)0, (u32)0);
        put64((u32)0, (u32)0);
        put32((u32)0);
        put32((u32)0);
        put32((u32)0);
        put32((u32)0);

        // __TEXT, holding __text and (when there are imports) __stubs.
        put32((u32)$19);
        put32(L.szTextSeg);
        putName((u32)1, (u32)16);
        putAddr((u32)0);
        put64(L.textSegEnd, (u32)0);
        put64((u32)0, (u32)0);
        put64(L.textSegEnd, (u32)0);
        put32(VM_READ() | VM_EXEC());
        put32(VM_READ() | VM_EXEC());
        put32((L.hasImp ? (u32)2 : (u32)1) + (L.unwindSize > (u32)0 ? (u32)1 : (u32)0) + (L.ehSize > (u32)0 ? (u32)1 : (u32)0));
        put32((u32)0);
        putName((u32)2, (u32)16);
        putName((u32)1, (u32)16);
        putAddr(L.textOffset);
        put64(L.textLen, (u32)0);
        put32(L.textOffset);
        put32((u32)2);
        put32((u32)0);
        put32((u32)0);
        put32((u32)$80000000 | (u32)$400);
        put32((u32)0);
        put32((u32)0);
        put32((u32)0);
        if (L.hasImp)
            {
            putName((u32)3, (u32)16);
            putName((u32)1, (u32)16);
            putAddr(L.stubsOffset);
            put64(L.stubsSize, (u32)0);
            put32(L.stubsOffset);
            put32((u32)2);
            put32((u32)0);
            put32((u32)0);
            put32((u32)$80000000 | (u32)$400);
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            }
        if (L.unwindSize > (u32)0)
            {
            putName((u32)15, (u32)16);
            putName((u32)1, (u32)16); // __unwind_info, __TEXT
            putAddr(L.unwindOffset);
            put64(L.unwindSize, (u32)0);
            put32(L.unwindOffset);
            put32((u32)2);
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            }
        if (L.ehSize > (u32)0)
            {
            putName((u32)16, (u32)16);
            putName((u32)1, (u32)16); // __eh_frame, __TEXT
            putAddr(L.ehOffset);
            put64(L.ehSize, (u32)0);
            put32(L.ehOffset);
            put32((u32)3);            // 8-byte aligned
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            put32((u32)0);
            }

        emitDataAndLinkedit(L);
        emitLinkCommands(L);
        }

    void emitDataAndLinkedit(MachOLayout* L)
        {
        // __DATA, holding __data and __got.
        if (L.hasDataSeg)
            {
            u32 segSz = L.dataSegEnd - L.dataSegFileOff;
            put32((u32)$19);
            put32(L.szDataSeg);
            putName((u32)4, (u32)16);
            putAddr(L.dataSegFileOff);
            put64(L.dataSegVmEnd - L.dataSegFileOff, (u32)0); // vmsize: __bss included; filesize below excludes it
            put64(L.dataSegFileOff, (u32)0);
            put64(segSz, (u32)0);
            put32(VM_READ() | VM_WRITE());
            put32(VM_READ() | VM_WRITE());
            put32(L.nDataSects);
            put32((u32)0);
            if (L.hasDataSect)
                {
                putName((u32)5, (u32)16);
                putName((u32)4, (u32)16);
                putAddr(L.dataProgOffset);
                put64(L.dOnly, (u32)0);
                put32(L.dataProgOffset);
                put32((u32)3);
                put32((u32)0);
                put32((u32)0);
                put32((u32)0);
                put32((u32)0);
                put32((u32)0);
                put32((u32)0);
                }
            putObjcSects((u64)0, L.dataProgOffset, true); // bug 069
            // Bug 066: the load-time constructors. Same segment, same bytes,
            // straight after __data — only the section TYPE differs, and that is
            // what makes dyld call them rather than ignore them.
            if (L.hasModInit)
                {
                putName((u32)12, (u32)16);
                putName((u32)4, (u32)16);
                putAddr(L.dataProgOffset + L.miOff);
                put64(L.miLen, (u32)0);
                put32(L.dataProgOffset + L.miOff);
                put32((u32)3);
                put32((u32)0);
                put32((u32)0);
                put32((u32)9); // S_MOD_INIT_FUNC_POINTERS
                put32((u32)0);
                put32((u32)0);
                put32((u32)0);
                }
            if (L.hasImp)
                {
                putName((u32)6, (u32)16);
                putName((u32)4, (u32)16);
                putAddr(L.gotOffset);
                put64(L.gotSize, (u32)0);
                put32(L.gotOffset);
                put32((u32)3);
                put32((u32)0);
                put32((u32)0);
                put32((u32)6); // NON_LAZY_SYMBOL_POINTERS
                put32((u32)0);
                put32((u32)0);
                put32((u32)0);
                }
            if (L.hasBss)
                {
                // Zero-fill: an address and a size, no file offset (bug 642).
                putFixed(String.withCString("__bss"), (u32)16);
                putName((u32)4, (u32)16);
                putAddr(L.bssOff);
                put64(L.bssLength, (u32)0);
                put32((u32)0);
                put32((u32)4); // align 16
                put32((u32)0);
                put32((u32)0);
                put32((u32)1); // S_ZEROFILL
                put32((u32)0);
                put32((u32)0);
                put32((u32)0);
                }
            }

        // __DWARF (-g): read by debuggers, never by dyld's code.
        if (L.dwarf != (DwarfWriter*)0)
            {
            put32((u32)$19);
            put32(L.szDwarfSeg);
            putFixed(String.withCString("__DWARF"), (u32)16);
            putAddr(L.dwarfOff + L.vmShift); // past __bss (bug 642)
            put64(roundUp(L.dwarfSize, (u32)MACHO_PAGE), (u32)0);
            put64(L.dwarfOff, (u32)0);
            put64(L.dwarfSize, (u32)0);
            put32(VM_READ());
            put32(VM_READ());
            put32((u32)5);
            put32((u32)0);
            u32 at = L.dwarfOff;
            Array* order = DwarfWriter.order();
            for (u32 k = (u32)0; k < (u32)5; k = k + (u32)1)
                {
                String* sn = String.withCString("__");
                sn.append((String*)order.get(k));
                putFixed(sn, (u32)16);
                putFixed(String.withCString("__DWARF"), (u32)16);
                putAddr(at + L.vmShift);
                put64(L.dwarf.section(k).length(), (u32)0);
                put32(at);
                put32((u32)0); // align
                put32((u32)0); // reloff
                put32((u32)0); // nreloc
                put32((u32)$02000000); // S_ATTR_DEBUG
                put32((u32)0);
                put32((u32)0);
                put32((u32)0);
                at = at + L.dwarf.section(k).length();
                }
            }

        // __LINKEDIT.
        put32((u32)$19);
        put32(L.szLink);
        putName((u32)7, (u32)16);
        putAddr(L.linkeditOff + L.vmShift); // vmaddr: past __bss (bug 642)
        put64(L.linkeditVmsz, (u32)0);
        put64(L.linkeditOff, (u32)0);
        put64(L.linkeditFilesz, (u32)0);
        put32(VM_READ());
        put32(VM_READ());
        put32((u32)0);
        put32((u32)0);
        }

    void emitLinkCommands(MachOLayout* L)
        {
        if (L.hasDyldInfo)
            {
            put32((u32)$22 | (u32)$80000000);
            put32(L.szDyldInfo);
            put32(L.hasRebase ? L.rebaseOff : (u32)0);
            put32(L.rebaseLen);
            put32(L.hasImp ? L.bindOff : (u32)0);
            put32(L.bindLen);
            put32((u32)0);
            put32((u32)0); // weak bind
            put32((u32)0);
            put32((u32)0); // lazy bind
            put32((u32)0);
            put32((u32)0); // export
            }
        put32((u32)$0E);
        put32(L.szDyld);
        put32((u32)12);
        putName((u32)8, L.szDyld - (u32)12);
        // Entry is LC_MAIN. LC_UNIXTHREAD is not an option: modern dyld rejects
        // a dynamically-linked main executable without LC_MAIN, and owning the
        // entry would mean a fully static binary with no libSystem — which is
        // exactly what this deliberately depends on.
        put32((u32)$28 | (u32)$80000000);
        put32(L.szMain);
        put64(L.textOffset + L.entryOffset, (u32)0);
        put64((u32)0, (u32)0);
        put32((u32)$0C);
        put32(L.szDylib);
        put32((u32)24);
        put32((u32)2);
        put32((u32)$510000);
        put32((u32)$10000);
        putName((u32)9, L.szDylib - (u32)24);
        // …then one per linked library, in the order that IS their ordinal
        // numbering (libSystem is 1, these are 2, 3, …). `@rpath/` because the
        // image already carries an LC_RPATH of `@loader_path`, so a library
        // sitting beside the program is found without the caller saying so.
        for (u32 i = (u32)0; i < _deps.count(); i = i + (u32)1)
            {
            String* dp = ((MachODep*)_deps.get(i)).path();
            u32 sz = roundUp((u32)24 + dp.byteLength() + (u32)1, (u32)8);
            put32((u32)$0C);
            put32(sz);
            put32((u32)24);
            put32((u32)2);
            put32((u32)$10000);
            put32((u32)$10000);
            putFixed(dp, sz - (u32)24);
            }
        put32((u32)$1C | (u32)$80000000);
        put32(L.szRpath);
        put32((u32)12);
        putName((u32)11, L.szRpath - (u32)12);
        for (u32 i = (u32)0; i < _rpaths.count(); i = i + (u32)1)
            {
            String* rp = (String*)_rpaths.get(i);
            u32 rsz = roundUp((u32)12 + rp.byteLength() + (u32)1, (u32)8);
            put32((u32)$1C | (u32)$80000000);
            put32(rsz);
            put32((u32)12);
            putFixed(rp, rsz - (u32)12);
            }
        put32((u32)$02);
        put32(L.szSym);
        put32(L.symoff);
        put32(L.nsyms);
        put32(L.stroff);
        put32(L.strsizeRaw);
        put32((u32)$0B);
        put32(L.szDysym);
        put32((u32)0);
        put32(L.ndef); // ilocalsym, nlocalsym
        put32(L.ndef);
        put32((u32)0); // iextdefsym, nextdefsym
        put32(L.ndef);
        put32(L.nimp); // iundefsym, nundefsym
        put32((u32)0);
        put32((u32)0); // toc
        put32((u32)0);
        put32((u32)0); // modtab
        put32((u32)0);
        put32((u32)0); // extrefsym
        put32(L.hasImp ? L.indOff : (u32)0);
        put32(L.nimp); // indirect symbols
        put32((u32)0);
        put32((u32)0); // extrel
        put32((u32)0);
        put32((u32)0); // locrel
        put32((u32)$32);
        put32(L.szBuild);
        put32(_platformId);
        put32(_platformVer);
        put32(_platformVer);
        put32((u32)0);
        put32((u32)$1B);
        put32(L.szUUID);
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            put8((u32)0);
        put32((u32)$1D);
        put32(L.szCodeSig);
        put32(L.sigOffset);
        put32(L.sigSize);
        }

    // The rebase stream: each `.quad <symbol>` slot in __data is a pointer dyld
    // slides for the PIE. __data is the first section of __DATA, so its section
    // offset IS its segment offset.
    Data* buildRebase(Array* rebaseOffs, bool hasRebase)
        {
        Data* rebase = new Data();
        if (!hasRebase)
            return rebase;
        rebase.appendByte((u8)((u32)$10 | (u32)1)); // SET_TYPE pointer
        for (u32 i = (u32)0; i < rebaseOffs.count(); i = i + (u32)1)
            {
            rebase.appendByte((u8)((u32)$20 | _dataSegIdx)); // SET_SEG_OFF
            ulebInto(rebase, ((Number*)rebaseOffs.get(i)).asU32());
            rebase.appendByte((u8)((u32)$50 | (u32)1)); // DO_IMM_TIMES 1
            }
        rebase.appendByte((u8)0); // DONE
        while ((rebase.length() & (u32)7) != (u32)0)
            rebase.appendByte((u8)0);
        return rebase;
        }

    // The bind stream: one GOT slot per import, all from libSystem (ordinal
    // 1) — then the __data pointer-slot binds (finding #7), each bound in
    // place at its own segment offset, addend via SET_ADDEND when non-zero.
    Data* buildBind(u32 gotOffInSeg, bool hasImp)
        {
        Data* bind = new Data();
        if (!hasImp)
            return bind;
        // Both name the ordinal whenever it changes. A dylib's is FLAT
        // lookup unless a library it imports exports the symbol (bug 440), so
        // one that imports none sets FLAT once, up front.
        // SET_DYLIB_SPECIAL_IMM with the ordinal in a 4-bit SIGNED field:
        // FLAT_LOOKUP is -2, which is 0x0E, not 0x0F (that is -1, and means
        // nothing). One byte, and the only one in a 278 KB image that was
        // wrong — plus the 32 signature bytes that hash the page it sits in.
        u32 curOrd = (u32)0; // force an initial SET
        for (u32 i = (u32)0; i < _imports.count(); i = i + (u32)1)
            {
            u32 ord = ordinalFor((String*)_imports.get(i));
            if (ord != curOrd)
                {
                bind.appendByte((u8)(setDylibOp(ord)));
                curOrd = ord;
                }
            bind.appendByte((u8)$40); // SET_SYMBOL_FLAGS
            strInto(bind, (String*)_imports.get(i));
            bind.appendByte((u8)((u32)$50 | (u32)1));      // SET_TYPE pointer
            bind.appendByte((u8)((u32)$70 | _dataSegIdx)); // SET_SEG_OFF
            ulebInto(bind, gotOffInSeg + i * (u32)GOT_SZ);
            bind.appendByte((u8)$90); // DO_BIND
            }
        for (u32 k = (u32)0; k < _dataBinds.count(); k = k + (u32)1)
            {
            Arm64Fixup* f = (Arm64Fixup*)_dataBinds.get(k);
            // An executable names the ordinal before every data bind; a
            // dylib only when it changes.
            u32 ord = ordinalFor(f.symbol());
            if (!_flatBind || ord != curOrd)
                {
                bind.appendByte((u8)(setDylibOp(ord)));
                curOrd = ord;
                }
            bind.appendByte((u8)$40); // SET_SYMBOL_FLAGS
            strInto(bind, f.symbol());
            bind.appendByte((u8)((u32)$50 | (u32)1)); // SET_TYPE pointer
            if (f.addend() != (i32)0)
                {
                bind.appendByte((u8)$60); // SET_ADDEND_SLEB
                slebInto(bind, f.addend());
                }
            bind.appendByte((u8)((u32)$70 | _dataSegIdx)); // SET_SEG_OFF
            ulebInto(bind, f.offset());
            bind.appendByte((u8)$90); // DO_BIND
            if (f.addend() != (i32)0)
                {
                bind.appendByte((u8)$60); // addend is sticky: reset
                slebInto(bind, (i32)0);
                }
            }
        bind.appendByte((u8)0); // DONE
        while ((bind.length() & (u32)7) != (u32)0)
            bind.appendByte((u8)0);
        return bind;
        }

    // Signed LEB128 (the bind stream's addend form).
    static void slebInto(Data* out, i32 v)
        {
        bool more = true;
        while (more)
            {
            u32 b = (u32)v & (u32)$7F;
            v = v >> (i32)7;
            if ((v == (i32)0 && (b & (u32)$40) == (u32)0) || (v == (i32)-1 && (b & (u32)$40) != (u32)0))
                more = false;
            else
                b = b | (u32)$80;
            out.appendByte((u8)(b));
            }
        }

    static void sortBindsByOffset(Array* binds)
        {
        // Stable and n log n (#335): ties keep their order.
        Array* keys = new Array();
        for (u32 i = (u32)0; i < binds.count(); i = i + (u32)1)
            keys.add((Object*)Number.withU32(((Arm64Fixup*)binds.get(i)).offset()));
        SortStable.byU32(binds, keys);
        }

    // Defined symbols first, then the undefined imports. Defined names go in
    // OFFSET order with ties broken on the NAME — two labels can share an
    // offset (a text label at 0 and a data label at 0 always do), and leaving
    // that tie to the table's own order would make the output depend on how the
    // map happened to hash.
    void buildSymbolTables(Map* symbols, Array* dataSyms, Array* defNames,
                           Data* strtab, Data* nlist, Data* indirect,
                           u32 textOffset, u32 dataProgOffset, bool hasImp)
        {
        strtab.appendByte((u8)0);
        u32 dataSect = (u32)1 + (hasImp ? (u32)1 : (u32)0) + gMachOTextExtra + (u32)1;
        for (u32 i = (u32)0; i < defNames.count(); i = i + (u32)1)
            {
            String* nm = (String*)defNames.get(i);
            u32 strx = strtab.length();
            strInto(strtab, nm);
            u32Into(nlist, strx);
            nlist.appendByte((u8)((u32)$0E)); // N_SECT
            nlist.appendByte((u8)(gMachODataSet.contains((Hashable*)nm)
                ? (((Number*)symbols.get((Hashable*)nm)).asU32() >= gMachOBssFrom ? gMachOBssSect : dataSect)
                : (u32)1));
            nlist.appendByte((u8)((u32)0));
            nlist.appendByte((u8)((u32)0));
            u32Into(nlist, symOffset(symbols, dataSyms, nm, textOffset, dataProgOffset));
            u32Into(nlist, (u32)1); // VMBASE high half
            }
        for (u32 i = (u32)0; i < _imports.count(); i = i + (u32)1)
            {
            u32 strx = strtab.length();
            strInto(strtab, (String*)_imports.get(i));
            u32Into(nlist, strx);
            nlist.appendByte((u8)((u32)$01)); // N_UNDF | N_EXT
            nlist.appendByte((u8)((u32)0));
            nlist.appendByte((u8)((u32)0));
            // n_desc's high byte: the library ordinal — the one the bind
            // stream names for this symbol (ordinalFor), not always libSystem's
            // 1. The two disagreed for a GOT-reached import from libobjc; the
            // reference stamps the exporting dylib's ordinal here as well.
            nlist.appendByte((u8)(ordinalFor((String*)_imports.get(i))));
            u32Into(nlist, (u32)0);
            u32Into(nlist, (u32)0);
            }
        for (u32 i = (u32)0; i < _imports.count(); i = i + (u32)1)
            u32Into(indirect, defNames.count() + i);
        }

    // adrp x16, slotpage ; ldr x16, [x16, #slotoff] ; br x16
    void emitStub(u32 stubOff, u32 slotOff)
        {
        i32 pd = (i32)(slotOff & ~(u32)$FFF) - (i32)(stubOff & ~(u32)$FFF);
        i32 imm = pd >> (i32)12;
        u32 immlo = (u32)imm & (u32)3;
        u32 immhi = ((u32)imm >> (u32)2) & (u32)$7FFFF;
        put32((u32)$90000010 | (immlo << (u32)29) | (immhi << (u32)5));
        put32((u32)$F9400210 | (((slotOff & (u32)$FFF) / (u32)8) << (u32)10));
        put32((u32)$D61F0200);
        }

    // The code-signing blobs are BIG-endian, unlike everything else in the file.
    Data* adhocSignature(u32 codeLimit, String* ident, u32 execSegLimit)
        {
        u32 CS_PAGE = (u32)4096;
        u32 idLen = ident.byteLength();
        u32 nCodeSlots = (codeLimit + CS_PAGE - (u32)1) / CS_PAGE;
        u32 hdr = (u32)88;
        u32 identOffset = hdr;
        u32 hashOffset = identOffset + idLen + (u32)1;
        u32 cdLength = hashOffset + nCodeSlots * (u32)32;

        Data* cd = new Data();
        be32Into(cd, (u32)$fade0c02); // CSMAGIC_CODEDIRECTORY
        be32Into(cd, cdLength);
        be32Into(cd, (u32)$20400);
        be32Into(cd, (u32)$2); // flags: adhoc
        be32Into(cd, hashOffset);
        be32Into(cd, identOffset);
        be32Into(cd, (u32)0);
        be32Into(cd, nCodeSlots);
        be32Into(cd, codeLimit);
        cd.appendByte((u8)32); // hashSize
        cd.appendByte((u8)2);  // hashType = SHA-256
        cd.appendByte((u8)0);  // platform
        cd.appendByte((u8)12); // pageSize = log2(4096)
        be32Into(cd, (u32)0);                     // spare2
        be32Into(cd, (u32)0);                     // scatterOffset
        be32Into(cd, (u32)0);                     // teamOffset
        be32Into(cd, (u32)0);                     // spare3
        be64Into(cd, (u32)0, (u32)0);             // codeLimit64
        be64Into(cd, (u32)0, (u32)0);             // execSegBase
        be64Into(cd, execSegLimit, (u32)0);
        be64Into(cd, (u32)1, (u32)0); // execSegFlags = MAIN_BINARY
        strInto(cd, ident);
        for (u32 i = (u32)0; i < nCodeSlots; i = i + (u32)1)
            {
            u32 off = i * CS_PAGE;
            u32 len = codeLimit - off;
            if (len > CS_PAGE)
                len = CS_PAGE;
            MachOSha256* h = new MachOSha256();
            h.updateData(_out, off, len);
            h.finaliseInto(cd);
            }
        Data* sb = new Data(); // SuperBlob { CodeDirectory }
        be32Into(sb, (u32)$fade0cc0);
        be32Into(sb, (u32)12 + (u32)8 + cdLength);
        be32Into(sb, (u32)1);
        be32Into(sb, (u32)0);  // slot type = CodeDirectory
        be32Into(sb, (u32)20); // offset
        sb.append(cd);
        return sb;
        }

    void appendAll(Data* a)
        {
        _out.append(a);
        }
    void appendArray(Array* a)
        {
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            _out.appendByte((u8)((Number*)a.get(i)).asU32());
        }
    void appendSection(SectionBytes* s)
        {
        s.appendRangeTo(_out, (u32)0, s.length());
        }

    static void ulebInto(Data* a, u32 v)
        {
        while (true)
            {
            u32 b = v & (u32)$7F;
            v = v >> (u32)7;
            if (v != (u32)0)
                b = b | (u32)$80;
            a.appendByte((u8)(b));
            if (v == (u32)0)
                return;
            }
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

    static void be32Into(Data* a, u32 v)
        {
        for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
            a.appendByte((u8)((v >> ((u32)8 * ((u32)3 - i))) & (u32)$FF));
        }

    static void be64Into(Data* a, u32 lo, u32 hi)
        {
        be32Into(a, hi);
        be32Into(a, lo);
        }

    // An assembler-local label: a branch or data label the assembly resolved
    // (`L…`, `.L…`, and a split build's `__L<n>$…`). A linked image's symbol
    // table leaves them out (#1708), as Apple's linker leaves out L names: a
    // program's own symbols all start with `_`, and nothing reads a label
    // once the image is linked. They were most of the table, four to an
    // inline retain or release.
    static bool isAsmLabel(String* nm)
        {
        if (nm.hasPrefix(String.withCString("L")) || nm.hasPrefix(String.withCString(".L")))
            return true;
        if (!nm.hasPrefix(String.withCString("__L")))
            return false;
        u32 i = (u32)3;
        while (i < nm.byteLength() && nm.byteAt(i) >= (u8)'0' && nm.byteAt(i) <= (u8)'9')
            i = i + (u32)1;
        return i > (u32)3 && i < nm.byteLength() && nm.byteAt(i) == (u8)'$';
        }

    // The names a linked image's symbol table lists, by offset, then by name
    // (assembler-local labels left out). Each is sorted as its offset in
    // eight hex digits followed by the name, whose plain order is that order;
    // an insertion sort over the names, two map lookups a comparison, took
    // minutes linking xcc itself (#63).
    static Array* sortedByOffsetThenName(Map* symbols)
        {
        Array* names = symbols.allKeys();
        Array* keyed = new Array();
        Map* nameOf = new Map();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* nm = (String*)names.get(i);
            if (MachO.isAsmLabel(nm))
                continue;
            String* k = new String();
            k.appendFormat("%08x", ((Number*)symbols.get((Hashable*)nm)).asU32());
            k.append(nm);
            keyed.add((Object*)k);
            nameOf.set((Hashable*)k, (Object*)nm);
            }
        keyed.sort();
        Array* out = new Array();
        for (u32 i = (u32)0; i < keyed.count(); i = i + (u32)1)
            out.add(nameOf.get((Hashable*)keyed.get(i)));
        return out;
        }
    }
