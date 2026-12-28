// LowerBase.xc — the analysed AST becomes IR: the lowering's state and the AST.
// =================================================================
//
// self-hosting M6b. The port of XTIRLowering (13,425 lines, the largest file
// in the tree). This is the first slice: whole functions, but only the
// straight-line shapes — parameters, locals, integer arithmetic, casts,
// calls, globals, return. Control flow (the phi placement at joins and loop
// headers) is the next slice and is where the real complexity is.
//
// The oracle is `xtc-fe` itself — its ordinary output IS this text — so
// `selfhost/tools/ir-diff.sh` needs no new dump mode on the original.
//
// Two invariants worth stating because everything else follows from them:
//
//   * EVERY value carries its AST type spelling alongside its IR type, and a
//     value only ever changes type through `coerce`. The original threads
//     XTType through the same places; carrying the spelling is the same
//     shortcut the parser and analyser ports took.
//   * The memory token is a single-threaded chain. Every instruction that
//     touches memory consumes `_mem` and produces the next one, and the
//     Return names the last. Losing the chain does not fail loudly — it
//     produces IR that reads correctly and orders wrongly.

#import "Foundation.xc"
#import <Node>
#import "NodeDefs.xc"
#import <Types>
#import <Vtable>
#import <Ir>
#import "IrDefs.xc"
#import <FloatEncoding>
#import <ParSpirv>
#import <NameList>
#import "ParSpirvDefs.xc"
#import <ParWgsl>
#import <Overload>
#import "Process.xc"
#import <OptBase>
#import <Opt>
#import "OptDefs.xc"
#import <IrParse>

// What the lowering knows about one class: where its instance keeps things,
// which slot each method dispatches through, and the shape a pointer to it has.
// Built once per class, parent first, because a subclass's ivars sit after the
// parent's and its vtable inherits the parent's slot numbering.
class ClassInfo
    {
    String* _name;
    ClassInfo* _parent;
    Node* _decl;
    u32 _classId;
    bool _needsVtable;
    String* _agg;     // `Agg(N)` — the instance layout
    String* _selfPtr; // `Ptr(Agg(N), unbanked)` — what a reference is
    u32 _instSize;
    u32 _instAlign;      // the alignment an instance held by value gets
    Map* _ivarIndex;     // ivar name -> its FIELD index in the instance
    Map* _ivarType;      // ivar name -> its declared type spelling
    Map* _methodSlot;    // method name -> its vtable slot
    Map* _symSlot;       // impl symbol -> its vtable slot: what a call reads,
                         // since each overload of a name owns its own slot
    Map* _methodMangled; // method name -> the symbol suffix it compiles to
    Array* _vtblEntries; // slot -> the symbol that fills it ("" = none)
    Map* _catSlot;       // §4.2: method name -> its CHAIN slot
    String* _catAnchor;  // §4.3b: the owner-anchor symbol, or nil

    void init(void)
        {
        _classId = (u32)0;
        _needsVtable = false;
        _instSize = (u32)0;
        _instAlign = (u32)1;
        _ivarIndex = new Map();
        _ivarType = new Map();
        _methodSlot = new Map();
        _symSlot = new Map();
        _methodMangled = new Map();
        _vtblEntries = new Array();
        }

    String* name(void)
        {
        return _name;
        }
    ClassInfo* parent(void)
        {
        return _parent;
        }
    Node* decl(void)
        {
        return _decl;
        }
    u32 classId(void)
        {
        return _classId;
        }
    bool needsVtable(void)
        {
        return _needsVtable;
        }
    String* agg(void)
        {
        return _agg;
        }
    String* selfPtr(void)
        {
        return _selfPtr;
        }
    u32 instSize(void)
        {
        return _instSize;
        }
    u32 instAlign(void)
        {
        return _instAlign;
        }
    Map* ivarIndex(void)
        {
        return _ivarIndex;
        }
    Map* ivarType(void)
        {
        return _ivarType;
        }
    Map* methodSlot(void)
        {
        return _methodSlot;
        }
    Map* symSlot(void)
        {
        return _symSlot;
        }
    Map* methodMangled(void)
        {
        return _methodMangled;
        }
    Array* vtblEntries(void)
        {
        return _vtblEntries;
        }
    Map* catSlot(void)
        {
        return _catSlot;
        }
    String* catAnchor(void)
        {
        return _catAnchor;
        }
    void setCat(Map* slots, String* anchor)
        {
        _catSlot = slots;
        _catAnchor = anchor;
        }

    void setName(String* n)
        {
        _name = n;
        }
    void setParent(ClassInfo* p)
        {
        _parent = p;
        }
    void setDecl(Node* d)
        {
        _decl = d;
        }
    void setClassId(u32 v)
        {
        _classId = v;
        }
    void setNeedsVtable(bool v)
        {
        _needsVtable = v;
        }
    void setAgg(String* a, String* p)
        {
        _agg = a;
        _selfPtr = p;
        }
    void setInstSize(u32 v)
        {
        _instSize = v;
        }
    void setInstAlign(u32 v)
        {
        _instAlign = v;
        }
    }

    // One shadowed binding's saved state (the reference's shadow-save entry):
    // everything the name-keyed tables held for `name` at the moment a nested
    // declaration rebound it, restored verbatim when the shadowing scope pops.
    // Object* fields hold the map entries (0 = the table had none); the bools
    // are the membership lists.
    class ShadowSave
    {
    String* _name;
    Object* _local;        // _locals value
    Object* _localTy;      // _localTypes spelling
    bool _strong;          // in _strongLocals
    bool _weakPinned;      // in _weakLocals
    Object* _strongArr;    // _strongArray entry
    Object* _weakArr;      // _weakArray entry
    Object* _strongStruct; // _strongStruct entry
    Object* _pins;         // _pins entry
    Object* _pinAst;       // _pinAst entry
    Object* _strongPin;    // _strongPins entry (bug 584)
    Object* _heapLen;      // _heapArrayLen entry
    Object* _arrElem;      // _arrayElem entry
    Object* _vclass;       // _valueClass entry (#893)
    Object* _staticName;   // _staticLocalName entry: a static local's global (#1604)
    Object* _globalTy;     // _globals entry, which a static local overwrites (#1604)

    void init(void)
        {
        _name = (String*)0;
        _local = (Object*)0;
        _localTy = (Object*)0;
        _strong = false;
        _weakPinned = false;
        _strongArr = (Object*)0;
        _weakArr = (Object*)0;
        _strongStruct = (Object*)0;
        _pins = (Object*)0;
        _pinAst = (Object*)0;
        _strongPin = (Object*)0;
        _heapLen = (Object*)0;
        _arrElem = (Object*)0;
        _vclass = (Object*)0;
        }
    String* name(void)
        {
        return _name;
        }
    void setName(String* n)
        {
        _name = n;
        }
    Object* local(void)
        {
        return _local;
        }
    void setLocal(Object* v)
        {
        _local = v;
        }
    Object* localTy(void)
        {
        return _localTy;
        }
    void setLocalTy(Object* v)
        {
        _localTy = v;
        }
    bool strong(void)
        {
        return _strong;
        }
    void setStrong(bool v)
        {
        _strong = v;
        }
    bool weakPinned(void)
        {
        return _weakPinned;
        }
    void setWeakPinned(bool v)
        {
        _weakPinned = v;
        }
    Object* strongArr(void)
        {
        return _strongArr;
        }
    void setStrongArr(Object* v)
        {
        _strongArr = v;
        }
    Object* weakArr(void)
        {
        return _weakArr;
        }
    void setWeakArr(Object* v)
        {
        _weakArr = v;
        }
    Object* strongStruct(void)
        {
        return _strongStruct;
        }
    void setStrongStruct(Object* v)
        {
        _strongStruct = v;
        }
    Object* pins(void)
        {
        return _pins;
        }
    void setPins(Object* v)
        {
        _pins = v;
        }
    Object* pinAst(void)
        {
        return _pinAst;
        }
    void setPinAst(Object* v)
        {
        _pinAst = v;
        }
    Object* strongPin(void)
        {
        return _strongPin;
        }
    void setStrongPin(Object* v)
        {
        _strongPin = v;
        }
    Object* heapLen(void)
        {
        return _heapLen;
        }
    void setHeapLen(Object* v)
        {
        _heapLen = v;
        }
    Object* arrElem(void)
        {
        return _arrElem;
        }
    void setArrElem(Object* v)
        {
        _arrElem = v;
        }
    Object* vclass(void)
        {
        return _vclass;
        }
    void setVclass(Object* v)
        {
        _vclass = v;
        }
    Object* staticName(void)
        {
        return _staticName;
        }
    void setStaticName(Object* v)
        {
        _staticName = v;
        }
    Object* globalTy(void)
        {
        return _globalTy;
        }
    void setGlobalTy(Object* v)
        {
        _globalTy = v;
        }
    }

    // A `par` buffer index as k*i + c in the work item's index i (affine), or
    // not one (an index computed from data).
    class ParIdx
    {
    bool affine;
    i64 k;
    i64 c;
    i64 slot;   // the symbolic form's captured integer (a field of the block's object), or -1
    i64 m;
    i64 slot2;  // a second one, valid when m2 != 0 (the two in field order)
    i64 m2;
    static ParIdx* of(bool a, i64 k0, i64 c0)
        {
        ParIdx* x = new ParIdx();
        x.affine = a;
        x.k = k0;
        x.c = c0;
        x.slot = (i64)-1;
        x.m = (i64)0;
        x.slot2 = (i64)0;
        x.m2 = (i64)0;
        return x;
        }
    // The same symbolic terms: the two indexes differ by a constant only.
    static bool sameTerms(ParIdx* a, ParIdx* b)
        {
        bool first = (a.slot < (i64)0 && b.slot < (i64)0) || (a.slot == b.slot && a.m == b.m);
        bool second = (a.m2 == (i64)0 && b.m2 == (i64)0) || (a.slot2 == b.slot2 && a.m2 == b.m2);
        return first && second;
        }
    static ParIdx* sym(bool a, i64 k0, i64 c0, i64 s, i64 m0)
        {
        ParIdx* x = ParIdx.of(a, k0, c0);
        x.slot = m0 == (i64)0 ? (i64)-1 : s;
        x.m = m0;
        return x;
        }
    }

    class Lower
    {
    // The target's pointer width, as the FRONT END sees it — 3 on the banked
    // 6502 ([addr-lo, addr-hi, bank]), 8 on a 64-bit host, 4 on m68k/arm9. It
    // is the width every SIZE is summed from: struct offsets, array strides,
    // the vtable slot, a weak slot's two hidden link words. The IR type of a
    // pointer carries no width at all, so this is the only place it is known,
    // and a value that disagrees with the backend's own reads as a loop
    // miscompile rather than a layout error (private:docs/Design/type-width-invariant.md).
    u32 _ptrW;
    u32 _cntW;
    u32 _fieldCap; // struct FIELD alignment cap (blewit #5): 8 register targets, 2 m68k, 1 xt6502
    u32 _tailCap;  // sizeof tail-rounding cap: 2 m68k, 8 everywhere else (xt6502 keeps pow2 tail)
    // Runtime-ancestry vtables: entry 0 is the PARENT class's vtable, and the
    // class downcast walks the chain — so a subclass defined in ANOTHER module
    // is still recognised as its base. ON for the backends that link separate
    // shared objects (arm64/x86_64/win64/arm9), OFF for xt6502 and m68k, which
    // keep the compile-time-subtree downcast and a parent-free vtable.
    bool _vtAncestry;
    bool _compactObjects;   // the target row's compact-objects field
    // Conformance itable: each class carries a (protoId, &table) list so a
    // runtime `(P@ ?)obj` downcast can search the protocol ids. It reserves a
    // vtable entry in EVERY class — a search site has to find it at the same
    // offset whatever the receiver turns out to be.
    bool _vtItable;
    // Itable DISPATCH: a protocol-bound call goes through the object's itable
    // (protocol id + the requirement's index in the protocol's own
    // declaration) rather than a program-global vtable slot. ON for arm9, the
    // one target that can be linked as several modules, where a
    // program-global slot number is unachievable — nobody is there to hand it
    // out. Everywhere else the flat slot is the faster answer.
    bool _itableDispatch;
    IRLayout* _pendingCatLay; // §4.2 clay, emitted between play and vt (task #36)
    IRSymbol* _pendingCatSym; // …and the $cat symbol rides with it
    // Native va_list target (arm9): a variadic callee reads its tail from the
    // AAPCS register save area, so the tail is C default-promoted and passed
    // as real arguments instead of packed into `__xtc_va_buf`. That is what
    // lets an xtc `printf` hand a REAL va_list on to libc.
    bool _nativeVarargs;
    // How C passes a _Float16 or __bf16 (TargetRow.cPackCarrier): "F32", "U32",
    // or "" where its C has neither type and a pack keeps xc's convention.
    String* _cPackCarrier;
    // The function being lowered returns a pack by C's convention.
    bool _fnCPackRet;
    // Race-free static-init once (private:docs/Design/threading.md §9.5). -1 = decide
    // per module, 0/1 = forced by -f[no-]thread-safe-arc. Mirrors
    // XTIRLowering's sThreadSafeStatics; the two lowerings must agree
    // instruction for instruction.
    i32 _tssMode;
    // -fbounds-check: every subscript is checked against its allocation's own
    // header before the address is used. Off by default; an ordinary build emits
    // none of this and links none of the runtime.
    bool _boundsCheck;
    // -fcheck-freed (#2000): a use of an object (a method call on it, a field
    // through it, a retain or a release) is checked against the runtime's
    // freed mark first, and main turns the runtime's quarantine on.
    bool _checkFreed;
    Node* _cfStmt;      // the statement being lowered: a retain's or release's site
    // -fcheck-freed's temporary slots (#2000): each pending owned temporary is
    // kept in a frame slot of its own, which its releases read and then
    // poison. The slots are poisoned at entry, after the prologue's last
    // instruction: the block, the index and the memory token there.
    Map* _cfSlot;          // owned temp's value seq -> its slot (IRPinned)
    Array* _cfSlots;       // every slot this function made, in order
    IRBlock* _cfEntryBlk;  // 0: this function keeps no slots
    IRFunc* _cfFn;         // the function they belong to (a trampoline made meanwhile has none)
    bool _cfNoSlot;        // a temporary noted now gets no slot (a for-in element, released at once)
    u32 _cfEntryAt;
    IRValue* _cfEntryMem;
    bool _closedWorld;  // calls nothing overrides are direct (closedDirect, #1565)
    Map* _closedMemo;   // "<class>|<slot>" -> whether closedDirect holds
    // Library effect summaries (#1589): an imported function's symbol -> the
    // marker its library defines while the function stays pure, and the
    // markers a par block here relied on (each referenced at load, so a
    // library rebuilt with that function impure is refused).
    Map* _pureImports;
    Map* _pureUsed;
    String* _pureTag;   // names this module's load-time reference function
    // Own-index writers (#1774): an imported function's symbol -> the marker
    // its library defines while the function writes through its pointer
    // arguments only at the element its index argument names, and the pairs
    // (pointer argument, index argument) it does so for, flat. The pairs
    // this module's functions have (empty: none), as asked, and whether the
    // block being checked is one the compiler lifted by itself.
    Map* _ownIdxImports;
    Map* _ownIdxSums;
    Map* _ownIdxMemo;
    Map* _ownIdxPure;
    Map* _ownIdxLits;
    bool _parDepAuto;
    Node* _vtSite;          // the position a vtable check names (#34): set before each dispatch
    bool _uncheckedFn;      // a function the compiler wrote: no checks (#1077)
    u32 _dispVa;            // a dispatch to a variadic method: where its tail starts (receiver
    bool _dispThrows;       // a dispatch to a `throws` method: check the error channel after it (#1045)
                            // counted), or 0 — set before each dispatch (#664)
    Map* _symSeen;          // symbolExists: the names of _m's symbols seen so far
    IRModule* _symSeenM;
    u32 _symSeenN;
    bool _tupleWanted;    // lowerTupleAssign: the method call it lowers returns several values
    String* _tupleIrRet;  // …and that call's aggregate IR type, while it is emitted
    Array* _tupleParts;   // …and its return types, one per value
    Array* _tupleSrcParts; // lowerTupleSource: the return types of the call it lowered
    // -g: stamp each statement's source location on the instructions lowered
    // for it (through IRDbg's current location), for the back end's line
    // tables. Off, no instruction carries a location and the IR text is
    // unchanged.
    bool _debugInfo;
    bool _largeData;  // x86-64 Linux: a global array may pass 4 GB (#646)
    bool _dbgPin;           // -g pins each plain local in a slot for the debugger; IR Propose's report keeps lines but not that
    bool _threadSafeStatics;
    // The state this unit shares with another image (#1696): bound to a
    // library's copy, or exported for others to bind to. A class whose
    // static-init guard is among it takes the threaded protocol whatever this
    // unit does with threads, as the other images do: the single-threaded one
    // marks a run class 1, which the threaded one reads as "in flight".
    Set* _sharedStatics;
    void setSharedStatics(Set* s)
        {
        _sharedStatics = s;
        }
    // Classes whose name function the driver generated (`_xtc_cname_<C>`,
    // runtime class names): class name -> itself. Their itable carries the
    // name pair (buildItable).
    Map* _cnameClasses;
    // callee symbol -> "file:line:col" of its first direct call. A linker or
    // assembler that finds the symbol undefined names the call with it.
    Map* _callSites;
    // Globals whose initialiser could not constant-fold: run as ordinary
    // stores at the top of main (mirror of pendingGlobalInits).
    Array* _pendingGlobalInits;
    // Global instances (#641), name -> class: `P g;` at file scope is the
    // instance itself, in data behind a header with an immortal count, and is
    // set up before main (by main's prologue, or in a module with no main by
    // a load-time constructor of its own, named here).
    Map* _valueGlobals;
    String* _globalInitFn;
    IRModule* _m;
    IRFunc* _fn;
    IRBlock* _blk;
    IRValue* _mem;
    IRValue* _vaPtr;    // an xc variadic's pack pointer, its last parameter (#1315)
    IRPinned* _vaArea;  // this function's pack area for the calls it makes, or 0
    u32 _vaAreaSize;
    Map* _locals;     // name -> IRValue@, the SSA value each name holds
    Map* _localTypes; // name -> its AST type spelling
    Map* _globals;    // name -> its AST type spelling
    Map* _funcs;      // name -> its FunctionDecl node
    Map* _funcGroups; // name -> every FunctionDecl of it (Array), for the self-wrapper test
    bool _failed;     // a shape this slice does not lower yet

    // ── aggregates and frame slots ───────────────────────────────────────
    // A struct or an array has no SSA value: the storage IS the answer. Both
    // are described by a module LAYOUT (referred to as `Agg(N)`), and a local
    // of either type gets a frame slot — a PINNED local — that every access
    // goes through. So does any local whose address is taken, for the same
    // reason: `&x` has to name something that outlives the expression.
    Map* _structs;         // struct / typedef name -> its StructDecl node
    Map* _layoutIds;       // an aggregate spelling -> its module layout index
    Map* _layoutPending;   // a spelling being laid out -> its placeholder
    u32 _layoutTick;       // makes each placeholder distinct
    Map* _pins;            // name -> IRPinned@, the slot it lives in
    Map* _pinnedParamInit; // &-taken scalar param name -> its incoming value (bug 202)
    Map* _gotoLabelBlocks; // goto label name -> IRBlock@ (C-porting aid)
    Map* _gotoLabelDepths; // goto label name -> arc-scope depth at the label
    Map* _pinAst;          // name -> the AST spelling that slot holds
    Map* _strongPins;      // name -> AST type, for a pinned STRONG class pointer (bug 584)
    // Every declaration's slot, in order, for a name declared more than once —
    // and how many of them the lowering has walked past.
    Map* _pinDeclTys;
    Map* _pinDeclKeys;   // name -> Array of slot keys, parallel to _pinDeclTys (#1588)
    Map* _pinDeclAt;     // a declaration's position -> its slot key (#1588)
    Array* _declScopes;  // of NameList: the names each open block declares, while collecting (#1588)
    Map* _pinSeq;
    Map* _pinNext;
    Map* _arrayElem;    // name -> element spelling, for the array locals
    NameList* _ampTaken;   // names an `&` was applied to
    NameList* _ampWhole;   // names `&` was applied to directly (`&y`, not `&y.f`)
    NameList* _promoted;   // stack instances on the heap: `&y` was taken (#604)
    NameList* _vaCursors;  // names handed to a va_* intrinsic as its cursor
    NameList* _asmNamed;   // names an inline-asm body mentions
    NameList* _weakLocals; // pinned names that are AUTO-ZEROING slots
    Map* _boundPair;    // a `^` spelling -> its {recv, code} layout
    Map* _tramps;       // a `^` signature -> its trampoline symbol name
    Array* _pendingFns; // functions synthesised while another was lowering

    // ── classes and ARC ──────────────────────────────────────────────────
    Map* _classDecls;   // class name -> its ClassDecl node
    Map* _classes;      // class name -> its ClassInfo
    Map* _scanBusy;     // class names whose preScanLayout is on the stack
    Map* _scanRestDone; // class names whose phase-2 pre-scan has run
    Map* _classIds;     // class name -> its RTTI id, 1..N in NAME order
    Map* _protocols;    // protocol name -> its ProtocolDecl node
    Set* _fwdClasses;   // names `class X;` declares (#1755), or null
    Map* _sdata;        // class name -> its static-storage symbol
    Map* _enumConsts;   // enum member name -> its value
    Map* _enums;        // enum TYPE name -> its declaration
    Map* _methodRetIr;  // method symbol -> the IR return type its symbol got
    Map* _methodParIr;  // …and the IR parameter types, frozen with it
    // Classes whose user `dealloc` explicitly calls `super.dealloc()`: the
    // teardown must not append a second one.
    NameList* _deallocCallsSuper;
    Array* _usedClasses; // classes named by `use X;` — their statics answer
                         // a bare call
    Map* _tupleAgg;      // an IR function name -> its `Agg(N)` return
    u32 _staticLocals;   // how many function-local statics have been made
    // …and, for the function being lowered, the module symbol each one's name
    // stands for. Per-function: the name is a LOCAL one and must not be
    // visible to the next function that happens to reuse it.
    Map* _staticLocalName;
    String* _staticSelfClass; // set while lowering a STATIC method's body
    Map* _funcsBySym;         // mangled name -> the declaration it names
    Map* _heapArrayLen;       // a local bound to `new T[N]` -> that N
    // Set by lowerVarDecl / lowerAssign when the `new T[N]` being lowered lands
    // in a `simd:` pointer, so lowerNewNonClass picks the page-aligned helper
    // (`_xtc_new_simd_<T>`, par-blocks.md); consumed by that lowering.
    bool _newSimd;
    bool _newSecret;        // a `new T[N]` landing in a `secret:` local (#1605)
    bool _newSecretNow;     // …taken by lowerNew for lowerNewNonClass
    // `a[i] op= x` / `@p op= x`: the left side whose address the store forms,
    // and that address once formed. The read of the same left side inside the
    // synthesised `lhs op rhs` loads through it instead of forming it again,
    // so the index or pointer expression is evaluated once.
    Node* _cmpLhs;
    IRValue* _cmpAddr;
    // f4 elements (step F4): each ElementAddr of an f4 array's byte, the
    // nibble's shift in it (0 or 4, a U8) and the element's index, side by
    // side. A load or store through such an address reads or rewrites the
    // one nibble (loadThrough, storeThrough); the par check reads the index.
    Array* _nibAddrs;
    Array* _nibShifts;
    Array* _nibIdx;
    // The operands an operator assignment reads twice (Node.opSharedCount),
    // each lowered once, first: the node and its value, side by side. A
    // lowering of one of these nodes takes the value.
    Array* _opSharedNodes;
    Array* _opSharedValues;
    Array* _shadowScopes;     // per arc scope: ShadowSave@ for names it shadowed
    Map* _staticIvar;         // "<Class>.<ivar>" -> its module global's name
    Map* _staticIvarTy;       // …and its declared type
    Vtable* _vt;              // the analyser's slot assignment, for protocol fills
    Map* _valueClass;         // local name -> the class whose INSTANCE it is
    Array* _rbvStack;         // returnsByValue's callees being decided (a cycle counts as not)
    Node* _objectDecl;        // the implicit root every parentless class gets
    ClassInfo* _curClass;     // the class whose method is being lowered
    String* _curMethodName;   // …and its NAME, for the self-wrapper carve-out
    String* _curMethodFile;   // …and its source file (the carve-out takes only a free function there, or a bodiless one)
    IRValue* _self;           // …and its receiver
    IRValue* _retainedSelf;   // …and the retain to undo at every exit, if any
    Array* _arcScopes;        // Array@ per scope of the strong names it owns
    // `secret:` locals and parameters per scope (#1605), parallel to
    // _arcScopes: each an Array@ of [name, type spelling] pairs, wiped on
    // every exit from the scope after its releases (emitSecretWipes).
    Array* _secretScopes;
    Array* _secretParams;     // the function's secret parameters, for the pre-scan and its first scope
    Array* _tryHandlers;      // the enclosing `catch` blocks, innermost last
    Array* _tryRaiseSnaps;    // per enclosing try (parallel): Array@ of the bindings at each raising edge (#1948)
    Array* _tryRaiseBlocks;   // …and the block each such edge leaves from
    Array* _tryArcDepths;     // the scope depth each enclosing `try` opened at (#873)
    u32 _caughtSeq;           // names the errors catch arms hold (#876)
    Array* _usedHandlers;     // …those something branched to (a try whose handler
                              // nothing reaches lowers no catch arms)
    Array* _tryPrefixes;      // the prefixes this function's trys took, String@
    IRFunc* _tryPrefixFn;     // …which function they are for
    bool _fnThrows;           // the function being lowered is declared `throws`
    Array* _deferScopes;      // per open scope, the `defer` bodies it registered
    NameList* _strongLocals;     // every name currently holding an owned reference
    NameList* _assignedNames;    // names the body assigns whose slot is a class ptr
    Map* _vwParams;              // valueParamsWritten: by-value class params -> 1 for a tensor
    NameList* _vwWritten;        // …the ones the body may change
    bool _vwAll;                 // …or all of them: the walk met a construct it does not know
    Array* _roNodes;             // methodIsReadOnly's answers: the methods…
    Array* _roVals;              // …and 1 or 0 for each
    NameList* _roLocals;         // …and its walk's locals
    bool _roFails;
    Array* _strongParams;     // params those made strong, awaiting enrolment
    NameList* _synthDealloc;     // classes given a generated destructor
    Map* _weakArray;          // a local ARRAY of auto-zeroing slots -> its type
    Map* _strongArray;        // a local ARRAY of class pointers -> its type
    bool _strongListInit;     // lowering such an array's `= { ... }` (#1987)
    Map* _strongStruct;       // struct local -> its type, when it owns a class ref
    Array* _bcTo;             // Bitcast result …
    Array* _bcFrom;           // …and what it was cast FROM
    u32 _loopGoal;            // innermost for loop's :goal: 0 none, 1 speed, 2 accuracy

    // WHAT stopped it, not just that something did. A slice that fails
    // silently tells you nothing about which slice to write next.
    String* _why;

    // Errors in the program the lowering finds (an oversized sizeof, a par
    // block that breaks its rules): "file:line:col: error: text", which the
    // front end prints as the reference's diagnostic engine does. Unlike
    // giveUp, which reports something the compiler cannot do yet.
    Array* _errors;

    // Warnings from the lowering, each "<category>\t<file:line:col: warning: text>",
    // the parser's shape, so the front end prints and filters them alike
    // (-Wno-<category>). The reference's lowering warns through its
    // diagnostic engine; without this list the port had no way to (bug 612).
    Array* _warnings;

    // A string LITERAL is a symbol of its bytes — NUL included, because the
    // pointer that reaches the program has to be usable as a C string — and
    // the expression is that symbol's address.
    Array* _strBytes;
    u32 _strCount;

    Map* _strByText;

    // ── constant folding for initialisers ────────────────────────────────
    // Enough of it for what an initialiser can be: a literal, a negation, and
    // the binary operators. `_constOk` goes false the moment something is not
    // foldable, so a caller never mistakes a zero for a value.
    //
    // The fold is 64-bit, as the original's (tryFoldInitialiserInt) is. It
    // was 32-bit, which dropped the high half of every wide initialiser:
    // `u64 g = 0x199999999999999A;` was baked as 0x9999999A. A shift count
    // is taken mod 64 and `>>` shifts the 64-bit value LOGICALLY, both as the
    // original does. A caller that wants a narrower value truncates.
    bool _constOk;

    // ── loops ────────────────────────────────────────────────────────────
    // `while` and the C-style `for` are the same shape: a header that tests,
    // a body that may fall through or jump, and an exit. The phis go in
    // before the body is lowered and their back-edge operand is patched in
    // afterwards — the body's value for a name is not knowable until then.
    Array* _loopHeaders;
    Array* _loopExits;
    Array* _loopSteps;       // Node@ or 0 — a `continue` re-runs it
    Array* _loopBreakBlocks; // Array@ per frame of IRBlock@
    Array* _loopBreakLocals; // Array@ per frame of Map@
    Array* _loopContBlocks;
    Array* _loopContLocals;
    Array* _loopArcDepth; // the scope depth each loop was entered at
    Array* _loopIdx;      // a for-in's index phi result, or 0
    Array* _loopIdxNext;  // …and the stepped value on each continue edge

    // The bound a slice counts from, live only while its loop is being
    // lowered. Zero for every other for-in, which is what makes the offset
    // disappear rather than being added as a zero.
    IRValue* _sliceLow;

    String* _fnReturn;
    String* _fnRetAgg; // non-null in a function returning a tuple
    Array* _fnRetParts; // …and its return types, one per value

    // The declared types of the `new T(a, b)` arguments, alongside the values.
    Array* _ctorArgAst;

    // Every scope this exit leaves, innermost first, and within a scope the
    // names in reverse order of acquisition — a release can run the referent's
    // dealloc, which may read whatever it still holds.
    IRValue* _returning;
    // A tuple return has SEVERAL values leaving at once, and every one of them
    // is exempt from the teardown for the same reason a single one is.
    Array* _returningMore;
    String* _returnExemptStruct; // a struct local whose +1 leaves with it
    Array* _ownedTemps;          // +1 results nothing has adopted yet

    // A call that hands back a class pointer hands back a CLAIM on it. If
    // nothing adopts that claim — no strong slot, no store, not the returned
    // value — it has to be released at the end of the full expression, or the
    // object leaks. Passing it as an ARGUMENT does not adopt it: the callee
    // borrows for the duration of the call and the caller still owns it.
    Array* _ownedBlocks; // the conditional DEPTH each pending temp was created at
    u32 _condDepth;      // how many conditional arms we are inside
    // The arm taken at each conditional depth on the path being lowered, by
    // a number each arm gets as it starts, and the arm each pending temporary
    // was made in (value seq -> arm): a raise releases only the temporaries
    // made on its own path (#2016).
    Array* _armPath;
    u32 _armSeq;
    Map* _tempArm;

    // A stack instance that owns references (its class or an ancestor has a
    // dealloc) is enrolled in its scope under a KEY, `name%Type` for a slot
    // (`name&Type` for a name bound to a call's slot), which no identifier can
    // spell; the key says what to tear down whatever the name means by then.
    Map* _stackKeyName;          // key -> the local's name
    Map* _stackKeyTy;            // key -> its declared class
    String* _returnExemptValue;  // the key a by-value `return` moves out
    Array* _valTemps;            // a call's by-value class result, not yet adopted: its slot address
    Array* _freshVals;           // the slot of every by-value class result: adopting one is a move, not a copy (#944)
    String* _copyDest;           // the variable an implicit copy initialises or assigns, for its diagnostic
    u32 _copyCtx;                // what makes the copy: 0 another, 1 a variable, 2 a parameter, 3 a return
    Array* _copyWarned;          // the nodes a value-copy warning was given at, once each
    Array* _valTempDepth;        // …the conditional depth it was made at
    Array* _valTempCls;          // …and its class

    // ── functions and the module ─────────────────────────────────────────
    // ── the `par` subset (par-blocks.md §2) ─────────────────────────────────
    // Every `par` block's kernel — `run` of the class the parser made of it — and
    // every function it calls, transitively, must be something a GPU can run.
    // The rule holds on every target, the CPU included. One error per block, at
    // the block, naming the construct.
    Set* _parSerial;  // the auto blocks par-check demoted to a serial run
    bool _parAllAutoDemoted; // the unit has blocks, all made by --par-style=auto, and par-check demoted every one
    Map* _parFns;      // function name -> IRFunc
    Map* _parSyms;     // symbol name -> IRSymbol
    Map* _parVerdict;  // function name -> reason ("" = clean)
    Map* _parOnStack;  // function names being scanned
    String* _parScatter; // the first unprovable write of the block being checked
    Set* _parFreshNow;   // the block's fields holding tensors each a storage of its own (Node.parFresh)
    bool _tagElem;       // lowerAddrOf: tag the class element elementAddr computes (#636 3b)
    bool _taggedElems;   // the target tags array elements (arm64, TBI; #636 3b)
    bool _classArrayPointers; // the target keeps class arrays in the arena (#636 3b)
    Array* _parGuardList; // the run's checks parDependence collects ("slot:m:d0:k"), or 0
    Map* _parGuards;      // block class -> its guard list, for the header's guard= words
    Map* _parRowsK;       // block class -> its rows' length K, where every row buffer has one (#16)
    Map* _parXGrid;       // block class -> K, where its kernel walks the rows' elements (xgrid=, #16)
    Map* _parArrW;        // block class -> its narrow array reductions, "<field>:<bytes>:<s|u>" each (#143 3f)
    // f4 writes (step F4): the parity each chunk of the block being checked
    // starts on (-1 when nothing constrains it), and by block class, for the
    // header's pairs= word (Par.pairsOf).
    i32 _parF4Pair;
    Map* _parPairs;
    IRBlock* _parRowHead;    // the inner loop parRowField's counter heads (#776), or 0
    i64 _parRowStep;         // and its step

    // Each buffer's footprint, for the runtime's header line:
    // `fp=<captured-array>:<k>:<lo>:<hi>` (item i touches elements
    // [k*i + lo, k*i + hi)) for a captured array, `gfp=<name>:…` for a
    // global, when every access is affine in i with the same k. Mirrors the
    // original.
    String* _parExtraMeta;
    String* _mMslWhy;   // the Metal form's reason it was not made, for the outliner's trace
    String* _mWordWhy;  // why parWordStructs left an array of structs as it was, or 0
    bool _parFieldsOn;       // -Wpar-fields (#146): report the fields each block's struct arrays use
    bool _mStructsSeen;      // #146: the block just rewritten uses an array of structs
    IRModule* _kslMod;       // #146: the sliced copy, made when a block first uses an array of structs
    Map* _kslFns;            // and its functions by name
    Array* _mFieldReport;    // that report's lines for the block being filled, or 0
    String* _mFieldWhere;    // an outlined block's loop (file:line:col), where it is printed
    bool _pureProgram;  // main tells the par runtime the program is all xc (#15)
    bool _parLockCpu;   // --par-devices=cpu: main's first act locks the runtime to the CPU (#1995)

    // ── the `par` kernel as Metal source (par-blocks.md §6) ─────────────────
    // The port of XTIRParMSL: the same kernel, byte for byte. Each GPU thread
    // runs the block's chunk method over its own slice: a private copy of the
    // block object's bytes (`st`), lo/hi from its thread index and the span,
    // the captured arrays through `device` buffers, and each reduction's
    // partial written to red_<k>[tid]. Control flow is a `pc` dispatch loop,
    // correct for any CFG (MSL has no goto). 0 when the block cannot run on
    // Metal: f64, a global, a call other than the maths intrinsics, or IR the
    // printer does not know.
    bool _parMetal;   // Apple arm64 (macOS): blocks get their Metal source
    Map* _mDef;       // value seq -> defining insn
    Map* _mSpace;     // value seq -> "thread" / "device"
    Map* _mBufOf;     // value seq -> field index (a loaded captured array)
    Map* _mOrd;       // value seq -> the ordinal its name carries
    Map* _mBlk;       // block name -> case number
    Map* _mBufs;      // field index -> 1 (captured arrays)
    Map* _mReds;      // field index -> 1 (reductions)
    IRLayout* _mObj;  // the block object's layout
    bool _mFailed;
    // Globals the kernel uses (each an AddrOf of a data global), in the order
    // first seen: each a device buffer, named in the header line so the
    // runtime can ask the block for its address and size (gpuGlobal).
    Array* _mGlobals;
    Map* _mGlobalOf;  // value seq -> global name
    // Helpers (functions the kernel calls, transitively): printed once each,
    // in the order they finish, so a callee is defined before its caller.
    // The printer's state is per function, so printing a helper from inside
    // its caller saves and restores it (the reference uses a new printer).
    bool _mHelper;
    bool _mFast;            // the block's goal is speed: fast maths, approximate sin, cos, exp, ln and pow
    bool _mSubn;            // the block's kernels keep subnormal floats (ParSoftFloat.xc's arithmetic)
    u32 _mVecW;             // per-thread lane width while emitting a vectorised body (0/1 scalar, 2 uint2); widens mslScalar
    // laneDetect's result: the canonical vectorisable reduce loop, shared by
    // every backend's lane emitter (MSL, WGSL, SPIR-V, PTX).
    IRBlock* _lnBody;       // the straight-line loop body
    IRInsn* _lnIndPhi;      // induction phi (the item index)
    IRInsn* _lnRedPhi;      // reduction accumulator phi
    IRValue* _lnRedNext;    // the accumulator's next value (end of the + chain)
    IRValue* _lnIndNext;    // induction + 1 (skipped when emitting the body)
    IRValue* _lnCmpRes;     // the loop compare (skipped too)
    u32 _lnRedOff;          // byte offset of the reduction field in the chunk
    Map* _mRedOps;          // each reduction field's operator, by field index (String), from the placeholder (bug 645), or 0
    Map* _mConst;           // the :constant capture fields, by field index (String), from the placeholder's `c<field>;` words
    i64 _mGridW;            // a grid's constant width and height from the placeholder's `gw=`/`gh=` words, else 0
    i64 _mGridH;
    Map* _mArrRed;          // the array reductions' fields, by field index (String), from the placeholder's `a<field>=<op>:<elements>;` words: `<op>:<elements>`
    // An array reduction in the Metal kernel (mslArrCheck): the loads of
    // its array's pointer (value seq -> field index), the element addresses
    // taken from them, the loads and operations an update's atomic replaces
    // (printed as nothing), each value's uses, and the fields whose arrays
    // the kernel binds. mslArrMatch leaves its findings in the _mArr* below.
    Map* _mArrOf;
    Map* _mArrEl;
    Map* _mArrSkip;
    Map* _mArrUses;
    Map* _mArrUsed;
    i64 _mArrK;
    IRValue* _mArrLd;
    IRValue* _mArrBin;
    IROperand* _mArrX;
    // The static-init guard of a class the kernel calls (Math, say): value seq
    // of the AddrOf naming its flag ("1"), its init function or its static
    // data ("0"). The host ran every init before the block started, so the
    // flag reads as done (2) and the rest prints nothing.
    Map* _mSinit;
    // A divide-by-zero site (`file:line:col`, the AddrOf of its string) whose
    // only user is the `_xt_div_zero` call: value seq -> "1". The kernel
    // prints nothing for it, and the call becomes a store to the flag word,
    // which the host reads after the dispatch. _mUsesDz says the kernel has one.
    Map* _mDz;
    Array* _mDzSites;   // the sites' codes in site order: site k's word is flag[k] (#1926)
    Map* _mDzIdx;       // a site's value -> its k
    bool _mUsesDz;
    String* _mDzFile;   // the sites' file: the block's own (a helper's divide keeps it on the CPU)
    // A work item's own array (`float a[64];` in the body, a pinned frame
    // value): the AddrOf's value seq -> its number k, the pinned value's seq
    // -> k, and each k's declaration, `thread <elem> loc_<k>[<count>];`, k in
    // the order first met. As the reference's localOf/localIndex/localDecl.
    Map* _mLocalOf;
    Map* _mLocalIndex;
    Array* _mLocalDecls;
    Array* _mLocalBytes;  // k -> its size in bytes (Number), for PTX, WGSL and SPIR-V
    Array* _mLocalElem;   // k -> its element type
    // Why the kernel could not be printed, for the par-gpu warning: the first
    // reason met, phrased to follow "because" ("it calls Math.sin, which …").
    // A helper's own reason comes back to its caller in _mHelperWhy.
    String* _mWhy;
    String* _mHelperWhy;
    Map* _mParams;          // a helper's parameter value seq -> its index
    Array* _mHelperText;
    Map* _mHelperNames;
    // PTX inlining (the reference explains; bug 645).
    Map* _mHelperBodies;
    Map* _mHelperCalled;
    u32 _mInlineSerial;

    // ── structured control flow ─────────────────────────────────────────────
    // The port of XTIRParMSL's: loops as while (true) with continue/break,
    // ifs that rejoin at the immediate post-dominator; anything else keeps
    // the dispatch loop. Same walks, same text.
    Array* _sSucc;    // per block: Array of Number (block index)
    Array* _sRpo;     // per block: Number i64, -1 unreachable
    Array* _sFwd;     // per block: Number u32, forward predecessors
    Map* _sLoop;      // header index -> Map of member indices
    Map* _sExit;      // header index -> Number (exit block)
    Array* _sIpdom;   // per block (+ virtual exit at n): Number i64
    IRFunc* _sFn;

    // ── PTX (NVIDIA) ────────────────────────────────────────────────────────
    // The port of XTIRParPTX: the same kernel as PTX, byte for byte, from the
    // same analysis. Every block a label, every phi a parallel move on each
    // edge into it; SSA values are virtual registers, the block object's copy
    // a .local array. 0 when the block cannot run there.
    bool _parPTX;     // win64: blocks get their PTX source
    u32 _pEdge;       // the next edge label

    // ── the `par` kernel as a SPIR-V module (par-spirv-wgsl.md) ─────────────
    // The port of XTIRParSPIRV: the same module, word for word, from the same
    // analysis. The block object's used fields are a struct read from binding
    // 0 and copied to Function storage; captured arrays, globals and
    // reduction partials are storage buffers; the span is push constants; the
    // body is a dispatch loop with every value in a Function variable.
    // Pointer values are recipes (SpvRecipe), resolved at their loads and
    // stores. 8- and 16-bit values live in 32 bits in their own type's form.
    bool _parSPIRV;   // x86-64 Linux: blocks get their SPIR-V module
    SpvMod* _sMod;
    SpvFn* _spvFn;
    Map* _sHelpers;   // callee -> function id (Number)
    Map* _sMember;    // object field index (String) -> member index (Number)
    Map* _sNarrowShift; // narrow field index (String) -> bit offset in its word (Number)
    bool _sSpan32;      // the 32-bit span form: lo/hi and the span as u32 (no Int64, for V3D)
    Map* _sNarrowVals;  // in it, the loads of lo/hi that are only truncated: held as u32
    Map* _sFullCmps;    // the "full" form's compares against hi: "h" the item loop's entry, "l" its latch; or 0
    u32 _sFullC;        // the "full" specialization constant (SpecId 0), or 0 when the kernel has none
    Map* _sByteBufs;  // buffer variable (String) -> 1: a buffer of 8-bit integers
    Map* _sWordBufs;  // buffer variable (String) -> 1: a buffer of 32-bit words
    u32 _sLocalObj;
    Map* _sBufVar;    // "f<k>" for a captured array field, "g<i>" for a global -> variable (Number)
    u32 _sDzVar;      // the divide-by-zero flag word's variable (the last binding), or 0
    u32 _sDzHit;      // …the thread's "has divided by zero" (a Function bool), and
    u32 _sDzTid;      // …its index, which it lowers its site's word to (#1926)
    Array* _sOut;     // the last module's bytes (header, NUL, padding, words)

    // A narrow element of a word buffer: a pointer to its 32-bit word, and in
    // _spvShift the bit offset of its bits there. As the reference.
    u32 _spvShift;

    // ── WGSL (wasm32 / WebGPU): the reference's XTIRParWGSL.m, text for text ──
    bool _parWGSL;    // wasm32: blocks get their WGSL
    WgFn* _wf;
    Map* _wgHelpers;      // callee -> WGSL function name
    String* _wgHelperText;
    Map* _wgWordBufs;     // buffer name -> 1: an array of atomic words
    Map* _wgBufName;      // "k<field>" / "g<global>" -> buffer name
    String* _wgOut;

    // The u32 index and bit shift of a narrow element in its word, as lets
    // (the shift in _wgShift).
    String* _wgShift;

    // Declare a read-write buffer of element type et; its name, or 0.
    u32 _wgBinding;

    // The module printed once (a second copy, the variant's, is a parse of it),
    // and the functions the variant's copy changed. As the reference's
    // kernelModuleFrom:printed:trips:changed:.
    String* _kPrinted;
    // The part of it the later copies are parsed from: the module's head and
    // only the functions a copy can keep (parKernelSubset).
    String* _kSub;
    Array* _kChanged;
    // parFuncsNamed's index and what it was built from.
    Map* _pfnIdx;
    IRModule* _pfnIdxMod;
    Array* _pfnIdxArr;
    u32 _pfnIdxCount;
    // Each block's tensor fields (field index -> its hidden `_d` field) for
    // the kernel module's par-tensor-fields pass, and what it did.
    Map* _ptfMap;
    Map* _ptfOK;
    bool _parKOnly;      // the block being printed has tensors: its kernel copy alone speaks for it

    // A block's variant kernel, carried beside the plain one (the reference's
    // fillSourcesIn explains): the copy, the trips and its run functions.
    IRModule* _kvMod;
    u32 _kvTrips;
    Map* _kvFns;

    void init(void)
        {
        _ptrW = (u32)3;
        _cntW = (u32)2;
        _fieldCap = (u32)1;
        _tailCap = (u32)8;
        _loopGoal = (u32)0;
        _vtAncestry = false;
        _compactObjects = false;
        _vtItable = false;
        _itableDispatch = false;
        _pendingCatLay = (IRLayout*)0;
        _pendingCatSym = (IRSymbol*)0;
        _nativeVarargs = false;
        _cPackCarrier = String.withCString("");
        _fnCPackRet = false;
        _tssMode = (i32)-1;
        _boundsCheck = false;
        _vtSite = (Node*)0;
        _cmpLhs = (Node*)0;
        _cmpAddr = (IRValue*)0;
        _nibAddrs = new Array();
        _nibShifts = new Array();
        _nibIdx = new Array();
        _opSharedNodes = new Array();
        _opSharedValues = new Array();
        _debugInfo = false;
        _dbgPin = true;
        _threadSafeStatics = false;
        _locals = new Map();
        _localTypes = new Map();
        _globals = new Map();
        _funcs = new Map();
        _funcGroups = new Map();
        _structs = new Map();
        _layoutIds = new Map();
        _layoutPending = new Map();
        _layoutTick = (u32)0;
        _pins = new Map();
        _pinAst = new Map();
        _strongPins = new Map();
        _pinDeclTys = new Map();
        _pinDeclKeys = new Map();
        _pinDeclAt = new Map();
        _declScopes = new Array();
        _pinSeq = new Map();
        _pinNext = new Map();
        _arrayElem = new Map();
        _ampTaken = new NameList();
        _ampWhole = new NameList();
        _promoted = new NameList();
        _assignedNames = new NameList();
        _vaCursors = new NameList();
        _asmNamed = new NameList();
        _weakLocals = new NameList();
        _boundPair = new Map();
        _tramps = new Map();
        _pendingFns = new Array();
        _classDecls = new Map();
        _classes = new Map();
        _scanBusy = new Map();
        _scanRestDone = new Map();
        _classIds = new Map();
        _protocols = new Map();
        _sdata = new Map();
        _enumConsts = new Map();
        _enums = new Map();
        _methodRetIr = new Map();
        _methodParIr = new Map();
        _deallocCallsSuper = new NameList();
        _usedClasses = new Array();
        _tupleAgg = new Map();
        _staticLocals = (u32)0;
        _staticLocalName = new Map();
        _funcsBySym = new Map();
        _heapArrayLen = new Map();
        _shadowScopes = new Array();
        _staticIvar = new Map();
        _staticIvarTy = new Map();
        _valueClass = new Map();
        _stackKeyName = new Map();
        _stackKeyTy = new Map();
        _valTemps = new Array();
        _freshVals = new Array();
        _copyWarned = new Array();
        _valTempDepth = new Array();
        _valTempCls = new Array();
        _arcScopes = new Array();
        _secretScopes = new Array();
        _secretParams = new Array();
        _deferScopes = new Array();
        _strongLocals = new NameList();
        _synthDealloc = new NameList();
        _strongStruct = new Map();
        _bcTo = new Array();
        _bcFrom = new Array();
        _failed = false;
        }

    // The analyser's slot table. A class's own `slots` map says which slot
    // each of ITS method names occupies; the protocol tables say which slot a
    // protocol REQUIREMENT occupies, and one method can fill both — `equals`
    // is Comparable's requirement AND Hashable's, at two different slots.
    void setPointerWidth(u32 w)
        {
        _ptrW = w;
        }
    void setCountWidth(u32 w)
        {
        _cntW = w;
        }
    void setAlignCaps(u32 f, u32 t)
        {
        _fieldCap = f;
        _tailCap = t;
        }
    void setVtableAncestry(bool v)
        {
        _vtAncestry = v;
        }
    // The target row's compact-objects field: `new C` gets the 8-byte
    // instance header and every vtable a dealloc word (as the reference).
    void setClassArrayPointers(bool v)
        {
        _classArrayPointers = v;
        }

    void setTaggedElems(bool v)
        {
        _taggedElems = v;
        }

    void setCompactObjects(bool v)
        {
        _compactObjects = v;
        }
    // The names the unit forward-declares (#1755): a pointer to one is a class
    // reference, owned as any class pointer is, whether or not the class's
    // declaration is in reach. As the reference, whose type table holds the
    // name as a class.
    void setForwardClasses(Set* s)
        {
        _fwdClasses = s;
        }
    bool isForwardClass(String* name)
        {
        return _fwdClasses != 0 && name != 0 && _fwdClasses.contains((Hashable*)name);
        }
    void setVtableItable(bool v)
        {
        _vtItable = v;
        }
    void setItableDispatch(bool v)
        {
        _itableDispatch = v;
        }
    void setNativeVarargs(bool v)
        {
        _nativeVarargs = v;
        }
    void setCPackCarrier(String* v)
        {
        _cPackCarrier = v;
        }
    void setThreadSafeStatics(i32 mode)
        {
        _tssMode = mode;
        }
    void setBoundsCheck(bool b)
        {
        _boundsCheck = b;
        }
    void setCheckFreed(bool b)
        {
        _checkFreed = b;
        }

    // -fcheck-freed (#2000): `_xtc_check_live(obj, site, class)` before a use
    // of `obj` through `recv` (the receiver's node, whose type names the
    // class). `self` is not checked: the method it runs in was called on it.
    // As the reference.
    void emitFreedCheck(IRValue* obj, Node* recv, Node* at)
        {
        if (!_checkFreed || obj == 0 || recv == 0 || isSynthesisedSite(at) || inParBlock())
            return;
        if (recv.kind() == (u16)nkIdent && isName(recv.name(), "self"))
            return;
        String* cls = recv.ty() != 0 ? Node.stripElem(stripQual(pointeeOf(recv.ty()))) : (String*)0;
        if (cls == 0 || cls.byteLength() == (u32)0)
            cls = String.withCString("object");
        IRValue* sv = stringAddr(boundsSite(at));
        IRValue* cv = stringAddr(cls);
        if (sv == 0 || cv == 0)
            return;
        Array* a = new Array();
        a.add((Object*)obj);
        a.add((Object*)sv);
        a.add((Object*)cv);
        emitHelperVoid(String.withCString("_xtc_check_live"), a);
        }

    // A par block's body (its ParImpl$ class's run): a GPU runs it, and calls
    // nothing of the runtime's, so -fcheck-freed puts no check in it (#2000).
    bool inParBlock(void)
        {
        return _curClass != 0 && _curClass.name() != 0 && _curClass.name().hasPrefix(String.withCString("ParImpl$"));
        }

    // The statement's own site, file and line: where a retain or a release
    // happens, which no node of its own names.
    String* stmtSite(void)
        {
        String* s = String.withCString("");
        s.append(_cfStmt != 0 && _cfStmt.file() != 0 ? baseName(_cfStmt.file()) : String.withCString("?"));
        s.appendByte((u8)':');
        // Where the statement STARTS, as the reference's statement location is:
        // a statement node's own position can be the token after it.
        u32 line = _cfStmt == 0 ? (u32)0 : _cfStmt.stmtLine() != (u32)0 ? _cfStmt.stmtLine() : _cfStmt.line();
        s.append(String.withU32(line));
        return s;
        }

    // A call of a void runtime helper with these arguments.
    void emitHelperVoid(String* name, Array* vals)
        {
        IRInsn* c = IRInsn.with(String.withCString("Call"));
        c.add(IROperand.sym(runtimeHelper(name)));
        for (u32 i = (u32)0; i < vals.count(); i = i + (u32)1)
            c.add(IROperand.useVal((IRValue*)vals.get(i)));
        c.add(IROperand.useVal(_mem));
        IRValue* nm = new IRValue(String.withCString("Mem"));
        c.setMemRes(nm);
        c.setCc(String.withCString("CallConv::Standard"));
        _blk.add(c);
        _mem = nm;
        }
    void setClosedWorld(bool b)
        {
        _closedWorld = b;
        }
    void setPureImports(Map* m, String* tag)
        {
        _pureImports = m;
        _pureTag = tag;
        }
    void setOwnIdxImports(Map* markers, Map* sums)
        {
        _ownIdxImports = markers;
        _ownIdxSums = sums;
        }
    void setParFields(bool b)
        {
        _parFieldsOn = b;
        }
    void setPureProgram(bool b)
        {
        _pureProgram = b;
        }
    void setParLockCpu(bool b)
        {
        _parLockCpu = b;
        }
    void setDebugInfo(bool b)
        {
        _debugInfo = b;
        }
    void setLargeData(bool b)
        {
        _largeData = b;
        }
    // Over 4 GB, an array is a zero-filled global's only, and only where the
    // target lays such data out (x86-64 Linux, #646): a local or an
    // initialised global that large is still refused, as everywhere else.
    bool refuseLargeArray(String* spelling)
        {
        if (!_largeData || !isArrayLike(spelling))
            return false;
        IRLayout* L = layoutOfAgg(aggRefFor(spelling));
        if (L == (IRLayout*)0 || L.size64() <= (u64)$FFFFFFFF)
            return false;
        u32 n = arrayCount(spelling);
        String* m = String.withCString("an array of ");
        m.appendFormat("%u elements of %u bytes is %llu bytes, past 4 GB; allocate it with new T[n] (heap arrays take any size on the 64-bit targets)",
                       n, (u32)(L.size64() / (u64)n), L.size64());
        errorAtNode(m, (Node*)0);
        return true;
        }
    void setDebugPinning(bool b)
        {
        _dbgPin = b;
        }
    bool debugInfo(void)
        {
        return _debugInfo;
        }

    // -g: make `n`'s position the location instructions take from here on.
    // A node with no position leaves the current one standing.
    void dbgFromNode(Node* n)
        {
        if (!_debugInfo || n == (Node*)0)
            return;
        // A statement's own start when it was parsed as one, else the node's.
        u32 line = n.stmtLine();
        u32 col = n.stmtCol();
        String* f = n.stmtFile();
        if (line == (u32)0)
            {
            line = n.line();
            col = n.col();
            f = n.file();
            }
        if (line == (u32)0)
            return;
        u32 file = IRDbg.fileIdForSourcePath(f == (String*)0 ? String.withCString("") : f);
        IRDbg.setCurrent(file, line, col);
        }

    // -g: an instruction this lowering BUILDS before the code that precedes
    // it in the block (a `return`'s Return, made before its value, teardown
    // and defers are lowered) takes the location current when it is placed —
    // the reference makes it there, so that is the one it carries.
    void dbgRestamp(IRInsn* i)
        {
        if (!_debugInfo)
            return;
        if (IRDbg.hasCurrent())
            i.setDbg(IRDbg.currentFile(), IRDbg.currentLine(), IRDbg.currentCol());
        else
            i.clearDbg();
        }

    // -g: the function begins at its body's opening brace — the reference's
    // _lowerCallable, which every function, method and generated destructor
    // goes through. Nothing lowered before it may lend the prologue a line.
    void dbgFunctionStart(Node* body)
        {
        if (!_debugInfo)
            return;
        IRDbg.clearCurrent();
        dbgFromNode(body);
        _fn.setDbgFromCurrent();
        }
    Map* callSites(void)
        {
        if (_callSites == (Map*)0)
            _callSites = new Map();
        return _callSites;
        }

    void setVtable(Vtable* v)
        {
        _vt = v;
        }

    bool parAllAutoDemoted(void)
        {
        return _parAllAutoDemoted;
        }

    bool failed(void)
        {
        return _failed;
        }
    String* why(void)
        {
        return _why;
        }
    void giveUp(String* what)
        {
        if (!_failed)
            _why = what;
        _failed = true;
        }

    // The same, placed at the node the complaint is about. Worth the extra
    // argument: the report that led to this said the only diagnostic named the
    // enclosing FUNCTION, which was several hundred lines, so there was nothing
    // to bisect towards but deleting code.
    void giveUpAt(String* what, Node* n)
        {
        if (n == 0 || n.line() == (u32)0)
            {
            giveUp(what);
            return;
            }
        String* out = String.withCString("");
        out.append(n.file() != 0 ? n.file() : String.withCString("?"));
        out.appendByte((u8)':');
        out.append(String.withU32(n.line()));
        out.appendByte((u8)':');
        out.append(String.withU32(n.col()));
        out.appendCString(": ");
        out.append(what);
        giveUp(out);
        }
    Array* errors(void)
        {
        if (_errors == (Array*)0)
            _errors = new Array();
        return _errors;
        }
    void errorAtNode(String* msg, Node* n)
        {
        String* out = String.withCString("");
        if (n != (Node*)0 && n.line() != (u32)0)
            {
            out.append(n.file() != 0 ? n.file() : String.withCString("?"));
            out.appendByte((u8)':');
            out.append(String.withU32(n.line()));
            out.appendByte((u8)':');
            out.append(String.withU32(n.col()));
            out.appendCString(": ");
            }
        out.appendCString("error: ");
        out.append(msg);
        errors().add((Object*)out);
        giveUp(msg);
        }
    Array* warnings(void)
        {
        if (_warnings == (Array*)0)
            _warnings = new Array();
        return _warnings;
        }
    void warnAtNode(String* cat, String* msg, Node* n)
        {
        String* out = String.withString(cat);
        out.appendByte((u8)9);
        if (n != (Node*)0 && n.line() != (u32)0)
            {
            out.append(n.file() != 0 ? n.file() : String.withCString("?"));
            out.appendByte((u8)':');
            out.append(String.withU32(n.line()));
            out.appendByte((u8)':');
            out.append(String.withU32(n.col()));
            out.appendCString(": ");
            }
        out.appendCString("warning: ");
        out.append(msg);
        warnings().add((Object*)out);
        }

    // A phi's incomings must ALL have the phi's own type. When they do not the
    // IR is malformed on every target — but a machine with untyped registers
    // runs it anyway, so the mismatch survives codegen and surfaces as a wasm
    // module that will not instantiate, reported against a whole function by a
    // validator that has never heard of the source. That was bug 092 (a
    // comparison typed as its operands, unioned with a bool arm in a ternary).
    // Refusing here turns the same mistake into a compile error at the line.
    // `Ptr(Void)` -> `Ptr`, `I64` -> `I64`: everything up to the first '('.
    String* irKindOf(String* t)
        {
        u32 i = (u32)0;
        while (i < t.byteLength() && t.byteAt(i) != (u8)'(')
            i = i + (u32)1;
        return t.substringBytes((u32)0, i);
        }

    void checkPhiIncoming(IRValue* res, IRValue* v, Node* n)
        {
        if (_failed || res == 0 || v == 0)
            return;
        if (res.ty() == 0 || v.ty() == 0)
            return;
        // KIND, not the whole spelling: two `Ptr(...)` with different pointees
        // are the same machine value and meet at a phi legitimately, so
        // comparing spellings would reject working code. What cannot be merged
        // is a Bool where an I64 is expected — a difference of kind.
        if (irKindOf(res.ty()).equals(irKindOf(v.ty())))
            return;
        // A Bool where a U8 is expected, or the other way: one unsigned byte
        // holding 0 or 1 is a U8 already, and a cast of a value the AST calls
        // bool to u8 is no instruction (#775), so `c ? (u8)x : (u8)(a > b)`
        // meets the two here. Every back end holds both alike. As the reference.
        String* rk = irKindOf(res.ty());
        String* vk = irKindOf(v.ty());
        if ((rk.equals(String.withCString("U8")) && vk.equals(String.withCString("Bool")))
            || (rk.equals(String.withCString("Bool")) && vk.equals(String.withCString("U8"))))
            return;
        String* w = String.withCString("internal: this expression's branches produce different types (");
        w.append(res.ty());
        w.appendCString(" and ");
        w.append(v.ty());
        w.appendCString(") — the two would meet in a value that cannot hold both");
        giveUpAt(w, n);
        }

    // ── types ────────────────────────────────────────────────────────────
    // An AST type spelling becomes an IR type spelling. Qualifiers are
    // placement, not identity, and never reach the IR.
    String* irType(String* t)
        {
        if (t == 0)
            return String.withCString("Void");
        String* s = stripQual(t);
        // A class REFERENCE is a pointer to the instance, and both spellings
        // say the same thing: `Foo` and `Foo@` are the same IR type, because a
        // class value IS a reference. Nesting a pointer around it — which the
        // generic `@` rule below would do for `Foo@` — would describe a
        // pointer to a pointer, and every field access would be off by an
        // indirection.
        if (s.byteLength() > (u32)0 && s.byteAt(s.byteLength() - (u32)1) == (u8)'*')
            {
            ClassInfo* pc = classResolving(s.substringBytes((u32)0, s.byteLength() - (u32)1));
            if (pc != 0)
                return pc.selfPtr();
            }
        if (isBoundSig(s))
            return boundPairAgg(s);
        ClassInfo* ci = classResolving(s);
        if (ci != 0)
            return ci.selfPtr();
        // A PROTOCOL reference names no layout — which class is behind it is
        // not known until run time — so it is an opaque pointer, and every
        // call through it goes to the object's own vtable.
        //
        // A pointer to a class that has not been REGISTERED yet is
        // pre-scanned ON DEMAND by classResolving above (task #20 — a cyclic
        // #import puts a class's user ahead of the class itself, and the
        // collapsed Ptr(Void) fed the inliner FieldAddrs whose offsets all
        // folded to 0). Only the one unresolvable case still collapses: two
        // classes whose IVARS point at each other, where the one mid-scan
        // cannot be entered again. The field is still a pointer, still the
        // right width.
        if (isOpaqueRef(s))
            return ptrTo(String.withCString("Void"));
        if (s.byteLength() > (u32)0 && s.byteAt(s.byteLength() - (u32)1) == (u8)'*' && isOpaqueRef(s.substringBytes((u32)0, s.byteLength() - (u32)1)))
            return ptrTo(String.withCString("Void"));
        // A FUNCTION type — `u8(u8)`, or a pointer to one — is an opaque code
        // address. The IR carries no signature for it: an indirect call names
        // its own argument list, and the backend jumps through the value.
        //
        // An ARRAY is excluded, because `$bound_u16()[2]` contains a
        // parenthesis and is not a function type at all: reading it as one
        // made an array of `^` a single opaque pointer.
        if (!isArrayLike(s))
            {
            for (u32 i = (u32)0; i < s.byteLength(); i = i + (u32)1)
                {
                if (s.byteAt(i) == (u8)'(')
                    return ptrTo(String.withCString("Void"));
                }
            }
        if (s.byteLength() > (u32)0 && s.byteAt(s.byteLength() - (u32)1) == (u8)'*')
            {
            // A pointer to a name this unit never declared — `Object@` in a
            // module that imports nothing — is an OPAQUE pointer, the same as
            // a protocol reference. The original resolves it the same way: it
            // is a pointer either way, and what it points at is a question
            // only the caller can answer.
            String* base = s.substringBytes((u32)0, s.byteLength() - (u32)1);
            if (unknownName(base))
                return ptrTo(String.withCString("Void"));
            String* pointee = irType(base);
            String* out = String.withCString("Ptr(");
            out.append(pointee);
            out.appendCString(", unbanked)");
            return out;
            }
        if (isName(s, "u8"))
            return String.withCString("U8");
        if (isName(s, "i8"))
            return String.withCString("I8");
        if (isName(s, "u16"))
            return String.withCString("U16");
        if (isName(s, "i16"))
            return String.withCString("I16");
        if (isName(s, "u32"))
            return String.withCString("U32");
        if (isName(s, "i32"))
            return String.withCString("I32");
        if (isName(s, "u64"))
            return String.withCString("U64");
        if (isName(s, "i64"))
            return String.withCString("I64");
        if (isName(s, "float"))
            return String.withCString("F32");
        if (isName(s, "double"))
            return String.withCString("F64");
        // A small float: its bit pattern (FloatPack.xc converts it), a U16 or
        // a U8.
        if (Types.isPack(s))
            return String.withCString(Types.packWidth(s) <= (u32)8 ? "U8" : "U16");
        if (isName(s, "bool"))
            return String.withCString("Bool");
        if (isName(s, "void"))
            return String.withCString("Void");
        if (isName(s, "string"))
            return String.withCString("Ptr(U8, unbanked)");
        if (isName(s, "pointer"))
            return String.withCString("Ptr(Void, unbanked)");
        // An AGGREGATE — a struct or an array — is `Agg(N)`, N being its index
        // in the module's layout table. The layout is built on first use.
        if (isArrayLike(s) || structDeclFor(s) != 0)
            {
            // An ARRAY keeps its UNSTRIPPED spelling: `weak:Leaf@[3]` is an
            // array of auto-zeroing SLOTS and `Leaf@[3]` is an array of
            // pointers, and stripping the qualifier before the layout is built
            // loses the only thing that says which.
            return aggRefFor(isArrayLike(t) ? t : s);
            }
        // An ENUM is its members' width — the type itself never reaches the
        // IR, only the integer wide enough to hold every value it names.
        String* eb = enumBase(s);
        if (eb != 0)
            return irType(eb);
        // Anything else — a class — is not in this slice.
        String* w = String.withCString("type ");
        w.append(s);
        giveUp(w);
        return String.withCString("Void");
        }

    // A pointer to something, spelled the way the IR prints it. Every address
    // in this file is built here.
    String* ptrTo(String* pointee)
        {
        String* out = String.withCString("Ptr(");
        out.append(pointee);
        out.appendCString(", unbanked)");
        return out;
        }

    // ── aggregate shapes ─────────────────────────────────────────────────
    // The spelling carries the shape: `u8[4]` is an array, `Point` is a struct
    // if the struct table says so. Same reading the analyser takes.
    bool isArrayLike(String* t)
        {
        if (t == 0)
            return false;
        // A POINTER to an array (`i32[3]*`, a block's write-back pointer) has
        // a `[` in its spelling but is a pointer: aligned as one, assigned as
        // one. Taken for an array, it sat at 20 in a block's record where the
        // reference puts it at 24.
        if (Types.isPointer(stripQual(t)))
            return false;
        for (u32 i = (u32)0; i < t.byteLength(); i = i + (u32)1)
            if (t.byteAt(i) == (u8)'[')
                return true;
        return false;
        }

    // A fixed-size array of strong class pointers (`Part*[4]`) — the shape an
    // ivar owns element by element (bug 585).
    bool isClassPtrArray(String* t)
        {
        if (t == 0 || !isArrayLike(t) || !isClassPointer(elementOf(t)))
            return false;
        // One dimension only: `T*[2][3]` is an array of arrays, as the
        // reference reads it, and its element is not a class pointer.
        u32 brackets = (u32)0;
        for (u32 i = (u32)0; i < t.byteLength(); i = i + (u32)1)
            if (t.byteAt(i) == (u8)'[')
                brackets = brackets + (u32)1;
        return brackets == (u32)1 && arrayCount(t) > (u32)0;
        }

    // Everything before the FIRST `[` — which is what the analyser's elementOf
    // does, so a multi-dimensional spelling would disagree with the original's
    // nested array type. Reported rather than mis-lowered.
    String* elementOf(String* t)
        {
        for (u32 i = (u32)0; i < t.byteLength(); i = i + (u32)1)
            if (t.byteAt(i) == (u8)'[')
                return t.substringBytes((u32)0, i);
        return t;
        }

    u32 arrayCount(String* t)
        {
        u32 i = (u32)0;
        while (i < t.byteLength() && t.byteAt(i) != (u8)'[')
            i = i + (u32)1;
        i = i + (u32)1;
        u32 n = (u32)0;
        bool any = false;
        while (i < t.byteLength() && t.byteAt(i) != (u8)']')
            {
            u8 c = t.byteAt(i);
            if (c < (u8)'0' || c > (u8)'9')
                return (u32)0;
            n = n * (u32)10 + (u32)(c - (u8)'0');
            any = true;
            i = i + (u32)1;
            }
        // A second `[` means a nested array type this slice does not model.
        while (i < t.byteLength())
            {
            if (t.byteAt(i) == (u8)'[')
                {
                giveUp(String.withCString("type multi-dimensional array"));
                return (u32)0;
                }
            i = i + (u32)1;
            }
        return any ? n : (u32)0;
        }

    // ── auto-zeroing slots ───────────────────────────────────────────────
    // A `weak:T@` reference and a `^` bound method are the same KIND of thing:
    // neither owns its referent, and both must read as null the moment the
    // referent dies. That is done by threading the slot onto a list the
    // referent's dealloc walks — so the slot is not just the value, it is
    // [prev, next, payload], and the payload sits two words in.
    //
    // The links must be REAL fields rather than a gap: the backends recompute
    // FieldAddr offsets by summing their own field widths and never read the
    // layout's byteOffset, so a gap is invisible to them and the payload would
    // land back on top of the links.
    bool isWeakSlot(String* t)
        {
        if (t == 0)
            return false;
        if (isBoundSig(t))
            return true;
        if (!hasQual(t, "weak"))
            return false;
        String* base = stripQual(t);
        if (base.byteLength() == (u32)0 || base.byteAt(base.byteLength() - (u32)1) != (u8)'*')
            return false;
        // "Is the pointee a CLASS" must come from what is DECLARED, not what
        // is registered so far: the two-phase pre-scan can ask mid-recursion,
        // before the pointee's own phase 1 has run, and the original answers
        // from the type system (pointeeType.kind == Class), which never
        // depended on scan order. classFor still covers imported classes
        // that are registered without a local declaration.
        String* pn = base.substringBytes((u32)0, base.byteLength() - (u32)1);
        if (_classDecls.get((Hashable*)pn) != 0)
            return true;
        // A PROTOCOL pointee is an object too: the reference's type for
        // `weak : VDel* del` is class-kind, so the slot auto-zeroes. Read as
        // a plain strong pointer, the field lost its two link words, every
        // ivar after it moved, and the store retained where it should have
        // registered (crossmod/bmlib's VApp).
        if (_protocols.get((Hashable*)pn) != 0)
            return true;
        return classFor(pn) != 0;
        }

    // A `^` is a PAIR: the receiver it was taken from, and the code to run.
    // Two words, and the reason it is a value rather than a pointer — copying
    // one copies both halves, and there is nothing to allocate.
    String* boundPairAgg(String* spelling)
        {
        // Keyed by the SIGNATURE, and by WEAKNESS: `act_t^` and the sema's
        // `$bound_u16()` name one type and must share a layout, but
        // `$wbound_u16()` is a different one — the same two words, and
        // auto-zeroing — so the original registers a layout for each.
        String* key = boundSignatureOf(spelling);
        if (spelling.hasPrefix(String.withCString("$wbound_")))
            {
            String* wk = String.withCString("w:");
            wk.append(key);
            key = wk;
            }
        Object* have = _boundPair.get((Hashable*)key);
        if (have != 0)
            return (String*)have;

        IRLayout* L = IRLayout.with((u32)2 * _ptrW, (u32)1);
        L.addField((u32)0, ptrTo(String.withCString("U8")));  // recv
        L.addField(_ptrW, ptrTo(String.withCString("Void"))); // code
        u32 id = _m.addLayout(L);
        String* agg = String.withCString("Agg(");
        agg.appendFormat("%ld", (i32)id);
        agg.appendCString(")");
        _boundPair.set((Hashable*)key, (Object*)agg);
        return agg;
        }

    // `$bound_u8(u8)` names the signature `u8(u8)`.
    String* boundSignatureOf(String* t)
        {
        if (t.hasPrefix(String.withCString("$wbound_")))
            return t.substringFromByte((u32)8);
        return t.substringFromByte((u32)7);
        }

    // `$bound_u16()` names a pair; `$bound_u16()[2]` names an ARRAY of them,
    // which is an aggregate of its own and not a pair at all. Reading the
    // array as a pair registered a second identical pair layout and made every
    // element the size of one slot instead of the size of the array.
    bool isBoundSig(String* t)
        {
        if (t == 0)
            return false;
        if (isArrayLike(t))
            return false;
        return t.hasPrefix(String.withCString("$bound_")) || t.hasPrefix(String.withCString("$wbound_"));
        }

    bool hasQual(String* t, string want)
        {
        for (u32 i = (u32)0; i < t.byteLength(); i = i + (u32)1)
            {
            if (t.byteAt(i) != (u8)':')
                continue;
            return isName(t.substringBytes((u32)0, i), want);
            }
        return false;
        }

    // The slot type that wraps a payload. NOT cached: the original registers a
    // fresh layout per use, and the table's contents are part of the output.
    String* weakSlotAgg(String* payloadIr)
        {
        String* link = ptrTo(String.withCString("Void"));
        u32 w = _ptrW; // a link is a pointer
        u32 pw = irWidth(payloadIr);
        if (pw == (u32)0)
            pw = w; // a Ptr payload declares no width
        IRLayout* L = IRLayout.with((u32)2 * w + pw, (u32)1);
        L.addField((u32)0, link);
        L.addField(w, link);
        L.addField((u32)2 * w, payloadIr);
        u32 id = _m.addLayout(L);
        String* agg = String.withCString("Agg(");
        agg.appendFormat("%ld", (i32)id);
        agg.appendCString(")");
        return agg;
        }

    Node* structDeclFor(String* t)
        {
        if (t == 0)
            return (Node*)0;
        Object* o = _structs.get((Hashable*)stripQual(t));
        if (o == 0)
            return (Node*)0;
        return (Node*)o;
        }

    // A POINTER is the target's native width — three bytes on the banked 6502
    // ([lo, hi, bank]), eight on a 64-bit host. The analyser never has to know
    // (widening a pointer against an integer yields the pointer, no width
    // involved), which is why `Types.byteWidth` can say something else and
    // sema still agrees with its own oracle.
    //
    // A `banked:` or `raw:` pointer is the exception: it is three bytes on
    // EVERY target, because what it holds is a bank selector and an address in
    // that bank, which is the same shape wherever the compiler is running.
    u32 astWidth(String* t)
        {
        // A `^` is a PAIR — receiver and code — so it is two pointers wide, the
        // same answer sizeOf gives. Falling through to the scalar table returned
        // ZERO, and a zero-width source makes every conversion FROM a `^` a
        // widening: `Assert.isTrue(p == q)` came out as ZExt where the original
        // narrows the pair to a bool with Trunc (bug 033).
        if (isBoundSig(stripQual(t)))
            return _ptrW * (u32)2;
        // A banked/raw pointer is 3 bytes on the banked target; on a FLAT
        // host the bank byte means nothing and the backend stores it like
        // any other pointer, so the width is the native one there (the
        // mirror of XTPointerType.byteWidth's MAX — blewit #5 exposed the
        // old unconditional 3 as a mis-placed-field segfault).
        if (Types.isPointer(t))
            {
            if (isBankedPtr(t))
                return _ptrW > (u32)3 ? _ptrW : (u32)3;
            return _ptrW;
            }
        String* eb = enumBase(stripQual(t));
        if (eb != 0)
            return Types.byteWidth(eb);
        return Types.byteWidth(t);
        }

    // `banked:T@` / `raw:T@` — a pointer that names its own bank.
    // The qualifier can sit behind another one — `weak:banked:X@` is a weak
    // slot holding a banked pointer — so the whole prefix chain is searched,
    // not just its head.
    bool isBankedPtr(String* t)
        {
        if (t == 0)
            return false;
        return t.byteIndexOf(String.withCString("banked:")) != String.notFound() || t.byteIndexOf(String.withCString("raw:")) != String.notFound();
        }

    // The integer an enum's values fit in. Widest member decides: `[LOW = 10,
    // HIGH = 300]` cannot be a byte, and nothing about the declaration says so
    // except its numbers.
    String* enumBase(String* name)
        {
        Object* d = _enums.get((Hashable*)name);
        if (d == 0)
            return (String*)0;
        Node* e = (Node*)d;
        i32 hi = (i32)0;
        for (u32 i = (u32)0; i < e.kidCount(); i = i + (u32)1)
            {
            Node* m = e.kid(i);
            if (m.kind() != (u16)nkEnumMember)
                continue;
            if (m.num() > hi)
                hi = m.num();
            }
        if (hi > (i32)65535)
            return String.withCString("u32");
        if (hi > (i32)255)
            return String.withCString("u16");
        return String.withCString("u8");
        }

    // What a value of this IR type costs in the FRAME. Not the same question
    // as `sizeOf`: a pointer's storage is the target's business, so the IR
    // type declines to name a width and the frame accounting reads 0 — which
    // is why two pinned locals can share byte offset 0 and the printed size
    // still balances. An aggregate is its layout.
    u32 irWidth(String* ir)
        {
        if (ir == 0)
            return (u32)0;
        if (IRType.isAgg(ir))
            return layoutSizeOf(ir);
        return IRType.bytes(ir);
        }

    // Is this element spelling a PRIMITIVE? The answer decides the SHAPE of the
    // `_xtc_new_<T>` call — one argument or two — and the driver's stub
    // generator answers the same question from the symbol name alone, with no
    // types available. The two lists must agree; the original keeps its copy in
    // src/xtc/ir/XTIRElemKind.h. Bug 027 is what a disagreement looks like.
    bool isPrimElemName(String* nm)
        {
        if (nm == 0)
            return false;
        return nm.equals(String.withCString("pointer")) || nm.equals(String.withCString("bool")) || nm.equals(String.withCString("i8")) || nm.equals(String.withCString("u8")) || nm.equals(String.withCString("i16")) || nm.equals(String.withCString("u16")) || nm.equals(String.withCString("i32")) || nm.equals(String.withCString("u32")) || nm.equals(String.withCString("i64")) || nm.equals(String.withCString("u64")) || nm.equals(String.withCString("float")) || nm.equals(String.withCString("double")) || nm.equals(String.withCString("string"));
        }

    // The primitive helper name for a resolved element spelling: the one
    // `new float[N]` uses, or 0 for an aggregate or anything else with no
    // primitive helper. A pointer is `pointer` and an enum its integer.
    String* primElemNameFor(String* t)
        {
        if (t == 0 || t.byteLength() == 0)
            return (String*)0;
        if (Types.isPack(t))
            return String.withCString(Types.packWidth(t) <= (u32)8 ? "u8" : "u16");
        if (Types.isPointer(t))
            return String.withCString("pointer");
        if (isPrimElemName(t))
            return t;
        return enumBase(t);
        }

    // `Agg(N)` -> the size the table records for layout N.
    u32 layoutSizeOf(String* agg)
        {
        u32 id = (u32)0;
        for (u32 i = (u32)4; i < agg.byteLength(); i = i + (u32)1)
            {
            u8 c = agg.byteAt(i);
            if (c < (u8)'0' || c > (u8)'9')
                break;
            id = id * (u32)10 + (u32)(c - (u8)'0');
            }
        if (id >= _m.layouts().count())
            return (u32)0;
        return ((IRLayout*)_m.layouts().get(id)).size();
        }

    // A type's size, and the alignment its size is rounded up to. Struct fields
    // are naturally aligned per target (min(natural, the field cap) — blewit
    // #5; :packed keeps them tight), and the padding at the END means an
    // array of the struct strides the way the target's C compiler says.
    u32 sizeOf(String* t)
        {
        if (t == 0)
            return (u32)0;
        // A `^` is a PAIR — receiver and code — so it costs two pointers, not
        // one. Sizing it as a scalar leaves every ivar after it overlapping.
        if (isBoundSig(stripQual(t)))
            return astWidth(String.withCString("u8*")) * (u32)2;
        // An f4 array packs two elements to a byte, element 0 in the low
        // nibble: ceil(n / 2) bytes.
        if (Types.isF4Array(t))
            return (arrayCount(t) + (u32)1) / (u32)2;
        if (isArrayLike(t))
            return sizeOf(elementOf(t)) * arrayCount(t);
        Node* st = structDeclFor(t);
        if (st != 0)
            {
            bool pk = st.hasFlag((u32)NF_PACKED);
            u32 total = (u32)0;
            for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
                {
                String* ft = st.kid(i).op();
                u32 fa = pk ? (u32)1 : fieldAlignFor(ft);
                // An auto-zeroing FIELD (`callback`, `weak:T@`, `^`) carries two
                // hidden link words before its payload — the PAYLOAD is what
                // aligns. The IR layout builder (layoutFor) and the reference's
                // XTLayoutStructFields both reserve them; sizeOf did NOT, so
                // sizeof(S) and the array STRIDE (which is sizeOf(elem)) came
                // out 12 for a struct whose real IR layout is 16, and an array
                // of them overlapped every element after the first (bug 26, the
                // port half — the reference was already fixed).
                if (isWeakSlot(ft))
                    total = ((total + _ptrW + _ptrW) + fa - (u32)1) & ~(fa - (u32)1);
                else
                    total = (total + fa - (u32)1) & ~(fa - (u32)1);
                total = total + structFieldSize(ft);
                }
            u32 a = alignOf(t);
            return (total + a - (u32)1) & ~(a - (u32)1);
            }
        return astWidth(t);
        }

    // sizeOf in 64 bits, so a struct whose size passes 4 GB is seen rather
    // than wrapped (#1508). The same sums as sizeOf; as the reference's
    // byteWidth, which is 64-bit.
    u64 sizeOf64(String* t)
        {
        if (t == 0)
            return (u64)0;
        if (isBoundSig(stripQual(t)) || Types.isF4Array(t))
            return (u64)sizeOf(t);
        if (isArrayLike(t))
            return sizeOf64(elementOf(t)) * (u64)arrayCount(t);
        Node* st = structDeclFor(t);
        if (st != 0)
            {
            bool pk = st.hasFlag((u32)NF_PACKED);
            u64 total = (u64)0;
            for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
                {
                String* ft = st.kid(i).op();
                u64 fa = (u64)(pk ? (u32)1 : fieldAlignFor(ft));
                if (isWeakSlot(ft))
                    total = ((total + (u64)_ptrW + (u64)_ptrW) + fa - (u64)1) & ~(fa - (u64)1);
                else
                    total = (total + fa - (u64)1) & ~(fa - (u64)1);
                ClassInfo* vc = valueIvarClass(ft);
                total = total + (vc != 0 ? (u64)layoutSizeOf(vc.agg()) : sizeOf64(ft));
                }
            u64 a = (u64)alignOf(t);
            return (total + a - (u64)1) & ~(a - (u64)1);
            }
        return (u64)astWidth(t);
        }

    // Alignment a field of this type gets inside an UNPACKED aggregate: its
    // natural alignment capped at the target's field cap. One rule, shared by
    // struct layout, class instance layout and the tuple-return layout — the
    // mirror of the original's XTStructType.fieldAlignmentForType:.
    // A struct field of a class type held by value is the instance inline, as
    // an ivar held by value is (#579): its size is the instance's, and it
    // aligns as the pointer its header begins with (#756).
    u32 structFieldSize(String* ft)
        {
        ClassInfo* vc = valueIvarClass(ft);
        if (vc != 0)
            return layoutSizeOf(vc.agg());
        return sizeOf(ft);
        }

    u32 fieldAlignFor(String* t)
        {
        if (valueIvarClass(t) != 0)
            return _ptrW > _fieldCap ? _fieldCap : _ptrW;
        u32 a = alignOf(t);
        if (a > _fieldCap)
            a = _fieldCap;
        if (a == (u32)0)
            a = (u32)1;
        return a;
        }

    u32 alignOf(String* t)
        {
        if (isArrayLike(t))
            return alignOf(elementOf(t));
        // A class held by value is the instance inline, which begins with its
        // header pointer and aligns as one (#756).
        if (valueIvarClass(t) != 0 && _ptrW != (u32)0)
            return _ptrW;
        // A `^` is a PAIR of pointers, and aligns as one pointer — as the
        // reference lays it out. Its two-word width is a power of two, so the
        // rule below gave it double alignment: on arm9 and wasm32 a `^` field
        // after a u32 sat at 16 instead of 12, and every ivar after it moved,
        // so a library and a client built by different compilers disagreed
        // about the object's layout.
        if (isBoundSig(stripQual(t)) && _ptrW != (u32)0 && (_ptrW & (_ptrW - (u32)1)) == (u32)0)
            return _ptrW;
        Node* st = structDeclFor(t);
        if (st != 0)
            {
            // `:packed` — no alignment, so the size rounding above is a
            // no-op and a packed struct nested in a normal one contributes
            // alignment 1. The mirror of the original's XTStructAlignment.
            if (st.hasFlag((u32)NF_PACKED))
                return (u32)1;
            u32 a = (u32)1;
            for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
                {
                u32 fa = alignOf(st.kid(i).op());
                if (fa > a)
                    a = fa;
                }
            // The TAIL cap: m68k rounds sizeof to 2 (its C ABI); xt6502
            // keeps the pow2 rounding (cap 8) even though its fields pack.
            if (a > _tailCap)
                a = _tailCap;
            return a;
            }
        // A power-of-two width aligns to itself; anything else (a 3-byte
        // pointer, a 5-byte float) imposes nothing.
        u32 w = astWidth(t);
        if (w != (u32)0 && (w & (w - (u32)1)) == (u32)0)
            return w;
        return (u32)1;
        }

    // The layout index for an aggregate spelling. The FIELD types are resolved
    // before the layout is added, so a nested struct's layout lands in the
    // table first — the order the original produces.
    u32 layoutFor(String* spelling)
        {
        // An array of AUTO-ZEROING elements names its element's SLOT before
        // the cache is consulted, so a cache HIT still registers one. That
        // reads as a waste and is — but the layout table's contents are the
        // output, and the original leaves the orphan behind.
        String* preElem = (String*)0;
        if (isArrayLike(spelling) && isWeakSlot(elementOf(spelling)))
            preElem = weakSlotAggOf(elementOf(spelling));
        Object* have = _layoutIds.get((Hashable*)spelling);
        if (have != 0)
            return ((Number*)have).asU32();
        // A struct that reaches ITSELF — `struct _reent { __sFILE@ _stdin; }`
        // where `__sFILE` points back — has no index yet when the field that
        // needs it is spelled. It gets a placeholder, and completing the layout
        // rewrites every field that took one. (The index cannot simply be
        // reserved up front: the original adds a layout to the table AFTER its
        // fields, so the nested ones come first and the cycle's own index is
        // not known until its fields are done.)
        String* token = String.withCString("Agg(?");
        token.appendFormat("%ld", (i32)_layoutTick);
        token.appendCString(")");
        _layoutTick = _layoutTick + (u32)1;
        _layoutPending.set((Hashable*)spelling, (Object*)token);

        Array* offs = new Array();
        Array* tys = new Array();
        u32 size = (u32)0;
        IRLayout* arrayL = (IRLayout*)0;
        if (isArrayLike(spelling))
            {
            // The array form: the element and the count, each element at
            // `i * elementWidth`. This is the array's STORAGE; a subscript
            // decays to a pointer and strides by the element.
            String* elem = elementOf(spelling);
            u32 n = arrayCount(spelling);
            // An array of AUTO-ZEROING elements is an array of SLOTS: each
            // element carries its own two link words, because each is
            // independently threaded onto a referent's chain.
            bool weakElem = isWeakSlot(elem);
            String* eIr = weakElem ? preElem : irType(elem);
            u32 w = weakElem ? layoutSizeOf(eIr) : sizeOf(elem);
            // Past 4 GB the size wrapped, and the storage with it, while
            // .length kept the count (#293).
            // On x86-64 Linux a zero-filled global may be larger (#646); a
            // local or an initialised one is refused where it is declared.
            if ((u64)w * (u64)n > (u64)$FFFFFFFF && !_largeData)
                {
                String* m = String.withCString("an array of ");
                m.appendFormat("%u elements of %u bytes is %llu bytes, past 4 GB; allocate it with new T[n] (heap arrays take any size on the 64-bit targets)", n, w, (u64)w * (u64)n);
                errorAtNode(m, (Node*)0);
                }
            // An f4 array is its ceil(n / 2) bytes, two elements to each.
            if (Types.isF4Array(spelling))
                n = (n + (u32)1) / (u32)2;
            arrayL = IRLayout.array(eIr, n, w, (u32)1);
            size = w * n;
            }
        else
            {
            Node* st = structDeclFor(spelling);
            // Past 4 GB the size wrapped, and the storage with it (#1508), as
            // an array's did (#293).
            u64 big = sizeOf64(spelling);
            if (big > (u64)$FFFFFFFF)
                {
                String* m = String.withCString("struct ");
                m.appendFormat("%s is %llu bytes, past 4 GB; make its large array a pointer and allocate that with new T[n] (heap arrays take any size on the 64-bit targets)",
                               spelling.cString(), big);
                errorAtNode(m, (Node*)0);
                }
            bool pk = st.hasFlag((u32)NF_PACKED);
            u32 off = (u32)0;
            bool anyWeak = false;
            for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
                {
                String* ft = st.kid(i).op();
                u32 fa = pk ? (u32)1 : fieldAlignFor(ft);
                // An auto-zeroing FIELD carries the same two hidden link words
                // an ivar or a local's slot does — the runtime walks a chain
                // to zero it, and the chain has to live in real fields with
                // recorded offsets IMMEDIATELY before the payload. The PAYLOAD
                // is what aligns (mirror of XTLayoutStructFields: payload =
                // alignUp(off + links, fa)), so the links stay contiguous and
                // any pad falls before them.
                if (isWeakSlot(ft))
                    {
                    String* link = ptrTo(String.withCString("Void"));
                    u32 payload = ((off + _ptrW + _ptrW) + fa - (u32)1) & ~(fa - (u32)1);
                    offs.add((Object*)Number.with(payload - _ptrW - _ptrW));
                    tys.add((Object*)link);
                    offs.add((Object*)Number.with(payload - _ptrW));
                    tys.add((Object*)link);
                    off = payload;
                    anyWeak = true;
                    }
                else
                    {
                    off = (off + fa - (u32)1) & ~(fa - (u32)1);
                    }
                offs.add((Object*)Number.with(off));
                ClassInfo* fvc = valueIvarClass(ft);
                tys.add((Object*)(fvc != 0 ? fvc.agg() : irType(ft)));
                off = off + structFieldSize(ft);
                }
            // The declared size when nothing is auto-zeroing — which rounds
            // to the struct's alignment — and the summed one when something is,
            // because the link words are not in the declaration. The summed
            // total must ALSO be rounded to the struct's alignment, exactly as
            // the reference's XTStructType.byteWidth does, or an array of a
            // weak-holding struct whose last field leaves a sub-alignment tail
            // (S2 ends at 23, aligns to 24) strides one byte short (bug 26).
            if (anyWeak)
                {
                u32 a = alignOf(spelling);
                size = (off + a - (u32)1) & ~(a - (u32)1);
                }
            else
                {
                size = sizeOf(spelling);
                }
            }
        if (_failed)
            return (u32)0;

        IRLayout* L = arrayL != (IRLayout*)0 ? arrayL : IRLayout.with(size, (u32)1);
        if (arrayL == (IRLayout*)0)
            for (u32 i = (u32)0; i < offs.count(); i = i + (u32)1)
                L.addField(((Number*)offs.get(i)).asU32(), (String*)tys.get(i));
        u32 id = _m.addLayout(L);
        _layoutIds.set((Hashable*)spelling, (Object*)Number.with(id));
        _layoutPending.remove((Hashable*)spelling);
        patchPendingAgg(token, id);
        return id;
        }

    // `Agg(N)` for an aggregate spelling — or the placeholder, when the
    // spelling is one whose layout is still being built further up the stack.
    String* aggRefFor(String* spelling)
        {
        Object* pend = _layoutPending.get((Hashable*)spelling);
        if (pend != 0)
            return String.withString((String*)pend);
        u32 id = layoutFor(spelling);
        if (_failed)
            return String.withCString("Void");
        String* agg = String.withCString("Agg(");
        agg.appendFormat("%ld", (i32)id);
        agg.appendCString(")");
        return agg;
        }

    // Now that the cycle's layout has an index, every field spelled while it
    // did not gets it. Only layouts can hold one: a field type is the only
    // thing built during the fill.
    void patchPendingAgg(String* token, u32 id)
        {
        String* real = String.withCString("Agg(");
        real.appendFormat("%ld", (i32)id);
        real.appendCString(")");
        Array* ls = _m.layouts();
        for (u32 i = (u32)0; i < ls.count(); i = i + (u32)1)
            {
            IRLayout* L = (IRLayout*)ls.get(i);
            // An array has one element type: patched once, not once per element.
            u32 nk = L.isArray() ? (L.fieldCount() > (u32)0 ? (u32)1 : (u32)0) : L.fieldCount();
            for (u32 k = (u32)0; k < nk; k = k + (u32)1)
                {
                String* t = L.typeAt(k);
                if (t == 0)
                    continue;
                String* copy = String.withString(t);
                if (copy.replaceOccurrences(token, real) != (u32)0)
                    L.setTypeAt(k, copy);
                }
            }
        }

    // Whether the type a pointer points to is a class or a struct with a field
    // of this name (a class's inherited ones included).
    bool pointeeHasField(String* pt, String* name)
        {
        String* t = pointeeOf(pt);
        if (t == (String*)0)
            return false;
        ClassInfo* ci = classResolving(t);
        if (ci != (ClassInfo*)0)
            return ci.ivarType().get((Hashable*)name) != (Object*)0;
        Node* st = structDeclFor(t);
        return st != (Node*)0 && fieldTypeOf(st, name) != (String*)0;
        }

    // The index of a struct's field, and its declared type. -1 when the struct
    // has no such field.
    // The DECLARED type of a named field. Looked up by name rather than by
    // the layout index, which an auto-zeroing field in front of it has moved.
    String* fieldTypeOf(Node* st, String* member)
        {
        for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
            if (st.kid(i).name().equals(member))
                return st.kid(i).op();
        return (String*)0;
        }

    // The FIELD index a member has in the laid-out struct, which is not its
    // position among the declarations: an auto-zeroing field in front of it
    // occupies three, not one.
    i32 fieldIndexOf(Node* st, String* member)
        {
        u32 idx = (u32)0;
        for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
            {
            if (isWeakSlot(st.kid(i).op()))
                idx = idx + (u32)2;
            if (st.kid(i).name().equals(member))
                return (i32)idx;
            idx = idx + (u32)1;
            }
        return (i32)-1;
        }

    String* stripQual(String* s)
        {
        // A collection's ELEMENT annotation comes off here too: `Array<String>*`
        // is an `Array*` as far as IR is concerned, because typed collections
        // are erased. The element type only ever mattered to sema.
        String* t = Node.stripElem(s);
        while (true)
            {
            u32 c = String.notFound();
            for (u32 i = (u32)0; i < t.byteLength(); i = i + (u32)1)
                if (t.byteAt(i) == (u8)':')
                    c = i;
            if (c == String.notFound())
                return t;
            t = t.substringFromByte(c + (u32)1);
            }
        return t;
        }

    bool isName(String* s, string lit)
        {
        if (s == 0)
            return false;
        u32 i = (u32)0;
        while (lit[i] != (u8)0)
            {
            if (i >= s.byteLength())
                return false;
            if (s.byteAt(i) != lit[i])
                return false;
            i = i + (u32)1;
            }
        return i == s.byteLength();
        }

    // ── emission ─────────────────────────────────────────────────────────
    IRValue* emit(String* mnemonic, String* resultTy, Array* operands)
        {
        IRInsn* i = IRInsn.with(mnemonic);
        // A VOID result is no result: `(void)p` is a conversion whose value
        // nothing can name, and giving it a number would print a definition
        // of a value of no type.
        IRValue* r = (IRValue*)0;
        if (!isName(resultTy, "Void"))
            {
            r = new IRValue(resultTy);
            i.setRes(r);
            }
        for (u32 k = (u32)0; k < operands.count(); k = k + (u32)1)
            i.add((IROperand*)operands.get(k));
        _blk.add(i);
        return r;
        }

    // The value is an i64: this was the LAST 32-bit narrowing in the literal
    // path, and with the token and AST payloads widened it was the only reason
    // `1000000000000` still arrived as its low half.
    IRValue* constOf(i64 v, String* astTy)
        {
        Array* ops = new Array();
        String* ty = irType(astTy);
        // The payload is the literal's 64 bits, as the reference writes it: a
        // u64 at or above 2^63 (#709) is `#-1:U64`, its type saying how the
        // bits read. Spelled as a magnitude here, the two compilers' IR and
        // assembly differed (`mov rax, 18446744073709551615` against -1).
        ops.add((Object*)IROperand.immI(v, ty));
        return emit(String.withCString("Const"), ty, ops);
        }

    bool isFloatIr(String* t)
        {
        return IRType.isFloat(t);
        }

    bool isPtrIr(String* t)
        {
        return IRType.isPtr(t);
        }

    // ── coercion ─────────────────────────────────────────────────────────
    // The one place a value changes type. Widening is ZExt or SExt by the
    // SOURCE's signedness — a signed narrow value keeps its sign — and
    // narrowing is always a Trunc.
    // Ownership follows the value THROUGH a coercion. A +1 temporary coerced
    // to another type — an upcast to `Object@`, a crossing into a banked
    // pointer — becomes a NEW IR value, and the pending registration has to
    // move onto it. Left behind, the original stays pending and is released
    // while the value that is actually live is not.
    IRValue* coerce(IRValue* v, String* from, String* to)
        {
        IRValue* r = coerceImpl(v, from, to);
        if (r != v)
            retargetOwnedTemp(v, r);
        return r;
        }

    IRValue* coerceImpl(IRValue* v, String* from, String* to)
        {
        if (v == 0 || from == 0 || to == 0)
            return v;
        if (Types.isPack(stripQual(from)) || Types.isPack(stripQual(to)))
            {
            IRValue* pv = coercePack(v, stripQual(from), stripQual(to));
            if (pv != 0)
                return pv;
            }
        // A plain function pointer reaching a `^` WIDENS into the pair: the
        // recv word carries the code address and the code word a trampoline
        // that jumps through it. Same rule wherever it lands — a parameter, a
        // local, an ivar — which is what lets a free function and a bound
        // method share one type with no second ABI.
        if (isBoundSig(stripQual(to)) && isFnPointer(from))
            {
            refuseVariadicWiden(v, from);
            return widenToBound(v, to);
            }
        // `(callback SIG)(p)` where p is a raw CODE address — a function pointer
        // received from C (signal()'s old handler, dlsym). Build a REAL
        // {recv=p, code=trampoline} pair, using the DESTINATION signature's
        // trampoline, so it can be called — instead of the null pair below
        // (c2xc 14). recv is the code address, as for a widened free function.
        if (isBoundSig(stripQual(to)) && !isBoundSig(stripQual(from)) && !isFnPointer(from) && Types.isPointer(from))
            return widenToBound(v, to);
        // A callback VALUE to a pointer/integer — its code address is the recv
        // word (field 0). `(pointer)f` on a callback variable (c2xc 13). Extract
        // it and let the normal path coerce the pointer to `to`; without this the
        // 16-byte pair was reinterpreted whole.
        // Guard on the VALUE being an Agg, not just the spelling: a `^`-typed
        // expression can already have lowered to a scalar (`!(f == 0)` is a
        // Bool), and AggExtract on that is nonsense — it made the whole file
        // give up.
        if (isBoundSig(stripQual(from)) && !isBoundSig(stripQual(to)) && isAggIr(v.ty()))
            {
            String* pv = ptrTo(String.withCString("Void"));
            Array* eops = new Array();
            eops.add((Object*)IROperand.useVal(v));
            eops.add((Object*)IROperand.immI((i32)0, String.withCString("U16")));
            v = emit(String.withCString("AggExtract"), pv, eops);
            // A widened function's word is tagged, (fn << 1) | 1 (#1249):
            // the code address is that shifted back. A bound method's is its
            // object, as it was.
            if (tagsWidened())
                v = untagWidenedWord(v);
            from = String.withCString("pointer");
            }
        // An INTEGER reaching a `^` is the null pair: `a = 0` clears both
        // words. There is no scalar zero of a pair type, so the value in hand
        // is discarded and two null pointers are built instead.
        if (isBoundSig(stripQual(to)) && !isBoundSig(stripQual(from)) && !isFnPointer(from) && !Types.isPointer(from))
            {
            String* ptrT = ptrTo(String.withCString("Void"));
            Array* zo = new Array();
            zo.add((Object*)IROperand.immI((i32)0, ptrT));
            IRValue* z = emit(String.withCString("Const"), ptrT, zo);
            Array* bops = new Array();
            bops.add((Object*)IROperand.useVal(z));
            bops.add((Object*)IROperand.useVal(z));
            return emit(String.withCString("AggBuild"), irType(to), bops);
            }
        String* b = irType(to);
        // Nothing to do when the two types are the same SHAPE — same domain,
        // same width, same signedness. Same-IR-type is not the test: `Foo@`
        // and `Foo` both lower to Ptr(Agg(N)), and the original still marks
        // the crossing with a Bitcast, because one is a pointer type and the
        // other is a class.
        if (Types.isFloating(from) == Types.isFloating(to) && Types.isPointer(from) == Types.isPointer(to) && astWidth(from) == astWidth(to) && Types.isSigned(from) == Types.isSigned(to))
            return v;
        // A pointer is never RESIZED, it is re-interpreted. Crossing into or
        // out of the integer domain names the crossing — `(u16)p` is a
        // PtrToInt, not a truncation. Pointer to pointer is a Bitcast: the
        // bits do not move, but what they are said to point at does. A CLASS
        // counts as a pointer here even though its AST type is not one, which
        // is why `(Foo)fooPtr` marks the crossing rather than passing through.
        // An ARRAY is not a pointer, however it lowers. Its bare name DECAYS
        // to an address, so the VALUE is a pointer while the TYPE is not —
        // and `(u16)arr` is a narrowing of that address (Trunc via the width
        // path below), not a crossing out of the pointer domain.
        bool aPtr = Types.isPointer(from) || (isPtrIr(v.ty()) && !isArrayLike(from));
        bool bPtr = Types.isPointer(to) || isPtrIr(b);
        if (aPtr || bPtr)
            {
            Array* pops = new Array();
            pops.add((Object*)IROperand.useVal(v));
            if (aPtr && bPtr)
                return emit(String.withCString("Bitcast"), b, pops);
            // A decayed array (the value is ALREADY a pointer) reaching a
            // POINTER target is a reinterpret — Bitcast, never IntToPtr. An
            // IntToPtr treats the operand as an integer and mangles the live
            // pointer, so `i32* p = arr;` dereferenced garbage (c2xc 03). This
            // is the one case aPtr is false (array-like source) yet the target
            // and the value in hand are both pointers.
            if (bPtr && isPtrIr(v.ty()))
                return emit(String.withCString("Bitcast"), b, pops);
            // A pointer becoming a Bool is its truth, `p != null`: a
            // PtrToInt to Bool keeps the low byte only, so a callback whose
            // receiver's address ends in a zero byte (most of them on
            // wasm32) read as false on the right of `&&` (#1123).
            if (aPtr && isPtrIr(v.ty()) && b.equals(String.withCString("Bool")))
                return cmpPtrNull(v, String.withCString("NE"));
            if (aPtr)
                return emit(String.withCString("PtrToInt"), b, pops);
            return emit(String.withCString("IntToPtr"), b, pops);
            }
        // Whether this is a FLOAT conversion is decided by the value in hand,
        // not by what the analyser called the expression. A comparison's AST
        // type is its OPERAND type — `gA < gB` says `float` — while the value
        // it produced is a one-byte Bool. Asking the AST emitted an FpToUI on
        // a boolean.
        bool aF = isFloatIr(v.ty());
        bool bF = isFloatIr(b);
        // Crossing between the integer and float domains is a conversion, not
        // a resize: the bit pattern changes completely.
        if (aF || bF)
            {
            Array* fops = new Array();
            fops.add((Object*)IROperand.useVal(v));
            if (aF && bF)
                {
                bool wider = astWidth(to) > astWidth(from);
                return emit(String.withCString(wider ? "FpExt" : "FpTrunc"), b, fops);
                }
            if (bF)
                return emit(String.withCString(Types.isSigned(from) ? "SIToFp" : "UIToFp"), b, fops);
            return emit(String.withCString(Types.isSigned(to) ? "FpToSI" : "FpToUI"), b, fops);
            }
        // Same reasoning as the float gate: the WIDTH is the value's, not the
        // spelling's. A Bool is one unsigned byte whatever the analyser called
        // the expression that produced it.
        bool srcBool = IRType.is(v.ty(), tyBool);
        // astWidth, not Types.byteWidth: an ENUM's width is its members', and
        // the scalar table has never heard of the name. An ARRAY's is the
        // whole array — which is what makes `(u16)arr` a narrowing.
        u32 aw = srcBool ? (u32)1 : (isArrayLike(from) ? sizeOf(from) : astWidth(from));
        u32 bw = isArrayLike(to) ? sizeOf(to) : astWidth(to);
        Array* ops = new Array();
        ops.add((Object*)IROperand.useVal(v));
        if (bw > aw)
            {
            bool sgnSrc = !srcBool && Types.isSigned(from);
            return emit(String.withCString(sgnSrc ? "SExt" : "ZExt"), b, ops);
            }
        if (bw < aw)
            return emit(String.withCString("Trunc"), b, ops);
        // Same width, different signedness. The bits do not move, but the
        // TYPE does, and the IR says so: `(i16)u16val` is a Bitcast. Leaving
        // the value alone would hand the next instruction an operand whose
        // printed type contradicts its use.
        return emit(String.withCString("Bitcast"), b, ops);
        }

    // ── expressions ──────────────────────────────────────────────────────
    // `a && b` evaluates b only when a was true, so it is control flow: the
    // false answer is materialised on the way in and the phi at the join
    // picks whichever edge arrived.
    IRValue* lowerShortCircuit(Node* n)
        {
        bool isAnd = isName(n.op(), "&&");
        IRValue* l = lowerExpr(n.kid((u32)0));
        if (_failed)
            return (IRValue*)0;
        // The left side is a branch condition: a float is tested as one (see
        // lowerCondition).
        if (isFloatIr(l.ty()))
            l = truthTest(l);
        // A callback is a pair: its truth is its first word's, as `if (cb)`
        // tests it. A branch on the pair itself tested where the pair is, so
        // an unset callback on the left was true on wasm32 (#1123).
        if (isAggIr(l.ty()) && isBoundSig(stripQual(n.kid((u32)0).ty())))
            l = coerce(l, n.kid((u32)0).ty(), String.withCString("bool"));

        String* prefix = blockPrefix();
        String* rn = String.withString(prefix);
        rn.appendCString(isAnd ? "_and_rhs" : "_or_rhs");
        String* jn = String.withString(prefix);
        jn.appendCString(isAnd ? "_and_join" : "_or_join");
        IRBlock* rhsB = addBlock(rn);
        IRBlock* joinB = addBlock(jn);

        // The short-circuit ANSWER — false for `&&`, true for `||` — is
        // computed before the branch, on the edge that skips the right side.
        Array* cops = new Array();
        cops.add((Object*)IROperand.immI(isAnd ? (i32)0 : (i32)1, String.withCString("Bool")));
        IRValue* shortAns = emit(String.withCString("Const"), String.withCString("Bool"), cops);
        IRBlock* entryB = _blk;

        IRInsn* cb = IRInsn.with(String.withCString("CondBranch"));
        cb.add(IROperand.useVal(l));
        cb.add(IROperand.block(isAnd ? rhsB : joinB));
        cb.add(IROperand.block(isAnd ? joinB : rhsB));
        _blk.setTerm(cb);

        _blk = rhsB;
        _condDepth = _condDepth + (u32)1;
        enterArm();
        IRValue* r = lowerExpr(n.kid((u32)1));

        _condDepth = _condDepth - (u32)1;
        if (_failed)
            return (IRValue*)0;
        // The right side becomes the answer, so it has to BE a boolean — but
        // a comparison already is one, and forcing a cast onto it emits an
        // instruction the original does not.
        IRValue* rb = truthTest(r);
        if (rb == (IRValue*)0)
            rb = coerce(r, n.kid((u32)1).ty(), String.withCString("bool"));
        // The `+1` temps born in THIS arm are released before it branches away.
        // They are live on this path only, and a short-circuit arm's value is a
        // Bool — so unlike a ternary arm, none of them can BE the result. Left
        // pending they would leak, and the runtime's refcount is a u16 that
        // WRAPS (private:docs/bugs/025).
        releaseOwnedTempsAtDepth(_condDepth + (u32)1);
        IRBlock* rhsExit = _blk;
        IRInsn* br = IRInsn.with(String.withCString("Branch"));
        br.add(IROperand.block(joinB));
        rhsExit.setTerm(br);

        _blk = joinB;
        IRInsn* phi = IRInsn.with(String.withCString("Phi"));
        IRValue* res = new IRValue(String.withCString("Bool"));
        phi.setRes(res);
        bool entryFirst = blockIndex(entryB) <= blockIndex(rhsExit);
        phi.add(IROperand.block(entryFirst ? entryB : rhsExit));
        phi.add(IROperand.useVal(entryFirst ? shortAns : rb));
        phi.add(IROperand.block(entryFirst ? rhsExit : entryB));
        phi.add(IROperand.useVal(entryFirst ? rb : shortAns));
        joinB.addPhi(phi);
        return res;
        }

    // `c ? a : b` is an `if` that yields a value: an arm each, and a phi.
    IRValue* lowerTernary(Node* n)
        {
        IRValue* cond = lowerCondition(n.kid((u32)0));
        if (_failed)
            return (IRValue*)0;
        // In a `:constantTime` function a ternary on values is a Select, at
        // every level, never a branch on its condition (#1040, rule 1): both
        // arms are computed. Only where both arms are pure (ctPureExpr) and
        // the result is a plain integer, float or bool; any other ternary
        // keeps its arms apart, and -Wct-audit names it.
        if (_fn != 0 && _fn.constantTime() && ctPureExpr(n.kid((u32)1), (u32)0) && ctPureExpr(n.kid((u32)2), (u32)0))
            {
            String* rt = n.ty();
            String* irT = irType(rt);
            if (irT != 0 && (IRType.isInt(irT) || IRType.isFloat(irT) || IRType.is(irT, tyBool)))
                {
                IRValue* a = lowerExpr(n.kid((u32)1));
                if (_failed)
                    return (IRValue*)0;
                a = coerce(a, n.kid((u32)1).ty(), rt);
                IRValue* b = lowerExpr(n.kid((u32)2));
                if (_failed)
                    return (IRValue*)0;
                b = coerce(b, n.kid((u32)2).ty(), rt);
                Array* sops = new Array();
                sops.add((Object*)IROperand.useVal(cond));
                sops.add((Object*)IROperand.useVal(a));
                sops.add((Object*)IROperand.useVal(b));
                return emit(String.withCString("Select"), irT, sops);
                }
            }
        String* prefix = blockPrefix();
        String* tn = String.withString(prefix);
        tn.appendCString("_tern_then");
        String* en = String.withString(prefix);
        en.appendCString("_tern_else");
        String* jn = String.withString(prefix);
        jn.appendCString("_tern_join");
        IRBlock* thenB = addBlock(tn);
        IRBlock* elseB = addBlock(en);
        IRBlock* joinB = addBlock(jn);

        IRInsn* cb = IRInsn.with(String.withCString("CondBranch"));
        cb.add(IROperand.useVal(cond));
        cb.add(IROperand.block(thenB));
        cb.add(IROperand.block(elseB));
        _blk.setTerm(cb);

        String* ty = n.ty();
        _blk = thenB;
        _condDepth = _condDepth + (u32)1;
        enterArm();
        u32 markA = _ownedTemps == 0 ? (u32)0 : _ownedTemps.count();
        IRValue* a = lowerExpr(n.kid((u32)1));
        if (_failed)
            {
            _condDepth = _condDepth - (u32)1;
            return (IRValue*)0;
            }
        a = coerce(a, n.kid((u32)1).ty(), ty);
        a = valueArmEnd(a, ty, n.kid((u32)1));
        a = ownedArmEnd(a, ty, markA);
        _condDepth = _condDepth - (u32)1;
        IRBlock* thenExit = _blk;

        _blk = elseB;
        _condDepth = _condDepth + (u32)1;
        enterArm();
        u32 markB = _ownedTemps == 0 ? (u32)0 : _ownedTemps.count();
        IRValue* b = lowerExpr(n.kid((u32)2));
        if (_failed)
            {
            _condDepth = _condDepth - (u32)1;
            return (IRValue*)0;
            }
        b = coerce(b, n.kid((u32)2).ty(), ty);
        b = valueArmEnd(b, ty, n.kid((u32)2));
        b = ownedArmEnd(b, ty, markB);
        _condDepth = _condDepth - (u32)1;
        IRBlock* elseExit = _blk;

        // OWNERSHIP OF THE ARMS (private:docs/bugs/081).
        //
        // An arm that produced a `+1` temp registered it at the arm's
        // conditional depth, and flushOwnedTemps only releases temps recorded
        // at the CURRENT depth — rightly, since at the join it cannot know
        // which arm ran. So the temp was never released by anyone:
        // `p = c ? new Probe() : new Probe();` leaked every object.
        //
        // The fix is to make the ternary's RESULT the owned thing. Each arm's
        // temp stops being independently pending, and the phi is registered at
        // the OUTER depth, where the enclosing statement's flush (or whatever
        // binding adopts it) can see it.
        //
        // When only ONE arm is owned the paths disagree — +1 down one, +0 down
        // the other — and releasing the join would over-release the borrowed
        // side. So the borrowed arm is RETAINED in its own block, making both
        // paths +1 and the single release at the join correct either way.
        bool ownA = isOwnedTemp(a);
        bool ownB = isOwnedTemp(b);
        bool armOwned = (ownA || ownB) && isClassPointer(ty);
        if (armOwned)
            {
            IRBlock* save = _blk;
            if (ownA)
                {
                consumeOwnedTemp(a);
                }
            else
                {
                _blk = thenExit;
                refOp(String.withCString("Retain"), a);
                }
            if (ownB)
                {
                consumeOwnedTemp(b);
                }
            else
                {
                _blk = elseExit;
                refOp(String.withCString("Retain"), b);
                }
            _blk = save;
            }

        // Both arms end here, after the retain above, as the reference ends
        // them: under -fcheck-freed that retain is checked like any other,
        // which a block already ended would not let it be (#2000).
        IRInsn* b1 = IRInsn.with(String.withCString("Branch"));
        b1.add(IROperand.block(joinB));
        thenExit.setTerm(b1);
        IRInsn* b2 = IRInsn.with(String.withCString("Branch"));
        b2.add(IROperand.block(joinB));
        elseExit.setTerm(b2);

        _blk = joinB;
        IRInsn* phi = IRInsn.with(String.withCString("Phi"));
        IRValue* res = new IRValue(irType(ty));
        phi.setRes(res);
        // Ordered by the PREDECESSOR's index, not by which arm was written
        // first — an arm that grew blocks of its own (a static-init guard,
        // say) exits from a later block than the other arm's, and the phi has
        // to read in the order the verifier walks predecessors.
        Array* tb = new Array();
        Array* tv = new Array();
        tb.add((Object*)thenExit);
        tv.add((Object*)a);
        tb.add((Object*)elseExit);
        tv.add((Object*)b);
        sortEdgesByBlock(tb, tv);
        rebuildPhi(phi, tb, tv);
        checkPhiIncoming(res, a, n.kid((u32)1));
        checkPhiIncoming(res, b, n.kid((u32)2));
        joinB.addPhi(phi);
        // Registered HERE, at the outer depth, so the enclosing statement can
        // release it — or a binding can adopt it and consume the registration.
        if (armOwned)
            noteOwnedTemp(res, ty);
        // …and an instance of an owning class, which each arm made one of.
        ClassInfo* tci = valueClassOf(ty);
        if (tci != 0 && stackDeallocSym(tci) != (String*)0 && isPtrIr(res.ty()))
            noteValueTemp(res, tci);
        return res;
        }

    // `-x` is a Neg, `~x` a Not, and `!x` a comparison against false —
    // there is no boolean-negate instruction, and there does not need to be.
    // ── Small floats (f16, bf16, f8 and their packs) ────────────────────
    // A small float is its bit pattern in the IR, a U16 (f16 and its packs)
    // or a U8 (f8 and its). Every conversion and operation is a call of
    // FloatPack.xc, which the front end imports into a unit that uses one of
    // the types; each call takes the pack's exponent and mantissa widths as
    // two u32 arguments, and a pack that is not ieee, or is unsigned, calls
    // FloatPackKinds.xc's routine of the same name with a `k` added, which
    // takes its kind word as a third. The routines carry every pattern as a
    // u16. As the reference.
    static String* packIr(String* pack)
        {
        return String.withCString(Types.packWidth(pack) <= (u32)8 ? "U8" : "U16");
        }

    // Is v a pack's pattern (its IR type)?
    static bool isPackValue(IRValue* v, String* pack)
        {
        return v.ty().equals(Lower.packIr(pack));
        }

    IRValue* packConst(u32 bits, String* pack)
        {
        return constOf((i64)bits, String.withCString(Types.packWidth(pack) <= (u32)8 ? "u8" : "u16"));
        }

    IRValue* packCall(string name, Array* args, String* irRet)
        {
        String* sym = runtimeHelper(String.withCString(name));
        String* op = String.withCString("Call");
        String* conv = String.withCString("CallConv::Standard");
        IRSymbol* callee = symbolNamed(sym);
        if (callee != 0 && callee.cloaked())
            {
            op = String.withCString("CallCloaked");
            conv = String.withCString("CallConv::Cloaked");
            }
        else if (callee != 0 && callee.banked())
            {
            op = String.withCString("CallBanked");
            conv = String.withCString("CallConv::Banked");
            }
        IRInsn* c = IRInsn.with(op);
        c.add(IROperand.sym(sym));
        for (u32 i = 0; i < args.count(); i++)
            c.add(IROperand.useVal((IRValue*)args.get(i)));
        c.add(IROperand.useVal(_mem));
        IRValue* r = new IRValue(irRet);
        c.setRes(r);
        IRValue* nm = new IRValue(String.withCString("Mem"));
        c.setMemRes(nm);
        c.setCc(conv);
        _blk.add(c);
        _mem = nm;
        return r;
        }

    // The call with the pack's widths appended, and its kind word for a pack
    // FloatPackKinds.xc's routines take.
    IRValue* packCallOf(string name, Array* args, String* pack, String* irRet)
        {
        args.add((Object*)constOf((i64)Types.packExp(pack), String.withCString("u32")));
        args.add((Object*)constOf((i64)Types.packMant(pack), String.withCString("u32")));
        u32 flags = Types.packFlags(pack);
        if (flags != (u32)0)
            {
            args.add((Object*)constOf((i64)flags, String.withCString("u32")));
            String* kname = String.withCString(name);
            kname.appendCString("k");
            return packCall(kname.cString(), args, irRet);
            }
        return packCall(name, args, irRet);
        }

    // A routine that rounds to a pack: its u16 result, narrowed for an f8.
    IRValue* packResultCallOf(string name, Array* args, String* pack)
        {
        IRValue* r = packCallOf(name, args, pack, String.withCString("U16"));
        if (Types.packWidth(pack) <= (u32)8)
            {
            Array* to = new Array();
            to.add((Object*)IROperand.useVal(r));
            r = emit(String.withCString("Trunc"), String.withCString("U8"), to);
            }
        return r;
        }

    // ── f16 and bf16 across the C ABI ───────────────────────────────────
    // The two packs C has; every other pack, f8 among them, crosses as its
    // bit pattern, the integer it is in xc. C passes a _Float16 or __bf16
    // where it passes a float, its bits in the
    // low half of the register (an FP register on arm64, x86-64 and win64, a
    // core register under arm9's soft-float convention). A function C calls
    // or is called by (a C import, a bodyless variadic, an `extern` function)
    // takes and returns a pack as that carrier, an F32 or U32 holding the
    // pattern zero-extended; inside xc the value stays a U16. The symbol marks
    // each such parameter `half_<i>` and the result `half_ret`, which is what
    // the arm64 back end reads to pack a stack-passed one in two bytes, as
    // Darwin does. As the reference.
    bool cPackFn(Node* d)
        {
        if (d == 0 || _cPackCarrier.byteLength() == 0 || isMultiReturn(d.op()))
            return false;
        if (d.hasFlag((u32)NF_CABI) || d.hasFlag((u32)NF_EXTERN))
            return true;
        return d.hasFlag((u32)NF_VARARGS) && fnBodyOf(d) == 0;
        }

    // The IR type a value of AST type t travels as to or from such a function.
    String* cPackIrType(String* t)
        {
        if (Types.isCPack(stripQual(t)))
            return _cPackCarrier;
        return irType(t);
        }

    // A pack's pattern as the carrier C reads it from.
    IRValue* packToCarrier(IRValue* v)
        {
        Array* zo = new Array();
        zo.add((Object*)IROperand.useVal(v));
        IRValue* w = emit(String.withCString("ZExt"), String.withCString("U32"), zo);
        if (!isName(_cPackCarrier, "F32"))
            return w;
        Array* bo = new Array();
        bo.add((Object*)IROperand.useVal(w));
        return emit(String.withCString("Bitcast"), String.withCString("F32"), bo);
        }

    // The pattern back out of a carrier: its low 16 bits.
    IRValue* packFromCarrier(IRValue* v)
        {
        IRValue* w = v;
        if (IRType.is(v.ty(), tyF32))
            {
            Array* bo = new Array();
            bo.add((Object*)IROperand.useVal(v));
            w = emit(String.withCString("Bitcast"), String.withCString("U32"), bo);
            }
        Array* to = new Array();
        to.add((Object*)IROperand.useVal(w));
        return emit(String.withCString("Trunc"), String.withCString("U16"), to);
        }

    // Marks the symbol of a function that passes packs by C's convention.
    void markCPacks(IRSymbol* fsym, Node* d)
        {
        u32 pi = 0;
        for (u32 i = 0; i < d.kidCount(); i++)
            {
            Node* p = d.kid(i);
            if (p.kind() != (u16)nkParam)
                continue;
            if (Types.isCPack(stripQual(p.op())))
                fsym.setAttr(String.withFormat("half_%u", pi), true);
            pi++;
            }
        if (Types.isCPack(stripQual(firstReturn(d.op()))))
            fsym.setAttr(String.withCString("half_ret"), true);
        }

    // A pack's value as an f32, which holds it exactly.
    IRValue* packToF32(IRValue* v, String* pack)
        {
        if (Types.packWidth(pack) <= (u32)8)
            {
            Array* zo = new Array();
            zo.add((Object*)IROperand.useVal(v));
            v = emit(String.withCString("ZExt"), String.withCString("U16"), zo);
            }
        Array* a = new Array();
        a.add((Object*)v);
        return packCallOf("_xt_fpk_unpack", a, pack, String.withCString("F32"));
        }

    // An f32 rounded to a pack.
    IRValue* packFromF32(IRValue* v, String* pack)
        {
        Array* a = new Array();
        a.add((Object*)v);
        return packResultCallOf("_xt_fpk_pack_f32", a, pack);
        }

    IRValue* packExtend(IRValue* v, String* irTo, bool sgn)
        {
        if (v.ty().equals(irTo))
            return v;
        Array* o = new Array();
        o.add((Object*)IROperand.useVal(v));
        if (irWidth(v.ty()) == irWidth(irTo))
            return emit(String.withCString("Bitcast"), irTo, o);
        return emit(String.withCString(sgn ? "SExt" : "ZExt"), irTo, o);
        }

    // The AST spelling of a scalar IR type, for an argument whose parameter is
    // known only by its IR type.
    static String* astOfScalarIr(String* t)
        {
        if (IRType.is(t, tyI8)) return String.withCString("i8");
        if (IRType.is(t, tyU8)) return String.withCString("u8");
        if (IRType.is(t, tyI16)) return String.withCString("i16");
        if (IRType.is(t, tyU16)) return String.withCString("u16");
        if (IRType.is(t, tyI32)) return String.withCString("i32");
        if (IRType.is(t, tyU32)) return String.withCString("u32");
        if (IRType.is(t, tyI64)) return String.withCString("i64");
        if (IRType.is(t, tyU64)) return String.withCString("u64");
        if (IRType.is(t, tyF32)) return String.withCString("float");
        if (IRType.is(t, tyF64)) return String.withCString("double");
        if (IRType.is(t, tyBool)) return String.withCString("bool");
        return (String*)0;
        }

    // Conversions with a small float on either side: C23's rules for
    // _Float16, with an out-of-range float-to-integer conversion saturating
    // and NaN giving 0. 0 when neither side is one. As the reference's
    // coercePack:fromType:toType:location:.
    IRValue* coercePack(IRValue* v, String* from, String* to)
        {
        // A comparison is a Bool whatever its operands were.
        if (Types.isPack(from) && IRType.is(v.ty(), tyBool))
            from = String.withCString("bool");
        if (!Types.isPack(from) && !Types.isPack(to))
            return (IRValue*)0;
        if (from.equals(to))
            return v;
        if (Types.isPack(from))
            {
            if (isName(to, "bool"))
                {
                // Nonzero, NaN included: everything but the two zeros. An
                // unsigned scale has no zero, so every value is true.
                if (Types.packUnsigned(from))
                    return constOf((i64)1, String.withCString("bool"));
                Array* ao = new Array();
                ao.add((Object*)IROperand.useVal(v));
                ao.add((Object*)IROperand.useVal(packConst(Types.packSignBit(from) - (u32)1, from)));
                IRValue* mag = emit(String.withCString("And"), Lower.packIr(from), ao);
                IRValue* zero = packConst(0, from);
                IRInsn* c = IRInsn.with(String.withCString("ICmp"));
                c.setRes(new IRValue(String.withCString("Bool")));
                c.setPred(String.withCString("NE"));
                c.add(IROperand.useVal(mag));
                c.add(IROperand.useVal(zero));
                _blk.add(c);
                return c.res();
                }
            IRValue* f = packToF32(v, from);
            if (Types.isPack(to))
                return packFromF32(f, to);
            if (isName(to, "float"))
                return f;
            if (isName(to, "double"))
                {
                Array* xo = new Array();
                xo.add((Object*)IROperand.useVal(f));
                return emit(String.withCString("FpExt"), String.withCString("F64"), xo);
                }
            if (!(Types.isInteger(to) || Types.isEnumName(to)))
                return coerceImpl(v, String.withCString(Types.packWidth(from) <= (u32)8 ? "u8" : "u16"), to);
            u32 w = astWidth(to);
            bool sgn = Types.isSigned(to);
            Array* args = new Array();
            args.add((Object*)f);
            string helper = "_xt_fpk_sat_u32";
            String* rt = String.withCString("u32");
            if (w >= 8 && sgn)
                {
                helper = "_xt_fpk_sat_i64";
                rt = String.withCString("i64");
                args.add((Object*)constOf((i64)-9223372036854775807 - (i64)1, rt));
                args.add((Object*)constOf((i64)9223372036854775807, rt));
                }
            else if (w >= 8)
                {
                helper = "_xt_fpk_sat_u64";
                rt = String.withCString("u64");
                Array* mo = new Array();
                mo.add((Object*)IROperand.immI((i64)-1, String.withCString("U64")));
                args.add((Object*)emit(String.withCString("Const"), String.withCString("U64"), mo));
                }
            else if (sgn)
                {
                i64 hi = w == 1 ? (i64)127 : (w == 2 ? (i64)32767 : (i64)2147483647);
                helper = "_xt_fpk_sat_i32";
                rt = String.withCString("i32");
                args.add((Object*)constOf(0 - hi - 1, rt));
                args.add((Object*)constOf(hi, rt));
                }
            else
                {
                i64 uhi = w == 1 ? (i64)255 : (w == 2 ? (i64)65535 : (i64)4294967295);
                args.add((Object*)constOf(uhi, rt));
                }
            IRValue* r = packCall(helper, args, irType(rt));
            if (w < 4)
                {
                Array* to2 = new Array();
                to2.add((Object*)IROperand.useVal(r));
                r = emit(String.withCString("Trunc"), irType(to), to2);
                }
            return r;
            }
        // To a pack.
        Array* a = new Array();
        if (isName(from, "float"))
            return packFromF32(v, to);
        if (isName(from, "double"))
            {
            a.add((Object*)v);
            return packResultCallOf("_xt_fpk_pack_f64", a, to);
            }
        if (IRType.is(v.ty(), tyBool) || isName(from, "bool"))
            {
            a.add((Object*)packExtend(v, String.withCString("U32"), false));
            return packResultCallOf("_xt_fpk_pack_u32", a, to);
            }
        if (Types.isInteger(from) || Types.isEnumName(from))
            {
            bool sg = Types.isSigned(from);
            if (astWidth(from) >= 8)
                {
                a.add((Object*)v);
                return packResultCallOf(sg ? "_xt_fpk_pack_i64" : "_xt_fpk_pack_u64", a, to);
                }
            a.add((Object*)packExtend(v, String.withCString(sg ? "I32" : "U32"), sg));
            return packResultCallOf(sg ? "_xt_fpk_pack_i32" : "_xt_fpk_pack_u32", a, to);
            }
        return coerceImpl(v, from, String.withCString(Types.packWidth(to) <= (u32)8 ? "u8" : "u16"));
        }

    // `x + 1` / `x - 1` for ++/--: a const 1 of the value's type and an Add
    // or Sub, or for a 16-bit float the step in f32, rounded back.
    IRValue* stepValue(IRValue* old, String* ty, bool inc)
        {
        if (Types.isPack(stripQual(ty)))
            {
            IRValue* f = packToF32(old, stripQual(ty));
            Array* fo = new Array();
            fo.add((Object*)IROperand.immF(String.withCString("3ff0000000000000"), String.withCString("F32")));
            IRValue* one = emit(String.withCString("Const"), String.withCString("F32"), fo);
            Array* so = new Array();
            so.add((Object*)IROperand.useVal(f));
            so.add((Object*)IROperand.useVal(one));
            IRValue* r = emit(String.withCString(inc ? "FAdd" : "FSub"), String.withCString("F32"), so);
            return packFromF32(r, stripQual(ty));
            }
        Array* co = new Array();
        co.add((Object*)IROperand.immI((i32)1, irType(ty)));
        IRValue* one1 = emit(String.withCString("Const"), irType(ty), co);
        Array* ops = new Array();
        ops.add((Object*)IROperand.useVal(old));
        ops.add((Object*)IROperand.useVal(one1));
        return emit(String.withCString(inc ? "Add" : "Sub"), irType(ty), ops);
        }

    // A 16-bit float in a variadic call's tail is passed as a double, as a
    // float is (printf's %f reads one). `args` and the call's argument nodes
    // from `kidBase` correspond one to one.
    void promotePackVarargs(Array* args, Node* call, u32 kidBase, u32 fixed)
        {
        for (u32 i = fixed; i < args.count() && kidBase + i < call.kidCount(); i++)
            {
            String* t = call.kid(kidBase + i).ty();
            IRValue* av = (IRValue*)args.get(i);
            if (t != 0 && Types.isPack(stripQual(t)) && Lower.isPackValue(av, stripQual(t)))
                args.replaceAt(i, (Object*)coercePack(av, stripQual(t), String.withCString("double")));
            }
        }

    IRValue* lowerUnary(Node* n)
        {
        String* op = n.op();
        // Negating a 16-bit float flips its sign bit, which is exact for every
        // value, NaN included. A negated literal is its own constant.
        if (isName(op, "-") && n.ty() != 0 && Types.isPack(stripQual(n.ty())))
            {
            String* pk = stripQual(n.ty());
            Node* lit = n.kid(0);
            if (lit.kind() == (u16)nkInt || lit.kind() == (u16)nkFloat)
                return packConst(Types.packBits(Types.literalBits(lit.kind() == (u16)nkFloat, lit.name(), lit.num(), true), pk), pk);
            IRValue* pv = lowerExpr(lit);
            if (_failed)
                return (IRValue*)0;
            pv = coerce(pv, lit.ty(), pk);
            Array* xo = new Array();
            xo.add((Object*)IROperand.useVal(pv));
            xo.add((Object*)IROperand.useVal(packConst(Types.packSignBit(pk), pk)));
            return emit(String.withCString("Xor"), Lower.packIr(pk), xo);
            }
        // A negated integer LITERAL is typed by the value it negates to, which
        // can need more bytes than the literal: `-3000000000` negates a u32
        // into an i64, `-200` a u8 into an i16. Negating the literal's own
        // narrower Const gave a Neg whose operand was narrower than its result,
        // and a back end that reads the operand at the result's width reads
        // bytes nobody wrote. The literal is materialised at the result's width.
        Node* lk = n.kid((u32)0);
        if (isName(op, "-") && lk.kind() == (u16)nkInt && lk.ty() != 0 && n.ty() != 0
            && Types.isInteger(lk.ty()) && Types.isInteger(n.ty())
            && Types.byteWidth(n.ty()) > Types.byteWidth(lk.ty()))
            {
            IRValue* wide = constOf(lk.num(), n.ty());
            Array* wops = new Array();
            wops.add((Object*)IROperand.useVal(wide));
            return emit(String.withCString("Neg"), irType(n.ty()), wops);
            }
        IRValue* v = lowerExpr(n.kid((u32)0));
        if (_failed)
            return (IRValue*)0;
        String* opTy = n.kid((u32)0).ty();
        if (isName(op, "+"))
            return v;
        if (isName(op, "-") || isName(op, "~"))
            {
            // The operand is NOT converted first. `-1` negates the u8 one and
            // says the answer is an i8; inserting a cast to the result type
            // ahead of the operation adds an instruction and changes nothing.
            Array* ops = new Array();
            ops.add((Object*)IROperand.useVal(v));
            // Negating a FLOAT is its own opcode. An integer Neg on a float
            // value would two's-complement the bit pattern rather than flip
            // the sign bit, which is a different number entirely.
            String* mn = isName(op, "~") ? String.withCString("Not")
                                         : (Types.isFloating(n.ty()) ? String.withCString("FNeg")
                                                                     : String.withCString("Neg"));
            return emit(mn, irType(n.ty()), ops);
            }
        if (isName(op, "!"))
            {
            // A `^` is a PAIR, and its truth is its RECEIVER. Testing the
            // aggregate itself is meaningless; testing the code word would
            // report an unimplemented optional method as present, because the
            // code stays valid and only the receiver is nulled.
            // Guarded on what is IN HAND, not on the AST type: `!(f == 0)` is
            // typed `^` by sema (a comparison takes the widening of its
            // operands) but has already lowered to a Bool, and extracting a
            // field from a Bool is the XG-022 shape. Same rule as
            // lowerCondition.
            if (isBoundSig(stripQual(opTy)) && isAggIr(v.ty()))
                {
                Array* eops = new Array();
                eops.add((Object*)IROperand.useVal(v));
                eops.add((Object*)IROperand.immI((i32)0, String.withCString("U16")));
                IRValue* recvW = emit(String.withCString("AggExtract"),
                                      ptrTo(String.withCString("Void")), eops);
                return cmpPtrZero(recvW);
                }
            // A pointer is null by its whole width on a flat target, and by
            // its address on the banked 6502 (cmpPtrZero). A Const of pointer
            // type is not used for the null: the arm64 back end mis-sizes it.
            if (isPtrIr(v.ty()))
                return cmpPtrZero(v);
            // A float operand: `!f` is `f == 0.0` (bug 181). FCmp OEQ against a
            // zero-bits const, exactly as the binary `f == 0` path does — an
            // ICmp on a float register is bad codegen (cmp s8, #0).
            if (isFloatIr(v.ty()))
                {
                Array* zo = new Array();
                // 0.0 is the 64-bit double bit pattern 0, rendered as 16 hex
                // digits — the same #fp form the reference's rawBytes:0 prints.
                zo.add((Object*)IROperand.immF(String.withCString("0000000000000000"), v.ty()));
                IRValue* fz = emit(String.withCString("Const"), v.ty(), zo);
                IRInsn* fc = IRInsn.with(String.withCString("FCmp"));
                fc.setRes(new IRValue(String.withCString("Bool")));
                fc.setPred(String.withCString("OEQ"));
                fc.add(IROperand.useVal(v));
                fc.add(IROperand.useVal(fz));
                _blk.add(fc);
                return fc.res();
                }
            // The zero is at the VALUE's type — `!z` on a u16 compares
            // against a u16 zero, and `!(a || b)` against a Bool one. The
            // operand's DECLARED type is not the question: a short-circuit's
            // is the type of its terms, while what it produced is a Bool.
            // There is no boolean-negate instruction and no need for one.
            String* zt = v.ty();
            Array* cops = new Array();
            cops.add((Object*)IROperand.immI((i32)0, zt));
            IRValue* zero = emit(String.withCString("Const"), zt, cops);
            IRInsn* i = IRInsn.with(String.withCString("ICmp"));
            i.setRes(new IRValue(String.withCString("Bool")));
            i.setPred(String.withCString("EQ"));
            i.add(IROperand.useVal(v));
            i.add(IROperand.useVal(zero));
            _blk.add(i);
            return i.res();
            }
        String* w = String.withCString("unary ");
        w.append(op);
        giveUp(w);
        return (IRValue*)0;
        }

    // `&x` — the address of a place. A pinned local's slot, a global's symbol,
    // a field within either, or an array element. The result is never a Load:
    // the address IS the answer.
    IRValue* lowerAddrOf(Node* n)
        {
        staticMemberKid(n, (u32)0);              // `&Class.field` (#1991)
        if (_failed)
            return (IRValue*)0;
        Node* target = n.kid((u32)0);
        if (target.kind() == (u16)nkIdent)
            {
            IRPinned* p = pinOf(target.name());
            if (p != 0)
                {
                // A weak / auto-zeroing local (a `weak:` slot or a callback,
                // which auto-zeroes when its receiver dies) sits past two hidden
                // link words, so its ADDRESS is the payload, not the slot base —
                // as reads/writes route through pinAddrNamed's FieldAddr(base, 2).
                // The bare AddrOf handed `&cb` the link region, so word[0] read
                // the null prev link, not the pair's recv (bug 168).
                if (_weakLocals.has(target.name()))
                    return pinAddrNamed(p, target.name());
                // `&y` of a stack instance on the heap (#604) is the reference
                // its slot holds.
                Object* pco = _valueClass.get((Hashable*)target.name());
                if (pco != 0 && _promoted.has(target.name()))
                    return instanceAddr(p, (ClassInfo*)pco);
                // …and `&p` of `P p = new P()`, a reference held under the
                // class's name, is the reference.
                String* past = (String*)_pinAst.get((Hashable*)target.name());
                if (pco == 0 && past != 0 && !Types.isPointer(past) && !isArrayLike(past) && classFor(stripQual(past)) != 0
                    && isPtrIr(p.ty()) && _pinnedParamInit.get((Hashable*)target.name()) == 0)
                    return loadThroughIr(pinSlotAddr(p), p.ty());
                Array* ops = new Array();
                ops.add((Object*)IROperand.useVal(p.val()));
                return emit(String.withCString("AddrOf"), irType(n.ty()), ops);
                }
            // Then the class's fields, before any global of the same name, as
            // a plain read of the name finds them (lowerIdentifier): a static
            // field is a module global under its own symbol, and `&ted` of an
            // IVAR inside a method is `&self.ted`. A global function named
            // like a field took the field's place, and the method wrote into
            // the code (#1466).
            if (_curClass != 0)
                {
                String* sg = staticIvarFor(_curClass, target.name());
                if (sg != 0)
                    {
                    Array* ops = new Array();
                    ops.add((Object*)IROperand.sym(sg));
                    return emit(String.withCString("AddrOf"), irType(n.ty()), ops);
                    }
                }
            if (ivarIndexOf(target.name()) >= (i32)0)
                return ivarAddr(target.name(), target);
            Object* g = _globals.get((Hashable*)target.name());
            if (g != 0)
                {
                Array* ops = new Array();
                // globalSymName, not the raw name: a function-local `static`
                // is a global under a MANGLED symbol, and `&buf` / `buf[i]`
                // must reach it too, or the static array's storage is a
                // different symbol from its reads (bug 174).
                ops.add((Object*)IROperand.sym(globalSymName(target.name())));
                return emit(String.withCString("AddrOf"), irType(n.ty()), ops);
                }
            // `&function` — the name is a module function, so its address is
            // a code pointer: the same value an indirect call dispatches
            // through.
            if (_funcs.get((Hashable*)target.name()) != 0)
                {
                Array* ops = new Array();
                ops.add((Object*)IROperand.sym(target.name()));
                return emit(String.withCString("AddrOf"), irType(n.ty()), ops);
                }
            String* w = String.withCString("& on ");
            w.append(target.name());
            w.appendCString(" (not pinned)");
            giveUpAt(w, target); // carry file:line:col (bug 17)
            return (IRValue*)0;
            }
        // `&obj.method` is not an address at all: it is the {recv, code} PAIR
        // built from the receiver read BY VALUE and the method's code address.
        if (target.kind() == (u16)nkMember && target.bound() != 0)
            return lowerBoundMethodRef(target, n);
        if (target.kind() == (u16)nkMember)
            return memberAddr(target);
        if (target.kind() == (u16)nkSubscript)
            {
            // `&arr[i]` of an array of instances: tagged (#636 3b).
            _tagElem = true;
            IRValue* ea = elementAddr(target);
            _tagElem = false;
            return ea;
            }
        // `&*e` cancels — the address IS the very pointer `e` was about to
        // dereference. The cast form `&(*(T*)p)` (bug 18) otherwise reached
        // the catch-all below with no location.
        if (target.kind() == (u16)nkUnary && isName(target.op(), "*"))
            return lowerExpr(target.kid((u32)0));
        giveUpAt(String.withCString("unary & on this shape"), n); // bug 17
        return (IRValue*)0;
        }

    bool isAncestorOf(ClassInfo* maybeAncestor, ClassInfo* c)
        {
        for (ClassInfo* p = c; p != 0; p = p.parent())
            if (p == maybeAncestor)
                return true;
        return false;
        }

    IRValue* lowerDowncast(Node* n, IRValue* src, bool failable)
        {
        ClassInfo* ci = classFor(pointeeOf(n.name()));
        String* dstIr = ci.selfPtr();

        Array* bops = new Array();
        bops.add((Object*)IROperand.useVal(src));
        IRValue* asT = emit(String.withCString("Bitcast"), dstIr, bops);
        IRValue* nullT = nullPtrOf(dstIr);
        IRValue* isNull = cmpPtrZero(src);
        // The vtable read happens on ONE arm, so the token it produces does
        // not reach the join — the IR carries no memory phi, and the token
        // that flows out of the whole cast is the one that flowed in.
        IRValue* memIn = _mem;

        String* prefix = blockPrefix();
        String* cn = String.withString(prefix);
        cn.appendCString("_downcast_check");
        String* mn = String.withString(prefix);
        mn.appendCString("_downcast_miss");
        String* jn = String.withString(prefix);
        jn.appendCString("_downcast_join");
        IRBlock* checkB = addBlock(cn);
        IRBlock* missB = addBlock(mn);
        IRBlock* joinB = addBlock(jn);
        IRBlock* entryB = _blk;
        IRInsn* cb = IRInsn.with(String.withCString("CondBranch"));
        cb.add(IROperand.useVal(isNull));
        cb.add(IROperand.block(joinB));
        cb.add(IROperand.block(checkB));
        _blk.setTerm(cb);

        _blk = checkB;
        IRBlock* matchEdge = checkB;
        if (_vtAncestry && ci.needsVtable())
            matchEdge = emitAncestryWalk(src, ci, prefix, checkB, joinB, missB);
        else
            emitVtableIdentityBranch(src, ci, joinB, missB);

        // A miss on a PLAIN cast is a program error, not a value: the code
        // asserted the type and was wrong, so there is nowhere to go. A
        // failable one answers null and rejoins.
        _blk = missB;
        if (failable)
            {
            IRInsn* toJoin = IRInsn.with(String.withCString("Branch"));
            toJoin.add(IROperand.block(joinB));
            _blk.setTerm(toJoin);
            }
        else
            {
            _blk.setTerm(IRInsn.with(String.withCString("Unreachable")));
            }

        _blk = joinB;
        _mem = memIn;
        IRInsn* phi = IRInsn.with(String.withCString("Phi"));
        IRValue* res = new IRValue(dstIr);
        phi.setRes(res);
        Array* pb = new Array();
        Array* pv = new Array();
        pb.add((Object*)entryB);
        pv.add((Object*)nullT);
        pb.add((Object*)matchEdge);
        pv.add((Object*)asT);
        if (failable)
            {
            pb.add((Object*)missB);
            pv.add((Object*)nullT);
            }
        sortEdgesByBlock(pb, pv);
        rebuildPhi(phi, pb, pv);
        joinB.addPhi(phi);
        // Ownership follows the cast: the sweep must release the LIVE value.
        retargetOwnedTemp(src, res);
        return res;
        }

    // WALK the object's vtable-parent chain. Slot 0 of the object is its own
    // vtable; entry 0 of each vtable is its parent's, null at a root. Climbing
    // it recognises a subclass defined in ANY module — the compile-time subtree
    // cannot list a client's subclass, but that subclass's vtable links up to
    // this shared base. Returns the block whose join edge yields the match.
    IRBlock* emitAncestryWalk(IRValue* src, ClassInfo* ci, String* prefix,
                              IRBlock* checkB, IRBlock* joinB, IRBlock* missB)
        {
        String* voidP = ptrTo(String.withCString("Void"));
        String* vpp = ptrTo(voidP);
        Array* b2 = new Array();
        b2.add((Object*)IROperand.useVal(src));
        IRValue* slotP = emit(String.withCString("Bitcast"), vpp, b2);
        IRValue* vtbl0 = loadThroughIr(slotP, voidP);
        String* vn = String.withString(ci.name());
        vn.appendCString("$vtbl");
        Array* vo = new Array();
        vo.add((Object*)IROperand.sym(vn));
        IRValue* target = emit(String.withCString("AddrOf"), voidP, vo);
        IRValue* zeroP = nullPtrOf(voidP);

        String* ln = String.withString(prefix);
        ln.appendCString("_downcast_loop");
        String* en = String.withString(prefix);
        en.appendCString("_downcast_end");
        String* an = String.withString(prefix);
        an.appendCString("_downcast_adv");
        IRBlock* loopB = addBlock(ln);
        IRBlock* endB = addBlock(en);
        IRBlock* advB = addBlock(an);

        IRInsn* toLoop = IRInsn.with(String.withCString("Branch"));
        toLoop.add(IROperand.block(loopB));
        _blk.setTerm(toLoop);

        // The chain cursor: obj's own vtable on the way in, the parent link on
        // the way round.
        IRValue* p = new IRValue(voidP);

        _blk = advB;
        IRValue* pParent = walkAdvance(p, vpp, voidP, loopB);
        walkTest(p, target, loopB, joinB, endB);
        walkEnd(p, zeroP, endB, missB, advB);

        IRInsn* phi = IRInsn.with(String.withCString("Phi"));
        phi.setRes(p);
        phi.add(IROperand.block(checkB));
        phi.add(IROperand.useVal(vtbl0));
        phi.add(IROperand.block(advB));
        phi.add(IROperand.useVal(pParent));
        loopB.addPhi(phi);
        return loopB;
        }

    // advBlock: parent = *p, then round again.
    IRValue* walkAdvance(IRValue* p, String* vpp, String* voidP, IRBlock* loopB)
        {
        Array* ops = new Array();
        ops.add((Object*)IROperand.useVal(p));
        IRValue* pAsPP = emit(String.withCString("Bitcast"), vpp, ops);
        IRValue* parent = loadThroughIr(pAsPP, voidP);
        IRInsn* t = IRInsn.with(String.withCString("Branch"));
        t.add(IROperand.block(loopB));
        _blk.setTerm(t);
        return parent;
        }

    // loopBlock: p == target -> the cast succeeded.
    void walkTest(IRValue* p, IRValue* target, IRBlock* loopB, IRBlock* joinB, IRBlock* endB)
        {
        _blk = loopB;
        IRInsn* c = IRInsn.with(String.withCString("ICmp"));
        c.setRes(new IRValue(String.withCString("Bool")));
        c.setPred(String.withCString("EQ"));
        c.add(IROperand.useVal(p));
        c.add(IROperand.useVal(target));
        _blk.add(c);
        IRInsn* t = IRInsn.with(String.withCString("CondBranch"));
        t.add(IROperand.useVal(c.res()));
        t.add(IROperand.block(joinB));
        t.add(IROperand.block(endB));
        _blk.setTerm(t);
        }

    // The chain is exhausted when the link is null: no ancestor matched.
    void walkEnd(IRValue* p, IRValue* zeroP, IRBlock* endB, IRBlock* missB, IRBlock* advB)
        {
        _blk = endB;
        IRInsn* c = IRInsn.with(String.withCString("ICmp"));
        c.setRes(new IRValue(String.withCString("Bool")));
        c.setPred(String.withCString("EQ"));
        c.add(IROperand.useVal(p));
        c.add(IROperand.useVal(zeroP));
        _blk.add(c);
        IRInsn* t = IRInsn.with(String.withCString("CondBranch"));
        t.add(IROperand.useVal(c.res()));
        t.add(IROperand.block(missB));
        t.add(IROperand.block(advB));
        _blk.setTerm(t);
        }

    // Does the operand's STATIC class already say it conforms? Then the cast
    // is a plain upcast and there is nothing to test.
    bool staticallyConforms(ClassInfo* src, String* proto)
        {
        if (src == 0)
            return false; // unknown operand: ask at run time
        for (ClassInfo* c = src; c != 0; c = c.parent())
            {
            Array* ps = splitList(c.decl().extra());
            for (u32 i = (u32)0; i < ps.count(); i = i + (u32)1)
                if (((String*)ps.get(i)).equals(proto))
                    return true;
            }
        return false;
        }

    // `(P@ ?)obj` / `(P@)obj` — the runtime conformance downcast. The helper
    // takes an ALREADY-VALIDATED vtable pointer, so the caller reads obj[0]
    // and passes null when the object is null or when slot 0 holds a
    // non-vtable class's small class-id. That full-width compare cannot be
    // written in the language — pointer compares there are 16-bit — which is
    // why the test lives here and the helper takes what it takes.
    IRValue* lowerProtoDowncast(Node* n, IRValue* src, String* proto, bool failable)
        {
        String* voidP = ptrTo(String.withCString("Void"));
        String* dstIr = irType(n.name());
        Array* bops = new Array();
        bops.add((Object*)IROperand.useVal(src));
        IRValue* asP = emit(String.withCString("Bitcast"), dstIr, bops);
        IRValue* nullP = nullPtrOf(dstIr);
        IRValue* srcNull = nullPtrOf(src.ty());
        IRInsn* isNull = IRInsn.with(String.withCString("ICmp"));
        isNull.setRes(new IRValue(String.withCString("Bool")));
        isNull.setPred(String.withCString("EQ"));
        isNull.add(IROperand.useVal(src));
        isNull.add(IROperand.useVal(srcNull));
        _blk.add(isNull);
        IRValue* falseC = boolConst(false);

        String* prefix = blockPrefix();
        prefix.appendCString("_protocast");
        String* rn = String.withString(prefix);
        rn.appendCString("_read");
        String* jn = String.withString(prefix);
        jn.appendCString("_join");
        IRBlock* entryB = _blk;
        IRBlock* readB = addBlock(rn);
        IRBlock* joinB = addBlock(jn);
        IRInsn* cb = IRInsn.with(String.withCString("CondBranch"));
        cb.add(IROperand.useVal(isNull.res()));
        cb.add(IROperand.block(joinB));
        cb.add(IROperand.block(readB));
        _blk.setTerm(cb);

        _blk = readB;
        IRValue* okRead = emitConformsCall(src, proto, voidP);
        IRBlock* readEnd = _blk;
        IRInsn* toJoin = IRInsn.with(String.withCString("Branch"));
        toJoin.add(IROperand.block(joinB));
        _blk.setTerm(toJoin);

        _blk = joinB;
        IRInsn* phi = IRInsn.with(String.withCString("Phi"));
        IRValue* ok = new IRValue(String.withCString("Bool"));
        phi.setRes(ok);
        Array* pb = new Array();
        Array* pv = new Array();
        pb.add((Object*)entryB);
        pv.add((Object*)falseC);
        pb.add((Object*)readEnd);
        pv.add((Object*)okRead);
        sortEdgesByBlock(pb, pv);
        rebuildPhi(phi, pb, pv);
        joinB.addPhi(phi);

        if (failable)
            {
            Array* sops = new Array();
            sops.add((Object*)IROperand.useVal(ok));
            sops.add((Object*)IROperand.useVal(asP));
            sops.add((Object*)IROperand.useVal(nullP));
            IRValue* sel = emit(String.withCString("Select"), dstIr, sops);
            retargetOwnedTemp(src, sel);
            return sel;
            }
        protoTrapOnMiss(ok, prefix);
        retargetOwnedTemp(src, asP);
        return asP;
        }

    // An integer divide or remainder by zero stops an xc program on every
    // target: "integer division by zero" with the site, exit status 70
    // (owner, 2026-12-04). The hardware disagrees (arm64 gives 0, x86 traps,
    // the 6502 and 68000 runtimes give 0 or -1), so the test is made here and
    // every back end gets the same answer. C and C++ come through the LLVM IR
    // reader, not this lowering, and keep their native behaviour. A literal
    // nonzero divisor needs no test; one the optimiser proves nonzero loses it.
    void emitDivZeroCheck(IRValue* d, Node* dn, Node* at)
        {
        if (d == 0 || isNonzeroIntLiteral(dn) || isGridSize(dn) || isSynthesisedSite(at))
            return;
        IRValue* sv = stringAddr(boundsSite(at));
        if (sv == 0)
            return;
        Array* zo = new Array();
        zo.add((Object*)IROperand.immI((i32)0, d.ty()));
        IRValue* zero = emit(String.withCString("Const"), d.ty(), zo);
        IRInsn* cmp = IRInsn.with(String.withCString("ICmp"));
        cmp.setRes(new IRValue(String.withCString("Bool")));
        cmp.setPred(String.withCString("NE"));
        cmp.add(IROperand.useVal(d));
        cmp.add(IROperand.useVal(zero));
        _blk.add(cmp);
        String* pre = blockPrefix();
        String* cn = String.withString(pre);
        cn.appendCString("_div_ok");
        String* tn = String.withString(pre);
        tn.appendCString("_div_zero");
        IRBlock* contB = addBlock(cn);
        IRBlock* trapB = addBlock(tn);
        IRInsn* t = IRInsn.with(String.withCString("CondBranch"));
        t.add(IROperand.useVal(cmp.res()));
        t.add(IROperand.block(contB));
        t.add(IROperand.block(trapB));
        _blk.setTerm(t);
        _blk = trapB;
        IRInsn* c = IRInsn.with(String.withCString("Call"));
        c.add(IROperand.sym(runtimeHelper(String.withCString("_xt_div_zero"))));
        c.add(IROperand.useVal(sv));
        c.add(IROperand.useVal(_mem));
        IRValue* nm = new IRValue(String.withCString("Mem"));
        c.setMemRes(nm);
        c.setCc(String.withCString("CallConv::Standard"));
        _blk.add(c);
        _blk.setTerm(IRInsn.with(String.withCString("Unreachable")));
        _blk = contB;
        }

    // A :grid body's own size (`par$w`, `par$h`, `par$d`): the parser divides
    // the work item's index by it to make par.x, par.y and par.z, and it is
    // never 0 while an item runs (a 0 size runs none). Testing it would only
    // hide the grid's index arithmetic from the GPU side, which reads it to
    // find rows, footprints and matrix products. User code cannot name it.
    static bool isGridSize(Node* n)
        {
        while (n != 0 && n.kind() == (u16)nkCast)
            n = n.kid((u32)0);
        return n != 0 && n.kind() == (u16)nkIdent && n.name() != 0
               && (n.name().equals(String.withCString("par$w")) || n.name().equals(String.withCString("par$h"))
                   || n.name().equals(String.withCString("par$d")));
        }

    // Code the parser writes itself (`<tensor>`, `<scan>`: the tensor tiles,
    // the scan chunks) divides by sizes it has made nonzero, and the GPU side
    // reads its index arithmetic for footprints, as with a grid's sizes.
    static bool isSynthesisedSite(Node* at)
        {
        return at != 0 && at.file() != 0 && at.file().hasPrefix(String.withCString("<"));
        }

    // An expression a `:constantTime` ternary may compute on both paths: no
    // load, store, call or allocation, nothing that can fault or loop, and no
    // operator that branches: literals, names, casts, `-` `~` `!` `+`, and
    // `+ - * & | ^ << >>` and the comparisons, an overloaded one excepted
    // (#1040). `/` and `%` are out: a divide can fault.
    bool ctPureExpr(Node* e, u32 depth)
        {
        if (e == 0 || depth > (u32)16)
            return false;
        u16 k = e.kind();
        if (k == (u16)nkInt || k == (u16)nkFloat || k == (u16)nkChar || k == (u16)nkBool || k == (u16)nkIdent)
            return true;
        if (k == (u16)nkCast)
            return ctPureExpr(e.kid((u32)0), depth + (u32)1);
        // Before the operator test: a ternary has no op().
        if (k == (u16)nkTernary)
            return ctPureExpr(e.kid((u32)0), depth + (u32)1) && ctPureExpr(e.kid((u32)1), depth + (u32)1)
                   && ctPureExpr(e.kid((u32)2), depth + (u32)1);
        if (e.hasFlag((u32)NF_OPCALL) || e.op() == 0)
            return false;
        String* op = e.op();
        if (k == (u16)nkUnary)
            return (isName(op, "-") || isName(op, "~") || isName(op, "!") || isName(op, "+"))
                   && ctPureExpr(e.kid((u32)0), depth + (u32)1);
        if (k == (u16)nkBinary)
            {
            bool ok = isName(op, "+") || isName(op, "-") || isName(op, "*") || isName(op, "&") || isName(op, "|")
                      || isName(op, "^") || isName(op, "<<") || isName(op, ">>") || isName(op, "==") || isName(op, "!=")
                      || isName(op, "<") || isName(op, "<=") || isName(op, ">") || isName(op, ">=");
            return ok && ctPureExpr(e.kid((u32)0), depth + (u32)1) && ctPureExpr(e.kid((u32)1), depth + (u32)1);
            }
        return false;
        }

    // `7`, `(u16)7`: an integer literal other than zero, under any casts.
    static bool isNonzeroIntLiteral(Node* n)
        {
        while (n != 0 && n.kind() == (u16)nkCast)
            n = n.kid((u32)0);
        return n != 0 && n.kind() == (u16)nkInt && !n.nilLit() && n.num() != (i64)0;
        }

    // A divide or remainder by anything but a literal in a `:constantTime`
    // function: warned, as its time depends on the operands on most CPUs
    // (#1040, rule 4; -Wno-ct-division). Code the parser writes itself is
    // not the author's. As the reference.
    void ctDivisionWarn(String* mn, Node* dn, Node* at)
        {
        if (_fn == (IRFunc*)0 || !_fn.constantTime() || mn == 0)
            return;
        if (!isIntDivide(mn) && !mn.equals(String.withCString("FDiv")))
            return;
        Node* d = dn;
        while (d != 0 && d.kind() == (u16)nkCast)
            d = d.kid((u32)0);
        if (d == 0 || d.kind() == (u16)nkInt || d.kind() == (u16)nkFloat)
            return;
        if (at != 0 && at.file() != 0 && at.file().hasPrefix(String.withCString("<")))
            return;
        warnAtNode(String.withCString("ct-division"),
                   String.withCString("a divide or remainder by a value takes data-dependent time on most CPUs, in a :constantTime function"), at);
        }

    static bool isIntDivide(String* op)
        {
        return op != 0 && (op.equals(String.withCString("SDiv")) || op.equals(String.withCString("UDiv"))
                           || op.equals(String.withCString("SRem")) || op.equals(String.withCString("URem")));
        }

    // A plain `(P@)obj` that does not conform is a program error, the same
    // contract the class downcast has.
    void protoTrapOnMiss(IRValue* ok, String* prefix)
        {
        String* cn = String.withString(prefix);
        cn.appendCString("_ok");
        String* mn = String.withString(prefix);
        mn.appendCString("_miss");
        IRBlock* contB = addBlock(cn);
        IRBlock* trapB = addBlock(mn);
        IRInsn* t = IRInsn.with(String.withCString("CondBranch"));
        t.add(IROperand.useVal(ok));
        t.add(IROperand.block(contB));
        t.add(IROperand.block(trapB));
        _blk.setTerm(t);
        _blk = trapB;
        _blk.setTerm(IRInsn.with(String.withCString("Unreachable")));
        _blk = contB;
        }

    // Read obj[0] and hand the helper a vtable pointer or null. A value below
    // 0xFFFF is a non-vtable class's id, never an address. The threshold is a
    // U16 constant, so it is 0xFFFF rather than 0x10000.
    IRValue* emitConformsCall(IRValue* src, String* proto, String* voidP)
        {
        Array* bops = new Array();
        bops.add((Object*)IROperand.useVal(src));
        IRValue* objPP = emit(String.withCString("Bitcast"), ptrTo(voidP), bops);
        IRValue* vtbl = loadThroughIr(objPP, voidP);
        Array* tops = new Array();
        tops.add((Object*)IROperand.immI((i32)65535, String.withCString("U16")));
        IRValue* thrI = emit(String.withCString("Const"), String.withCString("U16"), tops);
        Array* tp = new Array();
        tp.add((Object*)IROperand.useVal(thrI));
        IRValue* thrP = emit(String.withCString("IntToPtr"), voidP, tp);
        IRInsn* isSmall = IRInsn.with(String.withCString("ICmp"));
        isSmall.setRes(new IRValue(String.withCString("Bool")));
        isSmall.setPred(String.withCString("ULT"));
        isSmall.add(IROperand.useVal(vtbl));
        isSmall.add(IROperand.useVal(thrP));
        _blk.add(isSmall);
        IRValue* nullVtbl = nullPtrOf(voidP);
        Array* sops = new Array();
        sops.add((Object*)IROperand.useVal(isSmall.res()));
        sops.add((Object*)IROperand.useVal(nullVtbl));
        sops.add((Object*)IROperand.useVal(vtbl));
        IRValue* safeVtbl = emit(String.withCString("Select"), voidP, sops);
        Array* pops = new Array();
        pops.add((Object*)IROperand.immU(protocolId(proto), String.withCString("U32")));
        IRValue* pidV = emit(String.withCString("Const"), String.withCString("U32"), pops);
        Array* args = new Array();
        args.add((Object*)safeVtbl);
        args.add((Object*)pidV);
        return emitMethodCall(String.withCString("_xtc_obj_conforms"), (IRValue*)0,
                              args, String.withCString("bool"), true);
        }

    IRValue* boolConst(bool v)
        {
        Array* ops = new Array();
        ops.add((Object*)IROperand.immI(v ? (i32)1 : (i32)0, String.withCString("Bool")));
        return emit(String.withCString("Const"), String.withCString("Bool"), ops);
        }

    IRValue* nullPtrOf(String* ptrTy)
        {
        Array* zops = new Array();
        zops.add((Object*)IROperand.immI((i32)0, String.withCString("U16")));
        IRValue* z = emit(String.withCString("Const"), String.withCString("U16"), zops);
        Array* nops = new Array();
        nops.add((Object*)IROperand.useVal(z));
        return emit(String.withCString("IntToPtr"), ptrTy, nops);
        }

    // Is this pointer null? On the banked 6502 a pointer is three bytes and an
    // object is identified by its two-byte ADDRESS, so the bank byte is dropped
    // and the test is on the address. On a flat target the WHOLE pointer is
    // compared — narrowing to 16 bits there reads a 64 KB-aligned object as
    // null.
    IRValue* cmpPtrZero(IRValue* p)
        {
        return cmpPtrNull(p, String.withCString("EQ"));
        }

    // `p == null` (EQ) or `p != null` (NE) as a Bool, by the rule above.
    IRValue* cmpPtrNull(IRValue* p, String* pred)
        {
        if (_ptrW != (u32)3)
            {
            IRValue* nullP = nullPtrOf(p.ty());
            IRInsn* fc = IRInsn.with(String.withCString("ICmp"));
            fc.setRes(new IRValue(String.withCString("Bool")));
            fc.setPred(pred);
            fc.add(IROperand.useVal(p));
            fc.add(IROperand.useVal(nullP));
            _blk.add(fc);
            return fc.res();
            }
        Array* pops = new Array();
        pops.add((Object*)IROperand.useVal(p));
        IRValue* asInt = emit(String.withCString("PtrToInt"), String.withCString("U16"), pops);
        Array* zo = new Array();
        zo.add((Object*)IROperand.immI((i32)0, String.withCString("U16")));
        IRValue* zero = emit(String.withCString("Const"), String.withCString("U16"), zo);
        IRInsn* c = IRInsn.with(String.withCString("ICmp"));
        c.setRes(new IRValue(String.withCString("Bool")));
        c.setPred(pred);
        c.add(IROperand.useVal(asInt));
        c.add(IROperand.useVal(zero));
        _blk.add(c);
        return c.res();
        }

    // The truth of a value that is about to BECOME a Bool: `v != 0` for an
    // integer wider than a byte or a float, `v != null` for a pointer. Null
    // when none applies, and the caller converts as before. A Trunc to Bool
    // keeps the low byte only, and a float converts by truncating toward zero,
    // so the right side of `a && b` read a u16 of 256, an i64 of 1 << 32, a
    // pointer whose low byte is zero or a float of 0.5 as false (bug 293).
    IRValue* truthTest(IRValue* v)
        {
        String* t = v.ty();
        if (t == 0)
            return (IRValue*)0;
        if (isPtrIr(t))
            return cmpPtrNull(v, String.withCString("NE"));
        if (isFloatIr(t))
            {
            // !(f == 0.0): OEQ is the float compare every back end has, as
            // `!f` uses. A NaN is not equal to zero, so it is true, as in C.
            Array* zo = new Array();
            zo.add((Object*)IROperand.immF(String.withCString("0000000000000000"), t));
            IRValue* fz = emit(String.withCString("Const"), t, zo);
            IRInsn* fc = IRInsn.with(String.withCString("FCmp"));
            fc.setRes(new IRValue(String.withCString("Bool")));
            fc.setPred(String.withCString("OEQ"));
            fc.add(IROperand.useVal(v));
            fc.add(IROperand.useVal(fz));
            _blk.add(fc);
            Array* bo = new Array();
            bo.add((Object*)IROperand.immI((i32)0, String.withCString("Bool")));
            IRValue* bz = emit(String.withCString("Const"), String.withCString("Bool"), bo);
            IRInsn* ne = IRInsn.with(String.withCString("ICmp"));
            ne.setRes(new IRValue(String.withCString("Bool")));
            ne.setPred(String.withCString("EQ"));
            ne.add(IROperand.useVal(fc.res()));
            ne.add(IROperand.useVal(bz));
            _blk.add(ne);
            return ne.res();
            }
        if (IRType.isAgg(t))
            return (IRValue*)0;
        u32 w = irWidth(t);
        if (w != (u32)2 && w != (u32)4 && w != (u32)8)
            return (IRValue*)0;
        Array* cops = new Array();
        cops.add((Object*)IROperand.immI((i32)0, t));
        IRValue* zero = emit(String.withCString("Const"), t, cops);
        IRInsn* i = IRInsn.with(String.withCString("ICmp"));
        i.setRes(new IRValue(String.withCString("Bool")));
        i.setPred(String.withCString("NE"));
        i.add(IROperand.useVal(v));
        i.add(IROperand.useVal(zero));
        _blk.add(i);
        return i.res();
        }

    // The instance's slot 0 IS its class's vtable address, so one load and one
    // compare answers "is this really one of those".
    void emitVtableIdentityBranch(IRValue* src, ClassInfo* ci, IRBlock* hitB, IRBlock* missB)
        {
        // A class that DISPATCHES puts its vtable address in slot 0; one that
        // does not puts its RTTI class ID in the same word. Either way slot 0
        // says what the instance is — but only one of the two is a pointer,
        // and comparing an id against an address would never match.
        if (!ci.needsVtable())
            {
            emitClassIdIdentityBranch(src, ci, hitB, missB);
            return;
            }
        String* vpp = ptrTo(ptrTo(String.withCString("Void")));
        Array* b2 = new Array();
        b2.add((Object*)IROperand.useVal(src));
        IRValue* slotP = emit(String.withCString("Bitcast"), vpp, b2);
        IRValue* slot0 = loadThrough(slotP, String.withCString("pointer"));
        // On the banked 6502 a pointer is three bytes and every vtable lives in
        // the data window, so the identity is its two-byte ADDRESS and the bank
        // byte is dropped. A flat target compares the WHOLE pointer — narrowing
        // there would make two vtables 64 KB apart compare equal.
        IRValue* gotInt = slot0;
        if (_ptrW == (u32)3)
            {
            Array* p2 = new Array();
            p2.add((Object*)IROperand.useVal(slot0));
            gotInt = emit(String.withCString("PtrToInt"), String.withCString("U16"), p2);
            }
        // A downcast to T accepts T *and every class below it*: a Puppy IS a
        // Dog, and testing only Dog's own vtable would reject it. The subtree
        // is walked in class-NAME order, which is a property of the program
        // rather than of a table's iteration order.
        IRValue* matched = (IRValue*)0;
        Array* sub = subtreeOf(ci);
        for (u32 si = (u32)0; si < sub.count(); si = si + (u32)1)
            {
            ClassInfo* c = (ClassInfo*)sub.get(si);
            if (!c.needsVtable())
                continue;
            String* vn = String.withString(c.name());
            vn.appendCString("$vtbl");
            Array* vo = new Array();
            vo.add((Object*)IROperand.sym(vn));
            IRValue* vtbl = emit(String.withCString("AddrOf"),
                                 ptrTo(String.withCString("Void")), vo);
            IRValue* wantInt = vtbl;
            if (_ptrW == (u32)3)
                {
                Array* p3 = new Array();
                p3.add((Object*)IROperand.useVal(vtbl));
                wantInt = emit(String.withCString("PtrToInt"),
                               String.withCString("U16"), p3);
                }
            IRInsn* hit = IRInsn.with(String.withCString("ICmp"));
            hit.setRes(new IRValue(String.withCString("Bool")));
            hit.setPred(String.withCString("EQ"));
            hit.add(IROperand.useVal(gotInt));
            hit.add(IROperand.useVal(wantInt));
            _blk.add(hit);
            if (matched == 0)
                {
                matched = hit.res();
                continue;
                }
            Array* oo = new Array();
            oo.add((Object*)IROperand.useVal(matched));
            oo.add((Object*)IROperand.useVal(hit.res()));
            matched = emit(String.withCString("Or"), String.withCString("Bool"), oo);
            }
        IRInsn* cb2 = IRInsn.with(String.withCString("CondBranch"));
        cb2.add(IROperand.useVal(matched));
        cb2.add(IROperand.block(hitB));
        cb2.add(IROperand.block(missB));
        _blk.setTerm(cb2);
        }

    // `&Klass.staticMethod` has NO receiver: the class name is not a value. It
    // is a plain function being widened, and it widens the same way one does —
    // the code address rides in the receiver word and the signature's
    // trampoline jumps through it.
    bool namesAClass(Node* recvNode)
        {
        if (recvNode.kind() != (u16)nkIdent)
            return false;
        if (classFor(recvNode.name()) == 0)
            return false;
        if (_locals.get((Hashable*)recvNode.name()) != 0)
            return false;
        return pinOf(recvNode.name()) == (IRPinned*)0;
        }

    IRValue* boundStaticRef(Node* ma, Node* n, String* owner)
        {
        String* ssym = String.withString(owner);
        ssym.appendByte((u8)'$');
        ssym.append(ma.bound());
        Array* sops = new Array();
        sops.add((Object*)IROperand.sym(ssym));
        // Just the code ADDRESS: the pair is built where it is needed, by the
        // same widening any plain function goes through when it reaches a `^`.
        return emit(String.withCString("AddrOf"),
                    ptrTo(String.withCString("Void")), sops);
        }

    // The implementation behind a `&obj.method` — read out of the receiver's
    // own table. Through the ITABLE where dispatch goes that way (protocol id
    // + the requirement's index), through the flat vtable slot otherwise.
    IRValue* emitBoundLoad(Node* ma, IRValue* recv, String* fnPtr)
        {
        // The analyser stamped both when it resolved the reference to a
        // protocol REQUIREMENT: which protocol, and the requirement's position
        // in it.
        String* pn = ma.boundProto();
        i32 idx = (_itableDispatch && pn != 0) ? ma.boundPIdx() : (i32)-1;
        if (idx < (i32)0)
            emitVtblCheck(recv);
        IRInsn* vl = IRInsn.with(String.withCString(idx >= (i32)0 ? "ProtoLoad"
                                                                  : "VTblLoad"));
        IRValue* code = new IRValue(fnPtr);
        vl.setRes(code);
        IRValue* nm = new IRValue(String.withCString("Mem"));
        vl.setMemRes(nm);
        vl.add(IROperand.useVal(recv));
        if (idx >= (i32)0)
            {
            vl.add(IROperand.immU(protocolId(pn), String.withCString("U32")));
            vl.add(IROperand.immI(idx, String.withCString("U16")));
            }
        else
            {
            vl.add(IROperand.immI(ma.boundSlot() + (i32)vtblSlotBias(),
                                  String.withCString("U16")));
            }
        vl.add(IROperand.useVal(_mem));
        _blk.add(vl);
        _mem = nm;
        return code;
        }

    IRValue* lowerBoundMethodRef(Node* ma, Node* n)
        {
        String* fnPtr = ptrTo(String.withCString("Void"));
        Node* recvNode = ma.kid((u32)0);
        String* owner = ma.boundCls();
        if (namesAClass(recvNode) && owner != 0)
            return boundStaticRef(ma, n, owner);
        IRValue* recv = lowerExpr(recvNode);
        if (_failed)
            return (IRValue*)0;
        // Virtual or protocol dispatch reads the implementation out of the
        // receiver's own table; a concrete method binds its symbol directly.
        IRValue* code = (IRValue*)0;
        if (ma.boundSlot() >= (i32)0)
            {
            _vtSite = n;
            code = emitBoundLoad(ma, recv, fnPtr);
            }
        else
            {
            // A concrete method binds its symbol directly — which needs to
            // know which class owns it. A protocol-bound one took the branch
            // above and never asks.
            if (owner == 0)
                {
                giveUp(String.withCString("bound method with no owner"));
                return (IRValue*)0;
                }
            String* sym = String.withString(owner);
            sym.appendByte((u8)'$');
            sym.append(ma.bound());
            Array* cops = new Array();
            cops.add((Object*)IROperand.sym(sym));
            code = emit(String.withCString("AddrOf"), fnPtr, cops);
            }
        // Truthiness tests the RECV word, so an UNIMPLEMENTED optional method
        // — which has a null code word and a perfectly good receiver — has to
        // force recv to null as well, or `if (h)` reports it as present and
        // the call jumps to zero. Only a slot LOAD can produce a null code;
        // for a concrete symbol the compare folds away.
        if (ma.boundSlot() >= (i32)0)
            {
            Array* zops = new Array();
            zops.add((Object*)IROperand.immI((i32)0, fnPtr));
            IRValue* zeroP = emit(String.withCString("Const"), fnPtr, zops);
            IRInsn* cmp = IRInsn.with(String.withCString("ICmp"));
            cmp.setRes(new IRValue(String.withCString("Bool")));
            cmp.setPred(String.withCString("EQ"));
            cmp.add(IROperand.useVal(code));
            cmp.add(IROperand.useVal(zeroP));
            _blk.add(cmp);
            Array* sops = new Array();
            sops.add((Object*)IROperand.useVal(cmp.res()));
            sops.add((Object*)IROperand.useVal(zeroP));
            sops.add((Object*)IROperand.useVal(recv));
            // The RECEIVER's own type, not the code pointer's: the value being
            // chosen between is a receiver either way.
            recv = emit(String.withCString("Select"), recv.ty(), sops);
            }
        Array* bops = new Array();
        bops.add((Object*)IROperand.useVal(recv));
        bops.add((Object*)IROperand.useVal(code));
        return emit(String.withCString("AggBuild"), irType(n.ty()), bops);
        }

    // The target class and everything below it, in class-NAME order.
    Array* subtreeOf(ClassInfo* target)
        {
        Array* out = new Array();
        Array* names = sortedNames(_classDecls.allKeys());
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            ClassInfo* ci = classFor((String*)names.get(i));
            for (ClassInfo* c = ci; c != 0; c = c.parent())
                if (c == target)
                    {
                    out.add((Object*)ci);
                    break;
                    }
            }
        return out;
        }

    void emitClassIdIdentityBranch(IRValue* src, ClassInfo* ci, IRBlock* hitB, IRBlock* missB)
        {
        Array* b2 = new Array();
        b2.add((Object*)IROperand.useVal(src));
        IRValue* slotP = emit(String.withCString("Bitcast"),
                              ptrTo(String.withCString("U16")), b2);
        IRValue* got = loadThrough(slotP, String.withCString("u16"));
        Array* wo = new Array();
        wo.add((Object*)IROperand.immI((i32)ci.classId(), String.withCString("U16")));
        IRValue* want = emit(String.withCString("Const"), String.withCString("U16"), wo);
        IRInsn* hit = IRInsn.with(String.withCString("ICmp"));
        hit.setRes(new IRValue(String.withCString("Bool")));
        hit.setPred(String.withCString("EQ"));
        hit.add(IROperand.useVal(got));
        hit.add(IROperand.useVal(want));
        _blk.add(hit);
        IRInsn* cb = IRInsn.with(String.withCString("CondBranch"));
        cb.add(IROperand.useVal(hit.res()));
        cb.add(IROperand.block(hitB));
        cb.add(IROperand.block(missB));
        _blk.setTerm(cb);
        }

    // A `^` of signature S can only ever carry ONE trampoline, so its name is
    // derived from the signature and a single compare settles whether a given
    // `^` is a widened plain function. The body is the widening: take the
    // receiver word as the code address and jump through it.
    void trampolinesLast(void)
        {
        Array* tramps = new Array();
        Array* rest = new Array();
        for (u32 i = (u32)0; i < _m.funcs().count(); i = i + (u32)1)
            {
            IRFunc* f = (IRFunc*)_m.funcs().get(i);
            if (f.name().hasPrefix(String.withCString("__bm_tramp_")))
                tramps.add((Object*)f);
            else
                rest.add((Object*)f);
            }
        if (tramps.count() == (u32)0)
            return;
        // By name (insertion sort: a program has a handful).
        for (u32 i = (u32)1; i < tramps.count(); i = i + (u32)1)
            for (u32 j = i; j > (u32)0 && ((IRFunc*)tramps.get(j)).name().compare(((IRFunc*)tramps.get(j - (u32)1)).name()) < (i8)0; j = j - (u32)1)
                {
                Object* t = tramps.get(j);
                tramps.set(j, tramps.get(j - (u32)1));
                tramps.set(j - (u32)1, t);
                }
        while (_m.funcs().count() > (u32)0)
            _m.funcs().removeLast();
        for (u32 i = (u32)0; i < rest.count(); i = i + (u32)1)
            _m.funcs().add(rest.get(i));
        for (u32 i = (u32)0; i < tramps.count(); i = i + (u32)1)
            _m.funcs().add(tramps.get(i));
        }

    // A plain function given where a `^` is wanted is WIDENED to { fn, the
    // signature's trampoline }. Which pairs are widened was told by comparing
    // the code word with this unit's trampoline, but each unit has its own
    // copy, so a library took a client's widened function for a receiver and
    // registered its code address as an object (#1249). On the targets that
    // link separately built libraries the receiver word carries a tag instead:
    // (fn << 1) | 1, which no object has (objects are at least 2-aligned) and
    // which survives any code alignment, arm9's Thumb bit and a wasm table
    // index; the trampoline shifts it back. xt6502 and m68k (field cap 1 and
    // 2) link no separate libraries and keep the comparison. As the
    // reference's tagsWidenedFunctions.
    bool tagsWidened(void)
        {
        return _fieldCap > (u32)2;
        }
    String* widenedIntIr(void)
        {
        return String.withCString(_ptrW == (u32)8 ? "U64" : "U32");
        }
    IRValue* tagWidenedFn(IRValue* fnPtr)
        {
        String* it = widenedIntIr();
        Array* pops = new Array();
        pops.add((Object*)IROperand.useVal(fnPtr));
        IRValue* pint = emit(String.withCString("PtrToInt"), it, pops);
        IRValue* one = constOfIr((i64)1, it);
        IRValue* sh = emitBin(String.withCString("Shl"), it, pint, one);
        IRValue* tg = emitBin(String.withCString("Or"), it, sh, one);
        Array* tops = new Array();
        tops.add((Object*)IROperand.useVal(tg));
        return emit(String.withCString("IntToPtr"), ptrTo(String.withCString("Void")), tops);
        }

    // The code address in a `^`'s receiver word: shifted back when the word is
    // a widened function's (bit 0 set), the word itself (an object) when not.
    IRValue* untagWidenedWord(IRValue* w)
        {
        String* it = widenedIntIr();
        String* pv = ptrTo(String.withCString("Void"));
        Array* pops = new Array();
        pops.add((Object*)IROperand.useVal(w));
        IRValue* wint = emit(String.withCString("PtrToInt"), it, pops);
        IRValue* one = constOfIr((i64)1, it);
        IRValue* bit = emitBin(String.withCString("And"), it, wint, one);
        IRValue* none = constOfIr((i64)0, it);
        IRInsn* cmp = IRInsn.with(String.withCString("ICmp"));
        cmp.setRes(new IRValue(String.withCString("Bool")));
        cmp.setPred(String.withCString("NE"));
        cmp.add(IROperand.useVal(bit));
        cmp.add(IROperand.useVal(none));
        _blk.add(cmp);
        IRValue* sh = emitBin(String.withCString("LShr"), it, wint, one);
        Array* tops = new Array();
        tops.add((Object*)IROperand.useVal(sh));
        IRValue* code = emit(String.withCString("IntToPtr"), pv, tops);
        Array* sops = new Array();
        sops.add((Object*)IROperand.useVal(cmp.res()));
        sops.add((Object*)IROperand.useVal(code));
        sops.add((Object*)IROperand.useVal(w));
        return emit(String.withCString("Select"), pv, sops);
        }

    String* boundTrampoline(String* boundSpelling)
        {
        String* sig = boundSignatureOf(boundSpelling);
        Object* have = _tramps.get((Hashable*)sig);
        if (have != 0)
            return (String*)have;
        String* name = String.withCString("__bm_tramp_");
        for (u32 i = (u32)0; i < sig.byteLength(); i = i + (u32)1)
            {
            u8 c = sig.byteAt(i);
            bool ok = (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z') || (c >= (u8)'0' && c <= (u8)'9');
            name.appendByte(ok ? c : (u8)'_');
            }
        Array* ptys = sigParamTypes(sig);
        String* ret = sigReturnType(sig);

        String* ssig = String.withCString("(");
        ssig.append(ptrTo(String.withCString("Void")));
        for (u32 i = (u32)0; i < ptys.count(); i = i + (u32)1)
            {
            ssig.appendCString(", ");
            ssig.append(irType((String*)ptys.get(i)));
            }
        ssig.appendCString(") -> ");
        ssig.append(irType(ret));
        _m.addSym(IRSymbol.func(name, ssig, false, false));
        _tramps.set((Hashable*)sig, (Object*)name);
        emitTrampolineBody(name, ptys, ret);
        return name;
        }

    void emitTrampolineBody(String* name, Array* ptys, String* ret)
        {
        IRFunc* saveFn = _fn;
        IRBlock* saveBlk = _blk;
        IRValue* saveMem = _mem;
        _fn = new IRFunc();
        _fn.setName(name);
        _fn.setRet(irType(ret));
        IRValue* codeP = new IRValue(ptrTo(String.withCString("Void")));
        _fn.addParam(codeP);
        Array* args = new Array();
        for (u32 i = (u32)0; i < ptys.count(); i = i + (u32)1)
            {
            IRValue* v = new IRValue(irType((String*)ptys.get(i)));
            _fn.addParam(v);
            args.add((Object*)v);
            }
        _mem = new IRValue(String.withCString("Mem"));
        _fn.addParam(_mem);
        _blk = new IRBlock(String.withCString("bb_entry"));
        _fn.addBlock(_blk);

        IRValue* target = codeP;
        if (tagsWidened())
            {
            // The receiver word is (fn << 1) | 1: shift it back (#1249).
            String* it = widenedIntIr();
            Array* pops = new Array();
            pops.add((Object*)IROperand.useVal(codeP));
            IRValue* pint = emit(String.withCString("PtrToInt"), it, pops);
            IRValue* one = constOfIr((i64)1, it);
            IRValue* sh = emitBin(String.withCString("LShr"), it, pint, one);
            Array* tops = new Array();
            tops.add((Object*)IROperand.useVal(sh));
            target = emit(String.withCString("IntToPtr"), ptrTo(String.withCString("Void")), tops);
            }
        IRInsn* c = IRInsn.with(String.withCString("CallIndirect"));
        c.add(IROperand.useVal(target));
        for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
            c.add(IROperand.useVal((IRValue*)args.get(i)));
        c.add(IROperand.useVal(_mem));
        IRValue* r = (IRValue*)0;
        if (!isName(irType(ret), "Void"))
            {
            r = new IRValue(irType(ret));
            c.setRes(r);
            }
        IRValue* nm = new IRValue(String.withCString("Mem"));
        c.setMemRes(nm);
        c.setCc(String.withCString("CallConv::Standard"));
        _blk.add(c);
        _mem = nm;
        IRInsn* rt = IRInsn.with(String.withCString("Return"));
        if (r != 0)
            rt.add(IROperand.useVal(r));
        rt.add(IROperand.useVal(_mem));
        _blk.setTerm(rt);
        _pendingFns.add((Object*)_fn);
        _fn = saveFn;
        _blk = saveBlk;
        _mem = saveMem;
        }

    // `u8(u8, u16)` -> the parameter spellings, and the return spelling.
    Array* sigParamTypes(String* sig)
        {
        Array* out = new Array();
        u32 open = String.notFound();
        for (u32 i = (u32)0; i < sig.byteLength(); i = i + (u32)1)
            if (sig.byteAt(i) == (u8)'(')
                {
                open = i;
                break;
                }
        if (open == String.notFound())
            return out;
        u32 start = open + (u32)1;
        u32 depth = (u32)0;
        for (u32 i = start; i < sig.byteLength(); i = i + (u32)1)
            {
            u8 c = sig.byteAt(i);
            if (c == (u8)'(')
                depth = depth + (u32)1;
            else if (c == (u8)')' && depth > (u32)0)
                depth = depth - (u32)1;
            else if ((c == (u8)',' || c == (u8)')') && depth == (u32)0)
                {
                if (i > start)
                    {
                    String* p = sig.substringBytes(start, i - start).trimmed();
                    if (p.byteLength() > (u32)0 && !isName(p, "void"))
                        out.add((Object*)p);
                    }
                start = i + (u32)1;
                if (c == (u8)')')
                    break;
                }
            }
        return out;
        }

    String* sigReturnType(String* sig)
        {
        for (u32 i = (u32)0; i < sig.byteLength(); i = i + (u32)1)
            if (sig.byteAt(i) == (u8)'(')
                return sig.substringBytes((u32)0, i);
        return sig;
        }

    // `x++` / `++x` / `x--`. The constant is emitted at the VARIABLE's type,
    // not at the literal width a `+ 1` would have used, and the result is
    // rebound. A postfix yields the value from BEFORE the step.
    // A GLOBAL — or a class's own static — has no SSA name to rebind: it is
    // memory, so stepping it is a load, an add and a store, and the address is
    // formed for each half rather than shared between them.
    IRValue* stepGlobal(Node* n, String* who, bool postfix)
        {
        String* gname = who;
        Object* gt = _globals.get((Hashable*)gname);
        if (gt == 0 && _curClass != 0)
            {
            String* sg = staticIvarFor(_curClass, who);
            if (sg != 0)
                {
                gname = sg;
                gt = (Object*)staticIvarTypeFor(_curClass, who);
                }
            }
        if (gt == 0)
            return (IRValue*)0;
        String* gty = (String*)gt;
        IRValue* old = loadGlobal(gname, gty);
        IRValue* nxt3 = stepValue(old, gty, isName(n.op(), "++"));
        storeGlobalARC(gname, gty, nxt3, (Node*)0);
        return postfix ? old : nxt3;
        }

    IRValue* lowerStep(Node* n, bool postfix)
        {
        staticMemberKid(n, (u32)0);              // `Class.field++` (#1991)
        if (_failed)
            return (IRValue*)0;
        Node* target = n.kid((u32)0);
        // `p[i]++` is a read-modify-write of a PLACE. The address is formed
        // once and used for both halves — recomputing it would evaluate the
        // index twice, and a stepping index would then write somewhere else.
        if (target.kind() == (u16)nkSubscript || (target.kind() == (u16)nkUnary && isName(target.op(), "*")))
            {
            IRValue* addr = (target.kind() == (u16)nkSubscript)
                                ? elementAddr(target)
                                : lowerExpr(target.kid((u32)0));
            if (_failed)
                return (IRValue*)0;
            String* ety = target.ty();
            IRValue* old = loadThrough(addr, ety);
            IRValue* nxt2 = stepValue(old, ety, isName(n.op(), "++"));
            storeThrough(addr, nxt2);
            return postfix ? old : nxt2;
            }
        // `s.n++` / `p->m++` — a read-modify-write of a struct/class FIELD.
        // The 0.5 ++/-- rework dropped this lvalue shape (c2xc bug 35);
        // memberAddr forms the field address once, exactly as the subscript
        // case forms an element address.
        if (target.kind() == (u16)nkMember)
            {
            IRValue* maddr = memberAddr(target);
            if (_failed)
                return (IRValue*)0;
            String* mety = target.ty();
            IRValue* mold = loadThrough(maddr, mety);
            IRValue* mnxt = stepValue(mold, mety, isName(n.op(), "++"));
            storeThrough(maddr, mnxt);
            return postfix ? mold : mnxt;
            }
        if (target.kind() != (u16)nkIdent)
            {
            giveUpAt(String.withCString("step of a non-local"), n); // located (bug 35)
            return (IRValue*)0;
            }
        // A pinned local's step is a read-modify-write of the SLOT: rebinding
        // an SSA name would lose the increment the moment anything reads
        // through the address again.
        IRPinned* pin = pinOf(target.name());
        if (pin != 0)
            {
            String* pty = (String*)_pinAst.get((Hashable*)target.name());
            IRValue* old = loadThrough(pinAddr(pin), pty);
            IRValue* nxt = stepValue(old, pty, isName(n.op(), "++"));
            storeThrough(pinAddr(pin), nxt);
            return postfix ? old : nxt;
            }
        Object* tyo = _localTypes.get((Hashable*)target.name());
        if (tyo == 0)
            {
            // A bare IVAR (`outstanding++` inside a method — implicit self) is
            // a read-modify-write of the ivar SLOT, exactly like
            // `self.outstanding++`. Without it the increment was rejected as a
            // "step of a non-local" (c2xc bug 35, the implicit-this half; the
            // reference silently lost it instead). Before a global of the same
            // name, as a plain read finds it (#1466).
            if (_curClass != 0 && ivarIndexOf(target.name()) >= (i32)0)
                {
                IRValue* iaddr = ivarAddr(target.name(), target);
                String* ity = (String*)_curClass.ivarType().get((Hashable*)target.name());
                IRValue* iold = loadThrough(iaddr, ity);
                IRValue* inxt = stepValue(iold, ity, isName(n.op(), "++"));
                storeThrough(iaddr, inxt);
                return postfix ? iold : inxt;
                }
            IRValue* gv = stepGlobal(n, target.name(), postfix);
            if (gv != 0 || _failed)
                return gv;
            giveUpAt(String.withCString("step of a non-local"), n); // located (bug 35)
            return (IRValue*)0;
            }
        String* ty = (String*)tyo;
        IRValue* cur = (IRValue*)_locals.get((Hashable*)target.name());
        IRValue* next = stepValue(cur, ty, isName(n.op(), "++"));
        _locals.set((Hashable*)target.name(), (Object*)next);
        return postfix ? cur : next;
        }

    IRValue* stringAddr(String* text)
        {
        // Identical literals SHARE a symbol. Two `""`s are the same bytes and
        // the same address, and emitting one symbol each both bloats the data
        // and renumbers every literal after them.
        if (_strByText == 0)
            {
            _strByText = new Map();
            _strCount = (u32)0;
            }
        Object* have = _strByText.get((Hashable*)text);
        if (have != 0)
            {
            Array* hops = new Array();
            hops.add((Object*)IROperand.sym((String*)have));
            return emit(String.withCString("AddrOf"),
                        String.withCString("Ptr(U8, unbanked)"), hops);
            }
        Array* bytes = new Array();
        for (u32 i = (u32)0; i < text.byteLength(); i = i + (u32)1)
            bytes.add((Object*)Number.with((u32)text.byteAt(i)));
        bytes.add((Object*)Number.with((u32)0));
        String* name = String.withCString("str_");
        name.appendFormat("%ld", (i32)_strCount);
        _strCount = _strCount + (u32)1;
        _strByText.set((Hashable*)text, (Object*)name);
        _m.addSym(IRSymbol.stringLit(name, bytes));
        Array* ops = new Array();
        ops.add((Object*)IROperand.sym(name));
        return emit(String.withCString("AddrOf"), String.withCString("Ptr(U8, unbanked)"), ops);
        }

    // A Load takes an address and the memory token and hands back the value
    // and the next token. Every read of memory in this file goes through it.
    // The nibble shift of an f4 element's address, or 0 for any other.
    IRValue* nibShiftOf(IRValue* addr)
        {
        for (u32 i = _nibAddrs.count(); i > (u32)0; i = i - (u32)1)
            if ((IRValue*)_nibAddrs.get(i - (u32)1) == addr)
                return (IRValue*)_nibShifts.get(i - (u32)1);
        return (IRValue*)0;
        }

    // An f4 element read: its byte, shifted down and masked to 4 bits.
    IRValue* loadNibble(IRValue* addr, IRValue* sh)
        {
        String* u8T = String.withCString("U8");
        IRValue* b = loadThroughIr(addr, u8T);
        IRValue* v = emitBin(String.withCString("LShr"), u8T, b, sh);
        IRValue* m = constOfIr((i64)15, u8T);
        return emitBin(String.withCString("And"), u8T, v, m);
        }

    // A Const of an IR type.
    IRValue* constOfIr(i64 v, String* irTy)
        {
        Array* ops = new Array();
        ops.add((Object*)IROperand.immI((i32)v, irTy));
        return emit(String.withCString("Const"), irTy, ops);
        }

    // p with bit 63 clear, as a pointer of type pty (#636 3b).
    IRValue* untagElement(IRValue* p, String* pty)
        {
        String* u64t = String.withCString("U64");
        Array* po = new Array();
        po.add((Object*)IROperand.useVal(p));
        IRValue* pi = emit(String.withCString("PtrToInt"), u64t, po);
        IRValue* l = emitBin(String.withCString("Shl"), u64t, pi, constOfIr((i64)1, u64t));
        IRValue* r = emitBin(String.withCString("LShr"), u64t, l, constOfIr((i64)1, u64t));
        Array* io = new Array();
        io.add((Object*)IROperand.useVal(r));
        return emit(String.withCString("IntToPtr"), pty, io);
        }

    // ea | (zext(idx != 0) << 63), as a pointer of type pty (#636 3b).
    IRValue* tagElement(IRValue* ea, IRValue* idx, String* pty)
        {
        String* u64t = String.withCString("U64");
        IRInsn* c = IRInsn.with(String.withCString("ICmp"));
        c.setRes(new IRValue(String.withCString("Bool")));
        c.setPred(String.withCString("NE"));
        c.add(IROperand.useVal(idx));
        c.add(IROperand.useVal(constOfIr((i64)0, idx.ty())));
        _blk.add(c);
        Array* zo = new Array();
        zo.add((Object*)IROperand.useVal(c.res()));
        IRValue* z = emit(String.withCString("ZExt"), u64t, zo);
        IRValue* sh = emitBin(String.withCString("Shl"), u64t, z, constOfIr((i64)63, u64t));
        Array* po = new Array();
        po.add((Object*)IROperand.useVal(ea));
        IRValue* pi = emit(String.withCString("PtrToInt"), u64t, po);
        IRValue* o = emitBin(String.withCString("Or"), u64t, pi, sh);
        Array* io = new Array();
        io.add((Object*)IROperand.useVal(o));
        return emit(String.withCString("IntToPtr"), pty, io);
        }

    // An f4 element write: a read-modify-write of its byte, the other nibble
    // kept. Not atomic: two threads writing the two halves of one byte race,
    // which par's even split rules out and Fp4.xc's f4StoreAtomic serves.
    void storeNibble(IRValue* addr, IRValue* sh, IRValue* v)
        {
        String* u8T = String.withCString("U8");
        IRValue* m15 = constOfIr((i64)15, u8T);
        IRValue* low = emitBin(String.withCString("And"), u8T, v, m15);
        IRValue* nv = emitBin(String.withCString("Shl"), u8T, low, sh);
        IRValue* mask = emitBin(String.withCString("Shl"), u8T, m15, sh);
        IRValue* ff = constOfIr((i64)255, u8T);
        IRValue* inv = emitBin(String.withCString("Xor"), u8T, mask, ff);
        IRValue* b = loadThroughIr(addr, u8T);
        IRValue* keep = emitBin(String.withCString("And"), u8T, b, inv);
        IRValue* nb = emitBin(String.withCString("Or"), u8T, keep, nv);
        IRInsn* st = IRInsn.with(String.withCString("Store"));
        IRValue* nextMem = new IRValue(String.withCString("Mem"));
        st.setMemRes(nextMem);
        st.add(IROperand.useVal(addr));
        st.add(IROperand.useVal(nb));
        st.add(IROperand.useVal(_mem));
        _blk.add(st);
        _mem = nextMem;
        }

    IRValue* loadThrough(IRValue* addr, String* astTy)
        {
        IRValue* nsh = _nibAddrs.count() > (u32)0 ? nibShiftOf(addr) : (IRValue*)0;
        if (nsh != (IRValue*)0)
            return loadNibble(addr, nsh);
        IRInsn* ld = IRInsn.with(String.withCString("Load"));
        IRValue* res = new IRValue(irType(astTy));
        IRValue* nextMem = new IRValue(String.withCString("Mem"));
        ld.setRes(res);
        ld.setMemRes(nextMem);
        ld.add(IROperand.useVal(addr));
        ld.add(IROperand.useVal(_mem));
        _blk.add(ld);
        _mem = nextMem;
        return res;
        }

    // …the same load, but with the pointee named as an IR type already. The
    // error channel has no AST type to spell: it holds "some Error@", which is
    // an opaque pointer and nothing narrower.
    IRValue* loadThroughIr(IRValue* addr, String* irTy)
        {
        IRInsn* ld = IRInsn.with(String.withCString("Load"));
        IRValue* res = new IRValue(irTy);
        IRValue* nextMem = new IRValue(String.withCString("Mem"));
        ld.setRes(res);
        ld.setMemRes(nextMem);
        ld.add(IROperand.useVal(addr));
        ld.add(IROperand.useVal(_mem));
        _blk.add(ld);
        _mem = nextMem;
        return res;
        }

    void storeThrough(IRValue* addr, IRValue* v)
        {
        storeThrough(addr, v, true);
        }

    // `consumes` says whether the SLOT takes ownership of a +1 temp. Every real
    // slot does. The vararg marshalling area does NOT: `__xtc_va_buf` is a
    // scratch buffer nobody owns, so consuming there dropped the release and
    // leaked — `printf("%@", obj.child())` never freed the child (bug 037).
    //
    // The comment this replaces reasoned that consuming into a non-owning slot
    // "only leaks (the safe side), never over-releases". That was true, and the
    // outcome was exactly as predicted: it leaked.
    void storeThrough(IRValue* addr, IRValue* v, bool consumes)
        {
        IRValue* nsh = _nibAddrs.count() > (u32)0 ? nibShiftOf(addr) : (IRValue*)0;
        if (nsh != (IRValue*)0)
            {
            storeNibble(addr, nsh, v);
            return;
            }
        // Storing a +1 into memory transfers ownership to that slot.
        if (consumes)
            consumeOwnedTemp(v);
        IRInsn* st = IRInsn.with(String.withCString("Store"));
        IRValue* nextMem = new IRValue(String.withCString("Mem"));
        st.setMemRes(nextMem);
        st.add(IROperand.useVal(addr));
        st.add(IROperand.useVal(v));
        st.add(IROperand.useVal(_mem));
        _blk.add(st);
        _mem = nextMem;
        }

    // ── pinned locals ────────────────────────────────────────────────────
    // A pinned local is not a value, it is a place. `p` names the SLOT, and
    // every read is AddrOf + Load, every write AddrOf + Store — which is
    // exactly what makes an aliased write through `&p` observable.

    // Reaching a declaration selects the slot for the type it declares. The
    // same name declared four times as `u8` and once as `u16` has TWO slots,
    // not five: the type is what tells them apart, not the count.
    void advancePinSlot(Node* decl)
        {
        String* name = decl.name();
        if (name == 0 || decl.op() == 0)
            return;
        Object* seq = _pinSeq.get((Hashable*)name);
        if (seq == 0)
            return;
        Array* all = (Array*)seq;
        Array* tys = (Array*)_pinDeclTys.get((Hashable*)name);
        if (tys == 0)
            return;
        // THIS declaration's slot, by its key (type and shadow depth, #1588);
        // a declaration the walk did not see falls back to its type.
        Object* myKey = _pinDeclAt.get((Hashable*)declPosKey(decl));
        Array* keys = (Array*)_pinDeclKeys.get((Hashable*)name);
        for (u32 i = (u32)0; i < tys.count() && i < all.count(); i = i + (u32)1)
            {
            if (myKey != 0 && keys != 0 && i < keys.count())
                {
                if (!((String*)keys.get(i)).equals((String*)myKey))
                    continue;
                }
            else if (!((String*)tys.get(i)).equals(decl.op()))
                continue;
            _pins.set((Hashable*)name, all.get(i));
            _pinAst.set((Hashable*)name, tys.get(i));
            // Rebind ARRAY-NESS to THIS declaration too. _arrayElem is keyed by
            // NAME, so an array declaration anywhere in the function made every
            // bare-name use of that name decay to the array's address — a
            // sibling block's scalar of the same name included. The scope
            // save/restore already unwinds it on pop, so setting it per
            // declaration is all that was missing.
            if (all.count() > (u32)1)
                {
                if (isArrayLike(decl.op()))
                    _arrayElem.set((Hashable*)name, (Object*)elementOf(decl.op()));
                else
                    _arrayElem.remove((Hashable*)name);
                }
            return;
            }
        }

    IRPinned* pinOf(String* name)
        {
        if (name == 0)
            return (IRPinned*)0;
        Object* o = _pins.get((Hashable*)name);
        if (o == 0)
            return (IRPinned*)0;
        return (IRPinned*)o;
        }

    // The address a read or write of the local uses. For an auto-zeroing slot
    // that is the PAYLOAD, two words in — the links are the runtime's, not the
    // program's, and every load and store stays unchanged because of it.
    IRValue* pinAddr(IRPinned* p)
        {
        return pinAddrNamed(p, (String*)0);
        }

    IRValue* pinAddrNamed(IRPinned* p, String* name)
        {
        IRValue* base = pinSlotAddr(p);
        if (name == 0 || !_weakLocals.has(name))
            return base;
        String* payload = (String*)_pinAst.get((Hashable*)name);
        return fieldAddr(base, (u32)2, ptrTo(irType(payload)));
        }

    // The slot's own address — the whole [prev, next, payload] for a weak one.
    IRValue* pinSlotAddr(IRPinned* p)
        {
        Array* ops = new Array();
        ops.add((Object*)IROperand.useVal(p.val()));
        return emit(String.withCString("AddrOf"), ptrTo(p.ty()), ops);
        }

    // Copy each `&`-taken scalar/pointer parameter into its own frame slot,
    // once, before any user statement (bug 202) — see preScanPinned's param
    // branch. From here reads/writes of the name route through the pinned slot,
    // so the param value is read exactly here and `AddrOf name` targets the
    // slot, not the param value; that is what makes such a function safe to
    // inline. Sorted by name for a deterministic prologue order.
    void emitPinnedParamCopies()
        {
        if (_pinnedParamInit.count() == (u32)0)
            return;
        Array* pnames = sortedNames(_pinnedParamInit.allKeys());
        for (u32 pi = (u32)0; pi < pnames.count(); pi = pi + (u32)1)
            {
            String* pn = (String*)pnames.get(pi);
            IRPinned* p = pinOf(pn);
            IRValue* pv = (IRValue*)_pinnedParamInit.get((Hashable*)pn);
            if (p == (IRPinned*)0 || pv == (IRValue*)0)
                continue;
            // A class-pointer parameter whose address is taken OWNS its slot
            // from entry: a callee's `*out = v` releases what was there, and
            // that was the caller's borrowed argument (bug 584).
            String* pty = (String*)_pinAst.get((Hashable*)pn);
            bool strong = isClassPointer(pty);
            if (strong)
                refOp(String.withCString("Retain"), pv);
            storeThrough(pinAddrNamed(p, pn), pv);
            if (strong)
                enrolStrongPin(pn, pty);
            }
        }

    // Bug 584: an address-taken class-pointer local is a STRONG SLOT. Its
    // stores retain and release like any strong local's, and every scope exit
    // releases what the slot holds — whoever put it there.
    void enrolStrongPin(String* name, String* astTy)
        {
        if (!isClassPointer(astTy))
            return;
        _strongPins.set((Hashable*)name, (Object*)astTy);
        noteStrongLocal(name);
        }

    // A `^` goes falsy the instant its receiver dies, so its RECV word — the
    // same word truthiness tests, and the same word a `weak:T@` slot holds — is
    // what goes in the side table. That uniformity is the point: the runtime
    // zeroes word 0 whatever kind of slot it is, with no tag per node.
    //
    // A WIDENED plain function is the exception. Its recv is a code address:
    // nothing ever frees it, so the entry could never fire and would just burn
    // one of the table's bounded slots forever. A `^` of one signature can only
    // carry one trampoline, so one compare settles it — branchless, by
    // registering a null object, which the runtime already ignores.
    // A right-hand side that is STATICALLY a plain function being widened
    // needs no entry at all: its recv word is a code address, nothing ever
    // frees it, and the entry could never fire.
    bool isWidenedFn(Node* rhs)
        {
        if (rhs == 0 || rhs.ty() == 0)
            return false;
        String* t = stripQual(rhs.ty());
        if (isBoundSig(t))
            return false;
        for (u32 i = (u32)0; i < t.byteLength(); i = i + (u32)1)
            if (t.byteAt(i) == (u8)'(')
                return true;
        return false;
        }

    void registerBoundPair(IRValue* fatAddr, IRValue* fatVal, String* boundTy)
        {
        String* ptrT = ptrTo(String.withCString("Void"));
        IRValue* recvAddr = fieldAddr(fatAddr, (u32)0, ptrTo(ptrT));
        Array* r0 = new Array();
        r0.add((Object*)IROperand.useVal(fatVal));
        r0.add((Object*)IROperand.immI((i32)0, String.withCString("U16")));
        IRValue* recv = emit(String.withCString("AggExtract"), ptrT, r0);
        Array* r1 = new Array();
        r1.add((Object*)IROperand.useVal(fatVal));
        r1.add((Object*)IROperand.immI((i32)1, String.withCString("U16")));
        IRValue* code = emit(String.withCString("AggExtract"), ptrT, r1);

        String* trampName = boundTrampoline(stripQual(boundTy));
        IRInsn* cmp = IRInsn.with(String.withCString("ICmp"));
        cmp.setRes(new IRValue(String.withCString("Bool")));
        if (tagsWidened())
            {
            // A widened function's receiver word is tagged (#1249).
            String* it = widenedIntIr();
            Array* pops = new Array();
            pops.add((Object*)IROperand.useVal(recv));
            IRValue* rint = emit(String.withCString("PtrToInt"), it, pops);
            IRValue* one = constOfIr((i64)1, it);
            IRValue* bit = emitBin(String.withCString("And"), it, rint, one);
            IRValue* none = constOfIr((i64)0, it);
            cmp.setPred(String.withCString("NE"));
            cmp.add(IROperand.useVal(bit));
            cmp.add(IROperand.useVal(none));
            }
        else
            {
            Array* tops = new Array();
            tops.add((Object*)IROperand.sym(trampName));
            IRValue* tramp = emit(String.withCString("AddrOf"), ptrT, tops);
            cmp.setPred(String.withCString("EQ"));
            cmp.add(IROperand.useVal(code));
            cmp.add(IROperand.useVal(tramp));
            }
        _blk.add(cmp);
        Array* zops = new Array();
        zops.add((Object*)IROperand.immI((i32)0, ptrT));
        IRValue* zero = emit(String.withCString("Const"), ptrT, zops);
        Array* sops = new Array();
        sops.add((Object*)IROperand.useVal(cmp.res()));
        sops.add((Object*)IROperand.useVal(zero));
        sops.add((Object*)IROperand.useVal(recv));
        IRValue* obj = emit(String.withCString("Select"), ptrT, sops);

        weakOp(String.withCString("WeakUnregister"), recvAddr, (IRValue*)0);
        weakOp(String.withCString("WeakRegister"), recvAddr, obj);
        }

    // A local's two link words start as whatever the frame last held, so they
    // are zeroed at the declaration. An object's ivars get this for free from
    // `new`; a frame slot does not, and the first unregister would otherwise
    // follow a garbage `pprev` and write through it.
    void weakLinkInit(String* name)
        {
        IRPinned* p = pinOf(name);
        if (p == 0)
            return;
        IRValue* base = pinSlotAddr(p);
        String* link = ptrTo(String.withCString("Void"));
        Array* zops = new Array();
        zops.add((Object*)IROperand.immI((i32)0, link));
        IRValue* z = emit(String.withCString("Const"), link, zops);
        storeThrough(fieldAddr(base, (u32)0, ptrTo(link)), z);
        storeThrough(fieldAddr(base, (u32)1, ptrTo(link)), z);
        }

    // Zero the hidden LINK words of every auto-zeroing field in a STRUCT LOCAL,
    // at its declaration.
    //
    // A frame slot holds whatever the last call left there, so the links start
    // as garbage and the first unregister would follow a garbage `pprev` and
    // write through it. An object's ivars get zeroed by `new`; a frame slot does
    // not. Same lesson as a plain weak local (weakLinkInit) — it was simply
    // never extended to a struct that CONTAINS such fields.
    void structWeakLinkInit(String* name, String* astTy)
        {
        IRPinned* p = pinOf(name);
        if (p == (IRPinned*)0 || astTy == (String*)0)
            return;
        Node* st = (Node*)_structs.get((Hashable*)stripQual(astTy));
        if (st == (Node*)0)
            return;

        String* link = ptrTo(String.withCString("Void"));
        IRValue* z = (IRValue*)0;
        u32 idx = (u32)0;
        for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
            {
            String* ft = st.kid(i).op();
            if (!isWeakSlot(ft))
                {
                idx = idx + (u32)1;
                continue;
                }
            // One Const for the whole struct, but the base address is formed
            // again per field — the order the instructions come out in is the
            // order they are compared in.
            if (z == (IRValue*)0)
                {
                Array* zops = new Array();
                zops.add((Object*)IROperand.immI((i32)0, link));
                z = emit(String.withCString("Const"), link, zops);
                }
            IRValue* base = pinSlotAddr(p);
            storeThrough(fieldAddr(base, idx, ptrTo(link)), z);
            storeThrough(fieldAddr(base, idx + (u32)1, ptrTo(link)), z);
            idx = idx + (u32)3;
            }
        }

    // Re-link every auto-zeroing slot in a struct that was just COPIED whole
    // into `dstAddr`.
    //
    // An aggregate copy is a Load+Store of the entire struct, so it duplicates
    // the payload AND the two hidden link words — but linking is a side effect
    // the copy never performs. The destination LOOKED registered and was not:
    // when the referent died the runtime walked its chain, found only the
    // source slot and zeroed that, while the copy kept its stale pointer and
    // `if (h.p)` still tested true. Both slot kinds ride the same links, so
    // `weak:T@` and `^` were both affected.
    //
    // Zeroing the copied links FIRST is mandatory: _xtc_weak_register opens
    // with an unregister that follows the slot's CURRENT links, and a fresh
    // copy's pprev still points into the SOURCE's chain — registering blind
    // would splice the destination into the source's neighbours and write
    // through them.
    void relinkWeakSlotsAfterCopy(IRValue* dstAddr, String* astTy)
        {
        if (dstAddr == (IRValue*)0 || astTy == (String*)0)
            return;
        Node* st = (Node*)_structs.get((Hashable*)stripQual(astTy));
        if (st == (Node*)0)
            return;

        String* link = ptrTo(String.withCString("Void"));
        u32 idx = (u32)0;
        for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
            {
            Node* f = st.kid(i);
            String* ft = f.op();
            if (!isWeakSlot(ft))
                {
                idx = idx + (u32)1;
                continue;
                }

            // The link words are real IR fields immediately before the payload
            // — idx and idx+1, payload at idx+2.
            Array* zops = new Array();
            zops.add((Object*)IROperand.immI((i32)0, link));
            IRValue* z = emit(String.withCString("Const"), link, zops);
            storeThrough(fieldAddr(dstAddr, idx, ptrTo(link)), z);
            storeThrough(fieldAddr(dstAddr, idx + (u32)1, ptrTo(link)), z);

            IRValue* slotA = fieldAddr(dstAddr, idx + (u32)2, ptrTo(irType(ft)));
            IRValue* pv = loadThrough(slotA, ft);
            if (isBoundSig(stripQual(ft)))
                registerBoundPair(slotA, pv, ft);
            else
                {
                weakOp(String.withCString("WeakRegister"), slotA, pv);
                }
            idx = idx + (u32)3;
            }
        }

    // An ARRAY local decays at every bare-name use: `a` is `&a[0]`, not the
    // aggregate's contents. So its address comes out typed as a pointer to the
    // ELEMENT, and the caller's ElementAddr strides by one element rather than
    // by the whole array.
    IRValue* arrayDecayAddr(String* name, IRPinned* p)
        {
        String* elem = (String*)_arrayElem.get((Hashable*)name);
        Array* ops = new Array();
        ops.add((Object*)IROperand.useVal(p.val()));
        return emit(String.withCString("AddrOf"), ptrTo(irType(elem)), ops);
        }

    IRValue* fieldAddr(IRValue* base, u32 index, String* fieldTy)
        {
        Array* ops = new Array();
        ops.add((Object*)IROperand.useVal(base));
        ops.add((Object*)IROperand.immI((i32)index, String.withCString("U8")));
        return emit(String.withCString("FieldAddr"), fieldTy, ops);
        }

    // The ADDRESS of an aggregate lvalue — the thing a member access indexes
    // into. A name resolves to its slot or its global; a nested member or a
    // subscript resolves through the enclosing address.
    IRValue* aggregateAddr(Node* e)
        {
        if (e == 0)
            {
            giveUp(String.withCString("null aggregate lvalue"));
            return (IRValue*)0;
            }
        if (e.kind() == (u16)nkIdent)
            {
            IRPinned* p = pinOf(e.name());
            // The PAYLOAD's address for an auto-zeroing slot: the two link
            // words in front of it are the runtime's, not the program's.
            if (p != 0)
                return pinAddrNamed(p, e.name());
            if (ivarIndexOf(e.name()) >= (i32)0)
                return ivarAddr(e.name(), e);
            Object* g = _globals.get((Hashable*)e.name());
            if (g != 0)
                {
                Array* ops = new Array();
                ops.add((Object*)IROperand.sym(globalSymName(e.name())));
                return emit(String.withCString("AddrOf"), ptrTo(irType((String*)g)), ops);
                }
            String* w = String.withCString("aggregate lvalue ");
            w.append(e.name());
            giveUp(w);
            return (IRValue*)0;
            }
        if (e.kind() == (u16)nkMember)
            return memberAddr(e);
        if (e.kind() == (u16)nkSubscript && !e.hasFlag((u32)NF_OPCALL))
            return elementAddr(e);
        // `(@p).x` — the deref's OPERAND is already the address, and reading
        // through it first only to take the address again would be one
        // indirection too many. This is what makes the dot form and `p->x`
        // the same access.
        if (e.kind() == (u16)nkUnary && isName(e.op(), "*"))
            return lowerExpr(e.kid((u32)0));
        giveUp(String.withCString("aggregate lvalue shape"));
        return (IRValue*)0;
        }

    // `base.field` / `base->field` as an ADDRESS. The field's index is what the
    // IR carries — the byte offset is the layout's business, not the
    // instruction's.
    // `Class.field`, or `obj.field`, naming a STATIC field (#1991): an
    // identifier for the field's module global, which is registered as a
    // global so every identifier path (a read, a store, `op=`, `++`, `&`)
    // reaches it; or 0. A receiver that is more than a name is lowered first
    // for what it does. As the reference's staticMemberIdent.
    Node* staticMemberIdent(Node* n)
        {
        if (n == 0 || n.kind() != (u16)nkMember || n.kidCount() == (u32)0 || n.getter() != 0)
            return (Node*)0;
        Node* base = n.kid((u32)0);
        // A bare class name (`&Controller.onClick`, a static method) has no
        // type of its own to read.
        if (base == 0 || base.ty() == 0)
            return (Node*)0;
        ClassInfo* ci = classFor(pointeeOf(stripQual(base.ty())));
        if (ci == 0 || ci.ivarIndex().get((Hashable*)n.name()) != 0)
            return (Node*)0;
        String* sg = staticIvarFor(ci, n.name());
        if (sg == 0)
            return (Node*)0;
        if (base.kind() != (u16)nkIdent)
            {
            lowerExpr(base);
            if (_failed)
                return (Node*)0;
            }
        _globals.set((Hashable*)sg, (Object*)staticIvarTypeFor(ci, n.name()));
        Node* id = Node.with((u16)nkIdent);
        id.setName(sg);
        id.setTy(n.ty());
        id.setPos(n.fileId(), n.line(), n.col());
        return id;
        }

    // The kid `i` of n, when it names a static field, becomes the identifier
    // of its global (#1991).
    void staticMemberKid(Node* n, u32 i)
        {
        if (n.kidCount() <= i)
            return;
        Node* id = staticMemberIdent(n.kid(i));
        if (id != 0)
            n.setKid(i, id);
        }

    IRValue* memberAddr(Node* n)
        {
        Node* sid = staticMemberIdent(n);
        if (sid != 0)
            {
            Node* amp = Node.with((u16)nkUnary);
            amp.setOp(String.withCString("&"));
            amp.add(sid);
            String* pt = String.withString(n.ty());
            pt.appendByte((u8)'*');
            amp.setTy(pt);
            amp.setPos(n.fileId(), n.line(), n.col());
            return lowerAddrOf(amp);
            }
        Node* base = n.kid((u32)0);
        String* bt = base.ty();
        // The two words of a `^`, addressed inside the pair the slot holds.
        if (isBoundSig(stripQual(bt)) && (isName(n.name(), "recv") || isName(n.name(), "code")))
            {
            IRValue* pairAddr = aggregateAddr(base);
            if (_failed)
                return (IRValue*)0;
            return fieldAddr(pairAddr, isName(n.name(), "recv") ? (u32)0 : (u32)1,
                             ptrTo(irType(n.ty())));
            }
        // A CLASS receiver: the reference IS the address, and the member is an
        // ivar rather than a struct field, so the field index comes from the
        // class's own map (which already carries the inherited ones).
        ClassInfo* ci = classFor(pointeeOf(bt));
        if (ci != 0)
            {
            Object* idx = ci.ivarIndex().get((Hashable*)n.name());
            if (idx == 0)
                {
                String* w = String.withCString("no ivar ");
                w.append(n.name());
                giveUp(w);
                return (IRValue*)0;
                }
            // The read half of `obj.n op= x` reaches the ivar through the
            // receiver its store formed.
            bool cmpRead = n == _cmpLhs && _cmpAddr != 0;
            IRValue* recv = cmpRead ? takeCmpAddr() : lowerExpr(base);
            if (_failed)
                return (IRValue*)0;
            if (!cmpRead)
                emitFreedCheck(recv, base, n);      // -fcheck-freed (#2000)
            String* ft = (String*)ci.ivarType().get((Hashable*)n.name());
            return fieldAddr(recv, ((Number*)idx).asU32(), ivarFieldPtr(ft));
            }
        Node* st = structDeclFor(pointeeOf(bt));
        if (st == 0)
            {
            String* gg = String.withCString("member of a non-struct A ");
            gg.append(bt);
            gg.appendCString(" .");
            gg.append(n.name());
            giveUp(gg);
            return (IRValue*)0;
            }
        i32 idx = fieldIndexOf(st, n.name());
        if (idx < (i32)0)
            {
            String* w = String.withCString("no field ");
            w.append(n.name());
            giveUp(w);
            return (IRValue*)0;
            }
        String* fieldTy = fieldTypeOf(st, n.name());
        // `->`, or a base that is already a pointer to the struct: the base
        // VALUE is the address. Otherwise the base is an lvalue to address.
        // The read half of `s.f op= x` reaches the field through the base its
        // store formed.
        IRValue* baseAddr = (IRValue*)0;
        if (n == _cmpLhs && _cmpAddr != 0)
            baseAddr = takeCmpAddr();
        else if (n.hasFlag((u32)NF_ARROW) || Types.isPointer(bt))
            baseAddr = lowerExpr(base);
        else
            baseAddr = aggregateAddr(base);
        if (_failed)
            return (IRValue*)0;
        // An instance held by value is addressed as the instance (#756).
        ClassInfo* fvc = valueIvarClass(fieldTy);
        if (fvc != 0)
            return fieldAddr(baseAddr, (u32)idx, fvc.selfPtr());
        return fieldAddr(baseAddr, (u32)idx, ptrTo(irType(fieldTy)));
        }

    // The type a member access reads — the declared type of the field it names.
    String* memberFieldType(Node* n)
        {
        // A `^` has exactly two members and they are not fields of any struct:
        // `.recv` is the receiver word, `.code` the entry point. They exist so
        // two `^`s can be compared for identity.
        if (isBoundSig(stripQual(n.kid((u32)0).ty())) && (isName(n.name(), "recv") || isName(n.name(), "code")))
            return n.ty();
        ClassInfo* ci = classFor(pointeeOf(n.kid((u32)0).ty()));
        if (ci != 0)
            {
            Object* t = ci.ivarType().get((Hashable*)n.name());
            return t == 0 ? (String*)0 : (String*)t;
            }
        Node* st = structDeclFor(pointeeOf(n.kid((u32)0).ty()));
        if (st == 0)
            return (String*)0;
        return fieldTypeOf(st, n.name());
        }

    String* pointeeOf(String* t)
        {
        if (t == 0 || t.byteLength() == (u32)0)
            return t;
        if (t.byteAt(t.byteLength() - (u32)1) == (u8)'*')
            return t.substringBytes((u32)0, t.byteLength() - (u32)1);
        return t;
        }

    // An array lvalue's address, typed as a pointer to its ELEMENT so the
    // caller's ElementAddr strides by one element and not by the whole array.
    // The storage address is the same whatever the pointee type says, so the
    // AddrOf / FieldAddr is emitted with the element-pointer result directly
    // and no cast is needed.
    IRValue* decayArrayBase(Node* base, String* elemPtr)
        {
        if (base.kind() == (u16)nkSubscript && !base.hasFlag((u32)NF_OPCALL))
            return elementAddr(base);
        if (base.kind() == (u16)nkMember)
            {
            Node* owner = base.kid((u32)0);
            String* bt = owner.ty();
            ClassInfo* ci = classFor(pointeeOf(bt));
            if (ci != 0)
                {
                Object* idx = ci.ivarIndex().get((Hashable*)base.name());
                if (idx == 0)
                    {
                    giveUp(String.withCString("no array ivar"));
                    return (IRValue*)0;
                    }
                IRValue* recv = lowerExpr(owner);
                if (_failed)
                    return (IRValue*)0;
                emitFreedCheck(recv, owner, base);      // -fcheck-freed (#2000)
                return fieldAddr(recv, ((Number*)idx).asU32(), elemPtr);
                }
            Node* st = structDeclFor(pointeeOf(bt));
            if (st == 0)
                {
                giveUp(String.withCString("array member of a non-struct"));
                return (IRValue*)0;
                }
            i32 fi = fieldIndexOf(st, base.name());
            if (fi < (i32)0)
                {
                giveUp(String.withCString("no array field"));
                return (IRValue*)0;
                }
            IRValue* baseAddr = (base.hasFlag((u32)NF_ARROW) || Types.isPointer(bt))
                                    ? lowerExpr(owner)
                                    : aggregateAddr(owner);
            if (_failed)
                return (IRValue*)0;
            return fieldAddr(baseAddr, (u32)fi, elemPtr);
            }
        if (base.kind() != (u16)nkIdent)
            {
            giveUp(String.withCString("array base shape"));
            return (IRValue*)0;
            }
        IRPinned* p = pinOf(base.name());
        if (p != 0)
            {
            Array* ops = new Array();
            ops.add((Object*)IROperand.useVal(p.val()));
            return emit(String.withCString("AddrOf"), elemPtr, ops);
            }
        // The order a plain use of the name finds it in (lowerIdentifier): a
        // local, then a field of the class, then a global (#1466). A global
        // array named like a field took its place.
        // A HEAP array is an SSA value, not storage: `u8@ buf = new u8[10]`
        // binds the pointer itself, and that pointer IS the base. There is
        // nothing to take the address of.
        Object* lv = _locals.get((Hashable*)base.name());
        if (lv != 0)
            return (IRValue*)lv;
        // A STATIC array ivar is its class's module global (`__sivar_`), as
        // the reference.
        if (_curClass != 0)
            {
            String* sg = staticIvarFor(_curClass, base.name());
            if (sg != 0)
                {
                Array* ops = new Array();
                ops.add((Object*)IROperand.sym(sg));
                return emit(String.withCString("AddrOf"), elemPtr, ops);
                }
            }
        i32 iv = ivarIndexOf(base.name());
        if (iv >= (i32)0)
            return fieldAddr(_self, (u32)iv, elemPtr);
        if (_globals.get((Hashable*)base.name()) != 0)
            {
            Array* ops = new Array();
            // globalSymName: a static-local array is global-backed under a
            // mangled symbol (bug 174).
            ops.add((Object*)IROperand.sym(globalSymName(base.name())));
            return emit(String.withCString("AddrOf"), elemPtr, ops);
            }
        String* w = String.withCString("array ");
        w.append(base.name());
        w.appendCString(" is neither a local, a global, nor an ivar");
        giveUp(w);
        return (IRValue*)0;
        }

    // `base[i]` — the base's own address if it is an array, the pointer value
    // itself if it is a pointer, and the index widened to the u16 the address
    // arithmetic uses.
    // -fbounds-check: `_xt_check_bounds(ptr, idx, "file:line:col")` before the
    // address is used. The runtime reads the allocation's own header, so the
    // bound is the real one rather than a guess, and the site string is what
    // lets the report name the line — which is only expressible now that nodes
    // carry positions.
    // A FIXED-SIZE array — a local or a global — carries no allocation header,
    // so the header-reading check simply returned and a checked build checked
    // nothing outside the heap. The count is known here, so pass it.
    void emitBoundsCheckN(IRValue* ptr, IRValue* idx, u32 count, Node* at)
        {
        if (!_boundsCheck || ptr == 0 || idx == 0 || count == (u32)0 || inChecker())
            return;
        IRValue* sv = stringAddr(boundsSite(at));
        if (sv == 0)
            return;
        Array* co = new Array();
        co.add((Object*)IROperand.immI((i32)count, String.withCString("U64")));
        IRValue* cnt = emit(String.withCString("Const"), String.withCString("U64"), co);
        idx = checkIndexU64(idx);
        Array* cops = new Array();
        cops.add((Object*)IROperand.sym(runtimeHelper(String.withCString("_xt_check_bounds_n"))));
        cops.add((Object*)IROperand.useVal(ptr));
        cops.add((Object*)IROperand.useVal(idx));
        cops.add((Object*)IROperand.useVal(cnt));
        cops.add((Object*)IROperand.useVal(sv));
        cops.add((Object*)IROperand.useVal(_mem));
        IRInsn* c = IRInsn.with(String.withCString("Call"));
        for (u32 i = (u32)0; i < cops.count(); i = i + (u32)1)
            c.add((IROperand*)cops.get(i));
        IRValue* nm = new IRValue(String.withCString("Mem"));
        c.setMemRes(nm);
        c.setCc(String.withCString("CallConv::Standard"));
        _blk.add(c);
        _mem = nm;
        }

    // A checked build's tensor index (the parser's fuseTensorTypes): `t[i, j]`
    // is a call of the class's _get or _set, and before it each index is
    // checked against its dimension's shape (the instance's `_shape[k]`) as a
    // fixed array's subscript is, with the dimension in the site. As the
    // reference's emitTensorBoundsChecks.
    void emitTensorBoundsChecks(IRValue* recv, ClassInfo* ci, Array* args, Node* at)
        {
        if (inChecker())
            return;
        String* name = ci.name();
        u32 rank = (u32)(name.byteAt(name.byteLength() - (u32)1) - (u8)'0');
        Object* so = ci.ivarIndex().get((Hashable*)String.withCString("_shape"));
        if (so == 0)
            return;
        u32 slot = ((Number*)so).asU32();
        String* pty = ptrTo(String.withCString("U64"));
        for (u32 k = (u32)0; k < rank && k < args.count(); k = k + (u32)1)
            {
            IRValue* base = fieldAddr(recv, slot, pty);
            Array* ko = new Array();
            ko.add((Object*)IROperand.immI((i32)k, String.withCString("U16")));
            IRValue* kv = emit(String.withCString("Const"), String.withCString("U16"), ko);
            Array* eo = new Array();
            eo.add((Object*)IROperand.useVal(base));
            eo.add((Object*)IROperand.useVal(kv));
            IRValue* ea = emit(String.withCString("ElementAddr"), pty, eo);
            IRValue* shape = loadThroughIr(ea, String.withCString("U64"));
            String* site = boundsSite(at);
            site.appendCString(", dimension ");
            site.append(String.withU32(k));
            IRValue* sv = stringAddr(site);
            if (sv == 0)
                return;
            IRValue* idx = checkIndexU64((IRValue*)args.get(k));
            Array* cops = new Array();
            cops.add((Object*)IROperand.sym(runtimeHelper(String.withCString("_xt_check_bounds_n"))));
            cops.add((Object*)IROperand.useVal(ea));
            cops.add((Object*)IROperand.useVal(idx));
            cops.add((Object*)IROperand.useVal(shape));
            cops.add((Object*)IROperand.useVal(sv));
            cops.add((Object*)IROperand.useVal(_mem));
            IRInsn* c = IRInsn.with(String.withCString("Call"));
            for (u32 i = (u32)0; i < cops.count(); i = i + (u32)1)
                c.add((IROperand*)cops.get(i));
            IRValue* nm = new IRValue(String.withCString("Mem"));
            c.setMemRes(nm);
            c.setCc(String.withCString("CallConv::Standard"));
            _blk.add(c);
            _mem = nm;
            }
        }

    // A call of a check routine, `name(args)`, threaded through memory.
    void emitCheckCall(String* name, Array* args)
        {
        IRInsn* c = IRInsn.with(String.withCString("Call"));
        c.add(IROperand.sym(runtimeHelper(name)));
        for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
            c.add(IROperand.useVal((IRValue*)args.get(i)));
        c.add(IROperand.useVal(_mem));
        IRValue* nm = new IRValue(String.withCString("Mem"));
        c.setMemRes(nm);
        c.setCc(String.withCString("CallConv::Standard"));
        _blk.add(c);
        _mem = nm;
        }

    // A checked build's tensor slice (the parser's fuseTensorTypes): `t[a..b,
    // i]` is a call of the class's `__slice_<pattern>`, and before it each
    // position is checked against its dimension's shape: an index as
    // emitTensorBoundsChecks checks one, a range with
    // `_xt_check_tensor_slice(lo, hi, inclusive, shape, "file:line:col,
    // dimension k")` (TensorStorage.xc), a bound left out 0 or the shape. As
    // the reference's emitTensorSliceChecks.
    void emitTensorSliceChecks(IRValue* recv, ClassInfo* ci, String* pattern, Array* args, Node* at)
        {
        if (inChecker())
            return;
        Object* so = ci.ivarIndex().get((Hashable*)String.withCString("_shape"));
        if (so == 0)
            return;
        u32 slot = ((Number*)so).asU32();
        String* pty = ptrTo(String.withCString("U64"));
        u32 a = (u32)0;
        for (u32 k = (u32)0; k < pattern.byteLength(); k = k + (u32)1)
            {
            u8 c = pattern.byteAt(k);
            IRValue* base = fieldAddr(recv, slot, pty);
            Array* ko = new Array();
            ko.add((Object*)IROperand.immI((i32)k, String.withCString("U16")));
            IRValue* kv = emit(String.withCString("Const"), String.withCString("U16"), ko);
            Array* eo = new Array();
            eo.add((Object*)IROperand.useVal(base));
            eo.add((Object*)IROperand.useVal(kv));
            IRValue* ea = emit(String.withCString("ElementAddr"), pty, eo);
            IRValue* shape = loadThroughIr(ea, String.withCString("U64"));
            String* site = boundsSite(at);
            site.appendCString(", dimension ");
            site.append(String.withU32(k));
            IRValue* sv = stringAddr(site);
            if (sv == 0)
                return;
            Array* cargs = new Array();
            if (c == (u8)'i')
                {
                if (a >= args.count())
                    return;
                IRValue* idx = checkIndexU64((IRValue*)args.get(a));
                a = a + (u32)1;
                cargs.add((Object*)ea);
                cargs.add((Object*)idx);
                cargs.add((Object*)shape);
                cargs.add((Object*)sv);
                emitCheckCall(String.withCString("_xt_check_bounds_n"), cargs);
                continue;
                }
            bool lo = c == (u8)'r' || c == (u8)'R' || c == (u8)'f';
            bool hi = c == (u8)'r' || c == (u8)'R' || c == (u8)'t' || c == (u8)'T';
            bool incl = c == (u8)'R' || c == (u8)'T';
            u32 need = a;
            if (lo) need = need + (u32)1;
            if (hi) need = need + (u32)1;
            if (need > args.count())
                return;
            Array* zo = new Array();
            zo.add((Object*)IROperand.immI((i32)0, String.withCString("U64")));
            IRValue* zero = emit(String.withCString("Const"), String.withCString("U64"), zo);
            IRValue* lov = zero;
            if (lo)
                {
                lov = checkIndexU64((IRValue*)args.get(a));
                a = a + (u32)1;
                }
            IRValue* hiv = shape;
            if (hi)
                {
                hiv = checkIndexU64((IRValue*)args.get(a));
                a = a + (u32)1;
                }
            Array* io = new Array();
            io.add((Object*)IROperand.immI(incl ? (i32)1 : (i32)0, String.withCString("U64")));
            IRValue* inv = emit(String.withCString("Const"), String.withCString("U64"), io);
            cargs.add((Object*)lov);
            cargs.add((Object*)hiv);
            cargs.add((Object*)inv);
            cargs.add((Object*)shape);
            cargs.add((Object*)sv);
            emitCheckCall(String.withCString("_xt_check_tensor_slice"), cargs);
            }
        }

    // The checks take the index as a u64. Passed narrower, a CALL was harmless,
    // but an inlined check compares the u64 parameter, which is then the
    // caller's narrower value: reloaded from a 4-byte slot with an 8-byte load,
    // index 0 read as huge (Map's grow loop). So widen it: a signed index
    // sign-extends, so a negative one is out of range.
    IRValue* checkIndexU64(IRValue* idx)
        {
        String* t = idx.ty();
        bool sgn = IRType.is(t, tyI8) || IRType.is(t, tyI16) || IRType.is(t, tyI32);
        bool uns = IRType.is(t, tyU8) || IRType.is(t, tyU16) || IRType.is(t, tyU32);
        if (!sgn && !uns)
            return idx;
        Array* xo = new Array();
        xo.add((Object*)IROperand.useVal(idx));
        return emit(sgn ? String.withCString("SExt") : String.withCString("ZExt"), String.withCString("U64"), xo);
        }

    // `_xtc_ca_elem_check(arr)` before `&arr[i]` of an array of instances (#636).
    void emitArenaElemCheck(IRValue* arr)
        {
        IRInsn* c = IRInsn.with(String.withCString("Call"));
        c.add(IROperand.sym(runtimeHelper(String.withCString("_xtc_ca_elem_check"))));
        c.add(IROperand.useVal(arr));
        c.add(IROperand.useVal(_mem));
        IRValue* nm = new IRValue(String.withCString("Mem"));
        c.setMemRes(nm);
        c.setCc(String.withCString("CallConv::Standard"));
        _blk.add(c);
        _mem = nm;
        }

    // `_xt_check_object(p, "file:line:col")`: p is null or a heap object
    // (its header's magic), before a raw pointer is cast to a class.
    void emitObjectCheck(IRValue* p, Node* at)
        {
        IRValue* sv = stringAddr(boundsSite(at));
        if (sv == 0)
            return;
        IRInsn* c = IRInsn.with(String.withCString("Call"));
        c.add(IROperand.sym(runtimeHelper(String.withCString("_xt_check_object"))));
        c.add(IROperand.useVal(p));
        c.add(IROperand.useVal(sv));
        c.add(IROperand.useVal(_mem));
        IRValue* nm = new IRValue(String.withCString("Mem"));
        c.setMemRes(nm);
        c.setCc(String.withCString("CallConv::Standard"));
        _blk.add(c);
        _mem = nm;
        }

    // A checked build's vtable check (#34): `_xt_check_vtbl(recv, site)`
    // before a call, or a load of a method, through the receiver's vtable. The
    // check (CheckedVtbl.xc) passes a null receiver, then wants the vtable
    // pointer inside the tables of a loaded image. The 64-bit targets only
    // (the compact-objects rows), where every image describes that range.
    void emitVtblCheck(IRValue* recv)
        {
        if (!_boundsCheck || !_compactObjects || recv == (IRValue*)0 || inChecker())
            return;
        IRValue* sv = stringAddr(boundsSite(_vtSite));
        if (sv == 0)
            return;
        IRInsn* c = IRInsn.with(String.withCString("Call"));
        c.add(IROperand.sym(runtimeHelper(String.withCString("_xt_check_vtbl"))));
        c.add(IROperand.useVal(recv));
        c.add(IROperand.useVal(sv));
        c.add(IROperand.useVal(_mem));
        IRValue* nm = new IRValue(String.withCString("Mem"));
        c.setMemRes(nm);
        c.setCc(String.withCString("CallConv::Standard"));
        _blk.add(c);
        _mem = nm;
        }

    // A pointer that is not a class's: `u8*`, `pointer` and the like.
    static bool isPtrSpelling(String* t)
        {
        return t != (String*)0 && (t.hasSuffix(String.withCString("*")) || t.hasSuffix(String.withCString("@"))
                                   || t.equals(String.withCString("pointer")));
        }

    // The checks themselves (Checked.xc's _xt_check_*) are not checked: their
    // own reads would call them again, without end.
    bool inChecker(void)
        {
        return _uncheckedFn || (_fn != (IRFunc*)0 && IRRuntime.isRuntime(_fn.name()));
        }

    // The site string, shared by both checks.
    String* boundsSite(Node* at)
        {
        String* site = String.withCString("");
        if (at != 0 && at.file() != 0)
            site.append(baseName(at.file()));
        else
            site.appendCString("?");
        site.appendByte((u8)':');
        site.append(String.withU32(at == 0 ? (u32)0 : at.line()));
        site.appendByte((u8)':');
        site.append(String.withU32(at == 0 ? (u32)0 : at.col()));
        return site;
        }

    void emitBoundsCheck(IRValue* ptr, IRValue* idx, Node* at)
        {
        emitBoundsCheckZ(ptr, idx, at, ptr == 0 ? (u32)0 : checkAccessBytes(ptr.ty()));
        }

    // The same with the access's size given: 0 for an f4 element, whose index
    // counts half bytes, which the check counts in the block's elements.
    void emitBoundsCheckZ(IRValue* ptr, IRValue* idx, Node* at, u32 accessBytes)
        {
        if (!_boundsCheck || ptr == 0 || idx == 0 || inChecker())
            return;
        String* site = String.withCString("");
        if (at != 0 && at.file() != 0)
            site.append(baseName(at.file()));
        else
            site.appendCString("?");
        site.appendByte((u8)':');
        site.append(String.withU32(at == 0 ? (u32)0 : at.line()));
        site.appendByte((u8)':');
        site.append(String.withU32(at == 0 ? (u32)0 : at.col()));
        IRValue* sv = stringAddr(site);
        if (sv == 0)
            return;
        // The access's size in bytes, after the site: the check counts the
        // block in bytes, so a pointer of another element size (a u8 view of
        // a u64 block) is checked by what it reaches (#1058).
        Array* zo = new Array();
        zo.add((Object*)IROperand.immI((i64)accessBytes, String.withCString("U64")));
        IRValue* sz = emit(String.withCString("Const"), String.withCString("U64"), zo);
        idx = checkIndexU64(idx);
        Array* cops = new Array();
        cops.add((Object*)IROperand.sym(runtimeHelper(String.withCString("_xt_check_bounds"))));
        cops.add((Object*)IROperand.useVal(ptr));
        cops.add((Object*)IROperand.useVal(idx));
        cops.add((Object*)IROperand.useVal(sv));
        cops.add((Object*)IROperand.useVal(sz));
        cops.add((Object*)IROperand.useVal(_mem));
        IRInsn* c = IRInsn.with(String.withCString("Call"));
        for (u32 i = (u32)0; i < cops.count(); i = i + (u32)1)
            c.add((IROperand*)cops.get(i));
        IRValue* nm = new IRValue(String.withCString("Mem"));
        c.setMemRes(nm);
        c.setCc(String.withCString("CallConv::Standard"));
        _blk.add(c);
        _mem = nm;
        }

    // The bytes one element of the pointer type ptrTy spans, which a checked
    // access reads or writes (#1058): a scalar's width, a pointer's, an
    // aggregate's layout size; 0 for anything else (an f4's half byte, a
    // vector), which the check counts in the block's own elements. As the
    // reference's checkAccessBytes:.
    u32 checkAccessBytes(String* ptrTy)
        {
        IRType* pt = IRType.of(ptrTy);
        if (pt == (IRType*)0 || pt.tag() != (u8)tyPtr || pt.sub() == (String*)0)
            return (u32)0;
        String* pe = pt.sub();
        if (IRType.isPtr(pe))
            return _ptrW;
        if (IRType.isAgg(pe))
            {
            IRType* at = IRType.of(pe);
            if (at == (IRType*)0 || at.aggId() >= _m.layouts().count())
                return (u32)0;
            return ((IRLayout*)_m.layouts().get(at.aggId())).size();
            }
        if (IRType.isVec(pe))
            return (u32)0;
        return IRType.bytes(pe);
        }

    // `a/b/c.xc` -> `c.xc`. The report names the file the user wrote, not the
    // path the compiler happened to resolve it through.
    String* baseName(String* path)
        {
        u32 cut = (u32)0;
        for (u32 i = (u32)0; i < path.byteLength(); i = i + (u32)1)
            if (path.byteAt(i) == (u8)'/')
                cut = i + (u32)1;
        if (cut == (u32)0)
            return path;
        return path.substringBytes(cut, path.byteLength() - cut);
        }

    IRValue* elementAddr(Node* n)
        {
        Node* baseNode = n.kid((u32)0);
        // An AUTO-ZEROING element is a SLOT, so the array strides by the slot
        // and the element's payload sits two words into it. A fresh slot
        // layout per mention, which is what the original does.
        bool weakElem = isWeakSlot(n.ty());
        String* slotAgg = weakElem ? weakSlotAggOf(n.ty()) : (String*)0;
        // A class INSTANCE element is already addressed by the class's own
        // reference type — wrapping another pointer round it would describe a
        // pointer to a pointer and stride by the wrong width.
        bool instElem = !weakElem && classFor(stripQual(n.ty())) != 0 && !Types.isPointer(n.ty());
        String* pty0 = instElem ? irType(n.ty()) : String.withCString("Ptr(");
        if (!instElem)
            {
            pty0.append(weakElem ? slotAgg : irType(n.ty()));
            pty0.appendCString(", unbanked)");
            }
        // An ARRAY base DECAYS to a pointer to its first element, wherever it
        // lives — a local's slot, a global's symbol, an ivar of the receiver,
        // or a field of something else. Loading it as a value would push the
        // whole aggregate; what the index wants is its address.
        IRValue* base = isArrayLike(baseNode.ty())
                            ? decayArrayBase(baseNode, pty0)
                            : lowerExpr(baseNode);
        if (_failed)
            return (IRValue*)0;
        IRValue* idx = lowerExpr(n.kid((u32)1));
        if (_failed)
            return (IRValue*)0;
        // A NARROW index is widened to the u16 address arithmetic uses. A wide
        // one is left alone — narrowing it would silently cap the reach of the
        // subscript at 64K, which is exactly what a u32 index is asking not to
        // happen. Only the declared width decides; the value's own IR type is
        // not the question here.
        if (astWidth(n.kid((u32)1).ty()) < (u32)2)
            idx = coerce(idx, n.kid((u32)1).ty(), String.withCString("u16"));
        String* pty = instElem ? irType(n.ty()) : String.withCString("Ptr(");
        if (!instElem)
            {
            pty.append(weakElem ? slotAgg : irType(n.ty()));
            pty.appendCString(", unbanked)");
            }
        // Checked BEFORE the address is formed: the point is to catch the bad
        // index, not to compute an address from it first.
        // An array base knows its own length; a pointer base must ask the
        // allocation header, which a local or a global does not have.
        // The DECLARED type, not the mention's — same rule as `.length` and
        // counted for-in. `u16 a[] = { … }` is sized by its initialiser, so the
        // mention's type is still `u16[]` and only the declaration knows the
        // number. Reading the mention silently sent every sizeless global down
        // the HEAP path, where the check reads an allocation header a global
        // does not have.
        String* bdecl = declaredTypeOf(baseNode);
        if (isArrayLike(bdecl) && arrayCount(bdecl) > (u32)0)
            emitBoundsCheckN(base, idx, arrayCount(bdecl), n);
        else if (isName(stripQual(n.ty()), "f4"))
            emitBoundsCheckZ(base, idx, n, (u32)0);
        else
            emitBoundsCheck(base, idx, n);
        // An f4 element: the checks above count elements, the address is
        // its byte's.
        if (isName(stripQual(n.ty()), "f4"))
            return f4ElementAddr(base, idx, pty);
        // `&arr[i]` of an array of instances (#636): the array must be in the
        // class-array arena, which an array too large for it is not. The
        // runtime says so and stops, rather than let the pointer count the
        // wrong word.
        if (_tagElem && instElem && _classArrayPointers)
            emitArenaElemCheck(base);
        Array* ops = new Array();
        ops.add((Object*)IROperand.useVal(base));
        ops.add((Object*)IROperand.useVal(idx));
        IRValue* ea = emit(String.withCString("ElementAddr"), pty, ops);
        // `&arr[i]` of an array of instances (#636 3b): element i >= 1 is
        // inside the array's block, so its address carries bit 63, and a
        // retain or release finds the array through the arena. Element 0 is
        // the block itself and stays plain: ptr | (zext(i != 0) << 63).
        if (_tagElem && instElem && _taggedElems)
            ea = tagElement(ea, idx, pty);
        // The PAYLOAD, past the links — every load and store of the element is
        // unchanged and only the layout knows.
        if (!weakElem)
            return ea;
        return fieldAddr(ea, (u32)2, ptrTo(irType(n.ty())));
        }

    // Element idx of an f4 array at base: a nibble of byte idx >> 1, the low
    // one for an even idx. The byte's address, recorded with the nibble's
    // shift and the element's index for loadThrough, storeThrough and the par
    // check. As the reference's f4ElementAddress:index:type:.
    IRValue* f4ElementAddr(IRValue* base, IRValue* idx, String* pty)
        {
        String* u8T = String.withCString("U8");
        IRValue* one = constOfIr((i64)1, idx.ty());
        IRValue* low = emitBin(String.withCString("And"), idx.ty(), idx, one);
        if (!IRType.is(idx.ty(), tyU8))
            {
            Array* to = new Array();
            to.add((Object*)IROperand.useVal(low));
            low = emit(String.withCString("Trunc"), u8T, to);
            }
        IRValue* two = constOfIr((i64)2, u8T);
        IRValue* sh = emitBin(String.withCString("Shl"), u8T, low, two);
        IRValue* oneU8 = constOfIr((i64)1, u8T);
        IRValue* bi = emitBin(String.withCString("LShr"), idx.ty(), idx, oneU8);
        Array* ops = new Array();
        ops.add((Object*)IROperand.useVal(base));
        ops.add((Object*)IROperand.useVal(bi));
        IRValue* ea = emit(String.withCString("ElementAddr"), pty, ops);
        _nibAddrs.add((Object*)ea);
        _nibShifts.add((Object*)sh);
        _nibIdx.add((Object*)idx);
        return ea;
        }

    // An operator assignment whose operands are read twice — `f()[g()] += h()`
    // is get, op and set on the same base and index, and `a[g()] += b`
    // through a class's `+` is `a[g()] = a[g()] + b` — evaluates each of them
    // once, in source order, before anything else, and every later lowering
    // of the node takes that value. Mirrors the reference's
    // lowerSharingOperandsOf:.
    IRValue* lowerSharingOperands(Node* n)
        {
        u32 mark = _opSharedNodes.count();
        IRValue* result = (IRValue*)0;
        bool ok = true;
        for (u32 i = n.opSharedFrom(); i < n.kidCount(); i++)
            {
            Node* e = n.kid(i);
            IRValue* v = lowerExpr(e);
            if (v == 0 || _failed)
                {
                ok = false;
                break;
                }
            _opSharedNodes.add((Object*)e);
            _opSharedValues.add((Object*)v);
            }
        if (ok)
            {
            Node* oc = Node.opCallOf(n);
            result = oc != 0 ? lowerExpr(oc) : lowerAssign(n);
            }
        while (_opSharedNodes.count() > mark)
            {
            _opSharedNodes.removeLast();
            _opSharedValues.removeLast();
            }
        return result;
        }

    IRValue* lowerExpr(Node* n)
        {
        if (n == 0 || _failed)
            {
            giveUp(String.withCString("null expression"));
            return (IRValue*)0;
            }
        // An operand an operator assignment reads twice was lowered once, first.
        for (u32 si = _opSharedNodes.count(); si > 0; si--)
            if ((Node*)_opSharedNodes.get(si - 1) == n)
                return (IRValue*)_opSharedValues.get(si - 1);
        // An assignment that reads operands twice lowers them first, in source
        // order, then itself with each one's value reused.
        if (n.opSharedCount() > 0)
            return lowerSharingOperands(n);
        // An overloaded operator is the method call sema resolved it to.
        n = Lower.opCallOrSelf(n);
        u16 k = n.kind();

        // A literal sema gave a 16-bit float type: its digits' double, rounded.
        if ((k == (u16)nkFloat || k == (u16)nkInt) && n.ty() != 0 && Types.isPack(stripQual(n.ty())))
            return packConst(Types.packBits(Types.literalBits(k == (u16)nkFloat, n.name(), n.num(), false), stripQual(n.ty())),
                             stripQual(n.ty()));
        if (k == (u16)nkFloat)
            {
            // The literal reaches the IR as the 64 bits of its DOUBLE value,
            // whatever type the slot it lands in has. Its `float` spelling
            // only decides the Const's TYPE — the payload is the same either
            // way, and the backend narrows.
            // The payload is the literal ROUNDED TO THE SLOT and widened
            // back: a `float` keeps only what a float can hold, so 2.718281828
            // in an F32 is the double nearest the f32 nearest it, not the
            // double nearest the text. Writing the full-precision double would
            // give the IR a value the target can never produce.
            String* fty = irType(n.ty());
            Array* fops = new Array();
            fops.add((Object*)IROperand.immF(
                fpBitsOfBytes(bytesOfData(FloatEncoding.ieeeBytes(
                    n.name(), IRType.is(fty, tyF64)))),
                fty));
            return emit(String.withCString("Const"), fty, fops);
            }
        if (k == (u16)nkInt)
            return constOf(n.num(), n.ty());
        if (k == (u16)nkChar)
            return constOf(n.num(), String.withCString("u8"));
        if (k == (u16)nkBool)
            return constOf(n.num(), String.withCString("bool"));

        if (k == (u16)nkIdent)
            return lowerIdentifier(n);

        if (k == (u16)nkCast)
            {
            IRValue* v = lowerExpr(n.kid((u32)0));
            if (_failed)
                return (IRValue*)0;
            // An explicit pointer-to-pointer CAST always marks the crossing,
            // even where a coercion between the same two types would emit
            // nothing: the widths agree, but what the bits are said to point
            // at does not, and the IR records that the program asked.
            String* st = n.kid((u32)0).ty();
            // A class pointer cast to anything but a class pointer (a raw
            // pointer, an integer, a pointer to numbers) leaves the tag of an
            // array element behind (#636 3b): C, the kernel and %p see the
            // address. (v << 1) >> 1, so no 64-bit constant.
            // A protocol pointer is a reference as a class pointer is: it keeps
            // the tag, and gives it up where it becomes raw.
            if (_taggedElems && isAnyClassPointer(st) && !isAnyClassPointer(n.name()))
                v = untagElement(v, irType(st));
            // `(T@ ?)obj` — a FAILABLE downcast. It is not a reinterpretation:
            // the answer is the value when the object really is a T, and null
            // when it is not, so the test has to run at run time and the two
            // outcomes meet in a phi. A null input skips the test entirely —
            // there is nothing to read a vtable out of.
            // A cast DOWN the hierarchy is checked; a cast UP is not. Going up
            // is always true by construction — every Node is an Object — so
            // there is nothing to test and the bits are simply relabelled.
            ClassInfo* tgt = classFor(pointeeOf(n.name()));
            ClassInfo* src = classFor(pointeeOf(st));
            if (tgt != 0 && src != 0 && !isAncestorOf(tgt, src))
                return lowerDowncast(n, v, n.hasFlag((u32)NF_FAILABLE));
            // A checked build checks a raw pointer cast to a class too (the
            // security review, 2026-10-21): the pointer must be null or a
            // heap object, and then the object must be of the class, as a
            // downcast from Object is checked.
            // A ROOT class needs no walk: every heap object is one, and the
            // check has just said it is a heap object. The walk's loop would
            // also keep a callee such as Array.get from being inlined.
            if (_boundsCheck && tgt != 0 && src == 0 && v != (IRValue*)0 && isPtrSpelling(st) && !inChecker())
                {
                emitObjectCheck(v, n);
                if (tgt.parent() != (ClassInfo*)0)
                    return lowerDowncast(n, v, n.hasFlag((u32)NF_FAILABLE));
                }
            // `(P@ ?)obj` where the operand is not KNOWN to conform. On a
            // backend that carries the conformance itable the object itself
            // answers at run time: the helper walks its vtable's itable
            // looking for the protocol's id. Where there is no itable the
            // analyser has already refused the cast, so this never fires.
            String* tproto = pointeeOf(n.name());
            if (_vtItable && _protocols.get((Hashable*)tproto) != 0 && Types.isPointer(st) && !staticallyConforms(src, tproto) && symbolNamed(String.withCString("_xtc_obj_conforms")) != 0)
                return lowerProtoDowncast(n, v, tproto, n.hasFlag((u32)NF_FAILABLE));
            if (Types.isPointer(st) && Types.isPointer(n.name()))
                {
                Array* bops = new Array();
                bops.add((Object*)IROperand.useVal(v));
                IRValue* bc = emit(String.withCString("Bitcast"), irType(n.name()), bops);
                // A cast is transparent to ownership, so the sweep has to be
                // able to walk back through it: `return (Object@)local` still
                // returns the LOCAL, and releasing that local would hand the
                // caller a dead object.
                _bcTo.add((Object*)bc);
                _bcFrom.add((Object*)v);
                // Ownership follows the cast: `(P@)new C()` must have the
                // scope-exit sweep release the LIVE value, not the pre-cast
                // temporary, or the object is freed through the upcast and
                // every later dispatch through it reads a dead vtable.
                retargetOwnedTemp(v, bc);
                return bc;
                }
            return coerce(v, st, n.name());
            }

        if (k == (u16)nkNew)
            return lowerNew(n);
        if (k == (u16)nkMethodCall)
            return spillClassValue(lowerMethodCall(n), n);
        if (k == (u16)nkBinary)
            return lowerBinary(n);
        if (k == (u16)nkAssign)
            return lowerAssign(n);
        if (k == (u16)nkCall)
            return spillClassValue(lowerCall(n), n);
        if (k == (u16)nkTernary)
            return lowerTernary(n);
        // `sizeof` measures the OPERAND, not the expression: it is a
        // compile-time constant of the operand's width, and reading the width
        // off the sizeof node's own type would answer 2 for everything.
        if (k == (u16)nkSizeof)
            return lowerSizeof(n);
        // `.length` on an ARRAY is a compile-time constant: the declared
        // element count. It is not a field of anything, and the declaration is
        // the only thing that knows the number.
        if (k == (u16)nkMember && isName(n.name(), "length"))
            {
            String* bt = declaredTypeOf(n.kid((u32)0));
            if (isArrayLike(bt))
                return lengthConst(n, arrayCount(bt));
            Object* hl = n.kid((u32)0).kind() == (u16)nkIdent
                             ? _heapArrayLen.get((Hashable*)n.kid((u32)0).name())
                             : (Object*)0;
            // `T@ p = new T[N]` recorded N where it was bound — the fast
            // path: a compile-time constant.
            if (hl != 0)
                return lengthConst(n, ((Number*)hl).asU32());
            // Runtime-sized: a REAL header read via the per-runtime
            // `_xtc_count`, on every target whose allocator writes a count
            // (pointer width >= 4 — the 6502 family is 2/3 and keeps the
            // compile-time-only diagnostic). Mirror of the original.
            // private:docs/bugs/045.
            String* pbt = n.kid((u32)0).ty();
            if (pbt != 0 && Types.isF4Ref(stripQual(pbt)) && _cntW < (u32)8)
                {
                errorAtNode(String.withCString("the length of an f4[] is known here only where 'new f4[n]' gives it a constant: on this target its heap block counts bytes, not elements; keep the count beside the array"), n);
                return (IRValue*)0;
                }
            // A class or struct with a field named `length` is read as that
            // field: the header's count is an array's (#872). As the reference.
            if (pbt != 0 && Types.isPointer(pbt) && _ptrW >= (u32)4 && !pointeeHasField(pbt, n.name()))
                {
                IRValue* pv = lowerExpr(n.kid((u32)0));
                if (_failed)
                    return (IRValue*)0;
                return lengthChecked(n, heapCount(pv));
                }
            }
        if (k == (u16)nkMember)
            {
            // A PROPERTY read is a method call. The analyser chose the getter
            // — the ivar and the accessor can share a name, and which one a
            // mention means is its decision, not this one's.
            if (n.getter() != 0)
                return lowerPropertyGet(n);
            Node* sid = staticMemberIdent(n);    // `Class.field` (#1991)
            if (sid != 0)
                return lowerExpr(sid);
            if (_failed)
                return (IRValue*)0;
            String* ft = memberFieldType(n);
            if (ft == 0)
                {
                giveUp(String.withCString("member of a non-struct"));
                return (IRValue*)0;
                }
            // A struct RVALUE — `makePoint().x` — has no lvalue to take the
            // address of. The call already handed back the whole aggregate,
            // so the field comes out of the VALUE.
            Node* mb = n.kid((u32)0);
            if ((mb.kind() == (u16)nkCall || mb.kind() == (u16)nkMethodCall) && mb.ty() != 0 && !mb.ty().hasSuffix(String.withCString("*")))
                {
                Node* mst = structDeclFor(pointeeOf(mb.ty()));
                if (mst != 0)
                    {
                    IRValue* av = lowerExpr(mb);
                    if (_failed)
                        return (IRValue*)0;
                    Array* xops = new Array();
                    xops.add((Object*)IROperand.useVal(av));
                    xops.add((Object*)IROperand.immI(fieldIndexOf(mst, n.name()),
                                                     String.withCString("U16")));
                    return emit(String.withCString("AggExtract"), irType(ft), xops);
                    }
                }
            // An ARRAY field DECAYS to a pointer-to-element (C array decay),
            // exactly as a bare array does — it must NOT Load the whole
            // aggregate. `len(s.name)` passes &s.name[0]; loading the array as
            // a value and handing it to a `u8*` parameter dereferenced the
            // array's own bytes as an address and segfaulted (bug 182). The
            // field's address IS its element 0, so the FieldAddr typed as
            // Ptr(element) is the decayed pointer — matching the reference.
            if (isArrayLike(ft))
                {
                Node* mbase = n.kid((u32)0);
                String* mbt = mbase.ty();
                String* eptr = ptrTo(irType(elementOf(ft)));
                ClassInfo* mci = classFor(pointeeOf(mbt));
                if (mci != 0)
                    {
                    Object* midx = mci.ivarIndex().get((Hashable*)n.name());
                    if (midx != 0)
                        {
                        IRValue* recv = lowerExpr(mbase);
                        if (_failed)
                            return (IRValue*)0;
                        emitFreedCheck(recv, mbase, n);  // -fcheck-freed (#2000)
                        return fieldAddr(recv, ((Number*)midx).asU32(), eptr);
                        }
                    }
                Node* mst = structDeclFor(pointeeOf(mbt));
                if (mst != 0)
                    {
                    i32 midx = fieldIndexOf(mst, n.name());
                    IRValue* mba = (n.hasFlag((u32)NF_ARROW) || Types.isPointer(mbt))
                                       ? lowerExpr(mbase)
                                       : aggregateAddr(mbase);
                    if (_failed)
                        return (IRValue*)0;
                    return fieldAddr(mba, (u32)midx, eptr);
                    }
                }
            IRValue* fa = memberAddr(n);
            if (_failed)
                return (IRValue*)0;
            // An instance held by value is its address, as a stack instance is
            // — in a class or, since #756, in a struct.
            if (valueIvarClass(ft) != 0 && (classFor(pointeeOf(n.kid((u32)0).ty())) != 0
                                            || structDeclFor(pointeeOf(n.kid((u32)0).ty())) != 0))
                return fa;
            return loadThrough(fa, ft);
            }
        if (k == (u16)nkUnary)
            {
            if (isName(n.op(), "++") || isName(n.op(), "--"))
                return lowerStep(n, false);
            // `&x` does not READ x — it names where x lives. It has to fire
            // before the operand is lowered or the read emits a spurious Load.
            if (isName(n.op(), "&"))
                return lowerAddrOf(n);
            // A DEREFERENCE is a read of memory, not an arithmetic unary, so
            // it is answered here rather than in lowerUnary.
            if (isName(n.op(), "*"))
                {
                // The read half of `@p op= x` goes through the pointer its
                // store formed.
                IRValue* addr = (n == _cmpLhs && _cmpAddr != 0) ? takeCmpAddr() : lowerExpr(n.kid((u32)0));
                if (_failed)
                    return (IRValue*)0;
                // `*p` of a class pointer IS the instance p points to, reached
                // by its address as an element of `new Cell[6]` is: loading
                // read its first word (the class pointer) and copied from
                // there (#1532). As the reference.
                if (classFor(stripQual(n.ty())) != 0 && !Types.isPointer(n.ty()))
                    return addr;
                return loadThrough(addr, n.ty());
                }
            return lowerUnary(n);
            }
        if (k == (u16)nkPostfix)
            return lowerStep(n, true);
        if (k == (u16)nkStr)
            return stringAddr(n.name());
        if (k == (u16)nkSubscript)
            {
            // The read half of `a[i] op= x` loads through the address its store
            // formed.
            IRValue* addr = (n == _cmpLhs && _cmpAddr != 0) ? takeCmpAddr() : elementAddr(n);
            if (_failed)
                return (IRValue*)0;
            // An element that IS a class instance — `new Cell[6]` lays six of
            // them out end to end — is reached by its ADDRESS. A reference IS
            // the address, so there is nothing to load: loading would read the
            // first field and treat it as the object.
            if (classFor(stripQual(n.ty())) != 0 && !Types.isPointer(n.ty()))
                return addr;
            return loadThrough(addr, n.ty());
            }

        giveUp(kindName(k, String.withCString("expression")));
        return (IRValue*)0;
        }

    // A global array named bare: its first element's address, typed as a
    // pointer to the ELEMENT, as a local array's is (#1798). Typed as the
    // whole aggregate, a pointer the inliner carried into a callee stepped by
    // the array's size, not the element's, and wrote far past it.
    IRValue* globalArrayAddr(Node* n, String* ty)
        {
        Array* ops = new Array();
        ops.add((Object*)IROperand.sym(globalSymName(n.name())));
        return emit(String.withCString("AddrOf"), ptrTo(irType(elementOf(stripQual(ty)))), ops);
        }

    IRValue* loadGlobal(String* name, String* astTy)
        {
        String* ity = irType(astTy);
        String* pty = String.withCString("Ptr(");
        pty.append(ity);
        pty.appendCString(", unbanked)");
        Array* ops = new Array();
        ops.add((Object*)IROperand.sym(globalSymName(name)));
        IRValue* addr = globalPayloadAddr(name, astTy, ops, pty);
        // A Load takes the address and the current memory token, and hands
        // back both the value and the next token.
        IRInsn* ld = IRInsn.with(String.withCString("Load"));
        IRValue* res = new IRValue(ity);
        IRValue* nextMem = new IRValue(String.withCString("Mem"));
        ld.setRes(res);
        ld.setMemRes(nextMem);
        ld.add(IROperand.useVal(addr));
        ld.add(IROperand.useVal(_mem));
        _blk.add(ld);
        _mem = nextMem;
        return res;
        }

    void storeGlobal(String* name, String* astTy, IRValue* v)
        {
        storeGlobalARC(name, astTy, v, (Node*)0);
        }

    // A strong GLOBAL owns its referent exactly as a strong local does, and
    // the dance is the same: read what is there, retain the newcomer, release
    // the incumbent, then store. Reading first matters — `g = g` must not free
    // the object it is about to keep.
    void storeGlobalARC(String* name, String* astTy, IRValue* v, Node* rhs)
        {
        String* ity = irType(astTy);
        String* pty = String.withCString("Ptr(");
        pty.append(ity);
        pty.appendCString(", unbanked)");
        Array* ops = new Array();
        ops.add((Object*)IROperand.sym(globalSymName(name)));
        IRValue* addr = globalPayloadAddr(name, astTy, ops, pty);
        if (isWeakClassPtr(astTy))
            {
            // A weak global owns nothing, so nothing is released — but the
            // side table has to learn the new referent, and the old entry must
            // come out first.
            storeThrough(addr, v);
            weakOp(String.withCString("WeakUnregister"), addr, (IRValue*)0);
            weakOp(String.withCString("WeakRegister"), addr, v);
            // Balance a +1 RHS the weak slot doesn't own (bug 170, global
            // sibling of 153). Borrowed owns nothing.
            if (rhs != 0 && !rhsIsBorrowed(rhs))
                refOp(String.withCString("Release"), v);
            return;
            }
        // A `^` GLOBAL is auto-zeroing too, and threads onto the chain the
        // same way — off the address the store already formed.
        if (isBoundSig(stripQual(astTy)))
            {
            storeThrough(addr, v);
            if (!isWidenedFn(rhs))
                registerBoundPair(addr, v, astTy);
            return;
            }
        if (isClassPointer(astTy))
            {
            IRValue* old = loadThrough(addr, astTy);
            // A `new` on the right is already +1 and the global adopts it;
            // anything else is a loan and needs a claim of its own.
            if (rhs == 0 || rhsIsBorrowed(rhs))
                {
                if (rhs == 0 || isAnyClassPointer(rhs.ty()))
                    refOp(String.withCString("Retain"), v);
                }
            else
                {
                consumeOwnedTemp(v);
                }
            refOp(String.withCString("Release"), old);
            }
        IRInsn* st = IRInsn.with(String.withCString("Store"));
        IRValue* nextMem = new IRValue(String.withCString("Mem"));
        st.setMemRes(nextMem);
        st.add(IROperand.useVal(addr));
        st.add(IROperand.useVal(v));
        st.add(IROperand.useVal(_mem));
        _blk.add(st);
        _mem = nextMem;
        }

    // The address a read or write of a global uses. For an auto-zeroing one
    // that is the PAYLOAD, past the two hidden link words — the same shape a
    // pinned weak local's slot has, and for the same reason.
    IRValue* globalPayloadAddr(String* name, String* astTy, Array* ops, String* pty)
        {
        if (!isWeakSlot(astTy))
            return emit(String.withCString("AddrOf"), pty, ops);
        // The slot type the SYMBOL was declared with, not a fresh one: every
        // read and write of the global would otherwise register another
        // identical layout and renumber the table.
        IRSymbol* gs = symbolNamed(globalSymName(name));
        String* slotAgg = gs != 0 && gs.dataType() != 0
                              ? gs.dataType()
                              : weakSlotAggOf(astTy);
        IRValue* base = emit(String.withCString("AddrOf"), ptrTo(slotAgg), ops);
        return fieldAddr(base, (u32)2, pty);
        }

    // A fresh slot layout per MENTION, not one per type. They are identical,
    // and caching would be the obvious thing — but the original builds one
    // each time, so the layout table carries a run of them and every layout
    // after depends on the count.
    String* weakSlotAggOf(String* astTy)
        {
        return weakSlotAgg(irType(astTy));
        }

    // The mnemonic for an arithmetic or bitwise operator at a given operand
    // type; division and remainder pick their signed or unsigned form.
    String* arithOp(String* op, String* ty)
        {
        // FLOAT arithmetic is its own opcode set — an FAdd is not an Add with
        // float operands, it is a different instruction to every backend.
        if (Types.isFloating(ty))
            {
            if (isName(op, "+"))
                return String.withCString("FAdd");
            if (isName(op, "-"))
                return String.withCString("FSub");
            if (isName(op, "*"))
                return String.withCString("FMul");
            if (isName(op, "/"))
                return String.withCString("FDiv");
            return (String*)0;
            }
        bool sgn = Types.isSigned(ty);
        if (isName(op, "+"))
            return String.withCString("Add");
        if (isName(op, "-"))
            return String.withCString("Sub");
        if (isName(op, "*"))
            return String.withCString("Mul");
        if (isName(op, "/"))
            return String.withCString(sgn ? "SDiv" : "UDiv");
        if (isName(op, "%"))
            return String.withCString(sgn ? "SRem" : "URem");
        if (isName(op, "&"))
            return String.withCString("And");
        if (isName(op, "|"))
            return String.withCString("Or");
        if (isName(op, "^"))
            return String.withCString("Xor");
        if (isName(op, "<<"))
            return String.withCString("Shl");
        if (isName(op, ">>"))
            return String.withCString(sgn ? "AShr" : "LShr");
        return (String*)0;
        }

    // The comparison predicate, which is where signedness shows up. A FLOAT
    // comparison is a different instruction with a different predicate set:
    // the `O` is ORDERED — the answer is false when either side is a NaN,
    // which is a question integers never have to ask.
    String* cmpPred(String* op, String* ty)
        {
        if (Types.isFloating(ty))
            {
            if (isName(op, "=="))
                return String.withCString("OEQ");
            if (isName(op, "!="))
                return String.withCString("ONE");
            if (isName(op, "<"))
                return String.withCString("OLT");
            if (isName(op, ">"))
                return String.withCString("OGT");
            if (isName(op, "<="))
                return String.withCString("OLE");
            if (isName(op, ">="))
                return String.withCString("OGE");
            return (String*)0;
            }
        bool sgn = Types.isSigned(ty);
        if (isName(op, "=="))
            return String.withCString("EQ");
        if (isName(op, "!="))
            return String.withCString("NE");
        if (isName(op, "<"))
            return String.withCString(sgn ? "SLT" : "ULT");
        if (isName(op, ">"))
            return String.withCString(sgn ? "SGT" : "UGT");
        if (isName(op, "<="))
            return String.withCString(sgn ? "SLE" : "ULE");
        if (isName(op, ">="))
            return String.withCString(sgn ? "SGE" : "UGE");
        return (String*)0;
        }

    IRValue* emitRotate(String* op, IRValue* l, IRValue* r, String* ty)
        {
        String* T = irType(ty);
        String* u8T = String.withCString("U8");
        u32 w = astWidth(ty) * (u32)8;
        Array* mo = new Array();
        mo.add((Object*)IROperand.immI((i32)(w - (u32)1), u8T));
        IRValue* wMask = emit(String.withCString("Const"), u8T, mo);
        Array* wo = new Array();
        wo.add((Object*)IROperand.immI((i32)w, u8T));
        IRValue* wConst = emit(String.withCString("Const"), u8T, wo);
        IRValue* rn = emitBin(String.withCString("And"), u8T, r, wMask);
        IRValue* wMinus = emitBin(String.withCString("Sub"), u8T, wConst, rn);
        IRValue* rev = emitBin(String.withCString("And"), u8T, wMinus, wMask);
        bool rol = isName(op, "<:");
        IRValue* p1 = emitBin(String.withCString(rol ? "Shl" : "LShr"), T, l, rn);
        IRValue* p2 = emitBin(String.withCString(rol ? "LShr" : "Shl"), T, l, rev);
        return emitBin(String.withCString("Or"), T, p1, p2);
        }

    IRValue* emitBin(String* mn, String* ir, IRValue* a, IRValue* b)
        {
        Array* ops = new Array();
        ops.add((Object*)IROperand.useVal(a));
        ops.add((Object*)IROperand.useVal(b));
        return emit(mn, ir, ops);
        }

    IRValue* lowerIdentifier(Node* n)
        {

        // A PINNED local is a place, so reading it is a Load — and an
        // ARRAY one decays to the address of its first element instead,
        // because a bare `a` means `&a[0]` and never the contents.
        IRPinned* p = pinOf(n.name());
        if (p != 0)
            {
            // A stack INSTANCE evaluates to its address, typed as the
            // class's self-pointer — which is what lets member access and
            // method dispatch reuse the class-pointer paths unchanged.
            Object* vco = _valueClass.get((Hashable*)n.name());
            if (vco != 0)
                return instanceAddr(p, (ClassInfo*)vco);
            if (_arrayElem.get((Hashable*)n.name()) != 0)
                return arrayDecayAddr(n.name(), p);
            return loadThrough(pinAddrNamed(p, n.name()), (String*)_pinAst.get((Hashable*)n.name()));
            }
        Object* v = _locals.get((Hashable*)n.name());
        if (v != 0)
            return (IRValue*)v;
        // A STATIC ivar is a module global, reached by name rather than
        // through the receiver — there is one of it however many
        // instances there are.
        if (_curClass != 0)
            {
            String* sg = staticIvarFor(_curClass, n.name());
            if (sg != 0)
                return loadGlobal(sg, staticIvarTypeFor(_curClass, n.name()));
            }
        // An IVAR named bare inside a method: `_n` is `self._n`.
        if (ivarIndexOf(n.name()) >= (i32)0)
            {
            String* ity = (String*)_curClass.ivarType().get((Hashable*)n.name());
            if (valueIvarClass(ity) != 0)
                return ivarAddr(n.name(), n);
            // An ARRAY ivar named bare DECAYS to its first element's address,
            // as `obj.arr` and a bare local array do (#1798): read as the
            // whole aggregate and passed to a `u32*` parameter, its contents
            // were taken for an address.
            if (ity != (String*)0 && isArrayLike(stripQual(ity)))
                return ivarAddrAs(n.name(), n, ptrTo(irType(elementOf(stripQual(ity)))));
            return loadThrough(ivarAddr(n.name(), n), ity);
            }
        Object* ec = _enumConsts.get((Hashable*)n.name());
        if (ec != 0)
            return constOf((i64)((Number*)ec).asU32(), n.ty());
        Object* g = _globals.get((Hashable*)n.name());
        // A global ARRAY named bare DECAYS: `dlist8` is its address, not
        // its contents — there is no register wide enough to hold ten
        // bytes, and every use of the name means the address anyway.
        if (g != 0 && isArrayLike((String*)g))
            return globalArrayAddr(n, (String*)g);
        // A global instance (#641) is its address, as a stack instance is.
        ClassInfo* gci = globalInstanceClass(n.name());
        if (gci != 0)
            return globalInstanceAddr(n.name(), gci);
        if (g != 0)
            return loadGlobal(n.name(), (String*)g);
        String* w = String.withCString("unbound identifier ");
        w.append(n.name());
        giveUpAt(w, n);
        return (IRValue*)0;
        }

    IRValue* lowerSizeof(Node* n)
        {
        // The width comes from the AST TYPE, never from an IR layout: a type
        // only ever measured is a type the module never lays out, and building
        // its layout here would leave a spare one behind and renumber every
        // layout after it.
        String* what = isName(n.name(), "-") ? n.kid((u32)0).ty() : n.name();
        // `sizeof(a)` for `u8 a[] = { … }`: the mention's type is still
        // `u8[]`, and only the declaration knows the count (as `.length`
        // reads it); it used to come out as 0.
        if (isName(n.name(), "-") && n.kid((u32)0).kind() == (u16)nkIdent)
            {
            String* dt = declaredTypeOf(n.kid((u32)0));
            if (dt != (String*)0 && isArrayLike(dt))
                what = dt;
            }
        u32 w = sizeOf(what);
        // sizeof's type is the target's size type (u16 on the 6502, from
        // sema): a size that does not fit it would wrap silently. Refuse it
        // (bug 615).
        String* st = n.ty() != 0 ? n.ty() : String.withCString("u16");
        if (st.equals(String.withCString("u16")) && w > (u32)65535)
            {
            String* m = String.withCString("sizeof is ");
            m.append(String.withU32(w));
            m.appendCString(" bytes here, more than its type, ");
            m.append(st);
            m.appendCString(", can hold; for an array, multiply its count by sizeof of one element");
            errorAtNode(m, n);
            return (IRValue*)0;
            }
        String* it = irType(st);
        Array* zops = new Array();
        zops.add((Object*)IROperand.immI((i32)w, it));
        return emit(String.withCString("Const"), it, zops);
        }

    // An array operand of pointer arithmetic: its lowered value is the array's
    // address, typed as whatever the array lowers to. The Bitcast retypes it as
    // the pointer to the element that sema decayed it to, as `(u32*)b` does, so
    // the ElementAddr strides by one element (#516). Any other operand passes
    // through.
    IRValue* arrayPtr(IRValue* v, String* ast, String* decayed)
        {
        if (_failed || v == (IRValue*)0 || ast == 0 || decayed == 0 || ast.equals(decayed) || !isPtrIr(v.ty()))
            return v;
        Array* ops = new Array();
        ops.add((Object*)IROperand.useVal(v));
        return emit(String.withCString("Bitcast"), irType(decayed), ops);
        }

    IRValue* lowerBinary(Node* n)
        {
        String* op = n.op();
        String* ty = n.ty(); // the analyser's widened operand type
        // …except for a COMPARISON, whose node type is its RESULT — bool — and
        // says nothing about the width the two sides must meet at. Take that
        // from the operands. This is not an optimisation: `ty` is what both
        // operands are coerced to below AND what picks the signed-vs-unsigned
        // predicate, so reading bool here would compare two i64s as one-byte
        // unsigned. Mirrors the reference, which has always computed the
        // comparison operand type from left/right rather than from the node.
        if (isName(op, "==") || isName(op, "!=") || isName(op, "<") || isName(op, ">") || isName(op, "<=") || isName(op, ">="))
            ty = Types.widen(n.kid((u32)0).ty(), n.kid((u32)1).ty());
        if (isName(op, "&&") || isName(op, "||"))
            return lowerShortCircuit(n);
        // POINTER ± integer is an ElementAddr, not an Add: the IR says which
        // element, and the backend knows how wide one is. Subtraction is the
        // same instruction with a NEGATED index — signed, because `p - 2` is
        // an offset of -2 and a U16 would make that +65534 and walk off into
        // a wild address.
        //
        // An ARRAY operand of `+` or `-` takes part as a pointer to its element,
        // the type sema decayed it to (#516); arrayPtr reinterprets its address
        // as that pointer once it is lowered.
        String* lat = n.kid((u32)0).ty();
        String* rat = n.kid((u32)1).ty();
        if (isName(op, "+") || isName(op, "-"))
            {
            lat = Types.arithmeticDecay(n.kid((u32)0).ty(), n.kid((u32)1).ty());
            rat = Types.arithmeticDecay(n.kid((u32)1).ty(), n.kid((u32)0).ty());
            }
        bool lptr = Types.isPointer(lat);
        bool rptr = Types.isPointer(rat);
        // `p - q` — pointer DIFFERENCE, in ELEMENTS as C has it. This fell
        // through the XOR guard below into generic arithmetic and emitted a raw
        // BYTE `Sub` typed as a POINTER, so `q - p` on a double* answered 40
        // where C says 5 — while the reference refused the construct outright.
        // One implementation was wrong, the other absent (bug 206).
        //
        // PtrToInt both sides, Sub, divide by the element size; the divide is
        // skipped for a 1-byte element, where it is an identity. Sema types the
        // result i32, so the whole computation runs at i32 and needs no fitting
        // afterwards. SIGNED divide: `p - q` is as legal as `q - p`, and one of
        // them is negative.
        if (isName(op, "-") && lptr && rptr)
            {
            IRValue* lv = arrayPtr(lowerExpr(n.kid((u32)0)), n.kid((u32)0).ty(), lat);
            if (_failed)
                return (IRValue*)0;
            IRValue* rv = arrayPtr(lowerExpr(n.kid((u32)1)), n.kid((u32)1).ty(), rat);
            if (_failed)
                return (IRValue*)0;
            // The ptrdiff type, and it must match the one SEMA chose —
            // pointer-width, not a fixed I32. Hardcoding I32 truncated the
            // ADDRESS: on a 64-bit target the PtrToInt narrowed the pointer to
            // 32 bits before the subtract, so two pointers straddling a 4GB
            // boundary differed by a wrong amount, not merely a narrow one.
            // Arithmetic width and result width are one question.
            String* dt = _ptrW >= (u32)8   ? String.withCString("I64")
                         : _ptrW >= (u32)4 ? String.withCString("I32")
                                           : String.withCString("I16");
            String* dtAst = _ptrW >= (u32)8   ? String.withCString("i64")
                            : _ptrW >= (u32)4 ? String.withCString("i32")
                                              : String.withCString("i16");
            Array* lo = new Array();
            lo.add((Object*)IROperand.useVal(lv));
            IRValue* li = emit(String.withCString("PtrToInt"), dt, lo);
            Array* ro = new Array();
            ro.add((Object*)IROperand.useVal(rv));
            IRValue* ri = emit(String.withCString("PtrToInt"), dt, ro);
            Array* so = new Array();
            so.add((Object*)IROperand.useVal(li));
            so.add((Object*)IROperand.useVal(ri));
            IRValue* diff = emit(String.withCString("Sub"), dt, so);
            // The element size. irWidth answers 0 for a pointer pointee, where
            // the element is an address and the width is the target's own —
            // which is what the reference's pointee.byteWidth returns there.
            String* pe = pointeeOf(lat);
            u32 esz = irWidth(irType(pe));
            if (esz == (u32)0)
                esz = Types.isPointer(pe) ? _ptrW : (u32)1;
            if (esz <= (u32)1)
                return diff;
            IRValue* k = constOf((i64)esz, dtAst);
            Array* dops = new Array();
            dops.add((Object*)IROperand.useVal(diff));
            dops.add((Object*)IROperand.useVal(k));
            return emit(String.withCString("SDiv"), dt, dops);
            }
        if ((isName(op, "+") || isName(op, "-")) && (lptr != rptr))
            {
            Node* ptrSide = lptr ? n.kid((u32)0) : n.kid((u32)1);
            Node* idxSide = lptr ? n.kid((u32)1) : n.kid((u32)0);
            IRValue* base = arrayPtr(lowerExpr(ptrSide), ptrSide.ty(), lptr ? lat : rat);
            if (_failed)
                return (IRValue*)0;
            IRValue* idx = lowerExpr(idxSide);
            if (_failed)
                return (IRValue*)0;
            if (IRType.is(idx.ty(), tyU8) || IRType.is(idx.ty(), tyI8))
                {
                Array* zops = new Array();
                zops.add((Object*)IROperand.useVal(idx));
                idx = emit(String.withCString(IRType.is(idx.ty(), tyI8) ? "SExt" : "ZExt"),
                           String.withCString("U16"), zops);
                }
            // The Neg must be typed at the index's OWN width, not a fixed
            // I16. Hard-coding I16 emitted `%n:I16 = Neg %idx:I64` for
            // `p - (i64)n`: the arm64 in-house assembler refused the result
            // (`neg w10, x27` — w and x cannot be mixed) and the wasm writer
            // asks the Neg RESULT's type to decide whether to `i32.wrap_i64`,
            // so it skipped the wrap and handed an i64 to i32.sub. The `+`
            // path has no Neg, which is why only `-` broke (bug 39).
            if (isName(op, "-"))
                {
                Array* nops = new Array();
                nops.add((Object*)IROperand.useVal(idx));
                u32 iw = irWidth(idx.ty());
                String* nty = String.withCString("I16");
                if (iw >= (u32)8)
                    nty = String.withCString("I64");
                else if (iw >= (u32)4)
                    nty = String.withCString("I32");
                idx = emit(String.withCString("Neg"), nty, nops);
                }
            // POINTER ARITHMETIC is checked too, as the reference checks it:
            // `p + n` forms an address the same way a subscript does, and a
            // checked build that covered only the subscript spelling checked
            // ten fewer sites per file than the reference did.
            emitBoundsCheck(base, idx, n);
            Array* ops = new Array();
            ops.add((Object*)IROperand.useVal(base));
            ops.add((Object*)IROperand.useVal(idx));
            return emit(String.withCString("ElementAddr"), base.ty(), ops);
            }
        IRValue* l = lowerExpr(n.kid((u32)0));
        IRValue* r = lowerExpr(n.kid((u32)1));
        if (_failed)
            return (IRValue*)0;
        // A `^` compared with == / != — see boundCompare. Checked BEFORE the
        // operands are coerced to the analyser's widened type: that type for
        // `h == 0` is the literal's, so a coerce would have already narrowed
        // the pair to a byte and there would be nothing left to compare.
        if ((isName(op, "==") || isName(op, "!=")) && !_failed && (isBoundSig(stripQual(n.kid((u32)0).ty())) || isBoundSig(stripQual(n.kid((u32)1).ty()))))
            {
            String* bty = isBoundSig(stripQual(n.kid((u32)0).ty()))
                              ? stripQual(n.kid((u32)0).ty())
                              : stripQual(n.kid((u32)1).ty());
            // Coerce each side TO the pair type rather than assuming a non-pair
            // operand is the literal 0: a function pointer (`f == &dbl`) must be
            // WIDENED to (code, trampoline), not nulled, or the compare reads
            // unequal against a callback that holds exactly that (c2xc 04). The
            // general coerce routes a fn pointer through widenToBound, an integer
            // 0 to the null pair, and an existing pair straight through — which
            // is what the reference does for these operands.
            IRValue* lp = coerce(l, n.kid((u32)0).ty(), bty);
            IRValue* rp = coerce(r, n.kid((u32)1).ty(), bty);
            return boundCompare(op, lp, rp);
            }
        // A SHIFT is not a two-term operation. It happens at the LEFT
        // operand's type, and its right operand is a COUNT — one byte, never
        // widened to match the left.
        //
        // Which type exactly takes care: the analyser's type for the node is
        // widen(left, right), so a wide COUNT can make it wider than the left
        // and a narrow assignment context can make it narrower. Take the WIDER
        // of the two. Extending the left is required so an arithmetic shift
        // sign-extends; truncating it below its own width first is not — it
        // would turn `(1000 >> 8)` into `(232 >> 8)` and yield zero. The
        // narrowing happens AFTER the shift, in the result type.
        bool isRot = isName(op, "<:") || isName(op, ":>");
        bool isShift = isName(op, "<<") || isName(op, ">>") || isRot;
        // A 16-bit float operates in f32, both operands converted exactly; an
        // arithmetic result is rounded back to its type after every operation
        // (the ISO _Float16 rule), and a comparison needs no rounding.
        String* packResult = (String*)0;
        if (!isShift && Types.isPack(stripQual(ty)))
            {
            if (!(isName(op, "==") || isName(op, "!=") || isName(op, "<") || isName(op, ">") || isName(op, "<=")
                  || isName(op, ">=")))
                packResult = stripQual(ty);
            ty = String.withCString("float");
            }
        if (isShift)
            {
            String* lt = n.kid((u32)0).ty();
            u32 lw = astWidth(lt);
            if (lw == (u32)0)
                lw = (u32)1;
            u32 rw = astWidth(ty);
            if (rw == (u32)0)
                rw = lw;
            u32 w = lw > rw ? lw : rw;
            bool lsgn = Types.isSigned(lt);
            // The ceiling is 8, not 4: capped at 4 this emitted a Trunc to
            // U32 BEFORE a 64-bit shift. It stays driven by the OPERAND width,
            // so a u8 shift is still u8 and a narrow target does not start
            // doing 64-bit arithmetic because this exists.
            ty = w >= (u32)8 ? String.withCString(lsgn ? "i64" : "u64")
                             : (w >= (u32)4 ? String.withCString(lsgn ? "i32" : "u32")
                                            : (w == (u32)2 ? String.withCString(lsgn ? "i16" : "u16")
                                                           : String.withCString(lsgn ? "i8" : "u8")));
            l = coerce(l, lt, ty);
            r = coerce(r, n.kid((u32)1).ty(), String.withCString("u8"));
            }
        else
            {
            l = coerce(l, n.kid((u32)0).ty(), ty);
            r = coerce(r, n.kid((u32)1).ty(), ty);
            }
        // A ROTATE is built from two shifts and an Or: no backend has a
        // rotate instruction to lower to, and one that emitted a call to a
        // runtime routine that was never written is worse than none. Both
        // counts are masked with (w-1), which is what makes a count of 0 and a
        // count of w correct without ever shifting BY the width — undefined
        // on every backend — since (w-0)&(w-1) is 0 for a power-of-two w.
        if (isRot)
            return emitRotate(op, l, r, ty);

        Array* ops = new Array();
        ops.add((Object*)IROperand.useVal(l));
        ops.add((Object*)IROperand.useVal(r));

        String* pred = cmpPred(op, ty);
        // A `^` is a PAIR, and comparing one compares BOTH words — the receiver
        // and the code. A single-word compare is not a cheaper version of that,
        // it is a different question: after a receiver dies the auto-zero clears
        // recv and leaves code, so one word says "equal to zero" and two say
        // "not equal". The back ends disagreed (arm64 one word, xt6502 two),
        // which was bug 031, so the comparison is expanded HERE and every
        // backend gets the same answer:
        //   (a.recv == b.recv) && (a.code == b.code)   for ==
        //   (a.recv != b.recv) || (a.code != b.code)   for !=
        // `if (h)` stays the LIVENESS test, reading the receiver word alone.
        if (pred != 0)
            {
            IRInsn* i = IRInsn.with(String.withCString(Types.isFloating(ty) ? "FCmp" : "ICmp"));
            i.setRes(new IRValue(String.withCString("Bool")));
            i.setPred(pred);
            i.add((IROperand*)ops.get((u32)0));
            i.add((IROperand*)ops.get((u32)1));
            _blk.add(i);
            return i.res();
            }
        String* mn = arithOp(op, ty);
        if (mn == 0)
            {
            String* w = String.withCString("binary op ");
            w.append(op);
            giveUp(w);
            return (IRValue*)0;
            }
        // The RESULT is the node's own type. For everything but a shift that
        // IS the operand type; a shift operates at the wider of its operand
        // and its context and narrows on the way out, so `(1000 >> 8) & $FF`
        // shifts a u16 and yields a u8.
        if (isIntDivide(mn))
            emitDivZeroCheck(r, n.kid((u32)1), n);
        ctDivisionWarn(mn, n.kid((u32)1), n);
        if (packResult != 0)
            return packFromF32(emit(mn, String.withCString("F32"), ops), packResult);
        return emit(mn, irType(n.ty()), ops);
        }

    // A `^` is a PAIR, and comparing one compares BOTH words — the receiver and
    // the code. A single-word compare is not a cheaper version of that, it is a
    // different question: after a receiver dies the auto-zero clears recv and
    // leaves code, so one word says "equal to zero" and two say "not equal".
    // The back ends disagreed (arm64 one word, xt6502 two) — bug 031 — so the
    // comparison is expanded here and every backend gets the same answer:
    //   (a.recv == b.recv) && (a.code == b.code)   for ==
    //   (a.recv != b.recv) || (a.code != b.code)   for !=
    // `if (h)` stays the LIVENESS test, reading the receiver word alone.
    // The other side of a `^` comparison is usually the literal 0, which
    // arrives as a plain integer. Compare like with like: an operand that is
    // not already the pair becomes the NULL pair.
    IRValue* asBoundPair(IRValue* v, String* agg)
        {
        if (v != (IRValue*)0 && v.ty() != (String*)0 && v.ty().equals(agg))
            return v;
        Array* zo = new Array();
        zo.add((Object*)IROperand.immI((i32)0, ptrTo(String.withCString("Void"))));
        IRValue* z = emit(String.withCString("Const"), ptrTo(String.withCString("Void")), zo);
        Array* bo = new Array();
        bo.add((Object*)IROperand.useVal(z));
        bo.add((Object*)IROperand.useVal(z));
        return emit(String.withCString("AggBuild"), agg, bo);
        }

    IRValue* boundCompare(String* op, IRValue* l, IRValue* r)
        {
        bool wantEq = isName(op, "==");
        String* pv = ptrTo(String.withCString("Void"));
        Array* parts = new Array();
        for (u32 w = (u32)0; w < (u32)2; w = w + (u32)1)
            {
            Array* le = new Array();
            le.add((Object*)IROperand.useVal(l));
            le.add((Object*)IROperand.immU(w, String.withCString("U16")));
            IRValue* lw = emit(String.withCString("AggExtract"), pv, le);
            Array* re = new Array();
            re.add((Object*)IROperand.useVal(r));
            re.add((Object*)IROperand.immU(w, String.withCString("U16")));
            IRValue* rw = emit(String.withCString("AggExtract"), pv, re);
            IRInsn* ci = IRInsn.with(String.withCString("ICmp"));
            ci.setRes(new IRValue(String.withCString("Bool")));
            ci.setPred(String.withCString(wantEq ? "EQ" : "NE"));
            ci.add(IROperand.useVal(lw));
            ci.add(IROperand.useVal(rw));
            _blk.add(ci);
            parts.add((Object*)ci.res());
            }
        Array* jo = new Array();
        jo.add((Object*)IROperand.useVal((IRValue*)parts.get((u32)0)));
        jo.add((Object*)IROperand.useVal((IRValue*)parts.get((u32)1)));
        return emit(String.withCString(wantEq ? "And" : "Or"),
                    String.withCString("Bool"), jo);
        }

    // Hand over the address a compound assignment's store formed, once.
    IRValue* takeCmpAddr(void)
        {
        IRValue* a = _cmpAddr;
        _cmpLhs = (Node*)0;
        _cmpAddr = (IRValue*)0;
        return a;
        }

    IRValue* lowerStoreThrough(Node* n, Node* lhs)
        {
        IRValue* addr = (lhs.kind() == (u16)nkSubscript)
                            ? elementAddr(lhs)
                            : lowerExpr(lhs.kid((u32)0));
        if (_failed)
            return (IRValue*)0;
        if (lhs == _cmpLhs)
            _cmpAddr = addr;
        // An element of a strong ARRAY owns what it holds. The old
        // occupant is read BEFORE the right-hand side — a maker may write
        // its result straight into the slot — and released after the
        // store, so `arr[i] = arr[i]` cannot free what it is keeping.
        bool strongElem = lhs.kind() == (u16)nkSubscript && lhs.kid((u32)0).kind() == (u16)nkIdent && _strongArray.get((Hashable*)lhs.kid((u32)0).name()) != 0;
        // A GLOBAL array of class pointers -- `Tag* g[N];` in BSS -- owns its
        // elements too. The test above asks whether the base is a tracked
        // strong array LOCAL, and a global is not one, so this used to fall
        // through to a plain store: `g[i] = t` kept the pointer without
        // retaining, t was freed at scope exit, and the slot dangled. The
        // scalar global never had the hole because it gates on the TYPE.
        //
        // Only a real fixed-size array qualifies here; a store through a
        // POINTER to class pointers is handled below.
        if (!strongElem && lhs.kind() == (u16)nkSubscript && lhs.kid((u32)0).kind() == (u16)nkIdent)
            {
            String* bn = lhs.kid((u32)0).name();
            Object* gt = _globals.get((Hashable*)bn);
            if (gt != (Object*)0 && _locals.get((Hashable*)bn) == (Object*)0 && isArrayLike((String*)gt) && isClassPointer(lhs.ty()))
                strongElem = true;
            }
        // An ARRAY IVAR of class pointers -- `Part* parts[4];` in a class --
        // owns its elements as a scalar object ivar owns its one, and the
        // class's dealloc releases them (bug 585). Named bare inside a method
        // (and not shadowed by a local), or as `obj.parts[i]` on an object.
        if (!strongElem && lhs.kind() == (u16)nkSubscript && isClassPointer(lhs.ty()))
            {
            Node* base = lhs.kid((u32)0);
            if (base.kind() == (u16)nkIdent && _locals.get((Hashable*)base.name()) == (Object*)0
             && pinOf(base.name()) == (IRPinned*)0 && ivarIndexOf(base.name()) >= (i32)0
             && isClassPtrArray((String*)_curClass.ivarType().get((Hashable*)base.name())))
                strongElem = true;
            else if (base.kind() == (u16)nkMember && base.kidCount() > (u32)0
             && isClassPointer(base.kid((u32)0).ty()) && isClassPtrArray(base.ty()))
                strongElem = true;
            // …and an array FIELD of a struct the teardown tracks, which owns
            // its elements as it owns a plain class-pointer field (#1658).
            else if (base.kind() == (u16)nkMember && isClassPtrArray(base.ty()) && structFieldBaseIsTracked(base))
                strongElem = true;
            // …and a slot reached through a POINTER to class pointers, `T**
            // out; out[0] = x;`, the usual out-parameter (#2012). The slot
            // is a strong reference, as `*out = x` already treats it: the new
            // value retained unless it is a +1 producer, the old one released.
            // A plain store handed back a local the callee released on return.
            else if (base.ty() != (String*)0 && Types.isPointer(stripQual(base.ty())) && !isArrayLike(stripQual(base.ty())))
                strongElem = true;
            }
        IRValue* oldElem = strongElem ? loadThrough(addr, lhs.ty()) : (IRValue*)0;
        // An element of a struct ARRAY taking an OWNED struct: its prior
        // occupants come out and the slots are nulled BEFORE the value
        // arrives, for the same reason a whole strong struct local does it
        // — the callee may write its result straight into the element.
        structElemAdoptARC(lhs, addr, n.kid((u32)1));
        IRValue* rv = lowerExpr(n.kid((u32)1));
        if (_failed)
            return (IRValue*)0;
        rv = coerce(rv, n.kid((u32)1).ty(), lhs.ty());
        if (strongElem)
            {
            if (rhsIsBorrowed(n.kid((u32)1)) && isAnyClassPointer(n.kid((u32)1).ty()))
                refOp(String.withCString("Retain"), rv);
            else
                consumeOwnedTemp(rv);
            }
        // `@p = v` into a strong slot is the same contract as a store to a
        // strong local or ivar: Retain the new, Release what was there.
        // Without it every `T@@` out-parameter dangled — the callee's owned
        // local went out on return and the caller held a freed block, which
        // still READ correctly until something reused it (bug 034). The old
        // value comes out AFTER the retain, so `@p = @p` cannot free what it
        // is keeping. Releasing it at all is safe because class-pointer
        // slots start null.
        if (lhs.kind() == (u16)nkUnary && isClassPointer(lhs.ty()))
            {
            IRValue* oldSlot = loadThrough(addr, lhs.ty());
            if (rhsIsBorrowed(n.kid((u32)1)) && isAnyClassPointer(n.kid((u32)1).ty()))
                refOp(String.withCString("Retain"), rv);
            else
                consumeOwnedTemp(rv);
            refOp(String.withCString("Release"), oldSlot);
            }
        storeThrough(addr, rv);
        if (oldElem != 0)
            refOp(String.withCString("Release"), oldElem);
        // An AUTO-ZEROING element is threaded onto its referent's chain
        // exactly as a local or an ivar is — each element independently,
        // because each holds its own reference.
        if (lhs.kind() == (u16)nkSubscript && isWeakSlot(lhs.ty()))
            {
            // Off the address the store already formed — the element was
            // reached once and there is nothing to reach again.
            IRValue* slotA = addr;
            if (isBoundSig(stripQual(lhs.ty())))
                {
                if (!isWidenedFn(n.kid((u32)1)))
                    registerBoundPair(slotA, rv, lhs.ty());
                }
            else
                {
                weakOp(String.withCString("WeakUnregister"), slotA, (IRValue*)0);
                weakOp(String.withCString("WeakRegister"), slotA, rv);
                // A weak slot owns nothing: a +1 RHS the store adopted must
                // be released after the register, or it leaks (bug 170, the
                // element sibling of 153). Borrowed owns nothing.
                if (!rhsIsBorrowed(n.kid((u32)1)))
                    refOp(String.withCString("Release"), rv);
                }
            }
        return rv;
        }

    // `lhs op= rhs` as the reference rewrites it: `lhs = lhs op rhs`, the
    // binary typed at the left side's type and the left node shared between
    // the read and the store.
    // `x op= y` on a 16-bit float: both sides in f32, the result rounded
    // back to x's type, as the reference's `x = x op y` lowers it.
    IRValue* packCompound(String* bop, IRValue* cur, IRValue* rhs, String* rhsTy, String* pack, Node* at)
        {
        String* f = String.withCString("float");
        IRValue* l = coerce(cur, pack, f);
        IRValue* r = coerce(rhs, rhsTy, f);
        String* mn = arithOp(bop, f);
        if (mn == 0)
            {
            String* w = String.withCString("compound op ");
            w.append(bop);
            giveUpAt(w, at);
            return (IRValue*)0;
            }
        Array* ops = new Array();
        ops.add((Object*)IROperand.useVal(l));
        ops.add((Object*)IROperand.useVal(r));
        return packFromF32(emit(mn, String.withCString("F32"), ops), pack);
        }

    // Does an element of this type own anything an assignment must take
    // care of: a strong or weak class pointer, a `^`, an instance held by
    // value, or a struct holding any of them?
    bool elemOwns(String* elem)
        {
        String* e = stripQual(elem);
        if (isClassPointer(e) || isWeakClassPtr(e) || isBoundSig(e) || isWeakClassPtr(elem))
            return true;
        if (valueIvarClass(e) != 0)
            return true;
        if (structDeclFor(e) != 0 && (structFieldsWouldEmit(e, false) || structFieldsWouldEmit(e, true)))
            return true;
        if (isArrayLike(e))
            return elemOwns(elementOf(e));
        return false;
        }

    // A path that reads the same place however often it is lowered: a name, a
    // field of one, an element at a constant or a named index.
    bool samePlacePath(Node* e)
        {
        if (e == 0)
            return false;
        u16 k = e.kind();
        if (k == (u16)nkIdent)
            return true;
        if (k == (u16)nkMember && e.kidCount() > (u32)0)
            return samePlacePath(e.kid((u32)0));
        if (k == (u16)nkSubscript && e.kidCount() > (u32)1 && !e.hasFlag((u32)NF_OPCALL))
            {
            u16 ik = e.kid((u32)1).kind();
            return samePlacePath(e.kid((u32)0)) && (ik == (u16)nkInt || ik == (u16)nkIdent);
            }
        return false;
        }

    // `a = b` between two fixed-size arrays is a COPY of the elements, as a
    // struct assignment is and as a block's capture of an array is (#1624):
    // each element is assigned in turn, so a class pointer is retained and the
    // one it replaces released, a weak one re-registered, a struct's owned
    // fields handled as a struct assignment handles them. Elements that own
    // nothing are copied at once, through the two arrays' addresses. Before,
    // the right-hand side's decayed ADDRESS was stored into the array.
    void lowerArrayCopy(Node* n)
        {
        Node* lhs = n.kid((u32)0);
        Node* rhs = n.kid((u32)1);
        String* lt = stripQual(lhs.ty());
        String* rt = stripQual(rhs.ty());
        u32 count = arrayCount(lt);
        if (count != arrayCount(rt))
            {
            giveUpAt(String.withCString("cannot assign arrays of different lengths"), n);
            return;
            }
        // The ELEMENT keeps its qualifier: a `weak:T*` element is a weak
        // store, not a strong one.
        String* elem = elementOf(lhs.ty());
        if (!elemOwns(elem))
            {
            // The source by ADDRESS when it names a place, as the
            // destination is: both are read and written whole through a
            // pointer to the array's type.
            String* aty = irType(lt);
            IRValue* src = samePlacePath(rhs) ? aggregateAddr(rhs) : lowerExpr(rhs);
            if (_failed || src == 0)
                return;
            IRValue* dst = aggregateAddr(lhs);
            if (_failed || dst == 0)
                return;
            IRValue* v = src;
            if (isPtrIr(src.ty()))
                {
                Array* so = new Array();
                so.add((Object*)IROperand.useVal(src));
                v = loadThroughIr(emit(String.withCString("Bitcast"), ptrTo(aty), so), aty);
                }
            Array* dop = new Array();
            dop.add((Object*)IROperand.useVal(dst));
            storeThrough(emit(String.withCString("Bitcast"), ptrTo(aty), dop), v);
            return;
            }
        if (!samePlacePath(lhs) || !samePlacePath(rhs))
            {
            giveUpAt(String.withCString("an array of owned elements is assigned element by element, so both sides must name a place (a variable, a field, an element): assign the array to a local first"), n);
            return;
            }
        for (u32 k = (u32)0; k < count; k = k + (u32)1)
            {
            Node* a = Node.with((u16)nkAssign);
            a.setOp(String.withCString("="));
            a.add(arrayCopyElem(lhs, k, elem));
            a.add(arrayCopyElem(rhs, k, elementOf(rhs.ty())));
            a.setTy(elem);
            a.setPos(n.fileId(), n.line(), n.col());
            lowerAssign(a);
            if (_failed)
                return;
            }
        }

    // `arr[k]` for the element copy above.
    Node* arrayCopyElem(Node* arr, u32 k, String* elem)
        {
        Node* i = Node.with((u16)nkInt);
        i.setNum((i64)k);
        i.setTy(String.withCString("u32"));
        i.setPos(arr.fileId(), arr.line(), arr.col());
        Node* sub = Node.with((u16)nkSubscript);
        sub.add(arr);
        sub.add(i);
        sub.setTy(elem);
        sub.setPos(arr.fileId(), arr.line(), arr.col());
        return sub;
        }

    Node* compoundAsPlain(Node* n, Node* lhs)
        {
        Node* bin = Node.with((u16)nkBinary);
        bin.setOp(n.op().substringBytes((u32)0, n.op().byteLength() - (u32)1));
        bin.add(lhs);
        bin.add(n.kid((u32)1));
        bin.setTy(lhs.ty() != 0 ? lhs.ty() : n.ty());
        bin.setPos(n.fileId(), n.line(), n.col());
        Node* plain = Node.with((u16)nkAssign);
        plain.setOp(String.withCString("="));
        plain.add(lhs);
        plain.add(bin);
        plain.setTy(n.ty() != 0 ? n.ty() : lhs.ty());
        plain.setPos(n.fileId(), n.line(), n.col());
        return plain;
        }

    IRValue* lowerAssign(Node* n)
        {
        staticMemberKid(n, (u32)0);              // `Class.field = v` (#1991)
        if (_failed)
            return (IRValue*)0;
        Node* lhs = n.kid((u32)0);
        // `p = new T[N]` into a `simd:` pointer: the allocation must be
        // page-aligned, so the new is lowered through the aligned helper.
        if (isName(n.op(), "=") && n.kidCount() > (u32)1 && n.kid((u32)1).kind() == (u16)nkNew
            && lhs.ty() != 0 && Overload._isSimd(lhs.ty()))
            _newSimd = true;
        // `p = new T[N]` into a `secret:` local (#1605): a secret array.
        if (isName(n.op(), "=") && n.kidCount() > (u32)1 && n.kid((u32)1).kind() == (u16)nkNew
            && lhs.kind() == (u16)nkIdent && isSecretName(lhs.name()))
            _newSecret = true;
        // A PROPERTY write is a method call, and the value it stores is the
        // one handed to the setter — not whatever the setter chose to keep.
        if (n.setter() != 0 && lhs.kind() == (u16)nkMember)
            return lowerPropertySet(n, lhs);
        // `a = b` between two fixed-size ARRAYS copies the elements (#1624).
        if (isName(n.op(), "=") && n.kidCount() > (u32)1 && n.kid((u32)1).kind() != (u16)nkBlock
            && lhs.ty() != 0 && n.kid((u32)1).ty() != 0
            && isArrayLike(stripQual(lhs.ty())) && isArrayLike(stripQual(n.kid((u32)1).ty())))
            {
            lowerArrayCopy(n);
            return (IRValue*)0;
            }
        // `a = { … }` on an AGGREGATE is a field-by-field write, not a value
        // assignment: there is no aggregate rvalue to build and store, and the
        // list is a shape rather than an expression.
        if (isName(n.op(), "=") && n.kid((u32)1).kind() == (u16)nkBlock && lhs.ty() != 0 && (isArrayLike(lhs.ty()) || structDeclFor(lhs.ty()) != 0))
            {
            IRValue* dst = aggregateAddr(lhs);
            if (_failed)
                return (IRValue*)0;
            lowerAggregateByteList(dst, lhs.ty(), n.kid((u32)1));
            return (IRValue*)0;
            }
        // A store THROUGH something — `@p = v`, `a[i] = v` — is the same
        // shape as a store to a global once the address is in hand.
        if (isName(n.op(), "=") && (lhs.kind() == (u16)nkSubscript || (lhs.kind() == (u16)nkUnary && isName(lhs.op(), "*"))))
            return lowerStoreThrough(n, lhs);
        // `obj.field = v` — the field's ADDRESS is formed first, then the
        // value, then the store. (A pinned identifier goes the other way
        // round; both orders are the original's, and both are printed.)
        if (isName(n.op(), "=") && lhs.kind() == (u16)nkMember)
            {
            String* ft = memberFieldType(lhs);
            if (ft == 0)
                {
                String* gg = String.withCString("member of a non-struct C ");
                gg.append(lhs.kid((u32)0).ty());
                gg.appendCString(" .");
                gg.append(lhs.name());
                giveUp(gg);
                return (IRValue*)0;
                }
            Node* base = lhs.kid((u32)0);
            String* bt = base.ty();
            ClassInfo* ci = classFor(pointeeOf(bt));
            ClassInfo* mvc = ci != 0 ? valueIvarClass(ft) : (ClassInfo*)0;
            if (mvc != 0)
                {
                IRValue* vrecv = lowerExpr(base);
                if (_failed)
                    return (IRValue*)0;
                valueIvarAssign(vrecv, ((Number*)ci.ivarIndex().get((Hashable*)lhs.name())).asU32(), mvc, n.kid((u32)1));
                return (IRValue*)0;
                }
            // `s.v = w` of an instance held by value in a struct: a copy into
            // its bytes, as for an ivar (#756).
            ClassInfo* svc = ci == 0 && structDeclFor(pointeeOf(bt)) != 0 ? valueIvarClass(ft) : (ClassInfo*)0;
            if (svc != 0)
                {
                IRValue* dst = memberAddr(lhs);
                if (_failed)
                    return (IRValue*)0;
                IRValue* src = lowerExpr(n.kid((u32)1));
                if (_failed)
                    return (IRValue*)0;
                if (src == 0 || !isPtrIr(src.ty()))
                    {
                    giveUpAt(String.withCString("an instance held by value takes an instance"), n.kid((u32)1));
                    return (IRValue*)0;
                    }
                valueCopyInto(src, dst, (IRPinned*)0, svc, true, n.kid((u32)1));
                return (IRValue*)0;
                }
            i32 fidx = (i32)0;
            IRValue* baseAddr = (IRValue*)0;
            if (ci != 0)
                {
                // A class reference IS the address; the ivar's index comes
                // from the class map, which already carries inherited slots.
                fidx = (i32)((Number*)ci.ivarIndex().get((Hashable*)lhs.name())).asU32();
                baseAddr = lowerExpr(base);
                }
            else
                {
                fidx = fieldIndexOf(structDeclFor(pointeeOf(bt)), lhs.name());
                baseAddr = (lhs.hasFlag((u32)NF_ARROW) || Types.isPointer(bt))
                               ? lowerExpr(base)
                               : aggregateAddr(base);
                }
            if (_failed)
                return (IRValue*)0;
            if (ci != 0)
                emitFreedCheck(baseAddr, base, lhs);    // -fcheck-freed (#2000)
            IRValue* mv = lowerExpr(n.kid((u32)1));
            if (_failed)
                return (IRValue*)0;
            mv = coerce(mv, n.kid((u32)1).ty(), ft);
            IRValue* fa = fieldAddr(baseAddr, (u32)fidx, ptrTo(irType(ft)));
            // A struct FIELD does the strong-slot dance only when the struct it
            // belongs to is a tracked local — one whose fields were zeroed on
            // the way in and are released on the way out. Anywhere else (a
            // parameter's struct, a struct reached through an ivar) there is
            // nothing that owns the old value, and a release-of-old would free
            // something this code never took a claim on.
            if (ci != 0 || structFieldBaseIsTracked(base))
                storeStrongSlot(fa, mv, ft, n.kid((u32)1));
            else
                storeThrough(fa, mv);
            // A weak STRUCT FIELD is an auto-zeroing slot like any other, so
            // long as the struct it belongs to is one the teardown tracks.
            if ((ci != 0 || structFieldBaseIsTracked(base)) && isWeakClassPtr(ft))
                {
                weakOp(String.withCString("WeakUnregister"), fa, (IRValue*)0);
                weakOp(String.withCString("WeakRegister"), fa, mv);
                // Balance a +1 RHS the weak slot doesn't own (bug 170, the ivar
                // sibling of 153). Borrowed owns nothing.
                if (!rhsIsBorrowed(n.kid((u32)1)))
                    refOp(String.withCString("Release"), mv);
                }
            // The tracked-local gate is DROPPED for a `^`: a bound method in
            // any struct lvalue must be linked, or `if (h.action)` stays true
            // after its receiver has died.
            if (isBoundSig(stripQual(ft)) && !isWidenedFn(n.kid((u32)1)))
                registerBoundPair(fa, mv, ft);
            // An object stored into a secret ivar moves into secret storage
            // (#1605). As the reference.
            if (ci != 0 && isSecretIvarIn(ci, lhs.name()))
                emitSecretMark(mv, lhs.ty());
            return mv;
            }
        // `a[i] op= x` / `@p op= x` — compound-assign through an ADDRESS. As
        // the reference does, it becomes `lhs = lhs op rhs` on the store-through
        // path: the store's address is formed first, then the synthesised
        // binary reads the element through that same address (_cmpAddr), then
        // the op at the element's type, then the store. The index is evaluated
        // once.
        if (!isName(n.op(), "=") && (lhs.kind() == (u16)nkSubscript || (lhs.kind() == (u16)nkUnary && isName(lhs.op(), "*"))))
            {
            Node* cplain = compoundAsPlain(n, lhs);
            Node* savedLhs = _cmpLhs;
            IRValue* savedAddr = _cmpAddr;
            _cmpLhs = lhs;
            _cmpAddr = (IRValue*)0;
            IRValue* cres = lowerStoreThrough(cplain, lhs);
            _cmpLhs = savedLhs;
            _cmpAddr = savedAddr;
            return cres;
            }
        // `s.n += k` / `p->m += k` — compound-assign on a struct/class FIELD.
        // The reference rewrites `member op= rhs` to `member = member op rhs`:
        // it forms the STORE base address first, then reads the member through
        // that base, then the op, then stores. Mirrored here so the port stops rejecting a
        // member LHS with "assignment target" (c2xc bug 35). Identifier
        // compound-assign is handled below.
        if (!isName(n.op(), "=") && lhs.kind() == (u16)nkMember)
            {
            String* mft = memberFieldType(lhs);
            if (mft == 0)
                {
                giveUpAt(String.withCString("assignment target"), n);
                return (IRValue*)0;
                }
            String* mbop = n.op().substringBytes((u32)0, n.op().byteLength() - (u32)1);
            Node* mbase = lhs.kid((u32)0);
            String* mbt = mbase.ty();
            ClassInfo* mci = classFor(pointeeOf(mbt));
            // (1) STORE base address first — matches the reference's ordering.
            IRValue* sbase = (IRValue*)0;
            u32 mfidx = (u32)0;
            if (mci != 0)
                {
                mfidx = ((Number*)mci.ivarIndex().get((Hashable*)lhs.name())).asU32();
                sbase = lowerExpr(mbase);
                }
            else
                {
                mfidx = (u32)fieldIndexOf(structDeclFor(pointeeOf(mbt)), lhs.name());
                sbase = (lhs.hasFlag((u32)NF_ARROW) || Types.isPointer(mbt))
                            ? lowerExpr(mbase)
                            : aggregateAddr(mbase);
                }
            if (_failed)
                return (IRValue*)0;
            // A rotate has no single instruction: `m <:= k` is lowered as the
            // reference lowers `m = m <: k`, the binary at the field's type
            // reading the member through the base just formed.
            if (isName(mbop, "<:") || isName(mbop, ":>"))
                {
                Node* rplain = compoundAsPlain(n, lhs);
                Node* rbin = rplain.kid((u32)1);
                Node* rsavedLhs = _cmpLhs;
                IRValue* rsavedAddr = _cmpAddr;
                _cmpLhs = lhs;
                _cmpAddr = sbase;
                IRValue* rres = lowerExpr(rbin);
                _cmpLhs = rsavedLhs;
                _cmpAddr = rsavedAddr;
                if (_failed)
                    return (IRValue*)0;
                rres = coerce(rres, rbin.ty(), mft);
                IRValue* rfa = fieldAddr(sbase, mfidx, ptrTo(irType(mft)));
                storeThrough(rfa, rres);
                return rres;
                }
            // (2) read the current member value through the base just
            // formed, so an index inside the base is evaluated once.
            Node* savedLhs = _cmpLhs;
            IRValue* savedAddr = _cmpAddr;
            _cmpLhs = lhs;
            _cmpAddr = sbase;
            IRValue* cold = lowerExpr(lhs);
            _cmpLhs = savedLhs;
            _cmpAddr = savedAddr;
            if (_failed)
                return (IRValue*)0;
            // (3) the right-hand side, coerced to the field type.
            IRValue* crhs = lowerExpr(n.kid((u32)1));
            if (_failed)
                return (IRValue*)0;
            // A shift count is narrowed to U8, as the reference's shift
            // lowering does.
            bool cshift = isName(mbop, "<<") || isName(mbop, ">>");
            if (!cshift && Types.isPack(stripQual(mft)))
                {
                IRValue* pres = packCompound(mbop, cold, crhs, n.kid((u32)1).ty(), stripQual(mft), n);
                if (pres == 0)
                    return (IRValue*)0;
                IRValue* pfa = fieldAddr(sbase, mfidx, ptrTo(irType(mft)));
                storeThrough(pfa, pres);
                return pres;
                }
            if (cshift)
                crhs = coerce(crhs, n.kid((u32)1).ty(), String.withCString("u8"));
            else
                crhs = coerce(crhs, n.kid((u32)1).ty(), mft);
            String* cmn = arithOp(mbop, mft);
            if (cmn == 0)
                {
                String* w = String.withCString("compound op ");
                w.append(mbop);
                giveUpAt(w, n);
                return (IRValue*)0;
                }
            if (isIntDivide(cmn))
                emitDivZeroCheck(crhs, n.kid((u32)1), n);
            ctDivisionWarn(cmn, n.kid((u32)1), n);
            Array* cops = new Array();
            cops.add((Object*)IROperand.useVal(cold));
            cops.add((Object*)IROperand.useVal(crhs));
            IRValue* cres = emit(cmn, irType(mft), cops);
            // (4) store to the pre-formed base's field.
            IRValue* cfa = fieldAddr(sbase, mfidx, ptrTo(irType(mft)));
            storeThrough(cfa, cres);
            return cres;
            }
        if (lhs.kind() != (u16)nkIdent)
            {
            giveUpAt(String.withCString("assignment target"), n); // located (bug 35)
            return (IRValue*)0;
            }
        // `x op= y` computes at the LEFT side's type — not at the promoted
        // width a plain `x op y` would use, because the result has to land
        // back in x either way. The LEFT side is read FIRST: the original
        // desugars to `x = x op y`, and a global's Load has to land before
        // anything the right side does.
        if (!isName(n.op(), "="))
            {
            String* bop = n.op().substringBytes((u32)0, n.op().byteLength() - (u32)1);
            // `x <:= k` / `x :>= k`: as the reference does, `x = x <: k` at
            // x's type, lowered as the plain assignment, which finds the name
            // the way the read and the store find it.
            if (isName(bop, "<:") || isName(bop, ":>"))
                return lowerAssign(compoundAsPlain(n, lhs));
            IRPinned* cpin = pinOf(lhs.name());
            Object* cty = cpin != 0 ? _pinAst.get((Hashable*)lhs.name())
                                    : _localTypes.get((Hashable*)lhs.name());
            // The name is looked up as the plain assignment and the read look
            // it up: a local or parameter, then a static ivar, then an ivar of
            // self, then a global.
            if (cty == 0 && _locals.get((Hashable*)lhs.name()) == 0 && _curClass != 0)
                {
                String* sg = staticIvarFor(_curClass, lhs.name());
                if (sg != 0)
                    {
                    _globals.set((Hashable*)sg,
                                 (Object*)staticIvarTypeFor(_curClass, lhs.name()));
                    lhs.setName(sg);
                    cty = _globals.get((Hashable*)sg);
                    }
                // `n op= x` on an ivar named bare in a method: as the
                // reference does, it becomes `n = n op x` at the ivar's type
                // and goes the plain assignment's way, which reads the ivar,
                // applies the op and stores through self.
                else if (ivarIndexOf(lhs.name()) >= (i32)0)
                    return lowerAssign(compoundAsPlain(n, lhs));
                }
            if (cty == 0)
                cty = _globals.get((Hashable*)lhs.name());
            // located (bug 35)
            if (cty == 0)
                {
                giveUpAt(String.withCString("compound assign target"), n);
                return (IRValue*)0;
                }
            String* ty = (String*)cty;
            IRValue* cur = (IRValue*)0;
            Object* lv = _locals.get((Hashable*)lhs.name());
            if (cpin != 0)
                cur = loadThrough(pinAddr(cpin), ty);
            else if (lv != 0)
                cur = (IRValue*)lv;
            else
                cur = loadGlobal(lhs.name(), ty);
            IRValue* v = lowerExpr(n.kid((u32)1));
            if (_failed)
                return (IRValue*)0;
            // A shift count is narrowed to U8, as the reference's shift
            // lowering does.
            bool isShift = isName(bop, "<<") || isName(bop, ">>");
            IRValue* pres = (IRValue*)0;
            if (!isShift && Types.isPack(stripQual(ty)))
                {
                pres = packCompound(bop, cur, v, n.kid((u32)1).ty(), stripQual(ty), n);
                if (pres == 0)
                    return (IRValue*)0;
                if (cpin != 0)
                    storeThrough(pinAddr(cpin), pres);
                else if (lv != 0)
                    _locals.set((Hashable*)lhs.name(), (Object*)pres);
                else
                    storeGlobal(lhs.name(), ty, pres);
                return pres;
                }
            if (isShift)
                v = coerce(v, n.kid((u32)1).ty(), String.withCString("u8"));
            else
                v = coerce(v, n.kid((u32)1).ty(), ty);
            String* mn = arithOp(bop, ty);
            if (mn == 0)
                {
                String* w = String.withCString("compound op ");
                w.append(bop);
                giveUp(w);
                return (IRValue*)0;
                }
            if (isIntDivide(mn))
                emitDivZeroCheck(v, n.kid((u32)1), n);
            ctDivisionWarn(mn, n.kid((u32)1), n);
            Array* ops = new Array();
            ops.add((Object*)IROperand.useVal(cur));
            ops.add((Object*)IROperand.useVal(v));
            IRValue* res = emit(mn, irType(ty), ops);
            if (cpin != 0)
                storeThrough(pinAddr(cpin), res);
            else if (lv != 0)
                _locals.set((Hashable*)lhs.name(), (Object*)res);
            else
                storeGlobal(lhs.name(), ty, res);
            return res;
            }
        // A strong STRUCT taking an OWNED value — a maker's result, already
        // +1 — is classified BEFORE the right-hand side is evaluated. The
        // callee may write its result straight into `dst`, so a
        // release-of-old emitted afterwards would free the NEW value and
        // leak the old. Its prior occupants come out and the slots are
        // nulled, and the store then hands it the +1 fields.
        // `b = recv.m()` into a value-class SLOT is a copy INTO the bytes the
        // slot already is, not a rebinding of it — the same field-by-field
        // copy a decl-init does. Storing the returned pointer here would put
        // an address where the ivars live.
        _copyDest = lhs.name();
        _copyCtx = (u32)1;
        bool valueAssigned = valueClassAssign(lhs.name(), n.kid((u32)1));
        _copyDest = (String*)0;
        _copyCtx = (u32)0;
        if (valueAssigned)
            return (IRValue*)0;
        if (_failed)
            return (IRValue*)0;
        // `m = v` of an ivar held by value, named bare in a method.
        if (lhs.kind() == (u16)nkIdent && pinOf(lhs.name()) == 0 && _locals.get((Hashable*)lhs.name()) == 0
            && _localTypes.get((Hashable*)lhs.name()) == 0 && _curClass != 0 && ivarIndexOf(lhs.name()) >= (i32)0)
            {
            ClassInfo* bvc = valueIvarClass((String*)_curClass.ivarType().get((Hashable*)lhs.name()));
            if (bvc != 0)
                {
                valueIvarAssign(_self, (u32)ivarIndexOf(lhs.name()), bvc, n.kid((u32)1));
                return (IRValue*)0;
                }
            }
        structAdoptARC(lhs, n.kid((u32)1));
        IRValue* v = lowerExpr(n.kid((u32)1));
        if (_failed)
            return (IRValue*)0;
        // A name that is bound as a LOCAL or PARAMETER never reaches the ivar
        // paths below, however the ivar is spelled. The READ side already
        // prefers the binding (lowerIdentifier checks _locals before the ivar),
        // so letting the WRITE fall through to the ivar would name two
        // different pieces of storage for one name — the value was read from
        // the local and stored into the field (bug 562, the same fix the
        // reference carries in lowerAssignExpr).
        bool nameIsLocal = pinOf(lhs.name()) != 0
                           || _locals.get((Hashable*)lhs.name()) != 0
                           || _localTypes.get((Hashable*)lhs.name()) != 0;
        // An IVAR is memory, so its write is a Store — the name has no SSA
        // binding to rebind.
        if (!nameIsLocal && _curClass != 0 && staticIvarFor(_curClass, lhs.name()) != 0)
            {
            String* sty = staticIvarTypeFor(_curClass, lhs.name());
            IRValue* sv = coerce(v, n.kid((u32)1).ty(), sty);
            storeGlobalARC(staticIvarFor(_curClass, lhs.name()), sty, sv, n.kid((u32)1));
            return sv;
            }
        if (!nameIsLocal && ivarIndexOf(lhs.name()) >= (i32)0)
            {
            String* ity = (String*)_curClass.ivarType().get((Hashable*)lhs.name());
            IRValue* iv = coerce(v, n.kid((u32)1).ty(), ity);
            IRValue* fa = ivarAddr(lhs.name(), lhs);
            storeStrongSlot(fa, iv, ity, n.kid((u32)1));
            // A bare `wf = x` inside a method reaches the ivar through the
            // implicit self, and it must register+balance a `weak:T@` exactly
            // as the `obj.field =` path does — the two spellings of the same
            // assignment have to behave identically. This path used to emit
            // nothing for a plain `weak:T@` (only a `^`), so `wf = new Item()`
            // linked nothing and released nothing: the slot never auto-zeroed
            // and the +1 leaked (bug 170, Leak A).
            if (isWeakClassPtr(ity))
                {
                weakOp(String.withCString("WeakUnregister"), fa, (IRValue*)0);
                weakOp(String.withCString("WeakRegister"), fa, iv);
                if (!rhsIsBorrowed(n.kid((u32)1)))
                    refOp(String.withCString("Release"), iv);
                }
            // A `^` IVAR — a control's target/action — auto-zeroes when its
            // receiver dies, so the side table has to learn the new referent.
            // Re-pointing one drops the old entry first.
            if (isBoundSig(stripQual(ity)) && !isWidenedFn(n.kid((u32)1)))
                registerBoundPair(fa, iv, ity);
            // An object stored into a secret ivar moves into secret storage
            // (#1605). As the reference.
            if (isSecretIvarIn(_curClass, lhs.name()))
                emitSecretMark(iv, ity);
            return iv;
            }
        // A pinned local is written through its slot: the value never becomes
        // the name's SSA binding, because the name has no SSA binding.
        IRPinned* pin = pinOf(lhs.name());
        if (pin != 0)
            {
            String* pty = (String*)_pinAst.get((Hashable*)lhs.name());
            IRValue* pv = coerce(v, n.kid((u32)1).ty(), pty);
            // A STRUCT copy refcounts what the struct holds. Which way round
            // depends on where the right-hand side came from, and it has to be
            // decided BEFORE the value is in hand: an owned struct-returning
            // call may write its result straight into `dst`, so a
            // release-of-old emitted afterwards would free the NEW value and
            // leak the old.
            //   BORROWED (`dst = src`): dst gains a second reference to src's
            // strong fields — retain them FIRST, so `s = s` is safe, then
            // release dst's own.
            //   OWNED: dst adopts the +1 fields the store brings, so its prior
            // occupants are released and nulled before the value arrives.
            // The destination's own address is formed FIRST, before the
            // refcounting: it is where the value is going, and the order the
            // instructions come out in is the order they are compared in.
            IRValue* dstAddr = pinAddrNamed(pin, lhs.name());
            structCopyARC(lhs.name(), n.kid((u32)1));
            if (_failed)
                return (IRValue*)0;
            // A strong pinned slot: the same contract as `*p = v` through a
            // class-pointer slot (bug 034) — retain or adopt the new value,
            // release the old. Without it the slot's previous occupant leaked,
            // which is what a callee's `*out = v` leaves there (bug 584).
            if (_strongPins.get((Hashable*)lhs.name()) != 0)
                {
                IRValue* oldSlot = loadThrough(dstAddr, pty);
                if (rhsIsBorrowed(n.kid((u32)1)) && isAnyClassPointer(n.kid((u32)1).ty()))
                    refOp(String.withCString("Retain"), pv);
                else
                    consumeOwnedTemp(pv);
                refOp(String.withCString("Release"), oldSlot);
                }
            storeThrough(dstAddr, pv);
            // An object assigned to a secret local moves into secret storage
            // (#1605). As the reference.
            if (isSecretName(lhs.name()))
                emitSecretMark(pv, lhs.ty());
            // `b = a;` between structs is the same wholesale copy as
            // `S b = a;` — link words included, destination linked to nothing.
            relinkWeakSlotsAfterCopy(dstAddr, pty);
            // Re-POINTING an auto-zeroing local moves its side-table entry to
            // the new referent. The slot's address is formed again — the
            // register runs as its own step and reads the slot the way any
            // later access would.
            if (isBoundSig(stripQual(pty)) && !isWidenedFn(n.kid((u32)1)))
                registerBoundPair(pinAddrNamed(pin, lhs.name()), pv, pty);
            else if (isWeakClassPtr(pty))
                {
                IRValue* slotA = pinAddrNamed(pin, lhs.name());
                weakOp(String.withCString("WeakUnregister"), slotA, (IRValue*)0);
                weakOp(String.withCString("WeakRegister"), slotA, pv);
                // Same as the weak DECL (bug 153): a +1 RHS the store adopted
                // must be released after the re-register. Borrowed owns nothing.
                if (!rhsIsBorrowed(n.kid((u32)1)))
                    refOp(String.withCString("Release"), pv);
                }
            return pv;
            }
        Object* lt = _localTypes.get((Hashable*)lhs.name());
        if (lt != 0)
            {
            IRValue* c = coerce(v, n.kid((u32)1).ty(), (String*)lt);
            // Assigning to a STRONG slot changes what it owns. A borrowed
            // right-hand side has to be retained; a `new` is already +1 and
            // the slot adopts it. Either way the OLD occupant is released —
            // after the retain, so `p = p` cannot free the object it is about
            // to keep.
            if (_strongLocals.has(lhs.name()))
                {
                if (rhsIsBorrowed(n.kid((u32)1)) && isAnyClassPointer(n.kid((u32)1).ty()))
                    refOp(String.withCString("Retain"), c);
                else
                    consumeOwnedTemp(c);
                Object* old = _locals.get((Hashable*)lhs.name());
                if (old != 0)
                    refOp(String.withCString("Release"), (IRValue*)old);
                }
            // Binding a +1 to ANY local — a non-strong slot, a reassigned
            // PARAMETER — means the local now references it, so the
            // end-of-statement sweep must leave it alone. A parameter's slot
            // is borrowed and owns nothing, which is exactly why the sweep
            // used to free it while the parameter still pointed at it. Worst
            // case the other way is a leak.
            consumeOwnedTemp(c);
            _locals.set((Hashable*)lhs.name(), (Object*)c);
            return c;
            }
        Object* gt = _globals.get((Hashable*)lhs.name());
        if (gt != 0)
            {
            IRValue* c = coerce(v, n.kid((u32)1).ty(), (String*)gt);
            storeGlobalARC(lhs.name(), (String*)gt, c, n.kid((u32)1));
            return c;
            }
        _failed = true;
        return (IRValue*)0;
        }

    // va_start / va_arg_<T> / va_end. The front end does NOT expand the buffer
    // access: it emits an abstract op carrying the cursor's SLOT, and a
    // per-target pass unfolds it later — a native AAPCS va_list on one backend,
    // indexed reads out of a pack buffer on another. `va_end` is nothing at
    // all: no value, no memory, no cursor change.
    IRValue* lowerVaIntrinsic(Node* n, String* sym)
        {
        if (sym.equals(String.withCString("__intrinsic_va_end")))
            return (IRValue*)0;
        String* cursor = (String*)0;
        if (n.kidCount() > (u32)0 && n.kid((u32)0).kind() == (u16)nkIdent)
            cursor = n.kid((u32)0).name();
        IRPinned* pin = pinOf(cursor);
        if (pin == 0)
            {
            giveUp(String.withCString("va_* cursor is not a pinned local"));
            return (IRValue*)0;
            }
        IRValue* addr = pinAddr(pin);
        bool isStart = sym.equals(String.withCString("__intrinsic_va_start"));
        IRInsn* i = IRInsn.with(String.withCString(isStart ? "VaStart" : "VaArg"));
        IRValue* res = (IRValue*)0;
        String* wantTy = (String*)0;
        if (!isStart)
            {
            wantTy = irType(n.ty());
            // A CLASS-pointer read must not put Ptr(Agg) on the abstract
            // VaArg: that shape is the expander's ONLY marker for
            // struct-BY-VALUE (typed pointer into the buffer, advance by
            // sizeof), and a class reference given that treatment dispatches
            // through buffer bytes. Read a plain pointer VALUE and Bitcast
            // after — the reference does exactly this. va_arg_struct_ptr
            // keeps its Agg type: there the buffer pointer IS the contract.
            bool aggRes = wantTy.hasPrefix(String.withCString("Ptr(Agg"));
            bool structForm = sym.equals(String.withCString("__intrinsic_va_arg_struct_ptr"));
            if (aggRes && !structForm)
                {
                res = new IRValue(String.withCString("Ptr(U8, unbanked)"));
                }
            else
                {
                res = new IRValue(wantTy);
                wantTy = (String*)0;
                }
            i.setRes(res);
            }
        IRValue* nextMem = new IRValue(String.withCString("Mem"));
        i.setMemRes(nextMem);
        i.add(IROperand.useVal(addr));
        i.add(IROperand.useVal(_mem));
        _blk.add(i);
        _mem = nextMem;
        if (res != 0 && wantTy != 0 && wantTy.hasPrefix(String.withCString("Ptr(Agg")))
            {
            Array* bops = new Array();
            bops.add((Object*)IROperand.useVal(res));
            return emit(String.withCString("Bitcast"), wantTy, bops);
            }
        return res;
        }

    IRValue* lowerCall(Node* n)
        {
        // Taken at once, as lowerMethodCall takes it: only an implicit-self
        // call (below) can be the source of a tuple here.
        bool tupleWanted = _tupleWanted;
        _tupleWanted = false;
        // `declassify(e)` (#1605): e's value, unchanged; it only stops being
        // secret to the compile-time checks. As the reference.
        if (n.sym() != 0 && n.sym().equals(String.withCString("__intrinsic_declassify")))
            return n.kidCount() == (u32)1 ? lowerExpr(n.kid((u32)0)) : (IRValue*)0;
        if (n.sym() != 0 && n.sym().hasPrefix(String.withCString("__intrinsic_va_")))
            return lowerVaIntrinsic(n, n.sym());
        // `bank(type, idx)` is a raw pointer to byte 0 of a window in a given
        // bank — a thing no expression can name, because the bank byte is part
        // of the address. It goes to one runtime helper each backend supplies:
        // the address arithmetic is the target's, not the IR's.
        if (n.sym() != 0 && n.sym().equals(String.withCString("__intrinsic_bank")))
            {
            if (n.kidCount() != (u32)2)
                {
                giveUp(String.withCString("bank expects two arguments"));
                return (IRValue*)0;
                }
            String* u8T = String.withCString("u8");
            IRValue* tv = lowerExpr(n.kid((u32)0));
            if (_failed)
                return (IRValue*)0;
            tv = coerce(tv, n.kid((u32)0).ty(), u8T);
            IRValue* iv = lowerExpr(n.kid((u32)1));
            if (_failed)
                return (IRValue*)0;
            iv = coerce(iv, n.kid((u32)1).ty(), u8T);
            Array* bargs = new Array();
            bargs.add((Object*)tv);
            bargs.add((Object*)iv);
            return emitMethodCall(runtimeHelper(String.withCString("_xtc_bank")),
                                  (IRValue*)0, bargs,
                                  String.withCString("u8*"), true);
            }
        // The ARC primitives, spelled out. Container code refcounts its
        // type-erased `pointer` slots by hand, and these are the same two
        // opcodes the compiler inserts for a typed strong reference — which is
        // what lets the libraries drop their inline-asm helpers.
        if (n.sym() != 0 && (n.sym().equals(String.withCString("__intrinsic___arc_retain")) || n.sym().equals(String.withCString("__intrinsic___arc_release"))))
            {
            if (n.kidCount() != (u32)1)
                return (IRValue*)0;
            IRValue* p = lowerExpr(n.kid((u32)0));
            if (_failed)
                return (IRValue*)0;
            refOp(String.withCString(
                      n.sym().equals(String.withCString("__intrinsic___arc_retain"))
                          ? "Retain"
                          : "Release"),
                  p);
            return (IRValue*)0;
            }
        // Sema rewrote a block-typed callee into `.invoke` dispatch and hung
        // it on the node, past the arguments and the callee. private:docs/bugs/074.
        if (n.hasFlag((u32)NF_FIELDCALL))
            {
            u32 rw = (u32)n.num() + (u32)1;
            if (n.kidCount() > rw)
                return lowerExpr(n.kid(rw));
            }
        // A call through a VALUE rather than to a symbol. The callee is
        // whatever the name holds; the backend jumps through it.
        if (n.indirect())
            return lowerIndirectCall(n);
        // A bare call inside a method may be a SIBLING method reached through
        // the implicit self. The parser cannot tell it from a free call, so
        // the receiver is supplied here or the call goes to nothing.
        //
        // "No free function of that name" is NOT the precondition, though it
        // used to be: a global named `add` then stopped every class's own `add`
        // from being reachable (bug 040).
        //
        // Sema's stamp cannot settle it here, which is the trap. A method's
        // mangled name is UNQUALIFIED, so a same-named free function mangles
        // identically and methodDeclFor — which matches on that symbol —
        // answers "yes, a method" for a call sema resolved to the global. So
        // lowering re-applies sema's own rule instead of trusting the stamp:
        // a method calling its OWN name means the free function (the
        // `sqrt(double v) { return sqrt(v); }` wrapper), anything else means
        // the member.
        // Only a free function that CAN be what the method wraps: one with no
        // body (a C function, an extern) or one in the method's own file — as
        // sema's wrapsFree, so a program's `compare(i32, i32, i32)` does not
        // capture String.compare(Object*)'s call to its sibling (2026-10-24).
        bool selfWrapper = false;
        Array* fg = _curMethodName != 0 && n.name().equals(_curMethodName) && _funcGroups != (Map*)0
                        ? (Array*)_funcGroups.get((Hashable*)n.name()) : (Array*)0;
        for (u32 q = (u32)0; fg != (Array*)0 && q < fg.count() && !selfWrapper; q = q + (u32)1)
            {
            Node* fd = (Node*)fg.get(q);
            bool body = false;
            for (u32 k = (u32)0; k < fd.kidCount(); k = k + (u32)1)
                if (fd.kid(k).kind() == (u16)nkBlock)
                    body = true;
            selfWrapper = !body || (_curMethodFile != 0 && fd.file() != 0 && fd.file().equals(_curMethodFile));
            }
        if (_curClass != 0 && _self != 0 && !selfWrapper && methodDeclFor(_curClass, n) != 0 && !inheritedLosesToFree(n))
            {
            Node* decl = methodDeclFor(_curClass, n);
            // A static method has no instance, so an instance method reached
            // by its bare name from one would run on the class's storage
            // block, which is not an object (#1015). As the field case
            // (ivarAddr) and the reference.
            if (_staticSelfClass != (String*)0 && !decl.hasFlag((u32)NF_STATIC) && classMakesInstances(_curClass))
                {
                String* msg = String.withCString("'");
                msg.append(n.name());
                msg.appendCString("' is an instance method of ");
                msg.append(_curClass.name());
                msg.appendCString(", and a static method has no instance: make the method static, or call it on an instance");
                errorAtNode(msg, n);
                }
            // An implicit-self call is a METHOD call, so it evaluates every
            // argument before adjusting any of them — unlike a free call,
            // which adjusts each as it goes.
            Array* args = new Array();
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                {
                IRValue* a = lowerArg(n.kid(i));
                if (_failed)
                    return (IRValue*)0;
                args.add((Object*)a);
                }
            for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
                {
                String* want = paramTypeAt(decl, i);
                if (want == 0)
                    continue;
                args.set(i, (Object*)coerceArg((IRValue*)args.get(i),
                                               n.kid(i).ty(), want));
                }
            // A variadic sibling takes its tail the way any variadic call
            // does: packed, and the pack pointer after the fixed arguments
            // (#1315). Passed positionally it was read from nowhere.
            if (decl.hasFlag((u32)NF_VARARGS))
                {
                promotePackVarargs(args, n, 0, fixedParamCount(decl));
                args = packVarargs(args, fixedParamCount(decl), decl, n.hasFlag((u32)NF_VAFWD));
                }
            String* ret = n.ty();
            bool hasRes = ret != 0 && !isName(stripQual(ret), "void");
            // A sibling STATIC method takes no receiver — not even the class's
            // own storage block, which is what `self` is inside one.
            bool st = decl.hasFlag((u32)NF_STATIC);
            // `(a, b) = sibling()` or `return sibling();`: typed with the
            // method's aggregate, as through an explicit receiver.
            if (tupleWanted && isMultiReturn(decl.op()))
                {
                _tupleIrRet = irReturnOfKey(decl, methodSymbolFor(_curClass, n));
                _tupleParts = splitReturns(decl.op());
                }
            if (_tupleIrRet == (String*)0)
                {
                String* bvr = methodCallRet(methodSymbolFor(_curClass, n), ret);
                if (IRType.isAgg(bvr))
                    _tupleIrRet = bvr;
                }
            IRValue* sres = (IRValue*)0;
            // An implicit-self call to a method with a SLOT still dispatches
            // virtually. Resolving it statically would pick the authoring
            // class's body — `Gfx.plot` where the receiver is really a `Gfx8`
            // — and the override would never run. §4.2 first: a category
            // method on an imported class has a CHAIN slot, never a vtable one.
            i32 vs = st ? (i32)-1 : selfSlotFor(_curClass, n);
            if (vs >= (i32)0 && closedDirect(_curClass, vs, methodSymbolFor(_curClass, n)))
                vs = (i32)-1;
            _vtSite = n;
            _dispThrows = !st && decl.hasFlag((u32)NF_THROWS);
            if (!st && catSlotFor(_curClass, n) >= (i32)0)
                sres = emitCatDispatch(_self, _curClass.catAnchor(),
                                       (u32)catSlotFor(_curClass, n), args, ret);
            else if (vs >= (i32)0)
                sres = emitDispatch(_self, (u32)vs, args, ret);
            else
                {
                _dispThrows = false;
                sres = emitMethodCall(methodSymbolFor(_curClass, n), st ? (IRValue*)0 : _self,
                                      args, ret, hasRes);
                }
            _tupleIrRet = (String*)0;
            return sres;
            }
        Object* d = n.sym() == 0 ? (Object*)0 : _funcsBySym.get((Hashable*)n.sym());
        if (d == 0)
            {
            Object* byName = _funcs.get((Hashable*)n.name());
            // libc and free functions are the LOWEST-precedence layer: when the
            // analyser resolved this call to a DIFFERENT symbol — a `use`-
            // promoted static method, `Math.rand(u8)` against the imported
            // `rand(void)` — the same-named free function must not claim it
            // back. The original expresses this as "no bare-name fallback once
            // sema stamped a class"; here the stamp is the symbol itself.
            if (byName != 0 && n.sym() != 0)
                {
                String* ds = ((Node*)byName).sym();
                if (ds != 0 && !ds.equals(n.sym()))
                    byName = (Object*)0;
                }
            d = byName;
            }
        // The analyser demoted an auto-imported C proto below a `use`-promoted
        // static and named the class on the call: `printf` on arm9 is both
        // libc's and Stdio's, under one symbol name.
        if (d != 0 && ((Node*)d).hasFlag((u32)NF_CABI) && n.cls() != 0)
            {
            ClassInfo* dc = classFor(n.cls());
            if (dc != 0 && methodDeclFor(dc, n) != 0)
                return lowerUsedStaticCall(dc, n);
            }
        if (d == 0)
            {
            // `use Stdio;` promotes a class's STATIC methods into the
            // bare-call space, so `printf(…)` is `Stdio.printf(…)` with the
            // receiver left unsaid — and it lowers as one, static-init guard
            // and all.
            ClassInfo* uc = usedClassFor(n);
            if (uc != 0)
                return lowerUsedStaticCall(uc, n);
            String* w = String.withCString("call to ");
            w.append(n.name());
            giveUp(w);
            return (IRValue*)0;
            }
        Node* decl = (Node*)d;
        // A FREE call adjusts each argument as it is lowered; a METHOD call
        // evaluates them all and adjusts afterwards. The two really do differ,
        // and the printed order says so.
        Array* cargs = new Array();
        for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
            {
            IRValue* a = lowerArg(n.kid(i));
            if (_failed)
                return (IRValue*)0;
            String* want = paramTypeAt(decl, i);
            if (want != 0)
                a = coerceArg(a, n.kid(i).ty(), want);
            cargs.add((Object*)a);
            }
        if (decl.hasFlag((u32)NF_VARARGS))
            {
            promotePackVarargs(cargs, n, 0, fixedParamCount(decl));
            cargs = packVarargs(cargs, fixedParamCount(decl), decl, n.hasFlag((u32)NF_VAFWD));
            }
        String* callee = decl.sym() == 0 ? n.name() : decl.sym();
        IRInsn* call = IRInsn.with(placedCallOp(decl));
        call.add(IROperand.sym(callee));
        if (n.line() != (u32)0 && n.file() != 0 && callSites().get((Hashable*)callee) == (Object*)0)
            {
            String* site = String.withString(n.file());
            site.appendByte((u8)':');
            site.append(String.withU32(n.line()));
            site.appendByte((u8)':');
            site.append(String.withU32(n.col()));
            callSites().set((Hashable*)callee, (Object*)site);
            }
        // A pack to a C-ABI callee goes as C's carrier (cPackFn).
        bool cpk = cPackFn(decl);
        for (u32 i = (u32)0; i < cargs.count(); i = i + (u32)1)
            {
            IRValue* ca = (IRValue*)cargs.get(i);
            if (cpk && i < fixedParamCount(decl) && Types.isCPack(stripQual(paramTypeAt(decl, i))))
                ca = packToCarrier(ca);
            call.add(IROperand.useVal(ca));
            }
        call.add(IROperand.useVal(_mem));
        IRValue* nextMem = new IRValue(String.withCString("Mem"));
        call.setMemRes(nextMem);
        String* ret = firstReturn(decl.op());
        IRValue* res = (IRValue*)0;
        bool cpkRet = cpk && Types.isCPack(stripQual(ret));
        if (!isName(stripQual(ret), "void"))
            {
            res = new IRValue(cpkRet ? _cPackCarrier
                              : returnsByValue(decl, fnBodyOf(decl)) ? valueClassOf(ret).agg() : irType(ret));
            call.setRes(res);
            }
        call.setCc(placedCallConv(decl));
        _blk.add(call);
        _mem = nextMem;
        // A call to a `throws` function may have raised. Checked here, at the
        // one point every direct call passes through, rather than at each of
        // the several return sites — one of which would eventually be missed.
        // Before its result is an owned temporary: on the raising path the
        // result is indeterminate, so that path releases nothing of it (#874).
        if (decl.hasFlag((u32)NF_THROWS))
            emitErrorCheckAfterCall();
        noteOwnedTemp(res, ret);
        if (cpkRet)
            res = packFromCarrier(res);
        return res;
        }

    // For a call, the ARGUMENTS are kids 0..num-1. A callee written as an
    // EXPRESSION rather than a name rides as one extra kid after them, so
    // "there is one more kid than there are arguments" is the marker.
    // private:docs/bugs/074.
    Node* calleeKid(Node* n)
        {
        if (n.kidCount() > (u32)n.num())
            return n.kid((u32)n.num());
        return (Node*)0;
        }

    IRValue* lowerIndirectCall(Node* n)
        {
        // A call through a `^` unpacks the pair: the code word is what is
        // jumped to, and the receiver rides in front of the written arguments
        // exactly as it would in a direct method call.
        if (n.boundCall())
            return lowerBoundCall(n);
        // The callee is lowered as an IDENTIFIER EXPRESSION, not looked up in
        // _locals. A function pointer is not always an SSA local: it can be a
        // static local (a module global under the hood), a global, a static
        // ivar. `static UXFactory* f0; ... f0(name);` — the nib factory in
        // uxkit/026 — is exactly that, and a _locals lookup could only refuse
        // it. lowerIdentifier resolves all of those, and for a plain local it
        // returns the same SSA value the lookup did, so nothing else moves.
        Node* ck = calleeKid(n);
        IRValue* fv = ck != 0 ? lowerExpr(ck)
                              : lowerIdentifier(Node.withName((u16)nkIdent, n.name()));
        if (_failed)
            return (IRValue*)0;
        if (fv == (IRValue*)0)
            {
            String* w = String.withCString("indirect call through ");
            w.append(n.name());
            giveUp(w);
            return (IRValue*)0;
            }
        IRInsn* c = IRInsn.with(String.withCString("CallIndirect"));
        c.add(IROperand.useVal(fv));
        Array* iargs = new Array();
        for (u32 i = (u32)0; i < (u32)n.num(); i = i + (u32)1)
            {
            IRValue* a = lowerArg(n.kid(i));
            if (_failed)
                return (IRValue*)0;
            a = coerceIndirectArg(n, i, a);
            iargs.add((Object*)a);
            }
        // A variadic function-pointer type is an xc variadic's: its tail is
        // packed and the pack pointer passed after the fixed arguments (#1315).
        if (n.calleeTy() != (String*)0)
            {
            Array* ptys = sigParamTypes(sigParamList(n.calleeTy()));
            if (ptys.count() > (u32)0 && isName((String*)ptys.get(ptys.count() - (u32)1), "..."))
                iargs = packIntoFrame(iargs, ptys.count() - (u32)1, n.hasFlag((u32)NF_VAFWD));
            }
        for (u32 i = (u32)0; i < iargs.count(); i = i + (u32)1)
            c.add(IROperand.useVal((IRValue*)iargs.get(i)));
        c.add(IROperand.useVal(_mem));
        String* ret = n.ty();
        IRValue* res = (IRValue*)0;
        if (ret != 0 && !isName(stripQual(ret), "void"))
            {
            res = new IRValue(irType(ret));
            c.setRes(res);
            }
        IRValue* nm = new IRValue(String.withCString("Mem"));
        c.setMemRes(nm);
        c.setCc(String.withCString("CallConv::Standard"));
        _blk.add(c);
        _mem = nm;
        // A call THROUGH A POINTER owns its result exactly as a direct call
        // does: the original's rule is "the call's type is a class pointer,
        // therefore +1", with no lookup of the callee involved — and there is
        // no name to look up here anyway. Without this the result counted as
        // BORROWED, so returning it emitted a Retain on top of the +1 the call
        // already handed back: an over-retain, i.e. a leak, and 3 lines of IR
        // the original does not emit.
        noteOwnedTemp(res, ret);
        return res;
        }

    IRValue* lowerBoundCall(Node* n)
        {
        IRValue* pair = (IRValue*)0;
        // CALLING through a `^` parameter uses the pair it already has; only a
        // STORED one is read out of a slot. (Testing one for truth does go
        // through the slot — the two paths really do differ, because a call
        // wants the value and a guard wants what the slot currently holds,
        // which auto-zeroing can have changed underneath it.)
        // A callee written as an EXPRESSION — `tbl[0](5)`, `w.onChange(7)` —
        // is evaluated here; everything below works from the resulting pair,
        // so both callee forms share the dispatch. private:docs/bugs/074.
        Node* ck = calleeKid(n);
        if (ck != 0)
            {
            pair = lowerExpr(ck);
            if (_failed)
                return (IRValue*)0;
            }
        IRPinned* p = (ck != 0 || _locals.get((Hashable*)n.name()) != 0)
                          ? (IRPinned*)0
                          : pinOf(n.name());
        if (p != 0)
            {
            pair = loadThrough(pinAddrNamed(p, n.name()),
                               (String*)_pinAst.get((Hashable*)n.name()));
            }
        else if (ck == 0)
            {
            Object* v = _locals.get((Hashable*)n.name());
            if (v == 0)
                {
                // A `^` held in an IVAR — a target/action outlet — is read
                // through the receiver like any other field. Its slot is the
                // whole [prev, next, pair], and what comes out is the pair.
                if (ivarIndexOf(n.name()) >= (i32)0)
                    {
                    String* ivt = (String*)_curClass.ivarType().get((Hashable*)n.name());
                    pair = loadThrough(ivarAddr(n.name(), n), ivt);
                    }
                else
                    {
                    // Neither an SSA local nor an ivar — a GLOBAL, a static
                    // local, or a static ivar. lowerIdentifier resolves all of
                    // those, and giving up here meant a file-scope callback
                    // could be declared and assigned but never CALLED:
                    // `unsupported: bound call through gTap`. The indirect-call
                    // path next door already had this fallback; the bound one
                    // did not, which is the same omission in a second place.
                    pair = lowerIdentifier(Node.withName((u16)nkIdent, n.name()));
                    if (_failed)
                        return (IRValue*)0;
                    if (pair == (IRValue*)0)
                        {
                        String* w = String.withCString("bound call through ");
                        w.append(n.name());
                        giveUp(w);
                        return (IRValue*)0;
                        }
                    }
                }
            else
                {
                pair = (IRValue*)v;
                }
            }
        String* ptrT = ptrTo(String.withCString("Void"));
        Array* r0 = new Array();
        r0.add((Object*)IROperand.useVal(pair));
        r0.add((Object*)IROperand.immI((i32)0, String.withCString("U16")));
        IRValue* recv = emit(String.withCString("AggExtract"), ptrT, r0);
        Array* r1 = new Array();
        r1.add((Object*)IROperand.useVal(pair));
        r1.add((Object*)IROperand.immI((i32)1, String.withCString("U16")));
        IRValue* code = emit(String.withCString("AggExtract"), ptrT, r1);

        IRInsn* c = IRInsn.with(String.withCString("CallIndirect"));
        c.add(IROperand.useVal(code));
        c.add(IROperand.useVal(recv));
        for (u32 i = (u32)0; i < (u32)n.num(); i = i + (u32)1)
            {
            IRValue* a = lowerArg(n.kid(i));
            if (_failed)
                return (IRValue*)0;
            a = coerceIndirectArg(n, i, a);
            c.add(IROperand.useVal(a));
            }
        c.add(IROperand.useVal(_mem));
        String* ret = n.ty();
        IRValue* res = (IRValue*)0;
        if (ret != 0 && !isName(stripQual(ret), "void"))
            {
            res = new IRValue(irType(ret));
            c.setRes(res);
            }
        IRValue* nm = new IRValue(String.withCString("Mem"));
        c.setMemRes(nm);
        c.setCc(String.withCString("CallConv::Standard"));
        _blk.add(c);
        _mem = nm;
        // A call through a bound method yields its class pointer at +1, as
        // every call does (the reference registers it with the rest). Not
        // noted, a callback LOCAL's result counted as borrowed: `return r(x)`
        // retained on top of the call's +1, a leak per call (SortDescriptor's
        // _SortRun.value, found by lib-diff 2026-10-17).
        noteOwnedTemp(res, ret);
        return res;
        }

    // An argument of a call through a function pointer or a callback is
    // adjusted to the SIGNATURE's parameter, exactly as a direct call's is to
    // the declaration's. Without it a narrow argument kept its own width: a
    // byte literal passed to an `i32` parameter pushed one byte on xt6502,
    // where the callee reads four, and a negative `i8` passed to an `i64`
    // parameter arrived zero-extended on every target.
    IRValue* coerceIndirectArg(Node* call, u32 i, IRValue* a)
        {
        String* sig = call.calleeTy();
        if (sig == 0)
            return a;
        Array* ptys = sigParamTypes(sigParamList(sig));
        if (i >= ptys.count())
            return a;
        String* want = (String*)ptys.get(i);
        if (isName(want, "..."))
            return a;
        return coerceArg(a, call.kid(i).ty(), want);
        }

    // The parameter list of a signature spelling, parentheses included: the
    // LAST top-level group, so a return type that is itself a signature does
    // not answer for it.
    String* sigParamList(String* sig)
        {
        u32 close = String.notFound();
        for (u32 i = sig.byteLength(); i > (u32)0; i = i - (u32)1)
            if (sig.byteAt(i - (u32)1) == (u8)')')
                {
                close = i - (u32)1;
                break;
                }
        if (close == String.notFound())
            return sig;
        u32 depth = (u32)0;
        for (u32 i = close + (u32)1; i > (u32)0; i = i - (u32)1)
            {
            u8 c = sig.byteAt(i - (u32)1);
            if (c == (u8)')')
                depth = depth + (u32)1;
            else if (c == (u8)'(')
                {
                depth = depth - (u32)1;
                if (depth == (u32)0)
                    return sig.substringBytes(i - (u32)1, close + (u32)2 - i);
                }
            }
        return sig;
        }

    // An ARGUMENT is adjusted to the callee's parameter, and this is NOT the
    // ordinary coercion: it compares the argument's declared width against the
    // PARAMETER's IR width. The difference is visible — a comparison's declared
    // type is its operand type, so `isTrue(a == b)` on u16 operands truncates
    // into the `bool` parameter, while the same call on bool operands does
    // nothing. Getting it wrong left a narrow literal's high bytes stale on the
    // callee's stack.
    //
    // A pointer or void destination is left alone, and so is an aggregate: a
    // `^` parameter is an Agg, and integer-extending one from the argument's
    // pointer width would be nonsense.
    IRValue* coerceArg(IRValue* v, String* srcAst, String* dstAst)
        {
        if (v == 0 || srcAst == 0 || dstAst == 0)
            return v;
        String* dstIr = irType(dstAst);
        if (IRType.is(dstIr, tyVoid))
            return v;
        // A pointer parameter given an integer (`nil`, `0`) gets a pointer, as
        // an initialiser, a store and a return do. Passed as the integer, an
        // inlined callee that stored the parameter stored the integer's width:
        // one byte of a pointer, the rest of the old one left behind (#1339).
        if (isPtrIr(dstIr))
            {
            if (IRType.isInt(v.ty()))
                {
                Array* pops = new Array();
                pops.add((Object*)IROperand.useVal(v));
                return emit(String.withCString("IntToPtr"), dstIr, pops);
                }
            return v;
            }
        // A small float argument: to a parameter of its IR type it is that
        // pack (sema refuses anything else without a cast); to any other,
        // converted.
        if (Types.isPack(stripQual(srcAst)) && Lower.isPackValue(v, stripQual(srcAst)))
            {
            String* da = Lower.astOfScalarIr(dstIr);
            if (dstIr.equals(v.ty()) || da == 0)
                return v;
            IRValue* pv = coercePack(v, stripQual(srcAst), da);
            return pv != 0 ? pv : v;
            }
        // A plain function pointer reaching a `^` parameter WIDENS into one:
        // the pair's recv word carries the code address and its code word a
        // trampoline that jumps through it. That is what lets a free function
        // and a bound method share one parameter type with no second ABI.
        if (IRType.isAgg(dstIr))
            {
            // An array passed to a parameter that takes the array BY VALUE (a
            // block's capture of a local array, #1619): its bare name has
            // decayed to the first element's address, so the value the
            // parameter wants is the whole array read through it. Passed as
            // the address, the callee copied the pointer's bytes and what lay
            // beyond them.
            if (isArrayLike(stripQual(srcAst)) && isArrayLike(stripQual(dstAst)) && isPtrIr(v.ty()))
                {
                Array* bops = new Array();
                bops.add((Object*)IROperand.useVal(v));
                IRValue* at = emit(String.withCString("Bitcast"), ptrTo(dstIr), bops);
                return loadThroughIr(at, dstIr);
                }
            if (isBoundSig(stripQual(dstAst)) && isFnPointer(srcAst))
                {
                refuseVariadicWiden(v, srcAst);
                return widenToBound(v, dstAst);
                }
            return v;
            }
        // Crossing between the integer and float domains is a CONVERSION,
        // not a resize: the bit pattern changes completely, so a widening
        // ZExt would hand the callee an integer where it reads a float.
        bool aF = isFloatIr(v.ty());
        bool bF = isFloatIr(dstIr);
        if (aF != bF)
            {
            Array* fops = new Array();
            fops.add((Object*)IROperand.useVal(v));
            if (bF)
                return emit(String.withCString(Types.isSigned(srcAst) ? "SIToFp" : "UIToFp"),
                            dstIr, fops);
            return emit(String.withCString(Types.isSigned(dstAst) ? "FpToSI" : "FpToUI"),
                        dstIr, fops);
            }
        if (aF && bF)
            {
            if (astWidth(srcAst) == astWidth(dstAst))
                return v;
            Array* fops = new Array();
            fops.add((Object*)IROperand.useVal(v));
            return emit(String.withCString(astWidth(dstAst) > astWidth(srcAst)
                                               ? "FpExt"
                                               : "FpTrunc"),
                        dstIr, fops);
            }
        u32 srcW = astWidth(srcAst);
        u32 dstW = irWidth(dstIr);
        bool srcSgn = Types.isSigned(srcAst);
        bool dstSgn = IRType.is(dstIr, tyI8) || IRType.is(dstIr, tyI16) || IRType.is(dstIr, tyI32) || IRType.is(dstIr, tyI64);
        if (srcW == dstW && srcSgn == dstSgn)
            return v;
        Array* ops = new Array();
        ops.add((Object*)IROperand.useVal(v));
        String* op = dstW > srcW ? String.withCString(srcSgn ? "SExt" : "ZExt")
                                 : (dstW < srcW ? String.withCString("Trunc")
                                                : String.withCString("Bitcast"));
        return emit(op, dstIr, ops);
        }

    // A plain function pointer — `u8(u8)@` — as opposed to a `^`, which is
    // already a pair.
    bool isFnPointer(String* t)
        {
        if (t == 0 || isBoundSig(stripQual(t)))
            return false;
        String* s = stripQual(t);
        if (s.byteLength() == (u32)0 || s.byteAt(s.byteLength() - (u32)1) != (u8)'*')
            return false;
        String* pointee = s.substringBytes((u32)0, s.byteLength() - (u32)1);
        for (u32 i = (u32)0; i < pointee.byteLength(); i = i + (u32)1)
            if (pointee.byteAt(i) == (u8)'(')
                return true;
        return false;
        }

    // A `^` passes only the fixed arguments, and an xc variadic needs its pack
    // pointer too: a function named by `&f` widens through its adapter
    // (widenToBound), but a variadic function POINTER could hold any of them,
    // so it cannot widen (#1315).
    void refuseVariadicWiden(IRValue* v, String* fromAst)
        {
        if (fromAst == (String*)0)
            return;
        Array* ptys = sigParamTypes(sigParamList(stripQual(fromAst)));
        if (ptys.count() == (u32)0 || !isName((String*)ptys.get(ptys.count() - (u32)1), "..."))
            return;
        if (addrOfLeaves(v, new Array(), (u32)0))
            return;
        giveUp(String.withCString("a variadic function pointer cannot become a callback: name the function with `&`"));
        }

    // The instruction in the current function that defines `v`, or 0.
    IRInsn* definerOf(IRValue* v)
        {
        if (_fn == (IRFunc*)0 || v == (IRValue*)0)
            return (IRInsn*)0;
        Array* bs = _fn.blocks();
        for (u32 b = (u32)0; b <= bs.count(); b = b + (u32)1)
            {
            IRBlock* blk = b < bs.count() ? (IRBlock*)bs.get(b) : _blk;
            if (blk == (IRBlock*)0 || (b == bs.count() && bs.contains((Object*)blk)))
                continue;
            for (u32 i = (u32)0; i < blk.insns().count(); i = i + (u32)1)
                if (((IRInsn*)blk.insns().get(i)).res() == v)
                    return (IRInsn*)blk.insns().get(i);
            for (u32 i = (u32)0; i < blk.phis().count(); i = i + (u32)1)
                if (((IRInsn*)blk.phis().get(i)).res() == v)
                    return (IRInsn*)blk.phis().get(i);
            }
        return (IRInsn*)0;
        }

    // The `&f` instructions `v` comes from: its own AddrOf, or the AddrOf on
    // every arm of the Phis it joins (a `c ? &f : &g`). False when some path
    // brings a value that is not `&f`.
    bool addrOfLeaves(IRValue* v, Array* out, u32 depth)
        {
        IRInsn* d = definerOf(v);
        if (d == (IRInsn*)0 || depth > (u32)8)
            return false;
        if (d.isOp(opAddrOf))
            {
            if (d.ops().count() < (u32)1 || ((IROperand*)d.ops().get((u32)0)).kind() != (u8)OPK_SYM)
                return false;
            out.add((Object*)d);
            return true;
            }
        if (!d.isOp(opPhi))
            return false;
        bool any = false;
        for (u32 i = (u32)0; i < d.ops().count(); i = i + (u32)1)
            {
            IROperand* o = (IROperand*)d.ops().get(i);
            if (o.kind() != (u8)OPK_USE)
                continue;
            if (!addrOfLeaves(o.val(), out, depth + (u32)1))
                return false;
            any = true;
            }
        return any;
        }

    // The declaration of function symbol `name`, or 0.
    Node* funcDeclOf(String* name)
        {
        Object* fdecl = _funcsBySym.get((Hashable*)name);
        if (fdecl == (Object*)0)
            {
            // An unmangled function is filed by its name alone.
            Array* grp = (Array*)_funcGroups.get((Hashable*)name);
            if (grp != (Array*)0 && grp.count() > (u32)0)
                fdecl = grp.get(grp.count() - (u32)1);   // the last: a prototype then its definition
            }
        return (Node*)fdecl;
        }

    // `name$va0`: an xc variadic's fixed-signature adapter, which calls it
    // with no tail (a null pack pointer). Made once.
    String* vaAdapter(String* name, Node* d)
        {
        String* an = String.withString(name);
        an.appendCString("$va0");
        if (symbolExists(an))
            return an;
        String* sig = signatureWithPack(d, false);
        _m.addSym(IRSymbol.func(an, sig, false, false));
        IRFunc* saveFn = _fn;
        IRBlock* saveBlk = _blk;
        IRValue* saveMem = _mem;
        _fn = new IRFunc();
        _fn.setName(an);
        String* ret = irReturnOf(d);
        _fn.setRet(ret);
        IRInsn* c = IRInsn.with(String.withCString("Call"));
        c.add(IROperand.sym(name));
        for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
            {
            Node* p = d.kid(i);
            if (p.kind() != (u16)nkParam)
                continue;
            IRValue* v = new IRValue(irType(p.op()));
            _fn.addParam(v);
            c.add(IROperand.useVal(v));
            }
        _mem = new IRValue(String.withCString("Mem"));
        _fn.addParam(_mem);
        _blk = new IRBlock(String.withCString("bb_entry"));
        _fn.addBlock(_blk);
        c.add(IROperand.useVal(nullPtrOf(ptrTo(String.withCString("U8")))));
        c.add(IROperand.useVal(_mem));
        IRValue* r = (IRValue*)0;
        if (!isName(ret, "Void"))
            {
            r = new IRValue(ret);
            c.setRes(r);
            }
        IRValue* nm = new IRValue(String.withCString("Mem"));
        c.setMemRes(nm);
        c.setCc(String.withCString("CallConv::Standard"));
        _blk.add(c);
        _mem = nm;
        IRInsn* rt = IRInsn.with(String.withCString("Return"));
        if (r != (IRValue*)0)
            rt.add(IROperand.useVal(r));
        rt.add(IROperand.useVal(_mem));
        _blk.setTerm(rt);
        _pendingFns.add((Object*)_fn);
        _fn = saveFn;
        _blk = saveBlk;
        _mem = saveMem;
        return an;
        }

    IRValue* widenToBound(IRValue* fnPtr, String* boundAst)
        {
        // A `^` passes only the fixed arguments; an xc variadic named here
        // also takes its pack pointer, so the pair carries its adapter, which
        // passes none (#1315). `&f` twice is the one adapter, so the two pairs
        // still compare equal.
        Array* leaves = new Array();
        if (addrOfLeaves(fnPtr, leaves, (u32)0))
            {
            for (u32 i = (u32)0; i < leaves.count(); i = i + (u32)1)
                {
                IRInsn* a = (IRInsn*)leaves.get(i);
                String* named = ((IROperand*)a.ops().get((u32)0)).name();
                Node* fdecl = funcDeclOf(named);
                if (fdecl == (Node*)0 || !packedVa(fdecl))
                    continue;
                IROperand* adapter = IROperand.sym(vaAdapter(named, fdecl));
                if (a.res() == fnPtr)
                    {
                    // `&f` itself: a fresh AddrOf, as `&f` may be used again.
                    Array* aops = new Array();
                    aops.add((Object*)adapter);
                    fnPtr = emit(String.withCString("AddrOf"), fnPtr.ty(), aops);
                    }
                else
                    a.ops().set((u32)0, (Object*)adapter);   // an arm of `c ? &f : &g`, used only there
                }
            }
        String* tramp = boundTrampoline(stripQual(boundAst));
        Array* cops = new Array();
        cops.add((Object*)IROperand.sym(tramp));
        IRValue* code = emit(String.withCString("AddrOf"),
                             ptrTo(String.withCString("Void")), cops);
        IRValue* recvWord = tagsWidened() ? tagWidenedFn(fnPtr) : fnPtr;
        Array* bops = new Array();
        bops.add((Object*)IROperand.useVal(recvWord));
        bops.add((Object*)IROperand.useVal(code));
        return emit(String.withCString("AggBuild"), irType(boundAst), bops);
        }

    // An xc variadic: its tail arrives as a pointer to a pack area in the
    // caller's own frame, sized for the call, passed as one hidden parameter
    // after the fixed ones (#1315, #1317). One global buffer held 16 slots and
    // was shared by every thread. A C callee (NF_CABI: declared, not defined)
    // and an exported definition, which C may call, keep the C convention.
    bool packedVa(Node* d)
        {
        if (d == (Node*)0 || !d.hasFlag((u32)NF_VARARGS) || d.hasFlag((u32)NF_CABI))
            return false;
        return !(d.hasFlag((u32)NF_EXTERN) && fnBodyOf(d) != (Node*)0);
        }

    u32 fixedParamCount(Node* decl)
        {
        u32 n = (u32)0;
        for (u32 i = (u32)0; i < decl.kidCount(); i = i + (u32)1)
            if (decl.kid(i).kind() == (u16)nkParam)
                n = n + (u32)1;
        return n;
        }

    String* paramTypeAt(Node* decl, u32 index)
        {
        u32 seen = (u32)0;
        for (u32 i = (u32)0; i < decl.kidCount(); i = i + (u32)1)
            {
            Node* p = decl.kid(i);
            if (p.kind() != (u16)nkParam)
                continue;
            if (seen == index)
                return p.op();
            seen = seen + (u32)1;
            }
        return (String*)0;
        }

    // A declaration's return spelling is everything before the first comma —
    // a multiple-return function's first result is what a call yields here.
    // Only a comma outside brackets separates two: `Map<String, Map>*` is one
    // type (it was split into `Map<String` and ` Map>*`, "unsupported: type").
    String* firstReturn(String* t)
        {
        if (t == 0)
            return String.withCString("void");
        u32 c = Lower.topLevelComma(t, (u32)0);
        return c == String.notFound() ? t : t.substringBytes((u32)0, c);
        }

    // The first comma at or after `from` outside <>, () and [], or notFound.
    static u32 topLevelComma(String* t, u32 from)
        {
        i32 depth = (i32)0;
        for (u32 i = from; i < t.byteLength(); i = i + (u32)1)
            {
            u8 b = t.byteAt(i);
            if (b == (u8)'<' || b == (u8)'(' || b == (u8)'[')
                depth = depth + (i32)1;
            else if ((b == (u8)'>' || b == (u8)')' || b == (u8)']') && depth > (i32)0)
                depth = depth - (i32)1;
            else if (b == (u8)',' && depth == (i32)0)
                return i;
            }
        return String.notFound();
        }

    i64 constEval(Node* n)
        {
        if (n == 0)
            {
            _constOk = false;
            return (i64)0;
            }
        u16 k = n.kind();
        if (k == (u16)nkInt || k == (u16)nkChar || k == (u16)nkBool)
            return n.num();
        if (k == (u16)nkCast)
            return constEval(n.kid((u32)0));
        if (k == (u16)nkUnary)
            {
            i64 v = constEval(n.kid((u32)0));
            if (isName(n.op(), "-"))
                return (i64)0 - v;
            if (isName(n.op(), "~"))
                return ~v;
            if (isName(n.op(), "!"))
                return v == (i64)0 ? (i64)1 : (i64)0;
            _constOk = false;
            return (i64)0;
            }
        if (k == (u16)nkBinary)
            {
            i64 a = constEval(n.kid((u32)0));
            i64 b = constEval(n.kid((u32)1));
            if (!_constOk)
                return (i64)0;
            if (isName(n.op(), "+"))
                return a + b;
            if (isName(n.op(), "-"))
                return a - b;
            if (isName(n.op(), "*"))
                return a * b;
            if (isName(n.op(), "/"))
                {
                if (b == (i64)0)
                    {
                    _constOk = false;
                    return (i64)0;
                    }
                return a / b;
                }
            if (isName(n.op(), "%"))
                {
                if (b == (i64)0)
                    {
                    _constOk = false;
                    return (i64)0;
                    }
                return a % b;
                }
            if (isName(n.op(), "&"))
                return a & b;
            if (isName(n.op(), "|"))
                return a | b;
            if (isName(n.op(), "^"))
                return a ^ b;
            if (isName(n.op(), "<<"))
                return a << (b & (i64)63);
            if (isName(n.op(), ">>"))
                return (i64)((u64)a >> (u64)(b & (i64)63));
            }
        _constOk = false;
        return (i64)0;
        }

    // A float literal's 64 bits, most significant digit first — the order the
    // number is WRITTEN, which is the reverse of the order it is stored.
    String* fpBits(String* text)
        {
        string digits = "0123456789abcdef";
        Data* d = FloatEncoding.ieeeBytes(text, true);
        String* out = String.withCString("");
        u32 i = d.length();
        while (i > (u32)0)
            {
            i = i - (u32)1;
            u8 v = d.byteAt(i);
            out.appendByte(digits[(u32)(v >> (u8)4)]);
            out.appendByte(digits[(u32)(v & (u8)$0F)]);
            }
        return out;
        }

    // The bytes an aggregate initialiser bakes into the image: element by
    // element for an array, field by field for a struct, recursing through a
    // nested brace-list, and zero-filling whatever the list does not reach.
    // A non-constant entry means there are no compile-time bytes at all.
    // The image is SHORT: it ends with the last element or field the list
    // gives, and the rest of the slot is zero, which every back end writes as
    // one zero fill (#1509). A global of gigabytes with a three-element
    // initialiser is three elements here, not a byte per element of it.
    Array* aggregateInitBytes(Node* list, String* ty)
        {
        if (list.kind() != (u16)nkBlock)
            return (Array*)0;
        Array* out = new Array();
        if (isArrayLike(ty))
            {
            String* elem = elementOf(ty);
            u32 n = arrayCount(ty);
            if (list.kidCount() < n)
                n = list.kidCount();
            u32 w = sizeOf(elem);
            for (u32 i = (u32)0; i < n; i = i + (u32)1)
                {
                Array* b = entryBytes(list.kid(i), elem, w);
                if (b == 0)
                    return (Array*)0;
                appendAll(out, b);
                }
            return out;
            }
        Node* st = structDeclFor(ty);
        if (st == 0)
            return (Array*)0;
        bool pk = st.hasFlag((u32)NF_PACKED);
        u32 nf = st.kidCount();
        if (list.kidCount() < nf)
            nf = list.kidCount();
        for (u32 i = (u32)0; i < nf; i = i + (u32)1)
            {
            String* ft = st.kid(i).op();
            // Inter-field PADDING: the image must carry the same zero bytes
            // the aligned layout reserves, or every field after the first
            // pad lands early. Mirror of foldInitialiser writing at the
            // recorded byteOffset into a zeroed buffer.
            u32 fa = pk ? (u32)1 : fieldAlignFor(ft);
            u32 tgt = (out.count() + fa - (u32)1) & ~(fa - (u32)1);
            for (u32 p = out.count(); p < tgt; p = p + (u32)1)
                out.add((Object*)Number.with((u32)0));
            Array* b = entryBytes(list.kid(i), ft, sizeOf(ft));
            if (b == 0)
                return (Array*)0;
            appendAll(out, b);
            }
        // The fields not given, and the tail padding, are the zero tail.
        return out;
        }

    Array* entryBytes(Node* e, String* ty, u32 width)
        {
        if (e.kind() == (u16)nkBlock)
            {
            Array* nested = aggregateInitBytes(e, ty);
            if (nested == 0)
                return nested;
            for (u32 p = nested.count(); p < width; p = p + (u32)1)
                nested.add((Object*)Number.with((u32)0));
            return nested;
            }
        // A 16-bit float leaf: a literal's bits, rounded to the pack.
        if (Types.isPack(stripQual(ty)))
            return packLeafBytes(e, stripQual(ty), width);
        if (Types.isFloating(ty))
            {
            // The leaf's value as a double, then stored at the slot's width:
            // eight bytes for a double, the float nearest it for a float. An
            // INTEGER leaf (`double a[2] = {1, 2};`) folds too, as the
            // original's does; this used to accept only a float literal, so
            // such a global was written by code at run time instead.
            Array* d8 = floatLeafBytes(e, Types.isF64(stripQual(ty)));
            if (d8 == 0)
                return d8;
            if (astWidth(ty) == (u32)8)
                return d8;
            return floatBytesOfDouble(d8);
            }
        _constOk = true;
        i64 v = constEval(e);
        if (!_constOk)
            return (Array*)0;
        return leBytes(v, width);
        }

    // The eight IEEE bytes, low first, of a float leaf's compile-time value,
    // or null when it has none. The mirror of the original's
    // tryFoldInitialiserFloat: a float literal at its own precision, a
    // negation of anything foldable (the sign bit flips, so `-0` is -0.0), a
    // cast looked through, and otherwise an integer constant converted to
    // the nearest double. `~` and `!` are not float operators, so they stop
    // the fold rather than reaching the integer path. In an f64 slot
    // (inDouble) an unsuffixed literal is its digits rounded once to double;
    // a cast looked through makes its own type the slot.
    Array* floatLeafBytes(Node* e, bool inDouble)
        {
        u16 k = e.kind();
        if (k == (u16)nkFloat)
            return literalDoubleBytes(e.name(), e, inDouble);
        if (k == (u16)nkUnary)
            {
            if (!isName(e.op(), "-") || e.kidCount() == (u32)0)
                return (Array*)0;
            Array* inner = floatLeafBytes(e.kid((u32)0), inDouble);
            if (inner == 0)
                return inner;
            u32 top = ((Number*)inner.get((u32)7)).asU32() ^ (u32)$80;
            inner.set((u32)7, (Object*)Number.with(top));
            return inner;
            }
        if (k == (u16)nkCast)
            return floatLeafBytes(e.kid((u32)0), Types.isF64(stripQual(e.name())));
        _constOk = true;
        i64 v = constEval(e);
        if (!_constOk)
            return (Array*)0;
        // The decimal text of an integer converts to the double nearest it,
        // which is what the original's `(double)v` gives.
        return bytesOfData(FloatEncoding.ieeeBytes(String.withI64(v), true));
        }

    // A double's eight bytes (low first) narrowed to the float nearest it,
    // four bytes, rounding to nearest-even as a C `(float)` conversion does.
    Array* floatBytesOfDouble(Array* d8)
        {
        u64 bits = (u64)0;
        u32 i = (u32)8;
        while (i > (u32)0)
            {
            i = i - (u32)1;
            bits = (bits << (u64)8) | (u64)((Number*)d8.get(i)).asU32();
            }
        u32 sign = (u32)(bits >> (u64)63) << (u32)31;
        i32 exp = (i32)((bits >> (u64)52) & (u64)$7FF);
        u64 mant = bits & (((u64)1 << (u64)52) - (u64)1);
        u32 out = sign;
        if (exp == (i32)$7FF)
            {
            // Infinity stays infinity; a NaN keeps a non-zero payload.
            u32 m = (u32)(mant >> (u64)29);
            if (mant != (u64)0 && m == (u32)0)
                m = (u32)1;
            out = sign | ((u32)$FF << (u32)23) | m;
            }
        else if (exp != (i32)0)
            {
            i32 e = exp - (i32)1023 + (i32)127;
            u64 m = mant | ((u64)1 << (u64)52);
            // A result below the normal range keeps fewer bits: the shift
            // grows by one for every step the exponent falls short of 1.
            u64 shift = (u64)29;
            if (e <= (i32)0)
                shift = (u64)29 + (u64)((i32)1 - e);
            if (shift < (u64)64)
                {
                u64 q = m >> shift;
                u64 rem = m & (((u64)1 << shift) - (u64)1);
                u64 half = (u64)1 << (shift - (u64)1);
                if (rem > half || (rem == half && (q & (u64)1) != (u64)0))
                    q = q + (u64)1;
                if (e <= (i32)0)
                    {
                    // A carry out of the subnormal range is the smallest
                    // normal, which is exactly how its bits read.
                    out = sign | (u32)q;
                    }
                else
                    {
                    if (q == ((u64)1 << (u64)24))
                        {
                        q = q >> (u64)1;
                        e = e + (i32)1;
                        }
                    if (e >= (i32)$FF)
                        out = sign | ((u32)$FF << (u32)23);
                    else
                        out = sign | ((u32)e << (u32)23) | ((u32)q & (u32)$7FFFFF);
                    }
                }
            }
        Array* r = new Array();
        for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
            r.add((Object*)Number.with((out >> (b * (u32)8)) & (u32)$FF));
        return r;
        }

    // The eight IEEE bytes, low first, of the double a float literal
    // denotes at the literal's OWN precision. `3.1` is a float literal, so
    // its value is the float nearest 3.1, widened: what the same literal
    // gives at run time, and what the original bakes from the literal's
    // value. Only `3.1d` is the double nearest 3.1. Encoding every literal
    // as a double put a different value in a `double` global than the one
    // `double x = 3.1;` computes. The parser records the `d` suffix in the
    // literal's `num`; its type is not used, since sema does not visit every
    // initialiser (a static ivar's, for one). An f64 slot (inDouble) takes an
    // unsuffixed literal from its digits, as sema's f64AdoptLiteral does.
    Array* literalDoubleBytes(String* text, Node* lit, bool inDouble)
        {
        if (lit.num() != (i64)0 || (inDouble && !lit.hasSrc(SRC_SINGLE)))
            return bytesOfData(FloatEncoding.ieeeBytes(text, true));
        String* hx = fpBitsOfBytes(bytesOfData(FloatEncoding.ieeeBytes(text, false)));
        Array* out = new Array();
        u32 i = (u32)8;
        while (i > (u32)0)
            {
            i = i - (u32)1;
            u32 hi = hexDigit(hx.byteAt(i * (u32)2));
            u32 lo = hexDigit(hx.byteAt(i * (u32)2 + (u32)1));
            out.add((Object*)Number.with((hi << 4) | lo));
            }
        return out;
        }

    static u32 hexDigit(u8 c)
        {
        if (c >= (u8)'0' && c <= (u8)'9')
            return (u32)(c - (u8)'0');
        if (c >= (u8)'a' && c <= (u8)'f')
            return (u32)(c - (u8)'a') + (u32)10;
        return (u32)(c - (u8)'A') + (u32)10;
        }

    // A global's (or a static's) initial image: its bytes, little-endian,
    // folded at compile time, or null when the initialiser has no image. The
    // mirror of the original's tryFoldInitialiser, which the file-scope
    // global, the static local and the static ivar all share. The port's
    // static local and static ivar folded through the integer path alone, so
    // a `static double` came out zero.
    // A 16-bit float initialiser that is a literal (a float or integer
    // literal, or one negated): its bits, rounded to the pack from the digits'
    // double, as `width` little-endian bytes; 0 when it is no literal. As the
    // reference's tryFoldPack:pack:bits:.
    Array* packLeafBytes(Node* e, String* pack, u32 width)
        {
        bool neg = false;
        Node* lit = e;
        if (lit.kind() == (u16)nkUnary && isName(lit.op(), "-") && lit.kidCount() > 0)
            {
            neg = true;
            lit = lit.kid(0);
            }
        if (lit.kind() != (u16)nkFloat && lit.kind() != (u16)nkInt)
            return (Array*)0;
        u32 bits = Types.packBits(Types.literalBits(lit.kind() == (u16)nkFloat, lit.name(), lit.num(), neg), pack);
        return leBytes((i64)bits, width);
        }

    Array* foldInitialiser(Node* ini, String* ty)
        {
        if (Types.isPack(stripQual(ty)) && ini.kind() != (u16)nkBlock)
            return packLeafBytes(ini, stripQual(ty), Types.byteWidth(stripQual(ty)));
        // A FLOAT global's payload is the literal as an IEEE DOUBLE, eight
        // bytes, whether the slot is declared `float` or `double` — the
        // backend narrows it if it has to.
        if (Types.isFloating(ty) && ini.kind() != (u16)nkBlock)
            {
            if (ini.kind() == (u16)nkFloat)
                return literalDoubleBytes(ini.name(), ini, Types.isF64(stripQual(ty)));
            return (Array*)0;
            }
        // An AGGREGATE's initialiser is baked into the image, so its bytes
        // are laid out here rather than written by code at run time.
        if (isArrayLike(ty) || structDeclFor(ty) != 0)
            return aggregateInitBytes(expandRange(ini, ty), ty);
        // A SCALAR with a byte list is those bytes, low to high, truncated or
        // zero-padded to the slot: the list is the storage written out, not a
        // value to fold.
        if (ini.kind() == (u16)nkBlock)
            {
            Array* bytes = new Array();
            for (u32 b = (u32)0; b < astWidth(ty); b = b + (u32)1)
                {
                i32 v = (i32)0;
                if (b < ini.kidCount())
                    {
                    _constOk = true;
                    v = (i32)constEval(ini.kid(b));
                    if (!_constOk)
                        v = (i32)0;
                    }
                bytes.add((Object*)Number.with((u32)v & (u32)$FF));
                }
            return bytes;
            }
        _constOk = true;
        i64 v = constEval(ini);
        if (!_constOk)
            return (Array*)0;
        return leBytes(v, astWidth(ty));
        }

    // Whether an aggregate's folded image leaves a zero tail of 16 MB or more
    // (#1509). Such a tail is not written into the file: a global is set up
    // at startup instead, and a static, which has no startup code, is
    // refused.
    bool hasBigZeroTail(String* ty, Array* bytes)
        {
        String* t = stripQual(ty);
        if (bytes == 0 || !(isArrayLike(t) || structDeclFor(t) != 0))
            return false;
        u32 w = sizeOf(t);
        return w > bytes.count() && w - bytes.count() >= (u32)16777216;
        }

    // A static with such a brace-list initialiser: the error, at its
    // declaration. A range keeps its image and zero fill, as a global's does.
    bool refuseBigZeroTail(Node* n, Array* bytes)
        {
        if (n.kid((u32)0).kind() != (u16)nkBlock || !hasBigZeroTail(n.op(), bytes))
            return false;
        errorAtNode(String.withFormat("the static '%s' is %lu bytes with an initialiser; leave it uninitialised (zero) and fill it at run time",
                                      n.name().cString(), sizeOf(stripQual(n.op()))), n);
        return true;
        }

    void appendAll(Array* dst, Array* src)
        {
        for (u32 i = (u32)0; i < src.count(); i = i + (u32)1)
            dst.add(src.get(i));
        }

    Array* bytesOfData(Data* d)
        {
        Array* out = new Array();
        for (u32 i = (u32)0; i < d.length(); i = i + (u32)1)
            out.add((Object*)Number.with((u32)d.byteAt(i)));
        return out;
        }

    // ── byte-list initialisers ───────────────────────────────────────────
    // `u32 v = {$78, $56, $34, $12}` sets a scalar's raw byte pattern, and
    // `u8 a[3] = { base, 20, 30 }` an aggregate's elements. Four shapes, and
    // which one applies is decided by two questions: is the TARGET a scalar
    // or an aggregate, and does every ENTRY fold to a compile-time integer.
    //
    // An all-constant scalar list assembles into a single Const and needs no
    // storage at all. One with a runtime entry has no single Const, so the
    // slot becomes a byte buffer written a byte at a time — which is why the
    // pre-scan pins exactly those.

    bool byteListAllConstant(Node* list)
        {
        for (u32 i = (u32)0; i < list.kidCount(); i = i + (u32)1)
            {
            _constOk = true;
            constEval(list.kid(i));
            if (!_constOk)
                return false;
            }
        return true;
        }

    // A scalar a byte-list can be assembled into: any integer or float from
    // one to eight bytes wide.
    bool byteListStorable(String* ty)
        {
        if (ty == 0)
            return false;
        if (!Types.isInteger(ty) && !Types.isFloating(ty))
            return false;
        u32 w = Types.byteWidth(ty);
        return w >= (u32)1 && w <= (u32)8;
        }

    // The list's constant bytes, zero-filled to the scalar's width; entries
    // past the width are dropped.
    Array* byteListBytes(Node* list, u32 width)
        {
        Array* buf = new Array();
        for (u32 i = (u32)0; i < width; i = i + (u32)1)
            buf.add((Object*)Number.with((u32)0));
        for (u32 i = (u32)0; i < list.kidCount(); i = i + (u32)1)
            {
            _constOk = true;
            i32 v = (i32)constEval(list.kid(i));
            if (!_constOk)
                {
                giveUp(String.withCString("byte-list entry is not constant"));
                return buf;
                }
            if (i < width)
                buf.set(i, (Object*)Number.with((u32)v & (u32)$FF));
            }
        return buf;
        }

    // The whole list as ONE Const. A float target reads its bytes as the IEEE
    // pattern they are and re-expresses them as the double every float
    // immediate carries; an integer target packs them little-endian.
    IRValue* lowerScalarByteList(Node* list, String* astTy)
        {
        if (!byteListStorable(astTy) && !Types.isPointer(astTy))
            {
            giveUp(String.withCString("byte-list initialiser needs a sized scalar"));
            return (IRValue*)0;
            }
        String* ity = irType(astTy);
        u32 width = Types.byteWidth(astTy);
        Array* buf = byteListBytes(list, width);
        if (_failed)
            return (IRValue*)0;
        if (Types.isFloating(astTy))
            {
            Array* fops = new Array();
            fops.add((Object*)IROperand.immF(fpBitsOfBytes(buf), ity));
            return emit(String.withCString("Const"), ity, fops);
            }
        u32 packed = (u32)0;
        for (u32 b = (u32)0; b < width; b = b + (u32)1)
            packed = packed | (((Number*)buf.get(b)).asU32() << (b * (u32)8));
        // A POINTER is built from an integer and cast: a Const of pointer type
        // is mis-sized on the native backends, so the bytes become an integer
        // of the pointer's width and an IntToPtr carries them across.
        if (Types.isPointer(astTy))
            {
            String* intTy = width <= (u32)1 ? String.withCString("U8")
                                            : (width <= (u32)2 ? String.withCString("U16")
                                                               : String.withCString("U32"));
            Array* cops = new Array();
            cops.add((Object*)IROperand.immU(packed, intTy));
            IRValue* c = emit(String.withCString("Const"), intTy, cops);
            Array* iops = new Array();
            iops.add((Object*)IROperand.useVal(c));
            return emit(String.withCString("IntToPtr"), ity, iops);
            }
        Array* ops = new Array();
        ops.add((Object*)IROperand.immU(packed, ity));
        return emit(String.withCString("Const"), ity, ops);
        }

    // A scalar built from RUNTIME bytes has no single Const, so its slot is
    // treated as a byte buffer: take the address as `u8@` and store each byte
    // in turn. The count is the scalar's width — bytes past the list zero-fill
    // and entries past the width are dropped.
    // `u8 buf[10] = 0..10;` is a byte LIST written the short way — the
    // language's only counted initialiser. Expanding it here rather than in a
    // path of its own means the local's stores and the global's baked bytes
    // both come out of the machinery that already exists for `{ … }`.
    // `..` stops before its upper bound; `...` includes it.
    Node* expandRange(Node* ini, String* astTy)
        {
        if (ini == 0 || ini.kind() != (u16)nkRange)
            return ini;
        _constOk = true;
        i32 lo = (i32)constEval(ini.kid((u32)0));
        i32 hi = (i32)constEval(ini.kid((u32)1));
        if (!_constOk)
            {
            giveUp(String.withCString("range bounds are not constant"));
            return ini;
            }
        if (ini.hasFlag((u32)NF_INCLUSIVE))
            hi = hi + (i32)1;
        String* elem = isArrayLike(astTy) ? elementOf(astTy) : astTy;
        Node* list = Node.with((u16)nkBlock);
        for (i32 v = lo; v < hi; v = v + (i32)1)
            {
            Node* k = Node.with((u16)nkInt);
            k.setNum(v);
            k.setTy(elem);
            list.add(k);
            }
        return list;
        }

    void lowerScalarByteListStores(Node* list, IRPinned* pin, String* astTy)
        {
        u32 width = Types.byteWidth(astTy);
        if (width == (u32)0 || width > (u32)8)
            {
            giveUp(String.withCString("byte-list initialiser target has unsupported width"));
            return;
            }
        String* u8Ptr = ptrTo(String.withCString("U8"));
        Array* bops = new Array();
        bops.add((Object*)IROperand.useVal(pin.val()));
        IRValue* base = emit(String.withCString("AddrOf"), u8Ptr, bops);
        for (u32 i = (u32)0; i < width; i = i + (u32)1)
            {
            IRValue* addr = byteSlotAddr(base, i, u8Ptr);
            IRValue* bv = (IRValue*)0;
            if (i < list.kidCount())
                {
                bv = lowerExpr(list.kid(i));
                if (_failed)
                    return;
                bv = coerce(bv, list.kid(i).ty(), String.withCString("u8"));
                }
            else
                {
                Array* zops = new Array();
                zops.add((Object*)IROperand.immI((i32)0, String.withCString("U8")));
                bv = emit(String.withCString("Const"), String.withCString("U8"), zops);
                }
            storeThrough(addr, bv);
            }
        }

    IRValue* byteSlotAddr(IRValue* base, u32 index, String* ptrTy)
        {
        Array* iops = new Array();
        iops.add((Object*)IROperand.immI((i32)index, String.withCString("U16")));
        IRValue* idx = emit(String.withCString("Const"), String.withCString("U16"), iops);
        Array* eops = new Array();
        eops.add((Object*)IROperand.useVal(base));
        eops.add((Object*)IROperand.useVal(idx));
        return emit(String.withCString("ElementAddr"), ptrTy, eops);
        }

    // An AGGREGATE's list writes elements or fields, each entry lowered as an
    // ordinary expression and coerced to what it lands in. A nested `{ … }`
    // recurses on the element's own address, which is how `{30, 40, {5, 6}}`
    // reaches the inner struct.
    // The bytes of one element a zero run may MemSet: an integer, a float or
    // a bool, whose width is the same on every target; 0 for anything else.
    static u32 zeroRunWidth(String* ir)
        {
        if (IRType.isPtr(ir) || IRType.isAgg(ir) || IRType.isVec(ir))
            return (u32)0;
        return IRType.bytes(ir);
        }

    // The first `listed` elements of an array byte-list, as the element loop
    // in lowerAggregateByteList writes them.
    void lowerListedElements(IRValue* eBase, String* elem, String* elemPtr, Node* list, u32 listed)
        {
        for (u32 i = (u32)0; i < listed; i = i + (u32)1)
            {
            IRValue* addr = byteSlotAddr(eBase, i, elemPtr);
            Node* entry = list.kid(i);
            if (entry.kind() == (u16)nkBlock)
                {
                lowerAggregateByteList(addr, elem, entry);
                if (_failed)
                    return;
                continue;
                }
            storeListedValue(addr, entry, elem);
            if (_failed)
                return;
            }
        }

    // One listed entry of a byte-list into its element. A strong local
    // array's initial value is owned as a store into it would own it
    // (#1987): a borrowed one retained, a made one's +1 taken over. Without
    // it a later store released a value the array never retained, and a
    // temporary in the list leaked.
    void storeListedValue(IRValue* addr, Node* entry, String* elem)
        {
        IRValue* v = lowerExpr(entry);
        if (_failed)
            return;
        v = coerce(v, entry.ty(), elem);
        if (_strongListInit && isAnyClassPointer(elem))
            {
            if (rhsIsBorrowed(entry) && isAnyClassPointer(entry.ty()))
                refOp(String.withCString("Retain"), v);
            else
                consumeOwnedTemp(v);
            }
        storeThrough(addr, v);
        }

    void lowerAggregateByteList(IRValue* base, String* astTy, Node* list)
        {
        if (isArrayLike(astTy))
            {
            String* elem = elementOf(astTy);
            String* elemIr = irType(elem);
            String* elemPtr = ptrTo(elemIr);
            u32 count = arrayCount(astTy);
            if (count == (u32)0)
                count = list.kidCount();
            // The base arrived as a Ptr(Agg) — re-cast once so ElementAddr
            // strides by the ELEMENT and not by the whole aggregate.
            IRValue* eBase = base;
            if (!base.ty().equals(elemPtr))
                {
                Array* cops = new Array();
                cops.add((Object*)IROperand.useVal(base));
                eBase = emit(String.withCString("Bitcast"), elemPtr, cops);
                }
            // A long zero tail of fixed-width scalars is one MemSet of its
            // bytes (#617): a store apiece made `u8 pad[4200]` 4,205
            // instructions. A pointer's width is the target's, not the IR's,
            // so its elements keep their stores, as short tails do.
            u32 zw = zeroRunWidth(elemIr);
            u32 listed = list.kidCount() < count ? list.kidCount() : count;
            if (zw != (u32)0 && count - listed >= (u32)ZERO_RUN_MEMSET)
                {
                lowerListedElements(eBase, elem, elemPtr, list, listed);
                if (_failed)
                    return;
                IRValue* zaddr = byteSlotAddr(eBase, listed, elemPtr);
                IRInsn* ms = IRInsn.with(String.withCString("MemSet"));
                IRValue* nextMem = new IRValue(String.withCString("Mem"));
                ms.setMemRes(nextMem);
                ms.add(IROperand.useVal(zaddr));
                ms.add(IROperand.immI((i32)0, String.withCString("U8")));
                ms.add(IROperand.immI((i32)((count - listed) * zw), String.withCString("U32")));
                ms.add(IROperand.useVal(_mem));
                _blk.add(ms);
                _mem = nextMem;
                return;
                }
            for (u32 i = (u32)0; i < count; i = i + (u32)1)
                {
                IRValue* addr = byteSlotAddr(eBase, i, elemPtr);
                if (i < list.kidCount())
                    {
                    Node* entry = list.kid(i);
                    if (entry.kind() == (u16)nkBlock)
                        {
                        lowerAggregateByteList(addr, elem, entry);
                        if (_failed)
                            return;
                        continue;
                        }
                    storeListedValue(addr, entry, elem);
                    if (_failed)
                        return;
                    }
                else if (isArrayLike(elem) || structDeclFor(elem) != (Node*)0)
                    {
                    // An aggregate element is zeroed field by field, as an
                    // omitted struct member is: a scalar Const of an Agg
                    // type wrote nothing at -O0, so `Inner in[2]` kept the
                    // stack's bytes (#617).
                    lowerAggregateByteList(addr, elem, Node.with((u16)nkBlock));
                    if (_failed)
                        return;
                    }
                else
                    {
                    Array* zops = new Array();
                    zops.add((Object*)IROperand.immI((i32)0, elemIr));
                    storeThrough(addr, emit(String.withCString("Const"), elemIr, zops));
                    }
                }
            return;
            }
        Node* st = structDeclFor(astTy);
        if (st == 0)
            {
            giveUp(String.withCString("byte-list target is not an aggregate"));
            return;
            }
        u32 n = st.kidCount() < list.kidCount() ? st.kidCount() : list.kidCount();
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            {
            String* ft = st.kid(i).op();
            IRValue* fa = fieldAddr(base, i, ptrTo(irType(ft)));
            Node* entry = list.kid(i);
            if (entry.kind() == (u16)nkBlock)
                {
                lowerAggregateByteList(fa, ft, entry);
                if (_failed)
                    return;
                continue;
                }
            IRValue* v = lowerExpr(entry);
            if (_failed)
                return;
            storeThrough(fa, coerce(v, entry.ty(), ft));
            }
        // Omitted trailing members are zero-filled (types.md), as an array's
        // omitted elements are above; they were left as whatever the stack
        // held. As the reference.
        for (u32 i = n; i < st.kidCount(); i = i + (u32)1)
            {
            String* ft = st.kid(i).op();
            // An instance held by value is set up as a whole, ivars zeroed
            // and vtable seeded, by the struct's own setup (#756).
            if (valueIvarClass(ft) != 0)
                continue;
            String* fir = irType(ft);
            IRValue* fa = fieldAddr(base, i, ptrTo(fir));
            if (isArrayLike(ft) || structDeclFor(ft) != (Node*)0)
                {
                lowerAggregateByteList(fa, ft, Node.with((u16)nkBlock));
                if (_failed)
                    return;
                continue;
                }
            // A callback member (`^`: the receiver and code words) is an
            // aggregate with no struct declaration: each word is zeroed, as
            // the reference's recursion into its two-field struct does.
            if (IRType.isAgg(fir))
                {
                IRLayout* cl = layoutOfAgg(fir);
                if (cl == (IRLayout*)0)
                    {
                    giveUp(String.withCString("byte-list zero-fill of an aggregate member with no layout"));
                    return;
                    }
                for (u32 k = (u32)0; k < cl.fieldCount(); k = k + (u32)1)
                    {
                    String* kt = cl.typeAt(k);
                    IRValue* ka = fieldAddr(fa, k, ptrTo(kt));
                    Array* kops = new Array();
                    if (isFloatIr(kt))
                        kops.add((Object*)IROperand.immF(String.withCString("0000000000000000"), kt));
                    else
                        kops.add((Object*)IROperand.immI((i32)0, kt));
                    storeThrough(ka, emit(String.withCString("Const"), kt, kops));
                    }
                continue;
                }
            Array* zops = new Array();
            if (isFloatIr(fir))
                zops.add((Object*)IROperand.immF(String.withCString("0000000000000000"), fir));
            else
                zops.add((Object*)IROperand.immI((i32)0, fir));
            storeThrough(fa, emit(String.withCString("Const"), fir, zops));
            }
        }

    // The 64 bits of the double these IEEE bytes denote. Eight bytes ARE a
    // double; four are a float, and widening one is pure bit-shuffling —
    // an 8-bit exponent biased by 127 becomes an 11-bit one biased by 1023,
    // and a 23-bit significand moves up 29 places.
    String* fpBitsOfBytes(Array* buf)
        {
        if (buf.count() >= (u32)8)
            {
            u32 lo = (u32)0;
            u32 hi = (u32)0;
            for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
                lo = lo | (((Number*)buf.get(i)).asU32() << (i * (u32)8));
            for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
                hi = hi | (((Number*)buf.get(i + (u32)4)).asU32() << (i * (u32)8));
            String* out = hex8(hi);
            out.append(hex8(lo));
            return out;
            }
        u32 bits = (u32)0;
        for (u32 i = (u32)0; i < (u32)4 && i < buf.count(); i = i + (u32)1)
            bits = bits | (((Number*)buf.get(i)).asU32() << (i * (u32)8));
        u32 s = (bits >> 31) & (u32)1;
        u32 e = (bits >> 23) & (u32)$FF;
        u32 m = bits & (u32)$7FFFFF;
        u32 hi = (u32)0;
        u32 lo = (u32)0;
        if (e == (u32)0 && m == (u32)0)
            {
            hi = s << 31;
            }
        else
            {
            u32 be = (u32)0;
            if (e == (u32)$FF)
                {
                be = (u32)2047; // infinity or NaN, kept as one
                }
            else if (e == (u32)0)
                {
                // A float DENORMAL is a normal double: shift the significand up
                // until its hidden bit appears, paying one exponent per shift.
                i32 exp = (i32)-126;
                while ((m & (u32)$800000) == (u32)0)
                    {
                    m = m << 1;
                    exp = exp - (i32)1;
                    }
                m = m & (u32)$7FFFFF;
                be = (u32)(exp + (i32)1023);
                }
            else
                {
                be = e - (u32)127 + (u32)1023;
                }
            hi = (s << 31) | (be << 20) | (m >> 3);
            lo = m << 29;
            }
        String* out = hex8(hi);
        out.append(hex8(lo));
        return out;
        }

    String* hex8(u32 v)
        {
        string digits = "0123456789abcdef";
        String* out = String.withCString("");
        u32 shift = (u32)32;
        while (shift > (u32)0)
            {
            shift = shift - (u32)4;
            out.appendByte(digits[(v >> shift) & (u32)$F]);
            }
        return out;
        }

    Array* leBytes(i64 v, u32 width)
        {
        Array* out = new Array();
        u64 u = (u64)v;
        for (u32 i = (u32)0; i < width; i = i + (u32)1)
            {
            out.add((Object*)Number.with((u32)(u & (u64)$FF)));
            u = u >> (u64)8;
            }
        return out;
        }

    // ── locals: snapshot, restore, merge ─────────────────────────────────
    // A local is an SSA VALUE, not a slot, so control flow is entirely a
    // question of which value a name holds on each incoming edge. Every join
    // and every loop header is that question asked once per name.

    Map* snapshot(void)
        {
        Map* out = new Map();
        Array* ks = _locals.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            {
            String* k = (String*)ks.get(i);
            out.set((Hashable*)k, _locals.get((Hashable*)k));
            }
        return out;
        }

    void restore(Map* snap)
        {
        _locals = new Map();
        Array* ks = snap.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            {
            String* k = (String*)ks.get(i);
            _locals.set((Hashable*)k, snap.get((Hashable*)k));
            }
        }

    // Names in SORTED order. Both implementations sort, for the same reason:
    // the phi ORDER is printed, so it has to be a property of the program and
    // not of a hash table.
    // A sorted copy, by String.compare in n log n (#335; it was an insertion
    // sort). Equal names are the same bytes, so their order cannot show.
    Array* sortedNames(Array* names)
        {
        Array* out = new Array();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            out.add(names.get(i));
        out.sort();
        return out;
        }

    // b's index in the function's blocks. Each block remembers the index it
    // was last given (IRBlock.bix), checked before it is trusted; when it is
    // stale the blocks are numbered again (#335; this was a scan per call, and
    // the phi merges ask per name per edge).
    u32 blockIndex(IRBlock* b)
        {
        Array* bs = _fn.blocks();
        u32 n = bs.count();
        if (b != (IRBlock*)0)
            {
            u32 i = b.bix();
            if (i < n && (IRBlock*)bs.get(i) == b)
                return i;
            }
        // Last to first, so a block listed twice answers its first place.
        for (u32 k = n; k > 0; k = k - 1)
            ((IRBlock*)bs.get(k - 1)).setBix(k - 1);
        if (b != (IRBlock*)0)
            {
            u32 i = b.bix();
            if (i < n && (IRBlock*)bs.get(i) == b)
                return i;
            }
        return (u32)$FFFFFFFF;
        }

    IRBlock* addBlock(String* name)
        {
        IRBlock* b = new IRBlock(name);
        b.setBix(_fn.blocks().count());   // its index, for blockIndex
        _fn.addBlock(b);
        return b;
        }

    String* blockPrefix(void)
        {
        String* p = String.withCString("bb_");
        p.appendFormat("%ld", (i32)_fn.blocks().count());
        return p;
        }

    // Which locals a subtree ASSIGNS. A loop header needs a phi for each of
    // them before its body is lowered, because the body's value is not known
    // until afterwards.
    void collectAssigned(Node* n, Array* out)
        {
        if (n == 0)
            return;
        u16 k = n.kind();
        if (k == (u16)nkAssign && n.kidCount() > (u32)0 && n.kid((u32)0).kind() == (u16)nkIdent)
            {
            addUnique(out, n.kid((u32)0).name());
            }
        if ((k == (u16)nkPostfix || k == (u16)nkUnary) && n.kidCount() > (u32)0 && n.kid((u32)0).kind() == (u16)nkIdent && (isName(n.op(), "++") || isName(n.op(), "--")))
            {
            addUnique(out, n.kid((u32)0).name());
            }
        // A DECLARATION inside the body counts as an assignment: the name is
        // rebound every iteration, and if an outer scope already had one the
        // header needs a phi or the outer binding survives across the back
        // edge and the body reads the wrong value.
        if (k == (u16)nkVariableDecl)
            addUnique(out, n.name());
        for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
            collectAssigned(n.kid(i), out);
        }

    void addUnique(Array* out, String* name)
        {
        if (name == 0)
            return;
        for (u32 i = (u32)0; i < out.count(); i = i + (u32)1)
            if (((String*)out.get(i)).equals(name))
                return;
        out.add((Object*)name);
        }

    // Merge N predecessor snapshots into `join`.
    //
    // The two-way form below is this with two entries, so `if`/`else` keeps
    // byte-identical output. A `try` needs the general one: its join is reached
    // from the guarded block, from every catch arm, and from the
    // no-arm-matched edge — at least three predecessors, which is why it
    // merged NOTHING before (private:docs/bugs/052).
    //
    // `base` is the binding set BEFORE the region. Every edge descends from it,
    // so every name in `base` has a value on each edge — which is what makes an
    // N-way phi well-formed. A name introduced INSIDE the region is out of
    // scope after it and is dropped rather than merged.
    void mergeAtJoinN(IRBlock* join, Array* snaps, Array* blocks, Map* base)
        {
        if (snaps.count() != blocks.count() || snaps.count() == (u32)0)
            return;
        Map* merged = new Map();
        Array* bk = base.allKeys();
        for (u32 i = (u32)0; i < bk.count(); i = i + (u32)1)
            {
            String* nm = (String*)bk.get(i);
            merged.set((Hashable*)nm, base.get((Hashable*)nm));
            }
        // A map's keys are distinct already (#335: an addUnique pass over
        // them was quadratic).
        Array* names = sortedNames(bk);

        // Phi pairs follow each predecessor's index in the function — the
        // order the verifier walks predecessors in. Each predecessor's index
        // read once (#335); the blocks do not change while the names are
        // merged, so the order is found once for all of them. A stable
        // insertion sort on the keys gives the order the stable bubble sort
        // before it did.
        Array* order = new Array();
        Array* keys = new Array();
        for (u32 e = (u32)0; e < blocks.count(); e = e + (u32)1)
            {
            order.add((Object*)Number.withU32(e));
            keys.add((Object*)Number.withU32(blockIndex((IRBlock*)blocks.get(e))));
            }
        for (u32 a = (u32)1; a < order.count(); a = a + (u32)1)
            {
            u32 j = a;
            while (j > (u32)0 && ((Number*)keys.get(j - (u32)1)).asU32() > ((Number*)keys.get(j)).asU32())
                {
                Object* to = order.get(j - (u32)1);
                order.set(j - (u32)1, order.get(j));
                order.set(j, to);
                Object* tk = keys.get(j - (u32)1);
                keys.set(j - (u32)1, keys.get(j));
                keys.set(j, tk);
                j = j - (u32)1;
                }
            }

        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* name = (String*)names.get(i);
            IRValue* first = (IRValue*)0;
            bool allSame = true;
            bool anyMissing = false;
            Array* perEdge = new Array();
            for (u32 e = (u32)0; e < snaps.count(); e = e + (u32)1)
                {
                Map* sn = (Map*)snaps.get(e);
                IRValue* v = (IRValue*)sn.get((Hashable*)name);
                if (v == (IRValue*)0)
                    v = (IRValue*)base.get((Hashable*)name);
                if (v == (IRValue*)0)
                    {
                    anyMissing = true;
                    e = snaps.count();
                    continue;
                    }
                perEdge.add((Object*)v);
                if (first == (IRValue*)0)
                    first = v;
                else if (v != first)
                    allSame = false;
                }
            if (anyMissing)
                continue;
            if (allSame)
                {
                // Every edge brings the same value, which need not be base's:
                // a `try` whose catch arms all return reaches its join from
                // the guarded block alone, with what the body assigned.
                merged.set((Hashable*)name, (Object*)first);
                continue;
                }

            IRInsn* phi = IRInsn.with(String.withCString("Phi"));
            IRValue* res = new IRValue(first.ty());
            phi.setRes(res);
            for (u32 o = (u32)0; o < order.count(); o = o + (u32)1)
                {
                u32 idx = ((Number*)order.get(o)).asU32();
                phi.add(IROperand.block((IRBlock*)blocks.get(idx)));
                phi.add(IROperand.useVal((IRValue*)perEdge.get(idx)));
                }
            join.addPhi(phi);
            merged.set((Hashable*)name, (Object*)res);
            }
        _locals = merged;
        }

    // The two arms of an `if` meet here. A name both sides agree on needs no
    // phi; one they disagree on gets a phi whose pairs are ordered by the
    // predecessor's index in the function, which is the order the verifier
    // walks predecessors in.
    void mergeAtJoin(IRBlock* join, Map* snapA, IRBlock* blockA,
                     Map* snapB, IRBlock* blockB, Map* base)
        {
        // Only the names bound BEFORE the region — what mergeAtJoinN already
        // does. Walking the union of both arms' names merged a local declared
        // inside an arm, out of scope at the join: two sibling-scope `bits`
        // (u64 and u32) became one dead phi of the wrong type and wasm32
        // refused the module (private:docs/bugs/132). Mirrors the reference.
        // A map's keys are distinct already (#335).
        Array* names = sortedNames(base.allKeys());
        bool aFirst = blockIndex(blockA) <= blockIndex(blockB);
        Map* merged = new Map();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* name = (String*)names.get(i);
            IRValue* vA = (IRValue*)snapA.get((Hashable*)name);
            if (vA == (IRValue*)0)
                vA = (IRValue*)base.get((Hashable*)name);
            IRValue* vB = (IRValue*)snapB.get((Hashable*)name);
            if (vB == (IRValue*)0)
                vB = (IRValue*)base.get((Hashable*)name);
            if (vA == vB)
                {
                if (vA != 0)
                    merged.set((Hashable*)name, (Object*)vA);
                continue;
                }
            if (vA == 0 || vB == 0)
                {
                merged.set((Hashable*)name, (Object*)(vA == 0 ? vB : vA));
                continue;
                }
            IRInsn* phi = IRInsn.with(String.withCString("Phi"));
            IRValue* res = new IRValue(vA.ty());
            phi.setRes(res);
            phi.add(IROperand.block(aFirst ? blockA : blockB));
            phi.add(IROperand.useVal(aFirst ? vA : vB));
            phi.add(IROperand.block(aFirst ? blockB : blockA));
            phi.add(IROperand.useVal(aFirst ? vB : vA));
            join.addPhi(phi);
            merged.set((Hashable*)name, (Object*)res);
            }
        _locals = merged;
        }

    // The truth of a `^` is its RECEIVER, not the pair and not the code word.
    // Every case falls out of that one choice: bound-and-alive is the object,
    // a dead target is a weak-zeroed 0, an unimplemented `optional` is a
    // forced 0, and a widened plain function is a `.text` address that never
    // dies. Testing CODE would have made the runtime zero TWO words for a `^`
    // and one for a `weak:T@`, which needs a kind tag on every side-table node.
    // A value whose IR type is a LAYOUT — `Agg(N)`. Its own function, not an
    // inline `hasPrefix`, because building the literal costs a frame slot at
    // every call site and `lowerUnary` is already within 100 bytes of the
    // 16 KB arm64 frame budget: inlining it there took the function over.
    bool isAggIr(String* t)
        {
        return IRType.isAgg(t);
        }

    IRValue* lowerCondition(Node* e)
        {
        IRValue* v = lowerExpr(e);
        if (_failed || v == 0)
            return v;
        // A float is true when it is not 0.0. Handed to the branch as it is, a
        // back end tests its bits: -0.0 read as true, and arm64 tested a
        // double's low 32 bits, so 0.5 read as false (bug 293).
        if (isFloatIr(v.ty()))
            return truthTest(v);
        // A 16-bit float likewise: -0.0 is false, so not its bits as they stand.
        if (e.ty() != 0 && Types.isPack(stripQual(e.ty())) && Lower.isPackValue(v, stripQual(e.ty())))
            return coercePack(v, stripQual(e.ty()), String.withCString("bool"));
        if (e.ty() == 0 || !isBoundSig(stripQual(e.ty())))
            return v;
        // The AST type is not enough on its own. Sema types a comparison as the
        // WIDENING OF ITS OPERANDS, not as bool — so `f == (Sink^)0` is itself
        // typed `^`, and this extracted a field from the Bool the comparison
        // had already produced. The result was garbage, which is why `==` and
        // `!=` were BOTH true on win64 (XG bug 022); arm64 tolerated the
        // malformed instruction and answered correctly, which is exactly what
        // made it look like a back-end bug. Extract only from a real aggregate.
        if (!isAggIr(v.ty()))
            return v;
        Array* eops = new Array();
        eops.add((Object*)IROperand.useVal(v));
        eops.add((Object*)IROperand.immI((i32)0, String.withCString("U16")));
        return emit(String.withCString("AggExtract"),
                    ptrTo(String.withCString("Void")), eops);
        }

    void lowerIf(Node* n)
        {
        IRValue* cond = lowerCondition(n.kid((u32)0));
        if (_failed)
            return;
        // The CONDITION is a full expression of its own, so whatever owned
        // temporaries it produced are released here — before the branch, while
        // control is still straight-line and they are certainly live.
        flushOwnedTemps();
        bool hasElse = n.kidCount() > (u32)2;

        String* prefix = blockPrefix();
        String* thenName = String.withString(prefix);
        thenName.appendCString("_then");
        IRBlock* thenB = addBlock(thenName);
        IRBlock* elseB = (IRBlock*)0;
        if (hasElse)
            {
            String* elseName = String.withString(prefix);
            elseName.appendCString("_else");
            elseB = addBlock(elseName);
            }
        String* joinName = String.withString(prefix);
        joinName.appendCString("_join");
        IRBlock* joinB = addBlock(joinName);

        IRBlock* predBlock = _blk;
        Map* entrySnap = snapshot();

        IRInsn* br = IRInsn.with(String.withCString("CondBranch"));
        br.add(IROperand.useVal(cond));
        br.add(IROperand.block(thenB));
        br.add(IROperand.block(hasElse ? elseB : joinB));
        _blk.setTerm(br);

        _blk = thenB;
        restore(entrySnap);
        _condDepth = _condDepth + (u32)1;
        lowerStmt(n.kid((u32)1));
        _condDepth = _condDepth - (u32)1;
        if (_failed)
            return;
        IRBlock* thenExit = _blk;
        Map* thenSnap = (Map*)0;
        if (thenExit.term() == 0)
            {
            thenSnap = snapshot();
            IRInsn* b = IRInsn.with(String.withCString("Branch"));
            b.add(IROperand.block(joinB));
            thenExit.setTerm(b);
            }

        Map* elseSnap = (Map*)0;
        IRBlock* elseExit = (IRBlock*)0;
        if (hasElse)
            {
            _blk = elseB;
            restore(entrySnap);
            _condDepth = _condDepth + (u32)1;
            lowerStmt(n.kid((u32)2));
            _condDepth = _condDepth - (u32)1;
            if (_failed)
                return;
            elseExit = _blk;
            if (elseExit.term() == 0)
                {
                elseSnap = snapshot();
                IRInsn* b = IRInsn.with(String.withCString("Branch"));
                b.add(IROperand.block(joinB));
                elseExit.setTerm(b);
                }
            }
        else
            {
            // No else: the fall-through edge into the join carries the entry
            // snapshot, because nothing on that side ran.
            elseSnap = entrySnap;
            elseExit = predBlock;
            }

        _blk = joinB;
        if (thenSnap != 0 && elseSnap != 0)
            mergeAtJoin(joinB, thenSnap, thenExit, elseSnap, elseExit, entrySnap);
        else if (thenSnap != 0)
            restore(thenSnap);
        else if (elseSnap != 0)
            restore(elseSnap);
        else
            {
            // Both arms diverged, so nothing branches here. The block SAYS it
            // is unreachable rather than being dropped — removing it orphans
            // the current block and an enclosing `if` then reports the orphan
            // as a live exit.
            joinB.setTerm(IRInsn.with(String.withCString("Unreachable")));
            }
        }

    void lowerLoop(Node* n, bool isFor)
        {
        Node* initClause = (Node*)0;
        Node* condClause = (Node*)0;
        Node* stepClause = (Node*)0;
        Node* body = (Node*)0;
        if (isFor)
            {
            if (n.kid((u32)0).kidCount() > (u32)0)
                initClause = n.kid((u32)0).kid((u32)0);
            if (n.kid((u32)1).kidCount() > (u32)0)
                condClause = n.kid((u32)1).kid((u32)0);
            if (n.kid((u32)2).kidCount() > (u32)0)
                stepClause = n.kid((u32)2).kid((u32)0);
            body = n.kid((u32)3);
            // The statement's own scope frame, pushed BEFORE the init so the
            // init variable scopes to the loop (it may shadow an outer local
            // — finding #16) and a strong init local releases at the exit.
            pushArcScope();
            if (initClause != 0)
                {
                if (initClause.kind() == (u16)nkVariableDecl)
                    lowerStmt(initClause);
                else
                    lowerExpr(initClause);
                if (_failed)
                    {
                    popArcScope();
                    return;
                    }
                }
            }
        else
            {
            condClause = n.kid((u32)0);
            body = n.kid((u32)1);
            }

        String* prefix = blockPrefix();
        String* hn = String.withString(prefix);
        hn.appendCString(isFor ? "_for_header" : "_header");
        String* bn = String.withString(prefix);
        bn.appendCString(isFor ? "_for_body" : "_body");
        String* xn = String.withString(prefix);
        xn.appendCString(isFor ? "_for_exit" : "_exit");
        IRBlock* header = addBlock(hn);
        IRBlock* bodyB = addBlock(bn);
        IRBlock* exitB = addBlock(xn);
        // `for (...) : unroll` — record the HEADER so the IR unroller can raise
        // its budgets for this loop. The annotation was parsed and read by
        // nothing: it was a hook for the AST optimiser, and when that was
        // removed in phase-323 nobody reconnected it to the IR unroller that
        // replaced it. Only the C-style form carries it; `for … in` has no
        // annotation syntax, which is why this sits under isFor's blocks.
        if (isFor && n.hasFlag((u32)NF_UNROLL))
            _fn.addUnrollHeader(hn);
        // `: serial`: no pass may make the loop parallel (#727).
        if (isFor && n.hasSrc(SRC_SERIAL))
            _fn.addSerialHeader(hn);
        // `:goal(speed)` on this loop or one around it (a par block's
        // included), for a while loop as for a for loop (the reference
        // explains).
        if (_loopGoal == (u32)1)
            _fn.addSpeedHeader(hn);
        else if (_loopGoal == (u32)2)
            _fn.addAccuracyHeader(hn);

        IRBlock* preheader = _blk;
        Map* preSnap = snapshot();
        IRInsn* toHeader = IRInsn.with(String.withCString("Branch"));
        toHeader.add(IROperand.block(header));
        preheader.setTerm(toHeader);

        Array* assigned = new Array();
        collectAssigned(body, assigned);
        if (stepClause != 0)
            collectAssigned(stepClause, assigned);
        // Scan the CONDITION too: a side-effecting condition (`while (n-- > 0)`)
        // modifies a local that must be loop-carried, else it keeps its entry
        // value and the loop never terminates (bug 02). collectAssigned recurses
        // into the condition tree, so the postfix inside the compare is found.
        if (condClause != 0)
            collectAssigned(condClause, assigned);
        assigned = sortedNames(assigned);

        Array* phiNames = new Array();
        Array* phiInsns = new Array();
        Map* headerLocals = snapshot();
        seedHeaderPhis(assigned, preSnap, header, preheader, bodyB,
                       phiNames, phiInsns, headerLocals);

        _blk = header;
        restore(headerLocals);
        if (condClause != 0)
            {
            IRValue* cond = lowerCondition(condClause);
            if (_failed)
                {
                if (isFor)
                    popArcScope();
                return;
                }
            // A loop's CONDITION is a full expression, re-evaluated every
            // iteration, so whatever it owns is released each time round —
            // not accumulated until the loop exits.
            flushOwnedTemps();
            IRInsn* cb = IRInsn.with(String.withCString("CondBranch"));
            cb.add(IROperand.useVal(cond));
            cb.add(IROperand.block(bodyB));
            cb.add(IROperand.block(exitB));
            _blk.setTerm(cb);
            }
        else
            {
            IRInsn* b = IRInsn.with(String.withCString("Branch"));
            b.add(IROperand.block(bodyB));
            _blk.setTerm(b);
            }
        // The condition is lowered with _locals aliasing headerLocals in the
        // reference; a side-effecting condition (`while (n-- > 0)`) rebinds a
        // loop-carried local there, and the body must start from — and the back
        // edge must carry — that post-condition value, or the variable never
        // advances and the loop runs forever (bug 02). restore() copies rather
        // than aliases, so fold the post-condition bindings back into
        // headerLocals explicitly.
        headerLocals = snapshot();
        IRBlock* condExit = _blk;

        pushLoop(header, exitB, stepClause);
        _blk = bodyB;
        restore(headerLocals);
        _condDepth = _condDepth + (u32)1;
        lowerStmt(body);
        _condDepth = _condDepth - (u32)1;
        if (_failed)
            {
            popLoop();
            if (isFor)
                popArcScope();
            return;
            }
        if (_blk.term() == 0 && stepClause != 0)
            {
            lowerExpr(stepClause);
            if (_failed)
                {
                popLoop();
                if (isFor)
                    popArcScope();
                return;
                }
            }
        IRBlock* bodyExit = _blk;
        bool fellThrough = bodyExit.term() == 0;
        if (fellThrough)
            {
            IRInsn* b = IRInsn.with(String.withCString("Branch"));
            b.add(IROperand.block(header));
            bodyExit.setTerm(b);
            }

        rebuildHeaderPhis(phiNames, phiInsns, preSnap, preheader, bodyExit, fellThrough);

        Array* brkBlocks = (Array*)_loopBreakBlocks.get(_loopBreakBlocks.count() - (u32)1);
        Array* brkLocals = (Array*)_loopBreakLocals.get(_loopBreakLocals.count() - (u32)1);
        popLoop();

        _blk = exitB;
        bindLoopExit(exitB, condExit, condClause != 0, headerLocals, brkBlocks, brkLocals);
        if (isFor)
            {
            // Close the statement's scope: releases an init-declared strong
            // local here in the exit block (fall-out and breaks both land
            // here), and restores any binding the init shadowed.
            releaseTopScope();
            popArcScope();
            }
        }

    // `for (T v in arr)` over a fixed array. The count is known at compile
    // time, so this is an ordinary counted loop: an index phi, a bounds test,
    // and a load of the element at the top of the body.
    //
    // The base address is re-formed INSIDE the body rather than hoisted. That
    // keeps the array's own value live across whatever the body calls, which
    // is what lets a caller-save backend preserve the slot correctly.
    //
    // Any other collection — a slice, a heap pointer, a class that enumerates
    // itself — is SKIPPED, emitting nothing and letting the rest of the
    // function lower. That is what the original does with the shapes it does
    // not handle, and a port that stopped instead would disagree with it
    // about every function containing one.
    void lowerForIn(Node* n)
        {
        // The statement's own scope frame (the reference's wrapper): the loop
        // VARIABLE scopes to the loop — it may shadow an outer local (finding
        // #16) — and the retained Enumerable subject enrols here so it is
        // released at loop exit. A wrapper because the body soft-skips through
        // a dozen early returns, every one of which must still pop the frame.
        if (_failed)
            return;
        pushArcScope();
        Node* lv = n.kid((u32)0);
        saveShadow(lv.name());
        lowerForInInner(n);
        if (!_failed)
            releaseTopScope();
        popArcScope();
        }

    void lowerForInInner(Node* n)
        {
        Node* loopVar = n.kid((u32)0);
        Node* coll = n.kid((u32)1);
        if (loopVar.ty() == 0)
            return;
        // A class that ENUMERATES ITSELF answers two questions at run time —
        // how many, and which one — so the loop asks it, through its own
        // vtable. The counter is as wide as the count it reports: a 32-bit
        // library says u32, and assuming u16 would stop enumerating at 65536
        // without a word of complaint.
        ClassInfo* ci = classFor(pointeeOf(coll.ty()));
        if (ci != 0)
            {
            emitEnumerableForIn(loopVar, coll, n.kid((u32)2), ci);
            return;
            }
        // `for (v in arr[lo..hi])` — the same counted loop over a WINDOW,
        // over a fixed array or a heap allocation alike.
        if (coll.kind() == (u16)nkSlice)
            {
            emitSliceForIn(loopVar, coll, n.kid((u32)2));
            return;
            }
        // `for (v in buf)` where `buf = new T[N]`. A heap pointer carries no
        // length in its TYPE, so the count comes from the allocation that bound
        // the name — the same map the slice form already consults. Without this
        // the loop was dropped in silence: not lowered, not diagnosed, just
        // absent from the IR.
        if (coll.kind() == (u16)nkIdent && !isArrayLike(coll.ty()))
            {
            Object* hl = _heapArrayLen.get((Hashable*)coll.name());
            if (hl != 0)
                {
                String* eIr = irType(loopVar.ty());
                if (_failed)
                    return;
                IRValue* saved = _sliceLow;
                _sliceLow = (IRValue*)0;
                emitForInLoop(loopVar, n.kid((u32)2),
                              countConst(((Number*)hl).asU32()), countConst((u32)0),
                              countTyLower(),
                              (IRValue*)0, (ClassInfo*)0, (u32)0, coll);
                _sliceLow = saved;
                return;
                }
            // Runtime-sized heap pointer: the count comes from the allocation
            // header via `_xtc_count`, same rule as `.length` (private:docs/bugs/045).
            // The CLASS case belongs to the Enumerable dispatch, not here.
            if (Types.isF4Ref(stripQual(coll.ty())) && _cntW < (u32)8)
                {
                errorAtNode(String.withCString("the length of an f4[] is known here only where 'new f4[n]' gives it a constant: on this target its heap block counts bytes, not elements; keep the count beside the array"), coll);
                return;
                }
            if (Types.isPointer(coll.ty()) && classFor(pointeeOf(coll.ty())) == 0 && _ptrW >= (u32)4)
                {
                IRValue* hv = lowerExpr(coll);
                if (_failed)
                    return;
                IRValue* cnt = heapCount(hv);
                IRValue* saved = _sliceLow;
                _sliceLow = (IRValue*)0;
                emitForInLoop(loopVar, n.kid((u32)2), cnt, countConst((u32)0),
                              countTyLower(),
                              (IRValue*)0, (ClassInfo*)0, (u32)0, coll);
                _sliceLow = saved;
                return;
                }
            }
        if (coll.kind() != (u16)nkIdent || !isArrayLike(coll.ty()))
            return;
        String* elemIr = irType(loopVar.ty());
        if (_failed)
            return;
        emitCountedForIn(loopVar, coll, n.kid((u32)2), elemIr);
        }

    void emitSliceForIn(Node* loopVar, Node* slice, Node* body)
        {
        Node* coll = slice.kid((u32)0);
        // The slice's bounds are element INDICES, so they carry the count width
        // — the moment `.length` grew past u16 a `a[0..a.length]` slice built
        // a Sub with mismatched operands. Bug 234.
        String* u16T = countTyLower();
        // A missing bound is ABSENT, not null, so `a[..hi]` carries its one
        // bound in the same place `a[lo..]` carries its one — and only the
        // flag says which end it is.
        bool openLow = slice.hasFlag((u32)NF_RANGE_HI);
        Node* loN = (Node*)0;
        Node* hiN = (Node*)0;
        if (slice.kidCount() > (u32)2)
            {
            loN = slice.kid((u32)1);
            hiN = slice.kid((u32)2);
            }
        else if (slice.kidCount() > (u32)1)
            {
            if (openLow)
                hiN = slice.kid((u32)1);
            else
                loN = slice.kid((u32)1);
            }
        IRValue* lo = (IRValue*)0;
        if (loN != 0)
            {
            lo = coerce(lowerExpr(loN), loN.ty(), u16T);
            if (_failed)
                return;
            }
        else
            {
            // At the count width, as a given bound is (bug 541).
            lo = countConst((u32)0);
            }
        IRValue* hi = (IRValue*)0;
        if (hiN != 0)
            {
            hi = coerce(lowerExpr(hiN), hiN.ty(), u16T);
            if (_failed)
                return;
            }
        else
            {
            // An open END runs to the array's own length — which for a HEAP
            // allocation is the N the binding was made with, remembered where
            // `T@ p = new T[N]` was lowered.
            String* dt = declaredTypeOf(coll);
            u32 n = arrayCount(dt);
            if (n == (u32)0 && coll.kind() == (u16)nkIdent)
                {
                Object* hl = _heapArrayLen.get((Hashable*)coll.name());
                if (hl != 0)
                    n = ((Number*)hl).asU32();
                }
            hi = countConst(n);
            }
        // `..` stops before its upper bound; `...` includes it, so the bound
        // moves up one BEFORE the subtraction rather than the count moving up
        // one after it.
        if (slice.hasFlag((u32)NF_INCLUSIVE))
            {
            Array* oo = new Array();
            oo.add((Object*)IROperand.useVal(hi));
            oo.add((Object*)IROperand.useVal(countConst((u32)1)));
            hi = emit(String.withCString("Add"), countTy(), oo);
            }
        Array* so = new Array();
        so.add((Object*)IROperand.useVal(hi));
        so.add((Object*)IROperand.useVal(lo));
        IRValue* count = emit(String.withCString("Sub"), countTy(), so);
        IRValue* saved = _sliceLow;
        _sliceLow = lo;
        emitForInLoop(loopVar, body, count, countConst((u32)0), u16T,
                      (IRValue*)0, (ClassInfo*)0, (u32)0, coll);
        _sliceLow = saved;
        }

    void emitEnumerableForIn(Node* loopVar, Node* coll, Node* body, ClassInfo* ci)
        {
        Node* lenM = methodNamed(ci.decl(), String.withCString("enumLength"));
        Node* atM = methodNamed(ci.decl(), String.withCString("enumAt"));
        Object* lenSlot = ci.methodSlot().get((Hashable*)String.withCString("enumLength"));
        Object* atSlot = ci.methodSlot().get((Hashable*)String.withCString("enumAt"));
        if (lenM == 0 || atM == 0 || lenSlot == 0 || atSlot == 0)
            return;
        String* idxTy = firstReturn(lenM.op());

        // The temps the subject's own evaluation leaves (an argument's) end
        // with it: released once, below, before the loop. Left pending, the
        // body's flush released them every iteration (an over-release). As
        // the reference.
        u32 subjTempMark = _ownedTemps == 0 ? (u32)0 : _ownedTemps.count();
        IRValue* recv = lowerExpr(coll);
        if (_failed)
            return;
        _vtSite = coll;
        IRValue* count = emitDispatch(recv, ((Number*)lenSlot).asU32(), new Array(), idxTy);
        // A CALL as the subject hands back a +1 owned temp (private:docs/bugs/057).
        // This port used to leave it in _ownedTemps, and emitForInLoop's
        // in-body flush then released it EVERY ITERATION — an over-release
        // where the original merely leaked. Adopt it as the original now
        // does: consume the temp and bind a hidden strong local, so the
        // enclosing scope's teardown releases it once, an early `return`
        // releases it with the other enrolled locals, and the body flush is
        // left with its real job of releasing the element. An identifier
        // subject is borrowed and never in _ownedTemps.
        if (isOwnedTemp(recv))
            {
            consumeOwnedTemp(recv);
            String* subjName = String.withCString("__forin_subj_");
            subjName.append(String.withU32(_fn.blocks().count()));
            noteStrongLocal(subjName);
            _locals.set((Hashable*)subjName, (Object*)recv);
            }
        releaseOwnedTempsSince(subjTempMark);
        Array* zops = new Array();
        zops.add((Object*)IROperand.immI((i32)0, irType(idxTy)));
        IRValue* zero = emit(String.withCString("Const"), irType(idxTy), zops);
        emitForInLoop(loopVar, body, count, zero, idxTy, recv, ci,
                      ((Number*)atSlot).asU32(), coll);
        }

    String* declaredTypeOf(Node* e)
        {
        if (e.kind() == (u16)nkIdent)
            {
            Object* p = _pinAst.get((Hashable*)e.name());
            if (p != 0)
                return (String*)p;
            Object* l = _localTypes.get((Hashable*)e.name());
            if (l != 0)
                return (String*)l;
            Object* g = _globals.get((Hashable*)e.name());
            if (g != 0)
                return (String*)g;
            }
        return e.ty();
        }

    void emitCountedForIn(Node* loopVar, Node* coll, Node* body, String* elemIr)
        {
        IRValue* saved = _sliceLow;
        _sliceLow = (IRValue*)0;
        // The DECLARED type, not the mention's: `u8 a[] = { … }` is sized by
        // its initialiser, and only the declaration knows the number.
        IRValue* count = countConst(arrayCount(declaredTypeOf(coll)));
        IRValue* zero = countConst((u32)0);
        emitForInLoop(loopVar, body, count, zero, countTyLower(),
                      (IRValue*)0, (ClassInfo*)0, (u32)0, coll);
        _sliceLow = saved;
        }

    void emitForInLoop(Node* loopVar, Node* body, IRValue* count, IRValue* zero,
                       String* idxTy, IRValue* recv, ClassInfo* ci, u32 atSlot,
                       Node* coll)
        {
        String* prefix = blockPrefix();
        String* hn = String.withString(prefix);
        hn.appendCString("_forin_header");
        String* bn = String.withString(prefix);
        bn.appendCString("_forin_body");
        String* xn = String.withString(prefix);
        xn.appendCString("_forin_exit");
        IRBlock* header = addBlock(hn);
        if (_loopGoal == (u32)1)
            _fn.addSpeedHeader(hn);
        else if (_loopGoal == (u32)2)
            _fn.addAccuracyHeader(hn);
        IRBlock* bodyB = addBlock(bn);
        IRBlock* exitB = addBlock(xn);

        IRBlock* preheader = _blk;
        Map* preSnap = snapshot();
        IRInsn* toHeader = IRInsn.with(String.withCString("Branch"));
        toHeader.add(IROperand.block(header));
        preheader.setTerm(toHeader);

        // The INDEX phi comes first — it is the loop's own state — and the
        // names the body assigns follow it in sorted order.
        IRInsn* idxPhi = IRInsn.with(String.withCString("Phi"));
        IRValue* idx = new IRValue(irType(idxTy));
        idxPhi.setRes(idx);
        idxPhi.add(IROperand.block(preheader));
        idxPhi.add(IROperand.useVal(zero));
        idxPhi.add(IROperand.block(bodyB));
        idxPhi.add(IROperand.useVal(zero));
        header.addPhi(idxPhi);

        Array* assigned = new Array();
        collectAssigned(body, assigned);
        assigned = sortedNames(assigned);
        Array* phiNames = new Array();
        Array* phiInsns = new Array();
        Map* headerLocals = snapshot();
        seedHeaderPhis(assigned, preSnap, header, preheader, bodyB,
                       phiNames, phiInsns, headerLocals);

        _blk = header;
        restore(headerLocals);
        IRInsn* cmp = IRInsn.with(String.withCString("ICmp"));
        cmp.setRes(new IRValue(String.withCString("Bool")));
        cmp.setPred(String.withCString("ULT"));
        cmp.add(IROperand.useVal(idx));
        cmp.add(IROperand.useVal(count));
        _blk.add(cmp);
        IRInsn* cb = IRInsn.with(String.withCString("CondBranch"));
        cb.add(IROperand.useVal(cmp.res()));
        cb.add(IROperand.block(bodyB));
        cb.add(IROperand.block(exitB));
        _blk.setTerm(cb);
        IRBlock* condExit = _blk;

        pushLoop(header, exitB, (Node*)0);
        _loopIdx.set(_loopIdx.count() - (u32)1, (Object*)idx);
        _blk = bodyB;
        restore(headerLocals);
        if (ci != 0)
            {
            Array* ea = new Array();
            ea.add((Object*)idx);
            _vtSite = coll;
            // The element's +1 is released straight away (the loop variable is
            // borrowed), so under -fcheck-freed it needs no slot: as the
            // reference, which releases it without making it pending.
            bool keepNoSlot = _cfNoSlot;
            _cfNoSlot = true;
            IRValue* e = emitDispatch(recv, atSlot, ea, loopVar.ty());
            _cfNoSlot = keepNoSlot;
            _locals.set((Hashable*)loopVar.name(), (Object*)e);
            _localTypes.set((Hashable*)loopVar.name(), (Object*)loopVar.ty());
            flushOwnedTemps();
            }
        else
            {
            // A SLICE starts part-way in, so the element index is the loop's
            // own counter plus the slice's lower bound. The counter still
            // starts at zero: the count is what shrank, not where it began.
            bindLoopElement(loopVar, coll, idx, irType(loopVar.ty()));
            }
        if (_failed)
            {
            popLoop();
            return;
            }
        lowerStmt(body);
        if (_failed)
            {
            popLoop();
            return;
            }

        Array* contIdx = (Array*)_loopIdxNext.get(_loopIdxNext.count() - (u32)1);
        Array* contBlk = (Array*)_loopContBlocks.get(_loopContBlocks.count() - (u32)1);
        closeCountedForIn(idxPhi, idx, zero, header, preheader, exitB, condExit,
                          phiNames, phiInsns, preSnap, headerLocals, contIdx, contBlk);
        }

    // Step the index, patch both sets of phis, and bind the exit.
    void closeCountedForIn(IRInsn* idxPhi, IRValue* idx, IRValue* zero,
                           IRBlock* header, IRBlock* preheader, IRBlock* exitB,
                           IRBlock* condExit, Array* phiNames, Array* phiInsns,
                           Map* preSnap, Map* headerLocals,
                           Array* contIdx, Array* contBlk)
        {
        IRValue* next = idx;
        bool fellThrough = _blk.term() == (IRInsn*)0;
        if (fellThrough)
            {
            Array* oo = new Array();
            oo.add((Object*)IROperand.immI((i32)1, idx.ty()));
            IRValue* one = emit(String.withCString("Const"), idx.ty(), oo);
            Array* aops = new Array();
            aops.add((Object*)IROperand.useVal(idx));
            aops.add((Object*)IROperand.useVal(one));
            next = emit(String.withCString("Add"), idx.ty(), aops);
            IRInsn* back = IRInsn.with(String.withCString("Branch"));
            back.add(IROperand.block(header));
            _blk.setTerm(back);
            }
        IRBlock* bodyExit = _blk;
        Array* ib = new Array();
        Array* iv = new Array();
        ib.add((Object*)preheader);
        iv.add((Object*)zero);
        if (fellThrough)
            {
            ib.add((Object*)bodyExit);
            iv.add((Object*)next);
            }
        for (u32 c = (u32)0; c < contIdx.count() && c < contBlk.count(); c = c + (u32)1)
            {
            ib.add(contBlk.get(c));
            iv.add(contIdx.get(c));
            }
        sortEdgesByBlock(ib, iv);
        rebuildPhi(idxPhi, ib, iv);
        rebuildHeaderPhis(phiNames, phiInsns, preSnap, preheader, bodyExit, fellThrough);

        Array* brkBlocks = (Array*)_loopBreakBlocks.get(_loopBreakBlocks.count() - (u32)1);
        Array* brkLocals = (Array*)_loopBreakLocals.get(_loopBreakLocals.count() - (u32)1);
        popLoop();
        _blk = exitB;
        bindLoopExit(exitB, condExit, true, headerLocals, brkBlocks, brkLocals);
        }

    // The base address is re-formed INSIDE the body rather than hoisted, which
    // keeps the array's own value live across whatever the body calls — what
    // lets a caller-save backend preserve the slot correctly.
    // A SLICE starts part-way in, so the element index is the loop's own
    // counter plus the slice's lower bound. The counter still starts at zero:
    // the count is what shrank, not where it began.
    IRValue* sliceIndex(IRValue* idx)
        {
        if (_sliceLow == 0)
            return idx;
        Array* ao = new Array();
        ao.add((Object*)IROperand.useVal(idx));
        ao.add((Object*)IROperand.useVal(_sliceLow));
        return emit(String.withCString("Add"), countTy(), ao);
        }

    void bindLoopElement(Node* loopVar, Node* coll, IRValue* rawIdx, String* elemIr)
        {
        String* elemPtr = ptrTo(elemIr);
        // The BASE first, then the slice offset: the address is formed the way
        // any element access forms it, and the offset is part of the index.
        // A HEAP pointer is already the address — decaying it would take the
        // address of the SLOT holding the pointer instead, and index off that.
        // Same distinction every subscript makes.
        IRValue* base = isArrayLike(coll.ty())
                            ? decayArrayBase(coll, elemPtr)
                            : lowerExpr(coll);
        if (_failed)
            return;
        IRValue* idx = sliceIndex(rawIdx);
        IRValue* ea = (IRValue*)0;
        if (Types.isF4Array(coll.ty()) || Types.isF4Ref(stripQual(coll.ty())))
            ea = f4ElementAddr(base, idx, elemPtr);
        else
            {
            Array* eops = new Array();
            eops.add((Object*)IROperand.useVal(base));
            eops.add((Object*)IROperand.useVal(idx));
            ea = emit(String.withCString("ElementAddr"), elemPtr, eops);
            }
        _locals.set((Hashable*)loopVar.name(), (Object*)loadThrough(ea, loopVar.ty()));
        _localTypes.set((Hashable*)loopVar.name(), (Object*)loopVar.ty());
        }

    // A phi per name the body assigns, placed BEFORE the body is lowered —
    // the header has to be able to name the loop-carried value while the body
    // that produces it is still being read. The back edge starts as a
    // placeholder and is patched once the body's value is known.
    void seedHeaderPhis(Array* assigned, Map* preSnap, IRBlock* header,
                        IRBlock* preheader, IRBlock* bodyB,
                        Array* phiNames, Array* phiInsns, Map* headerLocals)
        {
        for (u32 i = (u32)0; i < assigned.count(); i = i + (u32)1)
            {
            String* name = (String*)assigned.get(i);
            IRValue* entryVal = (IRValue*)preSnap.get((Hashable*)name);
            if (entryVal == 0)
                continue;
            IRInsn* phi = IRInsn.with(String.withCString("Phi"));
            IRValue* res = new IRValue(entryVal.ty());
            phi.setRes(res);
            phi.add(IROperand.block(preheader));
            phi.add(IROperand.useVal(entryVal));
            phi.add(IROperand.block(bodyB));
            phi.add(IROperand.useVal(entryVal));
            header.addPhi(phi);
            phiNames.add((Object*)name);
            phiInsns.add((Object*)phi);
            headerLocals.set((Hashable*)name, (Object*)res);
            }
        }

    // A header phi's operands are not knowable until the body has been
    // lowered: one edge from the preheader, one from the fall-through back
    // edge if the body reaches it, and one per `continue`. Ordered by block
    // index, which is the order the verifier walks predecessors in.
    void rebuildHeaderPhis(Array* phiNames, Array* phiInsns, Map* preSnap,
                           IRBlock* preheader, IRBlock* bodyExit, bool fellThrough)
        {
        Array* contBlocks = (Array*)_loopContBlocks.get(_loopContBlocks.count() - (u32)1);
        Array* contLocals = (Array*)_loopContLocals.get(_loopContLocals.count() - (u32)1);
        for (u32 i = (u32)0; i < phiNames.count(); i = i + (u32)1)
            {
            String* name = (String*)phiNames.get(i);
            IRInsn* phi = (IRInsn*)phiInsns.get(i);
            IRValue* entryVal = (IRValue*)preSnap.get((Hashable*)name);
            Array* blks = new Array();
            Array* vals = new Array();
            blks.add((Object*)preheader);
            vals.add((Object*)entryVal);
            if (fellThrough)
                {
                Object* v = _locals.get((Hashable*)name);
                blks.add((Object*)bodyExit);
                vals.add((Object*)(v == 0 ? (Object*)entryVal : v));
                }
            for (u32 c = (u32)0; c < contBlocks.count(); c = c + (u32)1)
                {
                Map* cl = (Map*)contLocals.get(c);
                Object* v = cl.get((Hashable*)name);
                blks.add(contBlocks.get(c));
                vals.add((Object*)(v == 0 ? (Object*)entryVal : v));
                }
            sortEdgesByBlock(blks, vals);
            rebuildPhi(phi, blks, vals);
            }
        }

    // The exit's locals come from the header, unless a `break` disagreed —
    // then the exit needs a phi of its own.
    void bindLoopExit(IRBlock* exitB, IRBlock* condExit, bool headerReachesExit,
                      Map* headerLocals, Array* brkBlocks, Array* brkLocals)
        {
        restore(headerLocals);
        if (brkBlocks.count() == (u32)0)
            return;
        Array* names = sortedNames(headerLocals.allKeys());
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* name = (String*)names.get(i);
            IRValue* headerVal = (IRValue*)headerLocals.get((Hashable*)name);
            Array* blks = new Array();
            Array* vals = new Array();
            if (headerReachesExit)
                {
                blks.add((Object*)condExit);
                vals.add((Object*)headerVal);
                }
            for (u32 b = (u32)0; b < brkBlocks.count(); b = b + (u32)1)
                {
                Map* bl = (Map*)brkLocals.get(b);
                Object* v = bl.get((Hashable*)name);
                blks.add(brkBlocks.get(b));
                vals.add((Object*)(v == 0 ? (Object*)headerVal : v));
                }
            if (vals.count() == (u32)0)
                continue;
            // Every edge agreeing means the value dominates the exit and no
            // phi is needed.
            bool allSame = true;
            IRValue* first = (IRValue*)vals.get((u32)0);
            for (u32 v = (u32)0; v < vals.count(); v = v + (u32)1)
                if ((IRValue*)vals.get(v) != first)
                    allSame = false;
            if (vals.count() <= (u32)1 || allSame)
                {
                if (first != 0)
                    _locals.set((Hashable*)name, (Object*)first);
                continue;
                }
            sortEdgesByBlock(blks, vals);
            IRInsn* phi = IRInsn.with(String.withCString("Phi"));
            IRValue* res = new IRValue(((IRValue*)vals.get((u32)0)).ty());
            phi.setRes(res);
            rebuildPhi(phi, blks, vals);
            exitB.addPhi(phi);
            _locals.set((Hashable*)name, (Object*)res);
            }
        }

    void sortEdgesByBlock(Array* blks, Array* vals)
        {
        // Each block's index read once (#335), not on every comparison; the
        // keys move with their blocks, so the stable sort's order is as before.
        Array* keys = new Array();
        for (u32 i = (u32)0; i < blks.count(); i = i + (u32)1)
            keys.add((Object*)Number.withU32(blockIndex((IRBlock*)blks.get(i))));
        for (u32 i = (u32)1; i < blks.count(); i = i + (u32)1)
            {
            u32 j = i;
            while (j > (u32)0 && ((Number*)keys.get(j - (u32)1)).asU32() > ((Number*)keys.get(j)).asU32())
                {
                Object* tb = blks.get(j - (u32)1);
                blks.set(j - (u32)1, blks.get(j));
                blks.set(j, tb);
                Object* tv = vals.get(j - (u32)1);
                vals.set(j - (u32)1, vals.get(j));
                vals.set(j, tv);
                Object* tk = keys.get(j - (u32)1);
                keys.set(j - (u32)1, keys.get(j));
                keys.set(j, tk);
                j = j - (u32)1;
                }
            }
        }

    void rebuildPhi(IRInsn* phi, Array* blks, Array* vals)
        {
        phi.ops().removeAll();
        for (u32 i = (u32)0; i < blks.count(); i = i + (u32)1)
            {
            phi.add(IROperand.block((IRBlock*)blks.get(i)));
            phi.add(IROperand.useVal((IRValue*)vals.get(i)));
            }
        }

    // The in-flight error CHANNEL: one module-level slot holding the Error@
    // currently propagating, or null. The design called for a hidden trailing
    // out-parameter, but this IR has no alloca and locals are SSA values — a
    // caller has nowhere to put a slot whose address it would pass. The channel
    // has to be addressable storage, and a data global is the addressable
    // storage the IR has. It costs one load and a not-taken branch per checked
    // call, and no ABI change at all: a `throws` function keeps its signature.
    IRValue* errChannelAddr(void)
        {
        String* nm = String.withCString("__xtc_inflight_err");
        String* slotTy = String.withCString("Ptr(Void, unbanked)");
        if (!symbolExists(nm))
            _m.addSym(IRSymbol.dataGlobal(nm, slotTy));
        Array* ops = new Array();
        ops.add((Object*)IROperand.sym(nm));
        return emit(String.withCString("AddrOf"), slotTy, ops);
        }

    String* errSlotTy(void)
        {
        return String.withCString("Ptr(Void, unbanked)");
        }

    // `void main` became an I32 at the signature, so every exit from it —
    // including the ones that carry no value of their own — still has to hand
    // the process a status.
    bool fnIsIntMain(void)
        {
        return isName(_fn.name(), "main") && isIntIrName(irType(_fnReturn));
        }

    // An integer IR type, of any width or sign (bool is not one), as the
    // reference's XTIRTypeKindIsInteger.
    bool isIntIrName(String* t)
        {
        return isName(t, "I8") || isName(t, "U8") || isName(t, "I16") || isName(t, "U16")
               || isName(t, "I32") || isName(t, "U32") || isName(t, "I64") || isName(t, "U64");
        }

    // After a call to a `throws` function: read the channel and branch. Inside
    // a `try` a raised error goes to its handler; otherwise it PROPAGATES,
    // which means running this function's own teardown and returning with the
    // channel still set — the caller's own check then sees it.
    void emitErrorCheckAfterCall(void)
        {
        IRValue* slot = errChannelAddr();
        IRValue* cur = loadThroughIr(slot, errSlotTy());
        String* prefix = blockPrefix();
        String* rn = String.withString(prefix);
        rn.appendCString("_err_raised");
        String* on = String.withString(prefix);
        on.appendCString("_err_ok");
        IRBlock* raised = addBlock(rn);
        IRBlock* cont = addBlock(on);
        IRInsn* cb = IRInsn.with(String.withCString("CondBranch"));
        cb.add(IROperand.useVal(cur));
        cb.add(IROperand.block(raised));
        cb.add(IROperand.block(cont));
        _blk.setTerm(cb);
        _blk = raised;
        emitPropagate((IRValue*)0);
        _blk = cont;
        }

    // The raising path out of the current block: into the enclosing handler if
    // there is one, otherwise out of the function with the channel still set.
    void emitPropagate(IRValue* exempt)
        {
        // The statement's owned temporaries go on this path too (#874).
        _returning = exempt;
        releaseTempsOnRaise();
        _returning = (IRValue*)0;
        if (_tryHandlers.count() > (u32)0)
            {
            // The scopes the raise leaves inside the try go first, as a jump
            // out of them tears them down (#873); the thrown error is exempt,
            // its count now the handler's.
            u32 depth = ((Number*)_tryArcDepths.get(_tryArcDepths.count() - (u32)1)).asU32();
            _returning = exempt;
            Array* saved = unwindScopesTo(depth);
            _returning = (IRValue*)0;
            if (_failed)
                return;
            restoreBindings(saved);
            IRBlock* h = (IRBlock*)_tryHandlers.get(_tryHandlers.count() - (u32)1);
            // What each name holds on this edge, for the handler's merge
            // (#1948): a local the body assigned before the raise keeps that
            // value in the catch and after it.
            ((Array*)_tryRaiseSnaps.get(_tryRaiseSnaps.count() - (u32)1)).add((Object*)snapshot());
            ((Array*)_tryRaiseBlocks.get(_tryRaiseBlocks.count() - (u32)1)).add((Object*)_blk);
            bool seen = false;
            for (u32 i = (u32)0; i < _usedHandlers.count() && !seen; i = i + (u32)1)
                seen = _usedHandlers.get(i) == (Object*)h;
            if (!seen)
                _usedHandlers.add((Object*)h);
            IRInsn* b = IRInsn.with(String.withCString("Branch"));
            b.add(IROperand.block(h));
            _blk.setTerm(b);
            return;
            }
        if (!_fnThrows)
            {
            giveUp(String.withCString("raising call with no try and no throws"));
            return;
            }
        // Its temporaries are already released (releaseTempsOnRaise); the
        // pending list is the statement's, for the path that reaches its end.
        _returning = exempt;
        releaseAlongExit();
        _returning = (IRValue*)0;
        IRInsn* r = IRInsn.with(String.withCString("Return"));
        // The returned VALUE is indeterminate on the raising path — the
        // caller's own check guarantees it is never read.
        if (fnIsIntMain())
            r.add(IROperand.useVal(constOf((i64)0, _fnReturn)));
        r.add(IROperand.useVal(_mem));
        _blk.setTerm(r);
        }

    // A raising path out of a statement (#874): the owned temporaries it has
    // made so far are released here, as its end releases them on the path
    // that reaches it, and stay pending for that path. Only those made at
    // this conditional depth or an outer one, whose values the raise is
    // dominated by; the thrown error (_returning) is exempt.
    void releaseTempsOnRaise(void)
        {
        if (_ownedTemps == 0 || _blk.term() != (IRInsn*)0)
            return;
        for (u32 i = (u32)0; i < _ownedTemps.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)_ownedTemps.get(i);
            if (isReturningValue(v))
                continue;
            u32 d = ((Number*)_ownedBlocks.get(i)).asU32();
            if (d > _condDepth)
                continue;
            // …nor one an earlier arm at its depth made: that arm did not
            // run on the way here (#2016).
            if (!tempOnPath(v, d))
                continue;
            releaseOwned(v);
            }
        }

    void lowerThrow(Node* n)
        {
        if (!_fnThrows)
            {
            giveUp(String.withCString("throw in a function not declared throws"));
            return;
            }
        IRValue* err = lowerExpr(n.kid((u32)0));
        if (_failed)
            return;
        IRValue* slot = errChannelAddr();
        // Stored BEFORE the teardown: the error was built out of locals the
        // teardown is about to release.
        storeThrough(slot, err);
        emitPropagate(err);
        // Nothing follows a throw: the temporaries it made were released on
        // its path and are dropped here, as a statement that ends in a jump
        // drops them, so no later path (the next catch arm's) names them.
        releaseValueTempsAtDepth(_condDepth, true);
        _ownedTemps = new Array();
        _ownedBlocks = new Array();
        }

    // `try { … } catch (e) { … }`. The handler is an ordinary block that any
    // raising call in the guarded body branches to; it reads the channel into
    // the binder and CLEARS it, because the error has been handled and must
    // not keep propagating.
    void lowerTry(Node* n)
        {
        // A try opening straight inside another gets the same block count, so
        // the same prefix: two `bb_N_try_join` blocks, and a branch to the
        // outer join landed in the inner one (0.86 also failed to assemble a
        // second `bb_N_catch`). A prefix already taken gets a suffix.
        String* prefix = blockPrefix();
        if (_tryPrefixFn != _fn)
            {
            _tryPrefixes = new Array();
            _tryPrefixFn = _fn;
            }
        String* taken = String.withString(prefix);
        u32 k = (u32)1;
        bool clash = true;
        while (clash)
            {
            clash = false;
            for (u32 i = (u32)0; i < _tryPrefixes.count() && !clash; i = i + (u32)1)
                clash = ((String*)_tryPrefixes.get(i)).equals(taken);
            if (clash)
                {
                taken = String.withString(prefix);
                taken.appendFormat("_%ld", (i32)k);
                k = k + (u32)1;
                }
            }
        _tryPrefixes.add((Object*)taken);
        prefix = taken;
        String* hn = String.withString(prefix);
        hn.appendCString("_catch");
        String* jn = String.withString(prefix);
        jn.appendCString("_try_join");
        IRBlock* handler = new IRBlock(hn);
        IRBlock* join = new IRBlock(jn);

        // The handler is reachable from ANY raising call in the body, so the
        // memory token live there is the one from BEFORE the body — not
        // whatever the body happened to end on, which would not dominate it.
        IRValue* memAtTry = _mem;
        // private:docs/bugs/052: every edge into the join has to bring its bindings
        // with it. `base` is what was live before the guarded block — the
        // default for an edge that did not touch a name — and each exit
        // contributes a snapshot. Without this the join merged nothing and both
        // `v = f()` (success) and `v = d` (catch) were dropped.
        Map* baseSnap = snapshot();
        Array* edgeSnaps = new Array();
        Array* edgeBlocks = new Array();

        Array* raiseSnaps = new Array();
        Array* raiseBlocks = new Array();
        _tryHandlers.add((Object*)handler);
        _tryRaiseSnaps.add((Object*)raiseSnaps);
        _tryRaiseBlocks.add((Object*)raiseBlocks);
        _tryArcDepths.add((Object*)Number.with(_arcScopes.count()));
        lowerStmt(n.kid((u32)0));
        _tryHandlers.removeAt(_tryHandlers.count() - (u32)1);
        _tryRaiseSnaps.removeAt(_tryRaiseSnaps.count() - (u32)1);
        _tryRaiseBlocks.removeAt(_tryRaiseBlocks.count() - (u32)1);
        _tryArcDepths.removeAt(_tryArcDepths.count() - (u32)1);
        if (_failed)
            return;
        if (_blk.term() == (IRInsn*)0)
            {
            edgeSnaps.add((Object*)snapshot());
            edgeBlocks.add((Object*)_blk);
            IRInsn* b = IRInsn.with(String.withCString("Branch"));
            b.add(IROperand.block(join));
            _blk.setTerm(b);
            }

        // Nothing in the body can raise (no throwing call, no throw): the
        // handler and its arms would be unreachable from entry, so there are
        // none. As the reference (its verifier rejects such blocks, §12.10).
        bool reached = false;
        for (u32 i = (u32)0; i < _usedHandlers.count() && !reached; i = i + (u32)1)
            reached = _usedHandlers.get(i) == (Object*)handler;
        if (!reached)
            {
            restore(baseSnap);
            _fn.addBlock(join);
            _blk = join;
            mergeAtJoinN(join, edgeSnaps, edgeBlocks, baseSnap);
            return;
            }
        _fn.addBlock(handler);
        _blk = handler;
        _mem = memAtTry;
        // The handler is reached from every raising call inside the guarded
        // block, each an edge with the bindings it had then: a name the body
        // assigned before the raise holds its new value here (#1948), merged
        // as at the join. A name declared inside the block is not in scope.
        restore(baseSnap);
        mergeAtJoinN(handler, raiseSnaps, raiseBlocks, baseSnap);
        IRValue* slot = errChannelAddr();
        IRValue* errVal = loadThroughIr(slot, errSlotTy());
        Array* nops = new Array();
        nops.add((Object*)IROperand.immI((i32)0, errSlotTy()));
        storeThrough(slot, emit(String.withCString("Const"), errSlotTy(), nops));

        for (u32 i = (u32)1; i < n.kidCount(); i = i + (u32)1)
            {
            Node* c = n.kid(i);
            if (c.kind() != (u16)nkCatch)
                continue;
            if (_failed)
                return;
            IRBlock* nextBlk = (IRBlock*)0;
            IRValue* caught = errVal;
            ClassInfo* ci = isName(c.op(), "-")
                                ? (ClassInfo*)0
                                : classFor(pointeeOf(c.op()));
            if (ci != 0)
                {
                // A TYPED arm runs only when the error really is that class,
                // and the failable downcast is the same RTTI check `(T@ ?)obj`
                // uses — so it works across a module boundary for free.
                Node* probe = Node.with((u16)nkCast);
                probe.setName(c.op());
                IRValue* cast = lowerDowncast(probe, errVal, true);
                if (_failed)
                    return;
                String* apfx = blockPrefix();
                String* an = String.withString(apfx);
                an.appendCString("_arm");
                String* nn = String.withString(apfx);
                nn.appendCString("_arm_next");
                IRBlock* armBlk = addBlock(an);
                nextBlk = addBlock(nn);
                IRInsn* cb = IRInsn.with(String.withCString("CondBranch"));
                cb.add(IROperand.useVal(cast));
                cb.add(IROperand.block(armBlk));
                cb.add(IROperand.block(nextBlk));
                _blk.setTerm(cb);
                _blk = armBlk;
                caught = cast;
                if (!isName(c.name(), "-"))
                    _locals.set((Hashable*)c.name(), (Object*)cast);
                }
            else
                {
                // An UNTYPED arm catches everything: no test, and nothing
                // after it can run.
                if (!isName(c.name(), "-"))
                    _locals.set((Hashable*)c.name(), (Object*)errVal);
                }
            pushArcScope();
            // The error is the arm's to release (#876): its count came off the
            // channel. Held under a name of its own, which no source name can
            // shadow, so every exit from the arm releases it, and a rethrow or
            // a return of it passes it on instead.
            String* held = String.withFormat("__xt_caught_%u", _caughtSeq);
            _caughtSeq = _caughtSeq + (u32)1;
            _locals.set((Hashable*)held, (Object*)caught);
            noteStrongLocal(held);
            lowerStmt(c.kid((u32)0));
            if (_failed)
                return;
            if (_blk.term() == (IRInsn*)0)
                releaseTopScope();
            popArcScope();
            _locals.remove((Hashable*)held);
            if (_blk.term() == (IRInsn*)0)
                {
                edgeSnaps.add((Object*)snapshot());
                edgeBlocks.add((Object*)_blk);
                IRInsn* b = IRInsn.with(String.withCString("Branch"));
                b.add(IROperand.block(join));
                _blk.setTerm(b);
                }
            if (nextBlk == 0)
                break;
            _blk = nextBlk;
            // The next arm is tested from the pre-try state too — an arm that
            // ran is not on the path to the arm after it.
            restore(baseSnap);
            }

        // Past every arm: the error matched none of them, so it keeps
        // propagating rather than being silently swallowed. Put it back on the
        // channel and take the path a raising call with no handler takes.
        if (_blk.term() == (IRInsn*)0)
            {
            storeThrough(slot, errVal);
            if (_tryHandlers.count() > (u32)0 || _fnThrows)
                {
                emitPropagate(errVal);
                }
            else
                {
                // Nowhere to send it. Rather than swallow it, fall through with
                // the channel set: the next checked call, or the program's end,
                // sees it.
                edgeSnaps.add((Object*)snapshot());
                edgeBlocks.add((Object*)_blk);
                IRInsn* b = IRInsn.with(String.withCString("Branch"));
                b.add(IROperand.block(join));
                _blk.setTerm(b);
                }
            }
        _fn.addBlock(join);
        _blk = join;
        mergeAtJoinN(join, edgeSnaps, edgeBlocks, baseSnap);
        }

    IRValue* lowerPropertyGet(Node* n)
        {
        IRValue* recv = lowerExpr(n.kid((u32)0));
        if (_failed)
            return (IRValue*)0;
        String* sym = String.withString(n.getterCls());
        sym.appendByte((u8)'$');
        sym.append(n.getter());
        return emitMethodCall(sym, recv, new Array(), n.ty(), true);
        }

    IRValue* lowerPropertySet(Node* n, Node* lhs)
        {
        IRValue* recv = lowerExpr(lhs.kid((u32)0));
        if (_failed)
            return (IRValue*)0;
        IRValue* v = lowerExpr(n.kid((u32)1));
        if (_failed)
            return (IRValue*)0;
        v = coerce(v, n.kid((u32)1).ty(), lhs.ty());
        String* sym = String.withString(n.setterCls());
        sym.appendByte((u8)'$');
        sym.append(n.setter());
        Array* args = new Array();
        args.add((Object*)v);
        emitMethodCall(sym, recv, args, String.withCString("void"), false);
        return v;
        }

    // A SWITCH is a chain of tests, not a jump table: one CondBranch per arm,
    // each falling to the next test, and the bodies laid out in source order
    // so a body with no terminator flows into the next one — which is what C
    // fall-through is. `break` leaves the switch; `continue` does not see it
    // at all, because a switch is not a loop.
    void lowerSwitch(Node* n)
        {
        IRValue* subj = lowerExpr(n.kid((u32)0));
        if (_failed)
            return;
        bool sgn = Types.isSigned(n.kid((u32)0).ty());
        Map* entryLocals = snapshot();

        Array* arms = new Array();
        for (u32 i = (u32)1; i < n.kidCount(); i = i + (u32)1)
            if (n.kid(i).kind() == (u16)nkCase)
                arms.add((Object*)n.kid(i));

        String* prefix = blockPrefix();
        Array* bodies = new Array();
        for (u32 i = (u32)0; i < arms.count(); i = i + (u32)1)
            {
            String* bn = String.withString(prefix);
            bn.appendFormat("_sw%ld", (i32)i);
            bodies.add((Object*)addBlock(bn));
            }
        String* xn = String.withString(prefix);
        xn.appendCString("_sw_exit");
        IRBlock* exitB = addBlock(xn);

        // The block that branches INTO each case body along its dispatch edge
        // (the matching test; the no-match branch for a default). A case a
        // preceding case falls through to has this AND a fall-through edge, and
        // the two are merged with phis in the bodies loop (c2xc 01).
        Array* dispatchPreds = new Array();
        for (u32 i = (u32)0; i < arms.count(); i = i + (u32)1)
            dispatchPreds.add((Object*)0);

        i32 defaultIdx = (i32)-1;
        for (u32 i = (u32)0; i < arms.count(); i = i + (u32)1)
            if (((Node*)arms.get(i)).hasFlag((u32)NF_DEFAULT) && defaultIdx < (i32)0)
                defaultIdx = (i32)i;

        pushLoop((IRBlock*)0, exitB, (Node*)0);

        for (u32 i = (u32)0; i < arms.count(); i = i + (u32)1)
            {
            Node* arm = (Node*)arms.get(i);
            if (arm.hasFlag((u32)NF_DEFAULT))
                continue;
            IRValue* match = (IRValue*)0;
            for (u32 li = (u32)0; li < arm.kidCount(); li = li + (u32)1)
                {
                Node* label = arm.kid(li);
                if (label.kind() != (u16)nkLabel)
                    continue;
                IRValue* m = caseLabelMatch(label, subj, sgn);
                if (_failed)
                    {
                    popLoop();
                    return;
                    }
                if (match == 0)
                    {
                    match = m;
                    continue;
                    }
                Array* oops = new Array();
                oops.add((Object*)IROperand.useVal(match));
                oops.add((Object*)IROperand.useVal(m));
                match = emit(String.withCString("Or"), String.withCString("Bool"), oops);
                }
            if (match == 0)
                continue;
            String* tn = String.withString(prefix);
            tn.appendFormat("_swt%ld", (i32)i);
            IRBlock* nextTest = addBlock(tn);
            dispatchPreds.set(i, (Object*)_blk);
            IRInsn* cb = IRInsn.with(String.withCString("CondBranch"));
            cb.add(IROperand.useVal(match));
            cb.add(IROperand.block((IRBlock*)bodies.get(i)));
            cb.add(IROperand.block(nextTest));
            _blk.setTerm(cb);
            _blk = nextTest;
            }

        u32 top = _loopHeaders.count() - (u32)1;
        Array* brkBlocks = (Array*)_loopBreakBlocks.get(top);
        Array* brkLocals = (Array*)_loopBreakLocals.get(top);
        IRBlock* noMatch = defaultIdx >= (i32)0 ? (IRBlock*)bodies.get((u32)defaultIdx) : exitB;
        if (noMatch == exitB)
            {
            brkBlocks.add((Object*)_blk);
            brkLocals.add((Object*)snapshot());
            }
        else
            {
            dispatchPreds.set((u32)defaultIdx, (Object*)_blk);
            }
        IRInsn* br = IRInsn.with(String.withCString("Branch"));
        br.add(IROperand.block(noMatch));
        _blk.setTerm(br);

        // A case body has its dispatch edge (pre-switch locals) and, when the
        // previous case fell through, a fall-through edge (that case's exit
        // locals). Merge the two with phis at the body head so a local a
        // fell-through case modified is visible here; otherwise reset to
        // entryLocals (dispatch is the only edge). Without this the modified
        // local reverted to its pre-switch value in the next case (c2xc 01).
        IRBlock* prevExitBlock = (IRBlock*)0;
        Map* prevExitSnap = (Map*)0;
        bool prevFellThrough = false;
        for (u32 i = (u32)0; i < arms.count(); i = i + (u32)1)
            {
            _blk = (IRBlock*)bodies.get(i);
            if (i > (u32)0 && prevFellThrough)
                {
                Array* ftBlocks = new Array();
                ftBlocks.add((Object*)prevExitBlock);
                Array* ftLocals = new Array();
                ftLocals.add((Object*)prevExitSnap);
                bindLoopExit((IRBlock*)bodies.get(i), (IRBlock*)dispatchPreds.get(i),
                             true, entryLocals, ftBlocks, ftLocals);
                }
            else
                {
                restore(entryLocals);
                }
            Node* arm = (Node*)arms.get(i);
            for (u32 si = (u32)0; si < arm.kidCount(); si = si + (u32)1)
                {
                if (arm.kid(si).kind() == (u16)nkLabel)
                    continue;
                lowerStmt(arm.kid(si));
                if (_failed)
                    {
                    popLoop();
                    return;
                    }
                }
            if (_blk.term() != (IRInsn*)0)
                {
                prevFellThrough = false;
                continue;
                }
            IRInsn* f = IRInsn.with(String.withCString("Branch"));
            if (i + (u32)1 < arms.count())
                {
                prevExitBlock = _blk;
                prevExitSnap = snapshot();
                prevFellThrough = true;
                f.add(IROperand.block((IRBlock*)bodies.get(i + (u32)1)));
                }
            else
                {
                brkBlocks.add((Object*)_blk);
                brkLocals.add((Object*)snapshot());
                prevFellThrough = false;
                f.add(IROperand.block(exitB));
                }
            _blk.setTerm(f);
            }

        popLoop();
        _blk = exitB;
        bindLoopExit(exitB, exitB, false, entryLocals, brkBlocks, brkLocals);
        }

    // `case 3:` is an equality; `case 3..7:` is a pair of bounds ANDed, with
    // an open end simply leaving one of them out.
    IRValue* caseLabelMatch(Node* label, IRValue* subj, bool sgn)
        {
        if (!label.hasFlag((u32)NF_RANGE))
            {
            if (label.kidCount() == (u32)0)
                {
                giveUp(String.withCString("empty case label"));
                return (IRValue*)0;
                }
            return caseCmp(subj, String.withCString("EQ"), caseConst(label.kid((u32)0)));
            }
        // `case ..hi:` carries only the upper bound, and it is the FIRST kid —
        // the missing side is absent, not null, so the node itself has to say
        // which end it kept.
        IRValue* geLo = (IRValue*)0;
        IRValue* leHi = (IRValue*)0;
        if (label.kidCount() == (u32)2)
            {
            geLo = caseCmp(subj, String.withCString(sgn ? "SGE" : "UGE"), caseConst(label.kid((u32)0)));
            leHi = caseCmp(subj, String.withCString(sgn ? "SLE" : "ULE"), caseConst(label.kid((u32)1)));
            }
        else if (label.kidCount() == (u32)1)
            {
            if (label.hasFlag((u32)NF_RANGE_HI))
                leHi = caseCmp(subj, String.withCString(sgn ? "SLE" : "ULE"), caseConst(label.kid((u32)0)));
            else
                geLo = caseCmp(subj, String.withCString(sgn ? "SGE" : "UGE"), caseConst(label.kid((u32)0)));
            }
        if (_failed)
            return (IRValue*)0;
        if (geLo != 0 && leHi != 0)
            {
            Array* aops = new Array();
            aops.add((Object*)IROperand.useVal(geLo));
            aops.add((Object*)IROperand.useVal(leHi));
            return emit(String.withCString("And"), String.withCString("Bool"), aops);
            }
        return geLo != 0 ? geLo : leHi;
        }

    i32 caseConst(Node* e)
        {
        if (e.kind() == (u16)nkIdent)
            {
            Object* ev = _enumConsts.get((Hashable*)e.name());
            if (ev != 0)
                return (i32)((Number*)ev).asU32();
            }
        _constOk = true;
        i32 v = (i32)constEval(e);
        if (!_constOk)
            giveUp(String.withCString("case label is not a constant"));
        return v;
        }

    IRValue* caseCmp(IRValue* subj, String* pred, i32 k)
        {
        Array* cops = new Array();
        cops.add((Object*)IROperand.immI(k, subj.ty()));
        IRValue* kv = emit(String.withCString("Const"), subj.ty(), cops);
        IRInsn* c = IRInsn.with(String.withCString("ICmp"));
        c.setRes(new IRValue(String.withCString("Bool")));
        c.setPred(pred);
        c.add(IROperand.useVal(subj));
        c.add(IROperand.useVal(kv));
        _blk.add(c);
        return c.res();
        }

    void pushLoop(IRBlock* header, IRBlock* exitB, Node* step)
        {
        if (_loopHeaders == 0)
            {
            _loopHeaders = new Array();
            _loopExits = new Array();
            _loopSteps = new Array();
            _loopBreakBlocks = new Array();
            _loopBreakLocals = new Array();
            _loopContBlocks = new Array();
            _loopContLocals = new Array();
            _loopArcDepth = new Array();
            _loopIdx = new Array();
            _loopIdxNext = new Array();
            }
        _loopHeaders.add((Object*)header);
        _loopExits.add((Object*)exitB);
        _loopSteps.add((Object*)step);
        _loopBreakBlocks.add((Object*)new Array());
        _loopBreakLocals.add((Object*)new Array());
        _loopContBlocks.add((Object*)new Array());
        _loopContLocals.add((Object*)new Array());
        _loopArcDepth.add((Object*)Number.with(_arcScopes.count()));
        _loopIdx.add((Object*)0);
        _loopIdxNext.add((Object*)new Array());
        }

    void popLoop(void)
        {
        u32 n = _loopHeaders.count();
        if (n == (u32)0)
            return;
        _loopHeaders.removeAt(n - (u32)1);
        _loopExits.removeAt(n - (u32)1);
        _loopSteps.removeAt(n - (u32)1);
        _loopBreakBlocks.removeAt(n - (u32)1);
        _loopBreakLocals.removeAt(n - (u32)1);
        _loopContBlocks.removeAt(n - (u32)1);
        _loopContLocals.removeAt(n - (u32)1);
        _loopArcDepth.removeAt(n - (u32)1);
        _loopIdx.removeAt(n - (u32)1);
        _loopIdxNext.removeAt(n - (u32)1);
        }

    // ── statements ───────────────────────────────────────────────────────
    void lowerStmt(Node* n)
        {
        if (n == 0 || _failed)
            return;
        _cfStmt = n;                // -fcheck-freed's site for a retain or release
        // A statement BOUNDARY. Each full-expression statement releases its own
        // +1 temporaries at its end, so this list is normally empty here.
        // Anything still in it came from a boundary that does not flush — a
        // loop or `if` CONDITION, or a `throw`'s operand — and is dropped
        // UNTRACKED rather than allowed to bleed into the next statement and be
        // released by it. A dropped temp leaks; releasing one that a later
        // statement did not create frees a live object.
        _ownedTemps = new Array();
        _ownedBlocks = new Array();
        // -g: this statement's code carries this statement's line.
        dbgFromNode(n);
        u16 k = n.kind();
        if (k == (u16)nkBlock)
            {
            // A BLOCK is an ARC scope. What it owns is released when control
            // leaves it — unless control left by a terminator, which has
            // already run every enclosing scope's teardown on its way out.
            pushArcScope();
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                {
                // Once the current block has a TERMINATOR, the rest of this
                // block cannot run — a `return` or `break` has already left.
                // Lowering it anyway emitted code nothing reaches, and not
                // merely a few dead instructions: a static call in it drags in
                // its init guard and its callee, so a library got linked into a
                // program that could never reach the call. The reference stops
                // here; the port did not, which is what tests/warn's
                // unreachable fixture caught through irwide-diff.
                // Dead code after a terminator (return/break/goto) is not
                // lowered — but a goto label starts a fresh REACHABLE block, so
                // it and code after it still must. Without goto there are no
                // such labels, so this is exactly the old stop-at-terminator.
                if (_blk.term() != 0 && n.kid(i).kind() != (u16)nkGotoLabel)
                    continue;
                lowerStmt(n.kid(i));
                }
            if (!_failed && _blk.term() == 0)
                releaseTopScope();
            popArcScope();
            return;
            }
        if (k == (u16)nkVariableDecl)
            {
            lowerVarDecl(n);
            // The declaration's leftover +1 temps are released here whether
            // the local is SSA or pinned: the slot's Store has consumed the
            // value it adopted, so what remains is what nothing owns. Under
            // -g this used to mirror a reference bug that dropped a pinned
            // declaration's temps untracked; both compilers release them now.
            if (!_failed)
                flushOwnedTemps();
            return;
            }
        // A struct declared inside a function is a TYPE, not a run of
        // statements: it names a shape and emits nothing.
        if (k == (u16)nkStructDecl)
            {
            _structs.set((Hashable*)n.name(), (Object*)n);
            return;
            }
        if (k == (u16)nkTypedefDecl)
            {
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                if (n.kid(i).kind() == (u16)nkStructDecl)
                    _structs.set((Hashable*)n.name(), (Object*)n.kid(i));
            return;
            }
        if (k == (u16)nkExprStatement)
            {
            if (n.kidCount() > (u32)0)
                lowerExpr(n.kid((u32)0));
            if (!_failed)
                flushOwnedTemps();
            return;
            }
        if (k == (u16)nkAsmBlock)
            {
            lowerAsm(n);
            return;
            }
        // `delete p` drops one reference. The runtime frees the block when
        // that was the last one, and runs the destructor on the way — so the
        // statement is exactly what a scope exit would have done, said early.
        if (k == (u16)nkDelete)
            {
            if (n.kidCount() == (u32)0)
                return;
            IRValue* p = lowerExpr(n.kid((u32)0));
            if (_failed)
                return;
            refOp(String.withCString("Release"), p);
            flushOwnedTemps();
            return;
            }
        if (k == (u16)nkDefer)
            {
            if (_deferScopes.count() == (u32)0)
                {
                giveUp(String.withCString("defer outside any scope"));
                return;
                }
            ((Array*)_deferScopes.get(_deferScopes.count() - (u32)1)).add((Object*)n);
            return;
            }
        if (k == (u16)nkThrow)
            {
            lowerThrow(n);
            return;
            }
        if (k == (u16)nkTry)
            {
            lowerTry(n);
            return;
            }
        if (k == (u16)nkSwitch)
            {
            lowerSwitch(n);
            return;
            }
        if (k == (u16)nkTupleAssign)
            {
            lowerTupleAssign(n);
            return;
            }
        if (k == (u16)nkForIn)
            {
            u32 savedGoal = _loopGoal;
            if (n.hasFlag((u32)NF_GOAL_SPEED)) _loopGoal = (u32)1;
            else if (n.hasFlag((u32)NF_GOAL_ACCURACY)) _loopGoal = (u32)2;
            lowerForIn(n);
            _loopGoal = savedGoal;
            return;
            }
        if (k == (u16)nkIf)
            {
            lowerIf(n);
            return;
            }
        if (k == (u16)nkWhile)
            {
            // The goal the parser gave it: the one around it, else the
            // file's or the build's.
            u32 savedGoal = _loopGoal;
            if (n.hasFlag((u32)NF_GOAL_SPEED)) _loopGoal = (u32)1;
            else if (n.hasFlag((u32)NF_GOAL_ACCURACY)) _loopGoal = (u32)2;
            lowerLoop(n, false);
            _loopGoal = savedGoal;
            return;
            }
        if (k == (u16)nkForCStyle)
            {
            // A loop's own :goal holds for it and every loop inside it, down
            // to one that sets its own. As the reference.
            u32 savedGoal = _loopGoal;
            if (n.hasFlag((u32)NF_GOAL_SPEED)) _loopGoal = (u32)1;
            else if (n.hasFlag((u32)NF_GOAL_ACCURACY)) _loopGoal = (u32)2;
            lowerLoop(n, true);
            _loopGoal = savedGoal;
            return;
            }
        if (k == (u16)nkBreak || k == (u16)nkContinue)
            {
            lowerJump(n, k);
            return;
            }
        if (k == (u16)nkGoto)
            {
            lowerGoto(n);
            return;
            }
        if (k == (u16)nkGotoLabel)
            {
            lowerGotoLabel(n);
            return;
            }
        if (k == (u16)nkReturn)
            {
            IRInsn* r = IRInsn.with(String.withCString("Return"));
            // SEVERAL values leave as ONE aggregate — the caller cannot be
            // handed two results. Each element still leaves at +1, exactly as
            // a lone return value does, and each is exempt from the teardown.
            if (n.kidCount() > (u32)1 && _fnRetAgg != 0)
                {
                Array* vals = new Array();
                for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                    {
                    IRValue* rv = lowerExpr(n.kid(i));
                    if (_failed)
                        return;
                    // Each value takes its field's type: `return 1, 2` into
                    // `u8, u16` built a U8 into the U16 field.
                    if (_fnRetParts != 0 && i < _fnRetParts.count())
                        rv = coerceArg(rv, n.kid(i).ty(), (String*)_fnRetParts.get(i));
                    vals.add((Object*)rv);
                    }
                for (u32 i = (u32)0; i < vals.count(); i = i + (u32)1)
                    {
                    IRValue* rv = (IRValue*)vals.get(i);
                    // A returned weak-field READ is borrowed too and must be
                    // retained into the +1 tuple element (bug 036), so use the
                    // any-class-pointer predicate, not the strong-only one.
                    if (!isOwnedTemp(rv) && isPtrIr(rv.ty()) && isAnyClassPointer(n.kid(i).ty()) && !isStrongLocalValue(rv))
                        refOp(String.withCString("Retain"), rv);
                    }
                for (u32 i = (u32)0; i < vals.count(); i = i + (u32)1)
                    consumeOwnedTemp((IRValue*)vals.get(i));
                _returningMore = vals;
                flushOwnedTemps();
                releaseAlongExit();
                _returningMore = (Array*)0;
                Array* bops = new Array();
                for (u32 i = (u32)0; i < vals.count(); i = i + (u32)1)
                    bops.add((Object*)IROperand.useVal((IRValue*)vals.get(i)));
                r.add(IROperand.useVal(emit(String.withCString("AggBuild"), _fnRetAgg, bops)));
                r.add(IROperand.useVal(_mem));
                dbgRestamp(r);
                _blk.setTerm(r);
                return;
                }
            // `return f();` where f returns nothing, in a function that returns
            // nothing (sema refuses it anywhere else, #1492): the call, then a
            // return with no value, as a bare `return;` after it.
            bool voidValue = n.kidCount() == (u32)1 && n.kid((u32)0).ty() != 0 && Types._is(n.kid((u32)0).ty(), "void")
                             && (_fnReturn == 0 || Types._is(_fnReturn, "void"));
            if (voidValue)
                {
                lowerExpr(n.kid((u32)0));
                if (_failed)
                    return;
                }
            if (n.kidCount() > (u32)0 && !voidValue)
                {
                // The value is computed, then the scope is torn down, and only
                // then is the result coerced — a release can run arbitrary
                // code, so it must not sit between the value and its use.
                // `return f();` where f returns several values too: lowered as
                // one value, the call was typed with its first value and
                // zero-extended into the aggregate.
                bool forwards = _fnRetAgg != 0 && (n.kid((u32)0).kind() == (u16)nkCall
                                                   || n.kid((u32)0).kind() == (u16)nkMethodCall);
                IRValue* v = forwards ? forwardTuple(n.kid((u32)0)) : lowerExpr(n.kid((u32)0));
                if (_failed)
                    return;
                // A class returned by value leaves as its bytes, read now,
                // before the teardown, while the instance is still whole.
                ClassInfo* rvc = valueClassOf(n.kid((u32)0).ty());
                if (rvc != 0 && isPtrIr(v.ty()) && IRType.isAgg(_fn.ret()))
                    {
                    IRValue* from = v;
                    IRValue* copiedRet = valueReturnCopy(from, n.kid((u32)0), rvc);
                    if (_failed)
                        return;
                    if (copiedRet != (IRValue*)0)
                        {
                        v = loadThroughIr(copiedRet, rvc.agg());
                        stackUnlink(copiedRet, rvc);
                        }
                    else
                        {
                        v = loadThroughIr(v, rvc.agg());
                        valueReturnArc(from, n.kid((u32)0), rvc);
                        }
                    }
                // Every class pointer LEAVES at +1. A value that is already
                // owned here — a call's result, or a strong local whose
                // ownership transfers — is one already; anything else was
                // borrowed and has to be retained. Before the teardown, which
                // is about to release whatever owns it.
                // The VALUE has to be a pointer, not merely the expression's
                // declared type: `return self == other` in a bool-returning
                // method has a comparison whose declared type is `Object@` —
                // its operand type — while what it produced is a Bool.
                // A weak-field read (`return weakField;`) is borrowed and the
                // return convention is +1 — retain it exactly like a strong
                // borrowed read (bug 036 / uxkit 036): the strong-only predicate
                // returned a weak field at +0 and the caller's release freed a
                // live object. isAnyClassPointer covers weak as well as strong.
                if (isAnyClassPointer(n.kid((u32)0).ty()) && isPtrIr(v.ty()) && !isOwnedTemp(v) && !isStrongLocalValue(v))
                    refOp(String.withCString("Retain"), v);
                // `return outer.inner;` PROJECTS a sub-struct out of a
                // containing local, so the local is not exempt and its
                // scope-exit teardown will release the projected fields —
                // freeing them out from under the caller. Retaining them
                // first makes the +1 travel and the teardown's release
                // balance back to what it was. A bare-identifier struct
                // return is an exempt move and needs none of this.
                if (n.kid((u32)0).kind() == (u16)nkMember && structDeclFor(n.kid((u32)0).ty()) != 0 && structHasStrongPointer(n.kid((u32)0).ty()))
                    {
                    IRValue* sa = aggregateAddr(n.kid((u32)0));
                    if (_failed)
                        return;
                    structFieldsAt(sa, n.kid((u32)0).ty(), false, true);
                    }
                _returning = v;
                // A struct local that IS the return value keeps its fields:
                // the +1 on each of them travels to the caller with the copy,
                // so releasing them here hands back a struct of dead pointers.
                if (n.kid((u32)0).kind() == (u16)nkIdent && _strongStruct.get((Hashable*)n.kid((u32)0).name()) != 0)
                    _returnExemptStruct = n.kid((u32)0).name();
                // -fcheck-freed: a returned temporary is taken by the caller,
                // and its slot says so, as the reference's consume does (#2000).
                if (isOwnedTemp(v))
                    cfPoisonTemp(v, (i64)0x00000BADF00DF00D);
                flushOwnedTemps();
                releaseAlongExit();
                _returnExemptStruct = (String*)0;
                _returnExemptValue = (String*)0;
                _returning = (IRValue*)0;
                // A RETURN adjusts its value the way a call adjusts an
                // ARGUMENT — declared width against the return type's IR width
                // — and not the way an assignment coerces one. Same
                // distinction, same reason: a comparison's declared type is
                // its operand type, so returning `n == 0` as a bool truncates.
                // A small float returned as another pack converts to it as a
                // value does (as the reference): coerceArg alone would take
                // the pack's IR type for an integer.
                String* rsrc = n.kid((u32)0).ty();
                if (!forwards && rsrc != 0 && _fnReturn != 0 && Types.isPack(stripQual(rsrc))
                    && Types.isPack(stripQual(_fnReturn)) && !stripQual(rsrc).equals(stripQual(_fnReturn))
                    && Lower.isPackValue(v, stripQual(rsrc)))
                    {
                    IRValue* pv = coercePack(v, stripQual(rsrc), stripQual(_fnReturn));
                    if (pv != 0)
                        {
                        v = pv;
                        rsrc = _fnReturn;
                        }
                    }
                if (!forwards)
                    v = coerceArg(v, rsrc, _fnReturn);
                // An integer leaving as a pointer result: only the literal 0
                // or nil (sema refuses any other, #897), which lowers to a
                // narrow Const. Returned as that Const, a back end that moves
                // it by its own width left the rest of the result register as
                // it was: x86-64's early `return nil;` handed back whatever
                // pointer was there before (#1046). IntToPtr makes it the
                // pointer it stands for, as an assignment of nil does.
                if (!forwards && v != 0 && isPtrIr(irType(_fnReturn)) && IRType.isInt(v.ty()))
                    {
                    Array* iops = new Array();
                    iops.add((Object*)IROperand.useVal(v));
                    v = emit(String.withCString("IntToPtr"), irType(_fnReturn), iops);
                    }
                if (_fnCPackRet)
                    v = packToCarrier(v);
                r.add(IROperand.useVal(v));
                }
            else
                {
                flushOwnedTemps();
                releaseAlongExit();
                // A bare `return;` in a `void main` still has to hand the
                // process a status, because main's declared void became an
                // i32 at the signature. Every other void function returns
                // nothing at all.
                if (!isName(irType(_fnReturn), "Void"))
                    r.add(IROperand.useVal(constOf((i64)0, _fnReturn)));
                }
            r.add(IROperand.useVal(_mem));
            dbgRestamp(r);
            _blk.setTerm(r);
            return;
            }
        giveUp(kindName(k, String.withCString("statement")));
        }

    // `(x, y) = f(...)` — the call hands back ONE aggregate, so the targets
    // are bound by taking it apart. The values arrive at +1, ownership already
    // transferred, so a strong target releases what it held and adopts this
    // one without a retain.
    void lowerTupleAssign(Node* n)
        {
        if (n.kidCount() < (u32)2)
            return;
        IRValue* res = lowerTupleSource(n.kid(n.kidCount() - (u32)1));
        if (_failed || res == 0)
            return;
        Array* parts = _tupleSrcParts;
        for (u32 i = (u32)0; i < n.kidCount() - (u32)1 && i < parts.count();
             i = i + (u32)1)
            {
            Array* eops = new Array();
            eops.add((Object*)IROperand.useVal(res));
            eops.add((Object*)IROperand.immI((i32)i, String.withCString("U16")));
            IRValue* fv = emit(String.withCString("AggExtract"),
                               irType((String*)parts.get(i)), eops);
            bindTupleTarget(n.kid(i), fv);
            if (_failed)
                return;
            }
        }

    // A call that returns several values, lowered to the one aggregate it
    // really returns: the source of `(a, b) = f()`, or of `return f();` in a
    // function that returns several values itself. Its return types are left
    // in _tupleSrcParts. Null (and a give-up) for anything else.
    IRValue* lowerTupleSource(Node* src)
        {
        _tupleSrcParts = (Array*)0;
        if (src.kind() == (u16)nkMethodCall)
            {
            // The method call is lowered as any other, typed with the method's
            // aggregate (lowerMethodCall reads the flag).
            _tupleWanted = true;
            _tupleParts = (Array*)0;
            IRValue* mres = lowerMethodCall(src);
            _tupleWanted = false;
            if (_failed)
                return (IRValue*)0;
            if (mres == 0 || _tupleParts == 0)
                {
                giveUp(String.withCString("tuple assign source does not return an aggregate"));
                return (IRValue*)0;
                }
            _tupleSrcParts = _tupleParts;
            _tupleParts = (Array*)0;
            return mres;
            }
        if (src.kind() != (u16)nkCall)
            {
            giveUp(String.withCString("tuple assign from a non-call"));
            return (IRValue*)0;
            }
        Object* d = _funcs.get((Hashable*)src.name());
        // A sibling method through the implicit self, when no free function
        // of the name returns several values (the reference's order).
        if ((d == 0 || !isMultiReturn(((Node*)d).op())) && _curClass != 0 && _self != 0
            && methodDeclFor(_curClass, src) != 0 && !inheritedLosesToFree(src))
            {
            _tupleWanted = true;
            _tupleParts = (Array*)0;
            IRValue* sres = lowerCall(src);
            _tupleWanted = false;
            if (_failed)
                return (IRValue*)0;
            if (sres == 0 || _tupleParts == 0)
                {
                giveUp(String.withCString("tuple assign source does not return an aggregate"));
                return (IRValue*)0;
                }
            _tupleSrcParts = _tupleParts;
            _tupleParts = (Array*)0;
            return sres;
            }
        if (d == 0 || !isMultiReturn(((Node*)d).op()))
            {
            giveUp(String.withCString("tuple assign source returns one value"));
            return (IRValue*)0;
            }
        Node* decl = (Node*)d;
        String* agg = irReturnOf(decl);
        Array* parts = splitReturns(decl.op());

        Array* cargs = new Array();
        for (u32 i = (u32)0; i < src.kidCount(); i = i + (u32)1)
            {
            IRValue* a = lowerExpr(src.kid(i));
            if (_failed)
                return (IRValue*)0;
            cargs.add((Object*)a);
            }
        String* tcallee = decl.sym() == 0 ? src.name() : decl.sym();
        IRInsn* call = IRInsn.with(placedCallOp(decl));
        call.add(IROperand.sym(tcallee));
        for (u32 i = (u32)0; i < cargs.count(); i = i + (u32)1)
            call.add(IROperand.useVal((IRValue*)cargs.get(i)));
        call.add(IROperand.useVal(_mem));
        IRValue* res = new IRValue(agg);
        call.setRes(res);
        IRValue* nextMem = new IRValue(String.withCString("Mem"));
        call.setMemRes(nextMem);
        call.setCc(placedCallConv(decl));
        _blk.add(call);
        _mem = nextMem;
        _tupleSrcParts = parts;
        return res;
        }

    // `return f();` in a function returning several values, f too: each of
    // f's values moves into this function's own aggregate (already +1).
    IRValue* forwardTuple(Node* src)
        {
        IRValue* res = lowerTupleSource(src);
        if (_failed || res == 0)
            return (IRValue*)0;
        Array* parts = _tupleSrcParts;
        Array* bops = new Array();
        for (u32 i = (u32)0; i < parts.count() && _fnRetParts != 0 && i < _fnRetParts.count(); i = i + (u32)1)
            {
            Array* eops = new Array();
            eops.add((Object*)IROperand.useVal(res));
            eops.add((Object*)IROperand.immI((i32)i, String.withCString("U16")));
            bops.add((Object*)IROperand.useVal(emit(String.withCString("AggExtract"),
                                                    irType((String*)parts.get(i)), eops)));
            }
        return emit(String.withCString("AggBuild"), _fnRetAgg, bops);
        }

    void bindTupleTarget(Node* t, IRValue* fv)
        {
        if (t.kind() == (u16)nkVariableDecl)
            {
            // DECLARE it, then bind. The reference calls lowerVarDecl on the
            // target before binding the extracted field to the name, so a
            // target that is a new variable gets everything an ordinary local
            // declaration gets. Binding alone skipped that, and on xt6502 —
            // which zero-fills a declared local's slot — the reference emitted
            // `LDA #$00 / STA +N,SP` pairs the port did not.
            //
            // The VALUES were identical either way, since the AggExtract
            // overwrites the zero on the next instruction. Only a byte-for-byte
            // gate could see it, and only on a zero-filling target: arm64 was
            // clean throughout.
            lowerVarDecl(t);
            _localTypes.set((Hashable*)t.name(), (Object*)t.op());
            // The pre-scan gave the name a frame slot (it is `&`-taken, or
            // another declaration of the name needs one): the value goes into
            // the slot this declaration selected, as a plain declaration's
            // initialiser would. Binding the SSA name instead left every read
            // going to the slot, which could be a sibling block's array.
            IRPinned* dp = pinOf(t.name());
            if (dp != 0)
                {
                storeThrough(pinAddrNamed(dp, t.name()), fv);
                tupleWeakRelink(dp, t.name(), t.op(), fv);
                return;
                }
            _locals.set((Hashable*)t.name(), (Object*)fv);
            return;
            }
        if (t.kind() != (u16)nkIdent)
            {
            giveUp(String.withCString("tuple target shape"));
            return;
            }
        Object* existing = _locals.get((Hashable*)t.name());
        if (existing == 0)
            {
            // An address-taken local lives in a frame SLOT, not in the SSA
            // map: the extracted field is stored the way a plain assignment
            // would store it.
            IRPinned* p = pinOf(t.name());
            if (p == 0)
                {
                String* w = String.withCString("tuple target ");
                w.append(t.name());
                giveUp(w);
                return;
                }
            IRValue* addr = pinAddrNamed(p, t.name());
            // A weak slot owns nothing, so it has no old value to release —
            // and its payload is not zeroed at the declaration, so at -O0 the
            // release read frame litter (SIGBUS). As the reference, whose
            // strong locals never include a weak one.
            if (_strongLocals.has(t.name()) && !_weakLocals.has(t.name()))
                refOp(String.withCString("Release"),
                      loadThrough(addr, (String*)_pinAst.get((Hashable*)t.name())));
            storeThrough(addr, fv);
            tupleWeakRelink(p, t.name(), (String*)_pinAst.get((Hashable*)t.name()), fv);
            return;
            }
        if (_strongLocals.has(t.name()))
            refOp(String.withCString("Release"), (IRValue*)existing);
        _locals.set((Hashable*)t.name(), (Object*)fv);
        }

    // A tuple target that is an auto-zeroing slot (`weak:T@`, or a `^`) is
    // linked to its new referent the way a plain assignment links it, or the
    // slot never auto-zeroes (and its link words were left as the store found
    // them). The values of a multi-return call are +1: a weak slot owns
    // nothing, so the value is released after the register, as the weak
    // assignment does. As the reference (emitWeakLocalRegisterNamed).
    void tupleWeakRelink(IRPinned* p, String* name, String* pty, IRValue* fv)
        {
        if (pty == (String*)0)
            return;
        if (isBoundSig(stripQual(pty)))
            {
            registerBoundPair(pinAddrNamed(p, name), fv, pty);
            return;
            }
        if (!isWeakClassPtr(pty))
            return;
        IRValue* slotA = pinAddrNamed(p, name);
        weakOp(String.withCString("WeakUnregister"), slotA, (IRValue*)0);
        weakOp(String.withCString("WeakRegister"), slotA, fv);
        refOp(String.withCString("Release"), fv);
        }

    // A declaration either writes a frame slot or binds an SSA name. Which
    // one was settled by the pre-scan, before any of this ran.
    void lowerVarDecl(Node* n)
        {
        // A declaration REBINDS its name: save an outer binding first so the
        // scope's pop can restore it (finding #16), exactly as the reference
        // does at the top of lowerVarDecl:.
        // The outer binding's ownership is saved, not this one's: a `double
        // d` shadowing a `String* d` is no owned reference, and assigning it
        // released the double as the string (#1575). A strong declaration
        // marks itself again below. As the reference.
        if (!(n.hasFlag((u32)NF_STATIC) && !n.hasFlag((u32)NF_GLOBAL)))
            {
            saveShadow(n.name());
            _strongLocals.remove(n.name());
            // …and so is what the name's ARRAY or STRUCT owns: the pre-pass
            // keys those by name, so an inner `i32 a[2]` shadowing an outer
            // `T* a[2]` was taken for the array of owned pointers, its stores
            // released ints as objects, and the program crashed (#1586). Each
            // declaration says again what it owns, by the pre-pass's rules.
            String* dty = n.op();
            bool dagg = dty != 0 && (isArrayLike(dty) || structDeclFor(dty) != 0) && !Types.isPointer(dty);
            if (dagg && isArrayLike(dty) && isClassPointer(elementOf(dty)))
                _strongArray.set((Hashable*)n.name(), (Object*)dty);
            else
                _strongArray.remove((Hashable*)n.name());
            if (dagg && isArrayLike(dty) && isWeakSlot(elementOf(dty)))
                _weakArray.set((Hashable*)n.name(), (Object*)dty);
            else
                _weakArray.remove((Hashable*)n.name());
            if (dagg && (structHasClassField(dty) || (isArrayLike(dty) && structHasClassField(elementOf(dty)))))
                _strongStruct.set((Hashable*)n.name(), (Object*)dty);
            else
                _strongStruct.remove((Hashable*)n.name());
            }
        // `secret:` (#1605): wiped on every exit from this scope. A static
        // local lives for the program and is not. As the reference.
        if (n.hasSrc((u32)SRC_SECRET) && n.name() != (String*)0 && !n.hasFlag((u32)NF_GLOBAL)
            && !n.hasFlag((u32)NF_STATIC))
            noteSecret(n.name(), n.op());
        // A name declared more than once in a function has one slot per
        // declaration. Reaching a declaration moves the name onto the next of
        // them; every mention after it means that one.
        advancePinSlot(n);
        // A class value with an instance slot of its own is an instance for
        // as long as it is in scope, whatever an earlier declaration of the
        // name made it: a `T* t` (or `i32 t`) before it dropped the name's
        // class (#893's rule for the other order), and the inner `V t` was
        // then lowered as a null pointer and crashed (#1587). The outer
        // binding is saved above and comes back when the block closes.
        // Its slot may have gone with it (a name with one slot has no per-type
        // list to rebind from), so it is found among the name's slots.
        if (!(n.hasFlag((u32)NF_STATIC) && !n.hasFlag((u32)NF_GLOBAL)))
            {
            ClassInfo* dvc = valueClassOf(n.op());
            // A declaration that is not an instance makes the name no instance
            // while it is in scope: with a slot of its own now (#1588), reads
            // of a `Box* q` after a `tensor q` went through the pointer's slot
            // as if it held the tensor. The block's end restores the outer.
            if (dvc == 0)
                _valueClass.remove((Hashable*)n.name());
            if (dvc != 0 && _valueClass.get((Hashable*)n.name()) == 0)
                {
                IRPinned* dpin = pinOf(n.name());
                Object* seq = _pinSeq.get((Hashable*)n.name());
                if (dpin == 0 && seq != 0)
                    for (u32 i = (u32)0; i < ((Array*)seq).count(); i = i + (u32)1)
                        {
                        IRPinned* c = (IRPinned*)((Array*)seq).get(i);
                        if (c.ty().equals(_promoted.has(n.name()) ? dvc.selfPtr() : dvc.agg()))
                            {
                            dpin = c;
                            _pins.set((Hashable*)n.name(), (Object*)c);
                            _pinAst.set((Hashable*)n.name(), (Object*)n.op());
                            break;
                            }
                        }
                // The instance itself, or, when its address is taken (#604),
                // the reference to it on the heap.
                if (dpin != 0 && dpin.ty().equals(_promoted.has(n.name()) ? dvc.selfPtr() : dvc.agg()))
                    _valueClass.set((Hashable*)n.name(), (Object*)dvc);
                }
            }
        // Every declaration starts as no strong pinned slot; a class-pointer
        // one enrols itself once its slot is written (bug 584).
        _strongPins.remove((Hashable*)n.name());
        // A function-local `static` is backed by a persistent module GLOBAL,
        // not a frame slot: it keeps its value across calls and its
        // initialiser runs once, at load time, because the global's bytes are
        // written into the image rather than by code on entry. Registering it
        // under the local name routes every read and write through the paths a
        // global already has.
        if (n.hasFlag((u32)NF_STATIC) && !n.hasFlag((u32)NF_GLOBAL))
            {
            // A static local hides an outer variable of its name for its
            // scope, as any declaration does, and the outer one is back when
            // the block ends: the name's local bindings are saved and dropped,
            // so reads reach the static's global (#1604).
            saveShadow(n.name());
            dropLocalBinding(n.name());
            lowerStaticLocalDecl(n);
            return;
            }
        if (!n.hasFlag((u32)NF_GLOBAL) && refuseLargeArray(n.op()))
            return;
        // `T@ p = new T[N]` — remember N against the NAME. `.length` reads it
        // back rather than the runtime header: it is what the binding was made
        // with, and a local reassigned since simply drops out.
        if (n.kidCount() > (u32)0 && n.kid((u32)0).kind() == (u16)nkNew)
            {
            Node* ne = n.kid((u32)0);
            // `simd: T* p = new T[N]` — the allocation lands in a page-aligned
            // pointer, so the new is lowered through the aligned helper.
            if (n.ty() != 0 && Overload._isSimd(n.ty()))
                _newSimd = true;
            // `secret: T* p = new T[N]` (#1605): a secret array.
            if (n.hasSrc((u32)SRC_SECRET) && !n.hasFlag((u32)NF_GLOBAL) && !n.hasFlag((u32)NF_STATIC))
                _newSecret = true;
            if (ne.kidCount() > (u32)ne.num())
                {
                _constOk = true;
                i32 cnt = (i32)constEval(ne.kid((u32)0));
                if (_constOk && cnt >= (i32)0)
                    _heapArrayLen.set((Hashable*)n.name(), (Object*)Number.with((u32)cnt));
                }
            }
        // Whether the name is auto-zeroing is THIS declaration's type: a
        // `T* w` beside a `weak:T* w` in another block is no weak slot, and
        // was given the weak one's links and payload offset (#1610 family).
        // The block's end restores the outer.
        if (!(n.hasFlag((u32)NF_STATIC) && !n.hasFlag((u32)NF_GLOBAL)) && n.op() != 0)
            {
            if (isWeakSlot(n.op()))
                _weakLocals.add(n.name());
            else
                _weakLocals.remove(n.name());
            }
        // An auto-zeroing local is enrolled in the scope it is DECLARED in,
        // and its links are zeroed before anything can follow them.
        if (_weakLocals.has(n.name()))
            {
            weakLinkInit(n.name());
            noteStrongLocal(n.name());
            }
        // A struct local with an auto-zeroing FIELD needs its link words zeroed
        // too. An UNINITIALISED one already gets it for free — the whole-struct
        // zero-init walks every field, links included — so only the initialised
        // case is missing, and it is the one an aggregate COPY lands on.
        if (n.kidCount() > (u32)0)
            structWeakLinkInit(n.name(), n.op());
        // A PINNED declaration writes its slot: the address is formed
        // first, then the initialiser, then the store. There is no SSA
        // binding to make — the name IS the slot from here on.
        IRPinned* pin = pinOf(n.name());
        // A name declared as instances of two classes in two blocks is two
        // instances: from here on it is THIS declaration's class (#551).
        if (pin != 0 && _valueClass.get((Hashable*)n.name()) != 0 && valueClassOf(n.op()) != 0)
            _valueClass.set((Hashable*)n.name(), (Object*)valueClassOf(n.op()));
        // A name declared as an instance in one block and as anything else
        // in another (#893): the slot is the instance's, so this declaration
        // is an ordinary local until its scope closes, which restores the
        // instance. As the reference.
        else if (pin != 0 && _valueClass.get((Hashable*)n.name()) != 0)
            {
            // Only the instance's own slot goes: a declaration with a slot of
            // its own type (an outer `i32 x[2]` beside an inner `V x`) keeps
            // it, and only stops being the instance.
            bool instanceSlot = ((ClassInfo*)_valueClass.get((Hashable*)n.name())).agg().equals(pin.ty());
            _valueClass.remove((Hashable*)n.name());
            if (instanceSlot)
                {
                _pins.remove((Hashable*)n.name());
                _pinAst.remove((Hashable*)n.name());
                pin = (IRPinned*)0;
                }
            }
        if (pin != 0)
            {
            // A STACK instance is made into an object here rather than
            // written: there is nothing to store, only a slot to prepare.
            // A STACK instance is made into an object here rather than
            // written — and `Gadget g(42)` is still one: its kids are
            // CONSTRUCTOR ARGUMENTS, which the analyser turns into an
            // explicit `init` call of its own right after. Only a kid that
            // yields the CLASS is a value to store.
            Object* vco = _valueClass.get((Hashable*)n.name());
            if (vco != 0 && (n.kidCount() == (u32)0 || !isName(stripQual(n.kid((u32)0).ty()), n.op().cString())))
                {
                if (_promoted.has(n.name()))
                    setUpInstanceAt(allocPromoted(pin, (ClassInfo*)vco), (ClassInfo*)vco);
                else
                    setUpStackInstance(n.name(), (ClassInfo*)vco);
                enrolStack(n.name(), n.op(), false);
                return;
                }
            // Any initialiser yielding the class: a call's result, or another
            // instance, whose bytes are copied (owner, 2026-10-28).
            if (vco != 0 && n.kidCount() > (u32)0 && n.kid((u32)0).kind() != (u16)nkNew && valueClassOf(n.kid((u32)0).ty()) != 0
                && isInstanceSlot(pin))
                {
                _copyDest = n.name();
                _copyCtx = (u32)1;
                bool valueInited = valueClassInit(n.kid((u32)0), pin, (ClassInfo*)vco, false);
                _copyDest = (String*)0;
                _copyCtx = (u32)0;
                if (valueInited)
                    {
                    enrolStack(n.name(), n.op(), false);
                    return;
                    }
                if (_failed)
                    return;
                }
            if (n.kidCount() == (u32)0)
                {
                // An AGGREGATE cannot be zero-initialised by one Const —
                // there is no scalar constant of an Agg — so the slot is
                // simply left unwritten; sema requires a write before any
                // field is read. A scalar slot takes a Const #0.
                // The SLOT's type, not the declared one: an auto-zeroing
                // pointer's slot is the whole [prev, next, payload], and an
                // aggregate has no scalar zero to store.
                if (IRType.isAgg(pin.ty()))
                    {
                    // A struct local with no initialiser is zero-filled, as a
                    // stack class instance is (owner, 2026-10-24): the same
                    // stores as an empty `= {}`. As the reference.
                    if (structDeclFor(n.op()) != (Node*)0)
                        {
                        lowerAggregateByteList(pinAddr(pin), n.op(), Node.with((u16)nkBlock));
                        if (_failed)
                            return;
                        }
                    if (isArrayLike(n.op()) && isWeakSlot(elementOf(n.op())))
                        {
                        zeroWeakArrayLinks(pin, n.op());
                        noteStrongLocal(n.name());
                        }
                    if (_strongArray.get((Hashable*)n.name()) != 0)
                        {
                        strongArrayARC(n.name(), true);
                        noteStrongLocal(n.name());
                        }
                    if (_strongStruct.get((Hashable*)n.name()) != 0)
                        {
                        structFieldARC(n.name(), true);
                        noteStrongLocal(n.name());
                        }
                    // An ARRAY of a class is an array of references, and a
                    // local one has never been given storage for them: refused
                    // rather than lowered into a slot of no size (#551).
                    if (isArrayLike(n.op()) && valueClassOf(elementOf(n.op())) != 0)
                        {
                        String* w = String.withCString("a local array of class instances (`");
                        w.append(n.op());
                        w.appendCString("`) is not supported; declare an array of references (`");
                        w.append(stripQual(elementOf(n.op())));
                        w.appendCString("* ");
                        w.append(n.name());
                        w.appendCString("[N]`) instead");
                        // An ordinary error at the declaration, as the global
                        // one is, not an "unsupported" stop (#1564): at the
                        // statement's start, where the type is, not the name.
                        Node* at = n;
                        if (n.stmtLine() != (u32)0)
                            {
                            at = Node.with(n.kind());
                            at.setPos(n.stmtFileId(), n.stmtLine(), n.stmtCol());
                            }
                        errorAtNode(w, at);
                        }
                    return;
                    }
                IRValue* a = pinAddr(pin);
                Array* zops = new Array();
                zops.add((Object*)IROperand.immI((i32)0, pin.ty()));
                IRValue* z = emit(String.withCString("Const"), pin.ty(), zops);
                storeThrough(a, z);
                enrolStrongPin(n.name(), n.op());
                return;
                }
            bool wasRange = n.kid((u32)0).kind() == (u16)nkRange;
            Node* ini = expandRange(n.kid((u32)0), n.op());
            if (_failed)
                return;
            // A range that does not fill its array: the tail zero-fills as a
            // short `{ … }` does, but `u8 a[10] = 0..9;` looks exact and is
            // not (`..` excludes its end). The reference's warning, at the
            // declaration (bug 612).
            if (wasRange && isArrayLike(n.op()) && ini.kind() == (u16)nkBlock)
                {
                u32 count = ini.kidCount();
                u32 declared = arrayCount(n.op());
                if (declared > (u32)0 && count != declared)
                    {
                    String* w = String.withCString("range initialiser supplies ");
                    w.append(String.withU32(count));
                    w.appendCString(count == (u32)1 ? " value" : " values");
                    w.appendCString(" for an array of ");
                    w.append(String.withU32(declared));
                    w.appendCString(" — the rest zero-fill");
                    if (count > declared)
                        w.appendCString(" (and the extras are dropped)");
                    warnAtNode(String.withCString("range-init-count"), w, n);
                    }
                }
            // An AGGREGATE's byte-list writes elements or fields; a scalar's
            // with a runtime entry writes bytes. Both form their own address,
            // so neither goes through the scalar store below.
            if (ini.kind() == (u16)nkBlock && (isArrayLike(n.op()) || structDeclFor(n.op()) != 0))
                {
                // A RANGE names the array by its bare name, which DECAYS —
                // the address comes out typed as a pointer to the element, so
                // there is nothing to re-cast.
                // A strong array of class pointers owns its initial values
                // and releases them at the end of the scope, as it does
                // values stored into it later (#1987).
                bool strongArr = isArrayLike(n.op()) && _strongArray.get((Hashable*)n.name()) != 0;
                _strongListInit = strongArr;
                lowerAggregateByteList(
                    wasRange && isArrayLike(n.op()) ? arrayDecayAddr(n.name(), pin)
                                                    : pinAddr(pin),
                    n.op(), ini);
                _strongListInit = false;
                if (_failed)
                    return;
                if (strongArr)
                    noteStrongLocal(n.name());
                return;
                }
            if (ini.kind() == (u16)nkBlock && byteListStorable(n.op()) && !byteListAllConstant(ini))
                {
                lowerScalarByteListStores(ini, pin, n.op());
                return;
                }
            // A strong STRUCT is enrolled for teardown whether or not it was
            // initialised here: what it owns at scope exit is the question,
            // and an initialised one owns just as much.
            if (_strongStruct.get((Hashable*)n.name()) != 0)
                noteStrongLocal(n.name());
            IRValue* a = pinAddrNamed(pin, n.name());
            IRValue* pv = (IRValue*)0;
            if (ini.kind() == (u16)nkBlock)
                {
                pv = lowerScalarByteList(ini, n.op());
                }
            else
                {
                pv = lowerExpr(ini);
                if (_failed)
                    return;
                pv = coerce(pv, ini.ty(), n.op());
                }
            if (_failed)
                return;
            // A strong pinned slot owns what it holds: a borrowed initialiser
            // is retained, an owned one adopted (storeThrough consumes it).
            if (isClassPointer(n.op()) && ini.kind() != (u16)nkBlock
             && rhsIsBorrowed(ini) && isAnyClassPointer(ini.ty()))
                refOp(String.withCString("Retain"), pv);
            storeThrough(a, pv);
            // A secret local's object moves into secret storage (#1605).
            if (n.hasSrc((u32)SRC_SECRET) && ini.kind() != (u16)nkBlock)
                emitSecretMark(pv, n.op());
            // `S c = a;` of a struct that owns class references gives c a
            // second reference to each, as `c = a` does: retained here, since
            // c's scope exit releases them (#757). A struct a call made
            // arrives owned.
            if (structDeclFor(n.op()) != (Node*)0 && _strongStruct.get((Hashable*)n.name()) != 0
                && (structOwnsClassPointer(n.op()) || typeHoldsInstance(n.op())) && isStructCopySource(ini))
                {
                IRValue* sa = aggregateAddr(ini);
                if (_failed)
                    return;
                structFieldsAt(sa, n.op(), false, true);
                }
            if (ini.kind() != (u16)nkBlock)
                enrolStrongPin(n.name(), n.op());
            // `S b = a;` copied a whole struct, link words and all, without
            // linking the destination — so the copy tested true after its
            // referent died.
            relinkWeakSlotsAfterCopy(a, n.op());
            // The slot's address is formed again rather than reused: the
            // register runs as its own step, and so reads the slot the same
            // way any later access would.
            //
            // It is NOT formed when nothing is registered. A statically-widened
            // function needs no entry — its recv word is a code address that
            // never dies — and forming the address for a registration that does
            // not happen leaves an AddrOf + FieldAddr nothing consumes. This
            // used to form it regardless, to match the reference, which had the
            // same dead pair; the reference stopped emitting it (bug 087) and
            // this is the matching half.
            if (isBoundSig(stripQual(n.op())))
                {
                if (!isWidenedFn(ini))
                    registerBoundPair(pinAddrNamed(pin, n.name()), pv, n.op());
                }
            else if (isWeakClassPtr(n.op()))
                {
                // A `weak:T@` LOCAL is enrolled the same way an ivar is: the
                // side table learns the (referent → slot) pair so the slot
                // reads null the moment the referent dies. Unregister first,
                // because the slot may already be on a chain.
                IRValue* slotA = pinAddrNamed(pin, n.name());
                weakOp(String.withCString("WeakUnregister"), slotA, (IRValue*)0);
                weakOp(String.withCString("WeakRegister"), slotA, pv);
                // A weak local owns nothing: a +1 initialiser the store adopted
                // must be released here, after the register, or it leaks — the
                // slot is only unregistered at scope exit, never released (bug
                // 153). Release lands after WeakRegister so the auto-zero nils
                // the slot if this was the last strong reference. Borrowed owns
                // nothing.
                if (ini != 0 && !rhsIsBorrowed(ini))
                    refOp(String.withCString("Release"), pv);
                }
            return;
            }
        if (n.kidCount() == (u32)0)
            {
            // No initialiser and no slot: bind the name to a zero of its
            // declared type, so a read before the first write is defined.
            // A pointer's zero is a null it has to be CAST to — an IntToPtr
            // of a u16 zero, not a Const with a pointer type.
            String* dt = n.op();
            IRValue* z = (IRValue*)0;
            if (Types.isPointer(dt))
                {
                Array* cops = new Array();
                cops.add((Object*)IROperand.immI((i32)0, String.withCString("U16")));
                IRValue* c = emit(String.withCString("Const"), String.withCString("U16"), cops);
                Array* iops = new Array();
                iops.add((Object*)IROperand.useVal(c));
                z = emit(String.withCString("IntToPtr"), irType(dt), iops);
                }
            else
                {
                Array* cops = new Array();
                cops.add((Object*)IROperand.immI((i32)0, irType(dt)));
                z = emit(String.withCString("Const"), irType(dt), cops);
                }
            if (_failed)
                return;
            // An uninitialised strong slot still OWNS whatever it is later
            // given, so it is enrolled here — and its null start is what makes
            // the first release-of-old a no-op rather than a free of whatever
            // the stack happened to hold.
            if (isClassPointer(dt))
                noteStrongLocal(n.name());
            _locals.set((Hashable*)n.name(), (Object*)z);
            _localTypes.set((Hashable*)n.name(), (Object*)dt);
            return;
            }
        // An all-constant byte-list needs no storage at all: it IS a Const.
        if (n.kid((u32)0).kind() == (u16)nkBlock)
            {
            IRValue* blv = lowerScalarByteList(n.kid((u32)0), n.op());
            if (_failed)
                return;
            _locals.set((Hashable*)n.name(), (Object*)blv);
            _localTypes.set((Hashable*)n.name(), (Object*)n.op());
            return;
            }
        IRValue* v = lowerExpr(n.kid((u32)0));
        if (_failed)
            return;
        IRValue* made = v;
        v = coerce(v, n.kid((u32)0).ty(), n.op());
        // A strong slot OWNS what it holds. `new T()` transfers a +1 the slot
        // adopts, so it needs no Retain; every other initialiser borrows, and
        // a borrowed reference has to be retained or the slot outlives it.
        if (isClassPointer(n.op()))
            {
            // The retain is on the RIGHT-HAND SIDE's own type, not the slot's.
            // Since task #25, `va_arg(ap, Object*)` types as `Object*` (a
            // borrowed reference from the caller's frame, retained here like
            // any other); only an UNTYPED `va_arg_ptr` still yields `u8@` —
            // bytes, with no reference to take a claim on.
            if (rhsIsBorrowed(n.kid((u32)0)))
                {
                if (isAnyClassPointer(n.kid((u32)0).ty()))
                    refOp(String.withCString("Retain"), v);
                }
            else
                {
                consumeOwnedTemp(v);
                }
            noteStrongLocal(n.name());
            }
        // The local now REFERENCES this value, so it adopts it even when the
        // slot is not a strong class pointer — `Box b = new Box()`, where `b`
        // is declared `Box` and not `Box@`. Releasing it at the end of the
        // statement would free something the next line reads; for a non-strong
        // slot the worst case the other way is a leak.
        consumeOwnedTemp(v);
        _locals.set((Hashable*)n.name(), (Object*)v);
        _localTypes.set((Hashable*)n.name(), (Object*)n.op());
        // A name bound straight to a call's by-value result slot owns it.
        consumeFresh(made);
        if (consumeValueTemp(made))
            enrolStack(n.name(), n.op(), true);
        }

    // The module symbol a global NAME stands for. Ordinarily itself; for a
    // function-local `static` the mangled one that keeps it apart from every
    // other function's local of the same name.
    String* globalSymName(String* name)
        {
        Object* m = _staticLocalName.get((Hashable*)name);
        return m == 0 ? name : (String*)m;
        }

    void clearStaticLocals(void)
        {
        if (_staticLocalName == 0)
            {
            _staticLocalName = new Map();
            return;
            }
        Array* ks = _staticLocalName.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            _globals.remove((Hashable*)(String*)ks.get(i));
        _staticLocalName = new Map();
        }

    // Forget what a name means as a local, for a declaration that makes it
    // something else in this scope (#1604). saveShadow has kept it.
    void dropLocalBinding(String* name)
        {
        _locals.remove((Hashable*)name);
        _localTypes.remove((Hashable*)name);
        _strongLocals.remove(name);
        _weakLocals.remove(name);
        _strongArray.remove((Hashable*)name);
        _weakArray.remove((Hashable*)name);
        _strongStruct.remove((Hashable*)name);
        _pins.remove((Hashable*)name);
        _pinAst.remove((Hashable*)name);
        _strongPins.remove((Hashable*)name);
        _heapArrayLen.remove((Hashable*)name);
        _arrayElem.remove((Hashable*)name);
        _valueClass.remove((Hashable*)name);
        }

    void lowerStaticLocalDecl(Node* n)
        {
        String* mangled = String.withCString("__sl_");
        mangled.appendFormat("%lu_", _staticLocals);
        mangled.append(n.name());
        _staticLocals = _staticLocals + (u32)1;
        IRSymbol* g = IRSymbol.dataGlobal(mangled, irType(n.op()));
        if (n.kidCount() > (u32)0)
            {
            Array* bytes = foldInitialiser(n.kid((u32)0), n.op());
            if (refuseBigZeroTail(n, bytes))
                return;
            if (bytes != 0)
                g.setBytes(bytes);
            }
        _m.addSym(g);
        _globals.set((Hashable*)n.name(), (Object*)n.op());
        _staticLocalName.set((Hashable*)n.name(), (Object*)mangled);
        }

    // ── inline assembly ──────────────────────────────────────────────────
    // The body is OPAQUE to the IR: it goes into the module's constant pool as
    // text and the instruction carries a reference to it, so nothing between
    // here and the backend has to understand a word of it. What the lowering
    // DOES have to do is bind names — an identifier naming a pinned local
    // becomes a `{{XTLOCAL:n}}` token the backend resolves to that local's
    // storage. Without it the name leaks as an undefined symbol and assembles
    // to address zero, silently.
    void lowerAsm(Node* n)
        {
        String* joined = String.withCString("");
        for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
            {
            if (i > (u32)0)
                joined.appendByte((u8)10);
            joined.append(n.kid(i).name());
            }
        String* text = bindAsmNames(joined);
        if (_failed)
            return;

        Array* bytes = new Array();
        for (u32 i = (u32)0; i < text.byteLength(); i = i + (u32)1)
            bytes.add((Object*)Number.with((u32)text.byteAt(i)));
        u32 cid = _m.addConst(bytes);

        IRInsn* a = IRInsn.with(String.withCString("Asm"));
        a.add(IROperand.cpool(cid));
        // The clobber mask: -1 (I16) is "unstated"; a `: clobbers(...)` list is
        // its registers' bits (Node.asmClobberBit), I64 (#834).
        if (n.op() != (String*)0 && n.op().equals(String.withCString("clobbers")))
            {
            a.add(IROperand.immI(n.num(), String.withCString("I64")));
            asmClobberWarn(joined, n.num(), n);
            }
        else
            a.add(IROperand.immI((i32)-1, String.withCString("I16")));
        a.add(IROperand.useVal(_mem));
        IRValue* nm = new IRValue(String.withCString("Mem"));
        a.setMemRes(nm);
        _blk.add(a);
        _mem = nm;
        }

    // A block with a clobbers list that names a callee-saved register the list
    // does not: warned once per register (#834; -Wno-asm-clobbers). A block
    // with no list says nothing (it may save its own). The registers every
    // OS of the architecture preserves, by any width's name: arm64 x19-x28
    // (w19-w28) and d8-d15 (b, h, s, q and v); x86-64 rbx and r12-r15. Not
    // bl (arm64's branch-with-link) nor Windows' rdi, rsi and xmm6-xmm15,
    // which System V does not preserve. As the reference.
    void asmClobberWarn(String* text, i64 mask, Node* at)
        {
        Set* said = new Set();
        u32 i = (u32)0;
        while (i < text.byteLength())
            {
            u8 c = text.byteAt(i);
            if (c == (u8)';' || (c == (u8)'/' && i + (u32)1 < text.byteLength() && text.byteAt(i + (u32)1) == (u8)'/'))
                {
                while (i < text.byteLength() && text.byteAt(i) != (u8)10)
                    i = i + (u32)1;
                continue;
                }
            if (!isAsmWordByte(c))
                {
                i = i + (u32)1;
                continue;
                }
            u32 st = i;
            while (i < text.byteLength() && isAsmWordByte(text.byteAt(i)))
                i = i + (u32)1;
            if (st > (u32)0 && (text.byteAt(st - (u32)1) == (u8)'.' || text.byteAt(st - (u32)1) == (u8)'$'))
                continue;
            String* reg = asmCalleeSavedName(text.substringBytes(st, i - st));
            if (reg == 0 || said.contains((Hashable*)reg))
                continue;
            i32 bit = Node.asmClobberBit(reg);
            if (bit < (i32)0 || ((mask >> (i64)bit) & (i64)1) != (i64)0)
                continue;
            said.add((Hashable*)reg);
            String* m = String.withCString("this asm block names ");
            m.append(reg);
            m.appendCString(", a callee-saved register its clobbers list does not include; add it, or save and restore it in the block");
            warnAtNode(String.withCString("asm-clobbers"), m, at);
            }
        }

    static bool isAsmWordByte(u8 c)
        {
        return (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z') || (c >= (u8)'0' && c <= (u8)'9') || c == (u8)'_';
        }

    // The callee-saved register a word in an asm block names, by its 64-bit
    // (arm64 x, d) or full (x86-64) name, or 0 (asmClobberWarn).
    static String* asmCalleeSavedName(String* w)
        {
        u32 n = w.byteLength();
        if (n < (u32)2 || n > (u32)4)
            return (String*)0;
        u8 c0 = w.byteAt((u32)0);
        String* rest = w.substringBytes((u32)1, n - (u32)1);
        u32 num = (u32)0;
        bool digits = rest.byteLength() > (u32)0;
        for (u32 k = (u32)0; k < rest.byteLength(); k = k + (u32)1)
            {
            u8 d = rest.byteAt(k);
            if (d < (u8)'0' || d > (u8)'9')
                digits = false;
            else
                num = num * (u32)10 + (u32)(d - (u8)'0');
            }
        if (digits && rest.byteAt((u32)0) != (u8)'0')
            {
            if ((c0 == (u8)'x' || c0 == (u8)'w') && num >= (u32)19 && num <= (u32)28)
                return String.withFormat("x%u", num);
            if ((c0 == (u8)'d' || c0 == (u8)'s' || c0 == (u8)'h' || c0 == (u8)'b' || c0 == (u8)'q' || c0 == (u8)'v')
                && num >= (u32)8 && num <= (u32)15)
                return String.withFormat("d%u", num);
            }
        if (w.equals(String.withCString("rbx")) || w.equals(String.withCString("ebx")) || w.equals(String.withCString("bx"))
            || w.equals(String.withCString("bh")))
            return String.withCString("rbx");
        if (c0 == (u8)'r' && n >= (u32)3 && w.byteAt((u32)1) == (u8)'1' && w.byteAt((u32)2) >= (u8)'2' && w.byteAt((u32)2) <= (u8)'5'
            && (n == (u32)3 || (n == (u32)4 && (w.byteAt((u32)3) == (u8)'d' || w.byteAt((u32)3) == (u8)'w' || w.byteAt((u32)3) == (u8)'b'))))
            return w.substringBytes((u32)0, (u32)3);
        return (String*)0;
        }

    String* bindAsmNames(String* src)
        {
        String* out = String.withCString("");
        u32 i = (u32)0;
        while (i < src.byteLength())
            {
            u8 c = src.byteAt(i);
            if (c == (u8)';')
                {
                // A comment runs to end of line and is copied verbatim.
                while (i < src.byteLength())
                    {
                    u8 d = src.byteAt(i);
                    out.appendByte(d);
                    i = i + (u32)1;
                    if (d == (u8)10)
                        break;
                    }
                continue;
                }
            if (!isIdentStart(c))
                {
                out.appendByte(c);
                i = i + (u32)1;
                continue;
                }
            u32 start = i;
            while (i < src.byteLength() && isIdentChar(src.byteAt(i)))
                i = i + (u32)1;
            String* ident = src.substringBytes(start, i - start);
            IRPinned* p = pinOf(ident);
            if (p == 0)
                {
                out.append(asmBinding(ident));
                continue;
                }
            // A byte-extraction operator right before a SCALAR local selects
            // one byte of its VALUE, and the token has to say which. An ARRAY
            // local decays to its ADDRESS, so `<buf` is the low byte of that
            // address — the ordinary `#<symbol` immediate the plain token
            // already produces. Treating an array like a scalar hands the
            // pointer buf[0..1] instead of &buf.
            i32 sel = _arrayElem.get((Hashable*)ident) != 0
                          ? (i32)-1
                          : byteSelectAtEnd(out);
            if (sel >= (i32)0)
                {
                // Drop the operator, the whitespace before it and a preceding
                // `#` immediate marker, then re-separate the mnemonic from
                // the token.
                u32 cut = endOfText(out);
                cut = cut - (sel == (i32)3 ? (u32)3 : (sel == (i32)2 ? (u32)2 : (u32)1));
                if (cut > (u32)0 && out.byteAt(cut - (u32)1) == (u8)'#')
                    cut = cut - (u32)1;
                out = out.substringBytes((u32)0, cut);
                if (out.byteLength() > (u32)0 && out.byteAt(out.byteLength() - (u32)1) != (u8)' ' && out.byteAt(out.byteLength() - (u32)1) != (u8)9)
                    out.appendByte((u8)' ');
                out.appendCString("{{XTLOCALB:");
                out.appendFormat("%lu:%ld", printIdOf(p.val()), sel);
                out.appendCString("}}");
                continue;
                }
            out.appendCString("{{XTLOCAL:");
            out.appendFormat("%lu", printIdOf(p.val()));
            out.appendCString("}}");
            }
        return out;
        }

    // A name in an asm body that is NOT a pinned local. Four things it can
    // still be, and each becomes something the assembler can write down:
    //
    //   `__self`          the receiver pointer, staged the way a local is
    //   a bare IVAR       of a STATIC class, whose fields live in the
    //                     class's own `__sdata_` block rather than in an
    //                     instance — the name would otherwise leak as an
    //                     undefined symbol and assemble to $0000
    //   `_ivar_<C>_<F>`   any class's field OFFSET, as a literal
    //   `_sizeof_<C>`     any class's instance SIZE, as a literal
    //
    // Anything else is an opcode, a label or a symbol, and passes through.
    String* asmBinding(String* ident)
        {
        if (isName(ident, "__self") && _self != 0)
            {
            String* t = String.withCString("{{XTLOCAL:");
            t.appendFormat("%lu", printIdOf(_self));
            t.appendCString("}}");
            return t;
            }
        if (_staticSelfClass != 0 && _curClass != 0)
            {
            Object* idx = _curClass.ivarIndex().get((Hashable*)ident);
            if (idx != 0)
                {
                String* t = String.withCString("{{XTIVAR:");
                t.appendFormat("%lu:%lu", symbolIndexOf(staticDataSymbol(_curClass)),
                               ivarByteOffset(_curClass, ((Number*)idx).asU32()));
                t.appendCString("}}");
                return t;
                }
            }
        if (ident.hasPrefix(String.withCString("_sizeof_")))
            {
            ClassInfo* ci = classFor(ident.substringFromByte((u32)8));
            if (ci != 0)
                {
                String* t = String.withCString("");
                t.appendFormat("%lu", layoutSizeOf(ci.agg()));
                return t;
                }
            }
        if (ident.hasPrefix(String.withCString("_ivar_")))
            {
            String* rest = ident.substringFromByte((u32)6);
            // The class name runs to the LAST underscore, so a field whose
            // own name has one still parses when the class name does not.
            for (u32 k = rest.byteLength(); k > (u32)0; k = k - (u32)1)
                {
                if (rest.byteAt(k - (u32)1) != (u8)'_')
                    continue;
                ClassInfo* ci = classFor(rest.substringBytes((u32)0, k - (u32)1));
                if (ci == 0)
                    continue;
                Object* idx = ci.ivarIndex().get((Hashable*)rest.substringFromByte(k));
                if (idx == 0)
                    continue;
                String* t = String.withCString("");
                t.appendFormat("%lu", ivarByteOffset(ci, ((Number*)idx).asU32()));
                return t;
                }
            }
        return ident;
        }

    u32 symbolIndexOf(String* name)
        {
        for (u32 i = (u32)0; i < _m.syms().count(); i = i + (u32)1)
            if (((IRSymbol*)_m.syms().get(i)).name().equals(name))
                return i;
        return (u32)0;
        }

    u32 ivarByteOffset(ClassInfo* ci, u32 fieldIndex)
        {
        String* agg = ci.agg();
        u32 id = (u32)0;
        for (u32 i = (u32)4; i < agg.byteLength(); i = i + (u32)1)
            {
            u8 c = agg.byteAt(i);
            if (c < (u8)'0' || c > (u8)'9')
                break;
            id = id * (u32)10 + (u32)(c - (u8)'0');
            }
        if (id >= _m.layouts().count())
            return (u32)0;
        return ((IRLayout*)_m.layouts().get(id)).offsetAt(fieldIndex);
        }

    // Which byte a trailing `<` / `>` / `>>` / `>>>` selects, or -1 for none.
    i32 byteSelectAtEnd(String* s)
        {
        u32 e = endOfText(s);
        if (e == (u32)0)
            return (i32)-1;
        if (e >= (u32)3 && s.byteAt(e - (u32)1) == (u8)'>' && s.byteAt(e - (u32)2) == (u8)'>' && s.byteAt(e - (u32)3) == (u8)'>')
            return (i32)3;
        if (e >= (u32)2 && s.byteAt(e - (u32)1) == (u8)'>' && s.byteAt(e - (u32)2) == (u8)'>')
            return (i32)2;
        if (s.byteAt(e - (u32)1) == (u8)'>')
            return (i32)1;
        if (s.byteAt(e - (u32)1) == (u8)'<')
            return (i32)0;
        return (i32)-1;
        }

    u32 endOfText(String* s)
        {
        u32 i = s.byteLength();
        while (i > (u32)0 && (s.byteAt(i - (u32)1) == (u8)' ' || s.byteAt(i - (u32)1) == (u8)9))
            i = i - (u32)1;
        return i;
        }

    // The number the printer will give this value. Params come first, then the
    // pinned locals — so both are known before a single instruction is
    // numbered, which is what lets an asm body name one.
    u32 printIdOf(IRValue* v)
        {
        u32 next = (u32)0;
        for (u32 i = (u32)0; i < _fn.params().count(); i = i + (u32)1)
            {
            if ((IRValue*)_fn.params().get(i) == v)
                return next;
            next = next + (u32)1;
            }
        for (u32 i = (u32)0; i < _fn.pinned().count(); i = i + (u32)1)
            {
            if (((IRPinned*)_fn.pinned().get(i)).val() == v)
                return next;
            next = next + (u32)1;
            }
        // …and an ordinary INSTRUCTION result, which an asm body can also
        // name: a static method's `__self` is the AddrOf of the class's own
        // storage block, and that is an instruction like any other. Counted
        // the way the printer counts, so the number the body carries is the
        // number the text will show.
        for (u32 b = (u32)0; b < _fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* blk = (IRBlock*)_fn.blocks().get(b);
            for (u32 i = (u32)0; i < blk.phis().count(); i = i + (u32)1)
                {
                IRInsn* ph = (IRInsn*)blk.phis().get(i);
                if (ph.res() == v)
                    return next;
                if (ph.res() != 0)
                    next = next + (u32)1;
                }
            for (u32 i = (u32)0; i < blk.insns().count(); i = i + (u32)1)
                {
                IRInsn* ins = (IRInsn*)blk.insns().get(i);
                if (ins.res() == v)
                    return next;
                if (ins.res() != 0)
                    next = next + (u32)1;
                if (ins.memRes() == v)
                    return next;
                if (ins.memRes() != 0)
                    next = next + (u32)1;
                }
            }
        return (u32)0;
        }

    // …transitively. A struct that embeds another which owns a reference owns
    // it too, one level removed.
    bool structHasClassField(String* ty)
        {
        return structHasTrackedField(ty);
        }

    // Walk the struct's class-reference fields, in declaration order, doing
    // the same thing to each.
    void structAdoptARC(Node* lhs, Node* rhs)
        {
        if (lhs.kind() != (u16)nkIdent)
            return;
        if (pinOf(lhs.name()) == (IRPinned*)0)
            return;
        if (_strongStruct.get((Hashable*)lhs.name()) == 0)
            return;
        if (isStructCopySource(rhs))
            return;
        structFieldARC(lhs.name(), false);
        structFieldARC(lhs.name(), true);
        }

    void structElemAdoptARC(Node* lhs, IRValue* addr, Node* rhs)
        {
        if (lhs.kind() != (u16)nkSubscript)
            return;
        if (lhs.kid((u32)0).kind() != (u16)nkIdent)
            return;
        Object* ty = _strongStruct.get((Hashable*)lhs.kid((u32)0).name());
        if (ty == 0)
            return;
        String* elem = elementOf((String*)ty);
        if (structDeclFor(elem) == 0)
            return;
        // A struct COPIED in from a place keeps what it holds: the element
        // retains the source's fields, then lets go of its old occupant's —
        // in that order, so `s[0] = s[0]` frees nothing (#1624). Before, the
        // element took the fields unretained and the source's release freed
        // them under it.
        if (isStructCopySource(rhs))
            {
            IRValue* srcAddr = aggregateAddr(rhs);
            if (_failed)
                return;
            structFieldsAt(srcAddr, elem, false, true);
            structFieldsAt(addr, elem, false);
            return;
            }
        structFieldsAt(addr, elem, false);
        structFieldsAt(addr, elem, true);
        }

    void structCopyARC(String* dst, Node* src)
        {
        Object* st = _strongStruct.get((Hashable*)dst);
        if (st == 0 || !isStructCopySource(src))
            return;
        IRValue* srcAddr = aggregateAddr(src);
        if (_failed)
            return;
        structFieldsAt(srcAddr, (String*)st, false, true);
        structFieldARC(dst, false);
        }

    // Only a NAME or a member reads as a struct being copied FROM: anything
    // else is a value the callee made, and its fields arrive owned.
    bool isStructCopySource(Node* rhs)
        {
        // An ELEMENT of an array of structs is read in place too (#1624):
        // taken for a fresh value, `b = s[0]` kept fields it never retained.
        return rhs != 0 && (rhs.kind() == (u16)nkIdent || rhs.kind() == (u16)nkMember
                            || (rhs.kind() == (u16)nkSubscript && !rhs.hasFlag((u32)NF_OPCALL)));
        }

    // Every element of a class-pointer array, in order for the zeroing and in
    // REVERSE for the teardown — the same LIFO a scope's locals get, for the
    // same reason: a release can run the referent's dealloc, which may read
    // whatever else is still live. The base address is re-formed per element.
    void strongArrayARC(String* name, bool zero)
        {
        Object* tyo = _strongArray.get((Hashable*)name);
        if (tyo == 0)
            return;
        IRPinned* p = pinOf(name);
        if (p == 0)
            return;
        String* ty = (String*)tyo;
        String* elem = elementOf(ty);
        String* elemPtr = ptrTo(irType(elem));
        u32 count = arrayCount(ty);
        for (u32 k = (u32)0; k < count; k = k + (u32)1)
            {
            u32 e = zero ? k : count - (u32)1 - k;
            Array* bo = new Array();
            bo.add((Object*)IROperand.useVal(p.val()));
            IRValue* base = emit(String.withCString("AddrOf"), elemPtr, bo);
            IRValue* ea = byteSlotAddr(base, e, elemPtr);
            if (zero)
                {
                Array* zo = new Array();
                zo.add((Object*)IROperand.immI((i32)0, String.withCString("U16")));
                IRValue* z = emit(String.withCString("Const"), String.withCString("U16"), zo);
                Array* io = new Array();
                io.add((Object*)IROperand.useVal(z));
                storeThrough(ea, emit(String.withCString("IntToPtr"), irType(elem), io));
                }
            else
                {
                refOp(String.withCString("Release"), loadThrough(ea, elem));
                }
            }
        }

    void structFieldARC(String* name, bool zero)
        {
        Object* tyo = _strongStruct.get((Hashable*)name);
        if (tyo == 0)
            return;
        IRPinned* p = pinOf(name);
        if (p == 0)
            return;
        String* ty = (String*)tyo;
        // An ARRAY of them: one pass per element, addressed through the
        // array's own decay, then the same field walk inside each.
        if (isArrayLike(ty))
            {
            String* elem = elementOf(ty);
            String* elemPtr = ptrTo(irType(elem));
            u32 count = arrayCount(ty);
            // The base is taken ONCE and indexed per element — it is the same
            // address every time round, and re-forming it says otherwise.
            Array* bo = new Array();
            bo.add((Object*)IROperand.useVal(p.val()));
            IRValue* ab = emit(String.withCString("AddrOf"), elemPtr, bo);
            for (u32 e = (u32)0; e < count; e = e + (u32)1)
                structFieldsAt(byteSlotAddr(ab, e, elemPtr), elem, zero);
            return;
            }
        // The LINK words are nulled in a pass of their own, before the field
        // walk and off its own address: a frame slot's memory is whatever it
        // last held, and the first unregister would otherwise follow a garbage
        // pointer and write through it.
        if (zero)
            zeroWeakLinks(p, ty);
        // …and the field walk only when there is a field for it to touch.
        // Forming the struct's address for a walk that emits nothing leaves a
        // dangling AddrOf behind.
        if (structFieldsWouldEmit(ty, zero))
            structFieldsAt(pinAddr(p), ty, zero);
        }

    // Does a field walk of this struct emit anything? Zeroing touches only
    // owned pointers; a teardown also unregisters the auto-zeroing ones.
    bool structFieldsWouldEmit(String* ty, bool zero)
        {
        Node* st = structDeclFor(ty);
        if (st == 0)
            return false;
        for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
            {
            String* ft = st.kid(i).op();
            if (isClassPointer(ft))
                return true;
            // A weak class POINTER's payload is nulled too — it is a scalar
            // and has a zero. A `^` payload is a PAIR and has none, so
            // zeroing skips it and only its link words are written.
            if (isWeakClassPtr(ft))
                return true;
            // An instance held by value is set up, or torn down when it owns
            // something (#756).
            ClassInfo* fvc = valueIvarClass(ft);
            if (fvc != 0 && (zero || stackDeallocSym(fvc) != (String*)0))
                return true;
            if (structDeclFor(ft) != 0 && structFieldsWouldEmit(ft, zero))
                return true;
            // An ARRAY of class pointers, or of structs holding them: the walk
            // takes each element (#1658). As the reference.
            if (isArrayLike(ft))
                {
                String* el = elementOf(ft);
                if (isClassPointer(el) || isWeakClassPtr(el))
                    return true;
                if (structDeclFor(el) != 0 && structFieldsWouldEmit(el, zero))
                    return true;
                }
            }
        return false;
        }

    // Every element of an array of auto-zeroing slots gets its links nulled:
    // a frame slot's memory is whatever it last held, and the first unregister
    // would otherwise follow a garbage pointer and write through it. The base
    // address is formed per element, each with its own slot layout — which is
    // what the original does.
    // Every element's chain entry comes out at scope exit, in REVERSE order —
    // the same LIFO a scope's locals get, and for the same reason.
    void weakArrayUnregister(String* name)
        {
        Object* tyo = _weakArray.get((Hashable*)name);
        if (tyo == 0)
            return;
        IRPinned* p = pinOf(name);
        if (p == 0)
            return;
        String* ty = (String*)tyo;
        String* elem = elementOf(ty);
        u32 n = arrayCount(ty);
        for (u32 k = (u32)0; k < n; k = k + (u32)1)
            {
            u32 e = n - (u32)1 - k;
            String* slotPtr = ptrTo(weakSlotAggOf(elem));
            Array* bo = new Array();
            bo.add((Object*)IROperand.useVal(p.val()));
            IRValue* base = emit(String.withCString("AddrOf"), slotPtr, bo);
            IRValue* ea = byteSlotAddr(base, e, slotPtr);
            weakOp(String.withCString("WeakUnregister"),
                   fieldAddr(ea, (u32)2, ptrTo(irType(elem))), (IRValue*)0);
            }
        }

    void zeroWeakArrayLinks(IRPinned* p, String* ty)
        {
        String* elem = elementOf(ty);
        u32 n = arrayCount(ty);
        String* link = ptrTo(String.withCString("Void"));
        // ONE null, ahead of every address it is written through.
        Array* zo = new Array();
        zo.add((Object*)IROperand.immI((i32)0, link));
        IRValue* z = emit(String.withCString("Const"), link, zo);
        for (u32 e = (u32)0; e < n; e = e + (u32)1)
            {
            String* slotPtr = ptrTo(weakSlotAggOf(elem));
            Array* bo = new Array();
            bo.add((Object*)IROperand.useVal(p.val()));
            IRValue* base = emit(String.withCString("AddrOf"), slotPtr, bo);
            IRValue* ea = byteSlotAddr(base, e, slotPtr);
            storeThrough(fieldAddr(ea, (u32)0, ptrTo(link)), z);
            storeThrough(fieldAddr(ea, (u32)1, ptrTo(link)), z);
            }
        }

    void zeroWeakLinks(IRPinned* p, String* ty)
        {
        Node* st = structDeclFor(ty);
        if (st == 0)
            return;
        bool any = false;
        for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
            if (isWeakSlot(st.kid(i).op()))
                any = true;
        if (!any)
            return;
        // The null comes FIRST, then the address: one constant serves every
        // link word, and the address is the struct's own.
        String* link = ptrTo(String.withCString("Void"));
        Array* zo = new Array();
        zo.add((Object*)IROperand.immI((i32)0, link));
        IRValue* z = emit(String.withCString("Const"), link, zo);
        IRValue* base = pinAddr(p);
        u32 idx = (u32)0;
        for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
            {
            String* ft = st.kid(i).op();
            if (isWeakSlot(ft))
                {
                storeThrough(fieldAddr(base, idx, ptrTo(link)), z);
                storeThrough(fieldAddr(base, idx + (u32)1, ptrTo(link)), z);
                idx = idx + (u32)2;
                }
            idx = idx + (u32)1;
            }
        }

    // Does this lvalue root at a struct local the scope teardown tracks?
    bool structFieldBaseIsTracked(Node* base)
        {
        for (Node* n = base; n != 0;)
            {
            if (n.kind() == (u16)nkIdent)
                return _strongStruct.get((Hashable*)n.name()) != 0;
            if (n.kind() == (u16)nkMember || (n.kind() == (u16)nkSubscript && !n.hasFlag((u32)NF_OPCALL)))
                {
                n = n.kid((u32)0);
                continue;
                }
            return false;
            }
        return false;
        }

    bool structHasStrongPointer(String* ty)
        {
        Node* st = structDeclFor(ty);
        if (st == 0)
            return false;
        for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
            {
            String* ft = st.kid(i).op();
            if (isClassPointer(ft))
                return true;
            // An instance held by value that owns references (#756).
            ClassInfo* fvc = valueIvarClass(ft);
            if (fvc != 0 && stackDeallocSym(fvc) != (String*)0)
                return true;
            if (structDeclFor(ft) != 0 && structHasStrongPointer(ft))
                return true;
            }
        return false;
        }

    // A strong or `weak:` class pointer in the struct, its nested structs or
    // its arrays: the reference's structHasOwnedClassPointer. Narrower than
    // structHasTrackedField, which also counts a stored callback's slot.
    bool structOwnsClassPointer(String* ty)
        {
        Node* st = structDeclFor(ty);
        if (st == 0)
            return false;
        for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
            if (typeOwnsClassPointer(st.kid(i).op()))
                return true;
        return false;
        }

    // A class instance held by value, in the type, its structs or its arrays:
    // the reference's astTypeHoldsInstance (#756).
    bool typeHoldsInstance(String* t)
        {
        if (valueIvarClass(t) != 0)
            return true;
        Node* st = structDeclFor(t);
        if (st != 0)
            {
            for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
                if (typeHoldsInstance(st.kid(i).op()))
                    return true;
            return false;
            }
        if (isArrayLike(t))
            return typeHoldsInstance(elementOf(t));
        return false;
        }

    bool typeOwnsClassPointer(String* t)
        {
        if (isClassPointer(t) || (isWeakSlot(t) && !isBoundSig(t)))
            return true;
        if (structDeclFor(t) != 0)
            return structOwnsClassPointer(t);
        if (isArrayLike(t))
            return typeOwnsClassPointer(elementOf(t));
        return false;
        }

    // …or an AUTO-ZEROING one. It owns nothing, so nothing is released — but
    // its link words still have to be nulled at the declaration and its
    // side-table entry still has to come out at scope exit, so the struct is
    // tracked for the same reason a strong-bearing one is.
    bool structHasTrackedField(String* ty)
        {
        if (structHasStrongPointer(ty))
            return true;
        Node* st = structDeclFor(ty);
        if (st == 0)
            return false;
        for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
            {
            String* ft = st.kid(i).op();
            if (isWeakSlot(ft))
                return true;
            // Any instance held by value: it is set up at the declaration,
            // its vtable seeded, whether or not it owns anything (#756).
            if (valueIvarClass(ft) != 0)
                return true;
            if (structDeclFor(ft) != 0 && structHasTrackedField(ft))
                return true;
            // An ARRAY of class pointers, or of structs that hold them, owns
            // its elements as a plain field does (#1658).
            if (arrayFieldOwns(ft))
                return true;
            }
        return false;
        }

    // Is this field an array whose elements a struct owns: strong or weak
    // class pointers, or structs holding them (#1658)? As the reference's
    // astTypeOwnsClassPointer of an array.
    bool arrayFieldOwns(String* ft)
        {
        if (!isArrayLike(ft))
            return false;
        String* el = elementOf(ft);
        if (isClassPointer(el) || isWeakClassPtr(el))
            return true;
        return structDeclFor(el) != 0 && structHasTrackedField(el);
        }

    void structFieldsAt(IRValue* base, String* ty, bool zero)
        {
        structFieldsAt(base, ty, zero, false);
        }

    void structFieldsAt(IRValue* base, String* ty, bool zero, bool claim)
        {
        Node* st = structDeclFor(ty);
        if (st == 0)
            return;
        u32 idx = (u32)0;
        for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
            {
            String* ft = st.kid(i).op();
            // An auto-zeroing FIELD's two link words come first, and they are
            // nulled at the declaration: a frame slot's memory is whatever it
            // last held, and the first unregister would otherwise follow a
            // garbage pointer and write through it.
            if (isWeakSlot(ft))
                idx = idx + (u32)2;
            u32 here = idx;
            idx = idx + (u32)1;
            // A class instance held by value is a stack instance inside the
            // struct (#756): set up when the struct is (ivars zeroed, vtable
            // seeded, members, init), its references retained when the struct
            // is copied, and torn down (its dealloc) when the struct goes.
            ClassInfo* fvc = valueIvarClass(ft);
            if (fvc != 0)
                {
                IRValue* ia = fieldAddr(base, here, fvc.selfPtr());
                if (zero)
                    setUpInstance(ia, fvc, true);
                else if (claim)
                    stackClaim(ia, fvc);
                else
                    stackTeardown(ia, fvc);
                continue;
                }
            // A NESTED struct is walked in turn: the outer one owns it, and it
            // owns whatever pointers it holds. Skipped when it holds none.
            if (structDeclFor(ft) != 0)
                {
                if (!structHasTrackedField(ft))
                    continue;
                structFieldsAt(fieldAddr(base, here, ptrTo(irType(ft))), ft, zero, claim);
                continue;
                }
            // An ARRAY of them: each element in turn, a struct element walked
            // as a nested struct is (#1658). As the reference's emitArrayARCAt.
            if (arrayFieldOwns(ft))
                {
                String* el = elementOf(ft);
                // The field's address as a pointer to its ELEMENT: an
                // ElementAddr steps by its base's pointee, and the array's own
                // type made element 1 the whole array's width away.
                String* ep = ptrTo(irType(el));
                Array* bo = new Array();
                bo.add((Object*)IROperand.useVal(fieldAddr(base, here, ptrTo(irType(ft)))));
                IRValue* aa = emit(String.withCString("Bitcast"), ep, bo);
                u32 cnt = arrayCount(ft);
                for (u32 k = (u32)0; k < cnt; k = k + (u32)1)
                    {
                    IRValue* ea = byteSlotAddr(aa, k, ep);
                    if (structDeclFor(el) != 0)
                        structFieldsAt(ea, el, zero, claim);
                    else
                        classPtrSlotARC(ea, el, zero, claim);
                    }
                continue;
                }
            if (!isClassPointer(ft) && !isWeakClassPtr(ft))
                continue;
            IRValue* fa = fieldAddr(base, here, ptrTo(irType(ft)));
            classPtrSlotARC(fa, ft, zero, claim);
            }
        }

    // One class-pointer slot of a struct: nulled, retained (a copy's claim)
    // or let go — a weak one unregistered, a strong one released.
    void classPtrSlotARC(IRValue* fa, String* ft, bool zero, bool claim)
        {
        if (zero)
            {
            Array* zo = new Array();
            zo.add((Object*)IROperand.immI((i32)0, String.withCString("U16")));
            IRValue* z = emit(String.withCString("Const"), String.withCString("U16"), zo);
            Array* io = new Array();
            io.add((Object*)IROperand.useVal(z));
            storeThrough(fa, emit(String.withCString("IntToPtr"), irType(ft), io));
            }
        else if (isWeakClassPtr(ft))
            {
            // Auto-zeroing and owning nothing: there is no release, but
            // the chain entry must come out, or a later dealloc of the
            // still-live referent writes through storage that has since
            // been reused. (A `^` FIELD is left alone — the original does
            // not unregister one at teardown, only a `weak:T@`.)
            if (!claim)
                weakOp(String.withCString("WeakUnregister"), fa, (IRValue*)0);
            }
        else
            {
            refOp(String.withCString(claim ? "Retain" : "Release"), loadThrough(fa, ft));
            }
        }

    // A stack instance's memory is whatever the frame last held, so the slot
    // has to be made into an object before anything touches it: the ivars
    // zeroed (so a strong field's first assignment releases a null and not a
    // stale pointer), the vtable seeded (init may dispatch), and the class's
    // own zero-argument `init` run if it has one. There is no allocation and
    // nothing to free — the instance IS the frame slot.
    // `<ValueClass> b = recv.m()` — the initialiser yields a CLASS VALUE, and
    // the slot IS the instance, so the answer has to land in the slot's bytes
    // rather than replace them. Two shapes, both a field-by-field copy:
    //
    //  * `recv.clone()` where no class in recv's chain DEFINES clone — the
    //    intrinsic. There is no body to call: copy straight out of recv's own
    //    slot.
    //  * anything else returning the class — the callee returns `Ptr(C)` to
    //    the instance it just built; copy out of that.
    //
    // Storing the returned POINTER into the first bytes of the slot instead
    // would leave every ivar uninitialised, which reads as garbage in b.x.
    // The copy-assign half of [[valueClassInit]] — same shape, reached from
    // `b = recv.m()` rather than a declaration.
    // …and `b = a` of one stack instance to another copies the bytes, as a
    // struct assignment does (owner, 2026-10-28): it stored a's ADDRESS into
    // b's first word, and b read garbage.
    bool valueClassAssign(String* name, Node* rhs)
        {
        if (rhs.kind() == (u16)nkNew || valueClassOf(rhs.ty()) == 0)
            return false;
        IRPinned* vpin = pinOf(name);
        // `g = c` of a global instance (#641) copies the bytes too.
        ClassInfo* gci = globalInstanceClass(name);
        if (vpin == 0 && gci != 0)
            {
            IRValue* src = lowerExpr(rhs);
            if (_failed)
                return true;
            if (src != 0 && isPtrIr(src.ty()))
                valueCopyInto(src, globalInstanceAddr(name, gci), (IRPinned*)0, gci, true, rhs);
            return true;
            }
        if (vpin == 0 || !isInstanceSlot(vpin))
            return false;
        Object* vco = _valueClass.get((Hashable*)name);
        if (vco == 0)
            return false;
        return valueClassInit(rhs, vpin, (ClassInfo*)vco, true);
        }

    // `assign`: the slot already holds an instance, which this replaces.
    bool valueClassInit(Node* call, IRPinned* pin, ClassInfo* ci, bool assign)
        {
        IRValue* src = (IRValue*)0;
        if (call.kind() == (u16)nkMethodCall && isName(call.name(), "clone") && call.kidCount() == (u32)1)
            {
            ClassInfo* rci = classFor(pointeeOf(call.kid((u32)0).ty()));
            bool userClone = false;
            for (ClassInfo* c = rci; c != 0; c = c.parent())
                {
                String* cs = String.withCString(c.name().cString());
                cs.appendCString("$clone");
                if (symbolNamed(cs) != 0)
                    {
                    userClone = true;
                    }
                }
            if (rci != 0 && !userClone)
                {
                src = lowerExpr(call.kid((u32)0));
                if (_failed)
                    return false;
                }
            }
        if (src == 0)
            {
            src = lowerExpr(call);
            if (_failed)
                return false;
            if (src == 0 || !isPtrIr(src.ty()))
                return false;
            }
        if (layoutOfAgg(ci.agg()) == 0)
            return false;
        if (!assign && isPromotedPin(pin))
            allocPromoted(pin, ci);
        valueCopyInto(src, (IRValue*)0, pin, ci, assign, call);
        return true;
        }

    // The instance a value-class slot holds, addressed as the class.
    IRValue* instanceAddr(IRPinned* pin, ClassInfo* ci)
        {
        // A stack instance whose address is taken lives on the heap (#604):
        // its slot holds the reference.
        if (isPromotedPin(pin))
            {
            Array* sops = new Array();
            sops.add((Object*)IROperand.useVal(pin.val()));
            IRValue* slot = emit(String.withCString("AddrOf"), ptrTo(ci.selfPtr()), sops);
            return loadThroughIr(slot, ci.selfPtr());
            }
        Array* aops = new Array();
        aops.add((Object*)IROperand.useVal(pin.val()));
        return emit(String.withCString("AddrOf"), ci.selfPtr(), aops);
        }

    // Is this the slot of a stack instance on the heap (#604)?
    bool isPromotedPin(IRPinned* pin)
        {
        for (u32 i = (u32)0; i < _promoted.count(); i = i + (u32)1)
            if (pinOf(_promoted.get(i)) == pin)
                return true;
        return false;
        }

    // A slot that holds an aggregate, or the reference to a stack instance
    // that lives on the heap (#604).
    bool isInstanceSlot(IRPinned* pin)
        {
        return IRType.isAgg(pin.ty()) || isPromotedPin(pin);
        }

    // A stack instance whose address is taken is allocated on the heap
    // (#604), by the allocator `new` calls, and the reference goes into its
    // slot. The caller sets the instance up, as it would one in the frame.
    IRValue* allocPromoted(IRPinned* pin, ClassInfo* ci)
        {
        IRValue* count = u16Const((u32)1);
        IRValue* stride = wordConst(ci.instSize());
        String* dname = String.withString(ci.name());
        dname.appendCString("$dealloc");
        IRValue* deallocPtr = (IRValue*)0;
        if (symbolExists(dname))
            {
            Array* dops = new Array();
            dops.add((Object*)IROperand.sym(dname));
            deallocPtr = emit(String.withCString("AddrOf"), ptrTo(String.withCString("Void")), dops);
            }
        else
            {
            Array* zops = new Array();
            zops.add((Object*)IROperand.useVal(u16Const((u32)0)));
            deallocPtr = emit(String.withCString("IntToPtr"), ptrTo(String.withCString("Void")), zops);
            }
        IRInsn* call = IRInsn.with(String.withCString("Call"));
        if (_compactObjects && ci.needsVtable())
            {
            call.add(IROperand.sym(runtimeHelper(String.withCString("_xtc_alloc_object"))));
            call.add(IROperand.useVal(stride));
            }
        else
            {
            call.add(IROperand.sym(runtimeHelper(String.withCString("_xtc_alloc"))));
            call.add(IROperand.useVal(count));
            call.add(IROperand.useVal(stride));
            call.add(IROperand.useVal(deallocPtr));
            }
        call.add(IROperand.useVal(_mem));
        IRValue* inst = new IRValue(ci.selfPtr());
        call.setRes(inst);
        IRValue* nextMem = new IRValue(String.withCString("Mem"));
        call.setMemRes(nextMem);
        call.setCc(String.withCString("CallConv::Standard"));
        _blk.add(call);
        _mem = nextMem;
        Array* sops = new Array();
        sops.add((Object*)IROperand.useVal(pin.val()));
        storeThrough(emit(String.withCString("AddrOf"), ptrTo(ci.selfPtr()), sops), inst);
        return inst;
        }

    // One instance's bytes into another's: `dst`, or the instance in `pin`.
    // An instance that owns references (#551) COPIES them, retained, unless
    // `src` is a call's by-value result nothing else holds, whose references
    // MOVE. Replacing an instance (`assign`) retains the new references
    // before the old instance comes apart, so `c = c` keeps what it has.
    void valueCopyInto(IRValue* src, IRValue* dst, IRPinned* pin, ClassInfo* ci, bool assign, Node* at)
        {
        bool owns = stackDeallocSym(ci) != (String*)0;
        bool moved = owns && consumeValueTemp(src);
        // Anything but a by-value result being adopted is an implicit copy
        // (#944), made as copyRule says.
        bool fresh = owns ? moved : isFreshValue(src);
        consumeFresh(src);
        if (!fresh)
            {
            u32 rule = copyRule(ci, at);
            if (_failed)
                return;
            if (rule == (u32)1)
                {
                copyByCopying(src, dst, pin, ci, assign);
                return;
                }
            }
        if (owns && !moved)
            stackClaim(src, ci);
        if (owns && assign)
            stackTeardown(dst != (IRValue*)0 ? dst : instanceAddr(pin, ci), ci);
        if (dst == (IRValue*)0)
            dst = instanceAddr(pin, ci);
        IRLayout* lay = layoutOfAgg(ci.agg());
        for (u32 i = (u32)0; i < lay.fieldCount(); i = i + (u32)1)
            {
            String* ft = lay.typeAt(i);
            IRValue* sf = fieldAddr(src, i, ptrTo(ft));
            IRValue* sv = loadThroughIr(sf, ft);
            IRValue* df = fieldAddr(dst, i, ptrTo(ft));
            storeThrough(df, sv);
            }
        if (moved)
            stackUnlink(src, ci);
        stackRelink(dst, ci);
        }

    // ── implicit copies of a stack instance (#944) ───────────────────────
    // `T c = a;`, `c = a;`, a by-value parameter the body changes and a
    // by-value return each copy an instance. How depends on its class:
    //   1  the class or an ancestor implements Copying: copy() makes the copy,
    //      and its result moves into the destination (copyByCopying);
    //   2  no Copying, and a raw pointer somewhere in the instance: an error,
    //      as the two instances would share what it points at;
    //   3  no Copying, only scalars and objects: field by field, the objects
    //      retained, with a warning that init() does not run for the copy while
    //      dealloc() runs for both;
    //   0  field by field and silent: the class has no init() or dealloc() a
    //      copy could unbalance, or it is a tensor, whose copy is another view
    //      of the same storage.
    // The error or warning is given at `at`. As the reference.
    u32 copyRule(ClassInfo* ci, Node* at)
        {
        if (copyExempt(ci))
            return (u32)0;
        ClassInfo* cc = copyingClass(ci);
        if (cc != 0)
            {
            // copy() inherited from an ancestor builds the ancestor: a raw
            // pointer the class adds to it has nothing to copy it.
            if (cc != ci)
                {
                String* rf = rawPointerField(ci, layoutOfAgg(cc.agg()).fieldCount());
                if (rf != (String*)0)
                    {
                    String* m = String.withString(ci.name());
                    m.appendCString(" inherits copy() from ");
                    m.append(cc.name());
                    m.appendCString(", which does not copy the buffer ");
                    m.append(rf);
                    m.appendCString(" that ");
                    m.append(ci.name());
                    m.appendCString(" adds: override copy() in ");
                    m.append(ci.name());
                    errorAtNode(m, at);
                    return (u32)2;
                    }
                }
            return (u32)1;
            }
        String* raw = rawPointerField(ci, (u32)0);
        if (raw != (String*)0)
            {
            String* m = String.withString(ci.name());
            m.appendCString(" has no copy mechanism: copying it would share its buffer ");
            m.append(raw);
            m.appendCString(". Implement Copying, or ");
            m.append(copyReferenceHint(ci, at));
            errorAtNode(m, at);
            return (u32)2;
            }
        if (!copyUnbalances(ci))
            return (u32)0;
        // A copy lowered twice (a block's capture, say) is warned about once.
        if (at != (Node*)0)
            {
            for (u32 i = (u32)0; i < _copyWarned.count(); i = i + (u32)1)
                if ((Node*)_copyWarned.get(i) == at)
                    return (u32)3;
            _copyWarned.add((Object*)at);
            }
        String* w = String.withCString("copy of ");
        w.append(ci.name());
        w.appendCString(" runs no init(); dealloc() will run for both. Implement Copying to control the copy");
        warnAtNode(String.withCString("value-copy"), w, at);
        return (u32)3;
        }

    // The spelling the error suggests in place of the copy.
    String* copyReferenceHint(ClassInfo* ci, Node* at)
        {
        String* h = String.withCString("");
        if (_copyCtx == (u32)2)
            {
            h.appendCString("take a reference: ");
            h.append(ci.name());
            h.appendCString("* ");
            h.append(at.name());
            return h;
            }
        if (_copyCtx == (u32)3)
            {
            h.appendCString("return a reference: ");
            h.append(ci.name());
            h.appendCString("*");
            return h;
            }
        h.appendCString("use a reference: ");
        h.append(ci.name());
        h.appendCString("*");
        if (_copyCtx == (u32)1 && _copyDest != (String*)0)
            {
            h.appendCString(" ");
            h.append(_copyDest);
            if (at != (Node*)0 && at.kind() == (u16)nkIdent)
                {
                h.appendCString(" = &");
                h.append(at.name());
                h.appendCString(";");
                }
            }
        return h;
        }

    // A tensor's copy is another view of the same storage.
    bool copyExempt(ClassInfo* ci)
        {
        return ci.name().hasPrefix(String.withCString("__tensor_"));
        }

    // The nearest class in the chain that defines copy(), when the class or an
    // ancestor implements Copying; 0 otherwise.
    ClassInfo* copyingClass(ClassInfo* ci)
        {
        if (!staticallyConforms(ci, String.withCString("Copying")))
            return (ClassInfo*)0;
        for (ClassInfo* c = ci; c != 0; c = c.parent())
            if (copyMethodOf(c) != (Node*)0)
                return c;
        return (ClassInfo*)0;
        }

    Node* copyMethodOf(ClassInfo* c)
        {
        Node* d = c.decl();
        for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
            {
            Node* m = d.kid(i);
            if (m.kind() != (u16)nkMethodDecl || m.hasFlag((u32)NF_STATIC) || !isName(m.name(), "copy"))
                continue;
            bool params = false;
            for (u32 j = (u32)0; j < m.kidCount(); j = j + (u32)1)
                if (m.kid(j).kind() == (u16)nkParam)
                    params = true;
            if (!params)
                return m;
            }
        return (Node*)0;
        }

    // Does the chain declare an init() or a dealloc() that a field-by-field
    // copy leaves unbalanced?
    bool copyUnbalances(ClassInfo* ci)
        {
        for (ClassInfo* c = ci; c != 0; c = c.parent())
            {
            Node* d = c.decl();
            for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
                {
                Node* m = d.kid(i);
                if (m.kind() == (u16)nkMethodDecl && !m.hasFlag((u32)NF_STATIC) && (isName(m.name(), "init") || isName(m.name(), "dealloc")))
                    return true;
                }
            }
        return false;
        }

    // The first ivar from field `from` on that holds a raw pointer (a
    // `pointer`, a `T*` of a type that is not a class), named
    // with the path to it through an instance or struct held by value; 0 when
    // there is none.
    String* rawPointerField(ClassInfo* ci, u32 from)
        {
        Array* names = sortedByIvarIndex(ci);
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* nm = (String*)names.get(i);
            String* ty = (String*)ci.ivarType().get((Hashable*)nm);
            u32 slot = ((Number*)ci.ivarIndex().get((Hashable*)nm)).asU32();
            if (slot < from)
                continue;
            String* r = rawPointerIn(ty, (u32)0);
            if (r != (String*)0)
                {
                String* out = String.withString(nm);
                out.append(r);
                return out;
                }
            }
        return (String*)0;
        }

    // "" when a value of type `ty` is itself a raw pointer, ".x" (and so on)
    // when one is inside it, 0 when there is none.
    String* rawPointerIn(String* ty, u32 depth)
        {
        if (ty == (String*)0 || depth > (u32)8 || isWeakSlot(ty))
            return (String*)0;
        String* s = stripQual(ty);
        if (isBoundSig(s))
            return (String*)0;
        if (isArrayLike(s))
            return rawPointerIn(elementOf(s), depth + (u32)1);
        // A function's address is code, not a buffer.
        for (u32 i = (u32)0; i < s.byteLength(); i = i + (u32)1)
            if (s.byteAt(i) == (u8)'(')
                return (String*)0;
        if (Types.isPointer(s))
            return isAnyClassPointer(s) ? (String*)0 : String.withCString("");
        ClassInfo* vc = valueIvarClass(s);
        if (vc != 0)
            {
            if (copyExempt(vc))
                return (String*)0;
            Array* names = sortedByIvarIndex(vc);
            for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
                {
                String* nm = (String*)names.get(i);
                String* r = rawPointerIn((String*)vc.ivarType().get((Hashable*)nm), depth + (u32)1);
                if (r != (String*)0)
                    {
                    String* out = String.withCString(".");
                    out.append(nm);
                    out.append(r);
                    return out;
                    }
                }
            return (String*)0;
            }
        Node* st = structDeclFor(s);
        if (st != (Node*)0)
            {
            for (u32 i = (u32)0; i < st.kidCount(); i = i + (u32)1)
                {
                String* r = rawPointerIn(st.kid(i).op(), depth + (u32)1);
                if (r != (String*)0)
                    {
                    String* out = String.withCString(".");
                    out.append(st.kid(i).name());
                    out.append(r);
                    return out;
                    }
                }
            }
        return (String*)0;
        }

    // Rule 1: the copy is `src.copy()`, called on the class that defines it,
    // and its fields MOVE into the destination: the heap instance it returned
    // is freed without its dealloc, since what it held now belongs to the
    // destination. When copy() is inherited, the fields the class adds are
    // copied from `src` and retained. Replacing an instance (`assign`) tears
    // the old one down after the copy is made, so `c = c` works.
    void copyByCopying(IRValue* src, IRValue* dst, IRPinned* pin, ClassInfo* ci, bool assign)
        {
        ClassInfo* cc = copyingClass(ci);
        Node* m = copyMethodOf(cc);
        IRValue* r = emitMethodCall(methodSymbolName(cc.decl(), m), src, new Array(), returnOf(m), true);
        consumeOwnedTemp(r);
        Array* bops = new Array();
        bops.add((Object*)IROperand.useVal(r));
        IRValue* h = emit(String.withCString("Bitcast"), ci.selfPtr(), bops);
        u32 nc = layoutOfAgg(cc.agg()).fieldCount();
        bool owns = stackDeallocSym(ci) != (String*)0;
        if (cc != ci && owns)
            stackClaimFrom(src, ci, nc);
        if (owns && assign)
            stackTeardown(dst != (IRValue*)0 ? dst : instanceAddr(pin, ci), ci);
        if (dst == (IRValue*)0)
            dst = instanceAddr(pin, ci);
        IRLayout* lay = layoutOfAgg(ci.agg());
        for (u32 i = (u32)0; i < lay.fieldCount(); i = i + (u32)1)
            {
            String* ft = lay.typeAt(i);
            IRValue* from = i == (u32)0 || i >= nc ? src : h;
            IRValue* sv = loadThroughIr(fieldAddr(from, i, ptrTo(ft)), ft);
            storeThrough(fieldAddr(dst, i, ptrTo(ft)), sv);
            }
        stackUnlink(h, cc);
        disposeCopyShell(h);
        stackRelink(dst, ci);
        }

    // The heap instance copy() returned, emptied into a stack slot, is freed
    // without its dealloc: its first word becomes Object's vtable, whose
    // dealloc word is null on a compact-objects target, and which the dealloc
    // of a Copying class checks for elsewhere (copyShellGuard).
    void disposeCopyShell(IRValue* h)
        {
        ClassInfo* oc = classFor(String.withCString("Object"));
        if (oc != 0)
            stampInstanceIdentity(h, oc);
        refOp(String.withCString("Release"), h);
        }

    // The entry of the dealloc of a class with Copying in its chain, on a
    // target whose allocator keeps the dealloc in the block header: a shell
    // disposeCopyShell freed returns at once.
    void copyShellGuard(ClassInfo* info)
        {
        if (_compactObjects || _self == (IRValue*)0 || !staticallyConforms(info, String.withCString("Copying")))
            return;
        ClassInfo* oc = classFor(String.withCString("Object"));
        if (oc == 0 || !oc.needsVtable())
            return;
        String* fnPtr = ptrTo(String.withCString("Void"));
        String* slotPtr = String.withCString("Ptr(");
        slotPtr.append(fnPtr);
        slotPtr.appendCString(", xt_data)");
        IRValue* vt = loadThroughIr(fieldAddr(_self, (u32)0, slotPtr), fnPtr);
        String* vn = String.withString(oc.name());
        vn.appendCString("$vtbl");
        Array* vops = new Array();
        vops.add((Object*)IROperand.sym(vn));
        IRValue* ov = emit(String.withCString("AddrOf"), fnPtr, vops);
        IRInsn* eq = IRInsn.with(String.withCString("ICmp"));
        eq.setRes(new IRValue(String.withCString("Bool")));
        eq.setPred(String.withCString("EQ"));
        eq.add(IROperand.useVal(vt));
        eq.add(IROperand.useVal(ov));
        _blk.add(eq);
        String* prefix = blockPrefix();
        String* sn = String.withString(prefix);
        sn.appendCString("_shell");
        String* bn = String.withString(prefix);
        bn.appendCString("_dealloc");
        IRBlock* shellB = addBlock(sn);
        IRBlock* bodyB = addBlock(bn);
        IRInsn* cb = IRInsn.with(String.withCString("CondBranch"));
        cb.add(IROperand.useVal(eq.res()));
        cb.add(IROperand.block(shellB));
        cb.add(IROperand.block(bodyB));
        _blk.setTerm(cb);
        IRInsn* r = IRInsn.with(String.withCString("Return"));
        r.add(IROperand.useVal(_mem));
        shellB.setTerm(r);
        _blk = bodyB;
        }

    // `return e;` of a class by value, when e is not this function's own
    // instance or a by-value result, is an implicit copy too. Under rule 1 the
    // copy is made into a slot of this frame and its address returned, for the
    // return to read; otherwise 0, and the return reads e as before.
    IRValue* valueReturnCopy(IRValue* from, Node* e, ClassInfo* ci)
        {
        if (isFreshValue(from) || isValueTemp(from))
            return (IRValue*)0;
        if (e.kind() == (u16)nkIdent)
            {
            String* key = stackKeyOf(e.name());
            if (key != (String*)0 && key.byteAt(e.name().byteLength()) != (u8)'^')
                return (IRValue*)0;
            if (key == (String*)0 && pinOf(e.name()) != 0 && _valueClass.get((Hashable*)e.name()) != 0 && !_promoted.has(e.name()))
                return (IRValue*)0;
            }
        _copyCtx = (u32)3;
        u32 rule = copyRule(ci, e);
        _copyCtx = (u32)0;
        if (rule != (u32)1)
            return (IRValue*)0;
        u32 off = _fn.pinnedSize();
        IRPinned* p = IRPinned.with(new IRValue(ci.agg()), ci.agg(), off, true);
        _fn.addPinned(p);
        _fn.setPinnedSize(off + irWidth(ci.agg()));
        IRValue* dst = instanceAddr(p, ci);
        copyByCopying(from, dst, (IRPinned*)0, ci, false);
        return dst;
        }

    // Is `addr` the slot of a by-value class result nothing has adopted?
    bool isFreshValue(IRValue* addr)
        {
        for (u32 i = (u32)0; i < _freshVals.count(); i = i + (u32)1)
            if ((IRValue*)_freshVals.get(i) == addr)
                return true;
        return false;
        }

    void consumeFresh(IRValue* addr)
        {
        for (u32 i = (u32)0; i < _freshVals.count(); i = i + (u32)1)
            if ((IRValue*)_freshVals.get(i) == addr)
                {
                _freshVals.removeAt(i);
                return;
                }
        }

    bool isValueTemp(IRValue* addr)
        {
        for (u32 i = (u32)0; i < _valTemps.count(); i = i + (u32)1)
            if ((IRValue*)_valTemps.get(i) == addr)
                return true;
        return false;
        }

    // ── stack instances that own references (#551) ───────────────────────
    // A stack instance whose class or an ancestor has a dealloc owns what its
    // ivars hold, as a heap instance does, and comes apart the same way: the
    // class's dealloc runs on it (the user body, the release of the strong
    // ivars, the super-chain), with no storage to free. Every way out of its
    // scope runs it; a copy retains what it copies; a by-value return moves.

    // The dealloc an instance of `ci` runs: its own or the nearest ancestor's.
    // None means the instance owns nothing.
    String* stackDeallocSym(ClassInfo* ci)
        {
        for (ClassInfo* c = ci; c != 0; c = c.parent())
            {
            String* s = String.withString(c.name());
            s.appendCString("$dealloc");
            if (symbolExists(s))
                return s;
            }
        return (String*)0;
        }

    void stackTeardown(IRValue* addr, ClassInfo* ci)
        {
        String* d = stackDeallocSym(ci);
        if (d != (String*)0)
            emitMethodCall(d, addr, new Array(), String.withCString("void"), false);
        }

    // Every strong reference the instance holds, its ancestors' included,
    // retained: what a copy of it owns on top of what the original does.
    void stackClaim(IRValue* addr, ClassInfo* ci)
        {
        stackClaimFrom(addr, ci, (u32)0);
        }

    // …those from field `from` on.
    void stackClaimFrom(IRValue* addr, ClassInfo* ci, u32 from)
        {
        Array* names = sortedByIvarIndex(ci);
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* nm = (String*)names.get(i);
            String* ty = (String*)ci.ivarType().get((Hashable*)nm);
            u32 slot = ((Number*)ci.ivarIndex().get((Hashable*)nm)).asU32();
            if (ty == (String*)0 || isWeakSlot(ty) || slot < from)
                continue;
            ClassInfo* cvc = valueIvarClass(ty);
            if (cvc != 0)
                {
                if (stackDeallocSym(cvc) != (String*)0)
                    stackClaim(fieldAddr(addr, slot, cvc.selfPtr()), cvc);
                continue;
                }
            if (structDeclFor(ty) != 0)
                {
                if (structHasStrongPointer(ty))
                    structFieldsAt(fieldAddr(addr, slot, ptrTo(irType(ty))), ty, false, true);
                continue;
                }
            if (isClassPtrArray(ty))
                {
                String* elem = elementOf(ty);
                String* elemPtr = ptrTo(irType(elem));
                u32 count = arrayCount(ty);
                for (u32 e = (u32)0; e < count; e = e + (u32)1)
                    refOp(String.withCString("Retain"), loadThrough(byteSlotAddr(fieldAddr(addr, slot, elemPtr), e, elemPtr), elem));
                continue;
                }
            if (!isClassPointer(ty))
                continue;
            refOp(String.withCString("Retain"), loadThrough(fieldAddr(addr, slot, ptrTo(irType(ty))), ty));
            }
        }

    // A struct ivar's references are left alone by the ivar zeroing, and an
    // instance that owns references releases them at its scope exit, so they
    // start null: a heap instance gets that from the allocator.
    void stackZeroStructs(IRValue* addr, ClassInfo* ci)
        {
        if (stackDeallocSym(ci) == (String*)0)
            return;
        Array* names = sortedByIvarIndex(ci);
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* nm = (String*)names.get(i);
            String* ty = (String*)ci.ivarType().get((Hashable*)nm);
            u32 slot = ((Number*)ci.ivarIndex().get((Hashable*)nm)).asU32();
            if (ty == (String*)0 || structDeclFor(ty) == 0 || !structHasStrongPointer(ty))
                continue;
            structFieldsAt(fieldAddr(addr, slot, ptrTo(irType(ty))), ty, true);
            }
        }

    // An auto-zeroing ivar is linked into its referent's chain at its own
    // address, so bytes moved or copied to another instance are linked again
    // there (links nulled, payload registered), and a source that is moved
    // out of, and never torn down, is unlinked.
    void stackRelink(IRValue* addr, ClassInfo* ci)
        {
        stackWeakLinks(addr, ci, true);
        }

    void stackUnlink(IRValue* addr, ClassInfo* ci)
        {
        stackWeakLinks(addr, ci, false);
        }

    void stackWeakLinks(IRValue* addr, ClassInfo* ci, bool relink)
        {
        String* link = ptrTo(String.withCString("Void"));
        Array* names = sortedByIvarIndex(ci);
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* nm = (String*)names.get(i);
            String* ty = (String*)ci.ivarType().get((Hashable*)nm);
            u32 pidx = ((Number*)ci.ivarIndex().get((Hashable*)nm)).asU32();
            ClassInfo* wvc = valueIvarClass(ty);
            if (wvc != 0)
                {
                if (stackDeallocSym(wvc) != (String*)0)
                    stackWeakLinks(fieldAddr(addr, pidx, wvc.selfPtr()), wvc, relink);
                continue;
                }
            if (ty == (String*)0 || !isWeakSlot(ty) || pidx < (u32)2)
                continue;
            if (!relink)
                {
                IRValue* ua = fieldAddr(addr, pidx, ptrTo(irType(ty)));
                if (isBoundSig(stripQual(ty)))
                    ua = fieldAddr(ua, (u32)0, ptrTo(ptrTo(String.withCString("Void"))));
                weakOp(String.withCString("WeakUnregister"), ua, (IRValue*)0);
                continue;
                }
            Array* zops = new Array();
            zops.add((Object*)IROperand.immI((i32)0, link));
            IRValue* z = emit(String.withCString("Const"), link, zops);
            storeThrough(fieldAddr(addr, pidx - (u32)2, ptrTo(link)), z);
            storeThrough(fieldAddr(addr, pidx - (u32)1, ptrTo(link)), z);
            IRValue* slotA = fieldAddr(addr, pidx, ptrTo(irType(ty)));
            IRValue* pv = loadThrough(slotA, ty);
            if (isBoundSig(stripQual(ty)))
                registerBoundPair(slotA, pv, ty);
            else
                weakOp(String.withCString("WeakRegister"), slotA, pv);
            }
        }

    // Enrol a stack instance in the current scope, when it owns anything.
    // `viaLocal`: the name is bound to a call's result slot rather than owning
    // a slot of its own.
    void enrolStack(String* name, String* ty, bool viaLocal)
        {
        ClassInfo* ci = valueClassOf(ty);
        // One on the heap (#604) is released, whatever its class owns:
        // `name^Type`.
        bool promoted = !viaLocal && _promoted.has(name);
        if (ci == 0 || (!promoted && stackDeallocSym(ci) == (String*)0) || _arcScopes.count() == (u32)0)
            return;
        String* key = String.withString(name);
        key.appendByte(promoted ? (u8)'^' : (viaLocal ? (u8)'&' : (u8)'%'));
        key.append(stripQual(ty));
        _stackKeyName.set((Hashable*)key, (Object*)name);
        _stackKeyTy.set((Hashable*)key, (Object*)ty);
        Array* frame = (Array*)_arcScopes.get(_arcScopes.count() - (u32)1);
        if (!hasName(frame, key))
            frame.add((Object*)key);
        }

    // The innermost enrolled key for `name`, or 0.
    String* stackKeyOf(String* name)
        {
        for (u32 si = _arcScopes.count(); si > (u32)0; si = si - (u32)1)
            {
            Array* frame = (Array*)_arcScopes.get(si - (u32)1);
            for (u32 i = frame.count(); i > (u32)0; i = i - (u32)1)
                {
                Object* kn = _stackKeyName.get((Hashable*)(String*)frame.get(i - (u32)1));
                if (kn != 0 && ((String*)kn).equals(name))
                    return (String*)frame.get(i - (u32)1);
                }
            }
        return (String*)0;
        }

    // A key's scope exit: its instance's dealloc. The instance a `return`
    // moves out is skipped, once.
    void tearDownStackKey(String* key)
        {
        if (_returnExemptValue != (String*)0 && _returnExemptValue.equals(key))
            {
            _returnExemptValue = (String*)0;
            return;
            }
        String* name = (String*)_stackKeyName.get((Hashable*)key);
        String* ty = (String*)_stackKeyTy.get((Hashable*)key);
        if (key.byteAt(name.byteLength()) == (u8)'&')
            {
            Object* lv = _locals.get((Hashable*)name);
            if (lv != 0)
                stackTeardown((IRValue*)lv, valueClassOf(ty));
            return;
            }
        IRPinned* p = pinOf(name);
        if (p == 0)
            return;
        ClassInfo* ci = valueClassOf(ty);
        // On the heap (#604): the slot's reference is released, and the
        // instance comes apart when it was the last one.
        if (key.byteAt(name.byteLength()) == (u8)'^')
            {
            refOp(String.withCString("Release"), instanceAddr(p, ci));
            return;
            }
        stackTeardown(instanceAddr(p, ci), ci);
        }

    // `return x;` of an instance by value. A local instance, or a call's
    // result slot, MOVES: its references leave with the bytes and its scope
    // exit skips it. Anything else (a parameter, an element) is copied out,
    // so what leaves is retained.
    void valueReturnArc(IRValue* from, Node* e, ClassInfo* ci)
        {
        if (stackDeallocSym(ci) == (String*)0)
            return;
        String* key = e.kind() == (u16)nkIdent ? stackKeyOf(e.name()) : (String*)0;
        // One on the heap (#604) may be held elsewhere too: it is copied out,
        // and its slot's reference released as usual.
        if (key != (String*)0 && key.byteAt(e.name().byteLength()) == (u8)'^')
            key = (String*)0;
        if (key != (String*)0)
            {
            _returnExemptValue = key;
            stackUnlink(from, ci);
            return;
            }
        if (consumeValueTemp(from))
            {
            stackUnlink(from, ci);
            return;
            }
        stackClaim(from, ci);
        }

    // A copy of an instance in a fresh slot of this frame.
    IRValue* copyToTemp(IRValue* src, ClassInfo* ci, Node* at)
        {
        u32 off = _fn.pinnedSize();
        IRPinned* p = IRPinned.with(new IRValue(ci.agg()), ci.agg(), off, true);
        _fn.addPinned(p);
        _fn.setPinnedSize(off + irWidth(ci.agg()));
        IRValue* dst = instanceAddr(p, ci);
        valueCopyInto(src, dst, (IRPinned*)0, ci, false, at);
        return dst;
        }

    // The end of a conditional arm (`c ? a : b`): the by-value results it made
    // come apart here, on the only path that made them, unless one IS the
    // arm's value. An arm of an owning class is always an instance of its own
    // (a copy when it named one), so the join is a temporary either way. A
    // pointer arm may point into one of them, so those stay pending, as before.
    IRValue* valueArmEnd(IRValue* v, String* ty, Node* at)
        {
        ClassInfo* ci = valueClassOf(ty);
        if (ci != 0 && stackDeallocSym(ci) != (String*)0 && isPtrIr(v.ty()))
            {
            bool t = consumeValueTemp(v);
            releaseValueTempsAtDepth(_condDepth, false);
            if (!t)
                v = copyToTemp(v, ci, at);
            return v;
            }
        if (!isPtrIr(v.ty()) && !IRType.isAgg(v.ty()))
            releaseValueTempsAtDepth(_condDepth, false);
        return v;
        }

    // A call's by-value class result lives in a slot of this frame until
    // something adopts it; the end of the full expression tears down what
    // nothing did.
    void noteValueTemp(IRValue* addr, ClassInfo* ci)
        {
        _valTemps.add((Object*)addr);
        _valTempDepth.add((Object*)Number.with(_condDepth));
        _valTempCls.add((Object*)ci);
        }

    bool consumeValueTemp(IRValue* addr)
        {
        for (u32 i = (u32)0; i < _valTemps.count(); i = i + (u32)1)
            if ((IRValue*)_valTemps.get(i) == addr)
                {
                _valTemps.removeAt(i);
                _valTempDepth.removeAt(i);
                _valTempCls.removeAt(i);
                return true;
                }
        return false;
        }

    // The temps made at `depth`, last first; with `all`, the rest are
    // dropped, as the owned temps are at the end of a full expression. A
    // block that has already branched away takes nothing.
    void releaseValueTempsAtDepth(u32 depth, bool all)
        {
        if (_valTemps.count() == (u32)0)
            return;
        Array* keepT = new Array();
        Array* keepD = new Array();
        Array* keepC = new Array();
        Array* doomT = new Array();
        Array* doomC = new Array();
        for (u32 i = (u32)0; i < _valTemps.count(); i = i + (u32)1)
            {
            if (((Number*)_valTempDepth.get(i)).asU32() == depth)
                {
                doomT.add(_valTemps.get(i));
                doomC.add(_valTempCls.get(i));
                }
            else if (!all)
                {
                keepT.add(_valTemps.get(i));
                keepD.add(_valTempDepth.get(i));
                keepC.add(_valTempCls.get(i));
                }
            }
        if (_blk.term() == 0)
            for (u32 i = doomT.count(); i > (u32)0; i = i - (u32)1)
                stackTeardown((IRValue*)doomT.get(i - (u32)1), (ClassInfo*)doomC.get(i - (u32)1));
        _valTemps = keepT;
        _valTempDepth = keepD;
        _valTempCls = keepC;
        }

    // The module layout an `Agg(N)` spelling names.
    IRLayout* layoutOfAgg(String* agg)
        {
        if (agg == 0 || !IRType.isAgg(agg))
            return (IRLayout*)0;
        u32 idx = (u32)0;
        u8* cs = agg.cString();
        u32 i = (u32)4;
        while (cs[i] >= (u8)48 && cs[i] <= (u8)57)
            {
            idx = idx * (u32)10 + (u32)(cs[i] - (u8)48);
            i = i + (u32)1;
            }
        if (idx >= _m.layouts().count())
            return (IRLayout*)0;
        return (IRLayout*)_m.layouts().get(idx);
        }

    void setUpStackInstance(String* name, ClassInfo* ci)
        {
        IRPinned* pin = pinOf(name);
        Array* aops = new Array();
        aops.add((Object*)IROperand.useVal(pin.val()));
        setUpInstanceAt(emit(String.withCString("AddrOf"), ci.selfPtr(), aops), ci);
        }

    // A new instance's set-up, in its slot or on the heap (#604).
    void setUpInstanceAt(IRValue* addr, ClassInfo* ci)
        {
        zeroInitIvars(addr, ci);
        stackZeroStructs(addr, ci);
        stampInstanceIdentity(addr, ci);
        setUpValueMembers(addr, ci);
        Node* init = zeroArgInit(ci);
        if (init != 0)
            emitMethodCall(methodSymbolName(ci.decl(), init), addr,
                           new Array(), (String*)0, false);
        }

    // Every scalar and pointer ivar, in FIELD order. An aggregate ivar is left
    // alone — a partial zero would be worse than none.
    void zeroInitIvars(IRValue* addr, ClassInfo* ci)
        {
        Array* names = sortedNames(ci.ivarIndex().allKeys());
        // FIELD order for BOTH loops below. The link loop used to walk
        // `names` (name order) while the payload loop walked field order,
        // so a class with two auto-zeroing ivars whose names sort
        // differently from their indices emitted its link stores in an
        // order the reference does not use. One ordering, computed once.
        Array* byIndex = new Array();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            byIndex.add(names.get(i));
        for (u32 i = (u32)1; i < byIndex.count(); i = i + (u32)1)
            {
            Object* cur = byIndex.get(i);
            u32 ck = ((Number*)ci.ivarIndex().get((Hashable*)(String*)cur)).asU32();
            u32 j = i;
            while (j > (u32)0 && ((Number*)ci.ivarIndex().get((Hashable*)(String*)byIndex.get(j - (u32)1))).asU32() > ck)
                {
                byIndex.set(j, byIndex.get(j - (u32)1));
                j = j - (u32)1;
                }
            byIndex.set(j, cur);
            }
        // A WEAK/callback ivar's two hidden LINK words first. They are not in
        // `ivarIndex` — which maps a name to its PAYLOAD field — so the payload
        // loop below never sees them, and it skips Agg fields anyway, which is
        // exactly what a callback slot is. Nothing zeroed them.
        //
        // The failure is remote from the cause: the links are a doubly-linked
        // list, so the first unregister follows a garbage `pprev` and writes
        // through it, corrupting a chain that belongs to some other live
        // object. It needs a `new` in a loop to show at all — a fresh block
        // reads as zero — which is why a three-object reduction survives and
        // the real workload dies (uxkit bug 034-B).
        String* linkIr = ptrTo(String.withCString("Void"));
        for (u32 i = (u32)0; i < byIndex.count(); i = i + (u32)1)
            {
            String* nm = (String*)byIndex.get(i);
            String* ty = (String*)ci.ivarType().get((Hashable*)nm);
            if (ty == (String*)0 || !isWeakSlot(ty))
                continue;
            u32 pidx = ((Number*)ci.ivarIndex().get((Hashable*)nm)).asU32();
            if (pidx < (u32)2)
                continue; // the links precede the payload
            for (u32 k = pidx - (u32)2; k < pidx; k = k + (u32)1)
                {
                IRValue* fa = fieldAddr(addr, k, ptrTo(linkIr));
                Array* cops = new Array();
                cops.add((Object*)IROperand.immI((i32)0, linkIr));
                storeThrough(fa, emit(String.withCString("Const"), linkIr, cops));
                }
            }
            // FIELD order, by each name's own index — NOT a scan of slots 1..N.
            // The old bound assumed the payload indices were dense, and they are
            // not: every weak/callback ivar consumes two hidden link indices ahead
            // of its payload, so the real indices run past `count()` and every
            // ivar beyond the first weak one was silently skipped. In UXUndoOp
            // that was the strong class pointer at #4 — left holding the previous
            // tenant's pointer, and released on the first assignment to it.
            {
            for (u32 i = (u32)0; i < byIndex.count(); i = i + (u32)1)
                {
                String* nm = (String*)byIndex.get(i);
                u32 slot = ((Number*)ci.ivarIndex().get((Hashable*)nm)).asU32();
                String* ty = (String*)ci.ivarType().get((Hashable*)nm);
                // A class-pointer ARRAY ivar is an Agg, but its elements are
                // released when replaced, so each one starts null (bug 585).
                if (isClassPtrArray(ty))
                    {
                    ivarArrayARC(addr, slot, ty, true);
                    continue;
                    }
                // An instance held by value is set up on its own.
                if (valueIvarClass(ty) != 0)
                    continue;
                String* ir = irType(ty);
                // An array or struct ivar starts at zero too, as a struct
                // local does: the same stores as an empty `= {}` (#755). An
                // array of auto-zeroing slots keeps its own link handling.
                if (IRType.isAgg(ir))
                    {
                    bool weakArr = isArrayLike(ty) && isWeakSlot(elementOf(ty));
                    if (!weakArr && !isWeakSlot(ty) && (isArrayLike(ty) || structDeclFor(ty) != (Node*)0))
                        {
                        lowerAggregateByteList(fieldAddr(addr, slot, ptrTo(ir)), ty, Node.with((u16)nkBlock));
                        if (_failed)
                            return;
                        }
                    continue;
                    }
                IRValue* fa = fieldAddr(addr, slot, ptrTo(ir));
                IRValue* z = (IRValue*)0;
                if (isPtrIr(ir))
                    {
                    Array* cops = new Array();
                    cops.add((Object*)IROperand.immI((i32)0, String.withCString("U16")));
                    IRValue* c = emit(String.withCString("Const"), String.withCString("U16"), cops);
                    Array* iops = new Array();
                    iops.add((Object*)IROperand.useVal(c));
                    z = emit(String.withCString("IntToPtr"), ir, iops);
                    }
                else
                    {
                    Array* cops = new Array();
                    cops.add((Object*)IROperand.immI((i32)0, ir));
                    z = emit(String.withCString("Const"), ir, cops);
                    }
                storeThrough(fa, z);
                }
            }
        }

    Node* zeroArgInit(ClassInfo* ci)
        {
        Node* d = ci.decl();
        for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
            {
            Node* m = d.kid(i);
            if (m.kind() != (u16)nkMethodDecl)
                continue;
            if (!m.name().equals(String.withCString("init")))
                continue;
            u32 np = (u32)0;
            for (u32 j = (u32)0; j < m.kidCount(); j = j + (u32)1)
                if (m.kid(j).kind() == (u16)nkParam)
                    np = np + (u32)1;
            if (np == (u32)0)
                return m;
            }
        return (Node*)0;
        }

    // `break` and `continue` are the same shape — an edge recorded so the
    // block it jumps to can build a phi from it later. They differ only in
    // where they jump and in whether the loop's step runs first: a `continue`
    // runs it, so its edge carries the POST-step values.
    void lowerJump(Node* n, u16 k)
        {
        if (_loopHeaders == 0 || _loopHeaders.count() == (u32)0)
            {
            giveUp(String.withCString("break/continue outside a loop"));
            return;
            }
        u32 top = _loopHeaders.count() - (u32)1;
        // `continue` targets the nearest enclosing LOOP, stepping over any
        // switch in between: a switch catches `break` and nothing else.
        if (k == (u16)nkContinue)
            {
            while ((IRBlock*)_loopHeaders.get(top) == (IRBlock*)0)
                {
                if (top == (u32)0)
                    {
                    giveUp(String.withCString("continue outside a loop"));
                    return;
                    }
                top = top - (u32)1;
                }
            }
        // A jump LEAVES scopes, so what those scopes own is released on the
        // way out — and so is any owned temporary the statement produced. The
        // loop's own scope is not one of them: its control variable is still
        // live on the other side of the jump.
        flushOwnedTemps();
        // Unwound, so the edge below carries the OUTER value of a name an
        // inner local shadows (it carried the inner one, and the outer
        // object's release then released an integer).
        Array* inner = unwindScopesTo(((Number*)_loopArcDepth.get(top)).asU32());
        if (_failed)
            return;
        if (k == (u16)nkContinue)
            {
            Node* step = (Node*)_loopSteps.get(top);
            if (step != 0)
                {
                lowerExpr(step);
                if (_failed)
                    return;
                }
            // A for-in's step is its INDEX, which is not a program variable —
            // it lives only in the phi — so the increment is emitted here and
            // the stepped value recorded for this edge. Skipping it would
            // rejoin the header with the same index and never terminate.
            Object* ix = _loopIdx.get(top);
            if (ix != 0)
                {
                IRValue* idx = (IRValue*)ix;
                Array* oo = new Array();
                oo.add((Object*)IROperand.immI((i32)1, idx.ty()));
                IRValue* one = emit(String.withCString("Const"), idx.ty(), oo);
                Array* ao = new Array();
                ao.add((Object*)IROperand.useVal(idx));
                ao.add((Object*)IROperand.useVal(one));
                ((Array*)_loopIdxNext.get(top)).add((Object*)emit(String.withCString("Add"), idx.ty(), ao));
                }
            ((Array*)_loopContBlocks.get(top)).add((Object*)_blk);
            ((Array*)_loopContLocals.get(top)).add((Object*)snapshot());
            restoreBindings(inner);
            IRInsn* c = IRInsn.with(String.withCString("Branch"));
            c.add(IROperand.block((IRBlock*)_loopHeaders.get(top)));
            _blk.setTerm(c);
            return;
            }
        ((Array*)_loopBreakBlocks.get(top)).add((Object*)_blk);
        ((Array*)_loopBreakLocals.get(top)).add((Object*)snapshot());
        restoreBindings(inner);
        IRInsn* b = IRInsn.with(String.withCString("Branch"));
        b.add(IROperand.block((IRBlock*)_loopExits.get(top)));
        _blk.setTerm(b);
        }

    // ── goto / label (a C-porting aid; not a promoted language feature) ──────
    // A function with a goto pins ALL its locals (so a jump is a plain branch),
    // and its scalar/pointer-only locals need no ARC teardown — a function that
    // has an ARC-managed local (class ptr / struct / weak / bound) or a
    // defer/try is rejected in the pin pre-scan. goto/label are branches; the
    // teardown call is therefore a no-op here, matching the reference.
    IRBlock* blockForGotoLabel(String* name)
        {
        if (_gotoLabelBlocks == 0)
            _gotoLabelBlocks = new Map();
        Object* b = _gotoLabelBlocks.get((Hashable*)name);
        if (b != 0)
            return (IRBlock*)b;
        String* bn = String.withCString("bb_label_");
        bn.append(name);
        IRBlock* nb = addBlock(bn);
        _gotoLabelBlocks.set((Hashable*)name, (Object*)nb);
        return nb;
        }

    void lowerGotoLabel(Node* n)
        {
        IRBlock* block = blockForGotoLabel(n.name());
        if (_blk != 0 && _blk.term() == 0)
            {
            IRInsn* br = IRInsn.with(String.withCString("Branch"));
            br.add(IROperand.block(block));
            _blk.setTerm(br);
            }
        _blk = block;
        if (_gotoLabelDepths == 0)
            _gotoLabelDepths = new Map();
        _gotoLabelDepths.set((Hashable*)n.name(), (Object*)Number.with(_arcScopes.count()));
        }

    void lowerGoto(Node* n)
        {
        Object* d = _gotoLabelDepths != 0 ? _gotoLabelDepths.get((Hashable*)n.name()) : (Object*)0;
        u32 depth = d != 0 ? ((Number*)d).asU32() : _arcScopes.count();
        if (depth > _arcScopes.count())
            depth = _arcScopes.count();
        flushOwnedTemps();
        releaseScopesDownTo(depth);
        if (_failed)
            return;
        IRBlock* block = blockForGotoLabel(n.name());
        IRInsn* br = IRInsn.with(String.withCString("Branch"));
        br.add(IROperand.block(block));
        _blk.setTerm(br);
        }

    // Each label's scope depth, worked out before the body is lowered, so a
    // FORWARD goto knows how many scopes it leaves and tears them down (#551):
    // it released nothing, and a stack instance or strong local in a scope it
    // left was never released. The reference's walk, construct for construct;
    // the label's own lowering records the real depth when it is reached.
    void collectLabelDepths(Node* n, u32 depth)
        {
        if (n == 0)
            return;
        u16 k = n.kind();
        if (k == (u16)nkGotoLabel)
            {
            if (_gotoLabelDepths == 0)
                _gotoLabelDepths = new Map();
            _gotoLabelDepths.set((Hashable*)n.name(), (Object*)Number.with(depth));
            return;
            }
        if (k == (u16)nkBlock)
            {
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                collectLabelDepths(n.kid(i), depth);
            return;
            }
        if (k == (u16)nkIf)
            {
            for (u32 i = (u32)1; i < n.kidCount(); i = i + (u32)1)
                collectLabelDepths(n.kid(i), depth + (u32)1);
            return;
            }
        if (k == (u16)nkWhile && n.kidCount() > (u32)1)
            collectLabelDepths(n.kid((u32)1), depth + (u32)1);
        else if (k == (u16)nkForCStyle && n.kidCount() > (u32)3)
            collectLabelDepths(n.kid((u32)3), depth + (u32)1);
        else if (k == (u16)nkForIn && n.kidCount() > (u32)2)
            collectLabelDepths(n.kid((u32)2), depth + (u32)1);
        else if (k == (u16)nkSwitch)
            {
            for (u32 i = (u32)1; i < n.kidCount(); i = i + (u32)1)
                {
                Node* arm = n.kid(i);
                if (arm.kind() != (u16)nkCase)
                    continue;
                for (u32 si = (u32)0; si < arm.kidCount(); si = si + (u32)1)
                    if (arm.kid(si).kind() != (u16)nkLabel)
                        collectLabelDepths(arm.kid(si), depth + (u32)1);
                }
            }
        }

    // Does a subtree contain a goto? (→ pin all locals so a jump is a branch.)
    bool astContainsGoto(Node* n)
        {
        if (n == 0)
            return false;
        if (n.kind() == (u16)nkGoto)
            return true;
        for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
            if (astContainsGoto(n.kid(i)))
                return true;
        return false;
        }

    // Every local var-decl name in a subtree (pinned when a goto is present).
    void collectAllLocalNames(Node* n, Array* out)
        {
        if (n == 0)
            return;
        if (n.kind() == (u16)nkVariableDecl && n.name() != 0)
            addUnique(out, n.name());
        for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
            collectAllLocalNames(n.kid(i), out);
        }

    // Names of function-local `static` declarations — backed by a module global
    // (lowerStaticLocalDecl), NOT a frame slot, so the pin pre-scan must skip
    // them. An address-taken static ARRAY would otherwise be pinned as well and
    // the frame slot would shadow the global, losing the static storage across
    // calls (bug 174). A static scalar is never address-taken so was never
    // pinned; restricting to statics leaves every ordinary local pinned.
    void collectNonStaticLocalNames(Node* n, Array* out)
        {
        if (n == 0)
            return;
        if (n.kind() == (u16)nkVariableDecl && n.name() != 0 && !(n.hasFlag((u32)NF_STATIC) && !n.hasFlag((u32)NF_GLOBAL)))
            addUnique(out, n.name());
        for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
            collectNonStaticLocalNames(n.kid(i), out);
        }

    void collectStaticLocalNames(Node* n, Array* out)
        {
        if (n == 0)
            return;
        if (n.kind() == (u16)nkVariableDecl && n.name() != 0 && n.hasFlag((u32)NF_STATIC) && !n.hasFlag((u32)NF_GLOBAL))
            addUnique(out, n.name());
        for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
            collectStaticLocalNames(n.kid(i), out);
        }

    // Why a goto function is unsupported today (nil = supported): an ARC-managed
    // local or a defer/try would need the jump to run releases the pinned-local
    // model does not yet thread. The C-porting case has none.
    String* gotoUnsupportedReason(Node* n)
        {
        if (n == 0)
            return (String*)0;
        u16 k = n.kind();
        if (k == (u16)nkDefer)
            return String.withCString("a `defer`");
        if (k == (u16)nkTry)
            return String.withCString("a `try`/`catch`");
        if (k == (u16)nkVariableDecl)
            {
            String* t = n.op();
            if (t != 0 && (isClassPointer(t) || isWeakClassPtr(t) || isBoundSig(stripQual(t)) || structDeclFor(t) != 0))
                return String.withCString("an ARC-managed local (class pointer, struct, weak, or bound method)");
            }
        for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
            {
            String* r = gotoUnsupportedReason(n.kid(i));
            if (r != 0)
                return r;
            }
        return (String*)0;
        }

    // A node kind in words, for the diagnostic the user reads: the construct
    // and where it stood, never the enum's number (bug 556: "unsupported
    // expression kind 12" was a brace initialiser, and nobody could tell).
    String* kindName(u16 k, String* what)
        {
        String* w = String.withCString("");
        if (k == (u16)nkProgram)
            w.appendCString("a program");
        else if (k == (u16)nkFunctionDecl)
            w.appendCString("a function declaration");
        else if (k == (u16)nkMethodDecl)
            w.appendCString("a method declaration");
        else if (k == (u16)nkVariableDecl)
            w.appendCString("a variable declaration");
        else if (k == (u16)nkStructDecl)
            w.appendCString("a struct declaration");
        else if (k == (u16)nkTypedefDecl)
            w.appendCString("a typedef");
        else if (k == (u16)nkEnumDecl)
            w.appendCString("an enum declaration");
        else if (k == (u16)nkEnumMember)
            w.appendCString("an enum member");
        else if (k == (u16)nkClassDecl)
            w.appendCString("a class declaration");
        else if (k == (u16)nkProtocolDecl)
            w.appendCString("a protocol declaration");
        else if (k == (u16)nkUseDecl)
            w.appendCString("a `#use`");
        else if (k == (u16)nkParam)
            w.appendCString("a parameter");
        else if (k == (u16)nkBlock)
            w.appendCString("a `{…}` block or initialiser");
        else if (k == (u16)nkIf)
            w.appendCString("`if`");
        else if (k == (u16)nkWhile)
            w.appendCString("`while`");
        else if (k == (u16)nkForCStyle)
            w.appendCString("a `for` loop");
        else if (k == (u16)nkForIn)
            w.appendCString("`for … in`");
        else if (k == (u16)nkReturn)
            w.appendCString("`return`");
        else if (k == (u16)nkBreak)
            w.appendCString("`break`");
        else if (k == (u16)nkContinue)
            w.appendCString("`continue`");
        else if (k == (u16)nkGoto)
            w.appendCString("`goto`");
        else if (k == (u16)nkLabel)
            w.appendCString("a label");
        else if (k == (u16)nkSwitch)
            w.appendCString("`switch`");
        else if (k == (u16)nkAsmBlock)
            w.appendCString("inline `asm`");
        else if (k == (u16)nkExprStatement)
            w.appendCString("an expression statement");
        else if (k == (u16)nkTupleAssign)
            w.appendCString("a tuple assignment `(a, b) = …`");
        else if (k == (u16)nkDelete)
            w.appendCString("`delete`");
        else if (k == (u16)nkBinary)
            w.appendCString("a binary operator");
        else if (k == (u16)nkUnary)
            w.appendCString("a unary operator");
        else if (k == (u16)nkPostfix)
            w.appendCString("a postfix operator");
        else if (k == (u16)nkAssign)
            w.appendCString("an assignment");
        else if (k == (u16)nkCall)
            w.appendCString("a call");
        else if (k == (u16)nkMethodCall)
            w.appendCString("a method call");
        else if (k == (u16)nkSubscript)
            w.appendCString("a subscript");
        else if (k == (u16)nkSlice)
            w.appendCString("a slice `a[i..j]`");
        else if (k == (u16)nkRange)
            w.appendCString("a range `a..b`");
        else if (k == (u16)nkMember)
            w.appendCString("a member access");
        else if (k == (u16)nkTernary)
            w.appendCString("a `?:` expression");
        else if (k == (u16)nkCast)
            w.appendCString("a cast");
        else if (k == (u16)nkIdent)
            w.appendCString("a name");
        else if (k == (u16)nkInt)
            w.appendCString("an integer literal");
        else if (k == (u16)nkFloat)
            w.appendCString("a float literal");
        else if (k == (u16)nkStr)
            w.appendCString("a string literal");
        else if (k == (u16)nkChar)
            w.appendCString("a character literal");
        else if (k == (u16)nkBool)
            w.appendCString("a boolean literal");
        else if (k == (u16)nkNew)
            w.appendCString("`new`");
        else if (k == (u16)nkSizeof)
            w.appendCString("`sizeof`");
        else if (k == (u16)nkDefer)
            w.appendCString("`defer`");
        else if (k == (u16)nkThrow)
            w.appendCString("`throw`");
        else if (k == (u16)nkTry)
            w.appendCString("`try`");
        else if (k == (u16)nkGotoLabel)
            w.appendCString("a `goto` label");
        else if (k == (u16)nkCase)
            w.appendCString("a `case`");
        else if (k == (u16)nkAsmLine)
            w.appendCString("an `asm` line");
        else if (k == (u16)nkCatch)
            w.appendCString("`catch`");
        else
            w.appendCString("this construct");
        w.appendCString(what.equals(String.withCString("statement")) ? " as a statement" : " in an expression");
        return w;
        }

    // ── objects ──────────────────────────────────────────────────────────
    // `new T()` is three things, not one: allocate, stamp the instance with
    // what it IS, and run the class's init. The allocator is a single generic
    // helper taking (count, stride, dealloc) — one runtime routine rather than
    // one per class, which matters most where code space is scarcest.
    // The non-class half of `new`, lifted out of lowerNew: the arm64 back end
    // refuses a function needing more than 16 KB of frame, and the two branches
    // together crossed it.
    IRValue* lowerNewNonClass(Node* n, bool hasCount)
        {
        bool secretNew = _newSecretNow;      // before the count lowers (#1605)
        _newSecretNow = false;
        // Not a class: a PRIMITIVE array (`new u8[N]`) or a STRUCT one
        // (`new Point[N]`). Both go to a per-type helper rather than the
        // generic allocator, but the two helpers have different SHAPES and
        // the call must match the one the driver will synthesise:
        //
        //   primitive -> _xtc_new_u8(count)          width baked into the
        //                                            stub; it is per-backend
        //                                            (a pointer is 3, 4 or 8
        //                                            bytes) so the shared
        //                                            lowering cannot know it
        //   struct    -> _xtc_new_Point(count, stride)
        //                                            the size IS known here —
        //                                            the IR layout's, the same
        //                                            number the class path uses
        //
        // Passing only the count to the two-argument form left `stride` as
        // whatever the register happened to hold: arm9 then called
        // calloc(1, count*garbage), which failed, and the stub wrote the
        // object header through the NULL it got back. Bug 027.
        String* nm = stripQual(n.name());
        // The element type the name RESOLVES to, as sema typed the `new`:
        // `f32` is float, and a typedef is its target.
        String* el = stripQual(pointeeOf(n.ty()));
        // A small float array is stored as its bit patterns: u16's helper, or
        // u8's for an f8 (written so, or through a typedef). An f4 array is
        // ceil(n / 2) bytes from u8's.
        bool f4Arr = isName(nm, "f4");
        String* pk = Types.isPack(nm) ? nm : (Types.isPack(el) ? el : (String*)0);
        if (pk != (String*)0)
            nm = String.withCString(Types.packWidth(pk) <= (u32)8 ? "u8" : "u16");
        else if (!isPrimElemName(nm))
            {
            // The helper's shape and element width come from its NAME alone,
            // so a type written through another name reaches it as the
            // primitive it resolves to; the written name was taken for a
            // struct's and read a stride that was never passed (#723). An
            // aggregate keeps the name as written.
            String* prim = primElemNameFor(el);
            if (prim != 0)
                nm = prim;
            }
        String* helper = String.withCString("_xtc_new_");
        // A `new T[N]` landing in a `simd:` pointer takes the page-aligned
        // helper (par-blocks.md) — on the 64-bit targets, whose runtimes define
        // `_xtc_new_simd_<T>` (the arm64 stub, rt.c, rt-freestanding.c); a
        // narrow target has no GPU to feed and keeps the plain one. Primitive
        // elements only: an aggregate takes the struct helper's shape.
        if (_newSimd && isPrimElemName(nm) && _ptrW == (u32)8)
            helper = String.withCString("_xtc_new_simd_");
        _newSimd = false;
        helper.append(nm);
        // The COUNT is materialised either way — one for a scalar `new`
        // — and only PASSED when the source wrote one. The constant is
        // dead on the scalar path, and it is in the original too.
        IRValue* cv = hasCount ? lowerCount(n.kid((u32)0)) : u16Const((u32)1);
        if (_failed)
            return (IRValue*)0;
        IRValue* elems = cv;
        if (f4Arr)
            {
            IRValue* one = constOfIr((i64)1, cv.ty());
            IRValue* up = emitBin(String.withCString("Add"), cv.ty(), cv, one);
            IRValue* oneU8 = constOfIr((i64)1, String.withCString("U8"));
            cv = emitBin(String.withCString("LShr"), cv.ty(), up, oneU8);
            }
        // The stride, for an aggregate element only. `Agg(N)` in the IR
        // type names the layout whose size this is.
        IRValue* sv = (IRValue*)0;
        if (!isPrimElemName(nm) && el != 0 && structDeclFor(el) != 0)
            {
            u32 lid = layoutFor(el);
            if (lid < _m.layouts().count())
                sv = wordConst(((IRLayout*)_m.layouts().get(lid)).size());
            }
        // A primitive array into a `secret:` local (#1605): a secret array,
        // whose element-dealloc slot wipes it when it is freed. Not on xt6502,
        // nor for an f4 array. As the reference.
        bool secretArr = secretNew && hasCount && sv == 0 && !f4Arr && isPrimElemName(nm) && _ptrW >= (u32)4
                         && n.ty() != 0 && Types.isPointer(n.ty());
        IRValue* c64 = cv;
        IRValue* sw = (IRValue*)0;
        if (secretArr)
            {
            if (!IRType.is(cv.ty(), tyU64))
                {
                Array* zo = new Array();
                zo.add((Object*)IROperand.useVal(cv));
                c64 = emit(String.withCString("ZExt"), String.withCString("U64"), zo);
                }
            sw = constOfIr((i64)sizeOf(nm), String.withCString("U64"));
            helper = String.withCString("Memory$_secretNew");
            }
        IRInsn* c = IRInsn.with(String.withCString("Call"));
        c.add(IROperand.sym(runtimeHelper(helper)));
        // The two-argument struct form passes BOTH, even for a scalar
        // `new Point()` where the source wrote no count — the stub needs a
        // count of 1 and the stride, and a lone stride would land in the
        // count register. Only the primitive form may omit the count.
        if (secretArr)
            {
            c.add(IROperand.useVal(c64));
            c.add(IROperand.useVal(sw));
            }
        else if (sv != 0)
            {
            c.add(IROperand.useVal(cv));
            c.add(IROperand.useVal(sv));
            }
        else if (hasCount)
            {
            c.add(IROperand.useVal(cv));
            }
        c.add(IROperand.useVal(_mem));
        IRValue* r = new IRValue(irType(n.ty()));
        c.setRes(r);
        IRValue* pm = new IRValue(String.withCString("Mem"));
        c.setMemRes(pm);
        c.setCc(String.withCString("CallConv::Standard"));
        _blk.add(c);
        _mem = pm;
        // The block's header counts f4 ELEMENTS, so `.length` and the bounds
        // checks read n where the 64-bit targets' header has its count (8
        // bytes at payload - 32, heapCount's); elsewhere the header keeps the
        // byte count, and a run-time `.length` of an f4 array is refused.
        if (f4Arr && _cntW >= (u32)8)
            {
            Array* a = new Array();
            a.add((Object*)IROperand.useVal(r));
            IRValue* pi = emit(String.withCString("PtrToInt"), String.withCString("U64"), a);
            Array* so = new Array();
            so.add((Object*)IROperand.useVal(pi));
            so.add((Object*)IROperand.immI((i32)32, String.withCString("U64")));
            IRValue* hp = emit(String.withCString("Sub"), String.withCString("U64"), so);
            Array* c2 = new Array();
            c2.add((Object*)IROperand.useVal(hp));
            IRValue* ap = emit(String.withCString("IntToPtr"), ptrTo(String.withCString("U64")), c2);
            if (!IRType.is(elems.ty(), tyU64))
                {
                Array* zo = new Array();
                zo.add((Object*)IROperand.useVal(elems));
                elems = emit(String.withCString("ZExt"), String.withCString("U64"), zo);
                }
            storeThrough(ap, elems, false);
            }
        return r;
        }

    IRValue* lowerNew(Node* n)
        {
        // Into a `secret:` local (#1605)? Taken now. As the reference.
        _newSecretNow = _newSecret;
        _newSecret = false;
        // `new T[N]` carries its COUNT as the only child and no argument
        // count; `new T(a, b)` carries arguments and says how many. The two
        // forms cannot both appear, so which is present tells them apart.
        bool hasCount = n.kidCount() > (u32)n.num();
        // A constant count past what the allocator's count argument carries
        // (#1582): 16 bits on xt6502, 32 on the other 32-bit targets (as
        // lowerCount widens it). It used to wrap silently. A count known only
        // at run time is checked by the allocator.
        if (hasCount && _ptrW < (u32)8)
            {
            _constOk = true;
            i64 cv = constEval(n.kid((u32)0));
            u64 most = _ptrW >= (u32)4 ? (u64)$FFFF_FFFF : (u64)$FFFF;
            if (_constOk && cv > (i64)0 && (u64)cv > most)
                {
                errorAtNode(String.withFormat("new %s[%lld]: a heap array holds at most %llu elements on this target",
                                              n.name().cString(), cv, most), n);
                return (IRValue*)0;
                }
            }
        ClassInfo* ci = classFor(n.name());

        if (ci == 0)
            return lowerNewNonClass(n, hasCount);

        Array* ctorArgs = new Array();
        _ctorArgAst = new Array();
        if (!hasCount)
            {
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                {
                IRValue* a = lowerArg(n.kid(i));
                if (_failed)
                    return (IRValue*)0;
                ctorArgs.add((Object*)a);
                _ctorArgAst.add((Object*)n.kid(i).ty());
                }
            }
        // The allocator writes the count and the stride into the object
        // header, so `delete` of an array-of-class steps dealloc once per
        // element. A scalar `new T()` is a count of one and the loop runs once.
        IRValue* count = hasCount ? lowerCount(n.kid((u32)0)) : u16Const((u32)1);
        if (_failed)
            return (IRValue*)0;
        IRValue* stride = wordConst(ci.instSize());
        // The dealloc pointer is a runtime ARGUMENT, which is what lets one
        // generic allocator serve every class. It is the class's own
        // destructor where there is one — the runtime writes it into the
        // object header and dispatches through it, so there is no IR-level
        // call edge to a dealloc anywhere — and a null otherwise. A null
        // POINTER is an integer zero cast: a Const of pointer type is
        // mis-sized on the native backends.
        String* dname = String.withString(ci.name());
        dname.appendCString("$dealloc");
        IRValue* deallocPtr = (IRValue*)0;
        if (symbolExists(dname))
            {
            Array* dops = new Array();
            dops.add((Object*)IROperand.sym(dname));
            deallocPtr = emit(String.withCString("AddrOf"),
                              ptrTo(String.withCString("Void")), dops);
            }
        else
            {
            Array* zops = new Array();
            zops.add((Object*)IROperand.useVal(u16Const((u32)0)));
            deallocPtr = emit(String.withCString("IntToPtr"),
                              ptrTo(String.withCString("Void")), zops);
            }

        IRInsn* call = IRInsn.with(String.withCString("Call"));
        // One instance on a compact-objects target: the 8-byte header, its
        // dealloc read from the vtable (the class has one: needsVtable).
        if (_compactObjects && !hasCount && ci.needsVtable())
            {
            call.add(IROperand.sym(runtimeHelper(String.withCString("_xtc_alloc_object"))));
            call.add(IROperand.useVal(stride));
            }
        else
            {
            // An array of instances comes from the class-array arena, so a
            // pointer to one of its elements finds it (#636 3b).
            call.add(IROperand.sym(runtimeHelper(String.withCString(hasCount && _classArrayPointers ? "_xtc_alloc_classarray" : "_xtc_alloc"))));
            call.add(IROperand.useVal(count));
            call.add(IROperand.useVal(stride));
            call.add(IROperand.useVal(deallocPtr));
            }
        call.add(IROperand.useVal(_mem));
        IRValue* inst = new IRValue(ci.selfPtr());
        call.setRes(inst);
        IRValue* nextMem = new IRValue(String.withCString("Mem"));
        call.setMemRes(nextMem);
        call.setCc(String.withCString("CallConv::Standard"));
        _blk.add(call);
        _mem = nextMem;

        // `new C[n]` sets up every element, not the first alone (#1138).
        if (hasCount && elementSetUpNeeded(ci))
            setUpElements(inst, ci, count);
        else
            setUpNewInstance(inst, ci);
        // The allocator does not run the constructor: an ivar read before init
        // would see whatever the block last held. An array of class
        // (`new C[n]`) runs none, as in the reference: it used to call init on
        // the first element with no arguments, its argument registers holding
        // whatever they held (found 2026-10-31, compact_object T6).
        if (n.sym() != 0 && !hasCount)
            runInit(inst, ci, n.sym(), ctorArgs);
        // `new T` on a CLASS hands back a +1: an owned temporary, released at
        // the end of the full expression unless something adopts it. A raw
        // `new u16[N]` buffer is not ARC-managed and gets none of this.
        noteOwnedTemp(inst, n.ty());
        return inst;
        }

    // One new instance's set-up: its identity, its strong ivars zeroed, its
    // class id and the instances it holds by value.
    void setUpNewInstance(IRValue* inst, ClassInfo* ci)
        {
        stampInstanceIdentity(inst, ci);
        // The allocator hands back a REUSED block without clearing it, so a
        // strong ivar can hold a dangling pointer from the slot's previous
        // tenant. The first assignment to it runs a release-of-old, which must
        // read null — otherwise it frees an unrelated live object.
        if (classHasStrongIvar(ci))
            zeroInitIvars(inst, ci);
        stampClassId(inst, ci);
        setUpValueMembers(inst, ci);
        }

    // Does a new instance of ci need any set-up at all? A class with none
    // keeps `new C[n]` a bare allocation.
    bool elementSetUpNeeded(ClassInfo* ci)
        {
        if (ci.needsVtable() || ci.classId() != (u32)0 || classHasStrongIvar(ci))
            return true;
        Array* names = sortedByIvarIndex(ci);
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            if (valueIvarClass((String*)ci.ivarType().get((Hashable*)names.get(i))) != 0)
                return true;
        return false;
        }

    // `new C[n]`: each of the n elements set up as one new instance, in a
    // loop (#1138). It used to set up element 0 only, so a virtual call on
    // any later element went through a null vtable.
    void setUpElements(IRValue* inst, ClassInfo* ci, IRValue* count)
        {
        IRValue* zero = constOfIr((i64)0, count.ty());
        IRValue* one = constOfIr((i64)1, count.ty());
        String* prefix = blockPrefix();
        String* ln = String.withString(prefix);
        ln.appendCString("_newarr_loop");
        String* bn = String.withString(prefix);
        bn.appendCString("_newarr_body");
        String* xn = String.withString(prefix);
        xn.appendCString("_newarr_exit");
        IRBlock* loopB = addBlock(ln);
        IRBlock* bodyB = addBlock(bn);
        IRBlock* exitB = addBlock(xn);
        IRBlock* pre = _blk;
        IRInsn* toLoop = IRInsn.with(String.withCString("Branch"));
        toLoop.add(IROperand.block(loopB));
        pre.setTerm(toLoop);
        IRValue* idx = new IRValue(count.ty());

        _blk = loopB;
        IRInsn* c = IRInsn.with(String.withCString("ICmp"));
        c.setRes(new IRValue(String.withCString("Bool")));
        c.setPred(String.withCString("ULT"));
        c.add(IROperand.useVal(idx));
        c.add(IROperand.useVal(count));
        _blk.add(c);
        IRInsn* cb = IRInsn.with(String.withCString("CondBranch"));
        cb.add(IROperand.useVal(c.res()));
        cb.add(IROperand.block(bodyB));
        cb.add(IROperand.block(exitB));
        _blk.setTerm(cb);

        _blk = bodyB;
        Array* eops = new Array();
        eops.add((Object*)IROperand.useVal(inst));
        eops.add((Object*)IROperand.useVal(idx));
        IRValue* elt = emit(String.withCString("ElementAddr"), ci.selfPtr(), eops);
        setUpNewInstance(elt, ci);
        IRValue* next = emitBin(String.withCString("Add"), count.ty(), idx, one);
        IRInsn* back = IRInsn.with(String.withCString("Branch"));
        back.add(IROperand.block(loopB));
        IRBlock* latch = _blk;
        latch.setTerm(back);

        IRInsn* phi = IRInsn.with(String.withCString("Phi"));
        phi.setRes(idx);
        phi.add(IROperand.block(pre));
        phi.add(IROperand.useVal(zero));
        phi.add(IROperand.block(latch));
        phi.add(IROperand.useVal(next));
        loopB.addPhi(phi);
        _blk = exitB;
        }

    // `a.b.c` where every link, c included, is a class instance held by value
    // and a is a name: a pointer to c forwards through the chain to a (#636
    // stage 4), so a local a moves to the heap as `&a` would move it.
    bool innerInstanceChain(Node* e)
        {
        if (e == 0 || e.kind() != (u16)nkMember)
            return false;
        Node* cur = e;
        while (cur != 0 && cur.kind() == (u16)nkMember)
            {
            if (cur.hasFlag((u32)NF_ARROW) || cur.kidCount() == (u32)0 || valueClassOf(cur.ty()) == 0)
                return false;
            cur = cur.kid((u32)0);
            }
        return cur != 0 && cur.kind() == (u16)nkIdent && valueClassOf(cur.ty()) != 0;
        }

    // What the instance IS. A dispatching class says so with its vtable
    // pointer, in slot 0; a class with no vtable puts its RTTI id in the same
    // two bytes — which is why a downcast can read one field and know it is
    // looking at an id when the value is small.
    void stampInstanceIdentity(IRValue* inst, ClassInfo* ci)
        {
        if (ci.needsVtable())
            {
            String* fnPtr = ptrTo(String.withCString("Void"));
            // The field ADDRESS is tagged as data-window so the banked backend
            // selects the instance's own bank before the store; the dispatch
            // reads it back the same way.
            String* slotPtr = String.withCString("Ptr(");
            slotPtr.append(fnPtr);
            slotPtr.appendCString(", xt_data)");
            IRValue* fa = fieldAddr(inst, (u32)0, slotPtr);
            String* vn = String.withString(ci.name());
            vn.appendCString("$vtbl");
            Array* vops = new Array();
            vops.add((Object*)IROperand.sym(vn));
            storeThrough(fa, emit(String.withCString("AddrOf"), fnPtr, vops));
            }
        }

    // A class with no vtable puts its RTTI id in the same two bytes.
    void stampClassId(IRValue* inst, ClassInfo* ci)
        {
        if (ci.needsVtable() || ci.classId() == (u32)0)
            return;
        Array* bops = new Array();
        bops.add((Object*)IROperand.useVal(inst));
        IRValue* idAddr = emit(String.withCString("Bitcast"),
                               ptrTo(String.withCString("U16")), bops);
        storeThrough(idAddr, u16Const(ci.classId()));
        }

    // Does this class, or any ANCESTOR, hold something the allocator must not
    // hand back dirty?
    //
    // Two kinds qualify, and the second was missing entirely. A strong
    // class-pointer ivar needs zeroing because the first assignment to it runs
    // a release-of-old, which must read null rather than a stale pointer left
    // by the block's previous tenant. A WEAK/callback slot needs it because its
    // two hidden link words are a doubly-linked list: the first unregister
    // follows `pprev` and writes through it, so garbage there corrupts another
    // object's chain and the fault lands arbitrarily later (uxkit bug 034-B).
    //
    // The ancestor walk matters as much as the test: a subclass whose own
    // ivars are all scalars still inherits the parent's, and the layout it
    // allocates includes them.
    bool classHasStrongIvar(ClassInfo* ci)
        {
        for (ClassInfo* c = ci; c != (ClassInfo*)0; c = c.parent())
            {
            Array* ks = c.ivarType().allKeys();
            for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
                {
                String* t = (String*)c.ivarType().get((Hashable*)(String*)ks.get(i));
                if (isClassPointer(t))
                    return true;
                if (isWeakSlot(t))
                    return true;
                // Its elements are released when replaced, so they must
                // start null (bug 585).
                if (isClassPtrArray(t))
                    return true;
                }
            }
        return false;
        }

    Node* initDeclFor(ClassInfo* ci, String* mangled)
        {
        for (ClassInfo* c = ci; c != 0; c = c.parent())
            {
            Node* d = c.decl();
            for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
                {
                Node* m = d.kid(i);
                if (m.kind() != (u16)nkMethodDecl)
                    continue;
                String* ms = m.sym() == 0 ? m.name() : m.sym();
                if (ms.equals(mangled))
                    return m;
                }
            }
        return (Node*)0;
        }

    void runInit(IRValue* inst, ClassInfo* ci, String* mangled, Array* ctorArgs)
        {
        String* initSym = (String*)0;
        for (ClassInfo* c = ci; c != 0 && initSym == 0; c = c.parent())
            {
            String* cand = String.withString(c.name());
            cand.appendByte((u8)'$');
            cand.append(mangled);
            if (symbolExists(cand))
                initSym = cand;
            }
        if (initSym == 0)
            return;
        // Each constructor argument is adjusted to the INIT's parameter — a
        // narrow literal reaching a wider parameter otherwise arrives one slot
        // short and shifts the callee's whole frame, exactly as it would in
        // any other call.
        Node* decl = initDeclFor(ci, mangled);
        if (decl != 0)
            {
            for (u32 i = (u32)0; i < ctorArgs.count() && i < _ctorArgAst.count();
                 i = i + (u32)1)
                {
                String* want = paramTypeAt(decl, i);
                if (want == 0)
                    continue;
                ctorArgs.set(i, (Object*)coerceArg((IRValue*)ctorArgs.get(i),
                                                   (String*)_ctorArgAst.get(i), want));
                }
            }
        emitMethodCall(initSym, inst, ctorArgs, (String*)0, false);
        }

    // An element count reaches the allocator as a u16 whatever it was written
    // as: a narrower one would marshal as a single byte and leave the high
    // half of the count uninitialised.
    //
    // …and it is NARROWED when it is wider than the target's word. The runtime
    // takes `unsigned long count`, 8 bytes on a 64-bit host but 4 on wasm32, so
    // `new u8[n]` with a u64 `n` handed an i64 to an i32 parameter and the
    // module failed validation ("call[0] expected type i32, found local.get of
    // type i64"). Native never noticed: a u64 count already fits its word. Only
    // narrowing happens here, so every count that already fits lowers exactly
    // as it did before (bug 38).
    IRValue* lowerCount(Node* e)
        {
        IRValue* v = lowerExpr(e);
        if (_failed)
            return (IRValue*)0;
        u32 cw = astWidth(e.ty());
        if (cw < (u32)2)
            {
            v = coerce(v, e.ty(), String.withCString("u16"));
            return v;
            }
        String* wordTy = String.withCString("u16");
        if (_ptrW >= (u32)8)
            wordTy = String.withCString("u64");
        else if (_ptrW >= (u32)4)
            wordTy = String.withCString("u32");
        if (cw > astWidth(wordTy))
            v = coerce(v, e.ty(), wordTy);
        return v;
        }

    // Variadic arguments travel in a fixed module BUFFER rather than on the
    // stack: the callee's va_arg reads them back at a running byte offset, and
    // a shared buffer is what lets that work with no ABI change on any target.
    // Only the fixed parameters are actually passed.
    //
    // A narrow integer is WIDENED to two bytes before it is stored. `%d` and
    // `%u` read sixteen bits, so a one-byte store would leave the high half
    // holding whatever the buffer held last — `printf("%d", a == b)` read the
    // neighbouring stale byte. Bool counts as narrow for the same reason,
    // whatever the integer predicate says about it.
    // `%e` prints an ENUM by NAME. The callee only understands `%s`, so the
    // specifier is rewritten and the value replaced, at the call site, by an
    // inline value→name lookup. It is a chain of Selects rather than a table
    // or a call: the enum's members are known here, the chain needs no new
    // blocks, and nothing has to exist at run time for it.
    //
    // Never on a C-ABI import, where `%e` is scientific notation.
    void rewriteEnumPercentE(Array* args, Node* call, u32 argBase, u32 fixedCount)
        {
        if (fixedCount == (u32)0)
            return;
        u32 fmtIdx = fixedCount - (u32)1;
        if (fmtIdx >= args.count())
            return;
        Node* fmtNode = call.kid(fmtIdx + argBase);
        if (fmtNode.kind() != (u16)nkStr)
            return;
        String* fmt = fmtNode.name();

        String* out = String.withCString("");
        Array* eArgs = new Array();
        bool any = false;
        u32 spec = (u32)0; // varargs consumed so far
        u32 i = (u32)0;
        u32 n = fmt.byteLength();
        while (i < n)
            {
            u8 c = fmt.byteAt(i);
            i = i + (u32)1;
            if (c != (u8)'%' || i >= n)
                {
                out.appendByte(c);
                continue;
                }
            // A `.precision` run belongs to the same specifier and consumes
            // no argument of its own.
            String* prec = String.withCString("");
            if (fmt.byteAt(i) == (u8)'.')
                {
                prec.appendByte((u8)'.');
                i = i + (u32)1;
                while (i < n && fmt.byteAt(i) >= (u8)'0' && fmt.byteAt(i) <= (u8)'9')
                    {
                    prec.appendByte(fmt.byteAt(i));
                    i = i + (u32)1;
                    }
                }
            if (i >= n)
                {
                out.appendByte((u8)'%');
                out.append(prec);
                break;
                }
            u8 nx = fmt.byteAt(i);
            if (nx == (u8)'%')
                {
                out.appendByte((u8)'%');
                out.append(prec);
                out.appendByte((u8)'%');
                i = i + (u32)1;
                continue;
                }
            if (nx == (u8)'l')
                {
                i = i + (u32)1;
                out.appendByte((u8)'%');
                out.append(prec);
                out.appendByte((u8)'l');
                if (i < n)
                    {
                    out.appendByte(fmt.byteAt(i));
                    i = i + (u32)1;
                    }
                spec = spec + (u32)1;
                continue;
                }
            if (nx == (u8)'e')
                {
                u32 ai = fmtIdx + (u32)1 + spec;
                if (ai < args.count() && _enums.get((Hashable*)stripQual(call.kid(ai + argBase).ty())) != 0)
                    {
                    out.appendByte((u8)'%');
                    out.append(prec);
                    out.appendByte((u8)'s');
                    eArgs.add((Object*)Number.with(ai));
                    any = true;
                    i = i + (u32)1;
                    spec = spec + (u32)1;
                    continue;
                    }
                }
            out.appendByte((u8)'%');
            out.append(prec);
            out.appendByte(nx);
            i = i + (u32)1;
            spec = spec + (u32)1;
            }
        if (!any)
            return;

        for (u32 e = (u32)0; e < eArgs.count(); e = e + (u32)1)
            {
            u32 ai = ((Number*)eArgs.get(e)).asU32();
            Node* et = (Node*)_enums.get((Hashable*)stripQual(call.kid(ai + argBase).ty()));
            args.set(ai, (Object*)enumNameLookup((IRValue*)args.get(ai), et));
            if (_failed)
                return;
            }
        args.set(fmtIdx, (Object*)stringAddr(out));
        }

    // The chain, in MEMBER-VALUE order so its shape is a property of the enum
    // and not of the order the members were written. A value naming nothing
    // falls through to the "?" the chain starts from.
    IRValue* enumNameLookup(IRValue* val, Node* et)
        {
        IRValue* result = stringAddr(String.withCString("?"));
        Array* ms = new Array();
        for (u32 i = (u32)0; i < et.kidCount(); i = i + (u32)1)
            if (et.kid(i).kind() == (u16)nkEnumMember)
                ms.add((Object*)et.kid(i));
        for (u32 i = (u32)1; i < ms.count(); i = i + (u32)1)
            {
            u32 j = i;
            while (j > (u32)0 && ((Node*)ms.get(j - (u32)1)).num() > ((Node*)ms.get(j)).num())
                {
                Object* t = ms.get(j - (u32)1);
                ms.set(j - (u32)1, ms.get(j));
                ms.set(j, t);
                j = j - (u32)1;
                }
            }
        String* u8Ptr = ptrTo(String.withCString("U8"));
        for (u32 i = (u32)0; i < ms.count(); i = i + (u32)1)
            {
            Node* m = (Node*)ms.get(i);
            Array* cops = new Array();
            cops.add((Object*)IROperand.immI(m.num(), val.ty()));
            IRValue* k = emit(String.withCString("Const"), val.ty(), cops);
            IRInsn* ic = IRInsn.with(String.withCString("ICmp"));
            ic.setRes(new IRValue(String.withCString("Bool")));
            ic.setPred(String.withCString("EQ"));
            ic.add(IROperand.useVal(val));
            ic.add(IROperand.useVal(k));
            _blk.add(ic);
            IRValue* nameStr = stringAddr(m.name());
            Array* sops = new Array();
            sops.add((Object*)IROperand.useVal(ic.res()));
            sops.add((Object*)IROperand.useVal(nameStr));
            sops.add((Object*)IROperand.useVal(result));
            result = emit(String.withCString("Select"), u8Ptr, sops);
            }
        return result;
        }

    // `decl` is the callee. A C callee promotes and passes its tail per the C
    // ABI wherever it is called. An xc variadic (packedVa) gets its tail packed
    // into an area of THIS function's frame, sized for the call, and the
    // area's address as one argument after the fixed ones (#1315, #1317); a
    // forwarded `...` (`fwd`) passes this function's own pack pointer on, and
    // a call with no tail passes none. An exported xc variadic keeps the C
    // convention, where the target has one.
    Array* packVarargs(Array* args, u32 fixedCount, Node* decl, bool fwd)
        {
        String* u8Ptr = ptrTo(String.withCString("U8"));
        if (!packedVa(decl))
            {
            // A packed function's tail is in its caller's frame, not on its
            // own stack: nothing a C variadic could take.
            if (fwd && _vaPtr != (IRValue*)0)
                {
                giveUp(String.withCString("a forwarded `...` cannot reach a C variadic function"));
                return args;
                }
            if (args.count() <= fixedCount)
                return args;
            if (_nativeVarargs || (decl != 0 && decl.hasFlag((u32)NF_CABI)))
                return cVarargPromote(args, fixedCount);
            giveUp(String.withCString("an exported variadic function takes the C convention, which this target does not have"));
            return args;
            }
        return packIntoFrame(args, fixedCount, fwd);
        }

    // The packing itself, for a callee known to be an xc variadic: the fixed
    // arguments, then the pack pointer. A call through a variadic function
    // pointer comes here directly: it has a type, not a declaration.
    Array* packIntoFrame(Array* args, u32 fixedCount, bool fwd)
        {
        String* u8Ptr = ptrTo(String.withCString("U8"));
        Array* fixed = new Array();
        for (u32 i = (u32)0; i < fixedCount && i < args.count(); i = i + (u32)1)
            fixed.add(args.get(i));
        if (args.count() <= fixedCount)
            {
            fixed.add((Object*)(fwd && _vaPtr != (IRValue*)0 ? _vaPtr : nullPtrOf(u8Ptr)));
            return fixed;
            }
        // The tail's values, widened first, and the bytes they take: a struct
        // by value its own size, everything else one 8-byte slot.
        Array* tail = new Array();
        u32 total = (u32)0;
        for (u32 i = fixedCount; i < args.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)args.get(i);
            String* vt = v.ty();
            // C's default promotion: an integer narrower than `int` widens to
            // `int` before it is packed, because the callee reads every integer
            // conversion (`%d`, `%u`, `%x`, `%c`) as exactly an int — 16 bits on
            // the banked 6502, 32 elsewhere. Widening only to 16 bits left a
            // u16's upper half to whatever an earlier call had put in the slot:
            // a format the caller could not check (a forwarded `...`) printed
            // a (u16)7 as -65529 on x86-64 and as 458974 on big-endian m68k.
            u32 intW = _ptrW == (u32)3 ? (u32)2 : (u32)4;
            bool narrowInt = IRType.is(vt, tyU8) || IRType.is(vt, tyI8) || IRType.is(vt, tyBool)
                             || IRType.is(vt, tyU16) || IRType.is(vt, tyI16);
            if (narrowInt && irWidth(vt) < intW)
                {
                bool sgn = IRType.is(vt, tyI8) || IRType.is(vt, tyI16);
                String* wide = intW == (u32)2 ? (sgn ? String.withCString("I16") : String.withCString("U16"))
                                              : (sgn ? String.withCString("I32") : String.withCString("U32"));
                Array* wops = new Array();
                wops.add((Object*)IROperand.useVal(v));
                v = emit(String.withCString(sgn ? "SExt" : "ZExt"), wide, wops);
                vt = wide;
                }
            // A float is promoted to double, as C does, so the callee reads it
            // the same way whether the caller wrote 2.5, 2.5f or a float
            // variable: va_arg(ap, float) reads a double and narrows it.
            if (IRType.is(vt, tyF32))
                {
                Array* fops = new Array();
                fops.add((Object*)IROperand.useVal(v));
                v = emit(String.withCString("FpExt"), String.withCString("F64"), fops);
                vt = String.withCString("F64");
                }
            tail.add((Object*)v);
            total = total + (IRType.isAgg(vt) && irWidth(vt) > (u32)0 ? irWidth(vt) : (u32)8);
            }
        // One area per function, reused by every call it fits; a larger call
        // makes a larger one.
        if (_vaArea == (IRPinned*)0 || _vaAreaSize < total)
            {
            u32 size = (total + (u32)7) & ~(u32)7;
            IRLayout* L = IRLayout.with(size, (u32)8);
            u32 id = _m.addLayout(L);
            String* agg = String.withCString("Agg(");
            agg.appendFormat("%ld", (i32)id);
            agg.appendCString(")");
            u32 off = _fn.pinnedSize();
            IRPinned* p = IRPinned.with(new IRValue(agg), agg, off, true);
            _fn.addPinned(p);
            _fn.setPinnedSize(off + size);
            _vaArea = p;
            _vaAreaSize = size;
            }
        Array* cops = new Array();
        cops.add((Object*)IROperand.useVal(pinAddr(_vaArea)));
        IRValue* area = emit(String.withCString("Bitcast"), u8Ptr, cops);
        u32 byteOff = (u32)0;
        for (u32 i = (u32)0; i < tail.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)tail.get(i);
            IRValue* slot = byteSlotAddr(area, byteOff, u8Ptr);
            storeThrough(slot, v, false); // the area owns nothing
            byteOff = byteOff + (IRType.isAgg(v.ty()) && irWidth(v.ty()) > (u32)0 ? irWidth(v.ty()) : (u32)8);
            }
        fixed.add((Object*)area);
        return fixed;
        }

    // The C default argument promotions: a float widens to double and any
    // narrower INTEGER widens to an int. `Bool` is not one of them — it is its
    // own kind, not an integer kind, and the original passes it through at its
    // natural width; promoting it put a ZExt in front of every `printf("%d",
    // p == null)`. A callee reading its tail
    // out of the register save area finds exactly these widths and nothing
    // else, which is what makes the promotion a rule rather than a choice.
    Array* cVarargPromote(Array* args, u32 fixedCount)
        {
        Array* out = new Array();
        for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)args.get(i);
            if (i < fixedCount || v == 0 || v.ty() == 0)
                {
                out.add((Object*)v);
                continue;
                }
            String* t = v.ty();
            Array* ops = new Array();
            ops.add((Object*)IROperand.useVal(v));
            if (IRType.is(t, tyF32))
                {
                v = emit(String.withCString("FpExt"), String.withCString("F64"), ops);
                }
            else if (IRType.is(t, tyI8) || IRType.is(t, tyI16))
                {
                v = emit(String.withCString("SExt"), String.withCString("I32"), ops);
                }
            else if (IRType.is(t, tyU8) || IRType.is(t, tyU16))
                {
                v = emit(String.withCString("ZExt"), String.withCString("I32"), ops);
                }
            out.add((Object*)v);
            }
        return out;
        }


    // An element COUNT's IR type — the allocation header's count width, not
    // u16. See setCountWidth. Two spellings because the Const operand takes
    // the upper-case form and a call result the lower.
    String* countTy()
        {
        if (_cntW >= (u32)8)
            return String.withCString("U64");
        if (_cntW >= (u32)4)
            return String.withCString("U32");
        return String.withCString("U16");
        }
    String* countTyLower()
        {
        if (_cntW >= (u32)8)
            return String.withCString("u64");
        if (_cntW >= (u32)4)
            return String.withCString("u32");
        return String.withCString("u16");
        }
    // A heap pointer's element count. On the 64-bit rows it is read inline,
    // the u64 eight bytes into the 40-byte allocation header (32 before the
    // payload), as the bounds checks read it; elsewhere the runtime's
    // _xtc_count answers, at the row's count width (#321).
    IRValue* heapCount(IRValue* p)
        {
        if (_cntW >= (u32)8)
            {
            Array* a = new Array();
            a.add((Object*)IROperand.useVal(p));
            IRValue* pi = emit(String.withCString("PtrToInt"), String.withCString("U64"), a);
            Array* s = new Array();
            s.add((Object*)IROperand.useVal(pi));
            s.add((Object*)IROperand.immI((i32)32, String.withCString("U64")));
            IRValue* hp = emit(String.withCString("Sub"), String.withCString("U64"), s);
            Array* c = new Array();
            c.add((Object*)IROperand.useVal(hp));
            IRValue* ap = emit(String.withCString("IntToPtr"), ptrTo(String.withCString("U64")), c);
            return loadThroughIr(ap, String.withCString("U64"));
            }
        Array* cargs = new Array();
        cargs.add((Object*)p);
        return emitMethodCall(runtimeHelper(String.withCString("_xtc_count")),
                              (IRValue*)0, cargs, countTyLower(), true);
        }

    // A constant `.length`: the u32 form where sema narrowed it (#321), else
    // the row's count type.
    IRValue* lengthConst(Node* n, u32 v)
        {
        if (_cntW >= (u32)8 && n.ty() != 0 && isName(n.ty(), "u32"))
            {
            Array* ops = new Array();
            ops.add((Object*)IROperand.immI((i32)v, String.withCString("U32")));
            return emit(String.withCString("Const"), String.withCString("U32"), ops);
            }
        return countConst(v);
        }

    // A run-time `.length` in its u32 form (sema narrowed it to a 32-bit
    // destination, #321): a count past 2^32-1 stops the program with the site
    // and the remedy, through write(2) and _xt_exit(134), rather than wrap.
    IRValue* lengthChecked(Node* n, IRValue* cnt)
        {
        if (_cntW < (u32)8 || n.ty() == 0 || !isName(n.ty(), "u32"))
            return cnt;
        Array* sh = new Array();
        sh.add((Object*)IROperand.useVal(cnt));
        sh.add((Object*)IROperand.immI((i32)32, String.withCString("U64")));
        IRValue* hi = emit(String.withCString("LShr"), String.withCString("U64"), sh);
        IRInsn* big = IRInsn.with(String.withCString("ICmp"));
        big.setRes(new IRValue(String.withCString("Bool")));
        big.setPred(String.withCString("NE"));
        big.add(IROperand.useVal(hi));
        big.add(IROperand.immI((i32)0, String.withCString("U64")));
        _blk.add(big);
        String* pre = blockPrefix();
        String* okName = String.withString(pre);
        okName.appendCString("_len32_ok");
        IRBlock* okB = addBlock(okName);
        String* trapName = String.withString(pre);
        trapName.appendCString("_len32_trap");
        IRBlock* trapB = addBlock(trapName);
        IRInsn* t = IRInsn.with(String.withCString("CondBranch"));
        t.add(IROperand.useVal(big.res()));
        t.add(IROperand.block(trapB));
        t.add(IROperand.block(okB));
        _blk.setTerm(t);
        // The trap's calls thread a memory token of their own; the ok path
        // carries on from the one before the branch.
        IRValue* memBefore = _mem;
        _blk = trapB;
        String* msg = String.withCString("xcc: ");
        msg.append(boundsSite(n));
        msg.appendCString(": an array's length does not fit a u32; use u64\n");
        IRValue* sv = stringAddr(msg);
        Array* w = new Array();
        w.add((Object*)IROperand.sym(runtimeHelper(String.withCString("write"))));
        w.add((Object*)IROperand.useVal(i32Const((i32)2)));
        w.add((Object*)IROperand.useVal(sv));
        w.add((Object*)IROperand.useVal(i32Const((i32)msg.byteLength())));
        emitVoidCall(w);
        Array* x = new Array();
        x.add((Object*)IROperand.sym(runtimeHelper(String.withCString("_xt_exit"))));
        x.add((Object*)IROperand.useVal(i32Const((i32)134)));
        emitVoidCall(x);
        _blk.setTerm(IRInsn.with(String.withCString("Unreachable")));
        _blk = okB;
        _mem = memBefore;
        Array* tr = new Array();
        tr.add((Object*)IROperand.useVal(cnt));
        return emit(String.withCString("Trunc"), String.withCString("U32"), tr);
        }

    IRValue* i32Const(i32 v)
        {
        Array* ops = new Array();
        ops.add((Object*)IROperand.immI(v, String.withCString("I32")));
        return emit(String.withCString("Const"), String.withCString("I32"), ops);
        }

    // A call for its effect: [callee, args...], threading the memory token.
    void emitVoidCall(Array* ops)
        {
        IRInsn* c = IRInsn.with(String.withCString("Call"));
        for (u32 i = (u32)0; i < ops.count(); i = i + (u32)1)
            c.add((IROperand*)ops.get(i));
        c.add(IROperand.useVal(_mem));
        IRValue* nm = new IRValue(String.withCString("Mem"));
        c.setMemRes(nm);
        c.setCc(String.withCString("CallConv::Standard"));
        _blk.add(c);
        _mem = nm;
        }

    IRValue* countConst(u32 v)
        {
        Array* ops = new Array();
        ops.add((Object*)IROperand.immI((i32)v, countTy()));
        return emit(String.withCString("Const"), countTy(), ops);
        }

    IRValue* u16Const(u32 v)
        {
        Array* ops = new Array();
        ops.add((Object*)IROperand.immI((i32)v, String.withCString("U16")));
        return emit(String.withCString("Const"), String.withCString("U16"), ops);
        }

    // A constant of the pointer WORD width. An allocator SIZE can exceed
    // 64 KiB and the runtime takes it as `unsigned long`; emitted as a u16 it
    // carried a value larger than its type, and x86-64 put it through a 16-bit
    // register, so a 65544-byte class allocated 8 bytes and corrupted the heap.
    // Mirrors emitWordConst in the reference.
    IRValue* wordConst(u64 v)
        {
        String* ty = String.withCString("U16");
        if (_ptrW >= (u32)8)
            ty = String.withCString("U64");
        else if (_ptrW >= (u32)4)
            ty = String.withCString("U32");
        Array* ops = new Array();
        ops.add((Object*)IROperand.immI((i64)v, ty));
        return emit(String.withCString("Const"), ty, ops);
        }

    // Whether the module has a symbol of this name, through an index that
    // takes in the symbols added since the last call (and starts again when
    // the table shrank or the module changed). A scan of every symbol per
    // call made lowering quadratic in a module's size: on the scale test's
    // 1,600 classes it was the front end's largest cost (#18).
    bool symbolExists(String* name)
        {
        Array* syms = _m.syms();
        if (_symSeen == (Map*)0 || _symSeenM != _m || syms.count() < _symSeenN)
            {
            _symSeen = new Map();
            _symSeenM = _m;
            _symSeenN = (u32)0;
            }
        while (_symSeenN < syms.count())
            {
            String* n = ((IRSymbol*)syms.get(_symSeenN)).name();
            if (n != (String*)0)
                _symSeen.set((Hashable*)n, (Object*)n);
            _symSeenN = _symSeenN + (u32)1;
            }
        return name != (String*)0 && _symSeen.get((Hashable*)name) != (Object*)0;
        }

    String* runtimeHelper(String* name)
        {
        if (!symbolExists(name))
            _m.addSym(IRSymbol.runtime(name));
        return name;
        }

    // `recv.m(args)` — a direct Call unless the receiver's class dispatches
    // and the method has a slot, in which case the object itself says which
    // body runs.
    IRValue* lowerMethodCall(Node* n)
        {
        // Taken at once, so a method call among the arguments is not one.
        bool tupleWanted = _tupleWanted;
        _tupleWanted = false;
        // Sema found the "method" was a FIELD holding something callable and
        // hung the real call on the node, past the receiver and arguments.
        // None of the dispatch below applies. private:docs/bugs/074.
        if (n.hasFlag((u32)NF_FIELDCALL))
            {
            u32 idx = (u32)n.num() + (u32)1;
            if (n.kidCount() > idx)
                return lowerExpr(n.kid(idx));
            }
        Node* recv = n.kid((u32)0);
        // `super.m(...)` names a body, not an object: it is the one call that
        // must NOT dispatch, because dispatching from an override would find
        // the override again and recurse forever. The analyser already said
        // which class the body belongs to; `self` is unchanged.
        if (recv.kind() == (u16)nkIdent && isName(recv.name(), "super"))
            return lowerSuperCall(n);
        ClassInfo* ci = classFor(pointeeOf(recv.ty()));
        // A PROTOCOL receiver has no class behind it at compile time: the
        // analyser stamped the slot, and the object itself says which body
        // runs. This is the whole point of the protocol.
        if (ci == 0 && n.vslot() >= (i32)0)
            {
            IRValue* pv = lowerExpr(recv);
            if (_failed)
                return (IRValue*)0;
            emitFreedCheck(pv, recv, n);            // -fcheck-freed (#2000)
            Array* pargs = new Array();
            for (u32 i = (u32)1; i < n.kidCount(); i = i + (u32)1)
                {
                IRValue* a = lowerArg(n.kid(i));
                if (_failed)
                    return (IRValue*)0;
                pargs.add((Object*)a);
                }
            // A VARIADIC requirement's tail travels as a direct call to a
            // variadic method's does: packed into the shared buffer on a
            // buffer target, promoted per the C ABI on a native-va_list one.
            // It went unpacked, so the callee read its va_arg buffer stale
            // (#664). Packing leaves the fixed arguments, which the coercion
            // below then matches to the requirement.
            Node* vreq = variadicRequirement(n, pargs.count());
            u32 vaTail = (u32)0;
            if (vreq != (Node*)0)
                {
                vaTail = packedVa(vreq) ? (u32)0 : (u32)1 + fixedParamCount(vreq);
                rewriteEnumPercentE(pargs, n, (u32)1, fixedParamCount(vreq));
                if (_failed)
                    return (IRValue*)0;
                promotePackVarargs(pargs, n, 1, fixedParamCount(vreq));
                pargs = packVarargs(pargs, fixedParamCount(vreq), vreq, n.hasFlag((u32)NF_VAFWD));
                }
            // Widen each argument to the REQUIREMENT's declared parameter
            // type. The dispatch pushes arguments at their own IR width, so a
            // narrow literal — `p.ping(5)` into an `i32` parameter — reaches
            // the callee one slot short and shifts its whole frame. The direct
            // and implicit-self paths already coerce; this is the same rule
            // for the one receiver whose class is not known here.
            coerceProtocolArgs(pargs, n);
            // `(a, b) = p.m()`: typed with the requirement's aggregate, a new
            // layout from its declaration (as the reference).
            String* pty = n.ty();
            if (tupleWanted)
                {
                Node* req = protocolRequirement(n, pargs.count());
                if (req == (Node*)0 || !isMultiReturn(req.op()))
                    {
                    giveUp(String.withCString("tuple assign source does not return an aggregate"));
                    return (IRValue*)0;
                    }
                _tupleIrRet = irReturnOfKey(req, (String*)0);
                _tupleParts = splitReturns(req.op());
                pty = req.op();
                }
            IRValue* pres = (IRValue*)0;
            _dispVa = vaTail;
            Node* preq = protocolRequirement(n, pargs.count());
            _dispThrows = preq != (Node*)0 && preq.hasFlag((u32)NF_THROWS);
            if (_itableDispatch && n.proto() != 0 && n.protoIdx() >= (i32)0)
                pres = emitProtoDispatch(pv, n.proto(), (u32)n.protoIdx(), pargs, pty);
            else
                {
                _vtSite = n;
                pres = emitDispatch(pv, (u32)n.vslot(), pargs, pty);
                }
            _tupleIrRet = (String*)0;
            return pres;
            }
        if (ci == 0)
            {
            // A bare name that is not a class, a value or anything else in
            // scope — `Files.exists(p)` without the import — says so at the
            // name, as a plain unbound identifier does (bug 571). It used to
            // say "method call on a non-class" with no position at all.
            Node* recv = n.kid((u32)0);
            if (recv != (Node*)0 && recv.kind() == (u16)nkIdent && recv.name() != (String*)0
                && _classes.get((Hashable*)recv.name()) == 0)
                {
                String* w = String.withCString("unbound identifier ");
                w.append(recv.name());
                giveUpAt(w, recv);
                return (IRValue*)0;
                }
            giveUpAt(String.withCString("method call on a non-class"), n);
            return (IRValue*)0;
            }

        Node* decl = methodDeclFor(ci, n);
        // A STATIC method has no receiver at all — `Counter.bump()` names the
        // class, and the class name is not a value. Lowering the receiver here
        // would emit a load of something that does not exist.
        bool isStatic = decl != 0 && decl.hasFlag((u32)NF_STATIC);
        IRValue* recvVal = (IRValue*)0;
        if (!isStatic)
            {
            recvVal = lowerExpr(recv);
            if (_failed)
                return (IRValue*)0;
            emitFreedCheck(recvVal, recv, n);       // -fcheck-freed (#2000)
            }
        else
            {
            emitStaticInitGuard(ci);
            }
        // Every argument is EVALUATED first, and only then are they adjusted
        // to their parameters. Interleaving the two puts the first argument's
        // conversion ahead of the second argument's evaluation, which is a
        // different instruction order for the same program.
        Array* args = new Array();
        for (u32 i = (u32)1; i < n.kidCount(); i = i + (u32)1)
            {
            IRValue* a = lowerArg(n.kid(i));
            if (_failed)
                return (IRValue*)0;
            args.add((Object*)a);
            }
        if (decl != 0)
            {
            for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
                {
                String* want = paramTypeAt(decl, i);
                if (want == 0)
                    continue;
                args.set(i, (Object*)coerceArg((IRValue*)args.get(i),
                                               n.kid(i + (u32)1).ty(), want));
                }
            }

        // A VARIADIC callee takes only its fixed parameters; the rest travel
        // in the shared buffer the callee's va_arg reads back.
        if (decl != 0 && decl.hasFlag((u32)NF_VARARGS))
            {
            rewriteEnumPercentE(args, n, (u32)1, fixedParamCount(decl));
            if (_failed)
                return (IRValue*)0;
            promotePackVarargs(args, n, 1, fixedParamCount(decl));
            args = packVarargs(args, fixedParamCount(decl), decl, n.hasFlag((u32)NF_VAFWD));
            }
        String* retTy = n.ty();
        // Typed collection: sema resolved this call to the ELEMENT type, but the
        // callee still returns the erased `Object*`. The Call has to carry what
        // the callee really returns — typing it with the substituted type makes
        // the IR claim otherwise, and the inliner then pastes the body in
        // against the wrong layout. Bridge the two with a Bitcast, which is
        // what `coerce` emits for pointer-to-pointer.
        String* erasedRet = (String*)0;
        String* recvTy = (n.kidCount() > (u32)0) ? n.kid((u32)0).ty() : (String*)0;
        if (Node.elemOf(recvTy) != 0 && decl != 0 && decl.op() != 0 && retTy != 0)
            {
            String* declRet = firstReturn(decl.op());
            if (declRet != 0 && !declRet.equals(retTy))
                {
                erasedRet = declRet;
                retTy = declRet;
                }
            }
        bool hasRes = retTy != 0 && !isName(stripQual(retTy), "void");
        // `(a, b) = obj.m()`: the call returns the method's aggregate.
        if (tupleWanted && decl != 0 && isMultiReturn(decl.op()))
            {
            // Keyed by the method's SYMBOL, as it was registered: by its bare
            // name it made a second, identical layout.
            _tupleIrRet = irReturnOfKey(decl, methodSymbolFor(ci, n));
            _tupleParts = splitReturns(decl.op());
            }
        // A method returning its instance by value dispatches to the same
        // aggregate (the overrides share the base's signature).
        if (_tupleIrRet == (String*)0)
            {
            String* bvr = methodCallRet(methodSymbolFor(ci, n), retTy);
            if (IRType.isAgg(bvr))
                _tupleIrRet = bvr;
            }
        // A checked build's tensor index: each index against its dimension's
        // shape, at the call's site (emitTensorBoundsChecks).
        if (_boundsCheck && !isStatic && recvVal != 0 && ci.name().hasPrefix(String.withCString("__tensor_"))
            && (n.name().equals(String.withCString("_get")) || n.name().equals(String.withCString("_set"))))
            emitTensorBoundsChecks(recvVal, ci, args, n);
        // …and a slice's positions (emitTensorSliceChecks).
        if (_boundsCheck && !isStatic && recvVal != 0 && ci.name().hasPrefix(String.withCString("__tensor_"))
            && n.name().hasPrefix(String.withCString("__slice_")))
            emitTensorSliceChecks(recvVal, ci, n.name().substringFromByte((u32)8), args, n);
        IRValue* res = (IRValue*)0;
        i32 vs = (i32)-1;
        if (!isStatic && catSlotFor(ci, n) < (i32)0)
            vs = slotFor(ci, n);
        if (vs >= (i32)0 && closedDirect(ci, vs, methodSymbolFor(ci, n)))
            vs = (i32)-1;
        _vtSite = n;
        _dispThrows = !isStatic && decl != (Node*)0 && decl.hasFlag((u32)NF_THROWS);
        if (!isStatic && catSlotFor(ci, n) >= (i32)0)
            res = emitCatDispatch(recvVal, ci.catAnchor(),
                                  (u32)catSlotFor(ci, n), args, retTy);
        else if (vs >= (i32)0)
            {
            // A packed callee takes its tail as one fixed argument (#1315): no
            // variadic convention on the dispatch.
            _dispVa = (decl != 0 && decl.hasFlag((u32)NF_VARARGS) && !packedVa(decl)) ? (u32)1 + fixedParamCount(decl) : (u32)0;
            res = emitDispatch(recvVal, (u32)vs, args, retTy);
            }
        else
            {
            _dispThrows = false;
            res = emitMethodCall(methodSymbolFor(ci, n), recvVal, args, retTy, hasRes);
            }
        _tupleIrRet = (String*)0;
        if (erasedRet != 0 && res != 0)
            {
            // Emitted DIRECTLY, not through coerce(): its same-shape early-out
            // treats two pointers of equal width as identical, so an
            // `Object*` -> `String*` crossing would pass straight through. The
            // owned temp moves to the Bitcast result, or the Release at the end
            // of the expression would name the value before the cast.
            Array* bops = new Array();
            bops.add((Object*)IROperand.useVal(res));
            IRValue* cast = emit(String.withCString("Bitcast"), irType(n.ty()), bops);
            retargetOwnedTemp(res, cast);
            res = cast;
            }
        return res;
        }

    // A bare call that names no free function but does name a `use`d class's
    // static method. Nothing distinguishes it at the call site — the receiver
    // was simply not written — so it lowers exactly as `Klass.m(…)` does.
    ClassInfo* usedClassFor(Node* n)
        {
        for (u32 u = (u32)0; u < _usedClasses.count(); u = u + (u32)1)
            {
            ClassInfo* ci = classFor((String*)_usedClasses.get(u));
            if (ci != 0 && methodDeclFor(ci, n) != 0)
                return ci;
            }
        return (ClassInfo*)0;
        }

    IRValue* lowerUsedStaticCall(ClassInfo* ci, Node* n)
        {
        Node* decl = methodDeclFor(ci, n);
        emitStaticInitGuard(ci);
        Array* args = new Array();
        for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
            {
            IRValue* a = lowerArg(n.kid(i));
            if (_failed)
                return (IRValue*)0;
            args.add((Object*)a);
            }
        for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
            {
            String* want = paramTypeAt(decl, i);
            if (want == 0)
                continue;
            args.set(i, (Object*)coerceArg((IRValue*)args.get(i),
                                           n.kid(i).ty(), want));
            }
        if (decl.hasFlag((u32)NF_VARARGS))
            {
            rewriteEnumPercentE(args, n, (u32)0, fixedParamCount(decl));
            if (_failed)
                return (IRValue*)0;
            promotePackVarargs(args, n, 0, fixedParamCount(decl));
            args = packVarargs(args, fixedParamCount(decl), decl, n.hasFlag((u32)NF_VAFWD));
            }
        String* ret = n.ty();
        bool hasRes = ret != 0 && !isName(stripQual(ret), "void");
        return emitMethodCall(methodSymbolFor(ci, n), (IRValue*)0, args, ret, hasRes);
        }

    // The requirement a call through a protocol receiver dispatches to, by
    // name and argument count, or nil. As the reference's protocolMethodOf:.
    Node* protocolRequirement(Node* n, u32 argc)
        {
        if (n.proto() == 0)
            return (Node*)0;
        Object* pd = _protocols.get((Hashable*)n.proto());
        if (pd == 0)
            return (Node*)0;
        Node* proto = (Node*)pd;
        for (u32 i = (u32)0; i < proto.kidCount(); i = i + (u32)1)
            {
            Node* m = proto.kid(i);
            if (m.kind() != (u16)nkMethodDecl || !m.name().equals(n.name()))
                continue;
            if (fixedParamCount(m) != argc)
                continue;
            return m;
            }
        return (Node*)0;
        }

    // The VARIADIC requirement a call through a protocol reaches, or nil.
    // protocolRequirement matches the argument count exactly, which a
    // variadic call never does (#664).
    Node* variadicRequirement(Node* n, u32 argc)
        {
        if (n.proto() == 0)
            return (Node*)0;
        Object* pd = _protocols.get((Hashable*)n.proto());
        if (pd == 0)
            return (Node*)0;
        Node* proto = (Node*)pd;
        for (u32 i = (u32)0; i < proto.kidCount(); i = i + (u32)1)
            {
            Node* m = proto.kid(i);
            if (m.kind() != (u16)nkMethodDecl || !m.name().equals(n.name()) || !m.hasFlag((u32)NF_VARARGS))
                continue;
            if (fixedParamCount(m) <= argc)
                return m;
            }
        return (Node*)0;
        }

    void coerceProtocolArgs(Array* args, Node* n)
        {
        Node* req = protocolRequirement(n, args.count());
        if (req == 0)
            return;
        for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
            {
            String* want = paramTypeAt(req, i);
            if (want == 0)
                continue;
            args.set(i, (Object*)coerceArg((IRValue*)args.get(i),
                                           n.kid(i + (u32)1).ty(), want));
            }
        }

    IRValue* lowerSuperCall(Node* n)
        {
        if (_self == 0 || n.cls() == 0)
            {
            giveUp(String.withCString("super outside a method"));
            return (IRValue*)0;
            }
        ClassInfo* ci = classFor(n.cls());
        String* mangled = n.sym() == 0 ? n.name() : n.sym();
        String* sym = String.withString(n.cls());
        sym.appendByte((u8)'$');
        sym.append(mangled);
        Node* decl = ci == 0 ? (Node*)0 : methodDeclFor(ci, n);
        Array* args = new Array();
        for (u32 i = (u32)1; i < n.kidCount(); i = i + (u32)1)
            {
            IRValue* a = lowerArg(n.kid(i));
            if (_failed)
                return (IRValue*)0;
            args.add((Object*)a);
            }
        if (decl != 0)
            {
            for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
                {
                String* want = paramTypeAt(decl, i);
                if (want == 0)
                    continue;
                args.set(i, (Object*)coerceArg((IRValue*)args.get(i),
                                               n.kid(i + (u32)1).ty(), want));
                }
            if (decl.hasFlag((u32)NF_VARARGS))
                {
                promotePackVarargs(args, n, 1, fixedParamCount(decl));
                args = packVarargs(args, fixedParamCount(decl), decl, n.hasFlag((u32)NF_VAFWD));
                }
            }
        String* retTy = n.ty();
        bool hasRes = retTy != 0 && !isName(stripQual(retTy), "void");
        return emitMethodCall(sym, _self, args, retTy, hasRes);
        }

    // The slot this call dispatches through, or -1 for a direct call. It is
    // the slot the receiver's class gives the SYMBOL the call resolved to,
    // not its name: a name can have several overloads, each in its own slot
    // (`f(i32)` and `f(double)`), and a name-keyed map remembers only one of
    // them, so `a.f(1.5)` ran `f(i32)`'s body (bug 265).
    i32 slotFor(ClassInfo* ci, Node* call)
        {
        if (ci == 0 || !ci.needsVtable() || ci.symSlot().count() == (u32)0)
            return (i32)-1;
        Object* so = ci.symSlot().get((Hashable*)methodSymbolFor(ci, call));
        if (so == 0)
            return (i32)-1;
        return (i32)((Number*)so).asU32();
        }

    // A closed-world object (#1565): its tables keep every slot, numbered per
    // class, so that the C and C++ files' copies of the library classes agree
    // with them (#1559), but no other module can subclass its classes (C and
    // C++ cannot, and the line has no other xc file). A call through `slot` on
    // a receiver of class ci then always runs `sym` when ci and every class
    // below it fill that slot with `sym`: the call is made direct, as a
    // whole-program build makes it, and can be inlined. A class from another
    // module (an imported library's) may have subclasses this module cannot
    // see, so its calls still dispatch.
    bool closedDirect(ClassInfo* ci, i32 slot, String* sym)
        {
        if (!_closedWorld || slot < (i32)0 || ci == 0 || sym == 0)
            return false;
        if (ci.decl() == 0 || ci.decl().hasFlag((u32)NF_EXTERNAL))
            return false;
        if (_closedMemo == 0)
            _closedMemo = new Map();
        String* key = String.withFormat("%s|%d|%s", ci.name().cString(), slot, sym.cString());
        Object* had = _closedMemo.get((Hashable*)key);
        if (had != 0)
            return ((Number*)had).asU32() != (u32)0;
        bool ok = true;
        Array* names = _classes.allKeys();
        for (u32 i = (u32)0; ok && i < names.count(); i = i + (u32)1)
            {
            ClassInfo* c = (ClassInfo*)_classes.get((Hashable*)names.get(i));
            bool below = false;
            for (ClassInfo* p = c; p != 0 && !below; p = p.parent())
                if (p == ci)
                    below = true;
            if (!below)
                continue;
            Node* d = c.decl();
            if (d == 0 || d.hasFlag((u32)NF_EXTERNAL))
                {
                ok = false;
                continue;
                }
            Array* ss = d.slotSyms();
            if (ss == 0 || (u32)slot >= ss.count() || !((String*)ss.get((u32)slot)).equals(sym))
                ok = false;
            }
        _closedMemo.set((Hashable*)key, (Object*)Number.withU32(ok ? (u32)1 : (u32)0));
        return ok;
        }

    // §4.2: the CHAIN slot for a call, or -1 — checked before the vtable slot
    // at both dispatch sites, exactly as the reference orders it.
    i32 catSlotFor(ClassInfo* ci, Node* call)
        {
        if (ci == 0 || !ci.needsVtable())
            return (i32)-1;
        if (ci.catSlot() == 0 || ci.catAnchor() == 0)
            return (i32)-1;
        Object* so = ci.catSlot().get((Hashable*)call.name());
        if (so == 0)
            return (i32)-1;
        return (i32)((Number*)so).asU32();
        }

    // Through an IMPLICIT self the slot is the one the current class gives
    // the symbol the call resolved to (the nearest `<Class>$<mangled>` up
    // the chain), else the one the class that owns that symbol gives it.
    i32 selfSlotFor(ClassInfo* ci, Node* call)
        {
        if (ci == 0 || !ci.needsVtable())
            return (i32)-1;
        String* mangled = call.sym() == 0 ? call.name() : call.sym();
        for (ClassInfo* c = ci; c != 0; c = c.parent())
            {
            String* sym = String.withString(c.name());
            sym.appendByte((u8)'$');
            sym.append(mangled);
            if (!symbolExists(sym))
                continue;
            Object* so = ci.symSlot().get((Hashable*)sym);
            if (so == 0)
                so = c.symSlot().get((Hashable*)sym);
            if (so == 0)
                return (i32)-1;
            return (i32)((Number*)so).asU32();
            }
        return (i32)-1;
        }

    // Every vtable opens with header words — entry 0 the parent link, entry 1
    // the itable pointer, entry 2 the category chain — so a method's slot sits
    // that many words higher than the number sema gave it. Applied at the two
    // dispatch sites ONLY, so every other place a slot is spoken about stays
    // 0-based.
    //
    // The chain word rides the ancestry switch: it is a category on a class
    // from a module compiled EARLIER that needs it, and the single-module
    // targets merge such a category at compile time (separate-compilation
    // §4.2). It has to be reserved in every vtable on the multi-module
    // targets, a library's own included, or a client reading it off a
    // library-built receiver reads that class's first method pointer instead.
    u32 vtblSlotBias(void)
        {
        return (_vtAncestry ? (u32)2 : (u32)0) + (_vtItable ? (u32)1 : (u32)0) + (_compactObjects ? (u32)1 : (u32)0);
        }

    // The category-chain word's index (after the parent link and the itable)
    // and the dealloc word's after it: the reference's XTVtblCatChainIndex
    // and XTVtblDeallocIndex.
    u32 vtblChainIndex(void)
        {
        return (_vtAncestry ? (u32)1 : (u32)0) + (_vtItable ? (u32)1 : (u32)0);
        }

    IRValue* emitProtoDispatch(IRValue* recvVal, String* proto, u32 index,
                               Array* args, String* retTy)
        {
        IRInsn* d = IRInsn.with(String.withCString("ProtoDispatch"));
        d.add(IROperand.useVal(recvVal));
        d.add(IROperand.immU(protocolId(proto), String.withCString("U32")));
        d.add(IROperand.immI((i32)index, String.withCString("U16")));
        for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
            d.add(IROperand.useVal((IRValue*)args.get(i)));
        d.add(IROperand.useVal(_mem));
        IRValue* r = (IRValue*)0;
        if (retTy != 0 && !isName(stripQual(retTy), "void"))
            {
            r = new IRValue(_tupleIrRet != (String*)0 ? _tupleIrRet : irType(retTy));
            d.setRes(r);
            }
        IRValue* nm = new IRValue(String.withCString("Mem"));
        d.setMemRes(nm);
        d.setCc(dispatchConv());
        _blk.add(d);
        _mem = nm;
        // A `throws` method reached through a table may have raised: the
        // check first, as after a direct call, since on the raising path the
        // result is indeterminate (#874, #1045).
        bool raises = _dispThrows;
        _dispThrows = false;
        if (raises)
            emitErrorCheckAfterCall();
        if (_tupleIrRet == (String*)0)
            noteOwnedTemp(r, retTy);
        return r;
        }

    // §4.2/§4.3b: dispatch a category method on a class from another module —
    // through the CATEGORY CHAIN, never a vtable slot (that vtable is already
    // emitted in an image we cannot renumber). The mirror of emitCatDispatch:
    //   vt = obj[0]; chain = vt[2]; t = chain ?: &anchor; own = t[0];
    //   tbl = own == &anchor ? t : &anchor; fn = tbl[1 + k]; fn(obj, args…)
    // The ownership compare is what makes MULTIPLE extenders sound: a table
    // that is not mine has the answer null always had — my own fallback.
    IRValue* emitCatMethodLoad(IRValue* recv, String* anchor, u32 slot)
        {
        emitVtblCheck(recv);
        String* voidPtr = ptrTo(String.withCString("Void"));
        String* ppVoid = ptrTo(voidPtr);
        Array* o1 = new Array();
        o1.add((Object*)IROperand.useVal(recv));
        IRValue* objPP = emit(String.withCString("Bitcast"), ppVoid, o1);
        IRValue* vtbl = loadThroughIr(objPP, voidPtr);
        Array* o2 = new Array();
        o2.add((Object*)IROperand.useVal(vtbl));
        IRValue* vtPP = emit(String.withCString("Bitcast"), ppVoid, o2);
        IRValue* chIdx = emitConstU16(vtblChainIndex());
        Array* o3 = new Array();
        o3.add((Object*)IROperand.useVal(vtPP));
        o3.add((Object*)IROperand.useVal(chIdx));
        IRValue* chAddr = emit(String.withCString("ElementAddr"), ppVoid, o3);
        IRValue* chain = loadThroughIr(chAddr, voidPtr);
        return catTableSelect(chain, anchor, slot);
        }

    // The ownership half of emitCatMethodLoad — its own function so neither
    // side crosses the arm64 frame budget.
    IRValue* catTableSelect(IRValue* chain, String* anchor, u32 slot)
        {
        String* voidPtr = ptrTo(String.withCString("Void"));
        String* ppVoid = ptrTo(voidPtr);
        Array* o4 = new Array();
        o4.add((Object*)IROperand.sym(anchor));
        IRValue* fallback = emit(String.withCString("AddrOf"), voidPtr, o4);
        IRValue* zero = emitConstU16((u32)0);
        Array* o5 = new Array();
        o5.add((Object*)IROperand.useVal(zero));
        IRValue* nullP = emit(String.withCString("IntToPtr"), voidPtr, o5);
        IRInsn* ic = IRInsn.with(String.withCString("ICmp"));
        ic.setRes(new IRValue(String.withCString("Bool")));
        ic.setPred(String.withCString("EQ"));
        ic.add(IROperand.useVal(chain));
        ic.add(IROperand.useVal(nullP));
        _blk.add(ic);
        Array* s1 = new Array();
        s1.add((Object*)IROperand.useVal(ic.res()));
        s1.add((Object*)IROperand.useVal(fallback));
        s1.add((Object*)IROperand.useVal(chain));
        IRValue* t = emit(String.withCString("Select"), voidPtr, s1);
        Array* o6 = new Array();
        o6.add((Object*)IROperand.useVal(t));
        IRValue* tPP = emit(String.withCString("Bitcast"), ppVoid, o6);
        IRValue* ownIdx = emitConstU16((u32)0);
        Array* o7 = new Array();
        o7.add((Object*)IROperand.useVal(tPP));
        o7.add((Object*)IROperand.useVal(ownIdx));
        IRValue* ownAddr = emit(String.withCString("ElementAddr"), ppVoid, o7);
        IRValue* own = loadThroughIr(ownAddr, voidPtr);
        return catFnLoad(own, fallback, t, slot);
        }

    // …and the final table pick + code-word load, split once more for the
    // same frame-budget reason.
    IRValue* catFnLoad(IRValue* own, IRValue* fallback, IRValue* t, u32 slot)
        {
        String* voidPtr = ptrTo(String.withCString("Void"));
        String* ppVoid = ptrTo(voidPtr);
        IRInsn* im = IRInsn.with(String.withCString("ICmp"));
        im.setRes(new IRValue(String.withCString("Bool")));
        im.setPred(String.withCString("EQ"));
        im.add(IROperand.useVal(own));
        im.add(IROperand.useVal(fallback));
        _blk.add(im);
        Array* s2 = new Array();
        s2.add((Object*)IROperand.useVal(im.res()));
        s2.add((Object*)IROperand.useVal(t));
        s2.add((Object*)IROperand.useVal(fallback));
        IRValue* tbl = emit(String.withCString("Select"), voidPtr, s2);
        Array* o8 = new Array();
        o8.add((Object*)IROperand.useVal(tbl));
        IRValue* tblPP = emit(String.withCString("Bitcast"), ppVoid, o8);
        IRValue* fnIdx = emitConstU16(slot + (u32)1);
        Array* o9 = new Array();
        o9.add((Object*)IROperand.useVal(tblPP));
        o9.add((Object*)IROperand.useVal(fnIdx));
        IRValue* fnAddr = emit(String.withCString("ElementAddr"), ppVoid, o9);
        return loadThroughIr(fnAddr, voidPtr);
        }

    IRValue* emitConstU16(u32 v)
        {
        Array* ops = new Array();
        ops.add((Object*)IROperand.immI((i32)v, String.withCString("U16")));
        return emit(String.withCString("Const"), String.withCString("U16"), ops);
        }

    IRValue* emitCatDispatch(IRValue* recvVal, String* anchor, u32 slot,
                             Array* args, String* retTy)
        {
        IRValue* fn = emitCatMethodLoad(recvVal, anchor, slot);
        IRInsn* d = IRInsn.with(String.withCString("CallIndirect"));
        d.add(IROperand.useVal(fn));
        d.add(IROperand.useVal(recvVal));
        for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
            d.add(IROperand.useVal((IRValue*)args.get(i)));
        d.add(IROperand.useVal(_mem));
        IRValue* r = (IRValue*)0;
        if (retTy != 0 && !isName(stripQual(retTy), "void"))
            {
            r = new IRValue(_tupleIrRet != (String*)0 ? _tupleIrRet : irType(retTy));
            d.setRes(r);
            }
        IRValue* nm = new IRValue(String.withCString("Mem"));
        d.setMemRes(nm);
        d.setCc(String.withCString("CallConv::Standard"));
        _blk.add(d);
        _mem = nm;
        // A `throws` method reached through a table may have raised: the
        // check first, as after a direct call, since on the raising path the
        // result is indeterminate (#874, #1045).
        bool raises = _dispThrows;
        _dispThrows = false;
        if (raises)
            emitErrorCheckAfterCall();
        if (_tupleIrRet == (String*)0)
            noteOwnedTemp(r, retTy);
        return r;
        }

    IRValue* emitDispatch(IRValue* recvVal, u32 slot, Array* args, String* retTy)
        {
        emitVtblCheck(recvVal);
        IRInsn* d = IRInsn.with(String.withCString("VTblDispatch"));
        d.add(IROperand.useVal(recvVal));
        d.add(IROperand.immI((i32)slot + (i32)vtblSlotBias(),
                             String.withCString("U16")));
        for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
            d.add(IROperand.useVal((IRValue*)args.get(i)));
        d.add(IROperand.useVal(_mem));
        IRValue* r = (IRValue*)0;
        if (retTy != 0 && !isName(stripQual(retTy), "void"))
            {
            r = new IRValue(_tupleIrRet != (String*)0 ? _tupleIrRet : irType(retTy));
            d.setRes(r);
            }
        IRValue* nm = new IRValue(String.withCString("Mem"));
        d.setMemRes(nm);
        d.setCc(dispatchConv());
        _blk.add(d);
        _mem = nm;
        // A `throws` method reached through a table may have raised: the
        // check first, as after a direct call, since on the raising path the
        // result is indeterminate (#874, #1045).
        bool raises = _dispThrows;
        _dispThrows = false;
        if (raises)
            emitErrorCheckAfterCall();
        if (_tupleIrRet == (String*)0)
            noteOwnedTemp(r, retTy);
        return r;
        }

    // A dispatch's calling convention: Standard, or `CallConv::Va<N>` when the
    // method is variadic, N the position its tail starts (the receiver
    // counted). The back end cannot see a dispatch's callee — with -c the
    // vtable may not be in the module at all — and arm9 starts an xc variadic
    // tail 8-aligned, so a dispatch has to say where (#664). Every pass that
    // clones or devirtualises an instruction carries the convention.
    String* dispatchConv(void)
        {
        u32 va = _dispVa;
        _dispVa = (u32)0;
        if (va == (u32)0)
            return String.withCString("CallConv::Standard");
        String* c = String.withCString("CallConv::Va");
        c.append(String.withU32(va));
        return c;
        }

    // The call OPCODE follows the callee's PLACEMENT, not the call site: a
    // banked callee lives in a window that has to be selected before the jump
    // and restored after it, so reaching it is a different instruction.
    // A free-function call follows the same rule, as it does in the original
    // (its emitCall derives the opcode from the callee symbol for every
    // call): a `:banked` function is reached through CallBanked. A free
    // function's symbol is never cloaked, and its `banked` comes from this
    // flag, so the declaration answers without a symbol-table scan.
    String* placedCallOp(Node* decl)
        {
        if (decl != 0 && decl.hasFlag((u32)NF_BANKED))
            return String.withCString("CallBanked");
        return String.withCString("Call");
        }

    String* placedCallConv(Node* decl)
        {
        if (decl != 0 && decl.hasFlag((u32)NF_BANKED))
            return String.withCString("CallConv::Banked");
        return String.withCString("CallConv::Standard");
        }

    IRValue* emitMethodCall(String* sym, IRValue* recvVal, Array* args,
                            String* retTy, bool hasRes)
        {
        String* op = String.withCString("Call");
        String* conv = String.withCString("CallConv::Standard");
        IRSymbol* callee = symbolNamed(sym);
        if (callee != 0 && callee.cloaked())
            {
            op = String.withCString("CallCloaked");
            conv = String.withCString("CallConv::Cloaked");
            }
        else if (callee != 0 && callee.banked())
            {
            op = String.withCString("CallBanked");
            conv = String.withCString("CallConv::Banked");
            }
        IRInsn* c = IRInsn.with(op);
        c.add(IROperand.sym(sym));
        if (recvVal != 0)
            c.add(IROperand.useVal(recvVal));
        for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
            c.add(IROperand.useVal((IRValue*)args.get(i)));
        c.add(IROperand.useVal(_mem));
        IRValue* r = (IRValue*)0;
        if (hasRes)
            {
            r = new IRValue(_tupleIrRet != (String*)0 ? _tupleIrRet : methodCallRet(sym, retTy));
            c.setRes(r);
            }
        IRValue* nm = new IRValue(String.withCString("Mem"));
        c.setMemRes(nm);
        c.setCc(conv);
        _blk.add(c);
        _mem = nm;
        // The check first: on the raising path the result is indeterminate
        // and is not one of the temporaries released there (#874).
        if (callee != 0 && callee.isThrowing())
            emitErrorCheckAfterCall();
        if (_tupleIrRet == (String*)0)
            noteOwnedTemp(r, retTy);
        return r;
        }

    // The number of parameters in a function signature `(A, B) -> R`. A type
    // spelling nests its own parentheses (`Ptr(Agg(7), unbanked)`), so only a
    // comma at depth one separates two parameters.
    u32 sigParamCount(String* sig)
        {
        if (sig == 0 || sig.byteLength() == (u32)0 || sig.byteAt((u32)0) != (u8)'(')
            return (u32)0;
        u32 depth = (u32)0;
        u32 commas = (u32)0;
        bool any = false;
        for (u32 i = (u32)0; i < sig.byteLength(); i = i + (u32)1)
            {
            u8 ch = sig.byteAt(i);
            if (ch == (u8)'(')
                depth = depth + (u32)1;
            else if (ch == (u8)')')
                {
                depth = depth - (u32)1;
                if (depth == (u32)0)
                    break;
                }
            else if (ch == (u8)',' && depth == (u32)1)
                commas = commas + (u32)1;
            else if (ch != (u8)' ')
                any = true;
            }
        return any ? commas + (u32)1 : (u32)0;
        }

    IRSymbol* symbolNamed(String* name)
        {
        return _m.symNamed(name);
        }

    // The method a call resolved to. The ANALYSER already chose among the
    // overloads and stamped the mangled name it chose; re-deciding here by
    // name alone picks whichever is declared first, which is how a
    // `print(i16)` became a `print(string)` and the argument was reinterpreted
    // as a pointer. So the mangled name is the answer, and the by-name walk is
    // only the fallback for a call the analyser left unstamped.
    // In a class the compiler made from a function's code (a par block's,
    // NF_PARBLOCK, or a block literal's, BlkImpl$n), a bare call naming a
    // method the class only inherits means the free function of that name
    // when there is one: the code was written outside any class. As sema's
    // inheritedLosesToFree (#1359); the class's own methods still win.
    bool inheritedLosesToFree(Node* call)
        {
        if (_curClass == 0 || call.name() == 0 || _funcGroups == (Map*)0 || _funcGroups.get((Hashable*)call.name()) == 0)
            return false;
        Node* cd = _curClass.decl();
        if (cd == 0)
            return false;
        bool synth = cd.hasFlag((u32)NF_PARBLOCK)
                     || (cd.name() != 0 && cd.name().hasPrefix(String.withCString("BlkImpl$")));
        if (!synth)
            return false;
        Node* decl = methodDeclFor(_curClass, call);
        if (decl == 0)
            return false;
        for (u32 k = (u32)0; k < cd.kidCount(); k = k + (u32)1)
            if (cd.kid(k) == decl)
                return false;
        return true;
        }

    Node* methodDeclFor(ClassInfo* ci, Node* call)
        {
        String* mangled = call.sym();
        for (ClassInfo* c = ci; c != 0; c = c.parent())
            {
            Node* d = c.decl();
            for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
                {
                Node* m = d.kid(i);
                if (m.kind() != (u16)nkMethodDecl || !m.name().equals(call.name()))
                    continue;
                if (mangled == 0)
                    return m;
                String* ms = m.sym() == 0 ? m.name() : m.sym();
                if (ms.equals(mangled))
                    return m;
                }
            }
        // No overload carried that mangled name — fall back to the name.
        for (ClassInfo* c = ci; c != 0; c = c.parent())
            {
            Node* d = c.decl();
            for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
                {
                Node* m = d.kid(i);
                if (m.kind() == (u16)nkMethodDecl && m.name().equals(call.name()))
                    return m;
                }
            }
        return (Node*)0;
        }

    // `<owner>$<mangled>`, with the owner the analyser named where it did and
    // the declaring class otherwise.
    String* methodSymbolFor(ClassInfo* ci, Node* call)
        {
        String* mangled = call.sym() == 0 ? call.name() : call.sym();
        if (call.cls() != 0)
            {
            String* sym = String.withString(call.cls());
            sym.appendByte((u8)'$');
            sym.append(mangled);
            if (symbolExists(sym))
                return sym;
            }
        for (ClassInfo* c = ci; c != 0; c = c.parent())
            {
            String* sym = String.withString(c.name());
            sym.appendByte((u8)'$');
            sym.append(mangled);
            if (symbolExists(sym))
                return sym;
            }
        String* sym = String.withString(ci.name());
        sym.appendByte((u8)'$');
        sym.append(mangled);
        return sym;
        }

    // A strong SLOT in memory owns what it holds, so overwriting it is the
    // same three steps as overwriting a strong local: read what is there,
    // retain a borrowed newcomer, release the incumbent, then store. Reading
    // first is what makes `x.f = x.f` safe.
    void storeStrongSlot(IRValue* addr, IRValue* v, String* slotTy, Node* rhs)
        {
        if (!isClassPointer(slotTy))
            {
            storeThrough(addr, v);
            return;
            }
        IRValue* old = loadThrough(addr, slotTy);
        if (rhsIsBorrowed(rhs))
            {
            if (isAnyClassPointer(rhs.ty()))
                refOp(String.withCString("Retain"), v);
            }
        else
            {
            consumeOwnedTemp(v);
            }
        refOp(String.withCString("Release"), old);
        storeThrough(addr, v);
        }

    // An IVAR is reached through `self`, whether or not the source said so.
    // `_n` inside a method means `self._n`, and the address is the same
    // FieldAddr either way.
    i32 ivarIndexOf(String* name)
        {
        if (_curClass == 0 || _self == 0 || name == 0)
            return (i32)-1;
        Object* o = _curClass.ivarIndex().get((Hashable*)name);
        if (o == 0)
            return (i32)-1;
        return (i32)((Number*)o).asU32();
        }

    IRValue* ivarAddr(String* name, Node* at)
        {
        String* ty = (String*)_curClass.ivarType().get((Hashable*)name);
        return ivarAddrAs(name, at, ivarFieldPtr(ty));
        }

    // As ivarAddr, typed as `ptrTy` (an array ivar's decayed address, #1798).
    IRValue* ivarAddrAs(String* name, Node* at, String* ptrTy)
        {
        // A static method has no instance, so in a class that makes instances
        // a field named there is a mistake: it would read and write the
        // class's one `__sdata` copy, shared by nobody. (A class whose methods
        // are all static keeps its state that way on purpose.)
        if (_staticSelfClass != (String*)0 && classMakesInstances(_curClass))
            {
            String* msg = String.withCString("'");
            msg.append(name);
            msg.appendCString("' is an instance field of ");
            msg.append(_curClass.name());
            msg.appendCString(", and a static method has no instance: make the field static, or the method an instance method");
            errorAtNode(msg, at);
            }
        return fieldAddr(_self, (u32)ivarIndexOf(name), ptrTy);
        }

    // Does the class declare an instance method of its own, other than init?
    // Only then does it make instances whose fields a static method could be
    // mistaken for. An all-static class's init sets up its class state
    // (Assert's counters, Math's seed), so it does not count.
    static bool classMakesInstances(ClassInfo* ci)
        {
        if (ci == (ClassInfo*)0 || ci.decl() == (Node*)0)
            return false;
        Node* d = ci.decl();
        for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
            {
            Node* m = d.kid(i);
            // Sema's own description() (line 0 of <synth-description>; every
            // class gets one) is made, not written, as the reference's
            // isSynthesized says: it does not count either.
            bool madeDescription = m.name() != (String*)0 && m.name().equals(String.withCString("description"))
                                   && m.line() == (u32)0;
            if (m.kind() == (u16)nkMethodDecl && !m.hasFlag((u32)NF_STATIC) && !m.hasFlag((u32)NF_SYNTH)
                && !madeDescription
                && !(m.name() != (String*)0 && m.name().equals(String.withCString("init"))))
                return true;
            }
        return false;
        }

    // ── ARC ──────────────────────────────────────────────────────────────
    // A reference is OWNED or BORROWED, and the difference is whether anything
    // has to be undone. `new T()` hands over a +1 the slot adopts, so it needs
    // no Retain; every other way of naming an object borrows it, so a strong
    // slot has to take its own. Scope exit releases what the scope owns, in
    // reverse order of acquisition.

    // -fcheck-freed (#2000): is a release here checked, so its object can be
    // read from the temporary's slot? A poison word released unchecked would
    // be a crash, not a report.
    bool cfReleaseChecked(void)
        {
        return _checkFreed && _blk != 0 && _blk.term() == (IRInsn*)0 && _cfStmt != 0 && _cfStmt.file() != 0
            && !isSynthesisedSite(_cfStmt) && !inParBlock();
        }

    // The prologue's end: the slots this function makes are poisoned here.
    void cfMarkEntry(void)
        {
        if (!_checkFreed || inParBlock() || _uncheckedFn || _blk == 0 || _blk.term() != (IRInsn*)0)
            return;
        _cfEntryBlk = _blk;
        _cfFn = _fn;
        _cfEntryAt = _blk.insns().count();
        _cfEntryMem = _mem;
        _cfSlot = new Map();
        _cfSlots = new Array();
        }

    // A new pending temporary: a slot of its own, holding it.
    void cfKeepTemp(IRValue* v)
        {
        if (_cfEntryBlk == 0 || _cfFn != _fn || _cfNoSlot || v == 0 || _blk == 0 || _blk.term() != (IRInsn*)0
            || !isPtrIr(v.ty()))
            return;
        u32 off = _fn.pinnedSize();
        IRPinned* p = IRPinned.with(new IRValue(String.withCString("U64")), String.withCString("U64"), off, false);
        _fn.addPinned(p);
        _fn.setPinnedSize(off + (u32)8);
        _cfSlots.add((Object*)p);
        _cfSlot.set((Hashable*)Number.withU32(v.seq()), (Object*)p);
        Array* ops = new Array();
        ops.add((Object*)IROperand.useVal(v));
        IRValue* bits = emit(String.withCString("PtrToInt"), String.withCString("U64"), ops);
        storeThrough(pinSlotAddr(p), bits, false);
        }

    // The temporary's slot gets a poison word: 0x00000BADF00DF00D, not set
    // on this path (or taken by something else); 0x00000DEADF00DF00D,
    // released. No allocation can return either.
    void cfPoisonTemp(IRValue* v, i64 word)
        {
        if (_cfSlot == 0 || _cfFn != _fn || v == 0 || _blk == 0 || _blk.term() != (IRInsn*)0)
            return;
        Object* s = _cfSlot.get((Hashable*)Number.withU32(v.seq()));
        if (s == 0)
            return;
        storeThrough(pinSlotAddr((IRPinned*)s), constOf(word, String.withCString("u64")), false);
        }

    // An owned temporary's release. Under -fcheck-freed, what is released is
    // what its slot holds, so a release on a path that never made it, or
    // after it was released, hands the check a poison word and stops there.
    void releaseOwned(IRValue* v)
        {
        Object* s = _cfSlot != 0 && _cfFn == _fn && v != 0 ? _cfSlot.get((Hashable*)Number.withU32(v.seq())) : (Object*)0;
        if (s == 0 || !cfReleaseChecked())
            {
            refOp(String.withCString("Release"), v);
            cfPoisonTemp(v, (i64)0x00000DEADF00DF00D);
            return;
            }
        IRValue* bits = loadThroughIr(pinSlotAddr((IRPinned*)s), String.withCString("U64"));
        Array* ops = new Array();
        ops.add((Object*)IROperand.useVal(bits));
        IRValue* x = emit(String.withCString("IntToPtr"), v.ty(), ops);
        refOp(String.withCString("Release"), x);
        cfPoisonTemp(v, (i64)0x00000DEADF00DF00D);
        }

    // The function's end: its slots are poisoned at entry, after the
    // prologue. The stores go in where the prologue ended, and what used the
    // memory token there uses the last store's instead.
    void cfPoisonAtEntry(void)
        {
        if (_cfEntryBlk == 0 || _cfFn != _fn || _cfSlots == 0 || _cfSlots.count() == (u32)0)
            return;
        IRBlock* keepBlk = _blk;
        IRValue* keepMem = _mem;
        IRBlock* tmp = new IRBlock(String.withCString("cf_entry"));
        _blk = tmp;
        _mem = _cfEntryMem;
        IRValue* word = constOf((i64)0x00000BADF00DF00D, String.withCString("u64"));
        for (u32 i = (u32)0; i < _cfSlots.count(); i = i + (u32)1)
            storeThrough(pinSlotAddr((IRPinned*)_cfSlots.get(i)), word, false);
        IRValue* after = _mem;
        _blk = keepBlk;
        _mem = keepMem == _cfEntryMem ? after : keepMem;
        Array* ins = tmp.insns();
        for (u32 b = (u32)0; b < _fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* q = (IRBlock*)_fn.blocks().get(b);
            for (u32 i = (u32)0; i < q.phis().count(); i = i + (u32)1)
                cfRenameMem((IRInsn*)q.phis().get(i), after);
            for (u32 i = (u32)0; i < q.insns().count(); i = i + (u32)1)
                cfRenameMem((IRInsn*)q.insns().get(i), after);
            if (q.term() != (IRInsn*)0)
                cfRenameMem(q.term(), after);
            }
        for (u32 i = (u32)0; i < ins.count(); i = i + (u32)1)
            _cfEntryBlk.insns().insert(_cfEntryAt + i, ins.get(i));
        }

    void cfRenameMem(IRInsn* n, IRValue* to)
        {
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() == (u8)OPK_USE && o.val() == _cfEntryMem)
                n.ops().set(k, (Object*)IROperand.useVal(to));
            }
        }

    void refOp(String* mnemonic, IRValue* p)
        {
        // -fcheck-freed (#2000): a retain of a freed object traps; a release
        // traps on one too, and otherwise names itself as the release the
        // object it frees, if any, was freed by.
        // Not in code the compiler wrote itself (no statement, or a `<…>`
        // file): it has no site to name.
        if (_checkFreed && _blk != 0 && _blk.term() == (IRInsn*)0 && _cfStmt != 0 && _cfStmt.file() != 0
            && !isSynthesisedSite(_cfStmt) && !inParBlock())
            {
            IRValue* sv = stringAddr(stmtSite());
            if (sv != 0)
                {
                Array* a = new Array();
                a.add((Object*)p);
                a.add((Object*)sv);
                if (isName(mnemonic, "Release"))
                    emitHelperVoid(String.withCString("_xtc_freed_site"), a);
                else
                    {
                    IRValue* cv = stringAddr(String.withCString("object"));
                    if (cv != 0)
                        {
                        a.add((Object*)cv);
                        emitHelperVoid(String.withCString("_xtc_check_live"), a);
                        }
                    }
                }
            }
        IRInsn* i = IRInsn.with(mnemonic);
        IRValue* nextMem = new IRValue(String.withCString("Mem"));
        i.setMemRes(nextMem);
        i.add(IROperand.useVal(p));
        i.add(IROperand.useVal(_mem));
        _blk.add(i);
        _mem = nextMem;
        }

    // A strong SLOT is one spelled as a pointer. `Box b = new Box()` names the
    // same object but is not a pointer type, so it owns nothing and nothing is
    // released for it — which is exactly what the original decides, and the
    // difference is visible at every scope exit.
    // A class pointer however it is SPELLED, weak included. The distinction
    // matters exactly once: a weak SLOT is not ARC-tracked storage, but a
    // weak VALUE read into a strong slot is a reference the slot now owns and
    // must claim. Answering NO there let the strong slot hold a pointer whose
    // only other owner could go away.
    // A stack class returned BY VALUE (`V make() { V v; ...; return v; }`)
    // travels as its instance aggregate, as a struct does, so the back end
    // passes it through the target's result buffer. It used to return the
    // ADDRESS of the callee's own instance: a pointer into a frame already
    // gone, which a caller copied from in time by luck, or stored as the
    // instance's first word (UXKit, 2026-10-28).
    // A bare class return type is ambiguous: `Node init() { return self; }`
    // hands back a reference. The BODY says which: a function returns by value
    // exactly when one of its returns names a stack instance it declared
    // itself (`V v;` or `V v(args)`), or one of its parameters that takes the
    // class by value. Blocks, ifs and loops are walked; the reference walks the
    // same ones.
    //
    // A declaration with no body (a library's function or method, from its
    // interface) returns by value when the interface says so: the library
    // decided it from the body and recorded it (NF_BYVALUE), so the client's
    // call takes the result as the library returns it. A decision made here
    // from a body is recorded on the declaration the same way, for the
    // interface this compilation writes.
    bool returnsByValue(Node* d, Node* body)
        {
        // A tensor (the parser's fuseTensorTypes) is a value, never a
        // reference: returned by value whatever the body returns, and with no
        // body at all. As the reference.
        if (d != 0 && d.op() != 0 && !isMultiReturn(d.op()))
            {
            String* trt = firstReturn(d.op());
            if (stripQual(trt).hasPrefix(String.withCString("__tensor_")) && valueClassOf(trt) != 0)
                return true;
            }
        if (d != 0 && body == 0)
            return d.hasFlag((u32)NF_BYVALUE);
        if (d == 0 || isMultiReturn(d.op()))
            return false;
        String* rt = firstReturn(d.op());
        if (valueClassOf(rt) == 0)
            return false;
        Map* inst = new Map();
        // …or one of its parameters that takes the class by value (an
        // instance of the function's own).
        for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
            {
            Node* p = d.kid(i);
            if (p.kind() == (u16)nkParam && p.name() != 0 && !isName(p.name(), "self") && p.op() != 0
                && !Types.isPointer(p.op()) && stripQual(p.op()).equals(stripQual(rt)))
                inst.set((Hashable*)p.name(), (Object*)p);
            }
        rbvDecls(body, stripQual(rt), wholeAssignedNames(body), inst);
        if (!rbvReturns(body, inst))
            return false;
        d.addFlag((u32)NF_BYVALUE);
        return true;
        }

    static bool rbvWalks(u16 k)
        {
        return k == (u16)nkBlock || k == (u16)nkIf || k == (u16)nkWhile || k == (u16)nkForCStyle || k == (u16)nkForIn;
        }

    // The locals a body assigns whole (`name = …`) where the name is a class
    // pointer or an instance: the pre-scan's _assignedNames for that body,
    // collected without disturbing the current function's. As the reference.
    NameList* wholeAssignedNames(Node* body)
        {
        NameList* ampTaken = _ampTaken;
        NameList* ampWhole = _ampWhole;
        NameList* asmNamed = _asmNamed;
        NameList* vaCursors = _vaCursors;
        NameList* assigned = _assignedNames;
        _ampTaken = new NameList();
        _ampWhole = new NameList();
        _asmNamed = new NameList();
        _vaCursors = new NameList();
        _assignedNames = new NameList();
        collectAddressTaken(body, new Array());
        NameList* r = _assignedNames;
        _ampTaken = ampTaken;
        _ampWhole = ampWhole;
        _asmNamed = asmNamed;
        _vaCursors = vaCursors;
        _assignedNames = assigned;
        return r;
        }

    void rbvDecls(Node* n, String* cls, NameList* assigned, Map* out)
        {
        if (n == 0)
            return;
        u16 k = n.kind();
        if (k == (u16)nkVariableDecl)
            {
            // …initialised by a copy or a call's result too: that is a slot of
            // its own (`V b = make(); return b;`). Only a name bound straight
            // to a stack instance's method result has none, unless the name is
            // assigned whole later (#916).
            if (n.name() != 0 && n.op() != 0 && !Types.isPointer(n.op()) && stripQual(n.op()).equals(cls)
                && (n.kidCount() == (u32)0 || n.kid((u32)0).ty() == 0 || !stripQual(n.kid((u32)0).ty()).equals(cls)
                    || !bindsWithoutSlot(n.kid((u32)0))
                    || (n.kid((u32)0).kind() != (u16)nkNew && assigned.has(n.name()))))
                out.set((Hashable*)n.name(), (Object*)n);
            return;
            }
        if (!rbvWalks(k))
            return;
        for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
            rbvDecls(n.kid(i), cls, assigned, out);
        }

    bool rbvReturns(Node* n, Map* inst)
        {
        if (n == 0)
            return false;
        u16 k = n.kind();
        if (k == (u16)nkReturn)
            {
            if (n.kidCount() == (u32)0)
                return false;
            Node* e = n.kid((u32)0);
            if (e.kind() == (u16)nkIdent && e.name() != 0 && inst.get((Hashable*)e.name()) != 0)
                return true;
            // `return makeV();`: a call to a function or static method that
            // itself returns the class by value hands back an instance, which
            // leaves by value too (#758).
            return (e.kind() == (u16)nkCall || e.kind() == (u16)nkMethodCall) && valueClassOf(e.ty()) != 0
                   && rbvCallByValue(e);
            }
        if (!rbvWalks(k))
            return false;
        for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
            if (rbvReturns(n.kid(i), inst))
                return true;
        return false;
        }

    // Does this call reach a function, or a static method, that returns the
    // class by value? A cycle of such returns (f returns g(), g returns f())
    // counts as not.
    bool rbvCallByValue(Node* e)
        {
        Node* decl = (Node*)0;
        Node* body = (Node*)0;
        if (e.kind() == (u16)nkCall)
            {
            Object* d = e.sym() == 0 ? (Object*)0 : _funcsBySym.get((Hashable*)e.sym());
            if (d == 0)
                {
                d = _funcs.get((Hashable*)e.name());
                if (d != 0 && e.sym() != 0 && ((Node*)d).sym() != 0 && !((Node*)d).sym().equals(e.sym()))
                    d = (Object*)0;
                }
            decl = (Node*)d;
            body = fnBodyOf(decl);
            }
        else if (e.kind() == (u16)nkMethodCall && e.kidCount() > (u32)0)
            {
            Node* rv = e.kid((u32)0);
            ClassInfo* ci = rv.kind() == (u16)nkIdent && rv.name() != 0 ? classFor(rv.name()) : (ClassInfo*)0;
            if (ci != 0)
                {
                decl = methodDeclFor(ci, e);
                if (decl != 0 && decl.hasFlag((u32)NF_STATIC))
                    body = methodBody(decl);
                else
                    decl = (Node*)0;
                }
            }
        if (decl == 0)
            return false;
        // A library's, from its interface.
        if (body == 0)
            return decl.hasFlag((u32)NF_BYVALUE);
        if (_rbvStack == (Array*)0)
            _rbvStack = new Array();
        for (u32 i = (u32)0; i < _rbvStack.count(); i = i + (u32)1)
            if ((Node*)_rbvStack.get(i) == decl)
                return false;
        _rbvStack.add((Object*)decl);
        bool r = returnsByValue(decl, body);
        _rbvStack.removeLast();
        return r;
        }

    // A function declaration's body block, or 0 for a prototype.
    Node* fnBodyOf(Node* d)
        {
        if (d == 0)
            return (Node*)0;
        for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
            if (d.kid(i).kind() == (u16)nkBlock)
                return d.kid(i);
        return (Node*)0;
        }

    // A method call's result type: the instance aggregate when the method was
    // registered returning one by value, else the declared type's.
    String* methodCallRet(String* sym, String* retTy)
        {
        Object* fr = sym != 0 ? _methodRetIr.get((Hashable*)sym) : (Object*)0;
        if (fr != 0 && IRType.isAgg((String*)fr) && valueClassOf(retTy) != 0)
            return (String*)fr;
        return irType(retTy);
        }

    // A class named without `*`, already registered: the type of a stack
    // instance, or of a class instance taken by value. Nothing is resolved.
    bool namesRegisteredValueClass(String* ty)
        {
        return ty != 0 && !Types.isPointer(ty) && classFor(stripQual(ty)) != (ClassInfo*)0;
        }

    // The class a by-value class type names, or 0.
    ClassInfo* valueClassOf(String* ast)
        {
        if (ast == 0 || Types.isPointer(ast))
            return (ClassInfo*)0;
        // A tensor class's method may return another tensor class the
        // pre-scan has not reached yet (a slice of a tensor<f32, 2> is a
        // tensor<f32, 1>, written after it): its layout, on demand, so the
        // method returns it by value. As the reference.
        if (stripQual(ast).hasPrefix(String.withCString("__tensor_")))
            return classResolving(ast);
        return classFor(stripQual(ast));
        }

    // ── instances held by value inside another (#564) ────────────────────
    // An ivar whose type names a class without `*` (`Inner inner;`) is an
    // instance laid out inside its owner: set up with the owner, torn down by
    // the owner's dealloc, and copied with it. Its class, or 0 for any other
    // ivar.
    ClassInfo* valueIvarClass(String* ty)
        {
        if (ty == 0 || Types.isPointer(ty) || isArrayLike(ty) || isWeakSlot(ty))
            return (ClassInfo*)0;
        return classFor(stripQual(ty));
        }

    // A field of the instance as the instance pointer an ivar held by value
    // is, or as a pointer to any other ivar's type.
    String* ivarFieldPtr(String* ty)
        {
        ClassInfo* vc = valueIvarClass(ty);
        if (vc != 0)
            return vc.selfPtr();
        return ptrTo(irType(ty));
        }

    // The layout of the class an ivar holds by value, built now if it has not
    // been. A class that would hold itself has no size, and is refused.
    bool namesClassByValue(String* ty)
        {
        if (ty == 0 || Types.isPointer(ty) || isArrayLike(ty) || isWeakSlot(ty))
            return false;
        return _classDecls.get((Hashable*)stripQual(ty)) != 0;
        }

    ClassInfo* valueIvarLayout(Node* owner, Node* iv)
        {
        if (!namesClassByValue(iv.op()))
            return (ClassInfo*)0;
        String* key = stripQual(iv.op());
        ClassInfo* ci = classResolving(key);
        if (ci == 0)
            {
            String* m = String.withCString("ivar '");
            m.append(iv.name());
            m.appendCString("' of class '");
            m.append(owner.name());
            m.appendCString("' holds a '");
            m.append(key);
            m.appendCString("' by value, which contains it: declare it '");
            m.append(key);
            m.appendCString("* ");
            m.append(iv.name());
            m.appendCString(";'");
            giveUp(m);
            }
        return ci;
        }

    // Each instance the class holds by value, its ancestors' included, set up
    // as a stack instance is: ivars zeroed, vtable seeded, its own members,
    // then its zero-argument init. The owner's init runs after.
    void setUpValueMembers(IRValue* addr, ClassInfo* ci)
        {
        Array* names = sortedByIvarIndex(ci);
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* nm = (String*)names.get(i);
            ClassInfo* mc = valueIvarClass((String*)ci.ivarType().get((Hashable*)nm));
            if (mc == 0)
                continue;
            u32 slot = ((Number*)ci.ivarIndex().get((Hashable*)nm)).asU32();
            // Its forward header (#636), the two hidden fields before it: the
            // distance back to this object (the instance's own offset in it)
            // and the word 0xC000C000, so a retain or release through a
            // pointer to the inner instance counts this object. A par block's
            // class has none (addIvarFields).
            if (ci.decl() == 0 || !ci.decl().hasFlag((u32)NF_PARBLOCK))
                {
                IRType* at = IRType.of(ci.agg());
                IRLayout* lay = at != (IRType*)0 && at.aggId() < _m.layouts().count() ? (IRLayout*)_m.layouts().get(at.aggId()) : (IRLayout*)0;
                if (lay != (IRLayout*)0 && slot >= (u32)2)
                    {
                    String* u32t = String.withCString("U32");
                    storeThrough(fieldAddr(addr, slot - (u32)2, ptrTo(u32t)), constOfIr((i64)lay.offsetAt(slot), u32t));
                    storeThrough(fieldAddr(addr, slot - (u32)1, ptrTo(u32t)), constOfIr((i64)3221274624, u32t));
                    // The program makes forward headers: a back end whose
                    // retain and release walk them only when asked (wasm32)
                    // sees this marker. Nothing calls it.
                    runtimeHelper(String.withCString("_xtc_fwd_headers"));
                    }
                }
            setUpInstance(fieldAddr(addr, slot, mc.selfPtr()), mc, true);
            }
        }

    // One instance held by value set up in place: ivars zeroed (unless its
    // storage starts zeroed, as a global's does), vtable seeded, its own
    // members, then its zero-argument init.
    void setUpInstance(IRValue* ma, ClassInfo* mc, bool zero)
        {
        if (zero)
            {
            zeroInitIvars(ma, mc);
            stackZeroStructs(ma, mc);
            }
        stampInstanceIdentity(ma, mc);
        setUpValueMembers(ma, mc);
        Node* init = zeroArgInit(mc);
        if (init != 0)
            emitMethodCall(methodSymbolName(mc.decl(), init), ma,
                           new Array(), (String*)0, false);
        }

    // The class of the global instance `name` names (#641), or 0: a local of
    // the same name hides it.
    ClassInfo* globalInstanceClass(String* name)
        {
        if (name == 0 || _valueGlobals == 0 || pinOf(name) != 0 || _locals.get((Hashable*)name) != 0)
            return (ClassInfo*)0;
        return (ClassInfo*)_valueGlobals.get((Hashable*)name);
        }

    // The address of the global instance `name`, as the class.
    IRValue* globalInstanceAddr(String* name, ClassInfo* ci)
        {
        Array* ops = new Array();
        ops.add((Object*)IROperand.sym(globalSymName(name)));
        return emit(String.withCString("AddrOf"), ci.selfPtr(), ops);
        }

    // `obj.m = v` / `m = v` of an instance held by value: a copy into the
    // member's bytes, retaining what it refers to, after the old member
    // comes apart.
    void valueIvarAssign(IRValue* recv, u32 slot, ClassInfo* mc, Node* rhs)
        {
        IRValue* src = lowerExpr(rhs);
        if (_failed)
            return;
        if (src == 0 || !isPtrIr(src.ty()))
            {
            giveUpAt(String.withCString("an instance held by value takes an instance"), rhs);
            return;
            }
        valueCopyInto(src, fieldAddr(recv, slot, mc.selfPtr()), (IRPinned*)0, mc, true, rhs);
        }

    // A call that handed back a class instance by value: its aggregate goes
    // into a slot of THIS frame, and the expression is that slot's address,
    // the instance pointer every use of a class value expects.
    IRValue* spillClassValue(IRValue* r, Node* call)
        {
        if (r == 0 || !IRType.isAgg(r.ty()))
            return r;
        ClassInfo* ci = valueClassOf(call.ty());
        if (ci == 0 || !ci.agg().equals(r.ty()))
            return r;
        u32 off = _fn.pinnedSize();
        IRPinned* p = IRPinned.with(new IRValue(r.ty()), r.ty(), off, true);
        _fn.addPinned(p);
        _fn.setPinnedSize(off + irWidth(r.ty()));
        Array* aops = new Array();
        aops.add((Object*)IROperand.useVal(p.val()));
        IRValue* a = emit(String.withCString("AddrOf"), ci.selfPtr(), aops);
        storeThrough(a, r);
        _freshVals.add((Object*)a);
        // An instance that owns references is held by this slot until
        // something adopts it (#551).
        if (stackDeallocSym(ci) != (String*)0)
            {
            stackRelink(a, ci);
            noteValueTemp(a, ci);
            }
        return a;
        }

    bool isAnyClassPointer(String* t)
        {
        if (t == 0)
            return false;
        String* s = stripQual(t);
        if (s.byteLength() == (u32)0 || s.byteAt(s.byteLength() - (u32)1) != (u8)'*')
            return false;
        String* pointee = s.substringBytes((u32)0, s.byteLength() - (u32)1);
        return classFor(pointee) != 0 || _protocols.get((Hashable*)pointee) != 0 || isForwardClass(pointee);
        }

    // A `weak:T@` — auto-zeroing and owning nothing. A `^` is auto-zeroing
    // too but is a PAIR, and registers its recv word rather than its slot.
    bool isWeakClassPtr(String* t)
        {
        return t != 0 && isWeakSlot(t) && !isBoundSig(stripQual(t));
        }

    bool isClassPointer(String* t)
        {
        if (t == 0)
            return false;
        // A WEAK reference does not own — that is the whole of what weak
        // means — so it is never a strong slot however it is spelled.
        if (isWeakSlot(t))
            return false;
        String* s = stripQual(t);
        if (s.byteLength() == (u32)0 || s.byteAt(s.byteLength() - (u32)1) != (u8)'*')
            return false;
        String* pointee = s.substringBytes((u32)0, s.byteLength() - (u32)1);
        // A PROTOCOL pointer owns its referent exactly as a class pointer
        // does — which class is behind it changes nothing about who holds it.
        // So does a pointer to a class only `class X;` declares (#1755).
        return classFor(pointee) != 0 || _protocols.get((Hashable*)pointee) != 0 || isForwardClass(pointee);
        }

    // A +1 arrives from `new`, and from any CALL that yields a class pointer:
    // a function handing back a reference hands back a claim on it, and the
    // slot adopts that rather than taking a second. A `^` call counts too —
    // it is dynamic, so there is no name to ask, and the convention is +1.
    //
    // A CAST is transparent to ownership: `(Number@ ?)m.get(k)` is as owned as
    // `m.get(k)`. Everything else is BORROWED, and the default has to say so —
    // getting "borrowed" wrong leaks, getting "owned" wrong frees an object
    // that is still reachable, and the second is much harder to find.
    // The method call an overloaded operator became (sema hung it past the
    // operands, NF_OPCALL), or the node itself.
    static Node* opCallOrSelf(Node* n)
        {
        Node* oc = Node.opCallOf(n);
        return oc != 0 ? oc : n;
        }

    // A call's argument. One read straight from storage the
    // callee can reach -- a field (named bare or through an object), a
    // global, an array element, or a local whose address is taken -- is kept
    // alive by the caller until the end of the statement (#2001): parameters
    // are borrowed, so a callee that drops what the field held would free its
    // own argument while still using it. A local, a parameter, `self` and a
    // call's own result need nothing: the frame or the statement holds them.
    // Nor does a receiver: a method retains `self` on entry.
    IRValue* lowerArg(Node* a)
        {
        IRValue* v = lowerExpr(a);
        if (_failed || v == (IRValue*)0 || a == (Node*)0 || a.ty() == (String*)0)
            return v;
        if (!isAnyClassPointer(a.ty()) || !argReadsSlot(a))
            return v;
        refOp(String.withCString("Retain"), v);
        // Registered by the strong type: a weak field's read is kept alive
        // the same way, and its release must not be skipped.
        noteOwnedTemp(v, stripQual(a.ty()));
        return v;
        }

    bool argReadsSlot(Node* a)
        {
        while (a != (Node*)0 && a.kind() == (u16)nkCast && a.kidCount() > (u32)0)
            a = a.kid((u32)0);
        if (a == (Node*)0)
            return false;
        u16 k = a.kind();
        if (k == (u16)nkMember)
            return true;
        if (k == (u16)nkSubscript)
            return !a.hasFlag((u32)NF_OPCALL);
        if (k != (u16)nkIdent || a.name() == (String*)0 || isName(a.name(), "self"))
            return false;
        if (pinOf(a.name()) != (IRPinned*)0)
            return true;
        if (_locals.get((Hashable*)a.name()) != (Object*)0)
            return false;
        // A bare ivar, a static ivar or a global.
        return true;
        }

    bool rhsIsBorrowed(Node* rhs)
        {
        if (rhs == 0)
            return true;
        // An overloaded operator's result is its method call's.
        rhs = Lower.opCallOrSelf(rhs);
        u16 k = rhs.kind();
        if (k == (u16)nkNew)
            return false;
        if (k == (u16)nkCast)
            return rhsIsBorrowed(rhs.kid((u32)0));
        if (k == (u16)nkCall)
            {
            if (rhs.boundCall())
                return false;
            // `va_arg(ap, T@)` is not a call: it reads a reference the
            // CALLER still holds out of the argument pack, so it is borrowed.
            // Counting it owned let a strong local take it without a retain
            // and release it at scope exit — one release too many for every
            // object formatted by `%@`.
            if (rhs.sym() != 0 && rhs.sym().hasPrefix(String.withCString("__intrinsic_va_")))
                return true;
            // `declassify(e)` (#1605) is e itself, borrowed or owned as e is.
            // Counted owned, a strong local adopted a borrowed object without
            // a retain and released it at scope exit. As the reference.
            if (rhs.sym() != 0 && rhs.sym().equals(String.withCString("__intrinsic_declassify")) && rhs.kidCount() == (u32)1)
                return rhsIsBorrowed(rhs.kid((u32)0));
            return !isClassPointer(rhs.ty());
            }
        if (k == (u16)nkMethodCall)
            return !isClassPointer(rhs.ty());
        // A TERNARY is owned when EITHER arm is (private:docs/bugs/081). It used to
        // fall through to "borrowed", so `p = c ? new P() : new P()` was
        // retained on top of the +1 its arms had already delivered and leaked
        // one reference per evaluation — the whole object, every time.
        //
        // Either-arm, not both, because lowerTernary balances the paths: when
        // only one arm owns, the other is retained in its own block so the
        // join is +1 whichever way it went. The two rules have to agree, or
        // the binding adopts something that is only sometimes owned.
        if (k == (u16)nkTernary)
            {
            if (rhs.kidCount() < (u32)3)
                return true;
            return rhsIsBorrowed(rhs.kid((u32)1)) && rhsIsBorrowed(rhs.kid((u32)2));
            }
        return true;
        }

    void pushArcScope(void)
        {
        _arcScopes.add((Object*)new Array());
        _secretScopes.add((Object*)new Array());
        _deferScopes.add((Object*)new Array());
        _shadowScopes.add((Object*)new Array());
        }

    // A declaration is about to BIND `name` in the current scope. If an outer
    // binding exists, save its state into the current shadow frame so the pop
    // can restore it (the reference's saveShadowedBindingsForName:). Without
    // this the name tables are FLAT: `for (u32 t ...)` after a `String* t`
    // rebound the name for the rest of the function, and the enclosing exit
    // released the loop counter as if it were the String (finding #16).
    void saveShadow(String* name)
        {
        if (name == 0 || name.byteLength() == (u32)0)
            return;
        if (_shadowScopes.count() == (u32)0)
            return;
        Array* frame = (Array*)_shadowScopes.get(_shadowScopes.count() - (u32)1);
        for (u32 i = (u32)0; i < frame.count(); i = i + (u32)1)
            if (((ShadowSave*)frame.get(i)).name().equals(name))
                return;
        Object* lv = _locals.get((Hashable*)name);
        Object* lt = _localTypes.get((Hashable*)name);
        bool st = _strongLocals.has(name);
        bool wp = _weakLocals.has(name);
        Object* sa = _strongArray.get((Hashable*)name);
        Object* wa = _weakArray.get((Hashable*)name);
        Object* ss = _strongStruct.get((Hashable*)name);
        Object* pn = _pins.get((Hashable*)name);
        Object* pa = _pinAst.get((Hashable*)name);
        Object* hl = _heapArrayLen.get((Hashable*)name);
        Object* ae = _arrayElem.get((Hashable*)name);
        // The TRIGGER must be exactly the reference's bound-set. _localTypes
        // is a port-only table and deliberately NOT part of it: unlike
        // _locals it is never rolled back per if-arm, so a name declared in
        // BOTH arms leaks its spelling from the first arm into the second,
        // and counting that as "bound" manufactured a save whose restore
        // then REMOVED the second arm's live binding (the join phi vanished
        // and irwide-diff caught the drift). It is still SAVED below — when
        // a real shadow triggers, restoring it keeps the port's own typing
        // state consistent.
        // A static local's name is bound too: its global (#1604).
        Object* sn = _staticLocalName.get((Hashable*)name);
        if (lv == 0 && !st && !wp && sa == 0 && wa == 0 && ss == 0 && pn == 0 && pa == 0 && hl == 0 && ae == 0 && sn == 0)
            return;
        ShadowSave* sv = new ShadowSave();
        sv.setName(String.withString(name));
        sv.setLocal(lv);
        sv.setLocalTy(lt);
        sv.setStrong(st);
        sv.setWeakPinned(wp);
        sv.setStrongArr(sa);
        sv.setWeakArr(wa);
        sv.setStrongStruct(ss);
        sv.setPins(pn);
        sv.setPinAst(pa);
        sv.setStrongPin(_strongPins.get((Hashable*)name));
        sv.setHeapLen(hl);
        sv.setArrElem(ae);
        sv.setVclass(_valueClass.get((Hashable*)name));
        sv.setStaticName(sn);
        sv.setGlobalTy(_globals.get((Hashable*)name));
        frame.add((Object*)sv);
        }

    // Undo the popped frame's shadows. Pure table surgery, emits nothing.
    void restoreShadows(Array* frame)
        {
        for (u32 i = (u32)0; i < frame.count(); i = i + (u32)1)
            {
            ShadowSave* sv = (ShadowSave*)frame.get(i);
            String* name = sv.name();
            if (sv.local() != 0)
                _locals.set((Hashable*)name, sv.local());
            else
                _locals.remove((Hashable*)name);
            if (sv.localTy() != 0)
                _localTypes.set((Hashable*)name, sv.localTy());
            else
                _localTypes.remove((Hashable*)name);
            if (sv.strong())
                _strongLocals.add(name);
            else
                _strongLocals.remove(name);
            if (sv.weakPinned())
                _weakLocals.add(name);
            else
                _weakLocals.remove(name);
            if (sv.strongArr() != 0)
                _strongArray.set((Hashable*)name, sv.strongArr());
            else
                _strongArray.remove((Hashable*)name);
            if (sv.weakArr() != 0)
                _weakArray.set((Hashable*)name, sv.weakArr());
            else
                _weakArray.remove((Hashable*)name);
            if (sv.strongStruct() != 0)
                _strongStruct.set((Hashable*)name, sv.strongStruct());
            else
                _strongStruct.remove((Hashable*)name);
            if (sv.pins() != 0)
                _pins.set((Hashable*)name, sv.pins());
            else
                _pins.remove((Hashable*)name);
            if (sv.pinAst() != 0)
                _pinAst.set((Hashable*)name, sv.pinAst());
            else
                _pinAst.remove((Hashable*)name);
            if (sv.strongPin() != 0)
                _strongPins.set((Hashable*)name, sv.strongPin());
            else
                _strongPins.remove((Hashable*)name);
            if (sv.heapLen() != 0)
                _heapArrayLen.set((Hashable*)name, sv.heapLen());
            else
                _heapArrayLen.remove((Hashable*)name);
            if (sv.arrElem() != 0)
                _arrayElem.set((Hashable*)name, sv.arrElem());
            else
                _arrayElem.remove((Hashable*)name);
            if (sv.vclass() != 0)
                _valueClass.set((Hashable*)name, sv.vclass());
            else
                _valueClass.remove((Hashable*)name);
            // …and a static local's name, and the global it may have hidden.
            if (sv.staticName() != 0)
                _staticLocalName.set((Hashable*)name, sv.staticName());
            else
                _staticLocalName.remove((Hashable*)name);
            if (sv.globalTy() != 0)
                _globals.set((Hashable*)name, sv.globalTy());
            else
                _globals.remove((Hashable*)name);
            }
        }

    // `defer { … }` emits NOTHING where it stands — it registers its body
    // against the innermost scope, and every path out of that scope lowers the
    // body INLINE, last-registered-first. Inline rather than called: a defer is
    // a statement, not a value, so there is nothing to capture and nothing to
    // allocate — which is what lets the language have defer without closures.
    // A scope with several exits therefore emits the body once per exit.
    void emitDefersForScope(u32 idx)
        {
        if (idx >= _deferScopes.count())
            return;
        Array* bodies = (Array*)_deferScopes.get(idx);
        for (u32 i = bodies.count(); i > (u32)0; i = i - (u32)1)
            {
            Node* d = (Node*)bodies.get(i - (u32)1);
            if (d.kidCount() == (u32)0)
                continue;
            lowerStmt(d.kid((u32)0));
            if (_failed)
                return;
            }
        }

    // Enrol a local in the current ARC scope frame, ONCE. The frame is a list
    // of NAMES and the teardown releases the name's current binding for each
    // entry, so the same name twice is the same VALUE released twice. A
    // C-style `for` pushes no scope of its own, so two loops in one function
    // that both declare `Leaf@ c` enrol "c" twice in the enclosing frame — and
    // the victim is a BORROWED object whose real owner still holds it, so
    // nothing goes wrong until the allocator hands the block to someone else.
    // (private:docs/bugs/024.)
    // ARC, private:docs/bugs/064: a class-pointer PARAMETER the body ASSIGNS owns
    // whatever it holds — retained here at entry, released on every exit.
    //
    // Left borrowed, `p = someStrongLocal` bound the local's object into the
    // parameter with no retain: the local was still the owner, and its
    // scope-exit release deallocated the object the parameter was about to be
    // read through. Retaining only AT the assignment does not fix it either —
    // when the assignment is conditional the slot still holds the caller's
    // borrowed argument on the other path, and an unconditional scope-exit
    // release would then over-release it. Owning from entry is the only shape
    // right on both paths, and it is what the `self` retain already does.
    //
    // The count balances however often the parameter is rebound: the first
    // assignment releases this entry retain, each later one releases its
    // predecessor, and the scope exit releases the last.
    void retainAssignedParams(Node* d)
        {
        Map* valueParams = new Map();
        for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
            {
            Node* p = d.kid(i);
            if (p.kind() == (u16)nkParam && p.name() != 0 && !isName(p.name(), "self") && valueClassOf(p.op()) != (ClassInfo*)0)
                valueParams.set((Hashable*)p.name(),
                                (Object*)Number.withU32(stripQual(p.op()).hasPrefix(String.withCString("__tensor_")) ? (u32)1 : (u32)0));
            }
        NameList* written = valueParams.count() > (u32)0 ? valueParamsWritten(fnBodyOf(d), valueParams) : new NameList();
        for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
            {
            Node* p = d.kid(i);
            if (p.kind() != (u16)nkParam)
                continue;
            // A class instance taken by value (a tensor, `void f(Box b)`)
            // arrives as the address of the caller's instance. One the body
            // may change gets an instance of its own (#869, #883); the others
            // read the caller's. A class pointer the body assigns is retained.
            ClassInfo* pvc = isName(p.name(), "self") ? (ClassInfo*)0 : valueClassOf(p.op());
            if (pvc == (ClassInfo*)0 && !_assignedNames.has(p.name()))
                continue;
            if (pvc != (ClassInfo*)0)
                {
                // One whose address is taken arrives in its frame slot.
                IRValue* src = pinOf(p.name()) != (IRPinned*)0 ? (IRValue*)_pinnedParamInit.get((Hashable*)p.name())
                                                              : (IRValue*)_locals.get((Hashable*)p.name());
                if (src != (IRValue*)0 && written.has(p.name()))
                    {
                    ownValueParam(p.name(), src, p.op(), pvc, p);
                    enrolStack(p.name(), p.op(), false);
                    }
                continue;
                }
            // The PARAMETER must be the class pointer: the body's assignment
            // may be to an inner local of the same name that shadows it (a
            // `Node* exact` in a block, beside a `bool exact` parameter, had
            // the bool retained at entry: a crash at once, 2026-10-17).
            if (p.op() != (String*)0 && !isClassPointer(p.op()))
                continue;
            // A pinned one already owns its slot (emitPinnedParamCopies).
            if (_strongPins.get((Hashable*)p.name()) != 0)
                continue;
            Object* pv = _locals.get((Hashable*)p.name());
            if (pv == (Object*)0)
                continue;
            refOp(String.withCString("Retain"), (IRValue*)pv);
            noteStrongLocal(p.name());
            }
        }

    // A class instance taken by value arrives as the address of the caller's
    // instance. A parameter the body may change (valueParamsWritten) gets an
    // instance of its own in this frame, a copy that retains what it refers
    // to, so it is the callee's own copy whatever the body does to it: a store
    // to a field, a method call that writes, the address of a field or an
    // assignment of the whole. Assignments and the scope exit then treat it as
    // any stack instance, and the caller's instance is left as it was (#869,
    // #883). As the reference.
    void ownValueParam(String* name, IRValue* pv, String* ty, ClassInfo* ci, Node* at)
        {
        u32 off = _fn.pinnedSize();
        IRPinned* p = IRPinned.with(new IRValue(ci.agg()), ci.agg(), off, true);
        _fn.addPinned(p);
        _fn.setPinnedSize(off + irWidth(ci.agg()));
        _pins.set((Hashable*)name, (Object*)p);
        _pinAst.set((Hashable*)name, (Object*)ty);
        _valueClass.set((Hashable*)name, (Object*)ci);
        _copyCtx = (u32)2;
        valueCopyInto(pv, (IRValue*)0, p, ci, false, at);
        _copyCtx = (u32)0;
        }

    // Which class parameters taken by value the body may change, and so need
    // an instance of their own (#883): the others read the caller's instance,
    // which is what a copy would hold. A parameter is changed when the body
    // assigns it or anything in it, applies ++ or -- to anything in it, takes
    // the address of anything in it, calls a method on it that may write (one
    // that is not methodIsReadOnly), reads a property of it or applies an
    // operator to it, or hands it on where it may be taken by address: an
    // argument to anything but a by-value parameter of a known function, a
    // return, or an initialiser or a store that is not a copy. A tensor's own
    // words change only when it is assigned whole (its elements are its
    // storage's) or through its address. A construct the walk does not know
    // counts as a change to every parameter. As the reference.
    NameList* valueParamsWritten(Node* body, Map* params)
        {
        _vwParams = params;
        _vwWritten = new NameList();
        _vwAll = false;
        vwScan(body);
        NameList* r = _vwWritten;
        if (_vwAll)
            {
            r = new NameList();
            Array* ks = params.allKeys();
            for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
                r.add((String*)ks.get(i));
            }
        _vwParams = (Map*)0;
        _vwWritten = (NameList*)0;
        return r;
        }

    // The variable an lvalue or an operand is part of: through `.`, `[ ]`, a
    // slice and a cast, to a name; 0 past a `->` or anything else.
    String* vwRootOf(Node* e)
        {
        while (e != 0)
            {
            u16 k = e.kind();
            if (k == (u16)nkIdent)
                return e.name();
            if (k == (u16)nkMember && e.hasFlag((u32)NF_ARROW))
                return (String*)0;
            if ((k != (u16)nkMember && k != (u16)nkSubscript && k != (u16)nkSlice && k != (u16)nkCast) || e.kidCount() == (u32)0)
                return (String*)0;
            e = e.kid((u32)0);
            }
        return (String*)0;
        }

    // A class held by value (a stack instance, a by-value parameter, an ivar
    // held by value), not a pointer to one.
    bool vwIsInstance(Node* e)
        {
        return e != 0 && namesRegisteredValueClass(e.ty());
        }

    // The by-value class parameter `e` is part of, if any.
    String* vwParamOf(Node* e)
        {
        String* r = vwRootOf(e);
        return r != 0 && _vwParams.get((Hashable*)r) != 0 ? r : (String*)0;
        }

    bool vwIsTensor(String* p)
        {
        Number* t = (Number*)_vwParams.get((Hashable*)p);
        return t != 0 && t.asU32() != (u32)0;
        }

    void vwMark(String* name)
        {
        if (name != 0 && !_vwWritten.has(name))
            _vwWritten.add(name);
        }

    // A store to `lhs`, or ++ / -- on it. A tensor's element (a subscript or
    // a slice of it) is its storage's, not one of its own words.
    void vwStoreTo(Node* lhs)
        {
        String* p = vwParamOf(lhs);
        if (p == 0)
            return;
        if (vwIsTensor(p) && (lhs.kind() == (u16)nkSubscript || lhs.kind() == (u16)nkSlice))
            return;
        vwMark(p);
        }

    // An instance handed on where it may be taken by address: changed unless
    // `copies` says the place takes a copy. A tensor is not taken by address.
    void vwHandOn(Node* e, bool copies)
        {
        String* p = vwParamOf(e);
        if (p != 0 && !vwIsTensor(p) && vwIsInstance(e))
            {
            if (!copies)
                vwMark(p);
            return;
            }
        vwScan(e);
        }

    // The function a call reaches, as rbvCallByValue finds it.
    Node* vwFunctionFor(Node* e)
        {
        Object* d = e.sym() == 0 ? (Object*)0 : _funcsBySym.get((Hashable*)e.sym());
        if (d == 0)
            {
            d = _funcs.get((Hashable*)e.name());
            if (d != 0 && e.sym() != 0 && ((Node*)d).sym() != 0 && !((Node*)d).sym().equals(e.sym()))
                d = (Object*)0;
            }
        return (Node*)d;
        }

    // The type of a declaration's i-th parameter, or 0.
    String* vwParamType(Node* d, u32 at)
        {
        u32 n = (u32)0;
        for (u32 i = (u32)0; d != 0 && i < d.kidCount(); i = i + (u32)1)
            {
            Node* p = d.kid(i);
            if (p.kind() != (u16)nkParam)
                continue;
            if (n == at)
                return p.op();
            n = n + (u32)1;
            }
        return (String*)0;
        }

    // A method call's receiver and arguments, and the opcall kid an operator
    // node carries past its operands, which the walks leave alone.
    static bool vwKnownLeaf(u16 k)
        {
        return k == (u16)nkInt || k == (u16)nkFloat || k == (u16)nkStr || k == (u16)nkChar || k == (u16)nkBool
            || k == (u16)nkSizeof || k == (u16)nkBreak || k == (u16)nkContinue;
        }

    void vwScanKids(Node* n, u32 from)
        {
        for (u32 i = from; i < n.kidCount(); i = i + (u32)1)
            vwScan(n.kid(i));
        }

    void vwScan(Node* n)
        {
        if (n == 0 || _vwAll)
            return;
        u16 k = n.kind();
        if (k == (u16)nkBlock || k == (u16)nkIf || k == (u16)nkWhile || k == (u16)nkForCStyle || k == (u16)nkMarkerInit
            || k == (u16)nkMarkerCond || k == (u16)nkMarkerStep || k == (u16)nkSwitch || k == (u16)nkCase || k == (u16)nkTry
            || k == (u16)nkCatch || k == (u16)nkDefer || k == (u16)nkThrow || k == (u16)nkExprStatement
            || k == (u16)nkTernary || k == (u16)nkCast)
            {
            vwScanKids(n, (u32)0);
            return;
            }
        if (k == (u16)nkForIn)
            {
            vwScanKids(n, (u32)1);
            return;
            }
        if (k == (u16)nkReturn)
            {
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                vwHandOn(n.kid(i), false);
            return;
            }
        if (k == (u16)nkVariableDecl)
            {
            if (n.kidCount() > (u32)0)
                vwHandOn(n.kid((u32)0), namesRegisteredValueClass(n.op()));
            return;
            }
        if (k == (u16)nkAssign)
            {
            if (n.kidCount() < (u32)2)
                return;
            vwStoreTo(n.kid((u32)0));
            vwScan(n.kid((u32)0));
            vwHandOn(n.kid((u32)1), namesRegisteredValueClass(n.kid((u32)0).ty()));
            return;
            }
        if (k == (u16)nkUnary)
            {
            if (n.kidCount() == (u32)0)
                return;
            if (isName(n.op(), "&"))
                vwMark(vwParamOf(n.kid((u32)0)));
            else if (isName(n.op(), "++") || isName(n.op(), "--"))
                vwStoreTo(n.kid((u32)0));
            vwScan(n.kid((u32)0));
            return;
            }
        if (k == (u16)nkPostfix)
            {
            if (n.kidCount() == (u32)0)
                return;
            vwStoreTo(n.kid((u32)0));
            vwScan(n.kid((u32)0));
            return;
            }
        if (k == (u16)nkBinary || k == (u16)nkRange)
            {
            for (u32 i = (u32)0; i < n.kidCount() && i < (u32)2; i = i + (u32)1)
                vwScan(n.kid(i));
            return;
            }
        if (k == (u16)nkMember)
            {
            if (n.kidCount() == (u32)0)
                return;
            // A property read calls its getter on the instance.
            String* p = vwParamOf(n.kid((u32)0));
            if (p != 0 && n.getter() != 0 && !vwIsTensor(p))
                vwMark(p);
            // A field read of a named instance reads it and nothing else.
            if (n.kid((u32)0).kind() != (u16)nkIdent)
                vwScan(n.kid((u32)0));
            return;
            }
        if (k == (u16)nkSubscript || k == (u16)nkSlice)
            {
            if (n.kidCount() == (u32)0)
                return;
            bool opc = n.hasFlag((u32)NF_OPCALL);
            String* p = vwParamOf(n.kid((u32)0));
            if (p != 0 && opc && !vwIsTensor(p))
                vwMark(p);
            if (n.kid((u32)0).kind() != (u16)nkIdent)
                vwScan(n.kid((u32)0));
            u32 end = opc ? n.kidCount() - (u32)1 : n.kidCount();
            for (u32 i = (u32)1; i < end; i = i + (u32)1)
                vwScan(n.kid(i));
            return;
            }
        if (k == (u16)nkMethodCall)
            {
            if (n.kidCount() == (u32)0)
                return;
            Node* rv = n.kid((u32)0);
            String* p = vwParamOf(rv);
            if (p != 0 && !vwIsTensor(p) && vwIsInstance(rv))
                {
                Node* md = (Node*)0;
                if (rv.kind() == (u16)nkIdent)
                    {
                    ClassInfo* ci = classFor(stripQual(rv.ty()));
                    if (ci != (ClassInfo*)0)
                        md = methodDeclFor(ci, n);
                    }
                if (md == 0 || !methodIsReadOnly(md))
                    vwMark(p);
                }
            if (rv.kind() != (u16)nkIdent)
                vwScan(rv);
            for (u32 i = (u32)1; i < n.kidCount(); i = i + (u32)1)
                vwHandOn(n.kid(i), false);
            return;
            }
        if (k == (u16)nkCall)
            {
            Node* fd = vwFunctionFor(n);
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                vwHandOn(n.kid(i), namesRegisteredValueClass(vwParamType(fd, i)));
            return;
            }
        if (k == (u16)nkNew)
            {
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                vwHandOn(n.kid(i), false);
            return;
            }
        if (k == (u16)nkIdent)
            {
            // A parameter used whole anywhere else (an operator's operand, a
            // conditional's arm) may be taken by address.
            if (n.name() != 0 && _vwParams.get((Hashable*)n.name()) != 0 && !vwIsTensor(n.name()))
                vwMark(n.name());
            return;
            }
        if (vwKnownLeaf(k) || k == (u16)nkGoto || k == (u16)nkGotoLabel || k == (u16)nkLabel)
            return;
        _vwAll = true;
        }

    // A method that cannot change the instance it is called on: its body
    // writes only its own locals, takes no address but theirs, calls methods
    // only on them, on class names and through pointers, calls only known
    // functions, and never uses `self` or an instance it holds by value except
    // to read a field. A construct the walk does not know makes it not
    // read-only, and so does a method the walk is already deciding
    // (recursion). As the reference.
    bool methodIsReadOnly(Node* m)
        {
        if (_roNodes == (Array*)0)
            {
            _roNodes = new Array();
            _roVals = new Array();
            }
        for (u32 i = (u32)0; i < _roNodes.count(); i = i + (u32)1)
            if ((Node*)_roNodes.get(i) == m)
                return ((Number*)_roVals.get(i)).asU32() != (u32)0;
        Node* body = methodBody(m);
        if (body == 0 || m.hasFlag((u32)NF_STATIC))
            return false;
        u32 at = _roNodes.count();
        _roNodes.add((Object*)m);
        _roVals.add((Object*)Number.withU32((u32)0));
        NameList* saveLocals = _roLocals;
        bool saveFails = _roFails;
        _roLocals = new NameList();
        for (u32 i = (u32)0; i < m.kidCount(); i = i + (u32)1)
            {
            Node* p = m.kid(i);
            if (p.kind() == (u16)nkParam && p.name() != 0 && !isName(p.name(), "self") && !_roLocals.has(p.name()))
                _roLocals.add(p.name());
            }
        roCollectLocals(body);
        _roFails = false;
        roScan(body);
        bool ok = !_roFails;
        _roLocals = saveLocals;
        _roFails = saveFails;
        _roVals.set(at, (Object*)Number.withU32(ok ? (u32)1 : (u32)0));
        return ok;
        }

    // Every name the body declares.
    void roCollectLocals(Node* n)
        {
        if (n == 0)
            return;
        u16 k = n.kind();
        if (k == (u16)nkVariableDecl)
            {
            if (n.name() != 0 && !_roLocals.has(n.name()))
                _roLocals.add(n.name());
            return;
            }
        if (k == (u16)nkBlock || k == (u16)nkMarkerInit)
            {
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                roCollectLocals(n.kid(i));
            return;
            }
        if (k == (u16)nkIf)
            {
            for (u32 i = (u32)1; i < n.kidCount(); i = i + (u32)1)
                roCollectLocals(n.kid(i));
            return;
            }
        if (k == (u16)nkWhile && n.kidCount() > (u32)1)
            roCollectLocals(n.kid((u32)1));
        else if (k == (u16)nkForCStyle && n.kidCount() > (u32)3)
            {
            roCollectLocals(n.kid((u32)0));
            roCollectLocals(n.kid((u32)3));
            }
        }

    // Part of a variable the method itself declared.
    bool roIsLocal(Node* e)
        {
        String* r = vwRootOf(e);
        return r != 0 && !isName(r, "self") && _roLocals.has(r);
        }

    // Part of self, or of an instance the method does not own.
    bool roIsOwnInstance(Node* e)
        {
        String* r = vwRootOf(e);
        return r != 0 && !roIsLocal(e) && (isName(r, "self") || vwIsInstance(e));
        }

    // An instance handed on where it may be taken by address, unless `copies`.
    void roHandOn(Node* e, bool copies)
        {
        if (!copies && roIsOwnInstance(e))
            {
            _roFails = true;
            return;
            }
        roScan(e);
        }

    void roStoreTo(Node* lhs)
        {
        if (!roIsLocal(lhs))
            _roFails = true;
        }

    void roScan(Node* n)
        {
        if (n == 0 || _roFails)
            return;
        u16 k = n.kind();
        if (k == (u16)nkBlock || k == (u16)nkIf || k == (u16)nkWhile || k == (u16)nkForCStyle || k == (u16)nkMarkerInit
            || k == (u16)nkMarkerCond || k == (u16)nkMarkerStep || k == (u16)nkExprStatement || k == (u16)nkTernary
            || k == (u16)nkCast)
            {
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                roScan(n.kid(i));
            return;
            }
        if (k == (u16)nkReturn)
            {
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                roHandOn(n.kid(i), false);
            return;
            }
        if (k == (u16)nkVariableDecl)
            {
            if (n.kidCount() > (u32)0)
                roHandOn(n.kid((u32)0), namesRegisteredValueClass(n.op()));
            return;
            }
        if (k == (u16)nkAssign)
            {
            if (n.kidCount() < (u32)2)
                return;
            roStoreTo(n.kid((u32)0));
            roScan(n.kid((u32)0));
            roHandOn(n.kid((u32)1), namesRegisteredValueClass(n.kid((u32)0).ty()));
            return;
            }
        if (k == (u16)nkUnary)
            {
            if (n.kidCount() == (u32)0)
                return;
            if (isName(n.op(), "&") || isName(n.op(), "++") || isName(n.op(), "--"))
                roStoreTo(n.kid((u32)0));
            roScan(n.kid((u32)0));
            return;
            }
        if (k == (u16)nkPostfix)
            {
            if (n.kidCount() == (u32)0)
                return;
            roStoreTo(n.kid((u32)0));
            roScan(n.kid((u32)0));
            return;
            }
        if (k == (u16)nkBinary)
            {
            for (u32 i = (u32)0; i < n.kidCount() && i < (u32)2; i = i + (u32)1)
                roScan(n.kid(i));
            return;
            }
        if (k == (u16)nkMember)
            {
            if (n.kidCount() == (u32)0)
                return;
            if (n.getter() != 0 && !roIsLocal(n.kid((u32)0)))
                _roFails = true;
            if (n.kid((u32)0).kind() != (u16)nkIdent)
                roScan(n.kid((u32)0));
            return;
            }
        if (k == (u16)nkSubscript)
            {
            if (n.kidCount() == (u32)0)
                return;
            bool opc = n.hasFlag((u32)NF_OPCALL);
            if (opc && !roIsLocal(n.kid((u32)0)))
                _roFails = true;
            if (n.kid((u32)0).kind() != (u16)nkIdent)
                roScan(n.kid((u32)0));
            u32 end = opc ? n.kidCount() - (u32)1 : n.kidCount();
            for (u32 i = (u32)1; i < end; i = i + (u32)1)
                roScan(n.kid(i));
            return;
            }
        if (k == (u16)nkMethodCall)
            {
            if (n.kidCount() == (u32)0)
                return;
            Node* r = n.kid((u32)0);
            bool onClassName = r.kind() == (u16)nkIdent && r.name() != 0 && classFor(r.name()) != (ClassInfo*)0
                               && !_roLocals.has(r.name());
            if (!onClassName && roIsOwnInstance(r))
                _roFails = true;
            if (r.kind() != (u16)nkIdent)
                roScan(r);
            for (u32 i = (u32)1; i < n.kidCount(); i = i + (u32)1)
                roHandOn(n.kid(i), false);
            return;
            }
        if (k == (u16)nkCall)
            {
            Node* fd = vwFunctionFor(n);
            // A bare name that is no known function is a method of the
            // class, called on self.
            if (fd == 0)
                {
                _roFails = true;
                return;
                }
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                roHandOn(n.kid(i), namesRegisteredValueClass(vwParamType(fd, i)));
            return;
            }
        if (k == (u16)nkIdent)
            {
            if (roIsOwnInstance(n))
                _roFails = true;
            return;
            }
        if (vwKnownLeaf(k))
            return;
        _roFails = true;
        }

    void noteStrongLocal(String* name)
        {
        _strongLocals.add(name);
        if (_arcScopes.count() == (u32)0)
            return;
        Array* frame = (Array*)_arcScopes.get(_arcScopes.count() - (u32)1);
        if (hasName(frame, name))
            return;
        frame.add((Object*)name);
        }

    bool isReturningValue(IRValue* v)
        {
        if (_returning != 0 && v == _returning)
            return true;
        if (_returningMore == 0)
            return false;
        for (u32 i = (u32)0; i < _returningMore.count(); i = i + (u32)1)
            if ((IRValue*)_returningMore.get(i) == v)
                return true;
        return false;
        }

    void noteOwnedTemp(IRValue* v, String* ty)
        {
        if (v == 0 || !isClassPointer(ty))
            return;
        if (_ownedTemps == 0)
            {
            _ownedTemps = new Array();
            _ownedBlocks = new Array();
            }
        _ownedTemps.add((Object*)v);
        _ownedBlocks.add((Object*)Number.with(_condDepth));
        if (_tempArm == 0)
            _tempArm = new Map();
        _tempArm.set((Hashable*)Number.with(v.seq()), (Object*)Number.with(armAt(_condDepth)));
        cfKeepTemp(v);
        }

    // A conditional arm starts at the current depth: a number of its own, so
    // the temporaries an earlier arm at this depth left pending are not on
    // its path (#2016). As the reference.
    void enterArm(void)
        {
        if (_armPath == 0)
            _armPath = new Array();
        while (_armPath.count() <= _condDepth)
            _armPath.add((Object*)Number.with((u32)0));
        _armSeq = _armSeq + (u32)1;
        _armPath.set(_condDepth, (Object*)Number.with(_armSeq));
        }

    u32 armAt(u32 d)
        {
        if (d == (u32)0 || _armPath == 0 || d >= _armPath.count())
            return (u32)0;
        return ((Number*)_armPath.get(d)).asU32();
        }

    // Whether pending temporary `v`, made at depth `d`, is on the path being
    // lowered: made at the top level, or in the arm still taken at its depth.
    bool tempOnPath(IRValue* v, u32 d)
        {
        if (d == (u32)0 || _tempArm == 0)
            return true;
        Number* a = (Number*)_tempArm.get((Hashable*)Number.with(v.seq()));
        return a == 0 || a.asU32() == armAt(d);
        }

    // Something took ownership: drop it from the pending set.
    void consumeOwnedTemp(IRValue* v)
        {
        if (v == 0 || _ownedTemps == 0)
            return;
        for (u32 i = (u32)0; i < _ownedTemps.count(); i = i + (u32)1)
            if ((IRValue*)_ownedTemps.get(i) == v)
                {
                _ownedTemps.removeAt(i);
                _ownedBlocks.removeAt(i);
                cfPoisonTemp(v, (i64)0x00000BADF00DF00D);   // taken: not pending on this path now
                return;
                }
        }

    bool isOwnedTemp(IRValue* v)
        {
        if (_ownedTemps == 0)
            return false;
        for (u32 i = (u32)0; i < _ownedTemps.count(); i = i + (u32)1)
            if ((IRValue*)_ownedTemps.get(i) == v)
                return true;
        return false;
        }

    // Is this value what a STRONG local currently holds? Then its +1 is the
    // local's, and returning it transfers that rather than needing another.
    bool isStrongLocalValue(IRValue* v)
        {
        IRValue* root = bitcastRoot(v);
        for (u32 i = (u32)0; i < _strongLocals.count(); i = i + (u32)1)
            {
            Object* lv = _locals.get((Hashable*)_strongLocals.get(i));
            if (lv == 0)
                continue;
            if ((IRValue*)lv == v || (IRValue*)lv == root)
                return true;
            }
        return false;
        }

    // What this value was before any casts. A cast changes what the bits are
    // said to be, never who owns them.
    IRValue* bitcastRoot(IRValue* v)
        {
        IRValue* cur = v;
        for (u32 hop = (u32)0; hop < (u32)8; hop = hop + (u32)1)
            {
            bool moved = false;
            for (u32 i = (u32)0; i < _bcTo.count(); i = i + (u32)1)
                if ((IRValue*)_bcTo.get(i) == cur)
                    {
                    cur = (IRValue*)_bcFrom.get(i);
                    moved = true;
                    break;
                    }
            if (!moved)
                return cur;
            }
        return cur;
        }

    void retargetOwnedTemp(IRValue* from, IRValue* to)
        {
        if (_ownedTemps == 0)
            return;
        for (u32 i = (u32)0; i < _ownedTemps.count(); i = i + (u32)1)
            if ((IRValue*)_ownedTemps.get(i) == from)
                {
                _ownedTemps.set(i, (Object*)to);
                // …and its arm with it (#2016).
                if (_tempArm != 0)
                    {
                    Object* a = _tempArm.get((Hashable*)Number.with(from.seq()));
                    if (a != 0)
                        _tempArm.set((Hashable*)Number.with(to.seq()), a);
                    }
                if (_cfSlot != 0 && _cfFn == _fn && from != 0 && to != 0)
                    {
                    Object* s = _cfSlot.get((Hashable*)Number.withU32(from.seq()));
                    if (s != 0)
                        _cfSlot.set((Hashable*)Number.withU32(to.seq()), s);
                    }
                return;
                }
        }

    // A temp may only be released where it is DEFINITELY live. One created
    // inside a conditional arm — a ternary's branch, say — is not: control may
    // have taken the other arm and the value was never produced, so releasing
    // it at the join would decrement something that does not exist.
    //
    // The test is conditional DEPTH, not which block we are in. A static-init
    // guard branches and rejoins immediately, so it does not change depth —
    // and a temp created before one is still certainly live after it. Testing
    // block identity instead dropped exactly those, which leaks. Anything at a
    // deeper depth is left alone, which also leaks; that is the right way for
    // a rule that cannot be decided exactly here, because the other error
    // frees a live object.
    // Release (and forget) the pending owned temps recorded at `depth` — the
    // short-circuit arms only, where the arm's own value is a Bool and so
    // cannot be one of them. The ternary arms deliberately do NOT: there the
    // arm's value MAY be the temp.
    // Release (and forget) every pending owned temp registered since `mark`,
    // last first. As the reference's releaseOwnedTempsSince.
    void releaseOwnedTempsSince(u32 mark)
        {
        if (_ownedTemps == 0 || _blk.term() != (IRInsn*)0)
            return;
        while (_ownedTemps.count() > mark)
            {
            u32 i = _ownedTemps.count() - (u32)1;
            releaseOwned((IRValue*)_ownedTemps.get(i));
            _ownedTemps.removeAt(i);
            if (_ownedBlocks != 0 && i < _ownedBlocks.count())
                _ownedBlocks.removeAt(i);
            }
        }

    void releaseOwnedTempsAtDepth(u32 depth)
        {
        releaseValueTempsAtDepth(depth, false);
        if (_ownedTemps == 0)
            return;
        Array* keepT = new Array();
        Array* keepB = new Array();
        Array* doomed = new Array();
        for (u32 i = (u32)0; i < _ownedTemps.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)_ownedTemps.get(i);
            if (((Number*)_ownedBlocks.get(i)).asU32() != depth)
                {
                keepT.add((Object*)v);
                keepB.add(_ownedBlocks.get(i));
                continue;
                }
            doomed.add((Object*)v);
            }
        // LAST registered, first released — the original walks its pending list
        // backwards, and two temps in one arm come out in that order.
        for (u32 i = doomed.count(); i > (u32)0; i = i - (u32)1)
            releaseOwned((IRValue*)doomed.get(i - (u32)1));
        _ownedTemps = keepT;
        _ownedBlocks = keepB;
        }

    // The end of a conditional arm (`c ? a : b`): the `+1` temps it made
    // that are not its value come apart here, on the only path that made them
    // (#575). Left pending they leaked, since the join cannot know which arm
    // ran. A scalar value cannot point into them. A class-pointer value that
    // is not itself a temp may (an element read from a temporary container),
    // so it is retained first, which makes the arm's value one more temp the
    // ternary's own ownership handling settles. Any other pointer or an
    // aggregate leaves them pending, as before. Only the temps registered
    // since `mark`, when the arm began, are its own: the other arm's value
    // may be pending at the same depth.
    IRValue* ownedArmEnd(IRValue* v, String* ty, u32 mark)
        {
        if (!hasOwnedTempsAtDepth(_condDepth, mark))
            return v;
        bool own = isOwnedTemp(v);
        if (!own && isPtrIr(v.ty()) && isClassPointer(ty))
            {
            refOp(String.withCString("Retain"), v);
            noteOwnedTemp(v, ty);
            own = true;
            }
        if (own || (!isPtrIr(v.ty()) && !IRType.isAgg(v.ty())))
            releaseOwnedTempsAtDepthExcept(_condDepth, mark, own ? v : (IRValue*)0);
        return v;
        }

    bool hasOwnedTempsAtDepth(u32 depth, u32 mark)
        {
        if (_ownedTemps == 0)
            return false;
        for (u32 i = mark; i < _ownedTemps.count(); i = i + (u32)1)
            if (((Number*)_ownedBlocks.get(i)).asU32() == depth)
                return true;
        return false;
        }

    // releaseOwnedTempsAtDepth's owned half, for the temps from `mark` on,
    // sparing `keep`.
    void releaseOwnedTempsAtDepthExcept(u32 depth, u32 mark, IRValue* keep)
        {
        if (_blk.term() != 0)
            return;
        Array* keepT = new Array();
        Array* keepB = new Array();
        Array* doomed = new Array();
        for (u32 i = (u32)0; i < _ownedTemps.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)_ownedTemps.get(i);
            if (i < mark || v == keep || ((Number*)_ownedBlocks.get(i)).asU32() != depth)
                {
                keepT.add((Object*)v);
                keepB.add(_ownedBlocks.get(i));
                continue;
                }
            doomed.add((Object*)v);
            }
        for (u32 i = doomed.count(); i > (u32)0; i = i - (u32)1)
            releaseOwned((IRValue*)doomed.get(i - (u32)1));
        _ownedTemps = keepT;
        _ownedBlocks = keepB;
        }

    void flushOwnedTemps(void)
        {
        releaseValueTempsAtDepth(_condDepth, true);
        if (_ownedTemps == 0)
            return;
        for (u32 i = (u32)0; i < _ownedTemps.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)_ownedTemps.get(i);
            if (isReturningValue(v))
                continue;
            if (((Number*)_ownedBlocks.get(i)).asU32() != _condDepth)
                continue;
            releaseOwned(v);
            }
        _ownedTemps = new Array();
        _ownedBlocks = new Array();
        }

    void releaseAlongExit(void)
        {
        // Each scope's names unshadowed after its teardown, as at a pop, so an
        // outer local releases its own value and not an inner one of its name.
        Array* bindings = captureBindings();
        for (u32 si = _arcScopes.count(); si > (u32)0; si = si - (u32)1)
            {
            emitDefersForScope(si - (u32)1);
            if (_failed)
                return;
            Array* frame = (Array*)_arcScopes.get(si - (u32)1);
            for (u32 i = frame.count(); i > (u32)0; i = i - (u32)1)
                tearDownLocal((String*)frame.get(i - (u32)1));
            emitSecretWipes(si - (u32)1);
            unshadowScope(si - (u32)1);
            }
        restoreBindings(bindings);
        // …and the `self` retained on entry, which the body has been holding
        // for the same reason: the caller may have dropped its only reference
        // mid-call.
        if (_retainedSelf != 0)
            refOp(String.withCString("Release"), _retainedSelf);
        // …and, in a `dealloc`, the receiver's own strong ivars. Freeing an
        // object releases the objects it owns, and through their release
        // dispatch their ivars in turn. Emitted at EVERY return path of a
        // dealloc, because each one is a way out of the object's life.
        releaseStrongIvarsForDealloc();
        }

    // Each element of a class-pointer ARRAY ivar at field `slot` of `obj`,
    // the way a strong array local does it: nulled in order when the object
    // is made, released in reverse when it is freed (bug 585).
    void ivarArrayARC(IRValue* obj, u32 slot, String* ty, bool zero)
        {
        String* elem = elementOf(ty);
        String* elemPtr = ptrTo(irType(elem));
        u32 count = arrayCount(ty);
        for (u32 k = (u32)0; k < count; k = k + (u32)1)
            {
            u32 e = zero ? k : count - (u32)1 - k;
            IRValue* ea = byteSlotAddr(fieldAddr(obj, slot, elemPtr), e, elemPtr);
            if (zero)
                {
                Array* zo = new Array();
                zo.add((Object*)IROperand.immI((i32)0, String.withCString("U16")));
                IRValue* z = emit(String.withCString("Const"), String.withCString("U16"), zo);
                Array* io = new Array();
                io.add((Object*)IROperand.useVal(z));
                storeThrough(ea, emit(String.withCString("IntToPtr"), irType(elem), io));
                }
            else
                {
                refOp(String.withCString("Release"), loadThrough(ea, elem));
                }
            }
        }

    void releaseStrongIvarsForDealloc(void)
        {
        if (_curClass == 0 || _self == 0 || _fn == 0)
            return;
        if (!_fn.name().hasSuffix(String.withCString("$dealloc")))
            return;
        // In FIELD-INDEX order — the declaration order, which the indices
        // record. Walking 1..count would miss an ivar whose index the hidden
        // link words of an earlier auto-zeroing one pushed past the count.
        Array* names = sortedByIvarIndex(_curClass);
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* nm = (String*)names.get(i);
            // Only the class's OWN ivars: an inherited one is released by the
            // ancestor's dealloc, which the super-chain reaches.
            if (!declaresIvar(_curClass.decl(), nm))
                continue;
            String* ty = (String*)_curClass.ivarType().get((Hashable*)nm);
            u32 slot = ((Number*)_curClass.ivarIndex().get((Hashable*)nm)).asU32();
            // A WEAK ivar is not owned, so there is nothing to release — but
            // its side-table entry must go, or a later dealloc of the
            // still-live referent writes through this freed slot.
            if (isWeakClassPtr(ty))
                {
                weakOp(String.withCString("WeakUnregister"),
                       fieldAddr(_self, slot, ptrTo(irType(ty))), (IRValue*)0);
                continue;
                }
            // A `^` ivar is an auto-zeroing slot too: storing one links it into
            // the RECEIVER's chain so `if (f)` goes false when the receiver
            // dies. Unlink it here for the same reason as the weak case, and at
            // the same address the register site used — the RECV word, which is
            // field 0 of the pair.
            if (isBoundSig(stripQual(ty)))
                {
                IRValue* pairAddr = fieldAddr(_self, slot, ptrTo(irType(ty)));
                String* pp = ptrTo(ptrTo(String.withCString("Void")));
                weakOp(String.withCString("WeakUnregister"),
                       fieldAddr(pairAddr, (u32)0, pp), (IRValue*)0);
                continue;
                }
            // An instance held by value comes apart with its owner: its
            // class's dealloc runs on it.
            ClassInfo* tvc = valueIvarClass(ty);
            if (tvc != 0)
                {
                if (stackDeallocSym(tvc) != (String*)0)
                    stackTeardown(fieldAddr(_self, slot, tvc.selfPtr()), tvc);
                continue;
                }
            // A STRUCT-typed ivar owns whatever strong pointers it holds,
            // however deep — the object owns the struct, and the struct owns
            // them. Skipped when it holds none, so nothing emits a dead
            // FieldAddr for a struct of plain scalars.
            if (structDeclFor(ty) != 0)
                {
                if (!structHasStrongPointer(ty))
                    continue;
                structFieldsAt(fieldAddr(_self, slot, ptrTo(irType(ty))), ty, false);
                continue;
                }
            if (isClassPtrArray(ty))
                {
                ivarArrayARC(_self, slot, ty, false);
                continue;
                }
            if (!isClassPointer(ty))
                continue;
            IRValue* fa = fieldAddr(_self, slot, ptrTo(irType(ty)));
            refOp(String.withCString("Release"), loadThrough(fa, ty));
            }
        // `secret:` ivars (#1605): wiped after the releases, in field-index
        // order. An instance held by value is left to its own class. As the
        // reference.
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* nm = (String*)names.get(i);
            if (!secretIvar(_curClass.decl(), nm))
                continue;
            String* ty = (String*)_curClass.ivarType().get((Hashable*)nm);
            u32 w = sizeOf(ty);
            if (ty == 0 || w == (u32)0 || valueIvarClass(ty) != 0)
                continue;
            u32 slot = ((Number*)_curClass.ivarIndex().get((Hashable*)nm)).asU32();
            IRValue* fa = fieldAddr(_self, slot, ptrTo(irType(ty)));
            Array* co = new Array();
            co.add((Object*)IROperand.immI((i32)w, String.withCString("U64")));
            IRValue* n = emit(String.withCString("Const"), String.withCString("U64"), co);
            IRInsn* c = IRInsn.with(String.withCString("Call"));
            c.add(IROperand.sym(runtimeHelper(String.withCString("Memory$wipe"))));
            c.add(IROperand.useVal(fa));
            c.add(IROperand.useVal(n));
            c.add(IROperand.useVal(_mem));
            IRValue* nmem = new IRValue(String.withCString("Mem"));
            c.setMemRes(nmem);
            c.setCc(String.withCString("CallConv::Standard"));
            _blk.add(c);
            _mem = nmem;
            }
        // The SUPER-CHAIN, after this class's own teardown: child before
        // parent. The ancestor's dealloc releases its own ivars and chains
        // further up, so the whole hierarchy comes apart exactly once — and
        // is skipped when the user body already said `super.dealloc()`, or it
        // would run twice.
        if (_deallocCallsSuper.has(_curClass.name()))
            return;
        for (ClassInfo* p = _curClass.parent(); p != 0; p = p.parent())
            {
            String* psym = String.withString(p.name());
            psym.appendCString("$dealloc");
            if (!symbolExists(psym))
                continue;
            Array* sargs = new Array();
            emitMethodCall(psym, _self, sargs, String.withCString("void"), false);
            return;
            }
        }

    // Does this subtree say `super.dealloc()` itself? The teardown appends
    // the chain call only when it does not.
    bool callsSuperDealloc(Node* n)
        {
        if (n == 0)
            return false;
        if (n.kind() == (u16)nkMethodCall && isName(n.name(), "dealloc") && n.kidCount() > (u32)0 && n.kid((u32)0).kind() == (u16)nkIdent && isName(n.kid((u32)0).name(), "super"))
            return true;
        for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
            if (callsSuperDealloc(n.kid(i)))
                return true;
        return false;
        }

    Array* sortedByIvarIndex(ClassInfo* ci)
        {
        Array* names = sortedNames(ci.ivarIndex().allKeys());
        for (u32 i = (u32)1; i < names.count(); i = i + (u32)1)
            {
            u32 j = i;
            while (j > (u32)0 && ((Number*)ci.ivarIndex().get((Hashable*)(String*)names.get(j - (u32)1))).asU32() > ((Number*)ci.ivarIndex().get((Hashable*)(String*)names.get(j))).asU32())
                {
                Object* t = names.get(j - (u32)1);
                names.set(j - (u32)1, names.get(j));
                names.set(j, t);
                j = j - (u32)1;
                }
            }
        return names;
        }

    // The innermost scope only — a `return` uses releaseAlongExit, which walks
    // all of them. Reverse order of acquisition, for the same reason: a release
    // can run the referent's dealloc, which may read whatever it still holds.
    void releaseTopScope(void)
        {
        if (_arcScopes.count() == (u32)0)
            return;
        emitDefersForScope(_arcScopes.count() - (u32)1);
        if (_failed)
            return;
        Array* frame = (Array*)_arcScopes.get(_arcScopes.count() - (u32)1);
        for (u32 i = frame.count(); i > (u32)0; i = i - (u32)1)
            tearDownLocal((String*)frame.get(i - (u32)1));
        emitSecretWipes(_arcScopes.count() - (u32)1);
        }

    // `secret:` (#1605): a local or parameter declared in the current scope is
    // wiped on every exit from it. Its slot is pinned (the pre-scan counts it
    // address-taken), so the wipe clears the variable's only home; copies in
    // registers or spills made before that point are not reached. As the
    // reference's noteSecretLocal:type:.
    // A value stored into a `secret:` local of class-pointer type (#1605):
    // its class's static `_secretMark`, the first along the parents that has
    // one, is called on it. As the reference's emitSecretMarkFor:astType:.
    void emitSecretMark(IRValue* v, String* ty)
        {
        if (v == 0 || ty == 0 || ty.byteLength() < (u32)2 || ty.byteAt(ty.byteLength() - (u32)1) != (u8)'*')
            return;
        if (!isAnyClassPointer(ty))
            return;
        ClassInfo* first = classResolving(ty.substringBytes((u32)0, ty.byteLength() - (u32)1));
        for (ClassInfo* ci = first; ci != 0; ci = ci.parent())
            {
            String* sn = String.withString(ci.name());
            sn.appendCString("$_secretMark");
            if (symbolNamed(sn) == (IRSymbol*)0)
                continue;
            IRValue* arg = v;
            if (ci != first)
                {
                Array* bo = new Array();
                bo.add((Object*)IROperand.useVal(v));
                arg = emit(String.withCString("Bitcast"), ci.selfPtr(), bo);
                }
            IRInsn* c = IRInsn.with(String.withCString("Call"));
            c.add(IROperand.sym(sn));
            c.add(IROperand.useVal(arg));
            c.add(IROperand.useVal(_mem));
            IRValue* nm = new IRValue(String.withCString("Mem"));
            c.setMemRes(nm);
            c.setCc(String.withCString("CallConv::Standard"));
            _blk.add(c);
            _mem = nm;
            return;
            }
        // No hook on the way: the object may still be a Data or a String
        // behind Object*, a protocol or another class, so the run-time check
        // decides. As the reference.
        if (isAnyClassPointer(ty))
            {
            IRInsn* c = IRInsn.with(String.withCString("Call"));
            c.add(IROperand.sym(runtimeHelper(String.withCString("_xtSecretMarkObject"))));
            c.add(IROperand.useVal(v));
            c.add(IROperand.useVal(_mem));
            IRValue* nm = new IRValue(String.withCString("Mem"));
            c.setMemRes(nm);
            c.setCc(String.withCString("CallConv::Standard"));
            _blk.add(c);
            _mem = nm;
            }
        }

    // Whether `name` is a `secret:` local or parameter in scope now (#1605).
    // As the reference's isSecretLocalNamed:.
    bool isSecretName(String* name)
        {
        if (name == 0)
            return false;
        for (u32 si = _secretScopes.count(); si > (u32)0; si = si - (u32)1)
            {
            Array* list = (Array*)_secretScopes.get(si - (u32)1);
            for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
                if (((String*)((Array*)list.get(i)).get(0)).equals(name))
                    return true;
            }
        return false;
        }

    void noteSecret(String* name, String* ty)
        {
        if (_secretScopes.count() == (u32)0 || name == 0 || ty == 0)
            return;
        // The function's own scope (0) and its body block's (1) are one frame
        // in the reference, which pushes none for the function: a secret
        // declared in the body goes with the parameters, wiped after the
        // releases of both, last-declared first.
        u32 at = _secretScopes.count() - (u32)1;
        if (at == (u32)1)
            at = (u32)0;
        Array* list = (Array*)_secretScopes.get(at);
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            if (((String*)((Array*)list.get(i)).get(0)).equals(name))
                return;
        Array* e = new Array();
        e.add((Object*)name);
        e.add((Object*)ty);
        list.add((Object*)e);
        // Its function's frame is zeroed before each return (part 2b). As
        // the reference.
        _fn.setScrubFrame(true);
        }

    // The wipes of scope si's secrets, last-declared first: Memory.wipe(&x,
    // sizeof x), a `:constantTime` function the optimiser neither inlines
    // into ordinary code nor removes. After the scope's releases (a secret
    // object pointer is released through its slot first), before its names
    // unshadow. As the reference's emitSecretWipesForFrame:.
    void emitSecretWipes(u32 si)
        {
        if (si >= _secretScopes.count())
            return;
        Array* list = (Array*)_secretScopes.get(si);
        for (u32 i = list.count(); i > (u32)0; i = i - (u32)1)
            {
            Array* e = (Array*)list.get(i - (u32)1);
            String* name = (String*)e.get(0);
            u32 w = sizeOf((String*)e.get(1));
            IRPinned* p = pinOf(name);
            if (p == 0 || w == (u32)0)
                continue;
            IRValue* addr = pinAddrNamed(p, name);
            Array* co = new Array();
            co.add((Object*)IROperand.immI((i32)w, String.withCString("U64")));
            IRValue* n = emit(String.withCString("Const"), String.withCString("U64"), co);
            IRInsn* c = IRInsn.with(String.withCString("Call"));
            c.add(IROperand.sym(runtimeHelper(String.withCString("Memory$wipe"))));
            c.add(IROperand.useVal(addr));
            c.add(IROperand.useVal(n));
            c.add(IROperand.useVal(_mem));
            IRValue* nm = new IRValue(String.withCString("Mem"));
            c.setMemRes(nm);
            c.setCc(String.withCString("CallConv::Standard"));
            _blk.add(c);
            _mem = nm;
            }
        }

    // A strong local RELEASES what it owns. An auto-zeroing one owns nothing —
    // but its chain entry must come out, because the frame slot it points at
    // is about to be reused and the next dealloc would write a zero through a
    // stale address.
    void tearDownLocal(String* name)
        {
        if (_stackKeyName.get((Hashable*)name) != 0)
            {
            tearDownStackKey(name);
            return;
            }
        if (_weakArray.get((Hashable*)name) != 0)
            {
            weakArrayUnregister(name);
            return;
            }
        if (_strongArray.get((Hashable*)name) != 0)
            {
            strongArrayARC(name, false);
            return;
            }
        if (_strongStruct.get((Hashable*)name) != 0)
            {
            if (_returnExemptStruct == 0 || !_returnExemptStruct.equals(name))
                structFieldARC(name, false);
            return;
            }
        // A strong pinned slot releases whatever it holds NOW — which may be
        // what a callee stored through `&name`, never the name's SSA value.
        // A `return name;` already retained the value it carries out.
        if (_strongPins.get((Hashable*)name) != 0)
            {
            IRPinned* sp = pinOf(name);
            if (sp != 0)
                refOp(String.withCString("Release"),
                      loadThrough(pinAddrNamed(sp, name), (String*)_strongPins.get((Hashable*)name)));
            return;
            }
        // The value being RETURNED is not released: its +1 transfers to the
        // caller, and freeing it here would hand back a dead object.
        Object* lv = _locals.get((Hashable*)name);
        if (lv != 0 && isReturningValue((IRValue*)lv))
            return;
        if (lv != 0 && _returning != 0 && (IRValue*)lv == bitcastRoot(_returning))
            return;
        if (_weakLocals.has(name))
            {
            IRPinned* p = pinOf(name);
            if (p != 0)
                weakOp(String.withCString("WeakUnregister"),
                       pinAddrNamed(p, name), (IRValue*)0);
            return;
            }
        Object* v = _locals.get((Hashable*)name);
        if (v != 0)
            refOp(String.withCString("Release"), (IRValue*)v);
        }

    // WeakRegister takes the slot and the referent; WeakUnregister just the
    // slot. Both thread the memory token and produce nothing else.
    void weakOp(String* mnemonic, IRValue* slot, IRValue* target)
        {
        IRInsn* i = IRInsn.with(mnemonic);
        IRValue* nextMem = new IRValue(String.withCString("Mem"));
        i.setMemRes(nextMem);
        i.add(IROperand.useVal(slot));
        if (target != 0)
            i.add(IROperand.useVal(target));
        i.add(IROperand.useVal(_mem));
        _blk.add(i);
        _mem = nextMem;
        }

    // Release what every scope INSIDE `depth` owns, innermost first, without
    // popping them — the jump leaves them, but the lowering has not.
    void releaseScopesDownTo(u32 depth)
        {
        restoreBindings(unwindScopesTo(depth));
        }

    // releaseScopesDownTo's teardown, leaving the name tables as the scopes'
    // pops would: between two scopes, the bindings the inner one shadowed
    // come back, so an outer scope releases ITS local and a jump's snapshot
    // carries the outer value of a shadowed name. Returns the tables as they
    // were, for restoreBindings once the jump is emitted.
    Array* unwindScopesTo(u32 depth)
        {
        Array* saved = captureBindings();
        for (u32 si = _arcScopes.count(); si > depth; si = si - (u32)1)
            {
            emitDefersForScope(si - (u32)1);
            if (_failed)
                return saved;
            Array* frame = (Array*)_arcScopes.get(si - (u32)1);
            for (u32 i = frame.count(); i > (u32)0; i = i - (u32)1)
                tearDownLocal((String*)frame.get(i - (u32)1));
            emitSecretWipes(si - (u32)1);
            unshadowScope(si - (u32)1);
            }
        return saved;
        }

    // What popArcScope does to the tables after the releases, for a scope a
    // jump leaves without popping it.
    void unshadowScope(u32 si)
        {
        Array* frame = (Array*)_arcScopes.get(si);
        for (u32 i = (u32)0; i < frame.count(); i = i + (u32)1)
            _strongLocals.remove((String*)frame.get(i));
        if (si < _shadowScopes.count())
            restoreShadows((Array*)_shadowScopes.get(si));
        }

    // The name tables a shadow restore touches, copied; put back IN PLACE.
    Array* captureBindings(void)
        {
        Array* t = new Array();
        t.add((Object*)_locals.copy());
        t.add((Object*)_localTypes.copy());
        t.add((Object*)_strongLocals.copy());
        t.add((Object*)_weakLocals.copy());
        t.add((Object*)_strongArray.copy());
        t.add((Object*)_weakArray.copy());
        t.add((Object*)_strongStruct.copy());
        t.add((Object*)_pins.copy());
        t.add((Object*)_pinAst.copy());
        t.add((Object*)_strongPins.copy());
        t.add((Object*)_heapArrayLen.copy());
        t.add((Object*)_arrayElem.copy());
        // Which names are instances is part of the binding too: a raise's
        // unwind restores the outer scopes' (#1588).
        t.add((Object*)_valueClass.copy());
        return t;
        }

    void restoreBindings(Array* t)
        {
        refillMap(_locals, (Map*)t.get((u32)0));
        refillMap(_localTypes, (Map*)t.get((u32)1));
        _strongLocals.refill((NameList*)t.get((u32)2));
        _weakLocals.refill((NameList*)t.get((u32)3));
        refillMap(_strongArray, (Map*)t.get((u32)4));
        refillMap(_weakArray, (Map*)t.get((u32)5));
        refillMap(_strongStruct, (Map*)t.get((u32)6));
        refillMap(_pins, (Map*)t.get((u32)7));
        refillMap(_pinAst, (Map*)t.get((u32)8));
        refillMap(_strongPins, (Map*)t.get((u32)9));
        refillMap(_heapArrayLen, (Map*)t.get((u32)10));
        refillMap(_arrayElem, (Map*)t.get((u32)11));
        refillMap(_valueClass, (Map*)t.get((u32)12));
        }

    void refillMap(Map* m, Map* from)
        {
        m.removeAll();
        Array* ks = from.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            m.set((Hashable*)ks.get(i), from.get((Hashable*)ks.get(i)));
        }

    void refillArray(Array* a, Array* from)
        {
        a.removeAll();
        for (u32 i = (u32)0; i < from.count(); i = i + (u32)1)
            a.add(from.get(i));
        }

    void popArcScope(void)
        {
        if (_arcScopes.count() == (u32)0)
            return;
        Array* frame = (Array*)_arcScopes.get(_arcScopes.count() - (u32)1);
        for (u32 i = (u32)0; i < frame.count(); i = i + (u32)1)
            _strongLocals.remove((String*)frame.get(i));
        _arcScopes.removeAt(_arcScopes.count() - (u32)1);
        if (_secretScopes.count() > (u32)0)
            _secretScopes.removeAt(_secretScopes.count() - (u32)1);
        if (_deferScopes.count() > (u32)0)
            _deferScopes.removeAt(_deferScopes.count() - (u32)1);
        if (_shadowScopes.count() > (u32)0)
            {
            restoreShadows((Array*)_shadowScopes.get(_shadowScopes.count() - (u32)1));
            _shadowScopes.removeAt(_shadowScopes.count() - (u32)1);
            }
        }

    void removeName(Array* a, String* n)
        {
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if (((String*)a.get(i)).equals(n))
                {
                a.removeAt(i);
                return;
                }
        }

    // ── classes ──────────────────────────────────────────────────────────
    // A class is registered before any body is lowered, parent first, because
    // a subclass's ivars sit after the parent's and its vtable inherits the
    // parent's slot numbering. Registration builds two layouts — the INSTANCE
    // (a vtable pointer, then the ivars root-first) and the VTABLE (one word
    // per slot) — in that order, which is why the module's layout table reads
    // as a class-by-class pairing.

    // A name that denotes a reference but carries no layout here: a protocol,
    // or a class whose own layout has not been built yet.
    // A bare identifier that names NOTHING this unit knows — no scalar, no
    // struct, no enum, no class, no protocol. Only asked about a POINTEE: an
    // unknown value type is still a hard stop, because its size is the
    // question and nothing here can answer it.
    bool unknownName(String* s)
        {
        if (s == 0 || s.byteLength() == (u32)0)
            return false;
        if (isArrayLike(s))
            return false;
        if (s.byteAt(s.byteLength() - (u32)1) == (u8)'*')
            return false;
        for (u32 i = (u32)0; i < s.byteLength(); i = i + (u32)1)
            {
            u8 c = s.byteAt(i);
            bool ok = (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z') || (c >= (u8)'0' && c <= (u8)'9') || c == (u8)'_';
            if (!ok)
                return false;
            }
        if (Types.byteWidth(s) != (u32)0)
            return false;
        if (isName(s, "void") || isName(s, "string") || isName(s, "pointer"))
            return false;
        if (structDeclFor(s) != 0)
            return false;
        if (enumBase(s) != 0)
            return false;
        if (classFor(s) != 0)
            return false;
        return !isOpaqueRef(s);
        }

    bool isOpaqueRef(String* s)
        {
        if (_protocols.get((Hashable*)s) != 0)
            return true;
        return _classDecls.get((Hashable*)s) != 0 && _classes.get((Hashable*)s) == 0;
        }

    ClassInfo* classFor(String* name)
        {
        if (name == 0)
            return (ClassInfo*)0;
        Object* o = _classes.get((Hashable*)stripQual(name));
        if (o == 0)
            return (ClassInfo*)0;
        return (ClassInfo*)o;
        }

    // classFor, but a MISS pre-scans the class on demand (the reference's
    // classInfoResolvingName:). Used only from irType, so a type spelled
    // before its class's pre-scan still gets the real Agg. The busy map
    // breaks mutual-ivar recursion; entries are never removed because the
    // registered-class lookup wins first, which makes a stale entry inert.
    ClassInfo* classResolving(String* name)
        {
        if (name == 0)
            return (ClassInfo*)0;
        String* key = stripQual(name);
        ClassInfo* ci = classFor(key);
        if (ci != 0)
            return ci;
        if (_scanBusy.get((Hashable*)key) != 0)
            return (ClassInfo*)0;
        Object* d = _classDecls.get((Hashable*)key);
        if (d == 0)
            return (ClassInfo*)0;
        // Phase 1 only, as the reference does: running the FULL pre-scan
        // here would nest this class's signature loop inside whichever
        // signature loop triggered us, and a signature met while a third
        // class is mid-layout collapses to Ptr(Void).
        return preScanLayout((Node*)d);
        }

    // Every class with no declared parent is a child of Object. The analyser
    // synthesises one when the program declares none, and so does this — the
    // layouts it registers are the first two in the table, which is visible.
    Node* objectDecl(void)
        {
        if (_objectDecl == 0)
            {
            Object* o = _classDecls.get((Hashable*)String.withCString("Object"));
            if (o != 0)
                _objectDecl = (Node*)o;
            else
                _objectDecl = Node.withName((u16)nkClassDecl, String.withCString("Object"));
            }
        return _objectDecl;
        }

    // TWO phases, as the reference: phase 1 (preScanLayout) builds the
    // instance layout + selfPtr — all a TYPE ever needs — and registers;
    // phase 2 (preScanRest) does vtable/itable/category/method symbols,
    // parent-first, memoized. On-demand type resolution pulls only phase 1.
    ClassInfo* preScanClass(Node* cls)
        {
        ClassInfo* info = preScanLayout(cls);
        if (info == (ClassInfo*)0)
            return info;
        preScanRest(cls, info);
        return info;
        }

    ClassInfo* preScanLayout(Node* cls)
        {
        Object* cached = _classes.get((Hashable*)cls.name());
        if (cached != 0)
            return (ClassInfo*)cached;
        // A class that reaches itself through its parent chain: sema refuses
        // it first, and one that slipped past used to overflow the stack
        // here (2026-10-15). An error instead.
        if (_scanBusy.get((Hashable*)cls.name()) != 0)
            {
            giveUp(String.withFormat("class '%s' inherits from itself", cls.name().cString()));
            return (ClassInfo*)0;
            }
        _scanBusy.set((Hashable*)cls.name(), (Object*)cls.name());

        // The parser spells "no parent" and "no protocols" as a dash, not as
        // an absent field, so both questions are asked that way here.
        ClassInfo* parent = (ClassInfo*)0;
        if (!absent(cls.op()))
            {
            Object* pd = _classDecls.get((Hashable*)cls.op());
            if (pd != 0)
                parent = preScanLayout((Node*)pd);
            }
        else if (!cls.name().equals(String.withCString("Object")))
            {
            parent = preScanLayout(objectDecl());
            }

        ClassInfo* info = new ClassInfo();
        info.setName(cls.name());
        info.setDecl(cls);
        info.setParent(parent);
        Object* cid = _classIds.get((Hashable*)cls.name());
        if (cid != 0)
            info.setClassId(((Number*)cid).asU32());
        // A class dispatches when it conforms to a protocol, inherits a
        // dispatching parent, or has a slot of its own. Everything else keeps
        // its methods statically bound and pays for no vtable at all.
        info.setNeedsVtable(!absent(cls.extra()) || (parent != 0 && parent.needsVtable()) || (cls.slots() != 0 && cls.slots().allKeys().count() > (u32)0));

        buildInstanceLayout(info, cls, parent);
        if (_failed)
            return info;
        // Register NOW, as the reference does: a type only ever needs the
        // class's selfPtr, and that exists the moment the layout does.
        // Registering after the vtable/signature work made the busy guard
        // fire for signature lookups mid-recursion, collapsing them to
        // Ptr(Void) — the very hole task #20 closes.
        _classes.set((Hashable*)cls.name(), (Object*)info);
        // The class's own static ivars, typed again now that it is registered
        // (as the reference's preScanClassLayout does).
        for (u32 i = (u32)0; i < cls.kidCount(); i = i + (u32)1)
            {
            Node* iv = cls.kid(i);
            if (iv.kind() != (u16)nkVariableDecl || !iv.hasFlag((u32)NF_STATIC))
                continue;
            String* sn = String.withCString("__sivar_");
            sn.append(cls.name());
            sn.appendByte((u8)'_');
            sn.append(iv.name());
            IRSymbol* sym = symbolNamed(sn);
            if (sym != (IRSymbol*)0)
                sym.setGlobalTy(irType(iv.op()));
            }
        return info;
        }

    // Phase 2 — everything that reads OTHER classes' signatures or the
    // parent's phase-2 output. Parent-first, memoized.
    void preScanRest(Node* cls, ClassInfo* info)
        {
        if (_scanRestDone.get((Hashable*)cls.name()) != 0)
            return;
        _scanRestDone.set((Hashable*)cls.name(), (Object*)cls.name());

        if (!absent(cls.op()))
            {
            Object* pd = _classDecls.get((Hashable*)cls.op());
            if (pd != 0)
                preScanRest((Node*)pd, preScanLayout((Node*)pd));
            }
        else if (!cls.name().equals(String.withCString("Object")))
            {
            preScanRest(objectDecl(), preScanLayout(objectDecl()));
            }
        // The classes it holds by value first, so their deallocs are known
        // when this class's is decided.
        for (u32 i = (u32)0; i < cls.kidCount(); i = i + (u32)1)
            {
            Node* iv = cls.kid(i);
            if (iv.kind() != (u16)nkVariableDecl || iv.hasFlag((u32)NF_STATIC))
                continue;
            ClassInfo* pvc = valueIvarClass(iv.op());
            if (pvc != 0)
                preScanRest(pvc.decl(), pvc);
            }
        ClassInfo* parent = info.parent();

        // The method name -> symbol suffix map, inherited then own.
        if (parent != 0)
            copyInto(parent.methodMangled(), info.methodMangled());
        for (u32 i = (u32)0; i < cls.kidCount(); i = i + (u32)1)
            {
            Node* m = cls.kid(i);
            if (m.kind() != (u16)nkMethodDecl || m.hasFlag((u32)NF_STATIC))
                continue;
            info.methodMangled().set((Hashable*)m.name(),
                                     (Object*)(m.sym() == 0 ? m.name() : m.sym()));
            }

        // §4.2: the chain family's side table — `<Host>$cat$<names>` (the
        // §4.3b owner anchor) for the host, `<Class>$cat` for a local
        // subclass — added BEFORE the vtable, as the reference does. Entry [0]
        // is the anchor (self-referential in the fallback); entries 1.. the
        // impl per chain slot. Its layout precedes the vtable's.
        String* catTblName = (String*)0;
        IRLayout* catLay = (IRLayout*)0;
        if (_vtAncestry && cls.chainHost() != 0 && cls.chainCount() > (u32)0)
            {
            bool isHost = cls.name().equals(cls.chainHost());
            if (isHost)
                {
                catTblName = String.withString(cls.chainAnchor());
                }
            else
                {
                catTblName = String.withString(cls.name());
                catTblName.appendCString("$cat");
                }
            Array* cents = new Array();
            cents.add((Object*)cls.chainAnchor());
            for (u32 s = (u32)0; s < cls.chainCount(); s = s + (u32)1)
                cents.add((Object*)chainSlotSymbolFor(cls, s));
            IRLayout* clay = IRLayout.with(((u32)1 + cls.chainCount()) * (u32)2, (u32)1);
            for (u32 s = (u32)0; s <= cls.chainCount(); s = s + (u32)1)
                clay.addField(s * (u32)2, ptrTo(String.withCString("Void")));
            // The layout ENTRY is emitted between the conformance tables and
            // the vtable layout — the original's order, visible in the
            // printed layout table now that the ambient prelude gives every
            // unit conformances (task #36). The symbol keeps its position;
            // nothing references the layout id.
            catLay = clay;
            _pendingCatSym = IRSymbol.vtable(catTblName, cents);
            info.setCat(cls.chainSlots(), cls.chainAnchor());
            }
        _pendingCatLay = catLay;
        buildVtable(info, cls, parent, catTblName);
        if (_pendingCatSym != 0)
            {
            _m.addSym(_pendingCatSym);
            _pendingCatSym = (IRSymbol*)0;
            }
        _pendingCatLay = (IRLayout*)0;

        // Only a dispatching class gets a vtable SYMBOL — the entries are
        // still built for everyone, so a dispatching subclass can inherit a
        // non-dispatching parent's method symbols. A class from ANOTHER module
        // marks its vtable extern: the table is emitted where the class was
        // compiled, and this module only references it.
        if (info.needsVtable())
            {
            String* vn = String.withString(cls.name());
            vn.appendCString("$vtbl");
            IRSymbol* vs = IRSymbol.vtable(vn, info.vtblEntries());
            if (cls.hasFlag((u32)NF_EXTERNAL))
                {
                vs.setAttr(String.withCString("extern"), true);
                // …and it resolves through the LIBRARY's package on a target
                // where modules import from each other by name.
                if (cls.pkg() != (String*)0 && cls.pkg().byteLength() > (u32)0)
                    vs.setAttr(String.withFormat("pkg_%s", cls.pkg().cString()), true);
                }
            _m.addSym(vs);
            }

        // One symbol per method with a body — and for an EXTERNAL class, per
        // method full stop: its bodies live in its own module, but the symbol
        // must exist here for every call site to name (the reference registers
        // externs the same way; the body lowering skips them naturally, there
        // being no body). Hidden `self` is the first formal of an instance
        // method, and there is no `cabi` on a method.
        for (u32 i = (u32)0; i < cls.kidCount(); i = i + (u32)1)
            {
            Node* m = cls.kid(i);
            if (m.kind() != (u16)nkMethodDecl)
                continue;
            if (methodBody(m) == 0 && !cls.hasFlag((u32)NF_EXTERNAL))
                continue;
            // A method returning several values returns ONE aggregate, as a
            // function does; its layout is made here, with the symbol.
            String* mret = isMultiReturn(m.op()) ? irReturnOfKey(m, methodSymbolName(cls, m))
                                                 : (returnsByValue(m, methodBody(m)) ? valueClassOf(firstReturn(m.op())).agg()
                                                                                       : irType(firstReturn(m.op())));
            IRSymbol* msym = IRSymbol.method(methodSymbolName(cls, m), methodSignature(info, m, mret),
                                             m.hasFlag((u32)NF_VARARGS), m.hasFlag((u32)NF_STATIC));
            // An imported class's METHODS live in its library too, and a call
            // to one is an import from that library's package.
            if (cls.hasFlag((u32)NF_EXTERNAL) && cls.pkg() != (String*)0 && cls.pkg().byteLength() > (u32)0)
                msym.setAttr(String.withFormat("pkg_%s", cls.pkg().cString()), true);
            // …and one returning several values is registered as the
            // reference registers it: a plain function symbol, banked and
            // cloaked only (preScanClassRest:'s multi-return branch).
            bool plain = isMultiReturn(m.op());
            if (plain)
                msym.setPlain();
            if (!plain)
                msym.setPlacement(m.hasFlag((u32)NF_BANKED), m.hasFlag((u32)NF_CLOAKED));
            if (!plain && m.hasFlag((u32)NF_THROWS))
                msym.setThrows();
            // Methods are a SEPARATE symbol path from free functions, in both
            // compilers — `String.withFormat` is a static method, so setting
            // this only on the function path left every method forwarder
            // without it (private:docs/bugs/047).
            if (!plain && m.hasFlag((u32)NF_VAFWD))
                msym.setAttr(String.withCString("vaforward"), true);
            // `:main` keeps the method out of the xt6502 code banks. Only when
            // set.
            if (!plain && m.hasFlag((u32)NF_MAINRAM))
                msym.setAttr(String.withCString("main"), true);
            _m.addSym(msym);
            // The return type is FROZEN here, at the moment the symbol is
            // made. A class named in it that has not been registered yet
            // collapses to an opaque pointer, and the body must agree with the
            // signature — resolving it again later, when every class IS
            // registered, would give the function a different type from its
            // own symbol.
            _methodRetIr.set((Hashable*)methodSymbolName(cls, m), (Object*)mret);
            Array* pts = new Array();
            for (u32 j = (u32)0; j < m.kidCount(); j = j + (u32)1)
                if (m.kid(j).kind() == (u16)nkParam)
                    pts.add((Object*)irType(m.kid(j).op()));
            _methodParIr.set((Hashable*)methodSymbolName(cls, m), (Object*)pts);
            }
        // After the declared methods, so a generated destructor follows them
        // in the symbol table — and so the check for "does this class already
        // have one" sees every method it declares.
        registerSynthesisedDealloc(info, cls);
        // Compact objects: the vtable's dealloc word names the class's
        // $dealloc, or null when it has none (now known). As the reference.
        u32 di = vtblChainIndex() + (u32)1;
        if (_compactObjects && _vtAncestry && info.needsVtable() && info.vtblEntries().count() > di)
            {
            String* dn = String.withString(cls.name());
            dn.appendCString("$dealloc");
            if (!symbolExists(dn) && ((String*)info.vtblEntries().get(di)).equals(dn))
                info.vtblEntries().set(di, (Object*)String.withCString(""));
            }
        }

    // The instance: a vtable pointer at slot 0, then every ivar in the chain
    // ROOT first — so a base-class pointer finds the base's ivars at the same
    // offsets whatever the dynamic type turns out to be.
    void buildInstanceLayout(ClassInfo* info, Node* cls, ClassInfo* parent)
        {
        Array* offs = new Array();
        Array* tys = new Array();
        offs.add((Object*)Number.with((u32)0));
        tys.add((Object*)ptrTo(String.withCString("Void")));
        u32 off = _ptrW; // the slot is a pointer, so a pointer wide
        u32 fieldIndex = (u32)1;

        Array* chain = new Array(); // ancestors, ROOT first
        for (ClassInfo* a = parent; a != 0; a = a.parent())
            chain.insert((u32)0, (Object*)a);
        for (u32 c = (u32)0; c < chain.count(); c = c + (u32)1)
            {
            Node* anc = ((ClassInfo*)chain.get(c)).decl();
            fieldIndex = addIvarFields(info, anc, offs, tys, fieldIndex);
            }
        off = recomputeOffsets(offs, tys, info, cls, chain);
        IRLayout* inst = IRLayout.with(off, (u32)1);
        for (u32 i = (u32)0; i < offs.count(); i = i + (u32)1)
            inst.addField(((Number*)offs.get(i)).asU32(), (String*)tys.get(i));
        u32 instId = _m.addLayout(inst);
        String* agg = String.withCString("Agg(");
        agg.appendFormat("%ld", (i32)instId);
        agg.appendCString(")");
        info.setAgg(agg, ptrTo(agg));
        info.setInstSize(off);
        }

    u32 addIvarFields(ClassInfo* info, Node* owner, Array* offs, Array* tys, u32 fieldIndex)
        {
        for (u32 i = (u32)0; i < owner.kidCount(); i = i + (u32)1)
            {
            Node* iv = owner.kid(i);
            if (iv.kind() != (u16)nkVariableDecl)
                continue;
            if (iv.hasFlag((u32)NF_STATIC))
                {
                // A `static` ivar is ONE module global for the whole class,
                // not a per-instance slot — so it occupies no field index and
                // does not move the ones after it.
                registerStaticIvar(owner, iv);
                continue;
                }
            // A field past 4 GB is refused on x86-64 Linux too (#646).
            refuseLargeArray(iv.op());
            // Two hidden LINK words precede an auto-zeroing ivar's payload.
            // The recorded index is the PAYLOAD's, so every load and store of
            // the ivar is unchanged and only the layout knows.
            if (isWeakSlot(iv.op()))
                {
                offs.add((Object*)Number.with((u32)0));
                tys.add((Object*)ptrTo(String.withCString("Void")));
                offs.add((Object*)Number.with((u32)0));
                tys.add((Object*)ptrTo(String.withCString("Void")));
                fieldIndex = fieldIndex + (u32)2;
                }
            ClassInfo* vic = valueIvarLayout(owner, iv);
            if (vic == 0 && namesClassByValue(iv.op()))
                return fieldIndex;
            // An instance held by value has an 8-byte header of its own just
            // before it, which forwards to this object (#636): two hidden U32
            // fields, the distance back and the forward word. The recorded
            // index is the instance's, as for a weak slot's link words. Not in
            // a par block's own class, whose captures nothing outside the
            // block can point into, and whose fields the par runtime numbers
            // by position.
            if (vic != 0 && !owner.hasFlag((u32)NF_PARBLOCK))
                {
                offs.add((Object*)Number.with((u32)0));
                tys.add((Object*)String.withCString("U32"));
                offs.add((Object*)Number.with((u32)0));
                tys.add((Object*)String.withCString("U32"));
                fieldIndex = fieldIndex + (u32)2;
                }
            offs.add((Object*)Number.with((u32)0));
            tys.add((Object*)(vic != 0 ? vic.agg() : irType(iv.op())));
            info.ivarIndex().set((Hashable*)iv.name(), (Object*)Number.with(fieldIndex));
            info.ivarType().set((Hashable*)iv.name(), (Object*)iv.op());
            fieldIndex = fieldIndex + (u32)1;
            }
        return fieldIndex;
        }

    // `__sivar_<Class>_<name>` — the class's own storage for a value that
    // outlives every instance. Zeroed unless the declaration carries a
    // constant-foldable initialiser, exactly as a function-local `static`
    // does, and for the same reason: it has to survive between calls and its
    // initialiser must run once, at load time.
    void registerStaticIvar(Node* cls, Node* iv)
        {
        String* name = String.withCString("__sivar_");
        name.append(cls.name());
        name.appendByte((u8)'_');
        name.append(iv.name());
        String* key = String.withString(cls.name());
        key.appendByte((u8)'.');
        key.append(iv.name());
        _staticIvar.set((Hashable*)key, (Object*)name);
        _staticIvarTy.set((Hashable*)key, (Object*)iv.op());
        if (symbolExists(name))
            return;
        IRSymbol* g = IRSymbol.dataGlobal(name, irType(iv.op()));
        if (iv.kidCount() > (u32)0)
            {
            Array* bytes = foldInitialiser(iv.kid((u32)0), iv.op());
            if (refuseBigZeroTail(iv, bytes))
                return;
            if (bytes != 0)
                g.setBytes(bytes);
            }
        _m.addSym(g);
        }

    // The global a static ivar name resolves to inside the class, walking the
    // chain: an inherited static is still one shared slot.
    String* staticIvarFor(ClassInfo* ci, String* name)
        {
        for (ClassInfo* c = ci; c != 0; c = c.parent())
            {
            String* key = String.withString(c.name());
            key.appendByte((u8)'.');
            key.append(name);
            Object* g = _staticIvar.get((Hashable*)key);
            if (g != 0)
                return (String*)g;
            }
        return (String*)0;
        }

    String* staticIvarTypeFor(ClassInfo* ci, String* name)
        {
        for (ClassInfo* c = ci; c != 0; c = c.parent())
            {
            String* key = String.withString(c.name());
            key.appendByte((u8)'.');
            key.append(name);
            Object* t = _staticIvarTy.get((Hashable*)key);
            if (t != 0)
                return (String*)t;
            }
        return (String*)0;
        }

    // Offsets are assigned in one pass at the end because the field TYPES had
    // to be resolved first — resolving one can register a layout of its own,
    // and the table's order is part of the output.
    u32 recomputeOffsets(Array* offs, Array* tys, ClassInfo* info, Node* cls, Array* chain)
        {
        u32 fieldIndex = (u32)offs.count();
        addIvarFields(info, cls, offs, tys, fieldIndex);
        Array* order = new Array();
        for (u32 c = (u32)0; c < chain.count(); c = c + (u32)1)
            collectIvarTypes(((ClassInfo*)chain.get(c)).decl(), order);
        collectIvarTypes(cls, order);
        u32 off = _ptrW;
        offs.set((u32)0, (Object*)Number.with((u32)0));
        u32 fi = (u32)1;
        // Ivars follow the same (capped) natural alignment rule as struct
        // fields, the class's alignment is the max over its slots (vtable
        // pointer included), and the instance size tail-rounds to it so
        // `new T[N]` strides correctly. Cap 1 reproduces the historical
        // packed layout, including the absent tail rounding. The mirror of
        // the original's instance-layout accumulator.
        u32 instAlign = fieldAlignFor(String.withCString("u8*"));
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            {
            String* ty = (String*)order.get(i);
            ClassInfo* vic = valueIvarClass(ty);
            u32 fa = vic != 0 ? vic.instAlign() : fieldAlignFor(ty);
            if (fa > instAlign)
                instAlign = fa;
            // An instance held by value: its 8-byte forward header (#636)
            // directly before it, and the instance aligned as before (not in
            // a par block's class: addIvarFields).
            if (vic != 0 && !cls.hasFlag((u32)NF_PARBLOCK))
                {
                u32 inst = (off + (u32)8 + fa - (u32)1) & ~(fa - (u32)1);
                offs.set(fi, (Object*)Number.with(inst - (u32)8));
                offs.set(fi + (u32)1, (Object*)Number.with(inst - (u32)4));
                fi = fi + (u32)2;
                off = inst;
                }
            else
                off = (off + fa - (u32)1) & ~(fa - (u32)1);
            if (isWeakSlot(ty))
                {
                offs.set(fi, (Object*)Number.with(off));
                off = off + _ptrW;
                offs.set(fi + (u32)1, (Object*)Number.with(off));
                off = off + _ptrW;
                fi = fi + (u32)2;
                }
            offs.set(fi, (Object*)Number.with(off));
            off = off + (vic != 0 ? vic.instSize() : sizeOf(ty));
            fi = fi + (u32)1;
            }
        off = (off + instAlign - (u32)1) & ~(instAlign - (u32)1);
        info.setInstAlign(instAlign);
        return off;
        }

    void collectIvarTypes(Node* owner, Array* out)
        {
        for (u32 i = (u32)0; i < owner.kidCount(); i = i + (u32)1)
            {
            Node* iv = owner.kid(i);
            if (iv.kind() != (u16)nkVariableDecl || iv.hasFlag((u32)NF_STATIC))
                continue;
            out.add((Object*)iv.op());
            }
        }

    // The vtable. Two numberings, and which applies is whether the analyser
    // assigned slots: with them, one field per GLOBAL slot and the entries
    // come straight from it (inheritance already resolved); without, the
    // parent's ordering with this class's new methods appended. A class that
    // dispatches nothing still gets a layout, sized by its method count.
    void buildVtable(ClassInfo* info, Node* cls, ClassInfo* parent, String* catTblName)
        {
        u32 vtblOff = (u32)0;
        if (info.needsVtable() && cls.slots() != 0 && cls.vslots() > (u32)0)
            {
            // The table is the one the analyser filled, slot by slot — the
            // same table the reference stamps as `vtableSlotSymbols`. It used
            // to be rebuilt here from the NAME map, which remembers one
            // overload per name, and several heuristics recovered the rest;
            // they still put `C$f` (an override of `f(double)`) in the slot of
            // `A.f(i32)` (bug 265).
            Array* ss = cls.slotSyms();
            for (u32 s = (u32)0; s < cls.vslots(); s = s + (u32)1)
                {
                String* e = String.withCString("");
                if (ss != 0 && s < ss.count())
                    e = (String*)ss.get(s);
                info.vtblEntries().add((Object*)e);
                vtblOff = vtblOff + (u32)2;
                }
            copyInto(cls.slots(), info.methodSlot());
            if (cls.symSlots() != 0)
                copyInto(cls.symSlots(), info.symSlot());
            // The itable pointer, ahead of the methods. EVERY class reserves
            // it — null when the class conforms to nothing — so a conformance
            // search reaches it at the same offset in any receiver.
            if (_vtItable)
                {
                info.vtblEntries().insert((u32)0, (Object*)buildItable(info, cls));
                vtblOff = vtblOff + (u32)2;
                }
            if (_pendingCatLay != 0)
                {
                _m.addLayout(_pendingCatLay);
                _pendingCatLay = (IRLayout*)0;
                }
            if (_pendingCatSym != 0)
                {
                _m.addSym(_pendingCatSym);
                _pendingCatSym = (IRSymbol*)0;
                }
            // The category-chain word, AFTER the itable so the conformance
            // helper's vtbl[1] is untouched. Null on every class outside a
            // chain family; a family member's names its own `$cat` table
            // (§4.2, the iface importer being what lets a class from another
            // module appear here at all).
            if (_vtAncestry && info.needsVtable())
                {
                info.vtblEntries().insert(_vtItable ? (u32)1 : (u32)0,
                                          (Object*)(catTblName != 0 ? catTblName : String.withCString("")));
                vtblOff = vtblOff + (u32)2;
                // The dealloc word (compact objects): the class's $dealloc,
                // settled once it is known whether one exists (declareMethods).
                if (_compactObjects)
                    {
                    String* dn = String.withString(cls.name());
                    dn.appendCString("$dealloc");
                    info.vtblEntries().insert(_vtItable ? (u32)2 : (u32)1, (Object*)dn);
                    vtblOff = vtblOff + (u32)2;
                    }
                }
            }
        else
            {
            vtblOff = buildLegacyVtable(info, cls, parent);
            }
        // The ancestry link goes in front of BOTH numberings, so dispatch's
        // single universal +1 lands every method correctly whichever path
        // assigned the slots. A root, or a parent that does not dispatch,
        // links to null and terminates the walk.
        if (_vtAncestry && info.needsVtable())
            {
            String* pv = String.withCString("");
            if (parent != 0 && parent.needsVtable())
                {
                pv = String.withString(parent.name());
                pv.appendCString("$vtbl");
                }
            info.vtblEntries().insert((u32)0, (Object*)pv);
            vtblOff = vtblOff + (u32)2;
            }
        IRLayout* vt = IRLayout.with(vtblOff, (u32)1);
        for (u32 i = (u32)0; i < vtblOff / (u32)2; i = i + (u32)1)
            vt.addField(i * (u32)2, ptrTo(String.withCString("Void")));
        _m.addLayout(vt);
        }

    // The conformance itable: one table per protocol this class answers to,
    // laid out in the PROTOCOL's own declaration order — an index every module
    // derives identically, so no agreement between them is needed. The itable
    // itself is (protoId, &table) pairs with a zero id terminating it.
    //
    // Conformance is INHERITED, so the walk is up the ancestor chain, not just
    // this class's own list: every class descends from Object, which conforms
    // to Hashable and Comparable, so a plain `class Box {}` is reachable
    // through `Hashable@` without saying anything.
    //
    // Not for a class from ANOTHER module: its vtable, and the itable that
    // vtable points at, are defined in its library. A copy here is never read,
    // and on ELF it names the library's methods from data, which the x86_64
    // linker cannot bind.
    String* buildItable(ClassInfo* info, Node* cls)
        {
        if (cls.hasFlag((u32)NF_EXTERNAL))
            return String.withCString("");
        Array* names = new Array(); // protocol names, nearest first
        Array* rows = new Array();  // Array@ of impl symbol names
        for (Node* c = cls; c != 0; c = parentDeclOf(c))
            {
            Array* protos = splitList(c.extra());
            for (u32 i = (u32)0; i < protos.count(); i = i + (u32)1)
                {
                String* pn = (String*)protos.get(i);
                if (hasName(names, pn))
                    continue; // nearest declaration wins
                Object* pd = _protocols.get((Hashable*)pn);
                if (pd == 0)
                    continue;
                Node* proto = (Node*)pd;
                Array* row = new Array();
                for (u32 j = (u32)0; j < proto.kidCount(); j = j + (u32)1)
                    {
                    Node* req = proto.kid(j);
                    if (req.kind() != (u16)nkMethodDecl)
                        continue;
                    // "" where an `optional` requirement is unimplemented — a
                    // null entry, which is exactly what `&obj.method` tests.
                    String* sym = implementorOfIn(cls, req.name(), req, true);
                    row.add((Object*)(sym == 0 ? String.withCString("") : sym));
                    }
                names.add((Object*)pn);
                rows.add((Object*)row);
                }
            }
        // Runtime class names: the class's generated `_xtc_cname_<C>` rides
        // in the itable as one more (id, pointer) pair after the protocols,
        // under a pseudo-id no protocol can have (FNV-1a of "$className").
        bool namePair = info.needsVtable() && _cnameClasses.get((Hashable*)cls.name()) != (Object*)0;
        if (names.count() == (u32)0 && !namePair)
            return String.withCString("");

        Array* order = new Array();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            order.add(names.get(i));
        Vtable.sortStrings(order);

        Array* pairs = new Array();
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            {
            String* pn = (String*)order.get(i);
            u32 at = (u32)0;
            for (u32 k = (u32)0; k < names.count(); k = k + (u32)1)
                if (((String*)names.get(k)).equals(pn))
                    at = k;
            Array* row = (Array*)rows.get(at);
            String* tab = String.withString(cls.name());
            tab.appendCString("$");
            tab.append(pn);
            tab.appendCString("$itab");
            addTableLayout(row.count());
            _m.addSym(IRSymbol.vtable(tab, row));
            String* pid = String.withCString("__protoid_");
            pid.appendFormat("%lu", (i32)protocolId(pn));
            pairs.add((Object*)pid);
            pairs.add((Object*)tab);
            }
        if (namePair)
            {
            String* pid = String.withCString("__protoid_");
            pid.appendFormat("%lu", (i32)protocolId(String.withCString("$className")));
            pairs.add((Object*)pid);
            String* fn = String.withCString("_xtc_cname_");
            fn.append(cls.name());
            pairs.add((Object*)fn);
            }
        pairs.add((Object*)String.withCString("__protoid_0"));
        pairs.add((Object*)String.withCString(""));
        String* itbl = String.withString(cls.name());
        itbl.appendCString("$itbl");
        addTableLayout(pairs.count());
        _m.addSym(IRSymbol.vtable(itbl, pairs));
        return itbl;
        }

    // A table of `n` words. Its layout is registered like any other, because
    // the layout table's ORDER is part of the output.
    void addTableLayout(u32 n)
        {
        IRLayout* L = IRLayout.with(n * (u32)2, (u32)1);
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            L.addField(i * (u32)2, ptrTo(String.withCString("Void")));
        _m.addLayout(L);
        }

    // FNV-1a over the protocol's name. It is what makes a protocol id agree
    // across separately compiled modules: nothing is shared but the spelling.
    // Zero terminates the itable, so it is never an id.
    u32 protocolId(String* name)
        {
        u32 h = (u32)2166136261;
        for (u32 i = (u32)0; i < name.byteLength(); i = i + (u32)1)
            {
            h = h ^ (u32)name.byteAt(i);
            h = h * (u32)16777619;
            }
        return h == (u32)0 ? (u32)1 : h;
        }

    // The nearest class up the chain that declares `name` — and, among that
    // class's overloads of it, the one whose parameters match what the slot
    // expects. Falling back to the first would put `equals(String@)` where
    // `equals(Object@)` was asked for, and every comparison through the
    // protocol would land in the wrong body.
    String* implementorOf(Node* cls, String* name, Node* want)
        {
        return implementorOfIn(cls, name, want, false);
        }

    // As implementorOf; `sameParams`: a method whose parameters match `want`, or
    // none (a protocol row).
    String* implementorOfIn(Node* cls, String* name, Node* want, bool sameParams)
        {
        for (Node* c = cls; c != 0; c = parentDeclOf(c))
            {
            Node* fallback = (Node*)0;
            for (u32 j = (u32)0; j < c.kidCount(); j = j + (u32)1)
                {
                Node* m = c.kid(j);
                if (m.kind() != (u16)nkMethodDecl || !m.name().equals(name))
                    continue;
                // A SYNTHESISED method fills no slot: it did not exist when the
                // slots were numbered, so the slot still belongs to whichever
                // ancestor's method the numbering saw. `new B()` still calls
                // `B$init` directly — the vtable is a different question.
                if (m.hasFlag((u32)NF_SYNTH))
                    continue;
                // A STATIC method has no receiver and fills no slot. A class
                // with `static i32 compare(Array*, Array*)` put it in the
                // Comparable slot, where a call through the protocol would
                // have passed the object as its first argument (bug 251).
                if (m.hasFlag((u32)NF_STATIC))
                    continue;
                if (want != 0 && paramsMatch(m, want))
                    {
                    // Several overloads can match the parameters when they
                    // differ only by return type (`Number.value()`): the one
                    // returning the same type is the implementation (bug 252).
                    Node* exact = Vtable.matching(c, want);
                    if (exact == 0 || exact.hasFlag((u32)NF_SYNTH) || exact.hasFlag((u32)NF_STATIC))
                        exact = m;
                    return methodSymbolName(c, exact);
                    }
                // By name alone, except for a protocol row (`sameParams`): that
                // takes a method whose parameters match, as the reference
                // does. SortDescriptor's `compare(Object*, Object*)` filled
                // Comparable's optional `compare(Object*)`, where a call
                // through the protocol would pass one argument too few.
                if (fallback == 0 && !sameParams)
                    fallback = m;
                }
            if (fallback != 0)
                return methodSymbolName(c, fallback);
            }
        return (String*)0;
        }

    Node* methodNamed(Node* cls, String* name)
        {
        for (u32 j = (u32)0; j < cls.kidCount(); j = j + (u32)1)
            {
            Node* m = cls.kid(j);
            if (m.kind() == (u16)nkMethodDecl && m.name().equals(name))
                return m;
            }
        return (Node*)0;
        }

    // Compared as the analyser compares an override (Vtable.sameType): a
    // typed collection's arguments are not part of its identity. As
    // spellings, a client's `Array<UXView>*` did not match the `Array*` a
    // library's interface declares, so the class passed the conformance
    // check and its protocol row kept a null entry for the method (#1666).
    bool paramsMatch(Node* a, Node* b)
        {
        Array* pa = paramSpellings(a);
        Array* pb = paramSpellings(b);
        if (pa.count() != pb.count())
            return false;
        for (u32 i = (u32)0; i < pa.count(); i = i + (u32)1)
            if (!Vtable.sameType((String*)pa.get(i), (String*)pb.get(i)))
                return false;
        return true;
        }

    Array* paramSpellings(Node* m)
        {
        Array* out = new Array();
        for (u32 i = (u32)0; i < m.kidCount(); i = i + (u32)1)
            if (m.kid(i).kind() == (u16)nkParam)
                out.add((Object*)m.kid(i).op());
        return out;
        }

    // `Hashable,Comparable` -> the two names. A dash means none.
    Array* splitList(String* s)
        {
        Array* out = new Array();
        if (absent(s))
            return out;
        u32 start = (u32)0;
        for (u32 i = (u32)0; i <= s.byteLength(); i = i + (u32)1)
            {
            if (i < s.byteLength() && s.byteAt(i) != (u8)',')
                continue;
            if (i > start)
                out.add((Object*)s.substringBytes(start, i - start));
            start = i + (u32)1;
            }
        return out;
        }

    u32 buildLegacyVtable(ClassInfo* info, Node* cls, ClassInfo* parent)
        {
        if (parent != 0)
            {
            for (u32 i = (u32)0; i < parent.vtblEntries().count(); i = i + (u32)1)
                info.vtblEntries().add(parent.vtblEntries().get(i));
            copyInto(parent.methodSlot(), info.methodSlot());
            copyInto(parent.symSlot(), info.symSlot());
            }
        u32 next = (u32)0;
        Array* mk = info.methodSlot().allKeys();
        for (u32 i = (u32)0; i < mk.count(); i = i + (u32)1)
            {
            u32 s = ((Number*)info.methodSlot().get((Hashable*)(String*)mk.get(i))).asU32();
            if (s + (u32)1 > next)
                next = s + (u32)1;
            }
        u32 vtblOff = next * (u32)2;
        while (info.vtblEntries().count() < next)
            info.vtblEntries().add((Object*)String.withCString(""));
        for (u32 i = (u32)0; i < cls.kidCount(); i = i + (u32)1)
            {
            Node* m = cls.kid(i);
            if (m.kind() != (u16)nkMethodDecl || m.hasFlag((u32)NF_STATIC))
                continue;
            if (info.methodSlot().get((Hashable*)m.name()) == 0)
                {
                info.methodSlot().set((Hashable*)m.name(), (Object*)Number.with(next));
                next = next + (u32)1;
                vtblOff = vtblOff + (u32)2;
                }
            u32 slot = ((Number*)info.methodSlot().get((Hashable*)m.name())).asU32();
            while (info.vtblEntries().count() <= slot)
                info.vtblEntries().add((Object*)String.withCString(""));
            info.vtblEntries().set(slot, (Object*)methodSymbolName(cls, m));
            info.symSlot().set((Hashable*)methodSymbolName(cls, m), (Object*)Number.with(slot));
            }
        return vtblOff;
        }

    // A class that OWNS a strong ivar needs a destructor even if it declares
    // none: something has to release what it holds when it is freed. So does a
    // class whose ancestor has one, so a freed instance still runs the
    // inherited teardown through the super-chain. The body is empty — the
    // teardown IS the return path.
    void registerSynthesisedDealloc(ClassInfo* info, Node* cls)
        {
        String* dname = String.withString(cls.name());
        dname.appendCString("$dealloc");
        if (symbolExists(dname))
            {
            cls.setHasDealloc();
            return;
            }
        // A class from a library whose interface says the library defines its
        // $dealloc (#1707): that one is referenced, as a written one is, and
        // no copy is generated here. An interface without the mark is read as
        // before: the destructor is generated when the rules below ask for it.
        if (cls.hasFlag((u32)NF_EXTERNAL) && cls.hasDealloc())
            {
            String* esig = String.withCString("(");
            esig.append(info.selfPtr());
            esig.appendCString(") -> Void");
            IRSymbol* es = IRSymbol.func(dname, esig, false, false);
            es.setPlain();
            if (cls.pkg() != (String*)0 && cls.pkg().byteLength() > (u32)0)
                es.setAttr(String.withFormat("pkg_%s", cls.pkg().cString()), true);
            _m.addSym(es);
            return;
            }
        bool ownsStrong = false;
        for (u32 i = (u32)0; i < cls.kidCount(); i = i + (u32)1)
            {
            Node* iv = cls.kid(i);
            if (iv.kind() != (u16)nkVariableDecl || iv.hasFlag((u32)NF_STATIC))
                continue;
            // A `secret:` ivar is wiped by the dealloc (#1605).
            if (iv.hasSrc((u32)SRC_SECRET))
                {
                ownsStrong = true;
                break;
                }
            if (isClassPointer(iv.op()) || isClassPtrArray(iv.op()))
                {
                ownsStrong = true;
                break;
                }
            // An instance held by value whose class has a dealloc: the
            // owner's runs it.
            ClassInfo* rvc = valueIvarClass(iv.op());
            if (rvc != 0 && stackDeallocSym(rvc) != (String*)0)
                {
                ownsStrong = true;
                break;
                }
            // An auto-zeroing ivar — `weak:T@` or a `^` — owns nothing, but it
            // IS linked into its referent's chain, and that link has to be
            // dropped when the holder dies. With no destructor there is nowhere
            // to drop it from, and the referent's own dealloc later walks a
            // chain entry inside freed memory.
            if (isWeakSlot(iv.op()))
                {
                ownsStrong = true;
                break;
                }
            }
        bool ancestorHas = false;
        for (ClassInfo* p = info.parent(); p != 0 && !ancestorHas; p = p.parent())
            {
            String* pn = String.withString(p.name());
            pn.appendCString("$dealloc");
            if (symbolExists(pn))
                ancestorHas = true;
            }
        if (!ownsStrong && !ancestorHas)
            return;
        String* sig = String.withCString("(");
        sig.append(info.selfPtr());
        sig.appendCString(") -> Void");
        IRSymbol* ds = IRSymbol.func(dname, sig, false, false);
        ds.setPlain();
        _m.addSym(ds);
        _synthDealloc.add(cls.name());
        cls.setHasDealloc();
        }

    // The generated body: release each of the class's OWN strong ivars, in
    // field order. Inherited ones belong to the ancestor's destructor, which
    // the super-chain reaches separately.
    void emitSynthDeallocBody(ClassInfo* info, Node* cls)
        {
        String* dname = String.withString(cls.name());
        dname.appendCString("$dealloc");
        beginFunction(dname, String.withCString("void"));
        // The generated body is an empty block at the class's position.
        dbgFunctionStart(cls);
        _curClass = info;
        IRValue* selfV = new IRValue(info.selfPtr());
        _fn.addParam(selfV);
        _self = selfV;
        _mem = new IRValue(String.withCString("Mem"));
        _fn.addParam(_mem);
        _blk = new IRBlock(String.withCString("bb_entry"));
        _fn.addBlock(_blk);
        pushArcScope();
        copyShellGuard(info);
        // The body is EMPTY. Its whole content is the ivar teardown, which
        // every dealloc's exit path emits anyway — writing it here as well
        // released each ivar twice.
        finishFunction();
        }

    // Whether `name` is a `secret:` ivar of ci or one of its parents (#1605).
    // As the reference's isSecretIvar:inClass:.
    bool isSecretIvarIn(ClassInfo* ci, String* name)
        {
        for (ClassInfo* c = ci; c != 0 && name != 0; c = c.parent())
            if (c.decl() != (Node*)0 && secretIvar(c.decl(), name))
                return true;
        return false;
        }

    // Whether cls declares `name` as a `secret:`, non-static ivar (#1605).
    bool secretIvar(Node* cls, String* name)
        {
        for (u32 i = (u32)0; i < cls.kidCount(); i = i + (u32)1)
            {
            Node* iv = cls.kid(i);
            if (iv.kind() == (u16)nkVariableDecl && iv.name().equals(name))
                return iv.hasSrc((u32)SRC_SECRET) && !iv.hasFlag((u32)NF_STATIC);
            }
        return false;
        }

    bool declaresIvar(Node* cls, String* name)
        {
        for (u32 i = (u32)0; i < cls.kidCount(); i = i + (u32)1)
            {
            Node* iv = cls.kid(i);
            if (iv.kind() == (u16)nkVariableDecl && iv.name().equals(name))
                return true;
            }
        return false;
        }

    void copyInto(Map* from, Map* to)
        {
        Array* ks = from.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            {
            String* k = (String*)ks.get(i);
            to.set((Hashable*)k, from.get((Hashable*)k));
            }
        }

    // The impl symbol for CHAIN slot `s` on this class, over the chain slot
    // space (§4.2). "" when nothing in the ancestry fills
    // it, exactly as a vtable entry prints `_`.
    String* chainSlotSymbolFor(Node* cls, u32 s)
        {
        for (Node* owner = cls; owner != 0; owner = parentDeclOf(owner))
            {
            if (owner.chainSlots() == 0)
                continue;
            Array* ks = owner.chainSlots().allKeys();
            for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
                {
                String* mn = (String*)ks.get(i);
                if (((Number*)owner.chainSlots().get((Hashable*)mn)).asU32() != s)
                    continue;
                Node* want = methodNamed(owner, mn);
                String* sym = implementorOf(cls, mn, want);
                if (sym != 0)
                    return sym;
                }
            }
        return String.withCString("");
        }

    bool absent(String* s)
        {
        if (s == 0 || s.byteLength() == (u32)0)
            return true;
        return s.equals(String.withCString("-"));
        }

    Node* parentDeclOf(Node* cls)
        {
        // A class with no DECLARED parent still has one: every parentless
        // class is a child of Object, and its slots and protocols are as
        // inherited as any other's.
        if (absent(cls.op()))
            {
            if (cls.name().equals(String.withCString("Object")))
                return (Node*)0;
            Node* o = objectDecl();
            return o == cls ? (Node*)0 : o;
            }
        Object* o = _classDecls.get((Hashable*)cls.op());
        if (o == 0)
            return (Node*)0;
        return (Node*)o;
        }

    String* methodSymbolName(Node* cls, Node* m)
        {
        String* s = String.withString(cls.name());
        s.appendByte((u8)'$');
        s.append(m.sym() == 0 ? m.name() : m.sym());
        return s;
        }

    Node* methodBody(Node* m)
        {
        for (u32 i = (u32)0; i < m.kidCount(); i = i + (u32)1)
            if (m.kid(i).kind() == (u16)nkBlock)
                return m.kid(i);
        return (Node*)0;
        }

    String* methodSignature(ClassInfo* info, Node* m, String* ret)
        {
        String* s = String.withCString("(");
        u32 n = (u32)0;
        if (!m.hasFlag((u32)NF_STATIC))
            {
            s.append(info.selfPtr());
            n = n + (u32)1;
            }
        for (u32 i = (u32)0; i < m.kidCount(); i = i + (u32)1)
            {
            Node* p = m.kid(i);
            if (p.kind() != (u16)nkParam)
                continue;
            if (n > (u32)0)
                s.appendCString(", ");
            s.append(irType(p.op()));
            n = n + (u32)1;
            }
        if (packedVa(m))
            {
            if (n > (u32)0)
                s.appendCString(", ");
            s.append(ptrTo(String.withCString("U8")));
            }
        s.appendCString(") -> ");
        s.append(ret);
        return s;
        }

    // ── the pre-scan ─────────────────────────────────────────────────────
    // Which locals need a frame slot is decided BEFORE a single block is
    // lowered, because the answer changes how every mention of the name is
    // lowered — and because the slots' byte offsets are a property of the
    // whole function, not of the statement that happens to mention one first.
    //
    // A name is pinned when any of these holds:
    //
    //   * its address is `&`-taken — the pointer can escape into a call and be
    //     dereferenced across it, so the storage has to outlive the expression;
    //   * it is a value-typed AGGREGATE (a struct or an array), which cannot
    //     live in an SSA scalar at all: every access goes through the address;
    //   * it is a va_* cursor, whose offset is loop-carried state read between
    //     the calls printf makes per directive, so it is memory-backed rather
    //     than an SSA rebind.
    //
    // The slots are allocated in SORTED name order, so the offsets — which are
    // printed — are a property of the program and not of a hash table.
    // `u8 a[] = { … }` says how big it is by what is in it. The count is
    // filled in ONCE, before anything reads the type — the frame pre-scan, the
    // layout and the element stride all ask, and a sizeless spelling answers
    // zero to every one of them.
    void sizeArrayFromInitialiser(Node* n)
        {
        if (n.kidCount() == (u32)0 || n.op() == 0)
            return;
        String* t = n.op();
        if (t.byteLength() < (u32)2)
            return;
        if (t.byteAt(t.byteLength() - (u32)1) != (u8)']' || t.byteAt(t.byteLength() - (u32)2) != (u8)'[')
            return;
        Node* ini = n.kid((u32)0);
        u32 count = (u32)0;
        if (ini.kind() == (u16)nkBlock)
            count = ini.kidCount();
        else if (ini.kind() == (u16)nkRange)
            count = expandRange(ini, t).kidCount();
        else
            return;
        String* sized = t.substringBytes((u32)0, t.byteLength() - (u32)1);
        sized.appendFormat("%lu]", count);
        n.setOp(sized);
        }

    void registerLocalTypes(Node* n)
        {
        if (n == 0)
            return;
        u16 k = n.kind();
        if (k == (u16)nkVariableDecl)
            sizeArrayFromInitialiser(n);
        if (k == (u16)nkStructDecl)
            {
            _structs.set((Hashable*)n.name(), (Object*)n);
            return;
            }
        if (k == (u16)nkTypedefDecl)
            {
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                if (n.kid(i).kind() == (u16)nkStructDecl)
                    _structs.set((Hashable*)n.name(), (Object*)n.kid(i));
            return;
            }
        for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
            registerLocalTypes(n.kid(i));
        }

    // The `secret:` parameters of the declaration about to be lowered
    // (#1605): pinned by the pre-scan, wiped at every exit from its first
    // scope. As the reference.
    void collectSecretParams(Node* decl)
        {
        _secretParams = new Array();
        for (u32 i = (u32)0; i < decl.kidCount(); i = i + (u32)1)
            {
            Node* p = decl.kid(i);
            if (p.kind() != (u16)nkParam || !p.hasSrc((u32)SRC_SECRET) || p.name() == (String*)0 || p.op() == (String*)0)
                continue;
            Array* e = new Array();
            e.add((Object*)p.name());
            e.add((Object*)p.op());
            _secretParams.add((Object*)e);
            }
        }

    void noteSecretParams(void)
        {
        for (u32 i = (u32)0; i < _secretParams.count(); i = i + (u32)1)
            {
            Array* e = (Array*)_secretParams.get(i);
            noteSecret((String*)e.get(0), (String*)e.get(1));
            }
        _secretParams = new Array();
        }

    void preScanPinned(Node* body)
        {
        _ampTaken = new NameList();
        _ampWhole = new NameList();
        _promoted = new NameList();
        _assignedNames = new NameList();
        _vaCursors = new NameList();
        _asmNamed = new NameList();

        // A struct declared INSIDE the function names a shape the pre-scan has
        // to know about before it can decide which locals are aggregates —
        // and the statement that declares it has not been lowered yet.
        registerLocalTypes(body);

        Array* addressed = new Array();
        collectAddressTaken(body, addressed);
        // Secret parameters (#1605) get their own slot as `&`-taken ones do.
        for (u32 si = (u32)0; si < _secretParams.count(); si = si + (u32)1)
            {
            String* sn = (String*)((Array*)_secretParams.get(si)).get(0);
            addUnique(addressed, sn);
            _ampTaken.add(sn);
            }
        // Function-local statics live in a module global, not a frame slot, so
        // they must not be pinned even when address-taken (bug 174).
        Array* staticNames = new Array();
        collectStaticLocalNames(body, staticNames);
        // Only a name declared nowhere but as statics is left out by NAME: one
        // that is also an ordinary local in another block keeps that local's
        // slot, and the static declaration itself is skipped where slots are
        // collected (#1604). Dropping the name lost the local's storage.
        Array* plainNames = new Array();
        collectNonStaticLocalNames(body, plainNames);
        NameList* plainSet = NameList.of(plainNames);
        Array* staticOnly = new Array();
        for (u32 i = (u32)0; i < staticNames.count(); i = i + (u32)1)
            if (!plainSet.has((String*)staticNames.get(i)))
                staticOnly.add(staticNames.get(i));
        NameList* staticSet = NameList.of(staticOnly);
        // A function with a goto pins ALL its locals (so a jump is a plain
        // branch, no SSA value reconstruction across the edge). Reject the cases
        // the pinned model cannot yet tear down on a jump.
        if (astContainsGoto(body))
            {
            String* why = gotoUnsupportedReason(body);
            if (why != 0)
                {
                String* msg = String.withCString("goto in a function with ");
                msg.append(why);
                msg.appendCString(" is not supported (goto is a C-porting aid)");
                giveUp(msg);
                return;
                }
            collectAllLocalNames(body, addressed);
            collectLabelDepths(body, (u32)1);
            }
        // -g: every local and parameter lives in its own frame slot for the
        // whole function, as at -O0 in C, so a debugger can read it at any line
        // (an SSA value has no single home: each assignment is a new value).
        // Parameters go through the `&`-taken path, which copies each into its
        // slot once.
        //
        // Only these are pinned this way: scalars and pointers to scalars,
        // declared once in the function and not shadowing a parameter. A name
        // declared again in an inner scope would share the outer one's slot, a
        // pinned class reference is retained and released differently from an
        // SSA one, and structs and arrays already have slots of their own shape.
        //
        // A par block's kernel is left as it is without -g: the independence
        // check and the GPU version read its loop counter and indices as SSA
        // values, so with every local in a slot a block whose items depend on
        // each other was let through and ran wrong, and every block ran on the
        // CPU only (#708).
        if (_debugInfo && _dbgPin && _fn.parKernel() == (u8)PARK_NONE)
            {
            Array* all = new Array();
            collectDbgLocalNames(body, all);
            Map* decls = new Map();
            collectDbgDeclTypes(body, NameList.of(all), decls);
            for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
                {
                String* nm = (String*)all.get(i);
                Array* dl = (Array*)decls.get((Hashable*)nm);
                if (dl != (Array*)0 && dl.count() == (u32)1 && _locals.get((Hashable*)nm) == (Object*)0 && dbgPlainType((String*)dl.get((u32)0)))
                    addUnique(addressed, nm);
                }
            Array* pks = _locals.allKeys();
            for (u32 i = (u32)0; i < pks.count(); i = i + (u32)1)
                {
                String* pn = (String*)pks.get(i);
                String* pt = ((IRValue*)_locals.get((Hashable*)pn)).ty();
                bool scalarParam = pt != (String*)0 && !isAggIr(pt) && !isPtrIr(pt);
                if (!isName(pn, "self") && scalarParam && !hasName(all, pn))
                    {
                    addUnique(addressed, pn);
                    _ampTaken.add(pn);
                    }
                }
            }

        // Value-typed aggregates are pinned whether or not anything takes
        // their address. The array ones are recorded separately: a bare name
        // decays to a pointer, where a struct's does not.
        Array* aggNames = new Array();
        Map* aggTypes = new Map();
        collectAggregateLocals(body, aggNames, aggTypes);
        // A stack instance whose address is taken (`&y`) lives on the heap
        // instead (#604): its slot holds a strong reference.
        for (u32 i = (u32)0; i < aggNames.count(); i = i + (u32)1)
            {
            String* nm = (String*)aggNames.get(i);
            if (_valueClass.get((Hashable*)nm) != 0 && _ampWhole.has(nm))
                _promoted.add(nm);
            }
        for (u32 i = (u32)0; i < aggNames.count(); i = i + (u32)1)
            {
            String* nm = (String*)aggNames.get(i);
            if (staticSet.has(nm))
                continue; // static: global-backed (bug 174)
            addUnique(addressed, nm);
            String* ty = (String*)aggTypes.get((Hashable*)nm);
            if (isArrayLike(ty))
                _arrayElem.set((Hashable*)nm, (Object*)elementOf(ty));
            }
        for (u32 i = (u32)0; i < _vaCursors.count(); i = i + (u32)1)
            addUnique(addressed, _vaCursors.get(i));
        if (addressed.count() == (u32)0)
            return;

        // Each name's DECLARED type, recovered by walking the body. The
        // aggregate walk already carries an authoritative one, so it wins.
        Map* typesByName = new Map();
        _pinDeclTys = new Map();
        _pinDeclKeys = new Map();
        _pinDeclAt = new Map();
        _declScopes = new Array();
        collectVarDeclTypes(body, NameList.of(addressed), typesByName);
        for (u32 i = (u32)0; i < aggNames.count(); i = i + (u32)1)
            {
            String* nm = (String*)aggNames.get(i);
            typesByName.set((Hashable*)nm, aggTypes.get((Hashable*)nm));
            }

        Array* sorted = sortedNames(addressed);
        u32 off = (u32)0;
        for (u32 i = (u32)0; i < sorted.count(); i = i + (u32)1)
            {
            String* name = (String*)sorted.get(i);
            if (staticSet.has(name))
                continue; // static: global-backed (bug 174)
            Object* t = typesByName.get((Hashable*)name);
            if (t == 0)
                {
                // Not a var-decl. A PARAMETER reached through `&` pins to its
                // own value — there is no new slot to allocate, and no frame
                // entry: the parameter already has storage.
                // `self` is never one of them. `&self.f` takes the FIELD's
                // address, and the receiver is already a pointer — giving it a
                // slot would make every ivar access read the slot first.
                Object* pv = isName(name, "self") ? (Object*)0
                                                  : _locals.get((Hashable*)name);
                // A scalar/pointer parameter whose address is `&`-taken gets its
                // OWN frame slot, initialised from the incoming param value at
                // entry — exactly as `T j = j0; &j` does. Aliasing AddrOf to the
                // param value itself is wrong once the function is inlined: the
                // callee's `AddrOf param; Store` mutates the caller's argument SSA
                // value, corrupting a shared argument such as a constant that also
                // feeds later calls (bug 202). Asm-named params keep the alias
                // (they need the param's ZP address); aggregates ride their
                // prologue slot. So only `&`-taken, non-asm, non-Agg params.
                if (pv != 0 && pinOf(name) == 0 && _ampTaken.has(name) && !_asmNamed.has(name) && !isAggIr(((IRValue*)pv).ty()))
                    {
                    IRValue* v = (IRValue*)pv;
                    IRPinned* p = IRPinned.with(new IRValue(v.ty()), v.ty(), off, true);
                    dbgNamePin(p, name);
                    p.setIsParam(_debugInfo);
                    _fn.addPinned(p);
                    _pins.set((Hashable*)name, (Object*)p);
                    // The slot's AST spelling, as the aliasing path below
                    // records it: every read of the name loads THROUGH the
                    // slot, and loadThrough types the Load from this entry.
                    // Without it the load came out `Void` — which the arm64
                    // back end sized as one byte, so an i32 parameter over 255
                    // read back truncated (bug 205).
                    _pinAst.set((Hashable*)name, _localTypes.get((Hashable*)name));
                    _pinnedParamInit.set((Hashable*)name, (Object*)v); // prologue copies it in
                    off = off + irWidth(v.ty());
                    continue;
                    }
                if (pv != 0 && pinOf(name) == 0)
                    {
                    IRValue* v = (IRValue*)pv;
                    _pins.set((Hashable*)name, (Object*)IRPinned.with(v, v.ty(), (u32)0, false));
                    _pinAst.set((Hashable*)name, _localTypes.get((Hashable*)name));
                    }
                continue;
                }
            String* ast = (String*)t;
            // A value-class slot holds the INSTANCE, so it is sized by the
            // class's aggregate — `irType` would give the reference type,
            // which is a pointer and the wrong size entirely.
            Object* vco = _valueClass.get((Hashable*)name);
            // An auto-zeroing local's slot carries its two link words, so the
            // slot's TYPE is the whole [prev, next, payload] — not merely a
            // wider byte offset. The backends size a pinned slot from its
            // type and never read the offset, so reserving space by advancing
            // the offset would let the links land on a neighbour.
            if (isWeakSlot(ast))
                _weakLocals.add(name);
            // An `&`-taken local, a va cursor, and an array all escape: the
            // pointer reaches a callee, which reads and writes through it. The
            // backend has to give them storage a call cannot reuse.
            // An asm-named local keeps a fixed, directly-addressable slot:
            // the body says `STA name`, and that has to resolve to an address
            // the assembler can write down. So it is pinned but NOT marked
            // escaping — including when it is an array, which would otherwise
            // qualify on shape alone.
            // A stack instance is only ever reached through its self-pointer,
            // which is handed to every method it calls — so it escapes for the
            // same reason an `&`-taken local does.
            // One slot per DECLARATION of the name — a name declared twice in
            // two blocks is two locals, and giving them one slot makes the
            // second's width and contents overwrite the first's.
            Array* decls = (Array*)_pinDeclTys.get((Hashable*)name);
            // An array escapes when ANY declaration of the name is one, as the
            // reference's arrayLocalNames says: _arrayElem alone lost the name
            // where a class-value declaration of it came last (xt6502), and
            // the outer array went unmarked (#1588).
            bool anyArray = _arrayElem.get((Hashable*)name) != 0;
            if (!anyArray && decls != (Array*)0)
                for (u32 q = (u32)0; q < decls.count(); q = q + (u32)1)
                    if (isArrayLike(stripQual((String*)decls.get(q))))
                        anyArray = true;
            bool escBase = _ampTaken.has(name) || _vaCursors.has(name) || (anyArray && !_asmNamed.has(name));
            bool esc = escBase || _valueClass.get((Hashable*)name) != 0;

            // An ARRAY or struct keeps the aggregate walk's spelling and one
            // slot; everything else gets one per declared TYPE, value-class
            // instances included — `BumpedPoint a` and `Point a` in two blocks
            // are two locals of two shapes.
            //
            // …unless the name is ALSO declared at another type. `u8 m[32]` in
            // one block and `u32 m` in a sibling collapsed onto the array's one
            // slot, and since _arrayElem is keyed by NAME the scalar's every
            // bare-name read then decayed to the array's ADDRESS: `tbl[m]`
            // lowered as `tbl[&m]`, no diagnostic, SIGBUS at run time. A name
            // declared at one type only still has one entry here, so the
            // aggregate walk keeps speaking for it exactly as before.
            // A value-class instance keeps the opt-out whatever it is declared
            // as: its slot is sized by the class's own aggregate, which the
            // per-declaration loop below does not reproduce.
            // A value-class instance now takes the per-declaration loop too
            // when the name has other declarations: an `i32 x[2]` and a `V x`
            // are two slots of two shapes, and one slot for both left the
            // array without storage (#1588).
            bool oneSlot = hasName(aggNames, name) && (decls == (Array*)0 || decls.count() <= (u32)1);
            // The aggregate walk's own type, only where its one slot takes it:
            // made before the declarations' own, it put the LAST declaration's
            // array layout first in the module where the reference makes them
            // in declaration order.
            String* irTy = (String*)0;
            if (oneSlot || decls == 0)
                {
                irTy = vco != 0 ? (_promoted.has(name) ? ((ClassInfo*)vco).selfPtr() : ((ClassInfo*)vco).agg()) : irType(ast);
                if (_failed)
                    return;
                if (isWeakSlot(ast))
                    irTy = weakSlotAgg(irTy);
                }
            u32 count = (decls == 0 || oneSlot) ? (u32)1 : decls.count();
            if (count == (u32)0)
                count = (u32)1;
            Array* mine = new Array();
            for (u32 d = (u32)0; d < count; d = d + (u32)1)
                {
                // The AGGREGATE walk's spelling is authoritative for the
                // names it covers; everywhere else each declaration brings
                // its own, and the last one does not speak for the first.
                bool aggWins = oneSlot || decls == 0;
                String* dAst = aggWins ? ast : (String*)decls.get(d);
                String* dIr = irTy;
                // Per declaration, only an instance escapes for being one: a
                // scalar declared beside it under the same name does not (#1588).
                bool dEsc = esc;
                if (!aggWins || d > (u32)0)
                    {
                    // The value-class agg comes from THIS declaration's type,
                    // not from the name: a name declared as two different
                    // classes is two instances of two sizes.
                    // The same test as everywhere else that asks "is this an
                    // instance": a tensor value is one, a pointer is not.
                    ClassInfo* dci = vco == 0 ? (ClassInfo*)0 : valueClassOf(dAst);
                    dIr = dci != 0 ? (_promoted.has(name) ? dci.selfPtr() : dci.agg()) : irType(dAst);
                    dEsc = escBase || dci != 0;
                    if (_failed)
                        return;
                    if (isWeakSlot(dAst))
                        dIr = weakSlotAgg(dIr);
                    }
                // A va cursor holds a pointer to the next argument in its
                // caller's pack area, whatever the name was declared as (#1315):
                // a byte offset capped the tail at 255 bytes.
                if (_vaCursors.has(name))
                    dIr = ptrTo(String.withCString("U8"));
                IRPinned* p = IRPinned.with(new IRValue(dIr), dIr, off, dEsc);
                dbgNamePin(p, name);
                _fn.addPinned(p);
                mine.add((Object*)p);
                if (d == (u32)0)
                    {
                    _pins.set((Hashable*)name, (Object*)p);
                    _pinAst.set((Hashable*)name, (Object*)dAst);
                    }
                off = off + irWidth(dIr);
                }
            _pinSeq.set((Hashable*)name, (Object*)mine);
            }
        _fn.setPinnedSize(off);
        }

    // -g: a slot that holds a program variable carries its name for the debug
    // information. Compiler temporaries have names a program cannot spell
    // (one of `$.%#@` or a space), and are left out.
    void dbgNamePin(IRPinned* p, String* name)
        {
        if (!_debugInfo || name == (String*)0 || name.byteLength() == (u32)0)
            return;
        for (u32 i = (u32)0; i < name.byteLength(); i = i + (u32)1)
            {
            u8 c = name.byteAt(i);
            if (c == (u8)'$' || c == (u8)'.' || c == (u8)'%' || c == (u8)'#' || c == (u8)'@' || c == (u8)' ')
                return;
            }
        p.setSrcName(name);
        }

    // -g: a bool, integer, enum or floating type, or a pointer to one.
    bool dbgScalarSpelling(String* t)
        {
        return Types.isInteger(t) || Types.isFloating(t) || Types.isEnumName(t);
        }

    bool dbgPlainType(String* ty)
        {
        if (ty == (String*)0)
            return false;
        // `raw:u8*` is a pointer to u8: a qualifier does not change the shape.
        String* t = stripQual(ty);
        if (dbgScalarSpelling(t))
            return true;
        if (t.byteLength() > (u32)0 && t.byteAt(t.byteLength() - (u32)1) == (u8)'*')
            return dbgScalarSpelling(pointeeOf(t));
        return false;
        }

    // -g: every local var-decl name, walking exactly the statements the
    // reference's collectAllLocalNamesIn: walks — blocks, both arms of an
    // `if`, loop bodies, a `for`'s init clause, a for-in BODY (not its loop
    // variable) and switch case bodies.
    void collectDbgLocalNames(Node* n, Array* out)
        {
        if (n == 0)
            return;
        u16 k = n.kind();
        if (k == (u16)nkVariableDecl)
            {
            if (n.name() != 0)
                addUnique(out, n.name());
            return;
            }
        if (k == (u16)nkForIn)
            {
            for (u32 i = (u32)2; i < n.kidCount(); i = i + (u32)1)
                collectDbgLocalNames(n.kid(i), out);
            return;
            }
        if (k == (u16)nkBlock || k == (u16)nkIf || k == (u16)nkWhile || k == (u16)nkForCStyle || k == (u16)nkMarkerInit || k == (u16)nkSwitch || k == (u16)nkCase)
            {
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                collectDbgLocalNames(n.kid(i), out);
            }
        }

    // -g: EVERY declaration's type per name (collectVarDeclTypes keeps only
    // the distinct ones), over the same statements it walks.
    void collectDbgDeclTypes(Node* n, NameList* names, Map* out)
        {
        if (n == 0)
            return;
        u16 k = n.kind();
        if (k == (u16)nkVariableDecl)
            {
            if (n.name() != 0 && n.op() != 0 && names.has(n.name()))
                {
                Object* seq = out.get((Hashable*)n.name());
                if (seq == 0)
                    {
                    seq = (Object*)new Array();
                    out.set((Hashable*)n.name(), seq);
                    }
                ((Array*)seq).add((Object*)n.op());
                }
            return;
            }
        // A tuple's declared targets, as the reference's
        // collectVarDeclTypeListsIn: walks them.
        if (k == (u16)nkTupleAssign)
            {
            for (u32 i = (u32)0; i + (u32)1 < n.kidCount(); i = i + (u32)1)
                collectDbgDeclTypes(n.kid(i), names, out);
            return;
            }
        // The nested bodies too, as the reference's walk takes them: a for-in's
        // body holds the declaration a boxed element is unboxed into.
        if (k == (u16)nkBlock || k == (u16)nkIf || k == (u16)nkWhile || k == (u16)nkForCStyle || k == (u16)nkMarkerInit
            || preScanNested(k))
            {
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                collectDbgDeclTypes(n.kid(i), names, out);
            }
        }

    // Identifiers in one asm line. A comment runs to end of line and its words
    // are prose, not names — `; Clear numCols bytes` must not pin a local.
    void collectAsmIdentifiers(String* line, Array* out)
        {
        if (line == 0)
            return;
        u32 i = (u32)0;
        while (i < line.byteLength())
            {
            u8 c = line.byteAt(i);
            if (c == (u8)';')
                return;
            if (isIdentStart(c))
                {
                u32 start = i;
                while (i < line.byteLength() && isIdentChar(line.byteAt(i)))
                    i = i + (u32)1;
                addUnique(out, line.substringBytes(start, i - start));
                }
            else
                {
                i = i + (u32)1;
                }
            }
        }

    bool isIdentStart(u8 c)
        {
        return (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z') || c == (u8)'_';
        }

    bool isIdentChar(u8 c)
        {
        return isIdentStart(c) || (c >= (u8)'0' && c <= (u8)'9');
        }

    bool hasName(Array* a, String* name)
        {
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if (((String*)a.get(i)).equals(name))
                return true;
        return false;
        }

    // Every name an `&` is applied to, plus the va cursors, collected in one
    // walk. `&a.b.c` pins `a`: the address is INTO a's storage. `&p->x` pins
    // nothing — p is a pointer whose value is used directly.
    //
    // The walk deliberately mirrors the original's, node kind for node kind —
    // including that it does not descend into a TERNARY. A rule the two
    // implementations have to agree on is a rule about which names get slots,
    // and "the original misses this one" is part of the rule.
    // The statements whose bodies the pre-scans also walk: a try and its
    // catches, a switch and its cases, a defer, a for-in over a collection
    // (a struct local in its body was "unsupported: aggregate lvalue"). Without them a local declared
    // inside one was never pinned: `&v` in a try was refused, and an array
    // there was compiled as no slot at all (a crash at its first use).
    static bool preScanNested(u16 k)
        {
        return k == (u16)nkTry || k == (u16)nkCatch || k == (u16)nkSwitch || k == (u16)nkCase || k == (u16)nkDefer
            || k == (u16)nkForIn;
        }

    void collectAddressTaken(Node* n, Array* out)
        {
        if (n == 0)
            return;
        u16 k = n.kind();
        // An inline-asm body that names an xtc local needs that local to HAVE
        // an address — `STA scrMode` has to resolve to something, and an
        // unpinned SSA value is not something. Every identifier in the body is
        // collected; the pin loop keeps whichever are real locals.
        if (k == (u16)nkAsmBlock)
            {
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                {
                collectAsmIdentifiers(n.kid(i).name(), out);
                Array* named = new Array();
                collectAsmIdentifiers(n.kid(i).name(), named);
                for (u32 j = (u32)0; j < named.count(); j = j + (u32)1)
                    _asmNamed.add((String*)named.get(j));
                }
            return;
            }
        if (k == (u16)nkUnary && isName(n.op(), "&") && n.kidCount() > (u32)0 && n.kid((u32)0).bound() == 0)
            {
            // `&obj.method` does NOT take obj's address: the receiver is read
            // BY VALUE into the pair's recv word. Pinning it here would be
            // actively harmful — an address-taken local is excluded from the
            // strong set, so the receiver's scope-exit release would vanish
            // and the object would leak.
            Node* cur = n.kid((u32)0);
            while (cur != 0 && cur.kind() == (u16)nkMember)
                {
                if (cur.hasFlag((u32)NF_ARROW))
                    {
                    cur = (Node*)0;
                    break;
                    }
                cur = cur.kid((u32)0);
                }
            if (cur != 0 && cur.kind() == (u16)nkIdent)
                {
                addUnique(out, cur.name());
                _ampTaken.add(cur.name());
                // `&q` moves q to the heap (#604), and so does `&q.inner`
                // (#636): a pointer to an instance held inside q counts q.
                if (cur == n.kid((u32)0) || innerInstanceChain(n.kid((u32)0)))
                    _ampWhole.add(cur.name());
                }
            }
        // A plain `name = …` whose slot is a class pointer. A PARAMETER that
        // is assigned has to become a strong slot (private:docs/bugs/064), and that is
        // decided before the body is lowered — this walk is already the one
        // pre-pass over the body, so it is collected here rather than in a
        // second traversal to drift against.
        if (k == (u16)nkAssign && n.kidCount() > (u32)0 && n.kid((u32)0).kind() == (u16)nkIdent
            && (isClassPointer(n.kid((u32)0).ty()) || namesRegisteredValueClass(n.kid((u32)0).ty())))
            {
            _assignedNames.add(n.kid((u32)0).name());
            }
        if (k == (u16)nkCall && n.sym() != 0 && n.sym().hasPrefix(String.withCString("__intrinsic_va_")) && n.kidCount() > (u32)0 && n.kid((u32)0).kind() == (u16)nkIdent)
            {
            _vaCursors.add(n.kid((u32)0).name());
            }
        // `secret:` (#1605): the variable lives in its frame slot, so the
        // wipe at its scope's exits clears its only home, and its address
        // reaches Memory.wipe as an `&` would. As the reference.
        if (k == (u16)nkVariableDecl && n.hasSrc((u32)SRC_SECRET) && n.name() != (String*)0
            && !n.hasFlag((u32)NF_GLOBAL) && !n.hasFlag((u32)NF_STATIC))
            {
            addUnique(out, n.name());
            _ampTaken.add(n.name());
            }
        if (preScanNested(k) || k == (u16)nkBlock || k == (u16)nkIf || k == (u16)nkWhile || k == (u16)nkForCStyle || k == (u16)nkReturn || k == (u16)nkExprStatement || k == (u16)nkVariableDecl || k == (u16)nkUnary || k == (u16)nkPostfix || k == (u16)nkBinary || k == (u16)nkAssign || k == (u16)nkCall || k == (u16)nkMethodCall || k == (u16)nkSubscript || k == (u16)nkMember || k == (u16)nkCast || k == (u16)nkTernary || k == (u16)nkMarkerInit || k == (u16)nkMarkerCond || k == (u16)nkMarkerStep)
            {
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                collectAddressTaken(n.kid(i), out);
            }
        }

    // Value-typed struct and array locals. The traversal is the original's:
    // blocks, both arms of an `if`, a loop body, a `for`'s init clause — and
    // nothing else, because a declaration cannot appear anywhere else.
    // Does this initialiser hand the name a value that needs no frame slot?
    // `new T` gives a heap pointer, and a method called on a value instance
    // returns in registers.
    bool bindsWithoutSlot(Node* ini)
        {
        if (ini.kind() == (u16)nkNew)
            return true;
        if (ini.kind() != (u16)nkMethodCall || ini.kidCount() == (u32)0)
            return false;
        // A STATIC method's receiver is the class's name, not an instance: its
        // result is a new instance and needs a slot, as a function's does.
        // Taken for a stack instance's method, `V g = V.make(); return g;`
        // returned the address of g, already torn down (#754).
        Node* rv = ini.kid((u32)0);
        if (rv.kind() == (u16)nkIdent && rv.name() != 0 && classFor(rv.name()) != 0)
            return false;
        String* rt = rv.ty();
        return rt != 0 && !Types.isPointer(rt) && classFor(stripQual(rt)) != 0;
        }

    void collectAggregateLocals(Node* n, Array* names, Map* types)
        {
        if (n == 0)
            return;
        u16 k = n.kind();
        if (k == (u16)nkVariableDecl)
            {
            String* ty = n.op();
            if (n.name() == 0 || ty == 0)
                return;
            // A static local is a global, not a frame variable (#1604).
            if (n.hasFlag((u32)NF_STATIC) && !n.hasFlag((u32)NF_GLOBAL))
                return;
            if ((isArrayLike(ty) || structDeclFor(ty) != 0) && !Types.isPointer(ty))
                {
                addUnique(names, n.name());
                types.set((Hashable*)n.name(), (Object*)ty);
                // A struct that EMBEDS a class reference owns it: the fields
                // are nulled at the declaration so the first assignment's
                // release-of-old reads null rather than frame litter, and
                // released at scope exit because nothing else will.
                // An ARRAY of class pointers owns every element: each slot is
                // nulled at the declaration so the first assignment's
                // release-of-old reads null rather than frame litter, and each
                // is released at scope exit because nothing else will.
                if (isArrayLike(ty) && isClassPointer(elementOf(ty)))
                    _strongArray.set((Hashable*)n.name(), (Object*)ty);
                // …and an array of AUTO-ZEROING slots owns nothing, but every
                // element is on a chain and every entry has to come out.
                if (isArrayLike(ty) && isWeakSlot(elementOf(ty)))
                    _weakArray.set((Hashable*)n.name(), (Object*)ty);
                if (structHasClassField(ty))
                    _strongStruct.set((Hashable*)n.name(), (Object*)ty);
                // …and an ARRAY of such structs owns one set per element.
                else if (isArrayLike(ty) && structHasClassField(elementOf(ty)))
                    _strongStruct.set((Hashable*)n.name(), (Object*)ty);
                return;
                }
            // An AUTO-ZEROING local must be pinned even though a pointer
            // would live happily in an SSA value: the runtime zeroes the
            // slot's MEMORY when the referent dies, and an SSA copy would
            // never see that — the guard would still read the stale pointer.
            // Pinning is what makes the auto-zeroing observable.
            if (isWeakSlot(ty))
                {
                addUnique(names, n.name());
                types.set((Hashable*)n.name(), (Object*)ty);
                return;
                }
            // A sized SCALAR whose byte-list has a runtime entry needs
            // addressable storage too — there is no single Const to bind, so
            // the value is assembled a byte at a time into the slot. An
            // all-constant list stays unpinned and costs no IR at all.
            if (byteListStorable(ty) && n.kidCount() > (u32)0 && n.kid((u32)0).kind() == (u16)nkBlock && !byteListAllConstant(n.kid((u32)0)))
                {
                addUnique(names, n.name());
                types.set((Hashable*)n.name(), (Object*)ty);
                return;
                }
            // A STACK class instance — `Counter c;` with no `new`. The
            // instance memory IS the frame slot, so the slot is sized by the
            // class's own layout and not by a pointer, and the name evaluates
            // to its ADDRESS everywhere.
            // A STACK class instance. `Gadget g(42)` passes constructor
            // arguments and lives in the frame; `Point c = h.clone()` takes a
            // copy OUT of a heap object, which is an indirect byte copy into a
            // slot. `new` makes the name a heap pointer instead, and a value
            // returned by a STACK instance's method comes back in registers
            // and binds directly — neither needs storage of its own.
            // …and one whose address is taken moves to the heap (#604): its
            // slot holds the reference, whatever the initialiser.
            // …and one assigned whole later (`y = make()`, `y = other`): the
            // assignment copies into its slot, tearing down what it held.
            // Bound to a call's result slot instead, the name was rebound to
            // the new value's slot, which the statement's end tore down while
            // the name still used it, and the first value leaked; bound to
            // another instance, a write through it changed that one (#916).
            if (classFor(ty) != 0 && !Types.isPointer(ty) && (n.kidCount() == (u32)0 || !bindsWithoutSlot(n.kid((u32)0))
                                                              || (_ampWhole.has(n.name()) && n.kid((u32)0).kind() != (u16)nkNew)
                                                              || (_assignedNames.has(n.name()) && n.kid((u32)0).kind() != (u16)nkNew)))
                {
                addUnique(names, n.name());
                types.set((Hashable*)n.name(), (Object*)ty);
                _valueClass.set((Hashable*)n.name(), (Object*)classFor(ty));
                }
            return;
            }
        // …and the bodies nested in a try (its catches), a switch (its
        // cases) and a defer: a local declared there needs its slot as much
        // as one in a loop does (& of one inside a try was refused, and an
        // array there was not given a slot at all).
        if (k == (u16)nkBlock || k == (u16)nkIf || k == (u16)nkWhile || k == (u16)nkForCStyle || k == (u16)nkMarkerInit
            || preScanNested(k))
            {
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                collectAggregateLocals(n.kid(i), names, types);
            }
        }

    void collectVarDeclTypes(Node* n, NameList* names, Map* out)
        {
        if (n == 0)
            return;
        u16 k = n.kind();
        if (k == (u16)nkVariableDecl)
            {
            // A static local is a global, not a frame variable (#1604).
            if (n.hasFlag((u32)NF_STATIC) && !n.hasFlag((u32)NF_GLOBAL))
                return;
            if (n.name() != 0 && n.op() != 0 && names.has(n.name()))
                {
                out.set((Hashable*)n.name(), (Object*)n.op());
                // …and EVERY declaration of the name, in order. Two blocks can
                // each declare a `c`, and they are two different locals with
                // two slots — the name alone cannot tell them apart.
                Object* seq = _pinDeclTys.get((Hashable*)n.name());
                if (seq == 0)
                    {
                    seq = (Object*)new Array();
                    _pinDeclTys.set((Hashable*)n.name(), seq);
                    }
                // …but only when the TYPE differs from what the name already
                // has. Two `u16 i` in sibling blocks are one slot — they can
                // never be live at once and the storage is the same shape.
                // A `u8 c` and a `u32 c` are not: one slot cannot be both
                // widths, and the narrower one's neighbour would be
                // overwritten.
                // …and not when one is NESTED inside the other: an inner
                // `i32 x[2]` inside an outer one is live at the same time, and
                // sharing the slot made the inner's writes the outer's (#1588).
                // The key is the type and the shadow depth, the number of open
                // enclosing blocks that already declare the name.
                Array* all = (Array*)seq;
                Object* kseq = _pinDeclKeys.get((Hashable*)n.name());
                if (kseq == 0)
                    {
                    kseq = (Object*)new Array();
                    _pinDeclKeys.set((Hashable*)n.name(), kseq);
                    }
                Array* keys = (Array*)kseq;
                u32 depth = (u32)0;
                for (u32 q = (u32)0; q + (u32)1 < _declScopes.count(); q = q + (u32)1)
                    if (((NameList*)_declScopes.get(q)).has(n.name()))
                        depth = depth + (u32)1;
                if (_declScopes.count() > (u32)0)
                    ((NameList*)_declScopes.get(_declScopes.count() - (u32)1)).add(n.name());
                String* key = String.withString(n.op());
                if (depth > (u32)0)
                    key.appendFormat("#%u", depth);
                _pinDeclAt.set((Hashable*)declPosKey(n), (Object*)key);
                bool seen = false;
                for (u32 q = (u32)0; q < keys.count(); q = q + (u32)1)
                    if (((String*)keys.get(q)).equals(key))
                        seen = true;
                if (!seen)
                    {
                    all.add((Object*)n.op());
                    keys.add((Object*)key);
                    }
                }
            return;
            }
        // `(T a, U b) = f();` declares its targets as locals of the block.
        if (k == (u16)nkTupleAssign)
            {
            for (u32 i = (u32)0; i + (u32)1 < n.kidCount(); i = i + (u32)1)
                collectVarDeclTypes(n.kid(i), names, out);
            return;
            }
        if (k == (u16)nkBlock || k == (u16)nkIf || k == (u16)nkWhile || k == (u16)nkForCStyle || k == (u16)nkMarkerInit
            || preScanNested(k))
            {
            // A block and a for loop each open a scope (#1588).
            bool scope = k == (u16)nkBlock || k == (u16)nkForCStyle;
            if (scope)
                _declScopes.add((Object*)new NameList());
            for (u32 i = (u32)0; i < n.kidCount(); i = i + (u32)1)
                collectVarDeclTypes(n.kid(i), names, out);
            if (scope)
                _declScopes.removeLast();
            }
        }

    // A declaration's place, which names it among the declarations of its
    // name (#1588).
    static String* declPosKey(Node* n)
        {
        String* k = String.withString(n.name());
        k.appendFormat("@%u:%u:%u", n.fileId(), n.line(), n.col());
        return k;
        }

    // Does a string literal read `file:line:col` (a bounds check's site)? The
    // bytes are Number@ each, as IRSymbol keeps them.
    static bool isCheckSite(Array* b)
        {
        if (b == (Array*)0)
            return false;
        u32 n = b.count();
        // Drop a trailing NUL.
        if (n > (u32)0 && ((Number*)b.get(n - (u32)1)).asU32() == (u32)0)
            n = n - (u32)1;
        // From the end: digits, ':', digits, ':', then at least one byte.
        u32 i = n;
        for (u32 part = (u32)0; part < (u32)2; part = part + (u32)1)
            {
            u32 digits = (u32)0;
            while (i > (u32)0)
                {
                u32 c = ((Number*)b.get(i - (u32)1)).asU32();
                if (c < (u32)48 || c > (u32)57)
                    break;
                i = i - (u32)1;
                digits = digits + (u32)1;
                }
            if (digits == (u32)0 || i == (u32)0 || ((Number*)b.get(i - (u32)1)).asU32() != (u32)58)
                return false;
            i = i - (u32)1;
            }
        if (i == (u32)0)
            return false;
        // The reference's `^.+` does not cross a newline.
        for (u32 j = (u32)0; j < i; j = j + (u32)1)
            if (((Number*)b.get(j)).asU32() == (u32)10)
                return false;
        return true;
        }
    void setParMetal(bool b) { _parMetal = b; }
    void setParPTX(bool b) { _parPTX = b; }

    String* ptxS(string c) { return String.withCString(c); }

    // Is a call to this callee one of the maths a GPU has built in? Only when
    // it is spelled as one: Math's methods, the _xm_ helpers, or a C maths
    // library name. As the reference (XTIRParIsMathCallee).
    bool parIsMathCallee(String* callee)
        {
        if (callee.hasPrefix(ptxS("Math$")) || callee.hasPrefix(ptxS("_xm_")))
            return true;
        String* c = callee;
        return c.equals(ptxS("sqrt")) || c.equals(ptxS("sqrtf")) || c.equals(ptxS("sin")) || c.equals(ptxS("sinf"))
            || c.equals(ptxS("cos")) || c.equals(ptxS("cosf")) || c.equals(ptxS("exp")) || c.equals(ptxS("expf"))
            || c.equals(ptxS("log")) || c.equals(ptxS("logf")) || c.equals(ptxS("pow")) || c.equals(ptxS("powf"))
            || c.equals(ptxS("floor")) || c.equals(ptxS("floorf")) || c.equals(ptxS("fma")) || c.equals(ptxS("fmaf"))
            || c.equals(ptxS("fabs")) || c.equals(ptxS("fabsf")) || c.equals(ptxS("abs"));
        }

    // The callee's maths name, as mslIntrinsic reads it: Math$ and _xm_ off,
    // an overload's __ tail off, a trailing f off.
    String* ptxMathName(String* callee)
        {
        // A function of the program spelled like a maths name is the
        // program's (#336: a kernel called Metal's max in its place).
        if (!parIsMathCallee(callee))
            return ptxS("");
        String* m = callee;
        if (m.hasPrefix(ptxS("Math$"))) m = m.substringBytes((u32)5, m.byteLength() - (u32)5);
        String* cut = ptxS("");
        for (u32 i = (u32)0; i < m.byteLength(); i = i + (u32)1)
            {
            if (m.byteAt(i) == (u8)'_' && i + (u32)1 < m.byteLength() && m.byteAt(i + (u32)1) == (u8)'_') break;
            cut.appendByte(m.byteAt(i));
            }
        m = cut;
        if (m.hasPrefix(ptxS("_xm_"))) m = m.substringBytes((u32)4, m.byteLength() - (u32)4);
        if (m.hasSuffix(ptxS("f")) && m.byteLength() > (u32)3) m = m.substringBytes((u32)0, m.byteLength() - (u32)1);
        return m;
        }
    void setParSPIRV(bool b) { _parSPIRV = b; }
    void setParWGSL(bool b) { _parWGSL = b; }

    void lowerClass(Node* cls)
        {
        ClassInfo* info = classFor(cls.name());
        if (info == 0)
            return;
        for (u32 i = (u32)0; i < cls.kidCount(); i = i + (u32)1)
            {
            Node* m = cls.kid(i);
            if (m.kind() != (u16)nkMethodDecl || methodBody(m) == 0)
                continue;
            lowerMethod(info, cls, m);
            if (_failed)
                return;
            }
        if (_synthDealloc.has(cls.name()))
            emitSynthDeallocBody(info, cls);
        }

    String* signatureOf(Node* d)
        {
        return signatureWithPack(d, packedVa(d));
        }

    String* signatureWithPack(Node* d, bool pack)
        {
        // The RETURN type is resolved BEFORE the parameters, and the order is
        // load-bearing: resolving a type is what REGISTERS its layout, so it
        // decides the layout table's NUMBERING. Params-first put `_Bigint` at
        // index 10 where the original has it at 1, and every `Agg(N)` after it
        // shifted — 720 differing lines in the arm9 libc interface from this one
        // line. The IR was self-consistent either way, which is why it only
        // showed up as a byte-identity failure.
        String* ret = irReturnOf(d);
        bool cp = cPackFn(d);
        if (cp && Types.isCPack(stripQual(returnOf(d))))
            ret = _cPackCarrier;
        String* s = String.withCString("(");
        u32 n = (u32)0;
        for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
            {
            Node* p = d.kid(i);
            if (p.kind() != (u16)nkParam)
                continue;
            if (n > (u32)0)
                s.appendCString(", ");
            s.append(cp ? cPackIrType(p.op()) : irType(p.op()));
            n = n + (u32)1;
            }
        if (pack)
            {
            if (n > (u32)0)
                s.appendCString(", ");
            s.append(ptrTo(String.withCString("U8")));
            }
        s.appendCString(") -> ");
        s.append(ret);
        return s;
        }

    // A function that returns SEVERAL values returns ONE aggregate: the
    // caller cannot be handed two results, so the pair is packed and taken
    // apart at the call site. The layout is created once, when the symbol is
    // registered, and remembered — building it a second time for the body
    // would leave an identical spare layout behind and renumber every one
    // after it.
    String* irReturnOf(Node* d)
        {
        return irReturnOfKey(d, d.sym() == 0 ? d.name() : d.sym());
        }

    // A method's tuple is keyed by its symbol (`T$m`), a function's by its
    // own name: a method and a function of the same name are two tuples.
    String* irReturnOfKey(Node* d, String* key)
        {
        if (!isMultiReturn(d.op()))
            {
            if (returnsByValue(d, fnBodyOf(d)))
                return valueClassOf(returnOf(d)).agg();
            return irType(returnOf(d));
            }
        // A nil key: a new layout every time (a protocol requirement's, at
        // each call site, as the reference).
        Object* have = key != (String*)0 ? _tupleAgg.get((Hashable*)key) : (Object*)0;
        if (have != 0)
            return (String*)have;
        IRLayout* L = new IRLayout();
        u32 off = (u32)0;
        Array* parts = splitReturns(d.op());
        for (u32 i = (u32)0; i < parts.count(); i = i + (u32)1)
            {
            String* t = (String*)parts.get(i);
            // Tuple slots follow the same (capped) natural alignment rule as
            // struct fields — the tuple is a real in-memory buffer on the
            // sret path. Mirror of layoutForTupleReturnTypes:.
            u32 fa = fieldAlignFor(t);
            off = (off + fa - (u32)1) & ~(fa - (u32)1);
            L.addField(off, irType(t));
            off = off + astWidth(t);
            }
        L.setSize(off);
        String* agg = String.withCString("Agg(");
        agg.appendFormat("%ld", (i32)_m.addLayout(L));
        agg.appendCString(")");
        if (key != (String*)0)
            _tupleAgg.set((Hashable*)key, (Object*)agg);
        return agg;
        }

    bool isMultiReturn(String* t)
        {
        if (t == 0)
            return false;
        return Lower.topLevelComma(t, (u32)0) != String.notFound();
        }

    Array* splitReturns(String* t)
        {
        Array* out = new Array();
        u32 start = (u32)0;
        for (u32 i = (u32)0; i <= t.byteLength(); i = i + (u32)1)
            {
            if (i < t.byteLength() && Lower.topLevelComma(t, start) != i)
                continue;
            // LENGTH, not the end index. substringBytes(from, len) takes a
            // length; this passed the comma's index, so every part after the
            // first started correctly and ran too long. It clamps at the end
            // of the string, which is why TWO return values worked by luck —
            // the second part over-ran into nothing — and three did not:
            // `u16,u16,bool` split as "u16", "u16,boo", "bool", and the
            // middle one is not a type, so lowering gave up with
            // `unsupported: type u16,boo`. Multiple return values are a
            // documented language feature; the shipped compiler could not
            // lower more than two of them.
            out.add((Object*)t.substringBytes(start, i - start).trimmed());
            start = i + (u32)1;
            }
        return out;
        }

    // A `void main` still hands the process a status, so it returns I32 — but
    // only when it declared nothing of its own. `i16 main(void)` keeps I16.
    String* returnOf(Node* d)
        {
        String* r = firstReturn(d.op());
        if (isName(d.name(), "main") && isName(stripQual(r), "void"))
            return String.withCString("i32");
        return r;
        }

    // A METHOD is a function with a hidden first formal. What else it needs is
    // `self` bound so a bare ivar name resolves, and — when the receiver is
    // known to be heap-allocated — a retain that survives the body, because
    // the caller may drop its only reference mid-call.
    void lowerMethod(ClassInfo* info, Node* cls, Node* m)
        {
        Node* body = methodBody(m);
        beginFunction(methodSymbolName(cls, m), firstReturn(m.op()));
        if (m.hasFlag((u32)NF_CONSTTIME))
            _fn.setConstantTime(true);
        dbgFunctionStart(body);
        Object* frozen = _methodRetIr.get((Hashable*)methodSymbolName(cls, m));
        if (frozen != 0)
            _fn.setRet((String*)frozen);
        if (isMultiReturn(m.op()) && frozen != 0)
            {
            _fnRetAgg = (String*)frozen;
            _fnRetParts = splitReturns(m.op());
            }
        _fnThrows = m.hasFlag((u32)NF_THROWS);
        _cfStmt = (Node*)0;     // -fcheck-freed: no statement of this function yet
        // The run of a par block's class is the block's kernel.
        if (cls.hasFlag((u32)NF_PARBLOCK) && !m.hasFlag((u32)NF_STATIC) && m.name().equals(String.withCString("run")))
            _fn.setParKernel((u8)PARK_BLOCK);
        _curClass = info;
        _curMethodName = m.name();
        _curMethodFile = m.file();
        // A synthesised description() fills an array it sized itself: no user
        // code, and no line of the user's for a check to name (#1077).
        if (m.file() != 0 && m.file().equals(String.withCString("<synth-description>")))
            _uncheckedFn = true;
        if (!m.hasFlag((u32)NF_STATIC))
            {
            IRValue* selfV = new IRValue(info.selfPtr());
            _fn.addParam(selfV);
            _self = selfV;
            _locals.set((Hashable*)String.withCString("self"), (Object*)selfV);
            _localTypes.set((Hashable*)String.withCString("self"), (Object*)info.name());
            }
        bindParams(m, (Array*)_methodParIr.get((Hashable*)methodSymbolName(cls, m)));
        _vaPtr = (IRValue*)0;
        _vaArea = (IRPinned*)0;
        _vaAreaSize = (u32)0;
        if (packedVa(m))
            {
            _vaPtr = new IRValue(ptrTo(String.withCString("U8")));
            _fn.addParam(_vaPtr);
            }
        _mem = new IRValue(String.withCString("Mem"));
        _fn.addParam(_mem);
        collectSecretParams(m);
        preScanPinned(body);
        if (_failed)
            return;
        _blk = new IRBlock(String.withCString("bb_entry"));
        _fn.addBlock(_blk);
        pushArcScope();
        noteSecretParams();
        emitPinnedParamCopies();
        cfMarkEntry();          // -fcheck-freed (#2000): temporary slots are poisoned from here
        if (isName(m.name(), "dealloc") && !m.hasFlag((u32)NF_STATIC))
            copyShellGuard(info);
        // A STATIC method's `self` is the class's own storage block, taken
        // once at entry — which is what lets ivar access reuse the instance
        // FieldAddr machinery unchanged. It is not an object, so it is never
        // retained.
        if (m.hasFlag((u32)NF_STATIC))
            {
            Array* sops = new Array();
            sops.add((Object*)IROperand.sym(staticDataSymbol(info)));
            _self = emit(String.withCString("AddrOf"), info.selfPtr(), sops);
            _staticSelfClass = info.name();
            }
        if (m.heapRecv() && !m.stackRecv() && !m.hasFlag((u32)NF_STATIC) && _self != 0)
            {
            refOp(String.withCString("Retain"), _self);
            _retainedSelf = _self;
            }
        // A subclass `init` that does not call `super.init()` gets one
        // injected, parent-first, so the parent's ivars are valid before any
        // of the subclass's own code runs. Prepended once, here — unlike the
        // dealloc chain, which appends at every return.
        retainAssignedParams(m);
        if (m.autoSuperInit() && _self != 0)
            emitAutoSuperInit(info);
        lowerStmt(body);
        if (_failed)
            return;
        finishFunction();
        }

    // A static class's `init` runs ONCE, on its own storage block, before the
    // first static call reaches it — otherwise the body reads a zeroed block
    // and silently does nothing (Stdio never sets `canPrint`, so `printf`
    // prints nothing at all). The guard is a byte: test it, and on the way
    // through set it and run the init.
    //
    // Not for a class that is also instantiated: running an INSTANCE
    // initialiser against the class's static block is the static-class idiom,
    // but for a `new`-able class it is a category error. It once spared one
    // with no static ivar, as unobservable; OperationQueue's init registers
    // the queue in a global list, so the phantom registered the static block
    // as a queue, and on win64 the phantom Operation init crashed. Except on
    // the banked 6502 (3-byte pointers), where dropping it overflows main RAM
    // in foundation_map_insertion_order (bug 618, the packer's missing
    // margin). As the reference.
    void emitStaticInitGuard(ClassInfo* ci)
        {
        // A class that is also `new`ed gets no guard for an instance init, on
        // any target: running it on the class's static block is a phantom
        // instance (OperationQueue registered one). Tested below, once the
        // init is found.
        String* initSym = (String*)0;
        for (ClassInfo* c = ci; c != 0 && initSym == 0; c = c.parent())
            {
            String* cand = String.withString(c.name());
            cand.appendCString("$init");
            if (symbolExists(cand))
                initSym = cand;
            }
        if (initSym == 0)
            return;
        // Only an `init(void)` can run here: the guard has no arguments to give.
        // An init that takes some was called with them missing, which is
        // garbage in the argument registers on the native targets and a module
        // that fails validation on wasm32 (bug 524). An instance init(void)
        // still takes `self`; a static one takes nothing.
        IRSymbol* isym = symbolNamed(initSym);
        if (isym == 0 || sigParamCount(isym.signature()) != (isym.isStaticMethod() ? (u32)0 : (u32)1))
            return;
        // The instantiated-class rule is for an INSTANCE init. A `static void
        // init` is never one: it runs whatever else the class is, so it is
        // guarded even when sema saw a `new` of the class. That `new` may be
        // the class-name table's, which names every class its module defines
        // and is emitted in every object built with -c, in every library and
        // in a program that asks for class names (#655). As the reference.
        if (ci.decl() != 0 && ci.decl().usedByNew() && !isym.isStaticMethod())
            return;
        // Nor for a class with instance methods, its own or inherited, that
        // is never `new`ed: its init is the instance constructor, and init is
        // the static initialiser only for a class whose methods are all
        // static. A static call before any instance existed ran it on the
        // static block as self (super.init, calls to instance methods), which
        // crashed UXApplication.shared() with no application (#1505). The
        // static fields need nothing run: they are module data, zero or
        // their constant initialisers.
        // The root class's own methods (description and the like) do not
        // count: every class has them.
        if (!isym.isStaticMethod())
            for (ClassInfo* c = ci; c != 0; c = c.parent())
                if (!c.name().equals(String.withCString("Object")) && classMakesInstances(c))
                    return;

        // Single-threaded: flagVal == 0 means "not yet run". Threaded: the flag
        // is tri-state and DONE is 2, so the fast path tests `!= 2` — the same
        // load / compare / branch, one immediate different. 0 = untouched,
        // 1 = an init is in flight, 2 = complete.
        String* flagName = String.withCString("__sinit_");
        flagName.append(ci.name());
        bool safeOnce = _threadSafeStatics || (_sharedStatics != (Set*)0 && _sharedStatics.contains((Hashable*)flagName));
        i32 doneVal = safeOnce ? (i32)2 : (i32)0;

        String* u8Ptr = ptrTo(String.withCString("U8"));
        Array* fops = new Array();
        fops.add((Object*)IROperand.sym(staticInitFlag(ci)));
        IRValue* flagPtr = emit(String.withCString("AddrOf"), u8Ptr, fops);
        IRValue* flagVal = loadThrough(flagPtr, String.withCString("u8"));
        Array* zops = new Array();
        zops.add((Object*)IROperand.immI(doneVal, String.withCString("U8")));
        IRValue* zero = emit(String.withCString("Const"), String.withCString("U8"), zops);
        IRInsn* cmp = IRInsn.with(String.withCString("ICmp"));
        cmp.setRes(new IRValue(String.withCString("Bool")));
        cmp.setPred(safeOnce ? String.withCString("NE") : String.withCString("EQ"));
        cmp.add(IROperand.useVal(flagVal));
        cmp.add(IROperand.useVal(zero));
        _blk.add(cmp);

        String* prefix = blockPrefix();
        prefix.appendCString("_sinit_");
        prefix.append(ci.name());
        String* rn = String.withString(prefix);
        rn.appendCString("_run");
        String* cn = String.withString(prefix);
        cn.appendCString("_cont");
        IRBlock* runB = addBlock(rn);
        IRBlock* contB = addBlock(cn);
        IRInsn* cb = IRInsn.with(String.withCString("CondBranch"));
        cb.add(IROperand.useVal(cmp.res()));
        cb.add(IROperand.block(runB));
        cb.add(IROperand.block(contB));
        _blk.setTerm(cb);

        _blk = runB;
        // Single-threaded: set the flag BEFORE the body, so a re-entrant static
        // use of the SAME class sees zeroed state instead of recursing.
        // Threaded: _xtc_sinit_enter does the 0->1 claim atomically and answers
        // whether THIS caller must run the body — the winner gets 1, a
        // re-entrant caller on the owning thread gets 0 and sees that same
        // zeroed state, and a DIFFERENT thread blocks until 2 is published.
        if (safeOnce)
            {
            // One call, then the branch to cont — deliberately a SINGLE block.
            // _xtc_sinit_run takes the initialiser and its static block and does
            // the claim, the call and the publish itself. An earlier version
            // split it (enter -> test -> call -> done), and that cost the
            // optimisation: the guard-hoisting pass requires a run block that is
            // one block ending in Branch.
            emitSinitRun(flagPtr, initSym, staticDataSymbol(ci), ci, contB);
            return;
            }
            {
            Array* oops = new Array();
            oops.add((Object*)IROperand.immI((i32)1, String.withCString("U8")));
            storeThrough(flagPtr, emit(String.withCString("Const"), String.withCString("U8"), oops));
            }
        Array* sops = new Array();
        sops.add((Object*)IROperand.sym(staticDataSymbol(ci)));
        IRValue* sdata = emit(String.withCString("AddrOf"), ci.selfPtr(), sops);
        emitMethodCall(initSym, sdata, new Array(), (String*)0, false);
        // Publish completion AFTER the body, so a waiter resumes only once the
        // statics are actually written.
        IRInsn* br = IRInsn.with(String.withCString("Branch"));
        br.add(IROperand.block(contB));
        _blk.setTerm(br);
        _blk = contB;
        }

    // The threaded slow path of the static-init guard, split out because the
    // guard function is already at the arm64 frame budget.
    //
    // `_xtc_sinit_run(&flag, &C$init, &__sdata_C)` — one call that claims,
    // initialises and publishes, so the slow path stays a single basic block.
    void emitSinitRun(IRValue* flagPtr, String* initSym, String* sdataSym,
                      ClassInfo* ci, IRBlock* contB)
        {
        Array* iops = new Array();
        iops.add((Object*)IROperand.sym(initSym));
        IRValue* initPtr = emit(String.withCString("AddrOf"),
                                ptrTo(String.withCString("U8")), iops);
        Array* dops = new Array();
        dops.add((Object*)IROperand.sym(sdataSym));
        IRValue* sdataPtr = emit(String.withCString("AddrOf"), ci.selfPtr(), dops);
        Array* args = new Array();
        args.add((Object*)flagPtr);
        args.add((Object*)initPtr);
        args.add((Object*)sdataPtr);
        emitMethodCall(runtimeHelper(String.withCString("_xtc_sinit_run")),
                       (IRValue*)0, args, (String*)0, false);
        IRInsn* br = IRInsn.with(String.withCString("Branch"));
        br.add(IROperand.block(contB));
        _blk.setTerm(br);
        _blk = contB;
        }

    String* staticInitFlag(ClassInfo* ci)
        {
        String* name = String.withCString("__sinit_");
        name.append(ci.name());
        if (!symbolExists(name))
            _m.addSym(IRSymbol.dataGlobal(name, String.withCString("U8")));
        return name;
        }

    // One storage block per class, created the first time a static method
    // needs it — which is why it appears in the symbol table after the
    // functions rather than with them.
    String* staticDataSymbol(ClassInfo* info)
        {
        Object* have = _sdata.get((Hashable*)info.name());
        if (have != 0)
            return (String*)have;
        String* name = String.withCString("__sdata_");
        name.append(info.name());
        _m.addSym(IRSymbol.dataGlobal(name, info.agg()));
        _sdata.set((Hashable*)info.name(), (Object*)name);
        return name;
        }

    void emitAutoSuperInit(ClassInfo* info)
        {
        for (ClassInfo* p = info.parent(); p != 0; p = p.parent())
            {
            if (zeroArgInit(p) == 0)
                continue;
            String* sym = String.withString(p.name());
            sym.appendCString("$init");
            if (!symbolExists(sym))
                continue;
            emitMethodCall(sym, _self, new Array(), (String*)0, false);
            return;
            }
        }

    void beginFunction(String* name, String* ret)
        {
        _fn = new IRFunc();
        _fn.setName(name);
        _cfEntryBlk = (IRBlock*)0;      // -fcheck-freed: no temporary slots until the prologue marks its end
        _cfFn = (IRFunc*)0;
        // Every function starts with no pack pointer and no pack area of its
        // own (#1315); lowerFunction/lowerMethod give an xc variadic its pointer.
        _vaPtr = (IRValue*)0;
        _vaArea = (IRPinned*)0;
        _vaAreaSize = (u32)0;
        // The conformance helper the compiler injects reads a vtable already
        // validated (#1077): no user code, so no checks in it.
        _uncheckedFn = name.equals(String.withCString("_xtc_obj_conforms"));
        clearStaticLocals();
        _fnReturn = ret;
        _fnRetAgg = (String*)0;
        _fnRetParts = (Array*)0;
        _fnCPackRet = false;
        _fn.setRet(irType(_fnReturn));
        _locals = new Map();
        // Per FUNCTION, not per module. `T@ p = new T[N]` records N against the
        // NAME p, and `.length` reads it back as a constant — so an entry that
        // outlives its function answers for an unrelated local with the same
        // name in the next one. String.xc has `u8* buf = new u8[96]`, which is
        // why any user function with a `buf` got `buf.length == 96`: a wrong
        // ANSWER, silently, with no header read emitted at all. The original
        // clears this in _lowerCallable: alongside _locals; this was created
        // once at construction and never again.
        _heapArrayLen = new Map();
        _localTypes = new Map();
        _pins = new Map();
        _pinnedParamInit = new Map();
        _pinAst = new Map();
        _strongPins = new Map();
        _pinDeclTys = new Map();
        _pinDeclKeys = new Map();
        _pinDeclAt = new Map();
        _declScopes = new Array();
        _pinSeq = new Map();
        _pinNext = new Map();
        _pinDeclTys = new Map();
        _pinDeclKeys = new Map();
        _pinDeclAt = new Map();
        _declScopes = new Array();
        _pinSeq = new Map();
        _pinNext = new Map();
        _arrayElem = new Map();
        _valueClass = new Map();
        _valTemps = new Array();
        _freshVals = new Array();
        _valTempDepth = new Array();
        _valTempCls = new Array();
        _returnExemptValue = (String*)0;
        _weakLocals = new NameList();
        _weakArray = new Map();
        _strongArray = new Map();
        _strongStruct = new Map();
        _arcScopes = new Array();
        _secretScopes = new Array();
        _gotoLabelBlocks = new Map();
        _gotoLabelDepths = new Map();
        _deferScopes = new Array();
        _tryHandlers = new Array();
        _tryRaiseSnaps = new Array();
        _tryRaiseBlocks = new Array();
        _tryArcDepths = new Array();
        _usedHandlers = new Array();
        _fnThrows = false;
        _cfStmt = (Node*)0;     // -fcheck-freed: no statement of this function yet
        _strongLocals = new NameList();
        _curClass = (ClassInfo*)0;
        _curMethodName = (String*)0;
        _staticSelfClass = (String*)0;
        _self = (IRValue*)0;
        _retainedSelf = (IRValue*)0;
        }

    void bindParams(Node* d)
        {
        bindParams(d, (Array*)0);
        }

    // `frozen`, when given, holds the IR types the SYMBOL was built with. A
    // class named in a parameter that was not registered yet collapsed to an
    // opaque pointer there, and the function has to agree with its own
    // signature — resolving again now, with every class registered, would give
    // the two different types.
    void bindParams(Node* d, Array* frozen)
        {
        u32 pi = (u32)0;
        for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
            {
            Node* p = d.kid(i);
            if (p.kind() != (u16)nkParam)
                continue;
            String* pty = (frozen != 0 && pi < frozen.count())
                              ? (String*)frozen.get(pi)
                              : irType(p.op());
            pi = pi + (u32)1;
            IRValue* v = new IRValue(pty);
            _fn.addParam(v);
            _locals.set((Hashable*)p.name(), (Object*)v);
            _localTypes.set((Hashable*)p.name(), (Object*)p.op());
            // A value-typed struct PARAMETER is an aggregate, so `p.x` has to
            // resolve through its address like any other. It needs no frame
            // slot — the prologue already spills every parameter — so it pins
            // to its own value and stays OUT of the frame list, where counting
            // it would allocate the storage a second time.
            if (IRType.isAgg(irType(p.op())))
                {
                _pins.set((Hashable*)p.name(),
                          (Object*)IRPinned.with(v, v.ty(), (u32)0, false));
                _pinAst.set((Hashable*)p.name(), (Object*)p.op());
                }
            }
        }

    // Falling off the end still has to name the memory token, tear the scope
    // down, and — for `main` — produce a status.
    void finishFunction(void)
        {
        // Only `main` exits with 0 when it falls off the end, whatever integer
        // type it returns (#1014: a u32 or u8 main trapped there). Any other
        // non-void body cannot be reached there — a `for (;;)` that only
        // leaves by `return` — and ends in Unreachable, as the reference ends
        // it (bug 542), rather than returning an invented 0.
        bool isVoid = isName(irType(_fnReturn), "Void");
        bool intMain = _fn.name() != 0 && fnIsIntMain();
        if (_blk.term() == 0 && !isVoid && !intMain)
            {
            _blk.setTerm(IRInsn.with(String.withCString("Unreachable")));
            }
        else if (_blk.term() == 0)
            {
            releaseAlongExit();
            IRInsn* r = IRInsn.with(String.withCString("Return"));
            if (!isVoid)
                {
                IRValue* z = constOf((i64)0, _fnReturn);
                r.add(IROperand.useVal(z));
                }
            r.add(IROperand.useVal(_mem));
            _blk.setTerm(r);
            }
        popArcScope();
        cfPoisonAtEntry();      // -fcheck-freed (#2000)
        _cfEntryBlk = (IRBlock*)0;
        _m.addFunc(_fn);
        // A trampoline synthesised while this body was being lowered lands
        // after it, which is where the original puts it too.
        for (u32 i = (u32)0; i < _pendingFns.count(); i = i + (u32)1)
            _m.addFunc((IRFunc*)_pendingFns.get(i));
        _pendingFns = new Array();
        }

    void lowerFunction(Node* d)
        {
        Node* body = (Node*)0;
        for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
            if (d.kid(i).kind() == (u16)nkBlock)
                body = d.kid(i);
        if (body == 0)
            return; // a prototype has a symbol but no function

        beginFunction(d.sym() == 0 ? d.name() : d.sym(), returnOf(d));
        if (d.hasFlag((u32)NF_CONSTTIME))
            _fn.setConstantTime(true);
        dbgFunctionStart(body);
        _fnThrows = d.hasFlag((u32)NF_THROWS);
        _cfStmt = (Node*)0;     // -fcheck-freed: no statement of this function yet
        if (isMultiReturn(d.op()))
            {
            _fnRetAgg = irReturnOf(d);
            _fnRetParts = splitReturns(d.op());
            _fn.setRet(_fnRetAgg);
            }
        else if (returnsByValue(d, body))
            _fn.setRet(valueClassOf(returnOf(d)).agg());
        // An `extern` function C may call takes and returns its packs as C's
        // carrier (cPackFn).
        bool cpk = cPackFn(d);
        if (cpk && Types.isCPack(stripQual(returnOf(d))))
            {
            _fnCPackRet = true;
            _fn.setRet(_cPackCarrier);
            }
        bindParams(d);
        // An exported variadic may be called from C, so it keeps the C
        // convention, and only a target with a native va_list has one (#1315).
        if (d.hasFlag((u32)NF_VARARGS) && d.hasFlag((u32)NF_EXTERN) && !_nativeVarargs)
            errorAtNode(String.withCString("an exported variadic function takes the C convention, which this target does not have"), d);
        _vaPtr = (IRValue*)0;
        _vaArea = (IRPinned*)0;
        _vaAreaSize = (u32)0;
        if (packedVa(d))
            {
            _vaPtr = new IRValue(ptrTo(String.withCString("U8")));
            _fn.addParam(_vaPtr);
            }
        _mem = new IRValue(String.withCString("Mem"));
        _fn.addParam(_mem);
        // Each carried pack arrives as C's carrier, and the U16 the body knows
        // is made from it first, so the pre-scan below pins that value.
        IRBlock* early = (IRBlock*)0;
        if (cpk)
            {
            _blk = new IRBlock(String.withCString("bb_entry"));
            _fn.addBlock(_blk);
            early = _blk;
            for (u32 i = 0; i < d.kidCount(); i++)
                {
                Node* p = d.kid(i);
                if (p.kind() != (u16)nkParam || !Types.isCPack(stripQual(p.op())))
                    continue;
                IRValue* cv = (IRValue*)_locals.get((Hashable*)p.name());
                cv.setTy(_cPackCarrier);
                _locals.set((Hashable*)p.name(), (Object*)packFromCarrier(cv));
                }
            }

        // Which locals get frame slots is settled before any block is lowered —
        // it changes how every mention of those names lowers, and the slots'
        // offsets belong to the whole function.
        collectSecretParams(d);
        preScanPinned(body);
        if (_failed)
            return;

        if (early == (IRBlock*)0)
            {
            _blk = new IRBlock(String.withCString("bb_entry"));
            _fn.addBlock(_blk);
            }
        pushArcScope();
        noteSecretParams();
        emitPinnedParamCopies();
        cfMarkEntry();          // -fcheck-freed (#2000): temporary slots are poisoned from here
        // A program the driver links of xc alone, that uses par: main's first
        // act tells the par runtime, which then learns per block whether to
        // keep outputs on a GPU between runs (#15).
        // --par-devices=cpu (#1995): before anything else the runtime is
        // locked to the CPU's threads, which no setting can undo.
        if (_parLockCpu && isName(_fn.name(), "main") && symbolNamed(String.withCString("Par$lockCpu")) != (IRSymbol*)0)
            emitMethodCall(String.withCString("Par$lockCpu"), (IRValue*)0, new Array(), String.withCString("void"), false);
        // -fcheck-freed (#2000): before anything else, the runtime keeps and
        // marks what it frees, so every check finds a freed object.
        if (_checkFreed && isName(_fn.name(), "main"))
            emitHelperVoid(String.withCString("_xtc_freed_check_on"), new Array());
        if (_pureProgram && isName(_fn.name(), "main") && symbolNamed(String.withCString("Par$markPure")) != (IRSymbol*)0)
            emitMethodCall(String.withCString("Par$markPure"), (IRValue*)0, new Array(), String.withCString("void"), false);
        // Any program that uses par: main then has the runtime open the GPU in
        // the background when this run will use one (#230).
        if (isName(_fn.name(), "main") && symbolNamed(String.withCString("Par$warmUp")) != (IRSymbol*)0)
            emitMethodCall(String.withCString("Par$warmUp"), (IRValue*)0, new Array(), String.withCString("void"), false);
        // Deferred global initialisers: main's prologue is the earliest point
        // every target reaches exactly once, before any user statement can
        // read the global. A class-typed initialiser's +1 is ADOPTED (plain
        // store, no retain) — the ownership a global holds to process exit.
        // A global instance (#641) is set up here too, in declaration order
        // with the initialisers: its storage starts zeroed, so its vtable is
        // seeded, its members are set up and its init runs. In a module with
        // no main, the load-time constructor made for them does all of this
        // (#1455).
        bool globalInitFn = _globalInitFn != 0 && _fn.name().equals(_globalInitFn);
        if ((isName(_fn.name(), "main") || globalInitFn) && _pendingGlobalInits.count() > (u32)0)
            {
            Array* pend = _pendingGlobalInits;
            _pendingGlobalInits = new Array();
            for (u32 gi = (u32)0; gi < pend.count(); gi = gi + (u32)1)
                {
                Node* g = (Node*)pend.get(gi);
                ClassInfo* gci = (ClassInfo*)_valueGlobals.get((Hashable*)g.name());
                if (gci != 0)
                    {
                    setUpInstance(globalInstanceAddr(g.name(), gci), gci, false);
                    continue;
                    }
                String* aty = stripQual(g.op());
                // An ARRAY initialiser `{ … }` whose elements aren't constant-
                // foldable (symbol addresses): store each element, coercing per
                // element — WIDENS `callback tab[N] = {&a,&b}` to {recv,code}
                // pairs and stores `pointer p[N] = {&a,&b}` addresses. A callback
                // (or `weak:`) element is an auto-zeroing SLOT, so the stride
                // spans the two link words and the value lands at the payload
                // (field 2), the same shape the subscript read uses. Bug 167.
                if (isArrayLike(aty) && g.kid((u32)0).kind() == (u16)nkBlock)
                    {
                    String* elem = elementOf(aty);
                    bool weakElem = isWeakSlot(elem);
                    String* payloadIr = irType(elem);
                    String* elemIr = weakElem ? weakSlotAggOf(elem) : payloadIr;
                    Array* aop = new Array();
                    aop.add((Object*)IROperand.sym(globalSymName(g.name())));
                    IRValue* aslot = emit(String.withCString("AddrOf"),
                                          ptrTo(irType(aty)), aop);
                    Array* bop = new Array();
                    bop.add((Object*)IROperand.useVal(aslot));
                    IRValue* base = emit(String.withCString("Bitcast"),
                                         ptrTo(elemIr), bop);
                    Node* list = g.kid((u32)0);
                    u32 cnt = arrayCount(aty);
                    for (u32 ei = (u32)0; ei < list.kidCount() && ei < cnt; ei = ei + (u32)1)
                        {
                        Array* io = new Array();
                        io.add((Object*)IROperand.immI((i32)ei, String.withCString("U16")));
                        IRValue* idxC = emit(String.withCString("Const"),
                                             String.withCString("U16"), io);
                        Array* eo = new Array();
                        eo.add((Object*)IROperand.useVal(base));
                        eo.add((Object*)IROperand.useVal(idxC));
                        IRValue* ea = emit(String.withCString("ElementAddr"),
                                           ptrTo(elemIr), eo);
                        // A nested brace list for a struct/array element is
                        // another byte list, not an expression, so recurse the
                        // way a local aggregate initialiser does (bug 553).
                        if (!weakElem && list.kid(ei).kind() == (u16)nkBlock
                            && (isArrayLike(elem) || structDeclFor(elem) != (Node*)0))
                            {
                            lowerAggregateByteList(ea, elem, list.kid(ei));
                            if (_failed)
                                return;
                            continue;
                            }
                        IRValue* ev = lowerExpr(list.kid(ei));
                        if (_failed)
                            return;
                        if (ev == (IRValue*)0)
                            continue;
                        ev = coerce(ev, list.kid(ei).ty(), elem);
                        if (ev == (IRValue*)0)
                            continue;
                        if (weakElem)
                            ea = fieldAddr(ea, (u32)2, ptrTo(payloadIr));
                        storeThrough(ea, ev);
                        }
                    continue;
                    }
                // A STRUCT initialiser with a non-foldable element (a string
                // literal, a symbol address) likewise lowers element-wise
                // rather than through lowerExpr, which has no Block case
                // (bug 553).
                if (structDeclFor(aty) != (Node*)0 && g.kid((u32)0).kind() == (u16)nkBlock)
                    {
                    Array* sop = new Array();
                    sop.add((Object*)IROperand.sym(globalSymName(g.name())));
                    IRValue* addr = emit(String.withCString("AddrOf"), ptrTo(irType(aty)), sop);
                    lowerAggregateByteList(addr, aty, g.kid((u32)0));
                    if (_failed)
                        return;
                    continue;
                    }
                IRValue* v = lowerExpr(g.kid((u32)0));
                if (_failed)
                    return;
                if (v == (IRValue*)0)
                    continue;
                v = coerce(v, g.kid((u32)0).ty(), stripQual(g.op()));
                if (v == (IRValue*)0)
                    continue;
                String* ity = irType(stripQual(g.op()));
                String* pty = String.withCString("Ptr(");
                pty.append(ity);
                pty.appendCString(", unbanked)");
                Array* ops = new Array();
                ops.add((Object*)IROperand.sym(globalSymName(g.name())));
                IRValue* addr = emit(String.withCString("AddrOf"), pty, ops);
                storeThrough(addr, v);
                }
            }
        retainAssignedParams(d);
        lowerStmt(body);
        if (_failed)
            return;
        finishFunction();
        }
    }
