// Ir.xc — the IR the front end hands to a back end, and the text it prints as.
// =========================================================================
//
// self-hosting M6b. The port of XTIRModule / XTIRFunction / XTIRBlock /
// XTIRInsn / XTIROperand and of XTIRPrinter, which between them define the
// text that crosses the front-end / back-end process boundary. The ORACLE for
// this module is `xtc-fe` itself: its ordinary output IS this text, so a
// ported lowering can be diffed against the original byte for byte.
//
// Two shortcuts, both the same one the parser and analyser ports took:
//
//   * A TYPE is its spelling. `U16`, `Ptr(U8, unbanked)`, `Agg(0)`, `Mem` —
//     the printer only ever renders a type, and the lowering only ever needs
//     to compare and construct them, so a String carries the whole job and
//     there is no type table to keep in step.
//   * An OPERAND holds the value it uses, not its id. The original prints
//     through a per-function renumbering map (creation order is not print
//     order); holding the object means the printer can stamp a print-id on
//     each value and read it back through the operand with no map at all.
//
// Print-ids are assigned in the original's canonical order — parameters,
// pinned locals, then block by block: phis, instructions, terminator — which
// is what makes the two texts comparable at all.

#import "Foundation.xc"
#import "Files.xc"
#import "Process.xc"
#import "Stdio.xc"

// -g: source locations, the port of XTIRDbgLoc's class side. The location
// lowering is AT is process state, as the original's is: an instruction made
// while one is current takes it (IRInsn.with), so each statement's code carries
// the statement's line without every construction site passing it. None is
// current without -g, and then no instruction carries one and the IR text is
// unchanged. The FILES the locations number are the text's `dbgfile` lines.
class IRDbg
    {
    static bool _has;
    static u32 _file;
    static u32 _line;
    static u32 _col;
    static Array* _files; // String@, indexed by file id
    static String* _cwd;  // what a relative path is taken against
    static Map* _idByRaw; // a path as the source spelt it -> its file id (Number@)
    static String* _libRoot; // the standard library's root, as the front end found it
    u8 _unused;           // no instances: every entry point is static

    // The root the front end found the standard library under (supportRoot):
    // `support/` in the build tree, `<prefix>/lib/xc` in an install.
    static void setLibRoot(String* root)
        {
        _libRoot = root;
        }

    // Is this source file the standard library's? Both layouts: a path under
    // a `support/` directory, or under the root the library was found in.
    // Only `/support/` was tested, so an INSTALLED xcc took its own library
    // for the program's code: --par-style=auto outlined the library's loops and a
    // C program built with it crashed at -O3.
    static bool isLibraryPath(String* path)
        {
        if (path == (String*)0)
            return false;
        if (path.contains(String.withCString("/support/")))
            return true;
        if (_libRoot == (String*)0 || _libRoot.byteLength() == (u32)0)
            return false;
        // In the form the debug files are recorded in: absolute, `.` and `..`
        // resolved. The root comes from argv[0], `./bin/xcc` gives `./lib/xc`.
        String* r = IRDbg.canonicalPath(_libRoot);
        if (!r.hasSuffix(String.withCString("/")))
            r.appendCString("/");
        return path.hasPrefix(r) || path.contains(r);
        }

    void init(void)
        {
        _unused = (u8)0;
        }

    static bool hasCurrent(void)       { return _has; }
    static u32 currentFile(void)       { return _file; }
    static u32 currentLine(void)       { return _line; }
    static u32 currentCol(void)        { return _col; }

    static void setCurrent(u32 file, u32 line, u32 col)
        {
        _has = true;
        _file = file;
        _line = line;
        _col = col;
        }
    static void clearCurrent(void)
        {
        _has = false;
        _file = (u32)0;
        _line = (u32)0;
        _col = (u32)0;
        }

    static Array* files(void)
        {
        if (_files == (Array*)0)
            _files = new Array();
        return _files;
        }
    static u32 fileIdForPath(String* path)
        {
        Array* fs = IRDbg.files();
        for (u32 i = (u32)0; i < fs.count(); i = i + (u32)1)
            if (((String*)fs.get(i)).equals(path))
                return i;
        fs.add((Object*)path);
        return fs.count() - (u32)1;
        }
    static void setPath(String* path, u32 fileId)
        {
        Array* fs = IRDbg.files();
        while (fs.count() <= fileId)
            fs.add((Object*)String.withCString(""));
        fs.set(fileId, (Object*)path);
        }
    static void resetFiles(void)
        {
        _files = new Array();
        _idByRaw = new Map();
        IRDbg.clearCurrent();
        }

    // The file id of a path as a node spells it: canonicalised once, then
    // remembered, since every statement asks.
    static u32 fileIdForSourcePath(String* raw)
        {
        if (_idByRaw == (Map*)0)
            _idByRaw = new Map();
        Object* hit = _idByRaw.get((Hashable*)raw);
        if (hit != (Object*)0)
            return ((Number*)hit).asU32();
        u32 id = IRDbg.fileIdForPath(IRDbg.canonicalPath(raw));
        _idByRaw.set((Hashable*)String.withString(raw), (Object*)Number.with(id));
        return id;
        }

    // The directory a relative source path is resolved against — the
    // process's working directory, which the driver supplies (this module
    // stays free of libc).
    static void setWorkingDirectory(String* d) { _cwd = d; }

    // A path as the debug information records it: absolute, with no `.` or
    // `..` and no empty component — what NSString's stringByStandardizingPath
    // gives on an absolute path. Its `..` is LEXICAL (`/var/tmp/../x` is
    // `/var/x` though /var is a link), and on macOS a leading `/private` goes
    // when the path without it still exists (the temporary directory lives
    // under it).
    static String* canonicalPath(String* path)
        {
        if (path == (String*)0 || path.byteLength() == (u32)0)
            return String.withCString("");
        String* abs = path;
        if (path.byteAt((u32)0) != (u8)'/')
            {
            abs = String.withString(_cwd == (String*)0 ? String.withCString("") : _cwd);
            if (abs.byteLength() == (u32)0 || abs.byteAt(abs.byteLength() - (u32)1) != (u8)'/')
                abs.appendCString("/");
            abs.append(path);
            }
        Array* parts = abs.splitOnByte((u8)'/');
        Array* keep = new Array();
        for (u32 i = (u32)0; i < parts.count(); i = i + (u32)1)
            {
            String* c = (String*)parts.get(i);
            if (c.byteLength() == (u32)0 || c.equals(String.withCString(".")))
                continue;
            if (c.equals(String.withCString("..")))
                {
                if (keep.count() > (u32)0)
                    keep.removeLast();
                continue;
                }
            keep.add((Object*)c);
            }
        String* out = String.withCString("");
        for (u32 i = (u32)0; i < keep.count(); i = i + (u32)1)
            {
            out.appendCString("/");
            out.append((String*)keep.get(i));
            }
        if (out.byteLength() == (u32)0)
            return String.withCString("/");
        if (out.hasPrefix(String.withCString("/private/")))
            {
            String* rest = out.substringFromByte((u32)8);
            if (Files.exists(rest))
                return rest;
            }
        return out;
        }
    }

class IRValue
    {
    u32 _pid;    // the number the printer gives it, `%3`
    String* _ty; // its type spelling
    // The order this value was CREATED in. The original allocates a value id at
    // creation and a back end lays out frame slots in id order, so a pass that
    // rewrites a function shifts every slot after the values it made. The port
    // stamps print-ids only at print time, which is dense and renumbered — so
    // the creation order has to be recorded separately for a back end to
    // reproduce the same frame.
    u32 _seq;
    static u32 _nextSeq;
    // The arm64 back end's liveness numbers values densely per run (lvIndex):
    // the run, and the number in it.
    u32 _lsRun;
    u32 _lsIndex;

    void init(void)
        {
        _pid = (u32)0;
        _ty = String.withCString("Void");
        stamp();
        }
    void init(String* t)
        {
        _pid = (u32)0;
        _ty = t;
        stamp();
        }
    void stamp(void)
        {
        _nextSeq = _nextSeq + (u32)1;
        _seq = _nextSeq;
        }
    u32 lsRun(void)
        {
        return _lsRun;
        }
    u32 lsIndex(void)
        {
        return _lsIndex;
        }
    void setLs(u32 run, u32 i)
        {
        _lsRun = run;
        _lsIndex = i;
        }
    u32 seq(void)
        {
        return _seq;
        }
    u32 pid(void)
        {
        return _pid;
        }
    void setPid(u32 v)
        {
        _pid = v;
        }
    String* ty(void)
        {
        return _ty;
        }
    void setTy(String* t)
        {
        _ty = t;
        }
    }

// Kinds an operand can take. The original's XTIROperandKind, in its order.
#import "IrDefs.xc"

    class IROperand
    {
    u8 _kind;
    IRValue* _val;  // OPK_USE
    i64 _imm;       // OPK_IMMI
    bool _uimm;     // …and whether its bits read as an UNSIGNED quantity
    String* _fpHex; // OPK_IMMF — the double's 64 raw bits, as 16 hex digits
    String* _ty;    // OPK_IMMI / OPK_IMMF
    String* _name;  // OPK_SYM
    IRBlock* _blk;  // OPK_BLOCK
    u32 _cid;       // OPK_CPOOL

    void init(void)
        {
        _kind = (u8)OPK_USE;
        _imm = (i64)0;
        _uimm = false;
        _cid = (u32)0;
        }

    static IROperand* useVal(IRValue* v)
        {
        IROperand* o = new IROperand();
        o._kind = (u8)OPK_USE;
        o._val = v;
        return o;
        }

    static IROperand* immI(i64 v, String* t)
        {
        IROperand* o = new IROperand();
        o._kind = (u8)OPK_IMMI;
        o._imm = v;
        o._ty = t;
        return o;
        }

    // The same immediate, read as an unsigned quantity. A byte-list assembles
    // BYTES into a value — `{$00, $00, $00, $80}` is 2147483648, not −1 — so
    // the pattern's top bit is a magnitude, not a sign, whatever the target's
    // own signedness says. The original carries a 64-bit value and never has
    // to make the distinction; a 32-bit one does.
    static IROperand* immU(u32 v, String* t)
        {
        IROperand* o = new IROperand();
        o._kind = (u8)OPK_IMMI;
        o._imm = (i64)v;
        o._uimm = true;
        o._ty = t;
        return o;
        }

    // The same, at full width — for a literal whose bits fill an i64 and so
    // arrives here negative without meaning to be.
    static IROperand* immU64(u64 v, String* t)
        {
        IROperand* o = new IROperand();
        o._kind = (u8)OPK_IMMI;
        o._imm = (i64)v;
        o._uimm = true;
        o._ty = t;
        return o;
        }

    // A float immediate is spelled by its BITS, not by its value — the text
    // has to round-trip exactly, and a decimal rendering does not. The caller
    // hands over the 64 bits already spelled, because appendFormat has no
    // zero-padded hex and a `%lx` would drop the leading zeroes that make the
    // field 16 digits wide.
    static IROperand* immF(String* hex64, String* t)
        {
        IROperand* o = new IROperand();
        o._kind = (u8)OPK_IMMF;
        o._fpHex = hex64;
        o._ty = t;
        return o;
        }

    static IROperand* sym(String* n)
        {
        IROperand* o = new IROperand();
        o._kind = (u8)OPK_SYM;
        o._name = n;
        return o;
        }

    static IROperand* block(IRBlock* b)
        {
        IROperand* o = new IROperand();
        o._kind = (u8)OPK_BLOCK;
        o._blk = b;
        return o;
        }

    // A reference into the module's constant pool — how an inline-asm body
    // reaches the IR without the IR having to understand a word of it.
    static IROperand* cpool(u32 id)
        {
        IROperand* o = new IROperand();
        o._kind = (u8)OPK_CPOOL;
        o._cid = id;
        return o;
        }

    u8 kind(void)
        {
        return _kind;
        }
    IRValue* val(void)
        {
        return _val;
        }
    IRBlock* blk(void)
        {
        return _blk;
        }
    // What a BACK END reads off an operand the printer only ever renders: the
    // immediate itself, the type it was spelled with, the symbol it names, and
    // the constant-pool slot it points at.
    i64 imm(void)
        {
        return _imm;
        }
    // Whether those bits read as an UNSIGNED quantity — the printer spells
    // `%lu` when they do, so a pass that rebuilds an immediate has to carry
    // this or a large U32 comes back out as a negative number.
    bool uimm(void)
        {
        return _uimm;
        }
    String* fpHex(void)
        {
        return _fpHex;
        }
    String* ty(void)
        {
        return _ty;
        }
    String* name(void)
        {
        return _name;
        }
    u32 cid(void)
        {
        return _cid;
        }

    String* text(void)
        {
        if (_kind == (u8)OPK_USE)
            {
            String* s = String.withCString("%");
            s.appendFormat("%ld", (i32)(_val == 0 ? (u32)0 : _val.pid()));
            return s;
            }
        if (_kind == (u8)OPK_IMMI)
            {
            String* s = String.withCString("#");
            // withI64/withU64, not "%ld": appendFormat understands one `l`, so
            // its widest integer is 32 bits, while the oracle prints %lld. A
            // 64-bit Const would have truncated here even with a wide payload.
            if (_uimm)
                s.appendFormat("%s:%s", String.withU64((u64)_imm).cString(), _ty.cString());
            else
                s.appendFormat("%s:%s", String.withI64(_imm).cString(), _ty.cString());
            return s;
            }
        if (_kind == (u8)OPK_IMMF)
            {
            String* s = String.withCString("#fp");
            s.append(_fpHex);
            s.appendCString(":");
            s.append(_ty);
            return s;
            }
        if (_kind == (u8)OPK_SYM)
            {
            String* s = String.withCString("@");
            s.append(_name);
            return s;
            }
        if (_kind == (u8)OPK_BLOCK)
            return _blk == 0 ? String.withCString("bb_?") : _blk.name();
        String* s = String.withCString("#cpool:");
        s.appendFormat("%ld", (i32)_cid);
        return s;
        }
    }

// Opcodes as numbers. An instruction keeps its mnemonic String, which is what
// the printer and the back ends read, and carries this number as well, looked
// up from the mnemonic when the instruction is made (IRInsn.with). The
// optimiser tests the number and IROp's property table instead of comparing
// strings, each comparison of which built and freed a String. The numbering is
// private to the process and may be reordered freely; opCount stays last.
enum IROpcode = {
    opUnknown = 0,
    // Constants and moves
    opConst,
    opCopy,
    // Integer arithmetic
    opAdd,
    opSub,
    opMul,
    opSDiv,
    opUDiv,
    opSRem,
    opURem,
    opNeg,
    // Floating point
    opFAdd,
    opFSub,
    opFMul,
    opFDiv,
    opFNeg,
    opFSqrt,
    // Bitwise and shifts
    opAnd,
    opOr,
    opXor,
    opNot,
    opShl,
    opLShr,
    opAShr,
    opRol,
    opRor,
    // Conversions
    opSExt,
    opZExt,
    opTrunc,
    opBitcast,
    opIntToPtr,
    opPtrToInt,
    opFpToSI,
    opFpToUI,
    opSIToFp,
    opUIToFp,
    opFpExt,
    opFpTrunc,
    opClassDowncast,
    opClassDowncastFailable,
    // Compares and selects
    opICmp,
    opFCmp,
    opSelect,
    // Memory
    opLoad,
    opStore,
    opLoadVolatile,
    opStoreVolatile,
    opMemCopy,
    opMemSet,
    opAddrOf,
    // Aggregates
    opAggBuild,
    opAggExtract,
    opAggInsert,
    opAggLoad,
    opAggStore,
    opFieldAddr,
    opElementAddr,
    // Control flow
    opBranch,
    opCondBranch,
    opSwitch,
    opReturn,
    opIndirectBranch,
    opUnreachable,
    // Calls
    opCall,
    opCallIndirect,
    opCallCloaked,
    opCallBanked,
    opCallBankedIndirect,
    opVTblDispatch,
    opProtoDispatch,
    opProtoLoad,
    opVTblLoad,
    // Exceptions (C++)
    opInvoke,
    opLandingPad,
    opResume,
    opEhSelector,
    opEhTypeId,
    // Variadic access
    opVaStart,
    opVaArg,
    // Phi
    opPhi,
    // ARC
    opRetain,
    opRelease,
    opAutorelease,
    opWeakRegister,
    opWeakUnregister,
    opWeakLoad,
    // Banking
    opBankSave,
    opBankRestore,
    opBankSelectFor,
    // Inline assembly and debug
    opAsm,
    opDbgValue,
    // SIMD
    opVLoad,
    opVStore,
    opVSplat,
    opVAdd,
    opVSub,
    opVMul,
    opVDiv,
    opVSqrt,
    opVAnd,
    opVOr,
    opVXor,
    opVMax,
    opVMin,
    opVICmp,
    opVAddLP,
    opVMulHi,
    opVLShr,
    opVShl,
    opVNot,
    opVExtract,
    opVBsl,
    opVRotl,
    opVReduceAdd,
    opVReduceMax,
    opVReduceMin,
    opVFCmp,
    opVSIToFp,
    opVFpToSI,
    // The 16-bit floats' lanes (float sizes P1): f16 to and from f32, u16
    // widened (shifted) and 32-bit lanes narrowed, and FEAT_FP16 arithmetic.
    opVFpExt,
    opVFpTrunc,
    opVWiden,
    opVNarrow,
    opVHAdd,
    opVHSub,
    opVHMul,
    opVHDiv,
    opVHSqrt,
    // Atomics (C and C++ through the LLVM reader): each takes and returns
    // the memory token, and an ordering as an immediate (ATOMIC_* in
    // IrDefs.xc). AtomicRMW: (addr, value, ATOMIC_RMW_*, order) -> the old
    // value. CmpXchg: (addr, expected, new, order) -> the old value.
    // AtomicLoad: (addr, order). AtomicStore: (addr, value, order). Fence:
    // (order, single-thread 0/1).
    opAtomicRMW,
    opCmpXchg,
    opAtomicLoad,
    opAtomicStore,
    opFence,
    opCount
};

// The opcode property table: one row of OPF_* bits per opcode (IrDefs.xc says
// what each bit means), and the mnemonic each number stands for. Built on
// first use. The bits are filled from the predicates the optimiser had; where
// those disagree, a caller combines bits with single opcodes so that it keeps
// its own set.
class IROp
    {
    static Map* _byName;   // mnemonic -> its number (Number@)
    static Array* _names;  // number -> mnemonic (String@)
    static Data* _store;   // the bits, a u32 per number
    static u32* _flags;    // _store's bytes
    u8 _unused;            // no instances: every entry point is static

    static void def(u16 oc, string name, u32 flags)
        {
        String* s = String.withCString(name);
        _byName.set((Hashable*)s, (Object*)Number.with(oc));
        _names.set(oc, (Object*)s);
        _flags[oc] = flags;
        }

    static void build(void)
        {
        u32 n = opCount;
        _byName = new Map();
        _names = new Array();
        for (u32 i = 0; i < n; i = i + 1)
            _names.add((Object*)0);
        _store = Data.withLength(n * 4);
        _flags = (u32*)_store.bytes();
        IROp.def(opUnknown, "?", 0);
        IROp.def(opConst, "Const", OPF_PURE);
        IROp.def(opCopy, "Copy", OPF_PURE);
        IROp.def(opAdd, "Add", OPF_PURE);
        IROp.def(opSub, "Sub", OPF_PURE);
        IROp.def(opMul, "Mul", OPF_PURE);
        IROp.def(opSDiv, "SDiv", OPF_TRAPS);
        IROp.def(opUDiv, "UDiv", OPF_TRAPS);
        IROp.def(opSRem, "SRem", OPF_TRAPS);
        IROp.def(opURem, "URem", OPF_TRAPS);
        IROp.def(opNeg, "Neg", OPF_PURE);
        IROp.def(opFAdd, "FAdd", OPF_PURE);
        IROp.def(opFSub, "FSub", OPF_PURE);
        IROp.def(opFMul, "FMul", OPF_PURE);
        IROp.def(opFDiv, "FDiv", OPF_TRAPS);
        IROp.def(opFNeg, "FNeg", OPF_PURE);
        IROp.def(opFSqrt, "FSqrt", OPF_PURE);
        IROp.def(opAnd, "And", OPF_PURE);
        IROp.def(opOr, "Or", OPF_PURE);
        IROp.def(opXor, "Xor", OPF_PURE);
        IROp.def(opNot, "Not", OPF_PURE);
        IROp.def(opShl, "Shl", OPF_PURE);
        IROp.def(opLShr, "LShr", OPF_PURE);
        IROp.def(opAShr, "AShr", OPF_PURE);
        IROp.def(opRol, "Rol", OPF_PURE);
        IROp.def(opRor, "Ror", OPF_PURE);
        IROp.def(opSExt, "SExt", OPF_PURE);
        IROp.def(opZExt, "ZExt", OPF_PURE);
        IROp.def(opTrunc, "Trunc", OPF_PURE);
        IROp.def(opBitcast, "Bitcast", OPF_PURE);
        IROp.def(opIntToPtr, "IntToPtr", OPF_PURE);
        IROp.def(opPtrToInt, "PtrToInt", OPF_PURE);
        IROp.def(opFpToSI, "FpToSI", OPF_PURE);
        IROp.def(opFpToUI, "FpToUI", OPF_PURE);
        IROp.def(opSIToFp, "SIToFp", OPF_PURE);
        IROp.def(opUIToFp, "UIToFp", OPF_PURE);
        IROp.def(opFpExt, "FpExt", OPF_PURE);
        IROp.def(opFpTrunc, "FpTrunc", OPF_PURE);
        IROp.def(opClassDowncast, "ClassDowncast", 0);
        IROp.def(opClassDowncastFailable, "ClassDowncastFailable", 0);
        IROp.def(opICmp, "ICmp", OPF_PURE);
        IROp.def(opFCmp, "FCmp", OPF_PURE);
        IROp.def(opSelect, "Select", OPF_PURE);
        IROp.def(opLoad, "Load", OPF_MEM);
        IROp.def(opStore, "Store", OPF_MEM | OPF_WRITES);
        IROp.def(opLoadVolatile, "LoadVolatile", OPF_MEM);
        IROp.def(opStoreVolatile, "StoreVolatile", OPF_MEM | OPF_WRITES);
        IROp.def(opMemCopy, "MemCopy", OPF_MEM | OPF_WRITES | OPF_CLOBBERS);
        IROp.def(opMemSet, "MemSet", OPF_MEM | OPF_WRITES | OPF_CLOBBERS);
        IROp.def(opAddrOf, "AddrOf", OPF_PURE);
        IROp.def(opAggBuild, "AggBuild", 0);
        IROp.def(opAggExtract, "AggExtract", 0);
        IROp.def(opAggInsert, "AggInsert", 0);
        IROp.def(opAggLoad, "AggLoad", OPF_MEM);
        IROp.def(opAggStore, "AggStore", OPF_MEM | OPF_WRITES);
        IROp.def(opFieldAddr, "FieldAddr", OPF_PURE);
        IROp.def(opElementAddr, "ElementAddr", OPF_PURE);
        IROp.def(opBranch, "Branch", OPF_TERM);
        IROp.def(opCondBranch, "CondBranch", OPF_TERM);
        IROp.def(opSwitch, "Switch", OPF_TERM);
        IROp.def(opReturn, "Return", OPF_TERM);
        IROp.def(opIndirectBranch, "IndirectBranch", OPF_TERM);
        IROp.def(opUnreachable, "Unreachable", OPF_TERM);
        IROp.def(opCall, "Call", OPF_MEM | OPF_WRITES | OPF_CALL | OPF_CALL_DIRECT | OPF_CLOBBERS);
        IROp.def(opCallIndirect, "CallIndirect", OPF_MEM | OPF_WRITES | OPF_CALL | OPF_CLOBBERS);
        IROp.def(opCallCloaked, "CallCloaked", OPF_MEM | OPF_WRITES | OPF_CALL | OPF_CALL_DIRECT | OPF_CLOBBERS);
        IROp.def(opCallBanked, "CallBanked", OPF_MEM | OPF_WRITES | OPF_CALL | OPF_CALL_DIRECT | OPF_CLOBBERS);
        IROp.def(opCallBankedIndirect, "CallBankedIndirect", OPF_MEM | OPF_WRITES | OPF_CALL | OPF_CLOBBERS);
        IROp.def(opVTblDispatch, "VTblDispatch", OPF_MEM | OPF_WRITES | OPF_DISPATCH | OPF_CLOBBERS);
        IROp.def(opProtoDispatch, "ProtoDispatch", OPF_MEM | OPF_WRITES | OPF_DISPATCH | OPF_CLOBBERS);
        IROp.def(opProtoLoad, "ProtoLoad", OPF_MEM);
        IROp.def(opVTblLoad, "VTblLoad", OPF_MEM);
        IROp.def(opInvoke, "Invoke", OPF_WRITES | OPF_CLOBBERS | OPF_TERM);
        IROp.def(opLandingPad, "LandingPad", 0);
        IROp.def(opResume, "Resume", OPF_TERM);
        IROp.def(opEhSelector, "EhSelector", 0);
        IROp.def(opEhTypeId, "EhTypeId", 0);
        IROp.def(opVaStart, "VaStart", OPF_WRITES);
        IROp.def(opVaArg, "VaArg", OPF_WRITES);
        IROp.def(opPhi, "Phi", 0);
        IROp.def(opRetain, "Retain", OPF_MEM | OPF_WRITES);
        IROp.def(opRelease, "Release", OPF_MEM | OPF_WRITES | OPF_CLOBBERS);
        IROp.def(opAutorelease, "Autorelease", OPF_MEM | OPF_WRITES | OPF_CLOBBERS);
        IROp.def(opWeakRegister, "WeakRegister", OPF_MEM | OPF_WRITES | OPF_CLOBBERS);
        IROp.def(opWeakUnregister, "WeakUnregister", OPF_MEM | OPF_WRITES | OPF_CLOBBERS);
        IROp.def(opWeakLoad, "WeakLoad", OPF_MEM | OPF_CLOBBERS);
        IROp.def(opBankSave, "BankSave", 0);
        IROp.def(opBankRestore, "BankRestore", 0);
        IROp.def(opBankSelectFor, "BankSelectFor", 0);
        IROp.def(opAsm, "Asm", OPF_MEM | OPF_WRITES);
        IROp.def(opDbgValue, "DbgValue", 0);
        IROp.def(opVLoad, "VLoad", OPF_MEM);
        IROp.def(opVStore, "VStore", OPF_MEM | OPF_WRITES);
        IROp.def(opVSplat, "VSplat", 0);
        IROp.def(opVAdd, "VAdd", 0);
        IROp.def(opVSub, "VSub", 0);
        IROp.def(opVMul, "VMul", 0);
        IROp.def(opVDiv, "VDiv", 0);
        IROp.def(opVSqrt, "VSqrt", 0);
        IROp.def(opVAnd, "VAnd", 0);
        IROp.def(opVOr, "VOr", 0);
        IROp.def(opVXor, "VXor", 0);
        IROp.def(opVMax, "VMax", 0);
        IROp.def(opVMin, "VMin", 0);
        IROp.def(opVICmp, "VICmp", 0);
        IROp.def(opVAddLP, "VAddLP", 0);
        IROp.def(opVMulHi, "VMulHi", 0);
        IROp.def(opVLShr, "VLShr", 0);
        IROp.def(opVShl, "VShl", 0);
        IROp.def(opVNot, "VNot", 0);
        IROp.def(opVExtract, "VExtract", 0);
        IROp.def(opVBsl, "VBsl", 0);
        IROp.def(opVRotl, "VRotl", 0);
        IROp.def(opVReduceAdd, "VReduceAdd", 0);
        IROp.def(opVReduceMax, "VReduceMax", 0);
        IROp.def(opVReduceMin, "VReduceMin", 0);
        IROp.def(opVFCmp, "VFCmp", 0);
        IROp.def(opVSIToFp, "VSIToFp", 0);
        IROp.def(opVFpToSI, "VFpToSI", 0);
        IROp.def(opVFpExt, "VFpExt", 0);
        IROp.def(opVFpTrunc, "VFpTrunc", 0);
        IROp.def(opVWiden, "VWiden", 0);
        IROp.def(opVNarrow, "VNarrow", 0);
        IROp.def(opVHAdd, "VHAdd", 0);
        IROp.def(opVHSub, "VHSub", 0);
        IROp.def(opVHMul, "VHMul", 0);
        IROp.def(opVHDiv, "VHDiv", 0);
        IROp.def(opVHSqrt, "VHSqrt", 0);
        IROp.def(opAtomicRMW, "AtomicRMW", OPF_MEM | OPF_WRITES);
        IROp.def(opCmpXchg, "CmpXchg", OPF_MEM | OPF_WRITES);
        IROp.def(opAtomicLoad, "AtomicLoad", OPF_MEM | OPF_WRITES);
        IROp.def(opAtomicStore, "AtomicStore", OPF_MEM | OPF_WRITES);
        IROp.def(opFence, "Fence", OPF_MEM | OPF_WRITES);
        for (u32 i = 0; i < n; i = i + 1)
            {
            if (_names.get(i) == (Object*)0)
                {
                Stdio.error(String.withFormat("xcc: internal error: opcode %ld has no row in the opcode table\n", (i32)i));
                Process.exit(2);
                }
            }
        }

    // The number of a mnemonic, or opUnknown for one that is not an opcode.
    static u16 find(String* mnemonic)
        {
        if (_byName == (Map*)0)
            IROp.build();
        Number* oc = (Number*)_byName.get((Hashable*)mnemonic);
        if (oc == (Number*)0)
            return opUnknown;
        return oc.asU16();
        }

    // The number of a mnemonic the compiler itself made. An unknown one is a
    // compiler bug: stop rather than let every opcode test miss it.
    static u16 of(String* mnemonic)
        {
        u16 oc = IROp.find(mnemonic);
        if (oc == opUnknown)
            {
            Stdio.error(String.withFormat("xcc: internal error: '%s' is not an IR opcode\n", mnemonic.cString()));
            Process.exit(2);
            }
        return oc;
        }

    static u32 flags(u16 oc)
        {
        if (_byName == (Map*)0)
            IROp.build();
        return _flags[oc];
        }

    static bool has(u16 oc, u32 bits)
        {
        return (IROp.flags(oc) & bits) != 0;
        }

    static String* name(u16 oc)
        {
        if (_byName == (Map*)0)
            IROp.build();
        return (String*)_names.get(oc);
        }
    }

// IR types, parsed once. A type stays its spelling everywhere it is printed or
// built; IRType answers questions about one (what kind, how wide, how many
// lanes, what it points at) from a record parsed the first time a spelling is
// seen and cached by its text, so equal spellings share one record and a test
// allocates nothing. Every entry point takes the spelling and answers false or
// 0 for a null one.
enum IRTypeTag = {
    tyOther = 0, // a spelling none of the kinds below covers
    tyVoid,
    tyBool,
    tyI8,
    tyU8,
    tyI16,
    tyU16,
    tyI32,
    tyU32,
    tyI64,
    tyU64,
    tyF32,
    tyF64,
    tyMem,       // the memory token
    tyPtr,       // `Ptr(X, bank)`
    tyAgg,       // `Agg(N)`
    tyVec        // `Vec(L)` (16 bytes) or `Vec(L, bytes)`
};

class IRType
    {
    String* _spell; // the spelling, a private copy
    u8 _tag;        // IRTypeTag
    u32 _bytes;     // a scalar's byte width (Bool, the integers, the floats); 0 for any other
    u32 _vecBytes;  // a vector's byte width
    u32 _lanes;     // a vector's lane count, when its lane is a scalar
    u32 _aggId;     // an aggregate's layout number
    String* _sub;   // a vector's lane spelling, or a pointer's pointee
    static Map* _cache; // spelling -> its record
    static IRType* _last; // the record the last question was about

    static IRType* of(String* t)
        {
        if (t == (String*)0)
            return (IRType*)0;
        if (_last != (IRType*)0 && t.equals(_last._spell))
            return _last;
        if (_cache == (Map*)0)
            _cache = new Map();
        IRType* r = (IRType*)_cache.get((Hashable*)t);
        if (r == (IRType*)0)
            {
            r = IRType.parse(String.withString(t));
            _cache.set((Hashable*)r._spell, (Object*)r);
            }
        _last = r;
        return r;
        }

    static u8 scalarTag(String* t)
        {
        u32 n = t.byteLength();
        if (n < 2 || n > 4)
            return tyOther;
        u8* b = t.cString();
        if (n == 4 && b[0] == 'V' && b[1] == 'o' && b[2] == 'i' && b[3] == 'd')
            return tyVoid;
        if (n == 4 && b[0] == 'B' && b[1] == 'o' && b[2] == 'o' && b[3] == 'l')
            return tyBool;
        if (n == 3 && b[0] == 'M' && b[1] == 'e' && b[2] == 'm')
            return tyMem;
        if (n == 4)
            return tyOther;
        u8 k = b[0];
        u32 bits = 0;
        if (n == 2 && b[1] == '8')
            bits = 8;
        else if (n == 3 && b[1] == '1' && b[2] == '6')
            bits = 16;
        else if (n == 3 && b[1] == '3' && b[2] == '2')
            bits = 32;
        else if (n == 3 && b[1] == '6' && b[2] == '4')
            bits = 64;
        if (bits == 0)
            return tyOther;
        if (k == 'F' && bits == 32)
            return tyF32;
        if (k == 'F' && bits == 64)
            return tyF64;
        if (k == 'I' && bits == 8)
            return tyI8;
        if (k == 'U' && bits == 8)
            return tyU8;
        if (k == 'I' && bits == 16)
            return tyI16;
        if (k == 'U' && bits == 16)
            return tyU16;
        if (k == 'I' && bits == 32)
            return tyI32;
        if (k == 'U' && bits == 32)
            return tyU32;
        if (k == 'I' && bits == 64)
            return tyI64;
        if (k == 'U' && bits == 64)
            return tyU64;
        return tyOther;
        }

    static u32 tagBytes(u8 tag)
        {
        if (tag == tyBool || tag == tyI8 || tag == tyU8)
            return 1;
        if (tag == tyI16 || tag == tyU16)
            return 2;
        if (tag == tyI32 || tag == tyU32 || tag == tyF32)
            return 4;
        if (tag == tyI64 || tag == tyU64 || tag == tyF64)
            return 8;
        return 0;
        }

    static IRType* parse(String* t)
        {
        IRType* r = new IRType();
        r._spell = t;
        r._tag = IRType.scalarTag(t);
        r._bytes = IRType.tagBytes(r._tag);
        if (r._tag != tyOther)
            return r;
        u32 n = t.byteLength();
        if (n < 4 || t.byteAt(3) != '(')
            return r;
        u8 c0 = t.byteAt(0);
        u8 c1 = t.byteAt(1);
        u8 c2 = t.byteAt(2);
        if (c0 == 'P' && c1 == 't' && c2 == 'r')
            {
            // `Ptr(X, bank)` -> X, which may hold its own parentheses.
            r._tag = tyPtr;
            u32 depth = 0;
            for (u32 i = 4; i < n; i = i + 1)
                {
                u8 c = t.byteAt(i);
                if (c == '(')
                    depth = depth + 1;
                else if (c == ')' && depth > 0)
                    depth = depth - 1;
                else if ((c == ')' || c == ',') && depth == 0)
                    {
                    r._sub = t.substringBytes(4, i - 4);
                    break;
                    }
                }
            }
        else if (c0 == 'A' && c1 == 'g' && c2 == 'g')
            {
            r._tag = tyAgg;
            for (u32 i = 4; i < n; i = i + 1)
                {
                u8 c = t.byteAt(i);
                if (c < '0' || c > '9')
                    break;
                r._aggId = r._aggId * 10 + (c - '0');
                }
            }
        else if (c0 == 'V' && c1 == 'e' && c2 == 'c')
            {
            // `Vec(L)` is 16 bytes wide, `Vec(L, bytes)` as many as it says.
            r._tag = tyVec;
            r._vecBytes = 16;
            if (t.byteAt(n - 1) != ')')
                return r;
            u32 end = n - 1;
            for (u32 i = 4; i < end; i = i + 1)
                {
                u8 c = t.byteAt(i);
                if (c == '(')
                    return r;
                if (c == ',')
                    {
                    u32 w = 0;
                    for (u32 j = i + 1; j < end; j = j + 1)
                        {
                        u8 d = t.byteAt(j);
                        if (d >= '0' && d <= '9')
                            w = w * 10 + (d - '0');
                        }
                    r._vecBytes = w;
                    end = i;
                    break;
                    }
                }
            r._sub = t.substringBytes(4, end - 4);
            u32 lb = IRType.tagBytes(IRType.scalarTag(r._sub));
            if (lb != 0)
                r._lanes = r._vecBytes / lb;
            }
        return r;
        }

    // Questions about a spelling.
    static u8 tagOf(String* t)
        {
        IRType* r = IRType.of(t);
        return r == (IRType*)0 ? tyOther : r._tag;
        }
    static bool is(String* t, u8 tag)
        {
        return t != (String*)0 && IRType.of(t)._tag == tag;
        }
    static bool isInt(String* t)
        {
        u8 g = IRType.tagOf(t);
        return g >= tyI8 && g <= tyU64;
        }
    static bool isFloat(String* t)
        {
        u8 g = IRType.tagOf(t);
        return g == tyF32 || g == tyF64;
        }
    static bool isPtr(String* t)
        {
        return IRType.tagOf(t) == tyPtr;
        }
    static bool isAgg(String* t)
        {
        return IRType.tagOf(t) == tyAgg;
        }
    static bool isVec(String* t)
        {
        return IRType.tagOf(t) == tyVec;
        }
    // A scalar's byte width (Bool, the integers, the floats); 0 for a pointer,
    // an aggregate, a vector or anything else.
    // A scalar's size: an integer, float or bool; 0 for anything else (a
    // pointer, vector or aggregate). What a pass that narrows or folds asks.
    static u32 bytes(String* t)
        {
        IRType* r = IRType.of(t);
        return r == (IRType*)0 ? 0 : r._bytes;
        }

    // What a value of this type occupies in memory (#436): a scalar its size,
    // a pointer ptrBytes (the target's: 8 on arm64, x86-64 and the GPUs, 4 on
    // arm9, m68k and wasm32, 3 on the banked 6502), a vector its lanes. An
    // aggregate is its layout's size, which the caller's layout table holds:
    // 0 here, as for void or an unknown type.
    static u32 storageBytes(String* t, u32 ptrBytes)
        {
        IRType* r = IRType.of(t);
        if (r == (IRType*)0)
            return 0;
        if (r._tag == tyPtr)
            return ptrBytes;
        if (r._vecBytes != (u32)0)
            return r._vecBytes;
        return r._bytes;
        }

    // Questions about a record.
    u8 tag(void)          { return _tag; }
    String* spelling(void) { return _spell; }
    u32 scalarBytes(void) { return _bytes; }
    u32 vecBytes(void)    { return _vecBytes; }
    u32 lanes(void)       { return _lanes; }
    u32 aggId(void)       { return _aggId; }
    // A vector's lane spelling or a pointer's pointee (shared: copy before
    // changing it); null when the spelling has none.
    String* sub(void)     { return _sub; }
    }

    class IRInsn
    {
    String* _op; // the mnemonic, exactly as the printer spells it
    u16 _opc;    // its number (IROpcode), what the opcode tests compare
    IRValue* _res;
    IRValue* _memRes;
    Array* _ops;
    String* _pred; // ICmp / FCmp only
    String* _cc;   // call opcodes only
    // -g: the source location, printed ` !dbg <file>:<line>:<col>` after the
    // line. Taken from IRDbg's current one when the instruction is made.
    bool _dbg;
    u32 _dbgFile;
    u32 _dbgLine;
    u32 _dbgCol;
    // A Load the C/C++ reader knows reads a std::vector's begin pointer (its
    // object's field 0, by clang's struct-path TBAA), printed ` !vecbegin`:
    // the outliner's guard may then take the vector's end from field 1. A
    // pass that copies the load without it only loses the fact.
    bool _vecBegin;

    void init(void)
        {
        _ops = new Array();
        _op = String.withCString("?");
        _opc = opUnknown;
        _dbg = false;
        _vecBegin = false;
        }

    static IRInsn* with(String* mnemonic)
        {
        IRInsn* i = new IRInsn();
        i._op = mnemonic;
        i._opc = IROp.of(mnemonic);
        if (IRDbg.hasCurrent())
            i.setDbg(IRDbg.currentFile(), IRDbg.currentLine(), IRDbg.currentCol());
        return i;
        }

    // A new instruction with from's opcode, which needs no lookup: what a pass
    // that clones an instruction starts from.
    static IRInsn* withOpOf(IRInsn* from)
        {
        IRInsn* i = new IRInsn();
        i._op = from._op;
        i._opc = from._opc;
        if (IRDbg.hasCurrent())
            i.setDbg(IRDbg.currentFile(), IRDbg.currentLine(), IRDbg.currentCol());
        return i;
        }

    bool hasDbg(void)    { return _dbg; }
    u32 dbgFile(void)    { return _dbgFile; }
    u32 dbgLine(void)    { return _dbgLine; }
    u32 dbgCol(void)     { return _dbgCol; }
    void setDbg(u32 file, u32 line, u32 col)
        {
        _dbg = true;
        _dbgFile = file;
        _dbgLine = line;
        _dbgCol = col;
        }
    void clearDbg(void)
        {
        _dbg = false;
        }
    // The location `from` has (or none), which is what an optimiser pass that
    // rebuilds an instruction keeps.
    void copyDbg(IRInsn* from)
        {
        _dbg = from != (IRInsn*)0 && from.hasDbg();
        if (_dbg)
            {
            _dbgFile = from.dbgFile();
            _dbgLine = from.dbgLine();
            _dbgCol = from.dbgCol();
            }
        }
    bool vecBegin(void)
        {
        return _vecBegin;
        }
    void setVecBegin(bool b)
        {
        _vecBegin = b;
        }
    // ` !dbg f:l:c`, or nothing at all without a location; then ` !vecbegin`
    // where it is one.
    String* dbgSuffix(void)
        {
        String* s = String.withCString("");
        if (_dbg)
            s.appendFormat(" !dbg %ld:%ld:%ld", (i32)_dbgFile, (i32)_dbgLine, (i32)_dbgCol);
        if (_vecBegin)
            s.appendCString(" !vecbegin");
        return s;
        }

    String* op(void)
        {
        return _op;
        }
    u16 opc(void)
        {
        return _opc;
        }
    bool isOp(u16 oc)
        {
        return _opc == oc;
        }
    // Has this opcode any of these OPF_* properties?
    bool opHas(u32 bits)
        {
        return IROp.has(_opc, bits);
        }
    IRValue* res(void)
        {
        return _res;
        }
    void setRes(IRValue* v)
        {
        _res = v;
        }
    IRValue* memRes(void)
        {
        return _memRes;
        }
    void setMemRes(IRValue* v)
        {
        _memRes = v;
        }
    Array* ops(void)
        {
        return _ops;
        }
    void add(IROperand* o)
        {
        _ops.add((Object*)o);
        }
    String* pred(void)
        {
        return _pred;
        }
    void setPred(String* p)
        {
        _pred = p;
        }
    String* cc(void)
        {
        return _cc;
        }
    void setCc(String* c)
        {
        _cc = c;
        }

    // A call that ends its block (C++: a call an exception may leave by its
    // landing pad): [callee, args..., mem, normal block, unwind block].
    bool isInvoke(void)
        {
        return _opc == opInvoke;
        }

    bool isCall(void)
        {
        return IROp.has(_opc, OPF_CALL);
        }

    String* text(void)
        {
        String* line = String.withCString("");
        // LHS: the result, the memory result, or both.
        if (_res != 0)
            {
            line.appendFormat("%%%ld:%s", (i32)_res.pid(), _res.ty().cString());
            if (_memRes != 0)
                line.appendFormat(", %%%ld", (i32)_memRes.pid());
            line.appendCString(" = ");
            }
        else if (_memRes != 0)
            {
            line.appendFormat("%%%ld = ", (i32)_memRes.pid());
            }
        line.append(_op);

        if (_opc == opPhi)
            {
            line.appendCString(" [");
            u32 pairs = (u32)0;
            for (u32 i = (u32)0; i + (u32)1 < _ops.count(); i = i + (u32)2)
                {
                if (pairs > (u32)0)
                    line.appendCString(", ");
                line.appendCString("(");
                line.append(((IROperand*)_ops.get(i)).text());
                line.appendCString(", ");
                line.append(((IROperand*)_ops.get(i + (u32)1)).text());
                line.appendCString(")");
                pairs = pairs + (u32)1;
                }
            line.appendCString("]");
            return line;
            }
        if (isCall() || isInvoke())
            {
            // <callee>, [args], CallConv::Kind, %mem (and an Invoke's
            // normal and unwind blocks after it)
            u32 n = _ops.count();
            u32 tail = isInvoke() ? (u32)2 : (u32)0;
            if (n < (u32)2 + tail)
                return line;
            n = n - tail;
            line.appendCString(" ");
            line.append(((IROperand*)_ops.get((u32)0)).text());
            line.appendCString(", [");
            for (u32 i = (u32)1; i + (u32)1 < n; i = i + (u32)1)
                {
                if (i > (u32)1)
                    line.appendCString(", ");
                line.append(((IROperand*)_ops.get(i)).text());
                }
            line.appendCString("], ");
            line.append(_cc == 0 ? String.withCString("CallConv::Standard") : _cc);
            line.appendCString(", ");
            line.append(((IROperand*)_ops.get(n - (u32)1)).text());
            for (u32 i = n; i < n + tail; i = i + (u32)1)
                {
                line.appendCString(", ");
                line.append(((IROperand*)_ops.get(i)).text());
                }
            return line;
            }
        if (_pred != 0)
            {
            line.appendCString(" ");
            line.append(_pred);
            for (u32 i = (u32)0; i < _ops.count(); i = i + (u32)1)
                {
                line.appendCString(", ");
                line.append(((IROperand*)_ops.get(i)).text());
                }
            return line;
            }
        for (u32 i = (u32)0; i < _ops.count(); i = i + (u32)1)
            {
            line.appendCString(i == (u32)0 ? " " : ", ");
            line.append(((IROperand*)_ops.get(i)).text());
            }
        // A dispatch to a variadic method: ` !va <N>`, where its tail starts
        // (#664). A call says it in its CallConv; a dispatch prints none.
        if (IROp.has(_opc, OPF_DISPATCH) && _cc != (String*)0 && _cc.hasPrefix(String.withCString("CallConv::Va")))
            {
            line.appendCString(" !va ");
            line.append(_cc.substringFromByte((u32)12));
            }
        return line;
        }
    }

    class IRBlock
    {
    String* _name;
    Array* _phis;
    Array* _insns;
    IRInsn* _term;
    // Its place in its function's block list when a back end last numbered
    // the blocks (Arm64.blockIndexOf, which checks it before trusting it).
    u32 _bix;

    void init(void)
        {
        _phis = new Array();
        _insns = new Array();
        }
    void init(String* n)
        {
        _phis = new Array();
        _insns = new Array();
        _name = n;
        }

    String* name(void)
        {
        return _name;
        }
    Array* phis(void)
        {
        return _phis;
        }
    Array* insns(void)
        {
        return _insns;
        }
    u32 bix(void)
        {
        return _bix;
        }
    void setBix(u32 i)
        {
        _bix = i;
        }
    // Empties the block (#1989): a branch's operand holds the block it goes
    // to, so a loop's blocks hold one another and are never freed while they
    // keep their instructions. Only once nothing reads the block again.
    void releaseContents(void)
        {
        _insns = new Array();
        _phis = new Array();
        _term = (IRInsn*)0;
        }
    IRInsn* term(void)
        {
        return _term;
        }
    void setTerm(IRInsn* t)
        {
        _term = t;
        }
    void addPhi(IRInsn* p)
        {
        _phis.add((Object*)p);
        }
    void add(IRInsn* i)
        {
        _insns.add((Object*)i);
        }
    // An OPT pass rebuilds a block's instruction list — vaarg-expand replaces
    // one abstract op with the seven it lowers to.
    void setInsns(Array* a)
        {
        _insns = a;
        }
    // …and a pass that SPLITS a block hands the tail its phi list too.
    void setPhis(Array* a)
        {
        _phis = a;
        }
    }

    // A local pinned to a frame slot — the ones whose address escapes, and the
    // ones a backend cannot keep in SSA.
    class IRPinned
    {
    IRValue* _val;
    String* _ty;
    u32 _off;
    bool _esc;
    // -g: the source variable this slot holds (the IR text names the slot by
    // value; this is the program's name for it), and whether it is a
    // parameter copied in at entry rather than a local.
    String* _srcName;
    bool _isParam;

    void init(void)
        {
        _off = (u32)0;
        _esc = false;
        _srcName = (String*)0;
        _isParam = false;
        }
    static IRPinned* with(IRValue* v, String* t, u32 off, bool esc)
        {
        IRPinned* p = new IRPinned();
        p._val = v;
        p._ty = t;
        p._off = off;
        p._esc = esc;
        return p;
        }
    IRValue* val(void)
        {
        return _val;
        }
    String* ty(void)
        {
        return _ty;
        }
    u32 off(void)
        {
        return _off;
        }
    bool esc(void)
        {
        return _esc;
        }
    String* srcName(void)
        {
        return _srcName;
        }
    void setSrcName(String* n)
        {
        _srcName = n;
        }
    bool isParam(void)
        {
        return _isParam;
        }
    void setIsParam(bool b)
        {
        _isParam = b;
        }
    }

    class IRFunc
    {
    String* _name;
    Array* _params; // IRValue@, the trailing Mem included
    Array* _blocks;
    String* _ret; // the RETURN type spelling, `Void` for none
    Array* _pinned;
    u32 _pinnedSize;
    // Loop-header block NAMES that `for (...) : unroll` asked to unroll. The IR
    // carries no per-loop metadata otherwise, and this is deliberately the
    // smallest thing that changes that: names, printed as one conditional
    // `unroll: [...]` line beside `frame:`. A marker opcode would have touched
    // the opcode table, printer, parser, verifier and every back end, to carry
    // one bit.
    Array* _unrollHeaders; // of String@
    Array* _speedHeaders;  // of String@: loops lowered under `:goal(speed)`
    Array* _accuracyHeaders; // of String@: loops under an explicit `:goal(accuracy)` (#569)
    Array* _serialHeaders; // of String@: loops marked `: serial`, never run in parallel (#727)
    // Value id -> IRValue@, sparse, indexed by the id itself. The PRINTER never
    // needs this (an operand holds its value), but a BACK END does: a frame slot
    // is assigned to every value in id order, pinned locals included, and those
    // are never an instruction result.
    Array* _byId;
    // Runtime SIMD dispatch (-msimd=auto), as the reference's XTIRFunction: a
    // clone's own vector width (0 = the profile's), level and base function,
    // and on the base, that it is reached through a dispatch slot.
    u32 _simdLaneBytes;
    String* _simdLevel;
    String* _simdBaseName;
    bool _simdDispatch;
    bool _noInline;    // never inlined (C's noinline), printed `inline: never`
    bool _inlineOnly;  // a body for inlining only, never emitted (libRuntimeSupport's accessors, #566), printed `inline: only`
    bool _sretParam;   // the first parameter is the hidden result pointer (C's sret), printed `abi: sret`
    bool _constantTime; // `:constantTime` (#1040): the passes keep its timing, printed `timing: constant`
    bool _scrubFrame;   // holds a `secret:` (#1605): the back end zeroes the frame before each return, printed `scrub: frame`
    // A par block's kernel (PARK_BLOCK: the run of the class the parser made
    // of a block; PARK_OUTLINED: the run the IR outliner made of a loop), set
    // where it is made and printed as `par: kernel` / `par: outlined`. The
    // passes that treat a kernel apart read this, not the function's name.
    u8 _parKernel;
    // -g: where the function begins (its body's opening brace), the line its
    // prologue is attributed to.
    bool _dbg;
    u32 _dbgFile;
    u32 _dbgLine;
    u32 _dbgCol;

    void init(void)
        {
        _dbg = false;
        _params = new Array();
        _blocks = new Array();
        _pinned = new Array();
        _unrollHeaders = new Array();
        _speedHeaders = new Array();
        _accuracyHeaders = new Array();
        _serialHeaders = new Array();
        _byId = new Array();
        _simdLaneBytes = (u32)0;
        _simdLevel = (String*)0;
        _simdBaseName = (String*)0;
        _simdDispatch = false;
        _noInline = false;
        _inlineOnly = false;
        _sretParam = false;
        _constantTime = false;
        _scrubFrame = false;
        _parKernel = (u8)PARK_NONE;
        _ret = String.withCString("Void");
        _pinnedSize = (u32)0;
        }

    u32 simdLaneBytes(void)            { return _simdLaneBytes; }
    void setSimdLaneBytes(u32 b)       { _simdLaneBytes = b; }
    String* simdLevel(void)            { return _simdLevel; }
    void setSimdLevel(String* l)       { _simdLevel = l; }
    String* simdBaseName(void)         { return _simdBaseName; }
    void setSimdBaseName(String* n)    { _simdBaseName = n; }
    bool simdDispatch(void)            { return _simdDispatch; }
    void setSimdDispatch(bool d)       { _simdDispatch = d; }
    u8 parKernel(void)                 { return _parKernel; }
    void setParKernel(u8 k)            { _parKernel = k; }
    bool noInline(void)                { return _noInline; }
    void setNoInline(bool b)           { _noInline = b; }
    bool inlineOnly(void)              { return _inlineOnly; }
    void setInlineOnly(bool b)         { _inlineOnly = b; }
    bool sretParam(void)               { return _sretParam; }
    void setSretParam(bool b)          { _sretParam = b; }
    bool constantTime(void)            { return _constantTime; }
    void setConstantTime(bool b)       { _constantTime = b; }
    bool scrubFrame(void)              { return _scrubFrame; }
    void setScrubFrame(bool b)         { _scrubFrame = b; }
    bool hasDbg(void)                  { return _dbg; }
    u32 dbgFile(void)                  { return _dbgFile; }
    u32 dbgLine(void)                  { return _dbgLine; }
    u32 dbgCol(void)                   { return _dbgCol; }
    void setDbg(u32 file, u32 line, u32 col)
        {
        _dbg = true;
        _dbgFile = file;
        _dbgLine = line;
        _dbgCol = col;
        }
    // The location lowering is at, or none.
    void setDbgFromCurrent(void)
        {
        _dbg = IRDbg.hasCurrent();
        _dbgFile = IRDbg.currentFile();
        _dbgLine = IRDbg.currentLine();
        _dbgCol = IRDbg.currentCol();
        }

    String* name(void)
        {
        return _name;
        }
    void setName(String* n)
        {
        _name = n;
        }
    Array* params(void)
        {
        return _params;
        }
    void addParam(IRValue* v)
        {
        _params.add((Object*)v);
        }
    Array* blocks(void)
        {
        return _blocks;
        }
    void addBlock(IRBlock* b)
        {
        _blocks.add((Object*)b);
        }
    // Frees the body (#1989): every block emptied, so their references to one
    // another go, then the blocks and the values by id. The name, parameters
    // and flags stay. Only once the back end has emitted the function and
    // nothing reads its IR again.
    void releaseBody(void)
        {
        for (u32 b = (u32)0; b < _blocks.count(); b = b + (u32)1)
            ((IRBlock*)_blocks.get(b)).releaseContents();
        _blocks = new Array();
        _byId = new Array();
        }
    // if-conversion REMOVES a block, so the list is rewritten wholesale.
    void setBlocks(Array* bs)
        {
        _blocks = bs;
        }
    String* ret(void)
        {
        return _ret;
        }
    void setRet(String* t)
        {
        _ret = t;
        }
    Array* pinned(void)
        {
        return _pinned;
        }
    // Lexicographic, by String.compare — the same shape as Lower.xc's
    // sortedNames, because the reference sorts its header set with `compare:`
    // and the IR text has to match byte for byte.
    Array* sortedNames(Array* names)
        {
        Array* out = new Array();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* n = (String*)names.get(i);
            u32 at = out.count();
            for (u32 j = (u32)0; j < out.count(); j = j + (u32)1)
                {
                if (n.compare((String*)out.get(j)) < (i8)0)
                    {
                    at = j;
                    break;
                    }
                }
            out.insert(at, (Object*)n);
            }
        return out;
        }

    Array* unrollHeaders(void)
        {
        return _unrollHeaders;
        }
    void addUnrollHeader(String* n)
        {
        _unrollHeaders.add((Object*)String.withString(n));
        }
    Array* speedHeaders(void)
        {
        return _speedHeaders;
        }
    void addSpeedHeader(String* n)
        {
        _speedHeaders.add((Object*)String.withString(n));
        }
    bool isSpeedHeader(String* n)
        {
        for (u32 i = (u32)0; i < _speedHeaders.count(); i = i + (u32)1)
            if (((String*)_speedHeaders.get(i)).equals(n))
                return true;
        return false;
        }
    // Loops whose goal is accuracy because the program said so (the loop's
    // `:goal(accuracy)`, one around it, `#goal accuracy` or -fgoal=accuracy),
    // not by default: strict ISO results (#569).
    Array* accuracyHeaders(void)
        {
        return _accuracyHeaders;
        }
    void addAccuracyHeader(String* n)
        {
        _accuracyHeaders.add((Object*)String.withString(n));
        }
    // Loops the program marked `: serial`: no pass makes them parallel (#727).
    Array* serialHeaders(void)
        {
        return _serialHeaders;
        }
    void addSerialHeader(String* n)
        {
        _serialHeaders.add((Object*)String.withString(n));
        }
    bool isAccuracyHeader(String* n)
        {
        for (u32 i = (u32)0; i < _accuracyHeaders.count(); i = i + (u32)1)
            if (((String*)_accuracyHeaders.get(i)).equals(n))
                return true;
        return false;
        }
    void addPinned(IRPinned* p)
        {
        _pinned.add((Object*)p);
        }
    u32 pinnedSize(void)
        {
        return _pinnedSize;
        }
    void setPinnedSize(u32 s)
        {
        _pinnedSize = s;
        }
    Array* byId(void)
        {
        return _byId;
        }
    void noteValue(u32 id, IRValue* v)
        {
        while (_byId.count() <= id)
            _byId.add((Object*)0);
        _byId.set(id, (Object*)v);
        }
    IRValue* valueWithId(u32 id)
        {
        if (id >= _byId.count())
            return (IRValue*)0;
        return (IRValue*)_byId.get(id);
        }

    // Give every value a LOWERING PASS created an id, continuing after the
    // parsed ones, in creation order.
    //
    // The original allocates a value id at construction, so a pass's new values
    // get ids after every parsed one; a back end then keys frame slots AND
    // register homing off those ids. The port stamps print-ids only at print
    // time, which is dense and renumbered — so without this a pass-created
    // value carries id 0, they all collide there, and anything keyed by id
    // silently treats them as one value. (VaArgExpand alone makes over a
    // hundred of them in Stdio.printf.)
    void numberFreshValues(void)
        {
        Array* fresh = new Array();
        _freshSet = new Map();
        for (u32 i = (u32)0; i < _params.count(); i = i + (u32)1)
            noteFresh(fresh, (IRValue*)_params.get(i));
        for (u32 b = (u32)0; b < _blocks.count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)_blocks.get(b);
            freshIn(fresh, bb.phis());
            freshIn(fresh, bb.insns());
            if (bb.term() != 0)
                freshOne(fresh, bb.term());
            }
        sortBySeq(fresh);
        for (u32 i = (u32)0; i < fresh.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)fresh.get(i);
            u32 id = _byId.count();
            v.setPid(id);
            noteValue(id, v);
            }
        }

    void freshIn(Array* fresh, Array* list)
        {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            freshOne(fresh, (IRInsn*)list.get(i));
        }

    void freshOne(Array* fresh, IRInsn* n)
        {
        noteFresh(fresh, n.res());
        noteFresh(fresh, n.memRes());
        for (u32 i = (u32)0; i < n.ops().count(); i = i + (u32)1)
            {
            IROperand* o = (IROperand*)n.ops().get(i);
            if (o.kind() == (u8)OPK_USE)
                noteFresh(fresh, o.val());
            }
        }

    void noteFresh(Array* fresh, IRValue* v)
        {
        if (v == 0)
            return;
        // A value the parser registered already owns its id.
        if (v.pid() < _byId.count() && (IRValue*)_byId.get(v.pid()) == v)
            return;
        // A set beside the list (#335): scanning the list per operand made
        // this quadratic in the function's pass-made values.
        if (_freshSet.get((Hashable*)v) != (Object*)0)
            return;
        _freshSet.set((Hashable*)v, (Object*)v);
        fresh.add((Object*)v);
        }

    Map* _freshSet;

    // By sequence number, ascending and stable: a bottom-up merge sort, n log n
    // where the insertion sort it replaces was quadratic in the function's
    // fresh values (#335). Ties keep their order, as the insertion sort left
    // them.
    static void sortBySeq(Array* a)
        {
        u32 n = a.count();
        if (n < (u32)2)
            return;
        Array* src = new Array();
        Array* dst = new Array();
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            {
            src.add(a.get(i));
            dst.add(a.get(i));
            }
        u32 width = (u32)1;
        while (width < n)
            {
            u32 lo = (u32)0;
            while (lo < n)
                {
                u32 mid = lo + width < n ? lo + width : n;
                u32 hi = lo + width + width < n ? lo + width + width : n;
                u32 x = lo;
                u32 y = mid;
                u32 k = lo;
                while (k < hi)
                    {
                    bool takeX = x < mid
                        && (y >= hi || ((IRValue*)src.get(x)).seq() <= ((IRValue*)src.get(y)).seq());
                    if (takeX)
                        {
                        dst.set(k, src.get(x));
                        x = x + (u32)1;
                        }
                    else
                        {
                        dst.set(k, src.get(y));
                        y = y + (u32)1;
                        }
                    k = k + (u32)1;
                    }
                lo = hi;
                }
            Array* t = src; src = dst; dst = t;
            width = width + width;
            }
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            a.set(i, src.get(i));
        }

    // The print-ids, in the original's canonical order. Everything the
    // printer emits reads them back off the values themselves.
    void number(void)
        {
        u32 next = (u32)0;
        for (u32 i = (u32)0; i < _params.count(); i = i + (u32)1)
            {
            ((IRValue*)_params.get(i)).setPid(next);
            next = next + (u32)1;
            }
        for (u32 i = (u32)0; i < _pinned.count(); i = i + (u32)1)
            {
            ((IRPinned*)_pinned.get(i)).val().setPid(next);
            next = next + (u32)1;
            }
        for (u32 b = (u32)0; b < _blocks.count(); b = b + (u32)1)
            {
            IRBlock* blk = (IRBlock*)_blocks.get(b);
            for (u32 i = (u32)0; i < blk.phis().count(); i = i + (u32)1)
                next = numberInsn((IRInsn*)blk.phis().get(i), next);
            for (u32 i = (u32)0; i < blk.insns().count(); i = i + (u32)1)
                next = numberInsn((IRInsn*)blk.insns().get(i), next);
            if (blk.term() != 0)
                next = numberInsn(blk.term(), next);
            }
        }

    u32 numberInsn(IRInsn* i, u32 next)
        {
        if (i.res() != 0)
            {
            i.res().setPid(next);
            next = next + (u32)1;
            }
        if (i.memRes() != 0)
            {
            i.memRes().setPid(next);
            next = next + (u32)1;
            }
        return next;
        }

    // Every value this function defines, in the order `number` walks — the
    // print order. A back end lays out frame slots in THIS order, not by id:
    // an id is creation order (a parsed value's print-id, then whatever
    // `numberFreshValues` appended), and a pass that moves an instruction
    // leaves its value's id where it was. The reference lays out the same
    // way (XTIRFunction.valuesInPrintOrder), which is what makes the two
    // frames identical after -O3 (bug 090).
    Array* valuesInPrintOrder(void)
        {
        Array* out = new Array();
        for (u32 i = (u32)0; i < _params.count(); i = i + (u32)1)
            out.add(_params.get(i));
        for (u32 i = (u32)0; i < _pinned.count(); i = i + (u32)1)
            out.add((Object*)((IRPinned*)_pinned.get(i)).val());
        for (u32 b = (u32)0; b < _blocks.count(); b = b + (u32)1)
            {
            IRBlock* blk = (IRBlock*)_blocks.get(b);
            for (u32 i = (u32)0; i < blk.phis().count(); i = i + (u32)1)
                addResults((IRInsn*)blk.phis().get(i), out);
            for (u32 i = (u32)0; i < blk.insns().count(); i = i + (u32)1)
                addResults((IRInsn*)blk.insns().get(i), out);
            if (blk.term() != 0)
                addResults(blk.term(), out);
            }
        return out;
        }

    void addResults(IRInsn* i, Array* out)
        {
        if (i.res() != 0)
            out.add((Object*)i.res());
        if (i.memRes() != 0)
            out.add((Object*)i.memRes());
        return;
        }

    // Which blocks branch here. Read off the terminators, exactly as the
    // original does — a block is its own predecessor's business, not a
    // fact the block stores.
    // Every block's predecessor list at once, for text() (#335): asking per
    // block scanned every terminator per block. Same rules as that walk:
    // in block order, each predecessor once, a self-loop left out.
    Map* predsAll(void)
        {
        Map* lists = new Map();
        for (u32 b = (u32)0; b < _blocks.count(); b = b + (u32)1)
            {
            IRBlock* src = (IRBlock*)_blocks.get(b);
            IRInsn* t = src.term();
            if (t == 0)
                continue;
            Map* once = new Map();
            for (u32 i = (u32)0; i < t.ops().count(); i = i + (u32)1)
                {
                IROperand* o = (IROperand*)t.ops().get(i);
                if (o.kind() != (u8)OPK_BLOCK || o.blk() == src || o.blk() == 0)
                    continue;
                if (once.get((Hashable*)o.blk()) != (Object*)0)
                    continue;
                once.set((Hashable*)o.blk(), (Object*)src);
                String* l = (String*)lists.get((Hashable*)o.blk());
                if (l == (String*)0)
                    {
                    l = String.withCString("");
                    lists.set((Hashable*)o.blk(), (Object*)l);
                    }
                else
                    l.appendCString(", ");
                l.append(src.name());
                }
            }
        return lists;
        }

    String* text(void)
        {
        number();
        String* out = String.withCString("  function ");
        out.append(_name);
        out.appendCString("(");
        for (u32 i = (u32)0; i < _params.count(); i = i + (u32)1)
            {
            if (i > (u32)0)
                out.appendCString(", ");
            IRValue* v = (IRValue*)_params.get(i);
            out.appendFormat("%%%ld: %s", (i32)v.pid(), v.ty().cString());
            }
        out.appendCString(") -> ");
        if (IRType.is(_ret, tyVoid))
            out.appendCString("Mem");
        else
            out.appendFormat("(%s, Mem)", _ret.cString());
        out.appendCString(" {");
        // -g: where the function begins, on its header line.
        if (_dbg)
            out.appendFormat(" !dbg %ld:%ld:%ld", (i32)_dbgFile, (i32)_dbgLine, (i32)_dbgCol);
        out.appendCString("\n");
        if (_simdLevel != (String*)0)
            out.appendFormat("    simd: %s of %s\n", _simdLevel.cString(), _simdBaseName.cString());
        if (_simdDispatch)
            out.appendCString("    simd: dispatch\n");

        if (_pinned.count() > (u32)0 || _pinnedSize > (u32)0)
            {
            out.appendCString("    frame: { pinned: [");
            for (u32 i = (u32)0; i < _pinned.count(); i = i + (u32)1)
                {
                if (i > (u32)0)
                    out.appendCString(", ");
                IRPinned* p = (IRPinned*)_pinned.get(i);
                out.appendFormat("(%%%ld:%s @%ld%s", (i32)p.val().pid(),
                                 p.ty().cString(), (i32)p.off(),
                                 p.esc() ? " esc" : "");
                // -g: the source variable's name, then ` param` for a parameter.
                if (p.srcName() != (String*)0)
                    out.appendFormat(" \"%s\"%s", p.srcName().cString(),
                                     p.isParam() ? " param" : "");
                out.appendCString(")");
                }
            out.appendFormat("], size: %ld }\n", (i32)_pinnedSize);
            }

        // `unroll: [bb_x, ...]` — the loop headers `: unroll` asked for, AFTER
        // the frame line, which is where the reference prints it. ONLY when
        // non-empty, exactly as `frame:` above is emitted only when there are
        // pinned locals: a line on every function would move the expected IR
        // text of every fixture in the tree, and ir-diff / irwide-diff /
        // opt-diff all compare that text. Sorted, because an array has
        // insertion order and the IR text is a byte-for-byte contract.
        if (_unrollHeaders.count() > (u32)0)
            {
            Array* sorted = sortedNames(_unrollHeaders);
            out.appendCString("    unroll: [");
            for (u32 i = (u32)0; i < sorted.count(); i = i + (u32)1)
                {
                if (i > (u32)0)
                    out.appendCString(", ");
                out.append((String*)sorted.get(i));
                }
            out.appendCString("]\n");
            }
        // `speed: [...]`, the loops under `:goal(speed)`: as the reference,
        // after `unroll:`, only when non-empty, sorted.
        if (_speedHeaders.count() > (u32)0)
            {
            Array* sorted = sortedNames(_speedHeaders);
            out.appendCString("    speed: [");
            for (u32 i = (u32)0; i < sorted.count(); i = i + (u32)1)
                {
                if (i > (u32)0)
                    out.appendCString(", ");
                out.append((String*)sorted.get(i));
                }
            out.appendCString("]\n");
            }
        // `accuracy: [...]`, the loops under an explicit `:goal(accuracy)`:
        // after `speed:`, only when non-empty, sorted. As the reference.
        if (_accuracyHeaders.count() > (u32)0)
            {
            Array* sorted = sortedNames(_accuracyHeaders);
            out.appendCString("    accuracy: [");
            for (u32 i = (u32)0; i < sorted.count(); i = i + (u32)1)
                {
                if (i > (u32)0)
                    out.appendCString(", ");
                out.append((String*)sorted.get(i));
                }
            out.appendCString("]\n");
            }
        // `serial: [...]`, the loops marked `: serial`: after `accuracy:`, only
        // when non-empty, sorted. As the reference (#727).
        if (_serialHeaders.count() > (u32)0)
            {
            Array* sorted = sortedNames(_serialHeaders);
            out.appendCString("    serial: [");
            for (u32 i = (u32)0; i < sorted.count(); i = i + (u32)1)
                {
                if (i > (u32)0)
                    out.appendCString(", ");
                out.append((String*)sorted.get(i));
                }
            out.appendCString("]\n");
            }
        // `par: kernel` / `par: outlined`, after `speed:`, only on a kernel. As
        // the reference.
        if (_parKernel == (u8)PARK_BLOCK)
            out.appendCString("    par: kernel\n");
        else if (_parKernel == (u8)PARK_OUTLINED)
            out.appendCString("    par: outlined\n");
        // `inline: never`, after `par:`, only on a function never inlined
        // (C's noinline, from the C/C++ reader).
        if (_noInline)
            out.appendCString("    inline: never\n");
        // `inline: only`, after `inline: never`: a body the inliner takes and
        // that is never emitted; a call left over goes to the external symbol
        // (#566).
        if (_inlineOnly)
            out.appendCString("    inline: only\n");
        // `abi: sret`, after `inline:`: the first parameter arrives where the
        // target's C ABI puts a hidden result pointer (x8 on arm64).
        if (_sretParam)
            out.appendCString("    abi: sret\n");
        // `timing: constant`, after `abi:`: a `:constantTime` function (#1040).
        if (_constantTime)
            out.appendCString("    timing: constant\n");
        // `scrub: frame`, after `timing:`: a function holding a secret (#1605).
        if (_scrubFrame)
            out.appendCString("    scrub: frame\n");

        Map* preds = predsAll();
        for (u32 b = (u32)0; b < _blocks.count(); b = b + (u32)1)
            {
            IRBlock* blk = (IRBlock*)_blocks.get(b);
            out.appendFormat("    %s:\n", blk.name().cString());
            String* pl = (String*)preds.get((Hashable*)blk);
            out.appendFormat("      preds: %s\n", pl == (String*)0 ? "-" : pl.cString());
            for (u32 i = (u32)0; i < blk.phis().count(); i = i + (u32)1)
                out.appendFormat("      %s\n", ((IRInsn*)blk.phis().get(i)).text().cString());
            // -g: ` !dbg` on instructions and terminators, never on a phi —
            // which is where the reference prints it.
            for (u32 i = (u32)0; i < blk.insns().count(); i = i + (u32)1)
                {
                IRInsn* ii = (IRInsn*)blk.insns().get(i);
                out.appendFormat("      %s%s\n", ii.text().cString(), ii.dbgSuffix().cString());
                }
            if (blk.term() != 0)
                out.appendFormat("      %s%s\n", blk.term().text().cString(),
                                 blk.term().dbgSuffix().cString());
            }
        out.appendCString("  }\n");
        return out;
        }
    }


    // The runtime's check symbols (Checked.xc, CheckedVtbl.xc) and the role of
    // each: one table, which every pass that treats them apart reads, so a new
    // one is classified the same everywhere. As the reference
    // (XTIRRuntimeRoles.h).
    //
    //   RT_CHECK         a check: compares, and calls a trap when it fails
    //   RT_LIMIT         the bound a hoisted check compares against
    //   RT_TRAP          reports a failed check and stops the program
    //   RT_TRAP_RETURNS  a check's slow path: stops the program, or returns
    //                    when a closer look finds the value good
    //   RT_HELPER        the runtime's own output and lookup helpers
    //   RT_DATA          the runtime's own data
    //
    // A name with the runtime's prefix that is not listed is a
    // RT_TRAP_RETURNS when it ends `_trap`, else a RT_HELPER: never taken to
    // stop the program, nor inlined with the checks.
    class IRRuntime
    {
    u8 _unused;

    static bool listed(String* n, string list)
        {
        String* key = String.withCString(" ");
        key.append(n);
        key.appendCString(" ");
        return String.withCString(list).byteIndexOf(key) != String.notFound();
        }

    static u8 role(String* n)
        {
        if (n == (String*)0 || !n.hasPrefix(String.withCString("_xt_check_")))
            return (u8)RT_NONE;
        if (IRRuntime.listed(n, " _xt_check_bounds _xt_check_bounds_end _xt_check_bounds_n _xt_check_interior _xt_check_interior_end _xt_check_object _xt_check_vtbl "))
            return (u8)RT_CHECK;
        if (IRRuntime.listed(n, " _xt_check_limit "))
            return (u8)RT_LIMIT;
        if (IRRuntime.listed(n, " _xt_check_trap _xt_check_cast_trap "))
            return (u8)RT_TRAP;
        if (IRRuntime.listed(n, " _xt_check_vtbl_trap "))
            return (u8)RT_TRAP_RETURNS;
        if (IRRuntime.listed(n, " _xt_check_put _xt_check_putNum _xt_check_vtbl_put _xt_check_vtbl_putHex _xt_check_vtbl_phdrs _xt_check_vtbl_image "))
            return (u8)RT_HELPER;
        if (IRRuntime.listed(n, " _xt_check_vtbl_lo _xt_check_vtbl_len _xt_check_vtbl_seen "))
            return (u8)RT_DATA;
        if (n.hasSuffix(String.withCString("_trap")))
            return (u8)RT_TRAP_RETURNS;
        return (u8)RT_HELPER;
        }

    // Part of the check runtime: not itself checked, and a call to it frees
    // and writes nothing the program reads.
    static bool isRuntime(String* n)        { return IRRuntime.role(n) != (u8)RT_NONE; }
    // A failed check's report: the cold path of an inlined check.
    static bool isTrap(String* n)
        {
        u8 r = IRRuntime.role(n);
        return r == (u8)RT_TRAP || r == (u8)RT_TRAP_RETURNS;
        }
    // Never returns: the block can end at the call.
    static bool stops(String* n)            { return IRRuntime.role(n) == (u8)RT_TRAP; }
    // Inlined with the checks, after bounds-elide, and not before.
    static bool inlinesWithChecks(String* n) { return IRRuntime.isRuntime(n) && !IRRuntime.isTrap(n); }
    }

    class IRSymbol
    {
    String* _name;
    u8 _kind;
    String* _sig;  // functions: `(U16) -> U16`
    String* _ty;   // dataglobals: the type spelling
    Array* _bytes; // stringlits / initialised dataglobals: Number@ per byte
    Array* _slots; // vtables: String@ per slot
    bool _banked;
    bool _cabi;
    bool _cloaked;
    bool _variadic;
    bool _throws;
    bool _irq;
    bool _vbi;
    bool _vaforward; // contains `f(a, ...)` — see setAttr/vaforward
    bool _extern;    // defined in ANOTHER module — reached via the GOT
    bool _escapes;
    bool _volatile;
    bool _taskLocal;

    void init(void)
        {
        _kind = (u8)SYM_FUNCTION;
        _banked = false;
        _cabi = false;
        _cloaked = false;
        _variadic = false;
        _vaforward = false;
        _throws = false;
        _irq = false;
        _vbi = false;
        _extern = false;
        _escapes = false;
        _volatile = false;
        _taskLocal = false;
        }

    static IRSymbol* func(String* n, String* sig, bool variadic, bool cabi)
        {
        IRSymbol* s = new IRSymbol();
        s._kind = (u8)SYM_FUNCTION;
        s._name = n;
        s._sig = sig;
        s._variadic = variadic;
        s._cabi = cabi;
        return s;
        }

    static IRSymbol* dataGlobal(String* n, String* ty)
        {
        IRSymbol* s = new IRSymbol();
        s._kind = (u8)SYM_DATAGLOBAL;
        s._name = n;
        s._ty = ty;
        s._escapes = true;
        return s;
        }

    static IRSymbol* stringLit(String* n, Array* bytes)
        {
        IRSymbol* s = new IRSymbol();
        s._kind = (u8)SYM_STRINGLIT;
        s._name = n;
        s._bytes = bytes;
        return s;
        }

    // A METHOD is a function with a different attribute set: it can be
    // `static`, and it is never a C-ABI import, so `cabi` gives way to
    // `static`. The keys print sorted, and the two words sort to the same
    // place, which is why nothing else about the line changes.
    bool _isMethod;
    bool _static;
    static IRSymbol* method(String* n, String* sig, bool variadic, bool isStatic)
        {
        IRSymbol* s = new IRSymbol();
        s._kind = (u8)SYM_FUNCTION;
        s._name = n;
        s._sig = sig;
        s._variadic = variadic;
        s._isMethod = true;
        s._static = isStatic;
        return s;
        }

    void setPlacement(bool banked, bool cloaked)
        {
        _banked = banked;
        _cloaked = cloaked;
        }
    // A dataglobal's declared type spelling — read back so a later access can
    // reuse it rather than rebuilding an identical one.
    String* dataType(void)
        {
        return _ty;
        }
    // A SYNTHESISED function carries neither the method attribute set nor the
    // free-function one — only placement, like a data symbol.
    bool _plain;
    bool _noAttrs;         // compiler-synthesised: print no attributes line
    void setThrows(void)
        {
        _throws = true;
        }
    void setIrq(void)
        {
        _irq = true;
        }
    void setVbi(void)
        {
        _vbi = true;
        }
    bool isThrowing(void)
        {
        return _throws;
        }

    void setPlain(void)
        {
        _plain = true;
        }
    bool banked(void)
        {
        return _banked;
        }
    bool cloaked(void)
        {
        return _cloaked;
        }

    // A RUNTIME helper — the allocator and friends. It has no signature the
    // front end can state, so it declares none and the backend knows.
    static IRSymbol* runtime(String* n)
        {
        IRSymbol* s = new IRSymbol();
        s._kind = (u8)SYM_RUNTIME;
        s._name = n;
        return s;
        }

    static IRSymbol* vtable(String* n, Array* slots)
        {
        IRSymbol* s = new IRSymbol();
        s._kind = (u8)SYM_VTABLE;
        s._name = n;
        s._slots = slots;
        return s;
        }

    String* name(void)
        {
        return _name;
        }
    u8 kind(void)
        {
        return _kind;
        }
    bool escapes(void)
        {
        return _escapes;
        }
    // Whether this symbol lives in another module. A back end has to know: its
    // address is not fixed at static-link time, so `&sym` goes through the GOT.
    bool isExtern(void)
        {
        return _extern;
        }
    bool isFunc(void)
        {
        return _kind == (u8)SYM_FUNCTION;
        }
    // A dataglobal's declared type, which is what a back end sizes its
    // reservation from.
    // A static ivar of its class's own pointer type is typed again once the
    // class's layout exists (as the reference does), so the global's type
    // does not depend on the order the classes are met in.
    void setGlobalTy(String* t)
        {
        _ty = t;
        }
    String* globalTy(void)
        {
        return _ty;
        }
    bool isStaticMethod(void)
        {
        return _static;
        }
    bool variadic(void)
        {
        return _variadic;
        }
    String* signature(void)
        {
        return _sig;
        }
    bool cabi(void)
        {
        return _cabi;
        }
    // Interrupt shapes a BACK END has to know: an `:irq` handler gets a naked
    // prologue and an `:vbi` one saves the registers by hand.
    bool irq(void)
        {
        return _irq;
        }
    bool vbi(void)
        {
        return _vbi;
        }
    void setEscapes(void)
        {
        _escapes = true;
        }
    // dataGlobal() defaults to escaping, which is the safe answer for a
    // program's own global. A global the COMPILER synthesises and only ever
    // reads — the vectoriser's lane-index constant — does not escape, and the
    // reference says so at construction. Without this the port printed two
    // extra lines for that symbol and opt-diff called it a divergence.
    void clearEscapes(void)
        {
        _escapes = false;
        }
    // A symbol the COMPILER synthesised, which carries no attributes at all.
    // The reference builds these through a factory that leaves the attribute
    // dictionary empty, and its printer omits the line when the dictionary is
    // empty; lowering's own globals populate it and do print. Without the same
    // distinction the port printed `attributes: { banked: false, cloaked:
    // false }` for the vectoriser's lane-index constant and opt-diff called it
    // a divergence.
    void setNoAttrs(void)
        {
        _noAttrs = true;
        }

    // Set one attribute by the NAME the text spells it with. The reader has
    // the keys and not the constructor arguments — it is recovering a symbol
    // from what was printed, and what was printed is a key/value list.
    void setAttr(String* key, bool v)
        {
        if (key.equals(String.withCString("banked")))
            {
            _banked = v;
            return;
            }
        if (key.equals(String.withCString("cabi")))
            {
            _cabi = v;
            return;
            }
        if (key.equals(String.withCString("cloaked")))
            {
            _cloaked = v;
            return;
            }
        if (key.equals(String.withCString("extern")))
            {
            _extern = v;
            return;
            }
        if (key.equals(String.withCString("static")))
            {
            _static = v;
            return;
            }
        if (key.equals(String.withCString("variadic")))
            {
            _variadic = v;
            return;
            }
        if (key.equals(String.withCString("throws")))
            {
            _throws = v;
            return;
            }
        if (key.equals(String.withCString("irq")))
            {
            _irq = v;
            return;
            }
        if (key.equals(String.withCString("vbi")))
            {
            _vbi = v;
            return;
            }
        if (key.equals(String.withCString("vaforward")))
            {
            _vaforward = v;
            return;
            }
        // Any OTHER key rides generically — the original keeps every key in an
        // NSDictionary, and a back end reads e.g. `exported` and `pkg_<name>`
        // off it (the wasm32 export/import plumbing). Kept but never printed:
        // the printer's fixed key set is unchanged.
        if (_extraKeys == 0)
            {
            _extraKeys = new Array();
            _extraVals = new Array();
            }
        // Setting a key again replaces its value, as in the dictionary.
        for (u32 i = (u32)0; i < _extraKeys.count(); i = i + (u32)1)
            if (((String*)_extraKeys.get(i)).equals(key))
                {
                _extraVals.set(i, (Object*)Number.with(v ? (u32)1 : (u32)0));
                return;
                }
        _extraKeys.add((Object*)key);
        _extraVals.add((Object*)Number.with(v ? (u32)1 : (u32)0));
        }

    // Generic attributes the fixed fields have no slot for.
    Array* _extraKeys; // String@
    Array* _extraVals; // Number@ 0/1

    // The value of a generically-carried attribute, false when absent.
    bool attr(String* key)
        {
        if (_extraKeys == 0)
            return false;
        for (u32 i = (u32)0; i < _extraKeys.count(); i = i + (u32)1)
            if (((String*)_extraKeys.get(i)).equals(key))
                return ((Number*)_extraVals.get(i)).asU32() != (u32)0;
        return false;
        }

    // Every generically-carried key, for a prefix scan (pkg_<name>).
    Array* extraAttrKeys(void)
        {
        return _extraKeys == 0 ? new Array() : _extraKeys;
        }

    bool extraAttrVal(u32 i)
        {
        if (_extraVals == 0 || i >= _extraVals.count())
            return false;
        return ((Number*)_extraVals.get(i)).asU32() != (u32)0;
        }

    // The TRUE generic attribute keys, sorted — the original prints its whole
    // attribute dictionary alphabetically, so generic keys (exported,
    // expname_<n>, pkg_<n>) must land at their sorted positions among the
    // fixed ones (task #33).
    Array* extrasSorted(void)
        {
        Array* out = new Array();
        if (_extraKeys == 0)
            return out;
        for (u32 i = (u32)0; i < _extraKeys.count(); i = i + (u32)1)
            {
            if (!extraAttrVal(i))
                continue;
            out.add(_extraKeys.get(i));
            }
        for (u32 i = (u32)1; i < out.count(); i = i + (u32)1)
            for (u32 j = i; j > (u32)0 && ((String*)out.get(j - (u32)1)).compare((String*)out.get(j)) > (i8)0;
                 j = j - (u32)1)
                out.swapAt(j - (u32)1, j);
        return out;
        }

    // Print (as "key: true, ") every extra from `xi` that sorts before
    // `limit`; returns the new cursor. The trailing-comma style used BEFORE
    // the always-printed `variadic` key.
    u32 extrasBefore(String* out, Array* ex, u32 xi, string limit)
        {
        while (xi < ex.count() && ((String*)ex.get(xi)).compare(String.withCString(limit)) < (i8)0)
            {
            out.appendFormat("%s: true, ", ((String*)ex.get(xi)).cString());
            xi = xi + (u32)1;
            }
        return xi;
        }

    // The leading-comma style used AFTER `variadic`.
    u32 extrasAfterBefore(String* out, Array* ex, u32 xi, string limit)
        {
        while (xi < ex.count() && ((String*)ex.get(xi)).compare(String.withCString(limit)) < (i8)0)
            {
            out.appendFormat(", %s: true", ((String*)ex.get(xi)).cString());
            xi = xi + (u32)1;
            }
        return xi;
        }

    // The function contains `f(a, ...)` — the vararg forwarding form. Only arm9
    // acts on it: its varargs travel in registers, so a forwarder has to relay
    // its own incoming tail into the callee's slots. private:docs/bugs/047.
    bool vaforward(void)
        {
        return _vaforward;
        }

    bool isVolatile(void)
        {
        return _volatile;
        }
    bool isTaskLocal(void)
        {
        return _taskLocal;
        }

    void setFlag(String* key, bool v)
        {
        if (key.equals(String.withCString("escapes")))
            {
            _escapes = v;
            return;
            }
        if (key.equals(String.withCString("volatile")))
            {
            _volatile = v;
            return;
            }
        if (key.equals(String.withCString("taskLocal")))
            {
            _taskLocal = v;
            return;
            }
        }

    // Which of the three function shapes this is — the attribute KEYS say, and
    // the shape decides which keys print.
    void setMethodShape(void)
        {
        _isMethod = true;
        _plain = false;
        }

    // Two UPPERCASE hex digits. appendFormat's `%x` is lowercase and takes no
    // width, and the IR text wants `#$0A`, so the digits are spelled here.
    static String* hex2(u32 v)
        {
        string digits = "0123456789ABCDEF";
        String* out = String.withCString("");
        out.appendByte(digits[(v >> 4) & (u32)$F]);
        out.appendByte(digits[v & (u32)$F]);
        return out;
        }
    void setBytes(Array* b)
        {
        _bytes = b;
        }
    // What a BACK END reads back off a symbol: the payload bytes and the vtable
    // slots. The printer walks them itself; a code generator needs them too.
    Array* bytes(void)
        {
        return _bytes;
        }
    Array* slots(void)
        {
        return _slots;
        }

    String* byteList(void)
        {
        String* out = String.withCString("");
        if (_bytes == 0 || _bytes.count() == (u32)0)
            return out;
        out.appendCString(" [");
        IRSymbol.appendHexList(out, _bytes, "#$", ", ");
        out.appendCString("]");
        return out;
        }

    // Each byte as <pre>XX, separated by sep (two bytes each at most),
    // written through one buffer: the kernel sources in a par unit are
    // megabytes of string literal, and a String per byte was most of the
    // printing.
    static void appendHexList(String* out, Array* b, string pre, string sep)
        {
        u32 n = b.count();
        if (n == (u32)0)
            return;
        string digits = "0123456789ABCDEF";
        u32 pl = (u32)0;
        while (pre[pl] != (u8)0)
            pl = pl + (u32)1;
        u32 sl = (u32)0;
        while (sep[sl] != (u8)0)
            sl = sl + (u32)1;
        u32 per = pl + (u32)2 + sl;
        Data* buf = Data.withLength(n * per);
        u8* p = buf.bytes();
        u32 at = (u32)0;
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            {
            if (i > (u32)0)
                for (u32 k = (u32)0; k < sl; k = k + (u32)1)
                    {
                    p[at] = sep[k];
                    at = at + (u32)1;
                    }
            for (u32 k = (u32)0; k < pl; k = k + (u32)1)
                {
                p[at] = pre[k];
                at = at + (u32)1;
                }
            u32 v = ((Number*)b.get(i)).asU32();
            p[at] = digits[(v >> 4) & (u32)$F];
            p[at + (u32)1] = digits[v & (u32)$F];
            at = at + (u32)2;
            }
        out.appendBytes(p, at);
        }

    String* flagsLine(void)
        {
        String* out = String.withCString("");
        u32 n = (u32)0;
        if (_escapes)
            {
            out.appendCString("escapes: true");
            n = n + (u32)1;
            }
        if (_volatile)
            {
            if (n > (u32)0)
                out.appendCString(", ");
            out.appendCString("volatile: true");
            n = n + (u32)1;
            }
        if (_taskLocal)
            {
            if (n > (u32)0)
                out.appendCString(", ");
            out.appendCString("taskLocal: true");
            n = n + (u32)1;
            }
        if (n == (u32)0)
            return String.withCString("");
        String* line = String.withCString("\n    flags: { ");
        line.append(out);
        line.appendCString(" }");
        return line;
        }

    String* text(void)
        {
        return textP(true);
        }

    // payload false: a data global's initial bytes and a string literal's
    // bytes are left out (IRModule.textP explains).
    String* textP(bool payload)
        {
        String* out = String.withCString("  symbol ");
        out.append(_name);
        if (_kind == (u8)SYM_RUNTIME)
            {
            out.appendCString(": runtime () -> Void");
            out.appendFormat("\n    attributes: { banked: %s, cloaked: %s, variadic: %s }\n",
                             _banked ? "true" : "false", _cloaked ? "true" : "false",
                             _variadic ? "true" : "false");
            return out;
            }
        if (_kind == (u8)SYM_FUNCTION)
            {
            out.appendFormat(": function %s", _sig.cString());
            // A function the optimiser declared with no attributes (the GPU
            // globals' constructor) prints none, as the reference.
            if (_noAttrs)
                {
                out.append(flagsLine());
                out.appendCString("\n");
                return out;
                }
            // The attribute keys print in SORTED order, which for these four
            // is the order they are written here.
            // Every branch merges the GENERIC keys at their sorted positions.
            // Two of them used to print a fixed set instead, so an imported
            // class's methods lost their `pkg_<Lib>` crossing the IR text and
            // the app imported `env.<Class>$init` — a symbol no host supplies,
            // failing at instantiation rather than at the compiler.
            if (_plain)
                {
                Array* ex = extrasSorted();
                u32 xi = (u32)0;
                out.appendCString("\n    attributes: { ");
                xi = extrasBefore(out, ex, xi, "banked");
                out.appendFormat("banked: %s", _banked ? "true" : "false");
                xi = extrasAfterBefore(out, ex, xi, "cloaked");
                out.appendFormat(", cloaked: %s", _cloaked ? "true" : "false");
                while (xi < ex.count())
                    {
                    out.appendFormat(", %s: true", ((String*)ex.get(xi)).cString());
                    xi = xi + (u32)1;
                    }
                out.appendCString(" }");
                }
            else if (_isMethod)
                {
                Array* ex = extrasSorted();
                u32 xi = (u32)0;
                out.appendCString("\n    attributes: { ");
                xi = extrasBefore(out, ex, xi, "banked");
                out.appendFormat("banked: %s, ", _banked ? "true" : "false");
                xi = extrasBefore(out, ex, xi, "cloaked");
                out.appendFormat("cloaked: %s, ", _cloaked ? "true" : "false");
                xi = extrasBefore(out, ex, xi, "static");
                out.appendFormat("static: %s, ", _static ? "true" : "false");
                xi = extrasBefore(out, ex, xi, "throws");
                if (_throws)
                    out.appendCString("throws: true, ");
                xi = extrasBefore(out, ex, xi, "vaforward");
                if (_vaforward)
                    out.appendCString("vaforward: true, ");
                xi = extrasBefore(out, ex, xi, "variadic");
                out.appendFormat("variadic: %s", _variadic ? "true" : "false");
                while (xi < ex.count())
                    {
                    out.appendFormat(", %s: true", ((String*)ex.get(xi)).cString());
                    xi = xi + (u32)1;
                    }
                out.appendCString(" }");
                }
            else
                {
                // The keys print in SORTED order, which is where irq and vbi
                // land relative to throws and variadic — and where the
                // generic keys (byval_<n> before cabi, expname_<n> then
                // exported, both < "irq") merge in (task #33).
                Array* ex = extrasSorted();
                u32 xi = (u32)0;
                out.appendCString("\n    attributes: { ");
                xi = extrasBefore(out, ex, xi, "banked");
                out.appendFormat("banked: %s, ", _banked ? "true" : "false");
                xi = extrasBefore(out, ex, xi, "cabi");
                out.appendFormat("cabi: %s, ", _cabi ? "true" : "false");
                xi = extrasBefore(out, ex, xi, "cloaked");
                out.appendFormat("cloaked: %s, ", _cloaked ? "true" : "false");
                xi = extrasBefore(out, ex, xi, "irq");
                if (_irq)
                    out.appendCString("irq: true, ");
                xi = extrasBefore(out, ex, xi, "throws");
                if (_throws)
                    out.appendCString("throws: true, ");
                // Sorted: vaforward falls between throws and variadic ('f' < 'r').
                xi = extrasBefore(out, ex, xi, "vaforward");
                if (_vaforward)
                    out.appendCString("vaforward: true, ");
                xi = extrasBefore(out, ex, xi, "variadic");
                out.appendFormat("variadic: %s", _variadic ? "true" : "false");
                xi = extrasAfterBefore(out, ex, xi, "vbi");
                if (_vbi)
                    out.appendCString(", vbi: true");
                while (xi < ex.count())
                    {
                    out.appendFormat(", %s: true", ((String*)ex.get(xi)).cString());
                    xi = xi + (u32)1;
                    }
                out.appendCString(" }");
                }
            out.append(flagsLine());
            out.appendCString("\n");
            return out;
            }
        if (_kind == (u8)SYM_DATAGLOBAL)
            {
            out.appendFormat(": dataglobal %s", _ty.cString());
            if (payload && _bytes != 0 && _bytes.count() > (u32)0)
                {
                out.appendCString(" init");
                out.append(byteList());
                }
            if (_noAttrs)
                {
                out.append(flagsLine());
                out.appendCString("\n");
                return out;
                }
            out.appendFormat("\n    attributes: { banked: %s, cloaked: %s",
                             _banked ? "true" : "false", _cloaked ? "true" : "false");
            // Sorted merge: any generic key < "extern" first (none today),
            // then extern, then the rest — an extern-DEF global carries
            // `exported`, which sorts after `extern` (task #33).
            Array* gex = extrasSorted();
            u32 gxi = extrasAfterBefore(out, gex, (u32)0, "extern");
            if (_extern)
                out.appendCString(", extern: true");
            while (gxi < gex.count())
                {
                out.appendFormat(", %s: true", ((String*)gex.get(gxi)).cString());
                gxi = gxi + (u32)1;
                }
            out.appendCString(" }");
            out.append(flagsLine());
            out.appendCString("\n");
            return out;
            }
        if (_kind == (u8)SYM_STRINGLIT)
            {
            out.appendCString(": stringlit");
            if (payload)
                out.append(byteList());
            // Generic keys at their sorted places: pack-native's decode tables
            // carry `align4`.
            Array* sex = extrasSorted();
            out.appendCString("\n    attributes: { ");
            u32 sxi = extrasBefore(out, sex, (u32)0, "banked");
            out.appendFormat("banked: %s", _banked ? "true" : "false");
            sxi = extrasAfterBefore(out, sex, sxi, "cloaked");
            out.appendFormat(", cloaked: %s", _cloaked ? "true" : "false");
            while (sxi < sex.count())
                {
                out.appendFormat(", %s: true", ((String*)sex.get(sxi)).cString());
                sxi = sxi + (u32)1;
                }
            out.appendCString(" }\n");
            return out;
            }
        out.appendCString(": vtable");
        if (_slots != 0 && _slots.count() > (u32)0)
            {
            out.appendCString(" [");
            for (u32 i = (u32)0; i < _slots.count(); i = i + (u32)1)
                {
                if (i > (u32)0)
                    out.appendCString(", ");
                String* e = (String*)_slots.get(i);
                out.append(e.byteLength() == (u32)0 ? String.withCString("_") : e);
                }
            out.appendCString("]");
            }
        // Alphabetical, generic keys included. They used to be DROPPED here —
        // this branch printed a fixed set — so an imported class's vtable lost
        // its `pkg_<Lib>` on the way through the IR text, and the app that
        // referenced it imported `env.__addr_<C>$vtbl`, which no host supplies.
        // The failure was at instantiation, on a symbol nothing named wrongly.
        Array* ex = extrasSorted();
        u32 xi = (u32)0;
        out.appendCString("\n    attributes: { ");
        xi = extrasBefore(out, ex, xi, "banked");
        out.appendFormat("banked: %s", _banked ? "true" : "false");
        xi = extrasAfterBefore(out, ex, xi, "cloaked");
        out.appendFormat(", cloaked: %s", _cloaked ? "true" : "false");
        xi = extrasAfterBefore(out, ex, xi, "extern");
        // An EXTERNAL class's vtable (§4.2's iface import): emitted where the
        // class was compiled; this module only references it.
        if (_extern)
            out.appendCString(", extern: true");
        while (xi < ex.count())
            {
            out.appendFormat(", %s: true", ((String*)ex.get(xi)).cString());
            xi = xi + (u32)1;
            }
        out.appendCString(" }\n");
        return out;
        }
    }

    // An aggregate's layout, referred to from a type as `Agg(N)`.
    // An aggregate's layout: a struct's fields at their offsets, or an ARRAY
    // (`u32 xs[N]`): N elements of one type, each at i * width, kept as the
    // element and the count alone. The field accessors answer for both, so a
    // reader never sees the difference; a 64M-element global used to be 64M
    // field entries, a two-minute, 23 GB compile.
    class IRLayout
    {
    u64 _size;     // 64-bit (#646): a global array may pass 4 GB
    u32 _align;
    Array* _offs;  // Number@ byte offsets (struct form)
    Array* _types; // String@ field type spellings (struct form)
    bool _isArray;
    String* _elemType;
    u64 _elemCount;
    u32 _elemWidth;

    void init(void)
        {
        _size = (u64)0;
        _align = (u32)1;
        _offs = new Array();
        _types = new Array();
        }

    static IRLayout* with(u64 size, u32 align)
        {
        IRLayout* l = new IRLayout();
        l._size = size;
        l._align = align;
        return l;
        }
    static IRLayout* array(String* elemType, u64 count, u32 width, u32 align)
        {
        IRLayout* l = new IRLayout();
        l._size = (u64)width * count;
        l._align = align;
        l._isArray = true;
        l._elemType = elemType;
        l._elemCount = count;
        l._elemWidth = width;
        return l;
        }

    void addField(u32 off, String* ty)
        {
        _offs.add((Object*)Number.with(off));
        _types.add((Object*)ty);
        }

    // The size in 32 bits, for the layouts the back ends address with 32-bit
    // offsets; size64 is the whole of it (#646).
    u32 size(void)
        {
        return (u32)_size;
        }
    u64 size64(void)
        {
        return _size;
        }
    bool isArray(void)
        {
        return _isArray;
        }
    String* elemType(void)
        {
        return _elemType;
        }
    u32 elemCount(void)
        {
        return (u32)_elemCount;
        }
    u64 elemCount64(void)
        {
        return _elemCount;
        }
    u32 fieldCount(void)
        {
        return _isArray ? (u32)_elemCount : _offs.count();
        }
    String* typeAt(u32 i)
        {
        if (_isArray)
            return (u64)i < _elemCount ? _elemType : (String*)0;
        return i < _types.count() ? (String*)_types.get(i) : (String*)0;
        }
    u32 offsetAt(u32 i)
        {
        if (_isArray)
            return i * _elemWidth;
        return i < _offs.count() ? ((Number*)_offs.get(i)).asU32() : (u32)0;
        }
    void setSize(u32 v)
        {
        _size = (u64)v;
        }
    // A layout laid down while a CYCLE was open holds a placeholder in place of
    // the index the enclosing layout has not been given yet; the lowering
    // patches it once that index exists.
    void setTypeAt(u32 i, String* ty)
        {
        if (_isArray)
            {
            if ((u64)i < _elemCount)
                _elemType = ty;
            return;
            }
        if (i < _types.count())
            _types.set(i, (Object*)ty);
        }

    String* text(u32 index)
        {
        String* out = String.withCString("  layout ");
        out.appendFormat("%u: size=%llu align=%u", index, _size, _align);
        if (_isArray)
            {
            // `array=(TYPE x N)`: the width is size / N.
            out.appendFormat(" array=(%s x %llu)", _elemType.cString(), _elemCount);
            }
        else if (_offs.count() > (u32)0)
            {
            out.appendCString(" fields=[");
            for (u32 i = (u32)0; i < _offs.count(); i = i + (u32)1)
                {
                if (i > (u32)0)
                    out.appendCString(", ");
                out.appendFormat("(%u:%s)", ((Number*)_offs.get(i)).asU32(),
                                 ((String*)_types.get(i)).cString());
                }
            out.appendCString("]");
            }
        out.appendCString("\n");
        return out;
        }
    }

    class IRModule
    {
    String* _name;
    Array* _layouts;
    Array* _syms;
    Array* _funcs;
    Array* _modinits;
    Array* _consts; // each an Array@ of Number@ bytes

    void init(void)
        {
        _layouts = new Array();
        _syms = new Array();
        _funcs = new Array();
        _modinits = new Array();
        _consts = new Array();
        }

    void setName(String* n)
        {
        _name = n;
        }
    Array* syms(void)
        {
        return _syms;
        }
    // Every function's body freed (IRFunc.releaseBody): the back end's text
    // is all that is read from here on (#1989).
    void releaseBodies(void)
        {
        for (u32 f = (u32)0; f < _funcs.count(); f = f + (u32)1)
            ((IRFunc*)_funcs.get(f)).releaseBody();
        }
    Array* funcs(void)
        {
        return _funcs;
        }
    Array* layouts(void)
        {
        return _layouts;
        }
    Array* modinits(void)
        {
        return _modinits;
        }
    Array* consts(void)
        {
        return _consts;
        }
    String* name(void)
        {
        return _name;
        }
    // Symbols by name, the first of each name (#335): symbolNamed scanned
    // every symbol for every method call. Filled by addSym, the one way a
    // symbol joins the module while it is lowered; a code generator that
    // removes symbols afterwards does not look them up by name.
    Map* _symByName;
    void addSym(IRSymbol* s)
        {
        _syms.add((Object*)s);
        if (_symByName == (Map*)0)
            _symByName = new Map();
        if (s.name() != (String*)0 && _symByName.get((Hashable*)s.name()) == (Object*)0)
            _symByName.set((Hashable*)s.name(), (Object*)s);
        }
    IRSymbol* symNamed(String* name)
        {
        if (_symByName == (Map*)0 || name == (String*)0)
            return (IRSymbol*)0;
        return (IRSymbol*)_symByName.get((Hashable*)name);
        }
    // An OPT pass that removes symbols (Opt.dropBase) sets the list again,
    // and the index by name with it.
    void setSyms(Array* ss)
        {
        _syms = new Array();
        _symByName = (Map*)0;
        for (u32 i = (u32)0; i < ss.count(); i = i + (u32)1)
            addSym((IRSymbol*)ss.get(i));
        }
    // The names of the functions, symbols and load-time initialisers the
    // module held before a C file's IR was read into it (CPath: the par
    // runtime's stub module), or 0: with no block lifted, Opt.dropBase
    // removes those the program does not reach (#278).
    Map* _baseNames;
    void markBase(void)
        {
        _baseNames = new Map();
        for (u32 i = (u32)0; i < _funcs.count(); i = i + (u32)1)
            _baseNames.set((Hashable*)((IRFunc*)_funcs.get(i)).name(), (Object*)Number.with((u32)1));
        for (u32 i = (u32)0; i < _syms.count(); i = i + (u32)1)
            if (((IRSymbol*)_syms.get(i)).name() != (String*)0)
                _baseNames.set((Hashable*)((IRSymbol*)_syms.get(i)).name(), (Object*)Number.with((u32)1));
        for (u32 i = (u32)0; i < _modinits.count(); i = i + (u32)1)
            _baseNames.set((Hashable*)_modinits.get(i), (Object*)Number.with((u32)1));
        }
    Map* baseNames(void)
        {
        return _baseNames;
        }
    void setBaseNames(Map* b)
        {
        _baseNames = b;
        }
    void addFunc(IRFunc* f)
        {
        _funcs.add((Object*)f);
        }
    // An OPT pass rewrites the function list wholesale — dead-function
    // elimination keeps the survivors and drops the rest.
    void setFuncs(Array* fs)
        {
        _funcs = fs;
        }
    u32 addLayout(IRLayout* l)
        {
        _layouts.add((Object*)l);
        return _layouts.count() - (u32)1;
        }
    u32 addConst(Array* bytes)
        {
        _consts.add((Object*)bytes);
        return _consts.count() - (u32)1;
        }
    void addModInit(String* n)
        {
        _modinits.add((Object*)n);
        }

    String* text(void)
        {
        return textP(true);
        }

    // payload false: the symbols' byte payloads are left out (IRSymbol.textP).
    // For a copy that only its functions are taken from (Opt.simdClone, the
    // driver's round trip, which hands the payloads over itself): the
    // functions parse without them.
    String* textP(bool payload)
        {
        String* out = textHead(payload);
        for (u32 i = (u32)0; i < _funcs.count(); i = i + (u32)1)
            out.append(((IRFunc*)_funcs.get(i)).text());
        out.appendCString("}\n");
        return out;
        }

    // The module line and the -g file table alone, as a module with no
    // layouts, constants, initialisers or symbols prints them: a text that
    // only functions are parsed from (Opt.simdCopyText).
    String* textHeadBare(void)
        {
        String* out = String.withCString("module \"");
        out.append(_name);
        out.appendCString("\" {\n");
        Array* dbgFiles = IRDbg.files();
        for (u32 i = (u32)0; i < dbgFiles.count(); i = i + (u32)1)
            out.appendFormat("  dbgfile %ld \"%s\"\n", (i32)i, ((String*)dbgFiles.get(i)).cString());
        return out;
        }

    // The text up to the first function: textP is this, each function's
    // text, and "}\n".
    String* textHead(bool payload)
        {
        String* out = String.withCString("module \"");
        out.append(_name);
        out.appendCString("\" {\n");
        for (u32 i = (u32)0; i < _layouts.count(); i = i + (u32)1)
            out.append(((IRLayout*)_layouts.get(i)).text(i));
        // -g: the source files the instructions' !dbg locations number. As
        // the reference's, the table is the process's, not the module's.
        Array* dbgFiles = IRDbg.files();
        for (u32 i = (u32)0; i < dbgFiles.count(); i = i + (u32)1)
            out.appendFormat("  dbgfile %ld \"%s\"\n", (i32)i, ((String*)dbgFiles.get(i)).cString());
        for (u32 i = (u32)0; i < _consts.count(); i = i + (u32)1)
            {
            out.appendFormat("  constant %ld: string bytes=[", (i32)i);
            IRSymbol.appendHexList(out, (Array*)_consts.get(i), "#$", ", ");
            out.appendCString("]\n");
            }
        for (u32 i = (u32)0; i < _modinits.count(); i = i + (u32)1)
            out.appendFormat("  modinit \"%s\"\n", ((String*)_modinits.get(i)).cString());
        for (u32 i = (u32)0; i < _syms.count(); i = i + (u32)1)
            out.append(((IRSymbol*)_syms.get(i)).textP(payload));
        return out;
        }
    }
