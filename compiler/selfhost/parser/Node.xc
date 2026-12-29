// Node.xc — one AST node.
// =================================================================
//
// self-hosting M5. The Objective-C compiler has ~47 AST node CLASSES
// (src/xtc/ast/); this port has one, carrying a kind and a handful of general
// fields. That is a deliberate design choice, not a shortcut:
//
//   * the tree is compared against the original's by dumping both as
//     S-expressions (XTASTDumper defines the format), so what matters is the
//     SHAPE, not how many classes the shape is spread across;
//   * xtc has no generics, so 47 classes would mean 47 downcasts at every
//     visitor site — the erasure the design doc warns about, paid 47 times;
//   * a compiler that later walks this tree wants one dispatch on `kind`, which
//     is what a switch over a small enum gives it.
//
// The fields are a superset of what any one node needs, and the dumper prints
// only the ones that node kind uses. `name` covers identifiers, member names,
// callee names, type spellings; `op` covers operator spellings; `num` covers
// literal integers and character codes; `flags` covers the boolean qualifiers
// (static / varargs / throws / …), one bit each.
//
// Also part of libXcParser: GPLv3 with the GCC Runtime Library Exception,
// version 3.1 (compiler/support/COPYING.RUNTIME). See LICENSING.md.

#import "Foundation.xc"
#import <FileTable>

// Node kinds. The names match the Objective-C XTASTNodeKind enumerators, and
// the DUMP prints these names — so unlike the token types there is no numeric
// contract to keep in step, and this list can be reordered freely.
enum NodeKind = {
    nkProgram = 0,
    nkFunctionDecl,
    nkMethodDecl,
    nkVariableDecl,
    nkStructDecl,
    nkTypedefDecl,
    nkEnumDecl,
    nkEnumMember,
    nkClassDecl,
    nkProtocolDecl,
    nkUseDecl,
    nkParam,

    nkBlock,
    nkIf,
    nkWhile,
    nkForCStyle,
    nkForIn,
    nkReturn,
    nkBreak,
    nkContinue,
    nkGoto,
    nkGotoLabel,
    nkSwitch,
    nkCase,
    nkLabel,
    nkAsmBlock,
    nkAsmLine,
    nkExprStatement,
    nkTupleAssign,
    nkDelete,
    nkDefer,
    nkThrow,
    nkTry,
    nkCatch,
    nkPar,        // parse-time holder for a par header (name, reductions); never reaches the AST
    nkParReduce,  // one :reduce in it — op() the operator, name() the variable

    nkBinary,
    nkUnary,
    nkPostfix,
    nkAssign,
    nkCall,
    nkMethodCall,
    nkSubscript,
    nkSlice,
    nkRange,
    nkMember,
    nkTernary,
    nkCast,
    nkIdent,
    nkInt,
    nkFloat,
    nkStr,
    nkChar,
    nkBool,
    nkNew,
    nkSizeof,

    // Structural markers the dump prints as bare lines, so a for-loop's three
    // optional clauses stay distinguishable when some are missing.
    nkMarkerInit,
    nkMarkerCond,
    nkMarkerStep};

// Flag bits, one per boolean qualifier a declaration can carry.
#import "NodeDefs.xc"
// `case ..hi:` and `case lo..:` both carry ONE bound, and nothing about the
// node says which — so the open-low form says so itself.
// A Block that is really a DECL-LIST — `Block a, b, c;` wraps its declarators
// in one. It is not a scope: the original marks it `isDeclList` and the
// analyser has to know, or every declarator after the first is defined in a
// scope that pops immediately. The dump does not print it (neither does the
// original's), so this costs the M5 comparison nothing.
// Placement qualifiers on a signature — `void f(void) :banked`. They do NOT
// appear in the AST dump (neither does the original's), but the IR needs them:
// a banked callee is reached through a different call opcode.
// `:main` — keep the function out of the xt6502 code banks. The flag word is
// full, so it shares its bit with NF_INCLUSIVE, which only a range or slice
// node carries.
// `:irq` / `:vbi` — an interrupt handler's prologue and epilogue are not a
// function's, so the symbol has to carry which kind it is.
// `:xtcStack` / `:hwStack` — the xt6502 calling convention a function asks for,
// overriding the --xtc-stack default. The flag word is full, so :hwStack shares
// its bit with NF_RANGE_HI, which only a `case` label ever carries.
// A declaration that came from a C interface, so it uses the C ABI. Set by the
// TOOL on everything it reads out of an interface stub, exactly as the driver
// sets it on what it reads out of DWARF — there is no source syntax for it,
// and adding one would make the port a different language.
// The call carries a literal `...` — the vararg forwarding form — or, on a
// DECLARATION, its body contains one. Only arm9 acts on it: its varargs travel
// in registers, so a forwarder has to relay its own homed tail into the
// callee's slots. private:docs/bugs/047.

// `struct X :packed { … }` — size is the raw field sum, no tail rounding.
// A METHOD CALL that is really a call through a FIELD holding something
// callable — `w.onChange(7)`, `s.fn(6)`. The parser cannot tell (it has no
// types); sema marks it and hangs the rewritten call on the node as one extra
// kid, past the receiver and arguments. The dump does not print that kid —
// neither does the original, which keeps the node as it was written — so the
// M5 comparison is unaffected. private:docs/bugs/074.
// A method the ANALYSER made up rather than one the source declared. It is a
// real method — it is called, and it has a symbol — but it did not exist when
// the vtable slots were numbered, so it never fills one.
// A declaration reconstructed from a `.xtc.iface` — the class/function lives
// in ANOTHER module; register externs, lower no bodies (stage 3 of
// separate-compilation, mirrored from XTInterfaceImporter's isExternal).
// §4.3b: a chain-dispatched category method, round-tripped through the iface
// so an importer refuses to override it (the iface has no chain shape).

// uxkit/026: the designable surface. `outlet` on a field and `:action` on a
// method are markers the DRIVER reads — a class carrying either auto-conforms
// to the binding protocol and has its setOutlet/wireAction bodies synthesised.
// Neither appears in the AST dump (the original does not print them either),
// so they cost the comparison nothing; they exist so the port can synthesise
// the same bodies rather than silently emitting a class with no binding.
// A load-time constructor: its pointer goes into the target's constructor list
// (Mach-O __mod_init_func / ELF .init_array), so it runs before main with no
// call site anywhere. Set by the designable synthesis on the registrar.
// `for (...) : unroll` asked for this loop to be unrolled. A HINT, carried on
// the for node and read by lowering, which records the loop's header block so
// the IR optimiser can raise its trip/body BUDGETS for that loop alone. Like
// the markers above it this never appears in the AST dump — the original does
// not print forceUnroll either, so it costs the comparison nothing.
// `for (...) : goal(speed)` / `: goal(accuracy)` on a for node. The bits are
// :irq / :vbi's, which only a function carries. Like NF_UNROLL, never in the
// AST dump.

// §6 (tasks #31/#33): `extern` + initialiser on a global = an EXPORTED
// definition — the original stores isExported (never dumped) and leaves
// its dumped extern flag CLEAR; only a bodyless extern global keeps it.

class Node
    {
    // A par block's class (`ParImpl$N`) -> the fields holding tensors the
    // enclosing function made fresh, each a storage of its own (the parser's
    // parTensorFresh; LowerPar's tensor rule). The reference keeps them on
    // the class declaration (parFreshTensors). Set for every block as it is
    // made, so a pass started again overwrites the last one's.
    static Map* _parFresh;
    static void setParFresh(String* cls, Set* fields)
        {
        if (_parFresh == (Map*)0)
            _parFresh = new Map();
        _parFresh.set((Hashable*)String.withString(cls), (Object*)fields);
        }
    static Set* parFresh(String* cls)
        {
        if (_parFresh == (Map*)0 || cls == (String*)0)
            return (Set*)0;
        return (Set*)_parFresh.get((Hashable*)cls);
        }

    // A par block's class -> the number its site gives `Par.kept` (the
    // unit's count of par blocks, not the file's that ends the class's name),
    // plus 1; 0 for any other class. LowerPar answers the call from it. The
    // reference keeps it on the class declaration (parSite).
    static Map* _parSite;
    static void setParSite(String* cls, u32 site)
        {
        if (_parSite == (Map*)0)
            _parSite = new Map();
        _parSite.set((Hashable*)String.withString(cls), (Object*)Number.with(site + (u32)1));
        }
    static u32 parSite(String* cls)
        {
        if (_parSite == (Map*)0 || cls == (String*)0)
            return (u32)0;
        Number* n = (Number*)_parSite.get((Hashable*)cls);
        return n == (Number*)0 ? (u32)0 : n.asU32();
        }

    // The bit of a callee-saved register in an asm block's clobber mask, or
    // -1: arm64 x19-x28 (0-9) and d8-d15 (10-17, v8-v15 alike); x86-64 rbx
    // (18), r12-r15 (19-22), and Windows' rdi (23), rsi (24) and xmm6-xmm15
    // (25-34), for the parser's clobbers lists and the lowering's warning (#834).
    // As the reference's asmClobberBit.
    static i32 asmClobberBit(String* r)
    {
        String* names = String.withCString("x19 x20 x21 x22 x23 x24 x25 x26 x27 x28 d8 d9 d10 d11 d12 d13 d14 d15 rbx r12 r13 r14 r15 rdi rsi xmm6 xmm7 xmm8 xmm9 xmm10 xmm11 xmm12 xmm13 xmm14 xmm15");
        String* key = r;
        if (r.byteLength() >= (u32)2 && r.byteAt((u32)0) == (u8)'v') {
            key = String.withCString("d");
            key.append(r.substringBytes((u32)1, r.byteLength() - (u32)1));
        }
        Array* all = names.splitOnByte((u8)32);
        for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
            if (((String*)all.get(i)).equals(key))
                return (i32)i;
        return (i32)-1;
    }

    // Strip a collection's ELEMENT annotation: `Array<String>*` -> `Array*`.
    //
    // The ObjC compiler keeps the element type on the type OBJECT and leaves the
    // display name bare, so it prints `Array*`. Types here are strings and have
    // nowhere else to carry it, so it rides in the spelling and comes back off
    // wherever a class is resolved from one — and wherever a type is PRINTED,
    // or the two compilers' dumps would differ on every line mentioning it.
    static String* stripElem(String* t)
        {
        if (t == 0)
            return t;
        u32 lt = (u32)$FFFFFFFF;
        for (u32 i = (u32)0; i < t.byteLength(); i = i + (u32)1)
            if (t.byteAt(i) == (u8)'<')
                {
                lt = i;
                i = t.byteLength();
                }
        if (lt == (u32)$FFFFFFFF)
            return t;
        u32 gt = (u32)$FFFFFFFF;
        for (u32 i = t.byteLength(); i > lt; i = i - (u32)1)
            if (t.byteAt(i - (u32)1) == (u8)'>')
                {
                gt = i - (u32)1;
                i = lt;
                }
        if (gt == (u32)$FFFFFFFF)
            return t;
        String* out = t.substringBytes((u32)0, lt);
        out.append(t.substringBytes(gt + (u32)1, t.byteLength() - gt - (u32)1));
        return out;
        }

    // The ELEMENT (or, in `Map<K,V>`, the VALUE) type, or 0 when the spelling
    // carries none. With two arguments it is the one after the comma — the
    // original's rule, where `Object*` takes the last type argument.
    static String* elemOf(String* t)
        {
        String* inner = argsOf(t);
        if (inner == 0)
            return (String*)0;
        u32 c = topLevelComma(inner);
        if (c == (u32)$FFFFFFFF)
            return inner;
        return inner.substringBytes(c + (u32)1, inner.byteLength() - c - (u32)1);
        }

    // The KEY type — the `K` in `Map<K, V>` — or 0 when only one argument was
    // written. `Map<V>` and `Set<T>` therefore leave their key positions
    // unchecked exactly as before. private:docs/bugs/049.
    static String* keyOf(String* t)
        {
        String* inner = argsOf(t);
        if (inner == 0)
            return (String*)0;
        u32 c = topLevelComma(inner);
        if (c == (u32)$FFFFFFFF)
            return (String*)0;
        return inner.substringBytes((u32)0, c);
        }

    // The text between the OUTERMOST `<` and its matching `>`.
    static String* argsOf(String* t)
        {
        if (t == 0)
            return (String*)0;
        u32 lt = (u32)$FFFFFFFF;
        for (u32 i = (u32)0; i < t.byteLength(); i = i + (u32)1)
            if (t.byteAt(i) == (u8)'<')
                {
                lt = i;
                i = t.byteLength();
                }
        if (lt == (u32)$FFFFFFFF)
            return (String*)0;
        u32 gt = (u32)$FFFFFFFF;
        for (u32 i = t.byteLength(); i > lt; i = i - (u32)1)
            if (t.byteAt(i - (u32)1) == (u8)'>')
                {
                gt = i - (u32)1;
                i = lt;
                }
        if (gt == (u32)$FFFFFFFF)
            return (String*)0;
        return t.substringBytes(lt + (u32)1, gt - lt - (u32)1);
        }

    // Index of the comma separating the two type arguments, or $FFFFFFFF.
    // DEPTH-AWARE: `Map<String, Array<i32>>` has one top-level comma, and a
    // nested `Map<String, Map<u16, Point>>` must not split on the inner one.
    static u32 topLevelComma(String* inner)
        {
        u32 depth = (u32)0;
        for (u32 i = (u32)0; i < inner.byteLength(); i = i + (u32)1)
            {
            u8 c = inner.byteAt(i);
            if (c == (u8)'<')
                depth = depth + (u32)1;
            else if (c == (u8)'>')
                {
                if (depth > (u32)0)
                    depth = depth - (u32)1;
                }
            else if (c == (u8)',' && depth == (u32)0)
                return i;
            }
        return (u32)$FFFFFFFF;
        }

    u16 _kind;

    // Where this node was written. `_line`/`_col` were already here; the FILE
    // was not, so a diagnostic could not name one — every error read
    // `xc-fe: <input>: error: …` whatever file the construct was actually in.
    //
    // An interned ID, not a String: see FileTable. A name retained once per
    // node wraps the runtime's u16 refcount on a large file and frees a live
    // string.
    u32 _fileId;
    String* _name;  // identifier / member / callee / type spelling
    String* _op;    // operator spelling, or a type spelling on a declaration
    String* _extra; // one more string, for the kinds that need three
    // A literal's VALUE, and — on the kinds that have no literal — a small
    // count (call args, a `delete` opcode). 64 bits because the first of those
    // must hold anything `i64`/`u64` can spell; the counts are unaffected.
    i64 _num;
    u32 _flags;
    u32 _src;     // source facts (SRC_*), apart from the flags: see NodeDefs.xc
    Array* _kids; // of Node@
    u32 _line;
    // The wasm PACKAGE a declaration reconstructed from a library interface
    // resolves through: `libX.wasm` -> "X". Its own slot rather than `extra`,
    // which a class already uses for its protocol list — one field, two
    // meanings, is how a class silently lost either its package or its
    // conformances depending on which writer ran last.
    String* _pkg;
    // The slot map an INTERFACE publishes: the root-loop answer, before the
    // protocol loop rewrites a requirement's name to the PROTOCOL slot. A
    // client dispatching on the class itself uses the class slot; publishing
    // the protocol one sent `p.ping()` off the end of the table.
    Map* _islots;
    Map* _isyms;          // ifaceSlots keyed by impl symbol
    u32 _col;
    // Where the STATEMENT this node is began — its first token, which is the
    // position the reference's parser gives a statement node and so the line
    // -g attributes the statement's code to. Kept apart from _line/_col, which
    // diagnostics read and which point elsewhere on some kinds (a declaration
    // at its name). 0 on anything that was not parsed as a statement.
    u32 _stmtFileId;
    u32 _stmtLine;
    u32 _stmtCol;

    // ── What the ANALYSER stamps (M6) ───────────────────────────────────
    // Empty on a tree straight from the parser, which is why the M5 dump can
    // ignore them entirely. `_ty` is the resolved type SPELLING — the oracle
    // prints XTType.displayName, so a spelling is exactly what has to match,
    // and carrying spellings rather than a type graph is a deliberate saving:
    // the analyser only needs structure where it reasons (widening, deref),
    // not to attribute every expression.
    String* _ty;         // resolved type spelling
    String* _sym;        // mangled symbol a call resolved to / a decl defines
    String* _cls;        // the class that owns the resolved method
    i32 _vslot;          // virtual slot, or -1
    bool _autoSuper;     // an `init` that gets `super.init()` injected
    bool _indirect;      // a call through a variable, not to a symbol
    bool _boundCall;     // …and specifically through a bound method
    bool _nilLit;        // an nkInt that was spelled `nil`: a pointer, not a number
    String* _calleeTy;   // …and the callee's signature spelling
    String* _setter;     // a property WRITE: the setter the assignment became…
    String* _setterCls;  // …and the class that declared it
    String* _getter;     // a property READ: the getter it became…
    String* _getterCls;  // …and the class that declared it
    String* _bound;      // `&obj.method`: the method it resolved to…
    String* _boundCls;   // …and the class that owns it
    i32 _boundSlot;      // a bound method's slot, when it goes through a protocol
    String* _boundProto; // …the protocol it belongs to…
    i32 _boundPIdx;      // …and its index within that protocol
    String* _proto;      // the protocol a call dispatches through…
    i32 _protoIdx;       // …and the method's index within it
    Map* _slots;         // methodName -> slot, for a class with a vtable
    Map* _symSlots;      // impl symbol (`<Class>$<mangled>`) -> slot: what a
                         // call reads, since each overload owns its own slot
    Array* _slotSyms;    // slot -> the impl symbol this class puts there ("")
    u32 _vslots;         // the table's width (the program-wide total)
    String* _since;      // since("V") on a member: version that introduced it
    u8 _access;          // public/internal/protected/private on a member (ACC_*, #943)
    bool _readonly;      // `readonly` on a field: written only inside its class (#943)
    String* _opPat;      // `:operator(pattern)` on a method: "<shape> <names…>"
    String* _opPrec;     // `:precedence(...)` on a method: "=op", ">op" or "<op",
                         // ",right" after it; "? <what is wrong>"; 0 when absent
    Node* _alt;          // on an nkBinary / nkUnary: the old reading of the
                         // expression, beside the new one an operator a class
                         // defines gave it (Parser.attachReading); 0 otherwise
    String* _category;   // category/extension marker (see setCategory)
    String* _catHost;    // §4.2: on a METHOD a category added to an
                         // EXTERNAL class — the extended class's name.
                         // Mirrors importedCategoryHost; nil elsewhere.
    bool _usedByNew;     // a class the program instantiates
    bool _hasDealloc;    // a class whose $dealloc its module defines (#1707)
    bool _heapRecv;      // a method reached through a heap receiver…
    bool _stackRecv;     // …and one reached through a stack instance

    void init(void)
        {
        _kind = (u16)0;
        _name = (String*)0;
        _since = (String*)0;
        _opPat = (String*)0;
        _opPrec = (String*)0;
        _alt = (Node*)0;
        _op = (String*)0;
        _extra = (String*)0;
        _num = (i64)0;
        _flags = (u32)0;
        _src = 0;
        _kids = new Array();
        _line = (u32)0;
        _pkg = (String*)0;
        _islots = (Map*)0;
        _isyms = (Map*)0;
        _col = (u32)0;
        _fileId = (u32)0;
        _stmtFileId = (u32)0;
        _stmtLine = (u32)0;
        _stmtCol = (u32)0;
        _ty = (String*)0;
        _sym = (String*)0;
        _cls = (String*)0;
        _vslot = (i32)-1;
        _autoSuper = false;
        _indirect = false;
        _boundCall = false;
        _calleeTy = (String*)0;
        _setter = (String*)0;
        _setterCls = (String*)0;
        _getter = (String*)0;
        _getterCls = (String*)0;
        _bound = (String*)0;
        _boundCls = (String*)0;
        _boundSlot = (i32)-1;
        _boundProto = (String*)0;
        _boundPIdx = (i32)-1;
        _proto = (String*)0;
        _protoIdx = (i32)-1;
        _slots = (Map*)0;
        _symSlots = (Map*)0;
        _slotSyms = (Array*)0;
        _vslots = (u32)0;
        _usedByNew = false;
        _hasDealloc = false;
        _heapRecv = false;
        _stackRecv = false;
        }

    bool autoSuperInit(void)
        {
        return _autoSuper;
        }
    void setAutoSuperInit(void)
        {
        _autoSuper = true;
        }
    // `nil`: an nkInt of value 0 that names the null pointer. The lowering sees
    // the 0; sema refuses it where the context is not a pointer.
    bool nilLit(void)
        {
        return _nilLit;
        }
    void setNilLit(void)
        {
        _nilLit = true;
        }
    bool indirect(void)
        {
        return _indirect;
        }
    bool boundCall(void)
        {
        return _boundCall;
        }
    void setIndirect(bool bound)
        {
        _indirect = true;
        _boundCall = bound;
        }
    // The signature an indirect call goes through. Lowering adjusts each
    // argument to its parameter from it, as a direct call does from the
    // declaration.
    String* calleeTy(void)
        {
        return _calleeTy;
        }
    void setCalleeTy(String* t)
        {
        _calleeTy = t;
        }
    String* setter(void)
        {
        return _setter;
        }
    String* setterCls(void)
        {
        return _setterCls;
        }
    void setSetter(String* m, String* c)
        {
        _setter = m;
        _setterCls = c;
        }
    String* getter(void)
        {
        return _getter;
        }
    String* getterCls(void)
        {
        return _getterCls;
        }
    void setGetter(String* m, String* c)
        {
        _getter = m;
        _getterCls = c;
        }
    String* bound(void)
        {
        return _bound;
        }
    String* boundCls(void)
        {
        return _boundCls;
        }
    void setBound(String* m, String* c)
        {
        _bound = m;
        _boundCls = c;
        }
    i32 boundSlot(void)
        {
        return _boundSlot;
        }
    String* boundProto(void)
        {
        return _boundProto;
        }
    i32 boundPIdx(void)
        {
        return _boundPIdx;
        }
    void setBoundProto(i32 slot, String* p, i32 idx)
        {
        _boundSlot = slot;
        _boundProto = p;
        _boundPIdx = idx;
        }
    String* proto(void)
        {
        return _proto;
        }
    i32 protoIdx(void)
        {
        return _protoIdx;
        }
    void setProto(String* p, i32 idx)
        {
        _proto = p;
        _protoIdx = idx;
        }
    Map* slots(void)
        {
        return _slots;
        }
    u32 vslots(void)
        {
        return _vslots;
        }
    void setSlots(Map* m, u32 total)
        {
        _slots = m;
        _vslots = total;
        }
    Map* symSlots(void)
        {
        return _symSlots;
        }
    void setSymSlots(Map* m)
        {
        _symSlots = m;
        }
    Array* slotSyms(void)
        {
        return _slotSyms;
        }
    void setSlotSyms(Array* a)
        {
        _slotSyms = a;
        }

    // §4.2/§4.3b, on a CLASS in a chain-extended family: the extended class,
    // the owner-anchor symbol (`<Host>$cat$<names>`), method name -> chain
    // slot, and the host's slot COUNT (every family table is sized to it).
    // All nil/zero outside such a family; the impl SYMBOL per slot resolves
    // in the lowering, exactly as vtable slots do. Mirrors
    // categoryChainHost / -Anchor / -MethodSlots on XTClassDeclNode.
    String* _chainHost;
    String* _chainAnchor;
    Map* _chainSlots;
    u32 _chainCount;
    String* chainHost(void)
        {
        return _chainHost;
        }
    String* chainAnchor(void)
        {
        return _chainAnchor;
        }
    Map* chainSlots(void)
        {
        return _chainSlots;
        }
    u32 chainCount(void)
        {
        return _chainCount;
        }
    void setChain(String* host, String* anchor, Map* slots, u32 count)
        {
        _chainHost = host;
        _chainAnchor = anchor;
        _chainSlots = slots;
        _chainCount = count;
        }
    bool usedByNew(void)
        {
        return _usedByNew;
        }
    // A class whose module defines its $dealloc, written or generated: the
    // interface says so, and an importer references that one (#1707).
    bool hasDealloc(void)
        {
        return _hasDealloc;
        }
    void setHasDealloc(void)
        {
        _hasDealloc = true;
        }
    bool heapRecv(void)
        {
        return _heapRecv;
        }
    bool stackRecv(void)
        {
        return _stackRecv;
        }
    // Category / extension marker on a ClassDecl. "" is an extension `()`; a
    // name is a category `(Name)`; 0 means an ordinary class. Deliberately NOT
    // printed by the AST dump — the reference does not print it either, so a
    // category file dumps identically in both compilers.
    // private:docs/Design/separate-compilation.md 4.
    String* category(void)
        {
        return _category;
        }
    void setCategory(String* c)
        {
        _category = c;
        }
    bool isCategory(void)
        {
        return _category != (String*)0;
        }
    String* importedCatHost(void)
        {
        return _catHost;
        }
    void setImportedCatHost(String* h)
        {
        _catHost = h;
        }

    void setUsedByNew(void)
        {
        _usedByNew = true;
        }
    void setHeapRecv(void)
        {
        _heapRecv = true;
        }
    void setStackRecv(void)
        {
        _stackRecv = true;
        }

    String* ty(void)
        {
        return _ty;
        }
    String* sym(void)
        {
        return _sym;
        }
    String* cls(void)
        {
        return _cls;
        }
    i32 vslot(void)
        {
        return _vslot;
        }
    void setTy(String* t)
        {
        _ty = t;
        }
    void setSym(String* s)
        {
        _sym = s;
        }
    void setCls(String* c)
        {
        _cls = c;
        }
    void setVslot(i32 v)
        {
        _vslot = v;
        }

    static Node* with(u16 kind)
        {
        Node* n = new Node();
        n._kind = kind;
        return n;
        }

    static Node* withName(u16 kind, String* name)
        {
        Node* n = Node.with(kind);
        n._name = name;
        return n;
        }

    u16 kind(void)
        {
        return _kind;
        }
    String* file(void)
        {
        return FileTable.name(_fileId);
        }
    u32 fileId(void)
        {
        return _fileId;
        }
    void setPos(u32 fileId, u32 l, u32 c)
        {
        _fileId = fileId;
        _line = l;
        _col = c;
        }
    void setStmtPos(u32 fileId, u32 l, u32 c)
        {
        _stmtFileId = fileId;
        _stmtLine = l;
        _stmtCol = c;
        }
    u32 stmtFileId(void)
        {
        return _stmtFileId;
        }
    u32 stmtLine(void)
        {
        return _stmtLine;
        }
    u32 stmtCol(void)
        {
        return _stmtCol;
        }
    String* stmtFile(void)
        {
        return FileTable.name(_stmtFileId);
        }
    String* name(void)
        {
        return _name;
        }
    String* op(void)
        {
        return _op;
        }
    String* extra(void)
        {
        return _extra;
        }
    i64 num(void)
        {
        return _num;
        }
    u32 flags(void)
        {
        return _flags;
        }
    // Take a tree apart once nothing reads it (#1989): every node's children
    // and its old reading go, so a node something still holds (a table of
    // class declarations, say) keeps only itself and not the tree under it.
    // Without this the whole tree of a large program stayed alive through
    // code generation and assembly. Iterative: a long chain (an else-if
    // ladder) would be a deep recursion.
    static void dismantle(Node* root)
        {
        if (root == (Node*)0)
            return;
        Array* work = new Array();
        work.add((Object*)root);
        while (work.count() > (u32)0)
            {
            Node* n = (Node*)work.get(work.count() - (u32)1);
            work.removeAt(work.count() - (u32)1);
            if (n._kids != (Array*)0)
                {
                for (u32 i = (u32)0; i < n._kids.count(); i = i + (u32)1)
                    if (n._kids.get(i) != (Object*)0)
                        work.add(n._kids.get(i));
                n._kids = new Array();
                }
            if (n._alt != (Node*)0)
                {
                work.add((Object*)n._alt);
                n._alt = (Node*)0;
                }
            }
        }

    Array* kids(void)
        {
        return _kids;
        }
    u32 line(void)
        {
        return _line;
        }
    u32 col(void)
        {
        return _col;
        }

    void setName(String* s)
        {
        _name = s;
        }
    void setOp(String* s)
        {
        _op = s;
        }
    void setExtra(String* s)
        {
        _extra = s;
        }
    Map* ifaceSlots(void)
        {
        return _islots;
        }
    void setIfaceSlots(Map* m)
        {
        _islots = m;
        }
    // The same snapshot keyed by impl symbol (`<Class>$<mangled>`), which
    // tells overloads of one name apart.
    Map* ifaceSymSlots(void)
        {
        return _isyms;
        }
    void setIfaceSymSlots(Map* m)
        {
        _isyms = m;
        }
    String* pkg(void)
        {
        return _pkg;
        }
    void setPkg(String* s)
        {
        _pkg = s;
        }
    String* since(void)
        {
        return _since;
        }
    u8 access(void)
        {
        return _access;
        }
    void setAccess(u8 a)
        {
        _access = a;
        }
    bool isReadonly(void)
        {
        return _readonly;
        }
    void setReadonly(bool b)
        {
        _readonly = b;
        }
    // `:operator(pattern)`: "_+_ self o" — the shape, `_` for each operand,
    // then the operand names in pattern order. 0 when not an operator.
    String* opPat(void)
        {
        return _opPat;
        }
    void setOpPat(String* p)
        {
        _opPat = p;
        }
    // `:precedence(...)`: its spec, or "? <what is wrong>"; 0 when absent.
    String* opPrec(void)
        {
        return _opPrec;
        }
    void setOpPrec(String* p)
        {
        _opPrec = p;
        }
    // The old reading of an expression read two ways, hung on the new one
    // where the two differ: an operator a class defines whose characters also
    // read the old way (`a**b`). Sema chooses, and clears it.
    Node* alt(void)
        {
        return _alt;
        }
    void setAlt(Node* a)
        {
        _alt = a;
        }
    // The shape alone: "_+_". 0 when not an operator, or for a pattern the
    // parser could not take (opFault).
    String* opShape(void)
        {
        if (_opPat == 0 || _opPat.byteAt((u32)0) == (u8)'?')
            return (String*)0;
        for (u32 i = (u32)0; i < _opPat.byteLength(); i = i + (u32)1)
            if (_opPat.byteAt(i) == (u8)' ')
                return _opPat.substringBytes((u32)0, i);
        return _opPat;
        }
    // A pattern the parser could not take: what is wrong with it, or 0.
    String* opFault(void)
        {
        if (_opPat == 0 || _opPat.byteLength() < (u32)2 || _opPat.byteAt((u32)0) != (u8)'?')
            return (String*)0;
        return _opPat.substringBytes((u32)2, _opPat.byteLength() - (u32)2);
        }
    // The operand names, in pattern order.
    Array* opNames(void)
        {
        Array* out = new Array();
        if (_opPat == 0)
            return out;
        Array* parts = _opPat.splitOnByte((u8)' ');
        for (u32 i = (u32)1; i < parts.count(); i = i + (u32)1)
            out.add(parts.get(i));
        return out;
        }

    // Does `s` spell `lit` exactly?
    static bool _shapeIs(String* s, string lit)
        {
        u8* b = (u8*)lit;
        u32 i = 0;
        while (b[i] != (u8)0)
            {
            if (i >= s.byteLength() || s.byteAt(i) != b[i])
                return false;
            i++;
            }
        return i == s.byteLength();
        }

    // ── Operator shapes (Parser.xc, "Operators a class defines") ──
    // An infix shape (`_**_`), not a prefix one (`√_`).
    static bool shapeIsInfix(String* shape)
        {
        u32 n = shape.byteLength();
        return n >= 3 && shape.byteAt(0) == (u8)'_' && shape.byteAt(n - 1) == (u8)'_';
        }

    // A bracket shape (`|_|`, `⌊_⌋`): the operand between two brackets.
    static bool shapeIsBracket(String* shape)
        {
        u32 n = shape.byteLength();
        return n >= 3 && shape.byteAt(0) != (u8)'_' && shape.byteAt(n - 1) != (u8)'_'
            && shape.indexOfByte((u8)'_') != String.notFound();
        }

    // A shape as a reader writes it: `|x|` for `|_|`, `**` for `_**_`.
    static String* shapeSpelling(String* shape)
        {
        if (!Node.shapeIsBracket(shape))
            return Node.shapeCore(shape);
        String* out = String.withCString("");
        for (u32 i = 0; i < shape.byteLength(); i++) : serial
            out.appendByte(shape.byteAt(i) == (u8)'_' ? (u8)'x' : shape.byteAt(i));
        return out;
        }

    // The characters of a shape: `**` of `_**_`, `√` of `√_`.
    static String* shapeCore(String* shape)
        {
        u32 n = shape.byteLength();
        if (Node.shapeIsInfix(shape)) return shape.substringBytes(1, n - 2);
        if (n >= 2 && shape.byteAt(n - 1) == (u8)'_') return shape.substringBytes(0, n - 1);
        return shape;
        }

    // Is the shape one a class defines of its own, not a built-in operator,
    // an index or a compound assignment?
    static bool isUserShape(String* shape)
        {
        if (shape == 0 || shape.byteLength() == 0) return false;
        if (shape.byteLength() > 1 && shape.byteAt(0) == (u8)'_' && shape.byteAt(1) == (u8)'[') return false;
        String* c = Node.shapeCore(shape);
        if (Node.shapeIsInfix(shape))
            return !(Node._shapeIs(c, "+") || Node._shapeIs(c, "-") || Node._shapeIs(c, "*") || Node._shapeIs(c, "/")
                     || Node._shapeIs(c, "%") || Node._shapeIs(c, "&") || Node._shapeIs(c, "|") || Node._shapeIs(c, "^")
                     || Node._shapeIs(c, "<<") || Node._shapeIs(c, ">>") || Node._shapeIs(c, "<:") || Node._shapeIs(c, ":>")
                     || Node._shapeIs(c, "<") || Node._shapeIs(c, "<=") || Node._shapeIs(c, ">") || Node._shapeIs(c, ">=")
                     || Node._shapeIs(c, "+=") || Node._shapeIs(c, "-=") || Node._shapeIs(c, "*=") || Node._shapeIs(c, "/=")
                     || Node._shapeIs(c, "%=") || Node._shapeIs(c, "&=") || Node._shapeIs(c, "|=") || Node._shapeIs(c, "^=")
                     || Node._shapeIs(c, "<<=") || Node._shapeIs(c, ">>=") || Node._shapeIs(c, "<:=") || Node._shapeIs(c, ":>="));
        return !(Node._shapeIs(c, "-") || Node._shapeIs(c, "+") || Node._shapeIs(c, "~") || Node._shapeIs(c, "!"));
        }

    // The call an overloaded operator node became (NF_OPCALL), hung past its
    // operands: a binary's third kid, a prefix operator's second, a
    // subscript's or slice's last, an assignment's third, a method call's
    // after its arguments, a cast's second. 0 for any other node.
    static Node* opCallOf(Node* n)
        {
        if (n == 0 || !n.hasFlag((u32)NF_OPCALL))
            return (Node*)0;
        u16 k = n.kind();
        u32 c = n.kidCount();
        if (k == (u16)nkBinary && c > 2)
            return n.kid(2);
        if (k == (u16)nkUnary && c > 1)
            return n.kid(1);
        if ((k == (u16)nkSubscript || k == (u16)nkSlice) && c > 1)
            return n.kid(c - 1);
        if (k == (u16)nkAssign && c > 2)
            return n.kid(2);
        // A tensor expression's Math call (past the receiver and arguments)
        // or cast (past the operand): its kernel's call.
        if (k == (u16)nkMethodCall && c > (u32)n.num() + (u32)1)
            return n.kid((u32)n.num() + (u32)1);
        if (k == (u16)nkCast && c > 1)
            return n.kid(1);
        return (Node*)0;
        }
    // On an assignment: the operands an operator reads twice, evaluated once
    // and first. They hang past the target, the value and any call.
    u32 opSharedFrom(void)
        {
        return hasFlag((u32)NF_OPCALL) ? 3 : 2;
        }
    u32 opSharedCount(void)
        {
        if (_kind != (u16)nkAssign || kidCount() <= opSharedFrom())
            return 0;
        return kidCount() - opSharedFrom();
        }
    void setSince(String* s)
        {
        _since = s;
        }
    void setNum(i64 v)
        {
        _num = v;
        }
    void setFlags(u32 f)
        {
        _flags = f;
        }
    void addFlag(u32 f)
        {
        _flags = _flags | f;
        }
    bool hasFlag(u32 f)
        {
        return (_flags & f) != (u32)0;
        }
    u32 src(void)
        {
        return _src;
        }
    void addSrc(u32 f)
        {
        _src = _src | f;
        }
    bool hasSrc(u32 f)
        {
        return (_src & f) != 0;
        }
    void setAt(u32 line, u32 col)
        {
        _line = line;
        _col = col;
        }

    // A null child is DROPPED rather than stored: an optional clause that is
    // absent must not become a hole the dumper has to describe.
    void add(Node* kid)
        {
        if (kid == 0)
            return;
        _kids.add((Object*)kid);
        }

    // Replace a child in place — sema rewrites `a.p += x` into `a.p = a.p + x`,
    // which means swapping the right-hand side for a synthesised binary.
    void setKid(u32 i, Node* n)
        {
        _kids.set(i, (Object*)n);
        }

    // Drop a child. Sema uses it to remove a category/extension node once its
    // members have been merged into the class: the part is spent, and leaving
    // it in the program would dump a second ClassDecl and lower its methods a
    // second time.
    void dropKid(u32 i)
        {
        if (i < _kids.count())
            _kids.removeAt(i);
        }

    // Insert a child at a position. The iface importer PREPENDS a module's
    // reconstructed declarations, as the reference driver does — imported
    // decls go in FRONT of the program's own.
    void insertKid(u32 i, Node* n)
        {
        if (n == 0)
            return;
        if (i > _kids.count())
            i = _kids.count();
        _kids.insert(i, (Object*)n);
        }

    // Insert BEFORE the first method. A class node keeps ivars and methods in
    // ONE child list, ivars first — the reference keeps two lists, so appending
    // an extension's ivar there lands it correctly while appending here would
    // put it after the methods and reorder the dump.
    void addIvarBeforeMethods(Node* iv)
        {
        u32 at = _kids.count();
        for (u32 i = (u32)0; i < _kids.count(); i = i + (u32)1)
            {
            if (((Node*)_kids.get(i)).kind() == (u16)nkMethodDecl)
                {
                at = i;
                break;
                }
            }
        _kids.insert(at, (Object*)iv);
        }

    Node* kid(u32 i)
        {
        if (i >= _kids.count())
            return (Node*)0;
        return (Node*)_kids.get(i);
        }

    u32 kidCount(void)
        {
        return _kids.count();
        }

    // A copy of the tree from here down: every field, the kids copied in
    // turn. --par-style=auto builds a lifted loop's block from a copy of the
    // loop as parsed, which stays the fallback (#338).
    Node* deepCopy(void)
        {
        Node* n = new Node();
        n._kind = _kind;
        n._fileId = _fileId;
        n._name = _name;
        n._op = _op;
        n._extra = _extra;
        n._num = _num;
        n._flags = _flags;
        n._src = _src;
        n._line = _line;
        n._col = _col;
        n._pkg = _pkg;
        n._islots = _islots;
        n._isyms = _isyms;
        n._stmtFileId = _stmtFileId;
        n._stmtLine = _stmtLine;
        n._stmtCol = _stmtCol;
        n._ty = _ty;
        n._sym = _sym;
        n._cls = _cls;
        n._vslot = _vslot;
        n._autoSuper = _autoSuper;
        n._indirect = _indirect;
        n._boundCall = _boundCall;
        n._nilLit = _nilLit;
        n._calleeTy = _calleeTy;
        n._setter = _setter;
        n._setterCls = _setterCls;
        n._getter = _getter;
        n._getterCls = _getterCls;
        n._bound = _bound;
        n._boundCls = _boundCls;
        n._boundSlot = _boundSlot;
        n._boundProto = _boundProto;
        n._boundPIdx = _boundPIdx;
        n._proto = _proto;
        n._protoIdx = _protoIdx;
        n._slots = _slots;
        n._symSlots = _symSlots;
        n._slotSyms = _slotSyms;
        n._vslots = _vslots;
        n._since = _since;
        n._access = _access;
        n._readonly = _readonly;
        n._category = _category;
        n._catHost = _catHost;
        n._usedByNew = _usedByNew;
        n._hasDealloc = _hasDealloc;
        n._heapRecv = _heapRecv;
        n._stackRecv = _stackRecv;
        n._opPat = _opPat;
        n._opPrec = _opPrec;
        if (_alt != 0)
            n._alt = _alt.deepCopy();
        for (u32 i = 0; i < _kids.count(); i++) : serial
            n._kids.add((Object*)((Node*)_kids.get(i)).deepCopy());
        return n;
        }

    // Become `o`: every field takes o's value, its kids array included (shared,
    // not copied). Sema keeps the old reading of an expression this way, in
    // the place the parse put the new one.
    void adoptReading(Node* o)
        {
        _kind = o._kind;
        _fileId = o._fileId;
        _name = o._name;
        _op = o._op;
        _extra = o._extra;
        _num = o._num;
        _flags = o._flags;
        _src = o._src;
        _line = o._line;
        _col = o._col;
        _pkg = o._pkg;
        _islots = o._islots;
        _isyms = o._isyms;
        _stmtFileId = o._stmtFileId;
        _stmtLine = o._stmtLine;
        _stmtCol = o._stmtCol;
        _ty = o._ty;
        _sym = o._sym;
        _cls = o._cls;
        _vslot = o._vslot;
        _autoSuper = o._autoSuper;
        _indirect = o._indirect;
        _boundCall = o._boundCall;
        _nilLit = o._nilLit;
        _calleeTy = o._calleeTy;
        _setter = o._setter;
        _setterCls = o._setterCls;
        _getter = o._getter;
        _getterCls = o._getterCls;
        _bound = o._bound;
        _boundCls = o._boundCls;
        _boundSlot = o._boundSlot;
        _boundProto = o._boundProto;
        _boundPIdx = o._boundPIdx;
        _proto = o._proto;
        _protoIdx = o._protoIdx;
        _slots = o._slots;
        _symSlots = o._symSlots;
        _slotSyms = o._slotSyms;
        _vslots = o._vslots;
        _since = o._since;
        _access = o._access;
        _readonly = o._readonly;
        _category = o._category;
        _catHost = o._catHost;
        _usedByNew = o._usedByNew;
        _hasDealloc = o._hasDealloc;
        _heapRecv = o._heapRecv;
        _stackRecv = o._stackRecv;
        _opPat = o._opPat;
        _opPrec = o._opPrec;
        _alt = o._alt;
        _chainHost = o._chainHost;
        _chainAnchor = o._chainAnchor;
        _chainSlots = o._chainSlots;
        _chainCount = o._chainCount;
        _kids = o._kids;
        }

    // This node made into a bare name of `kind`, with no kids: what `self.f`
    // in a lifted loop's copy becomes (Parser.pfwSelfIvar).
    void becomeNamed(u16 kind, String* name)
        {
        _kind = kind;
        _name = name;
        _op = (String*)0;
        _extra = (String*)0;
        _num = 0;
        _flags = 0;
        _src = 0;
        _kids = new Array();
        }
    }
