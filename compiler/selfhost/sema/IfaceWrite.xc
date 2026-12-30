// IfaceWrite.xc — the module INTERFACE, as JSON.
// =================================================================
//
// The writer half of the `.xtc.iface` contract (task #52). `Iface.xc` next door
// READS this format — it is what `#import <Lib>` type-checks a client against —
// and until now only the reference compiler could produce one, which is why
// `--emit-lib` needed the bootstrap.
//
// The shape is fixed by the reader, not invented here: classes carry
// name/parent/protocols/ivars/methods, a method carries
// name/symbol/static/optional/varargs/params/returns, and a param carries
// name/type. Keys the reader does not consume (enums, structs, globals,
// typedefs) are still written, because a client importing this library may
// need the TYPES even when this compiler's reader ignores them, and a file
// that is a subset of the reference's is a file the reference cannot read
// back.
//
// What is deliberately NOT exported:
//   * a declaration that ARRIVED through an import — it belongs to the library
//     that owns it. Re-exporting it collides with that library's record in any
//     client importing both, and after a category merge would leak this
//     module's chain methods into the class where a client would read them as
//     plain methods and direct-call past every override (§4.3b).
//   * a `static` ivar — it occupies no instance slot, so emitting it would
//     insert a phantom field into every importer's layout and shift every ivar
//     after it.
#import "Foundation.xc"
#import <Node>
#import "NodeDefs.xc"
#import <Vtable>
#import <Iface>
#import "Files.xc"

// The library's functions the lowering found pure (#1589), by symbol, and
// those the interface then wrote as such: the library defines a marker for
// each of those, which a client that relied on it refers to.
Map* gIfacePure;
Array* gIfacePureWritten;
// Its own-index writers (#1774), by symbol, each with its pairs (pointer
// argument, index argument), flat, and those the interface wrote as such.
Map* gIfaceOwnIdx;
// While withBindableDecls writes one standard-library file's declarations:
// that file's spellings, and every other declaration is left out (#1762).
Set* gIfaceOnly;
Array* gIfaceOwnIdxWritten;
// The standard-library file names whose body-less C prototypes a runtime
// library's interface carries too (#566, libRuntimeSupport): a program that
// takes the library still compiles some standard-library files from source,
// and those call the C functions a provided file declared. Null: none.
Set* gIfaceProtoFiles;

class IfaceWrite
{
    static void setProtoFiles(Set* files)
    {
        gIfaceProtoFiles = files;
    }

    static void setPure(Map* pure)
    {
        gIfacePure = pure;
        gIfacePureWritten = new Array();
    }
    static Array* pureWritten(void)
    {
        return gIfacePureWritten;
    }
    static void setOwnIdx(Map* m)
    {
        gIfaceOwnIdx = m;
        gIfaceOwnIdxWritten = new Array();
    }
    static Array* ownIdxWritten(void)
    {
        return gIfaceOwnIdxWritten;
    }
    // `"writes": [[p, k], ...]` for a function or static method that writes
    // through its pointer argument p only at the element its index argument
    // k names (#1774), in order, only when set; a pure one says "pure" alone.
    static void writes(String* out, String* sym)
    {
        if (gIfaceOwnIdx == (Map*)0 || sym == (String*)0)
            return;
        if (gIfacePure != (Map*)0 && gIfacePure.get((Hashable*)sym) != (Object*)0)
            return;
        Array* pk = (Array*)gIfaceOwnIdx.get((Hashable*)sym);
        if (pk == (Array*)0 || pk.count() < (u32)2)
            return;
        out.appendCString("\"writes\": [");
        for (u32 i = (u32)0; i + (u32)1 < pk.count(); i = i + (u32)2) {
            if (i > (u32)0) out.appendCString(", ");
            out.appendFormat("[%u, %u]", ((Number*)pk.get(i)).asU32(), ((Number*)pk.get(i + (u32)1)).asU32());
        }
        out.appendCString("], ");
        gIfaceOwnIdxWritten.add((Object*)String.withString(sym));
    }
    // `"effects": "pure"` for a function or static method whose result
    // depends on its arguments' values alone (#1589), only when set: other
    // interfaces stay byte-stable.
    static void effects(String* out, String* sym)
    {
        if (gIfacePure == (Map*)0 || sym == (String*)0 || gIfacePure.get((Hashable*)sym) == (Object*)0)
            return;
        IfaceWrite.kv(out, "effects", String.withCString("pure"), true);
        gIfacePureWritten.add((Object*)String.withString(sym));
    }
    // The program's classes and protocols by name, the first of each name
    // (as the scans in classNamed and protocolNamed find it), while
    // jsonWithState writes that program (#335): the slot walks asked per
    // ancestor per method, and each ask scanned every declaration.
    static Node* _indexFor;
    static u32 _indexKids;
    static Map* _classByName;
    static Map* _protoByName;

    static void indexNames(Node* program)
    {
        _indexFor = program;
        _classByName = new Map();
        _protoByName = new Map();
        if (program == (Node*)0) return;
        _indexKids = program.kidCount();
        for (u32 i = 0; i < program.kidCount(); i = i + 1) {
            Node* d = program.kid(i);
            if (d == (Node*)0 || d.name() == (String*)0) continue;
            Map* into = d.kind() == (u16)nkClassDecl ? _classByName
                      : d.kind() == (u16)nkProtocolDecl ? _protoByName : (Map*)0;
            if (into != (Map*)0 && into.get((Hashable*)d.name()) == (Object*)0)
                into.set((Hashable*)d.name(), (Object*)d);
        }
    }

    static bool indexed(Node* program)
    {
        return _indexFor != (Node*)0 && _indexFor == program && _indexKids == program.kidCount();
    }

    // The class node of that name, or null. Object lives in the prelude and is
    // not among the classes an interface KEEPS, but it is in the program, and
    // it owns the slot every `description` override answers at.
    static Node* classNamed(Node* program, String* name)
    {
        if (program == (Node*)0 || name == (String*)0) return (Node*)0;
        if (IfaceWrite.indexed(program))
            return (Node*)_classByName.get((Hashable*)name);
        for (u32 i = (u32)0; i < program.kidCount(); i = i + (u32)1) {
            Node* d = program.kid(i);
            if (d == (Node*)0 || d.kind() != (u16)nkClassDecl) continue;
            if (d.name() != (String*)0 && d.name().equals(name)) return d;
        }
        return (Node*)0;
    }

    // The slot `m` answers at on class `c`: the HIGHEST ancestor declaring a
    // matching signature that has a slot. The walk stops where the chain does —
    // an ancestor that does not declare the method cannot own its slot.
    static Object* answeringSlot(Node* program, Vtable* vt, Node* c, Node* m)
    {
        if (vt == (Vtable*)0) return (Object*)0;
        // An override is never a root of its own: both compilers root only the
        // topmost ancestor with a matching signature (#425), so the topmost
        // slot found below is the one the method fills.
        Object* best = (Object*)0;
        Node* a = c;
        Node* am = m;
        u32 guard = (u32)0;
        // An ancestor chain is no longer than the program's declarations
        // (#334; it was a cap of 64).
        while (a != (Node*)0 && guard <= program.kidCount()) {
            Object* s = vt.slotForLabel(Vtable.label(a.name(), am));
            if (s != (Object*)0) best = s;
            Node* p = IfaceWrite.classNamed(program, Vtable.parentName(a));
            if (p == (Node*)0) break;
            // An ancestor WITHOUT the method is a gap, not the chain's end:
            // the reference's override scan walks every ancestor and takes
            // the first match wherever it is. ParWorker (no integer ivars, so
            // no synthesised description) sits between ParCpuWorker and
            // Object, and ParCpuWorker.description still answers at Object's
            // slot; stopping at the gap published no slot for it (lib-diff,
            // par_gpu_helpers, 2026-10-12).
            Node* pm = Vtable.matching(p, am);
            a = p;
            if (pm != (Node*)0) am = pm;
            guard = guard + (u32)1;
        }
        // TOPMOST match, not the nearest. Returning the FIRST hit instead was
        // tried and MEASURED: ifacewrite-diff went 3 failures -> 15, breaking
        // the whole `class_inherit_*` family. The reference's rule is neither
        // "nearest root" nor "topmost class with a method of that name" — see
        // private:docs/bugs/065 for the three cases this still gets wrong and the
        // `XTC_DUMP_VSLOTS` evidence. Do not change this without re-running
        // the harness; the plausible simplification is the wrong one.
        return best;
    }

    static Node* protocolNamed(Node* program, String* name)
    {
        if (program == (Node*)0 || name == (String*)0) return (Node*)0;
        if (IfaceWrite.indexed(program))
            return (Node*)_protoByName.get((Hashable*)name);
        for (u32 i = (u32)0; i < program.kidCount(); i = i + (u32)1) {
            Node* d = program.kid(i);
            if (d == (Node*)0 || d.kind() != (u16)nkProtocolDecl) continue;
            if (d.name() != (String*)0 && d.name().equals(name)) return d;
        }
        return (Node*)0;
    }

    // The slot a protocol requirement occupies, for a method that answers one.
    // The conformance list is inherited, so this walks the class chain too.
    static Object* protocolSlot(Node* program, Vtable* vt, Node* c, Node* m)
    {
        if (vt == (Vtable*)0 || m.name() == (String*)0) return (Object*)0;
        Object* best = (Object*)0;
        u32 guard = (u32)0;
        for (Node* a = c; a != (Node*)0 && guard <= program.kidCount(); guard = guard + (u32)1) {
            String* protos = a.extra();
            if (protos != (String*)0) {
                Array* list = protos.splitOnByte((u8)',');
                for (u32 i = (u32)0; i < list.count(); i = i + (u32)1) {
                    String* pn = ((String*)list.get(i)).trimmed();
                    Map* ms = vt.protoSlotsFor(pn);
                    if (ms == (Map*)0) continue;
                    Object* s = ms.get((Hashable*)m.name());
                    if (s == (Object*)0) continue;
                    // The requirement's SIGNATURE has to match. The slot map is
                    // keyed by name, so `Data.compare(Data*)` — an overload
                    // that answers nothing — otherwise claimed Comparable's
                    // `compare(Object*)` slot alongside the form that really
                    // answers it, and two methods published one slot.
                    Node* pd = IfaceWrite.protocolNamed(program, pn);
                    if (pd != (Node*)0 && Vtable.matching(pd, m) == (Node*)0) continue;
                    // The LAST conforming protocol wins, not the first.
                    //
                    // The reference writes the protocol slot into the label map
                    // once per conforming (protocol, method) as it walks the
                    // class's list (XTSemanticAnalyzer+Analysis.m:1814), so a
                    // later entry overwrites an earlier one. The class-impl
                    // loop runs AFTER and overwrites again with the class-root
                    // slot — which is why a method that overrides one
                    // (`Data.hash` over `Object.hash`) publishes the class slot
                    // 2 and not Hashable's 8, and why this function is only
                    // reached when there is no class root to answer with.
                    //
                    // What survives, then, is the LAST protocol's slot.
                    // `Sprite <Drawable, Named>` — both declaring `draw()`,
                    // neither overriding anything — publishes Named's 16.
                    // Returning the first match gave Drawable's 7 (bug 117).
                    best = s;
                }
            }
            // LAST within THIS class's list, but stop at the first class that
            // yields one. The reference's loop is over a single class's
            // `protocolNames`; carrying `best` on up the ancestor chain instead
            // picks a grandparent's protocol over the nearest, which measured
            // 772/1 -> 594/179.
            if (best != (Object*)0) return best;
            a = IfaceWrite.classNamed(program, Vtable.parentName(a));
        }
        return IfaceWrite.subclassProtocolSlot(program, vt, c, m);
    }

    // A SUBCLASS can conform through the method it inherits: `Derived : Base
    // <Valued>` with value() declared in Base. The reference stamps the
    // protocol slot on Base's label while it fills each conforming class, in
    // class-name order, so the last such class (by name) and the last of its
    // protocols wins. Only a class whose nearest implementation is this very
    // method counts: one that overrides it stamps its own label instead.
    static Object* subclassProtocolSlot(Node* program, Vtable* vt, Node* c, Node* m)
    {
        if (c.name() == (String*)0) return (Object*)0;
        Object* best = (Object*)0;
        String* bestClass = (String*)0;
        for (u32 i = (u32)0; i < program.kidCount(); i = i + (u32)1) {
            Node* k = program.kid(i);
            if (k == (Node*)0 || k.kind() != (u16)nkClassDecl || k == c) continue;
            String* protos = k.extra();
            if (protos == (String*)0 || k.name() == (String*)0) continue;
            if (bestClass != (String*)0 && k.name().compare(bestClass) < (i8)0) continue;
            // k must descend from c without an override on the way.
            bool inherits = false;
            u32 guard = (u32)0;
            for (Node* a = k; a != (Node*)0 && guard <= program.kidCount(); guard = guard + (u32)1) {
                if (a == c) { inherits = true; break; }
                if (Vtable.matching(a, m) != (Node*)0) break;
                a = IfaceWrite.classNamed(program, Vtable.parentName(a));
            }
            if (!inherits) continue;
            Object* found = (Object*)0;
            Array* list = protos.splitOnByte((u8)',');
            for (u32 j = (u32)0; j < list.count(); j = j + (u32)1) {
                String* pn = ((String*)list.get(j)).trimmed();
                Map* ms = vt.protoSlotsFor(pn);
                if (ms == (Map*)0) continue;
                Object* s = ms.get((Hashable*)m.name());
                if (s == (Object*)0) continue;
                Node* pd = IfaceWrite.protocolNamed(program, pn);
                if (pd != (Node*)0 && Vtable.matching(pd, m) == (Node*)0) continue;
                found = s;
            }
            if (found == (Object*)0) continue;
            best = found;
            bestClass = k.name();
        }
        return best;
    }

    // Does this class declare more than one instance method of that name?
    static bool declaresTwice(Node* c, String* name)
    {
        if (name == (String*)0) return false;
        u32 n = (u32)0;
        for (u32 i = (u32)0; i < c.kidCount(); i = i + (u32)1) {
            Node* m = c.kid(i);
            if (m == (Node*)0 || m.kind() != (u16)nkMethodDecl) continue;
            if (m.hasFlag((u32)NF_STATIC)) continue;
            if (m.name() != (String*)0 && m.name().equals(name)) n = n + (u32)1;
        }
        return n > (u32)1;
    }

    // A function DEFINITION has a block among its kids; a prototype does not.
    static bool hasBody(Node* d)
    {
        for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
            if (d.kid(i) != (Node*)0 && d.kid(i).kind() == (u16)nkBlock) return true;
        return false;
    }

    // ── JSON primitives ──────────────────────────────────────────────────
    static String* esc(String* s)
    {
        String* o = new String();
        if (s == 0) return o;
        for (u32 i = (u32)0; i < s.byteLength(); i = i + (u32)1) {
            u8 c = s.byteAt(i);
            if (c == (u8)'"' || c == (u8)'\\') { o.appendByte((u8)'\\'); o.appendByte(c); }
            else if (c == (u8)'\n') o.appendCString("\\n");
            else if (c == (u8)'\t') o.appendCString("\\t");
            else if (c < (u8)32)    o.appendCString(" ");
            else o.appendByte(c);
        }
        return o;
    }

    // Every name here comes off an AST node, and a node CAN carry a null name
    // (an anonymous struct, a synthesised decl). Reading through one is a
    // segfault, so nothing below dereferences a name directly.
    static String* nm(String* s)
    { return s == (String*)0 ? String.withCString("") : s; }

    static void kv(String* out, string k, String* v, bool comma)
    {
        out.appendFormat("\"%s\": \"%s\"", k, IfaceWrite.esc(v).cString());
        if (comma) out.appendCString(", ");
    }

    // Whether a function takes or returns f16 or bf16.
    static bool takesPack(Node* d)
    {
        String* r = d.op() != (String*)0 ? d.op().trimmed() : (String*)0;
        bool any = r != (String*)0 && (r.equals(String.withCString("f16")) || r.equals(String.withCString("bf16")));
        for (u32 i = 0; i < d.kidCount(); i++) {
            Node* p = d.kid(i);
            if (p.kind() != (u16)nkParam || p.op() == (String*)0) continue;
            String* t = p.op().trimmed();
            any = any || t.equals(String.withCString("f16")) || t.equals(String.withCString("bf16"));
        }
        return any;
    }

    // "access": "internal" | "protected" | "private" (#943), only when the
    // member is not public, so an interface without marked members is
    // unchanged and an old one reads as public.
    static void accessKv(String* out, Node* m)
    {
        u8 a = m.access();
        if (a == (u8)ACC_INTERNAL)
            IfaceWrite.kv(out, "access", String.withCString("internal"), true);
        else if (a == (u8)ACC_PROTECTED)
            IfaceWrite.kv(out, "access", String.withCString("protected"), true);
        else if (a == (u8)ACC_PRIVATE)
            IfaceWrite.kv(out, "access", String.withCString("private"), true);
    }

    static void kb(String* out, string k, bool v, bool comma)
    {
        out.appendFormat("\"%s\": %s", k, v ? "true" : "false");
        if (comma) out.appendCString(", ");
    }

    // A type as the reader spells it. The port keeps a collection's element
    // type on the node's own type string, which is already the display form.
    static String* ty(Node* n)
    {
        String* t = n == (Node*)0 ? (String*)0 : n.op();
        if (t == (String*)0) return String.withCString("void");
        return IfaceWrite.erased(t);
    }

    // The full spelling of a typed collection (#1668), `Array<String>*`, as
    // `generic` beside the erased `type`: null where nothing in it is one (an
    // array of them has none, as in the reference). As the reference.
    static String* fullTy(Node* n)
    {
        String* t = n == (Node*)0 ? (String*)0 : n.op();
        if (t == (String*)0 || t.indexOfByte((u8)'<') == String.notFound()) return (String*)0;
        if (t.byteLength() > (u32)0 && t.byteAt(t.byteLength() - (u32)1) == (u8)']') return (String*)0;
        return t;
    }

    // ── Full spellings pruned (#1668) ────────────────────────────────────
    // The names an interface already makes its clients resolve: those in
    // every erased type it writes (`type`, `parent`, `target`, `sender`,
    // `returns`, a class's `protocols`), and the types it declares (the
    // `name` of each record in its top-level `classes`, `protocols`, `enums`,
    // `structs`, `typedefs` and `blocks`). As the reference.
    static void genericNamesIn(JsonVal* v, Set* out)
    {
        if (v == (JsonVal*)0) return;
        if (v.kind() == (u8)4) {
            for (u32 i = (u32)0; i < v.count(); i = i + (u32)1) IfaceWrite.genericNamesIn(v.at(i), out);
            return;
        }
        if (v.kind() != (u8)5) return;
        for (u32 i = (u32)0; i < v._keys.count(); i = i + (u32)1) {
            String* k = (String*)v._keys.get(i);
            JsonVal* e = (JsonVal*)v._items.get(i);
            if (k.equals(String.withCString("type")) || k.equals(String.withCString("parent"))
                || k.equals(String.withCString("target")) || k.equals(String.withCString("sender"))) {
                if (e.kind() == (u8)3) IfaceWrite.identsInto(e.asStr(), out);
            } else if (k.equals(String.withCString("returns")) || k.equals(String.withCString("protocols"))) {
                for (u32 j = (u32)0; e.kind() == (u8)4 && j < e.count(); j = j + (u32)1) {
                    if (e.at(j).kind() == (u8)3) IfaceWrite.identsInto(e.at(j).asStr(), out);
                    else IfaceWrite.genericNamesIn(e.at(j), out);
                }
            } else if (!k.equals(String.withCString("generic")) && !k.equals(String.withCString("genericReturns"))) {
                IfaceWrite.genericNamesIn(e, out);
            }
        }
    }

    static void identsInto(String* s, Set* out)
    {
        Array* ids = new Array();
        IfaceImport.identifiers(s, ids);
        for (u32 i = (u32)0; i < ids.count(); i = i + (u32)1) out.add((Hashable*)ids.get(i));
    }

    static bool genericKnown(String* s, Set* names)
    {
        Array* ids = new Array();
        IfaceImport.identifiers(s, ids);
        for (u32 i = (u32)0; i < ids.count(); i = i + (u32)1)
            if (!names.contains((Hashable*)ids.get(i))) return false;
        return true;
    }

    // Each full spelling kept only where every name in it is one of `names`;
    // elsewhere the erased spelling stands.
    static void genericPrune(JsonVal* v, Set* names)
    {
        if (v == (JsonVal*)0) return;
        if (v.kind() == (u8)4) {
            for (u32 i = (u32)0; i < v.count(); i = i + (u32)1) IfaceWrite.genericPrune(v.at(i), names);
            return;
        }
        if (v.kind() != (u8)5) return;
        JsonVal* g = v.member((u8*)"generic");
        if (g != (JsonVal*)0 && (g.kind() != (u8)3 || !IfaceWrite.genericKnown(g.asStr(), names)))
            v.removeMember((u8*)"generic");
        JsonVal* gr = v.member((u8*)"genericReturns");
        if (gr != (JsonVal*)0) {
            JsonVal* rets = v.member((u8*)"returns");
            bool differs = false;
            if (gr.kind() == (u8)4 && rets != (JsonVal*)0 && rets.kind() == (u8)4 && rets.count() == gr.count()) {
                for (u32 i = (u32)0; i < gr.count(); i = i + (u32)1) {
                    JsonVal* x = gr.at(i);
                    if (x.kind() != (u8)3 || !IfaceWrite.genericKnown(x.asStr(), names))
                        gr._items.replaceAt(i, (Object*)rets.at(i));
                    JsonVal* y = gr.at(i);
                    if (y.kind() != (u8)3 || rets.at(i).kind() != (u8)3 || !y.asStr().equals(rets.at(i).asStr()))
                        differs = true;
                }
            }
            if (!differs) v.removeMember((u8*)"genericReturns");
        }
        for (u32 i = (u32)0; i < v._items.count(); i = i + (u32)1)
            IfaceWrite.genericPrune((JsonVal*)v._items.get(i), names);
    }

    // The interface pruned to the names it already makes a client resolve, as
    // canonical JSON (#1668). As the reference.
    static String* genericPrunedCanonical(String* json)
    {
        JsonVal* root = JsonParser.parse(json);
        if (root == (JsonVal*)0 || root.kind() != (u8)5) return JsonVal.canonical(json);
        Set* names = new Set();
        IfaceWrite.genericNamesIn(root, names);
        u8* lists[6] = { "classes", "protocols", "enums", "structs", "typedefs", "blocks" };
        for (u32 l = (u32)0; l < (u32)6; l = l + (u32)1) {
            JsonVal* rs = root.member(lists[l]);
            for (u32 i = (u32)0; rs != (JsonVal*)0 && rs.kind() == (u8)4 && i < rs.count(); i = i + (u32)1) {
                String* n = rs.at(i).memberStr((u8*)"name");
                if (n != (String*)0) names.add((Hashable*)n);
            }
        }
        IfaceWrite.genericPrune(root, names);
        String* out = new String();
        root.write(out);
        return out;
    }

    // `"generic": "<full>", ` where there is one.
    static void genericKv(String* out, Node* n)
    {
        String* g = IfaceWrite.fullTy(n);
        if (g != (String*)0)
            IfaceWrite.kv(out, "generic", g, true);
    }

    // `"genericReturns": [...], ` beside `returns` (#1668): every return's
    // full spelling, where one of them is a typed collection. Split as
    // returnsList splits, and at `<` depth too. As the reference.
    static void genericReturns(String* out, Node* d)
    {
        String* t = d == (Node*)0 ? (String*)0 : d.op();
        if (t == (String*)0 || t.indexOfByte((u8)'<') == String.notFound()) return;
        t = IfaceWrite.esc(t);
        out.appendCString("\"genericReturns\": [");
        u32 depth = (u32)0;
        u32 start = (u32)0;
        bool first = true;
        for (u32 i = (u32)0; i <= t.byteLength(); i = i + (u32)1) {
            bool end = (i == t.byteLength());
            u8 c = end ? (u8)',' : t.byteAt(i);
            if (!end && (c == (u8)'(' || c == (u8)'[' || c == (u8)'<')) depth = depth + (u32)1;
            else if (!end && (c == (u8)')' || c == (u8)']' || c == (u8)'>') && depth > (u32)0) depth = depth - (u32)1;
            if (c != (u8)',' || depth != (u32)0) continue;
            if (!first) out.appendCString(", ");
            first = false;
            out.appendFormat("\"%s\"", t.substringBytes(start, i - start).cString());
            start = i + (u32)1;
        }
        out.appendCString("], ");
    }

    // A typed collection is ERASED: `Array<String>*` is an `Array*` at run
    // time and in every symbol, and the reference publishes the erased
    // spelling. The port published the generic one, so a client read a type
    // name that names nothing — no class `Array<String>` exists to import,
    // and two libraries spelling the same erased type differently do not
    // agree about a parameter they both take.
    //
    // Nesting-aware, because the argument can itself be generic
    // (`Array<Array<String>>*`), and it must not disturb a spelling with no
    // `<` at all — a function-pointer type like `i8(Object*,Object*)` passes
    // through untouched.
    static String* erased(String* t)
    {
        if (t.indexOfByte((u8)'<') == String.notFound()) return t;
        String* out = new String();
        u32 depth = (u32)0;
        for (u32 i = (u32)0; i < t.byteLength(); i = i + (u32)1) {
            u8 c = t.byteAt(i);
            if (c == (u8)'<') { depth = depth + (u32)1; continue; }
            if (c == (u8)'>') { if (depth > (u32)0) depth = depth - (u32)1; continue; }
            if (depth == (u32)0) out.appendByte(c);
        }
        return out;
    }

    // ── one method ───────────────────────────────────────────────────────
    // `clsName` is null for a PROTOCOL method: a protocol has no code, so
    // there is no symbol to link against and the reference writes "".
    static void method(String* out, Node* m, String* clsName)
    {
        out.appendCString("{");
        IfaceWrite.kv(out, "name", IfaceWrite.nm(m.name()), true);
        String* sym = new String();
        if (clsName != (String*)0) {
            // Class$method — the same mangling the back ends emit, because a
            // client links against the NAME, not the declaration. `sym()` is
            // the OVERLOAD-mangled form (`isEqual__u16_u16`) and the plain
            // name is only right when there is one form: publishing
            // `Assert$isEqual` for all four overloads names a symbol that does
            // not exist, so a client either fails to link or is silently given
            // whichever body the linker picked.
            sym.append(IfaceWrite.nm(clsName));
            sym.appendCString("$");
            sym.append(IfaceWrite.nm(m.sym() != (String*)0 ? m.sym() : m.name()));
        }
        IfaceWrite.kv(out, "symbol", sym, true);
        IfaceWrite.kb(out, "static", m.hasFlag((u32)NF_STATIC), true);
        IfaceWrite.kb(out, "optional", m.hasFlag((u32)NF_OPTIONAL), true);
        IfaceWrite.kb(out, "varargs", m.hasFlag((u32)NF_VARARGS), true);
        // A final method takes no vtable slot. Written only when set (other
        // interfaces stay byte-stable), so an importer leaves it out of the
        // numbering too: without it, every file that saw the class through its
        // interface counted one more slot than the file that defined it (#393).
        if (m.hasFlag((u32)NF_FINAL))
            IfaceWrite.kb(out, "final", true, true);
        // A method that returns its class by value says so, as a function does.
        if (m.hasFlag((u32)NF_BYVALUE))
            IfaceWrite.kb(out, "byValue", true, true);
        // `throws`: a client passes the hidden error slot and tests it (#1438).
        if (m.hasFlag((u32)NF_THROWS))
            IfaceWrite.kb(out, "throws", true, true);
        // `secret:` on the result (#1605): a client's value is secret too.
        if (m.hasSrc((u32)SRC_SECRET))
            IfaceWrite.kb(out, "secretResult", true, true);
        // Its access level (#943), when not public: a client refuses what it
        // may not call. A record without the key is public.
        IfaceWrite.accessKv(out, m);
        // A static method whose result depends on its arguments alone (#1589).
        if (m.hasFlag((u32)NF_STATIC))
            IfaceWrite.effects(out, sym);
        // …or writes through a pointer argument at its own index (#1774):
        // one with no hidden argument, so its pairs count the declared ones.
        if (m.hasFlag((u32)NF_STATIC) && !m.hasFlag((u32)NF_THROWS) && !m.hasFlag((u32)NF_VARARGS) && !m.hasFlag((u32)NF_BYVALUE))
            IfaceWrite.writes(out, sym);
        // `:operator(pattern)`, as "<shape> <names…>", so a client of a library
        // class resolves its operators as the library itself does. Written only
        // when set.
        if (m.opShape() != (String*)0)
            IfaceWrite.kv(out, "operator", m.opPat(), true);
        // `:precedence(...)` on an operator of the class's own shape, as its
        // spec (">*,right"), so a client parses the operator as the library
        // does.
        if (m.opShape() != (String*)0 && m.opPrec() != (String*)0 && m.opPrec().byteLength() > (u32)0
            && m.opPrec().byteAt((u32)0) != (u8)'?')
            IfaceWrite.kv(out, "precedence", m.opPrec(), true);
        IfaceWrite.genericReturns(out, m);
        IfaceWrite.params(out, m);
        IfaceWrite.returnsList(out, m);
    }

    // The `returns` ARRAY. A multi-return function's type spelling is one
    // comma-joined string ("i16,i16"), and this used to emit it as a single
    // element — so a client reading the interface saw one return of a type
    // that does not exist. The reference writes one element per value.
    //
    // Depth-aware: a function-POINTER return spells its own parameters with
    // commas (`i32(Object*,Object*)`), and those must not split.
    static void returnsList(String* out, Node* d)
    {
        out.appendCString(", \"returns\": [");
        String* t = IfaceWrite.esc(IfaceWrite.ty(d));
        u32 depth = (u32)0;
        u32 start = (u32)0;
        bool first = true;
        for (u32 i = (u32)0; i <= t.byteLength(); i = i + (u32)1) {
            bool end = (i == t.byteLength());
            u8 c = end ? (u8)',' : t.byteAt(i);
            if (!end && (c == (u8)'(' || c == (u8)'[')) depth = depth + (u32)1;
            else if (!end && (c == (u8)')' || c == (u8)']') && depth > (u32)0) depth = depth - (u32)1;
            if (c != (u8)',' || depth != (u32)0) continue;
            if (!first) out.appendCString(", ");
            first = false;
            out.appendFormat("\"%s\"", t.substringBytes(start, i - start).cString());
            start = i + (u32)1;
        }
        out.appendCString("]}");
    }

    // The `params` array of a method or function. One writer, because the two
    // shapes must not drift: a client matches a call against these.
    static void params(String* out, Node* d)
    {
        out.appendCString("\"params\": [");
        bool first = true;
        for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1) {
            Node* p = d.kid(i);
            if (p == (Node*)0 || p.kind() != (u16)nkParam) continue;
            if (!first) out.appendCString(", ");
            first = false;
            out.appendCString("{");
            IfaceWrite.kv(out, "name", IfaceWrite.nm(p.name()), true);
            // `secret:` (#1605) only where set, so every other interface
            // keeps its bytes. As the reference.
            if (p.hasSrc((u32)SRC_SECRET))
                IfaceWrite.kb(out, "secret", true, true);
            IfaceWrite.genericKv(out, p);
            IfaceWrite.kv(out, "type", IfaceWrite.ty(p), false);
            out.appendCString("}");
        }
        out.appendCString("]");
    }

    // Whether `text` names the block type `name*` (#1622): the name followed
    // by `*`, and not the tail of a longer name. A signature that takes a
    // block mangles it into its own name (`Blk$void$Blk$u32$u32$P`), which is
    // no use of `Blk$u32$u32`; its base names that one through its parameters
    // instead. As the reference.
    static bool namesBlockType(String* text, String* name)
    {
        String* want = String.withString(name);
        want.appendByte((u8)'*');
        u32 from = (u32)0;
        while (true) {
            u32 at = text.byteIndexOf(want, from);
            if (at == String.notFound()) return false;
            u8 c = at > (u32)0 ? text.byteAt(at - (u32)1) : (u8)' ';
            bool word = (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z')
                        || (c >= (u8)'0' && c <= (u8)'9') || c == (u8)'_' || c == (u8)'$';
            if (!word) return true;
            from = at + (u32)1;
        }
        return false;
    }

    // The block signatures an interface's types name (#1622), as `, "blocks":
    // [...]` — nothing when it names none, so such an interface reads exactly
    // as before. A block type is a pointer to its signature's base class
    // (`Blk$void$K$P*`), which every unit spelling the signature makes for
    // itself, so a client that never spelled it had no class for the type.
    // Each is its base's `invoke` (positional parameters, its return), sorted
    // by name; a signature named only by another's parameters is included
    // too. As the reference.
    static void blockSignatures(String* out, Node* program)
    {
        Array* names = new Array();
        Map* invokes = new Map();
        for (u32 i = (u32)0; program != (Node*)0 && i < program.kidCount(); i = i + (u32)1) {
            Node* c = program.kid(i);
            if (c == (Node*)0 || c.kind() != (u16)nkClassDecl) continue;
            String* cn = IfaceWrite.nm(c.name());
            if (!cn.hasPrefix(String.withCString("Blk$"))) continue;
            for (u32 k = (u32)0; k < c.kidCount(); k = k + (u32)1) {
                Node* m = c.kid(k);
                if (m == (Node*)0 || m.kind() != (u16)nkMethodDecl) continue;
                if (!IfaceWrite.nm(m.name()).equals(String.withCString("invoke"))) continue;
                if (invokes.get((Hashable*)cn) == (Object*)0) names.add((Object*)cn);
                invokes.set((Hashable*)cn, (Object*)m);
            }
        }
        // Name order, byte by byte, as the reference sorts them.
        for (u32 i = (u32)1; i < names.count(); i = i + (u32)1) {
            u32 j = i;
            while (j > (u32)0 && ((String*)names.get(j - (u32)1)).compare((String*)names.get(j)) > (i8)0) {
                Object* t = names.get(j);
                names.set(j, names.get(j - (u32)1));
                names.set(j - (u32)1, t);
                j = j - (u32)1;
            }
        }
        String* seen = String.withString(out);
        Map* found = new Map();
        bool grew = true;
        while (grew) {
            grew = false;
            for (u32 i = (u32)0; i < names.count(); i = i + (u32)1) {
                String* cn = (String*)names.get(i);
                if (found.get((Hashable*)cn) != (Object*)0) continue;
                if (!IfaceWrite.namesBlockType(seen, cn)) continue;
                String* e = String.withCString("{");
                IfaceWrite.kv(e, "name", cn, true);
                IfaceWrite.params(e, (Node*)invokes.get((Hashable*)cn));
                IfaceWrite.returnsList(e, (Node*)invokes.get((Hashable*)cn));
                found.set((Hashable*)cn, (Object*)e);
                seen.append(e);
                grew = true;
            }
        }
        bool first = true;
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1) {
            String* e = (String*)found.get((Hashable*)names.get(i));
            if (e == (String*)0) continue;
            out.appendCString(first ? ", \"blocks\": [" : ", ");
            first = false;
            out.append(e);
        }
        if (!first) out.appendCString("]");
    }

    // ── one class (or protocol — same shape, the reader reads both) ──────
    // The record of what this module's categories added to an imported class
    // `c`: its final and static methods with a body here, each marked final.
    static void categoryOf(String* cats, Node* c)
    {
        String* ms = new String();
        for (u32 i = (u32)0; i < c.kidCount(); i = i + (u32)1) {
            Node* m = c.kid(i);
            if (m == (Node*)0 || m.kind() != (u16)nkMethodDecl) continue;
            if (m.importedCatHost() == (String*)0 || !m.importedCatHost().equals(IfaceWrite.nm(c.name()))) continue;
            if (!IfaceWrite.hasBody(m)) continue;
            if (!m.hasFlag((u32)NF_FINAL) && !m.hasFlag((u32)NF_STATIC)) continue;
            if (ms.byteLength() > (u32)0) ms.appendCString(", ");
            String* one = new String();
            IfaceWrite.method(one, m, c.name());
            // method() writes a whole record, with "final" when the method is
            // final (#393). A static one is published as final too: "final"
            // goes in after its brace, once.
            if (m.hasFlag((u32)NF_FINAL)) {
                ms.append(one);
            } else {
                ms.appendCString("{\"final\": true, ");
                ms.append(one.substringFromByte((u32)1));
            }
        }
        if (ms.byteLength() == (u32)0) return;
        if (cats.byteLength() > (u32)0) cats.appendCString(", ");
        cats.appendCString("{");
        IfaceWrite.kv(cats, "host", IfaceWrite.nm(c.name()), true);
        cats.appendCString("\"methods\": [");
        cats.append(ms);
        cats.appendCString("]}");
    }

    static void classDecl(String* out, Node* c, bool wantIvars)
    {
        out.appendCString("{");
        IfaceWrite.kv(out, "name", IfaceWrite.nm(c.name()), true);
        if (wantIvars) {
            // The parent is on the node's `op`, and a ROOT spells it "-".
            // Written as "" rather than "-" because the reader turns an empty
            // parent back into "-", and a literal "-" would come back as a
            // class named "-".
            String* parent = c.op();
            if (parent == (String*)0 || parent.equals(String.withCString("-")))
                parent = String.withCString("");
            IfaceWrite.kv(out, "parent", parent, true);
            // A class this module instantiates, so a client that only calls
            // its static methods does not run the INSTANCE init on its static
            // block (the static-class guard). Only when true. As the
            // reference.
            if (c.usedByNew())
                out.appendCString("\"instantiated\": true, ");
            // A class whose $dealloc this module defines, written or
            // generated (#1707): a client references it rather than generating
            // its own. Only when true.
            if (c.hasDealloc())
                out.appendCString("\"dealloc\": true, ");

            // Protocols ride on `extra` as a comma-separated list, "-" when
            // there are none — the shape Iface.xc's reader produces, so the
            // writer has to undo exactly that encoding and no other.
            out.appendCString("\"protocols\": [");
            String* ex = c.extra();
            if (ex != (String*)0 && !ex.equals(String.withCString("-"))
                                 && ex.byteLength() > (u32)0) {
                bool pf = true;
                String* cur = new String();
                for (u32 i = (u32)0; i <= ex.byteLength(); i = i + (u32)1) {
                    bool end = (i == ex.byteLength());
                    u8 ch = end ? (u8)',' : ex.byteAt(i);
                    if (ch != (u8)',') { cur.appendByte(ch); continue; }
                    if (cur.byteLength() > (u32)0) {
                        if (!pf) out.appendCString(", ");
                        pf = false;
                        out.appendFormat("\"%s\"", IfaceWrite.esc(cur).cString());
                    }
                    cur = new String();
                }
            }
            out.appendCString("], \"ivars\": [");
            bool vf = true;
            for (u32 i = (u32)0; i < c.kidCount(); i = i + (u32)1) {
                Node* v = c.kid(i);
                if (v == (Node*)0 || v.kind() != (u16)nkVariableDecl) continue;
                // A STATIC ivar occupies no instance slot. Emitting it would
                // insert a phantom field into every importer's layout and
                // shift every ivar after it.
                if (v.hasFlag((u32)NF_STATIC)) continue;
                if (!vf) out.appendCString(", ");
                vf = false;
                out.appendCString("{");
                IfaceWrite.kv(out, "name", IfaceWrite.nm(v.name()), true);
                IfaceWrite.genericKv(out, v);
                // A private or internal field stays in the record, at its
                // offset, for the layout a client needs; its access says the
                // client may not name it (#943). Both only when set.
                IfaceWrite.accessKv(out, v);
                if (v.isReadonly())
                    IfaceWrite.kb(out, "readonly", true, true);
                IfaceWrite.kv(out, "type", IfaceWrite.ty(v), false);
                out.appendCString("}");
            }
            out.appendCString("], ");
            // Its public static fields (#1991): a client reaches one as
            // `Class.field`, through the library's own global. Only when there
            // is one, so no other interface changes.
            bool sf = true;
            for (u32 i = (u32)0; i < c.kidCount(); i = i + (u32)1) {
                Node* v = c.kid(i);
                if (v == (Node*)0 || v.kind() != (u16)nkVariableDecl || !v.hasFlag((u32)NF_STATIC)
                    || v.access() != (u8)ACC_PUBLIC) continue;
                out.appendCString(sf ? "\"statics\": [{" : ", {");
                sf = false;
                IfaceWrite.kv(out, "name", IfaceWrite.nm(v.name()), true);
                IfaceWrite.genericKv(out, v);
                IfaceWrite.kv(out, "type", IfaceWrite.ty(v), false);
                out.appendCString("}");
            }
            if (!sf)
                out.appendCString("], ");
        }
        out.appendCString("\"methods\": [");
        bool mf = true;
        for (u32 i = (u32)0; i < c.kidCount(); i = i + (u32)1) {
            Node* m = c.kid(i);
            if (m == (Node*)0 || m.kind() != (u16)nkMethodDecl) continue;
            if (!mf) out.appendCString(", ");
            mf = false;
            IfaceWrite.method(out, m, wantIvars ? c.name() : (String*)0);
        }
        out.appendCString("]");
        // The XG-NIB DESIGNABLE surface: `outlet` ivars and `:action` methods,
        // which Rocks reflects on to offer connections and validate wires. The
        // port published neither, so a designable class imported from a library
        // came back looking like an ordinary one and its outlets could not be
        // wired at all. Emitted only when there IS one, exactly as the
        // reference gates it — an empty `outlets`/`actions` pair on every
        // class would change every interface in the tree for nothing.
        if (wantIvars) {
            bool anyOutlet = false;
            bool anyAction = false;
            for (u32 i = (u32)0; i < c.kidCount(); i = i + (u32)1) {
                Node* k = c.kid(i);
                if (k == (Node*)0) continue;
                if (k.kind() == (u16)nkVariableDecl && k.hasFlag((u32)NF_OUTLET)) anyOutlet = true;
                if (k.kind() == (u16)nkMethodDecl   && k.hasFlag((u32)NF_ACTION)) anyAction = true;
            }
            if (anyOutlet || anyAction) {
                out.appendCString(", \"designable\": true, \"outlets\": [");
                bool of = true;
                for (u32 i = (u32)0; i < c.kidCount(); i = i + (u32)1) {
                    Node* v = c.kid(i);
                    if (v == (Node*)0 || v.kind() != (u16)nkVariableDecl) continue;
                    if (!v.hasFlag((u32)NF_OUTLET)) continue;
                    if (!of) out.appendCString(", ");
                    of = false;
                    out.appendCString("{");
                    IfaceWrite.kv(out, "name", IfaceWrite.nm(v.name()), true);
                    IfaceWrite.kv(out, "type", IfaceWrite.ty(v), false);
                    out.appendCString("}");
                }
                out.appendCString("], \"actions\": [");
                bool af = true;
                for (u32 i = (u32)0; i < c.kidCount(); i = i + (u32)1) {
                    Node* m = c.kid(i);
                    if (m == (Node*)0 || m.kind() != (u16)nkMethodDecl) continue;
                    if (!m.hasFlag((u32)NF_ACTION)) continue;
                    if (!af) out.appendCString(", ");
                    af = false;
                    // The SENDER is the action's first parameter's type; a
                    // parameterless action reports the base class, as the
                    // reference's `firstObject` fallback does.
                    String* sender = String.withCString("Object*");
                    for (u32 j = (u32)0; j < m.kidCount(); j = j + (u32)1) {
                        Node* pp = m.kid(j);
                        if (pp == (Node*)0 || pp.kind() != (u16)nkParam) continue;
                        sender = IfaceWrite.ty(pp);
                        break;
                    }
                    out.appendCString("{");
                    IfaceWrite.kv(out, "name", IfaceWrite.nm(m.name()), true);
                    IfaceWrite.kv(out, "sender", sender, false);
                    out.appendCString("}");
                }
                out.appendCString("]");
            }
        }
        out.appendCString("}");
    }

    // Every `_cls_<Class>_<method>` slot this module OWNS. A client dispatches
    // through these numbers, so they are part of the contract: recomputing
    // them on the far side would number a different set of classes and land
    // somewhere else in the table. Slots ADOPTED from a library we imported
    // are not ours to re-export — they already travel in that library's own
    // interface, and a second copy is a second thing to disagree.
    // Is `label` a `_cls_<C>_…` for one of the classes we exported? The slots
    // travel with the class they belong to, so a label for a class this
    // interface does not describe is somebody else's contract.
    static bool ownsLabel(String* label, Array* kept)
    {
        if (!label.hasPrefix(String.withCString("_cls_"))) return false;
        String* rest = label.substringFromByte((u32)5);
        for (u32 i = (u32)0; i < kept.count(); i = i + (u32)1) {
            String* cn = String.withString((String*)kept.get(i));
            cn.appendByte((u8)'_');
            if (rest.hasPrefix(cn)) return true;
        }
        return false;
    }

    static void slotObj(String* out, Map* m, Array* kept)
    {
        out.appendCString("{");
        if (m != (Map*)0) {
            Array* ks = m.allKeys();
            bool first = true;
            for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1) {
                String* k = (String*)ks.get(i);
                if (kept != (Array*)0 && !IfaceWrite.ownsLabel(k, kept)) continue;
                Object* v = m.get((Hashable*)k);
                if (v == (Object*)0) continue;
                if (!first) out.appendCString(", ");
                first = false;
                out.appendFormat("\"%s\": %ld", IfaceWrite.esc(k).cString(),
                                 (i32)((Number*)v).asU32());
            }
        }
        out.appendCString("}");
    }

    static void slotMap(String* out, string key, Map* m, Array* kept)
    {
        out.appendFormat("\"%s\": ", key);
        IfaceWrite.slotObj(out, m, kept);
    }

    // ── the module ───────────────────────────────────────────────────────
    // Did this declaration arrive with the PRELUDE? Keyed by file, the same
    // way the preprocessor recorded it, so a later explicit `#import
    // "Stdio.xc"` — a once-only no-op — does not make Stdio ours to export.
    // A global the module offers its clients (#1635): one of its own, defined
    // here (not a bodyless `extern` that names another module's), not
    // `static`, and not one the compiler writes. A library exports exactly
    // these, and its interface records them.
    static bool publicGlobal(Node* d, Set* prelude)
    {
        if (d == (Node*)0 || d.kind() != (u16)nkVariableDecl) return false;
        if (d.hasFlag((u32)NF_EXTERNAL) || d.hasFlag((u32)NF_STATIC)) return false;
        if (d.hasFlag((u32)NF_EXTERN) && d.kidCount() == (u32)0) return false;
        if (d.name() == (String*)0 || d.name().byteLength() == (u32)0) return false;
        if (d.name().hasPrefix(String.withCString("__xcc_"))) return false;
        return !IfaceWrite.ambient(d, prelude);
    }

    // How a public global starts (#1635): "instance" (a class held by value,
    // an object in the library's data), "data" (an initialiser) or "zero".
    static string globalInit(Node* d, Node* program)
    {
        String* t = d.op();
        for (u32 i = (u32)0; t != (String*)0 && program != (Node*)0 && i < program.kidCount(); i = i + (u32)1) {
            Node* c = program.kid(i);
            if (c != (Node*)0 && c.kind() == (u16)nkClassDecl && c.name() != (String*)0 && c.name().equals(t))
                return "instance";
        }
        return d.kidCount() > (u32)0 ? "data" : "zero";
    }

    static bool ambient(Node* d, Set* prelude)
    {
        if (d == (Node*)0) return false;
        // The tensor classes the compiler writes (`<tensor>`): every module
        // writes its own, from the tensor types it names, so they are not this
        // module's to export.
        String* tf = d.file();
        if (tf != (String*)0 && tf.equals(String.withCString("<tensor>"))) return true;
        if (prelude == (Set*)0) return false;
        String* f = d.file();
        // No position at all means the COMPILER made it — a `Blk$…` callback
        // shim, a runtime helper declaration. A module's public surface is
        // what somebody wrote, so a decl with no file is not exported.
        if (f == (String*)0 || f.byteLength() == (u32)0) return true;
        // …and so is anything the compiler INJECTED: the conformance helper is
        // parsed from a source string, so it has a position, but it belongs to
        // every unit rather than to this one.
        if (d.hasFlag((u32)NF_SYNTH)) return true;
        // …and so is a COMPILER-GENERATED class: `BlkImpl$N`, the `Blk$…`
        // shapes. `$` is the hex-literal prefix, so it cannot appear in a name
        // anybody wrote — an exact test, not a heuristic. They were already
        // being dropped here, but only because the node happened to carry no
        // position, while the reference published them. Stated outright on
        // both sides now: relying on a missing position for a decision this
        // load-bearing is how the two drifted apart in the first place.
        String* dn = d.name();
        if (dn != (String*)0 && dn.indexOfByte((u8)'$') != String.notFound())
            return true;
        // Writing one standard-library file's declarations: all but its own.
        if (gIfaceOnly != (Set*)0)
            return !gIfaceOnly.contains((Hashable*)f);
        return prelude.contains((Hashable*)f);
    }

    // libRuntime's interface: the standard-library files it provides
    // (`provides`, sorted), whose source a client then skips. Added to an
    // interface already written; absent, a library provides none.
    static String* withProvides(String* json, Array* names)
    {
        if (names == (Array*)0 || names.count() == (u32)0 || !json.hasPrefix(String.withCString("{")))
            return json;
        String* out = String.withCString("{\"provides\": [");
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1) {
            if (i > (u32)0) out.appendCString(", ");
            out.appendFormat("\"%s\"", IfaceWrite.esc((String*)names.get(i)).cString());
        }
        out.appendCString("],");
        out.append(json.substringFromByte((u32)1));
        // Canonical again (the key sorted into place), as the rest is.
        return JsonVal.canonical(out);
    }

    // libRuntime's interface: the standard-library files it carries for plugin
    // hosts and their plugins alone (#1853), and a hash of them
    // (`pluginShared`, `pluginSharedState`). A client does not import them for
    // naming libRuntime, and adopts their classes' slots only as a plugin host
    // or a plugin; such a unit that compiles one binds it to libRuntime's copy
    // where its hash (in `stdHashes`) is the client's.
    static String* withPluginShared(String* json, Array* names, String* state, Array* classes)
    {
        if (names == (Array*)0 || names.count() == (u32)0 || state == (String*)0 || !json.hasPrefix(String.withCString("{")))
            return json;
        String* out = String.withCString("{\"pluginShared\": [");
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1) {
            if (i > (u32)0) out.appendCString(", ");
            out.appendFormat("\"%s\"", IfaceWrite.esc((String*)names.get(i)).cString());
        }
        // …and the classes and protocols they declare, whose slots in
        // `ambientSlots` and `protocolSlots` only such a client adopts.
        out.appendCString("], \"pluginSharedClasses\": [");
        for (u32 i = (u32)0; classes != (Array*)0 && i < classes.count(); i = i + (u32)1) {
            if (i > (u32)0) out.appendCString(", ");
            out.appendFormat("\"%s\"", IfaceWrite.esc((String*)classes.get(i)).cString());
        }
        out.appendFormat("], \"pluginSharedState\": \"%s\",", IfaceWrite.esc(state).cString());
        out.append(json.substringFromByte((u32)1));
        return JsonVal.canonical(out);
    }

    // An xc library's interface: the standard-library files it compiles as its
    // own copies (the prelude, the kept-as-source ones), whose method bodies it
    // exports, each with the classes and the protocols it declares, as
    // `classes` and `protocols` write them (`bindable`, file name ->
    // {classes, protocols}). A client built from other sources of one of them
    // compares its own declarations with these, and where they agree binds the
    // library's bodies rather than compiling its own (#1762). An instantiation
    // (`Name$T`) is each image's own and is left out.
    static String* withBindable(String* json, Node* program, Set* files)
    {
        if (files == (Set*)0 || files.count() == (u32)0 || !json.hasPrefix(String.withCString("{")))
            return json;
        // The standard library's copies carry no effect summaries (#1589):
        // those describe the library's own functions, which its clients call.
        gIfacePure = (Map*)0;
        gIfaceOwnIdx = (Map*)0;
        Map* classesOf = new Map();
        Map* protosOf = new Map();
        Array* keys = new Array();
        for (u32 i = (u32)0; i < program.kidCount(); i = i + (u32)1) {
            Node* d = program.kid(i);
            String* f = d.file();
            bool proto = d.kind() == (u16)nkProtocolDecl;
            if (f == (String*)0 || !files.contains((Hashable*)f) || (d.kind() != (u16)nkClassDecl && !proto))
                continue;
            if (d.name() == (String*)0 || d.name().indexOfByte((u8)'$') != (u32)$FFFFFFFF)
                continue;
            u32 slash = f.lastIndexOfByte((u8)'/');
            String* key = slash == (u32)$FFFFFFFF ? f : f.substringFromByte(slash + (u32)1);
            if (classesOf.get((Hashable*)key) == (Object*)0) {
                classesOf.set((Hashable*)key, (Object*)new String());
                protosOf.set((Hashable*)key, (Object*)new String());
                keys.add((Object*)key);
            }
            String* s = (String*)(proto ? protosOf : classesOf).get((Hashable*)key);
            if (s.byteLength() > (u32)0)
                s.appendCString(", ");
            IfaceWrite.classDecl(s, d, !proto);
        }
        if (keys.count() == (u32)0)
            return json;
        String* out = String.withCString("{\"bindable\": {");
        for (u32 i = (u32)0; i < keys.count(); i = i + (u32)1) {
            String* k = (String*)keys.get(i);
            if (i > (u32)0) out.appendCString(", ");
            out.appendFormat("\"%s\": {\"classes\": [", IfaceWrite.esc(k).cString());
            out.append((String*)classesOf.get((Hashable*)k));
            out.appendCString("], \"protocols\": [");
            out.append((String*)protosOf.get((Hashable*)k));
            out.appendCString("]}");
        }
        out.appendCString("},");
        out.append(json.substringFromByte((u32)1));
        return IfaceWrite.genericPrunedCanonical(out);
    }

    // An xc library's interface: each standard-library file `bindable` lists,
    // with all it declares as an interface writes a module's own (classes,
    // protocols, functions, structs, typedefs, enums, globals, the classes'
    // slots) and its #defines (`bindableDecls`, file name -> those lists). A
    // client built from a copy of the file whose declarations differ takes
    // the file from here, as it takes a file a library provides, and calls
    // the library's code over the library's layouts (#1762). `files` is file
    // name -> its spellings, `defines` file name -> its macros.
    static String* withBindableDecls(String* json, Node* program, Vtable* vt, Array* cImports,
                                     Map* files, Map* defines)
    {
        if (files == (Map*)0 || files.count() == (u32)0 || !json.hasPrefix(String.withCString("{")))
            return json;
        gIfacePure = (Map*)0;
        gIfaceOwnIdx = (Map*)0;
        Array* names = files.allKeys();
        names.sort();
        // Not `categories`: a bindable file's classes are its own, and what a
        // module adds to an imported class is not that file's.
        u8* keys[11];
        keys[0] = (u8*)"typedefs"; keys[1] = (u8*)"enums"; keys[2] = (u8*)"structs";
        keys[3] = (u8*)"classes"; keys[4] = (u8*)"protocols"; keys[5] = (u8*)"functions";
        keys[6] = (u8*)"globals"; keys[7] = (u8*)"globalsExported"; keys[8] = (u8*)"methodSlots";
        keys[9] = (u8*)"protocolSlots"; keys[10] = (u8*)"blocks";
        String* out = String.withCString("{\"bindableDecls\": {");
        bool firstFile = true;
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1) {
            String* n = (String*)names.get(i);
            gIfaceOnly = (Set*)files.get((Hashable*)n);
            Array* defs = defines == (Map*)0 ? (Array*)0 : (Array*)defines.get((Hashable*)n);
            String* one = IfaceWrite.jsonWithState(program, vt, new Set(), cImports, (String*)0, (Array*)0,
                                                   (String*)0, (Map*)0, defs);
            gIfaceOnly = (Set*)0;
            JsonVal* r = JsonParser.parse(one);
            if (r == (JsonVal*)0)
                continue;
            String* body = new String();
            // A file that declares nothing has no entry.
            bool any = defs != (Array*)0 && defs.count() > (u32)0;
            for (u32 k = (u32)0; k < (u32)11; k = k + (u32)1) {
                JsonVal* v = r.member(keys[k]);
                if (v != (JsonVal*)0 && k != (u32)7 && v.count() > (u32)0) any = true;
            }
            if (!any)
                continue;
            for (u32 k = (u32)0; k < (u32)11; k = k + (u32)1) {
                JsonVal* v = r.member(keys[k]);
                if (v == (JsonVal*)0) continue;
                if (body.byteLength() > (u32)0) body.appendCString(", ");
                body.appendFormat("\"%s\": ", keys[k]);
                v.write(body);
            }
            if (defs != (Array*)0 && defs.count() > (u32)0) {
                if (body.byteLength() > (u32)0) body.appendCString(", ");
                body.appendCString("\"defines\": [");
                for (u32 k = (u32)0; k < defs.count(); k = k + (u32)1) {
                    if (k > (u32)0) body.appendCString(", ");
                    body.appendFormat("\"%s\"", IfaceWrite.esc((String*)defs.get(k)).cString());
                }
                body.appendCString("]");
            }
            if (!firstFile) out.appendCString(", ");
            firstFile = false;
            out.appendFormat("\"%s\": {", IfaceWrite.esc(n).cString());
            out.append(body);
            out.appendCString("}");
        }
        out.appendCString("},");
        out.append(json.substringFromByte((u32)1));
        return JsonVal.canonical(out);
    }

    // An xc library's interface: which of its declarations come from the
    // standard-library files it provides (`stdDecls`, name -> file), out of
    // `candidates`, kept to those the interface declares. A client sees one
    // only when it imports that file itself or something it sees names it:
    // the rest are the library's own business (#1674). Added to an interface
    // already written; absent, every declaration is public.
    static String* withStdDecls(String* json, Map* candidates)
    {
        if (candidates == (Map*)0 || candidates.count() == (u32)0 || !json.hasPrefix(String.withCString("{")))
            return json;
        JsonVal* root = JsonParser.parse(json);
        if (root == (JsonVal*)0 || root.kind() != (u8)5)
            return json;
        Set* declared = new Set();
        u8* lists[6];
        lists[0] = (u8*)"classes"; lists[1] = (u8*)"protocols"; lists[2] = (u8*)"functions";
        lists[3] = (u8*)"structs"; lists[4] = (u8*)"typedefs"; lists[5] = (u8*)"enums";
        for (u32 l = (u32)0; l < (u32)6; l = l + (u32)1) {
            JsonVal* a = root.member(lists[l]);
            for (u32 i = (u32)0; a != (JsonVal*)0 && i < a.count(); i = i + (u32)1) {
                String* n = a.at(i).memberStr((u8*)"name");
                if (n != (String*)0) declared.add((Hashable*)n);
            }
        }
        String* body = new String();
        Array* ks = candidates.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1) {
            String* k = (String*)ks.get(i);
            if (!declared.contains((Hashable*)k)) continue;
            if (body.byteLength() > (u32)0) body.appendCString(", ");
            body.appendFormat("\"%s\": \"%s\"", IfaceWrite.esc(k).cString(),
                              IfaceWrite.esc((String*)candidates.get((Hashable*)k)).cString());
        }
        if (body.byteLength() == (u32)0)
            return json;
        String* out = String.withCString("{\"stdDecls\": {");
        out.append(body);
        out.appendCString("},");
        out.append(json.substringFromByte((u32)1));
        return JsonVal.canonical(out);
    }

    // A library built with --par-devices=cpu (#1995): `"parDevices": "cpu"`,
    // so a program that links it takes the CPU lock too. As the reference.
    static String* withParCpu(String* json)
    {
        if (!json.hasPrefix(String.withCString("{")))
            return json;
        String* out = String.withCString("{\"parDevices\": \"cpu\",");
        out.append(json.substringFromByte((u32)1));
        return JsonVal.canonical(out);
    }

    // A library built of xc alone (#15): `"pure": true`, added to an
    // interface already written; absent, a library is taken to hold C.
    static String* withPure(String* json)
    {
        if (!json.hasPrefix(String.withCString("{")))
            return json;
        String* out = String.withCString("{\"pure\": true,");
        out.append(json.substringFromByte((u32)1));
        return JsonVal.canonical(out);
    }

    // A library's class-layout id (#1572), as "abi": its clients reference
    // __xcc_class_abi_<generation>_<id>, which it defines.
    static String* withAbi(String* json, String* id)
    {
        if (!json.hasPrefix(String.withCString("{")))
            return json;
        String* out = String.withCString("{\"abi\": \"");
        out.append(IfaceWrite.esc(id));
        out.appendCString("\",");
        out.append(json.substringFromByte((u32)1));
        return JsonVal.canonical(out);
    }

    static String* json(Node* program, Vtable* vt, Set* prelude, Array* cImports)
    {
        return IfaceWrite.jsonWithTable(program, vt, prelude, cImports, (String*)0);
    }

    // As json(), also naming the module's class table function (`classTable`,
    // for Object.newInstanceOfClass). The key is written only when there is a
    // table, so an interface without one reads exactly as before.
    static String* jsonWithTable(Node* program, Vtable* vt, Set* prelude, Array* cImports,
                                 String* classTable)
    {
        return IfaceWrite.jsonWithStd(program, vt, prelude, cImports, classTable, (Array*)0);
    }

    // As jsonWithTable(), naming the standard-library files the module was
    // built with (`stdImports`, bug 637, sorted): `prelude` then holds their
    // files too, so their classes are ambient and not exported, and a client
    // imports each as source. The key is written only when there are any.
    static String* jsonWithStd(Node* program, Vtable* vt, Set* prelude, Array* cImports,
                               String* classTable, Array* stdImports)
    {
        return IfaceWrite.jsonWithState(program, vt, prelude, cImports, classTable, stdImports, (String*)0, (Map*)0,
                                        (Array*)0);
    }

    // …and a library's standard-library state hash (`stdState`): a client
    // built from the same sources binds to its copy. Written only when given.
    // …and each of those files' own hash, by name (`stdHashes`), so a client
    // built from other sources can name the files that differ.
    // …and its own #defines (`defines`, Preprocessor.ownDefines), which a
    // client defines on importing it. Written only when there are any.
    static String* jsonWithState(Node* program, Vtable* vt, Set* prelude, Array* cImports,
                                 String* classTable, Array* stdImports, String* stdState,
                                 Map* stdHashes, Array* defines)
    {
        IfaceWrite.indexNames(program);
        String* out = new String();
        out.appendCString("{\n");
        // `throwsKnown` (#1438): this v3 interface records `throws`. One from
        // an xcc before that left it out, and its clients called a throwing
        // function as a plain one, so a reader refuses a v3 without it.
        out.appendCString("\"ifaceVersion\": 3, \"throwsKnown\": true, \"version\": 1,\n");

        // The names actually exported, collected as they are written: the slot
        // maps below are pruned to them, so the two can never disagree about
        // which classes this interface describes.
        Array* keptDecls  = new Array();     // the class NODES, for their slots
        Array* keptProtos = new Array();

        String* cats = new String();   // the `categories` records, comma-joined
        out.appendCString("\"classes\": [");
        bool first = true;
        for (u32 i = (u32)0; program != (Node*)0 && i < program.kidCount(); i = i + (u32)1) {
            Node* d = program.kid(i);
            if (d == (Node*)0 || d.kind() != (u16)nkClassDecl) continue;
            // Arrived through an IMPORT: it belongs to the library that owns
            // it. Re-exporting collides with that library's own record in any
            // client importing both.
            if (d.hasFlag((u32)NF_EXTERNAL)) {
                // …but what THIS module added to it is (2026-11-01): a
                // category's `final` and `static` methods, which no client can
                // override and so need no chain slot — a client calls their
                // symbols directly, as this module does. One that can be
                // overridden stays private: its chain shape is not in here.
                IfaceWrite.categoryOf(cats, d);
                continue;
            }
            if (IfaceWrite.ambient(d, prelude)) continue;
            if (!first) out.appendCString(",\n  ");
            first = false;
            keptDecls.add((Object*)d);
            IfaceWrite.classDecl(out, d, true);
        }
        out.appendCString("],\n");

        out.appendCString("\"protocols\": [");
        first = true;
        for (u32 i = (u32)0; program != (Node*)0 && i < program.kidCount(); i = i + (u32)1) {
            Node* d = program.kid(i);
            if (d == (Node*)0 || d.kind() != (u16)nkProtocolDecl) continue;
            if (d.hasFlag((u32)NF_EXTERNAL)) continue;
            if (IfaceWrite.ambient(d, prelude)) continue;
            if (!first) out.appendCString(",\n  ");
            first = false;
            keptProtos.add((Object*)IfaceWrite.nm(d.name()));
            IfaceWrite.classDecl(out, d, false);
        }
        out.appendCString("],\n");

        out.appendCString("\"functions\": [");
        first = true;
        for (u32 i = (u32)0; program != (Node*)0 && i < program.kidCount(); i = i + (u32)1) {
            Node* d = program.kid(i);
            if (d == (Node*)0 || d.kind() != (u16)nkFunctionDecl) continue;
            if (d.hasFlag((u32)NF_EXTERNAL)) continue;
            if (IfaceWrite.ambient(d, prelude)) continue;
            // NOT gated on `NF_EXTERN`. `extern` on a DEFINITION is §6's
            // target-neutral face — `extern u32 twice(u32 v) { … }` keeps its
            // mangled symbol and carries `exported` — and dropping every
            // extern-flagged node took those out of the interface with the
            // prototypes. The body test below is the one that separates them,
            // and it is sufficient: a prototype has no block whether or not it
            // is spelled `extern`.
            // Only DEFINED functions. A body-less declaration in a library's
            // own source is a prototype for something it IMPORTED — `printf`
            // and `abs` arrive that way through `#import <c>` — and publishing
            // one makes this library claim to export libc. A client importing
            // both then has two declarations of `printf` from two libraries.
            // A C import is not spelled `extern` either — it simply has no
            // block — so the body test is what catches both shapes.
            // …except, in a runtime library, a C prototype of one of its
            // provided files (#566): a client compiles the files that call it.
            bool proto = !IfaceWrite.hasBody(d);
            if (proto && (gIfaceProtoFiles == (Set*)0 || d.file() == (String*)0
                          || !gIfaceProtoFiles.contains((Hashable*)d.file().lastPathComponent()))) continue;
            // …but not one of the compiler's own hooks, declared in a provided
            // file and defined in each module (__xt_gpu_globals): declared in a
            // client it would say the par runtime is the client's, and a C
            // program's global arrays would go unregistered.
            if (proto && d.name() != (String*)0 && d.name().hasPrefix(String.withCString("__"))) continue;
            // Compiler-generated helpers (`_xtc_obj_conforms`, the XG-NIB
            // synthesis functions) are injected into EVERY module — per-module
            // implementation, not API. Exporting one makes a client see a
            // second declaration of the copy it already has.
            if (d.name() != (String*)0
                && d.name().hasPrefix(String.withCString("_xtc_"))
                // …but one a provided standard-library file defines (Object.xc's
                // _xtc_class_is and _xtc_class_find, which class-name tables
                // call) is the runtime library's to export (#566).
                && !(gIfaceProtoFiles != (Set*)0 && d.file() != (String*)0
                     && gIfaceProtoFiles.contains((Hashable*)d.file().lastPathComponent()))) continue;
            if (!first) out.appendCString(", ");
            first = false;
            out.appendCString("{");
            IfaceWrite.kv(out, "name", IfaceWrite.nm(d.name()), true);
            // The OVERLOAD-MANGLED symbol, exactly as `method()` above does it.
            // A free function's overloads were all published under the bare
            // name — three `show`s, one `symbol: "show"` — so a client either
            // failed to link or was silently handed whichever body the linker
            // picked. This is the SAME defect that was already fixed for
            // methods; it was fixed in one of the two places that spell the
            // rule, which is how a contract in two places drifts.
            IfaceWrite.kv(out, "symbol",
                          IfaceWrite.nm(d.sym() != (String*)0 ? d.sym() : d.name()), true);
            // An `extern` function passes a 16-bit float by C's convention,
            // so a client calls it that way (only said where it matters).
            if (d.hasFlag((u32)NF_EXTERN) && IfaceWrite.takesPack(d))
                IfaceWrite.kb(out, "extern", true, true);
            // A C prototype of a provided file (#566): declared, not defined here.
            if (proto)
                IfaceWrite.kb(out, "proto", true, true);
            // A bare class return is a reference unless the body returns an
            // instance; the lowering decided which from the body, and a client
            // sees no body. Written only when set.
            if (d.hasFlag((u32)NF_BYVALUE))
                IfaceWrite.kb(out, "byValue", true, true);
            // `throws`: a client passes the hidden error slot and tests it (#1438).
            if (d.hasFlag((u32)NF_THROWS))
                IfaceWrite.kb(out, "throws", true, true);
            if (d.hasSrc((u32)SRC_SECRET))
                IfaceWrite.kb(out, "secretResult", true, true);
            IfaceWrite.effects(out, IfaceWrite.nm(d.sym() != (String*)0 ? d.sym() : d.name()));
            if (!d.hasFlag((u32)NF_THROWS) && !d.hasFlag((u32)NF_VARARGS) && !d.hasFlag((u32)NF_BYVALUE))
                IfaceWrite.writes(out, IfaceWrite.nm(d.sym() != (String*)0 ? d.sym() : d.name()));
            IfaceWrite.kb(out, "varargs", d.hasFlag((u32)NF_VARARGS), true);
            IfaceWrite.genericReturns(out, d);
            IfaceWrite.params(out, d);
            IfaceWrite.returnsList(out, d);
        }
        out.appendCString("],\n");

        // The RESOLVED slot of every method of every exported class — where the
        // method actually dispatches, which is what a client needs. Not the
        // root labels: `Greeter.description` overrides `Object.description`,
        // so it answers at Object's slot, and publishing Greeter's own root
        // number would send a client's call somewhere else in the table.
        // Where each method a kept class declares actually DISPATCHES, keyed
        // the way the reference keys it: `_cls_<Class>_<mangled>`.
        //
        // Both halves were wrong before. The KEY was the plain method name, so
        // two overloads of one name collapsed onto a single entry. And the
        // VALUE came from the class's own slot table, which numbers a method
        // where it was DECLARED — but an override answers at the slot it
        // overrides, so `Data.description` is Object's slot, not a number in
        // Data's own range. A client adopts these numbers as authoritative (it
        // cannot re-derive them and agree by luck), so either mistake is a call
        // landing on the wrong method, not a formatting difference.
        //
        // `ifaceSlots` is sema's snapshot of exactly that — where a method
        // dispatches ON THE CLASS, taken before the protocol loop rewrites a
        // requirement's entry to the PROTOCOL's slot, which is a different
        // number in a table a class-typed call never indexes. A method with no
        // entry there overrides nothing, so its own root number is the answer,
        // and that one distinguishes overloads.
        out.appendCString("\"methodSlots\": {");
        bool sf = true;
        for (u32 i = (u32)0; i < keptDecls.count(); i = i + (u32)1) {
            Node* c = (Node*)keptDecls.get(i);
            Map* resolved = c.ifaceSlots();
            for (u32 k = (u32)0; k < c.kidCount(); k = k + (u32)1) {
                Node* m = c.kid(k);
                if (m == (Node*)0 || m.kind() != (u16)nkMethodDecl) continue;
                if (m.hasFlag((u32)NF_STATIC)) continue;     // no vtable slot
                // …nor a method SEMA SYNTHESISED. A subclass that declares no
                // `init` gets one whose body is nothing but the super chain
                // (`class_inherited_init.xc`), and it is an implementation
                // detail of this build, not part of the class's published
                // surface — the reference's slot map, which sema fills from
                // DECLARED methods, has no label for it. Publishing one told a
                // client the subclass had its own init to dispatch to.
                if (m.hasFlag((u32)NF_SYNTH)) continue;
                // `ifaceSlots` first: it is sema's answer to "where does this
                // method dispatch on THIS class", computed under whichever mode
                // the build is in. In a library build every instance method is
                // its own root and it says so; the label map holds the
                // inheritance-resolved number instead, which is a different
                // question and the wrong one to publish.
                //
                // The label map is the fallback for a method sema's snapshot
                // did not reach.
                // Resolve the method to the slot it ANSWERS at: walk to the
                // highest ancestor that declares a matching signature and take
                // that label's number. `Data.description` and
                // `ArArchive.description` both come out as Object's slot,
                // which is why the reference publishes 176 for both — in a
                // library build Object's own methods are numbered last, so the
                // shared slot is a high number rather than a low one.
                //
                // A non-overriding overload has no such ancestor and keeps its
                // own root: `Data.equals(Data*)` is 88 while
                // `Data.equals(Object*)` is Object's 177. That distinction is
                // the whole reason this walks signatures rather than names —
                // sema's per-class snapshot is keyed by the plain NAME and
                // gives both forms one answer.
                // SEMA'S OWN ANSWER FIRST. `ifaceSlots` is the snapshot of
                // "where does this method dispatch ON THIS CLASS", taken in
                // Sema before the protocol loop rewrites entries — which is
                // exactly the question a client asks. Re-deriving it with an
                // ancestor walk is what bug 117 was: the walk returns the
                // TOPMOST match, and the right answer is sometimes the class's
                // own root (`Vehicle.description` at 7, not Object's 4) and
                // sometimes an ancestor's (`Animal.description` at Object's 3),
                // with nothing in the class shape to tell them apart. Sema
                // already knows; asking it is not a heuristic.
                //
                // Only when the name is UNAMBIGUOUS, because that map is keyed
                // by the plain name and cannot separate overloads: it would
                // hand `Data.equals(Data*)` the slot belonging to
                // `equals(Object*)`. Overloads keep the walk.
                Object* sl = (Object*)0;
                if (resolved != (Map*)0 && m.name() != (String*)0) {
                    u32 sameName = (u32)0;
                    for (u32 q = (u32)0; q < c.kidCount(); q = q + (u32)1) {
                        Node* o = c.kid(q);
                        if (o == (Node*)0 || o.kind() != (u16)nkMethodDecl) continue;
                        if (o.name() != (String*)0 && o.name().equals(m.name()))
                            sameName = sameName + (u32)1;
                    }
                    // By SYMBOL first: the name map holds whichever root of
                    // that name the class saw last, and a class that overrides
                    // one overload of an inherited family (`C.f(double)` under
                    // `A.f(i32)`, `A.f(double)`) is still unique by name.
                    Map* rsyms = c.ifaceSymSlots();
                    if (sameName == (u32)1 && rsyms != (Map*)0) {
                        String* sym = String.withString(IfaceWrite.nm(c.name()));
                        sym.appendByte((u8)'$');
                        sym.append(m.sym() == (String*)0 ? m.name() : m.sym());
                        sl = rsyms.get((Hashable*)sym);
                    }
                    if (sameName == (u32)1 && sl == (Object*)0)
                        sl = resolved.get((Hashable*)m.name());
                }
                if (sl == (Object*)0)
                    sl = IfaceWrite.answeringSlot(program, vt, c, m);
                // …and a method can answer a PROTOCOL requirement instead of
                // an ancestor's method. `Object` declares only hash, equals and
                // description — `compare` and `copy` come from Comparable and
                // Copying — so no class walk can find their slot, and both went
                // missing from every interface the shipped compiler wrote.
                if (sl == (Object*)0)
                    sl = IfaceWrite.protocolSlot(program, vt, c, m);
                // PROTOCOL LAST, not first. Asking it first was measured:
                // ifacewrite-diff 772/1 -> 593/180. Most methods that CAN
                // answer a protocol requirement are still published at their
                // class slot; only `class_protocol`'s Sprite.draw wants the
                // protocol number, and one file does not outrank 179.
                // NO fall back to the plain-name map here. It is keyed by name,
                // so it hands `Data.equals(Data*)` the slot belonging to
                // `equals(Object*)` — publishing a slot for an overload that
                // participates in no dispatch at all. Absent is the answer.
                if (sl == (Object*)0) continue;
                String* lab = Vtable.label(IfaceWrite.nm(c.name()), m);
                if (!sf) out.appendCString(", ");
                sf = false;
                out.appendFormat("\"%s\": %ld", IfaceWrite.esc(lab).cString(),
                                 (i32)((Number*)sl).asU32());
            }
        }
        out.appendCString("}");
        out.appendCString(",\n");
        out.appendCString("\"protocolSlots\": {");
        if (vt != (Vtable*)0 && vt.protoSlots() != (Map*)0) {
            Array* ps = vt.protoSlots().allKeys();
            bool pf = true;
            for (u32 i = (u32)0; i < ps.count(); i = i + (u32)1) {
                String* pn = (String*)ps.get(i);
                // Only a protocol THIS interface declares. A protocol we merely
                // conform to belongs to whoever declared it, and its numbering
                // travels in that module's interface.
                bool mine = false;
                for (u32 j = (u32)0; j < keptProtos.count(); j = j + (u32)1)
                    if (((String*)keptProtos.get(j)).equals(pn)) mine = true;
                if (!mine) continue;
                Map* inner = (Map*)vt.protoSlots().get((Hashable*)pn);
                if (inner == (Map*)0) continue;
                if (!pf) out.appendCString(", ");
                pf = false;
                out.appendFormat("\"%s\": ", IfaceWrite.esc(pn).cString());
                IfaceWrite.slotObj(out, inner, (Array*)0);
            }
        }
        out.appendCString("},\n");

        // …and the slots this module assigned to classes it does NOT export:
        // the AMBIENT ones (String, Object, Array — the prelude). They are not
        // this library's declarations to publish, and 115 is right to keep them
        // out of `classes`. But the library still ASSUMED a vtable layout for
        // them, and under shared-everything wasm the object a client hands in
        // carries the CLIENT's table — so the library indexed slot 110 of a
        // 16-slot table (bug 091).
        //
        // A separate key on purpose: an ABI assumption, not an export. Merging
        // it into methodSlots would tell a client this library declares String.
        out.appendCString("\"ambientSlots\": {");
        {
            bool af = true;
            // `ownsLabel` takes class NAMES; keptDecls holds the class NODES.
            Array* keptNames = new Array();
            for (u32 i = (u32)0; i < keptDecls.count(); i = i + (u32)1)
                keptNames.add((Object*)IfaceWrite.nm(((Node*)keptDecls.get(i)).name()));
            // The SAME per-method resolution the kept-class loop above uses,
            // over the classes this module does NOT export. Deriving it from
            // `vt.slotByLabel()` instead was tried and produced a strict SUBSET
            // — 3 entries where the reference had 17 — because that map holds
            // ROOTS and the reference's holds roots AND the impl labels that
            // answer at them (`_cls_Array_copy` at Object's slot). Two writers
            // reading two different sources cannot agree by luck.
            for (u32 i = (u32)0; program != (Node*)0 && i < program.kidCount(); i = i + (u32)1) {
                Node* c = program.kid(i);
                if (c == (Node*)0 || c.kind() != (u16)nkClassDecl) continue;
                String* cn = IfaceWrite.nm(c.name());
                bool kept = false;
                for (u32 k = (u32)0; k < keptNames.count(); k = k + (u32)1)
                    if (((String*)keptNames.get(k)).equals(cn)) kept = true;
                if (kept) continue;                       // an export, above
                // …nor a COMPILER-GENERATED class. `BlkImpl$N` is a per-unit
                // ordinal, so its slot number means nothing to a client — the
                // same reason its declaration is not published. `$` is the
                // hex-literal prefix, so the test is exact.
                // A block's per-signature BASE class (`Blk$void`) is not an
                // ordinal: every module naming the signature makes the same
                // class, and a block made in one module is called in another
                // through its `invoke` slot. Published as the prelude's are.
                // As the reference.
                if (cn.indexOfByte((u8)'$') != String.notFound() && !cn.hasPrefix(String.withCString("Blk$"))) continue;
                for (u32 k = (u32)0; k < c.kidCount(); k = k + (u32)1) {
                    Node* m = c.kid(k);
                    if (m == (Node*)0 || m.kind() != (u16)nkMethodDecl) continue;
                    if (m.hasFlag((u32)NF_STATIC)) continue;
                    if (m.hasFlag((u32)NF_SYNTH)) continue;
                    Object* sl = IfaceWrite.answeringSlot(program, vt, c, m);
                    if (sl == (Object*)0)
                        sl = IfaceWrite.protocolSlot(program, vt, c, m);
                    if (sl == (Object*)0) continue;
                    String* lab = Vtable.label(cn, m);
                    if (!af) out.appendCString(", ");
                    af = false;
                    out.appendFormat("\"%s\": %ld", IfaceWrite.esc(lab).cString(),
                                     (i32)((Number*)sl).asU32());
                }
            }
        }
        out.appendCString("},\n");

        // Written empty rather than omitted: the reference emits these keys, and
        // a reader that expects them must not have to special-case our output.
        // Enums, structs, globals and typedefs. All four were hardcoded EMPTY,
        // so a client that imported a library could not name a single type it
        // declared: a `Rect` parameter in a published signature had its type
        // nowhere, and the client could not so much as declare one. The class
        // list alone is not an interface.
        out.appendCString("\"enums\": [");
        bool ef = true;
        for (u32 i = (u32)0; program != (Node*)0 && i < program.kidCount(); i = i + (u32)1) {
            Node* d = program.kid(i);
            if (d == (Node*)0 || d.kind() != (u16)nkEnumDecl) continue;
            if (d.hasFlag((u32)NF_EXTERNAL)) continue;
            if (IfaceWrite.ambient(d, prelude)) continue;
            // `$imported_constants` is the synthesised bucket holding the enum
            // constants THIS module imported from ITS libraries — a private
            // artefact of how it was built, not API. Publishing it made every
            // client fail outright: it synthesises a bucket of the same name
            // and sema rejects the duplicate enum.
            if (d.name() != (String*)0
                && d.name().equals(String.withCString("$imported_constants"))) continue;
            if (!ef) out.appendCString(", ");
            ef = false;
            out.appendCString("{");
            IfaceWrite.kv(out, "name", IfaceWrite.nm(d.name()), true);
            out.appendCString("\"members\": [");
            bool mf = true;
            for (u32 k = (u32)0; k < d.kidCount(); k = k + (u32)1) {
                Node* mem = d.kid(k);
                if (mem == (Node*)0 || mem.kind() != (u16)nkEnumMember) continue;
                if (!mf) out.appendCString(", ");
                mf = false;
                out.appendCString("{");
                IfaceWrite.kv(out, "name", IfaceWrite.nm(mem.name()), true);
                out.appendFormat("\"value\": %ld", (i32)mem.num());
                out.appendCString("}");
            }
            out.appendCString("]}");
        }
        out.appendCString("], \"structs\": [");
        bool stf = true;
        for (u32 i = (u32)0; program != (Node*)0 && i < program.kidCount(); i = i + (u32)1) {
            Node* d = program.kid(i);
            if (d == (Node*)0 || d.kind() != (u16)nkStructDecl) continue;
            if (d.hasFlag((u32)NF_EXTERNAL)) continue;
            if (IfaceWrite.ambient(d, prelude)) continue;
            if (d.name() == (String*)0 || d.name().byteLength() == (u32)0) continue;  // anonymous
            if (!stf) out.appendCString(", ");
            stf = false;
            out.appendCString("{");
            IfaceWrite.kv(out, "name", IfaceWrite.nm(d.name()), true);
            out.appendCString("\"fields\": [");
            bool ff = true;
            for (u32 k = (u32)0; k < d.kidCount(); k = k + (u32)1) {
                Node* f = d.kid(k);
                if (f == (Node*)0 || f.kind() != (u16)nkVariableDecl) continue;
                if (!ff) out.appendCString(", ");
                ff = false;
                out.appendCString("{");
                IfaceWrite.kv(out, "name", IfaceWrite.nm(f.name()), true);
                IfaceWrite.kv(out, "type", IfaceWrite.ty(f), false);
                out.appendCString("}");
            }
            out.appendCString("], ");
            IfaceWrite.kb(out, "packed", d.hasFlag((u32)NF_PACKED), false);
            out.appendCString("}");
        }
        // The public globals (#1635), each once (a global a library declares
        // in two of its files is one global): name, type and how it starts.
        // The library exports each, and a client declares it from here.
        out.appendCString("], \"globals\": [");
        bool gf = true;
        Set* gseen = new Set();
        for (u32 i = (u32)0; program != (Node*)0 && i < program.kidCount(); i = i + (u32)1) {
            Node* d = program.kid(i);
            if (!IfaceWrite.publicGlobal(d, prelude)) continue;
            if (gseen.contains((Hashable*)d.name())) continue;
            gseen.add((Hashable*)d.name());
            if (!gf) out.appendCString(", ");
            gf = false;
            out.appendCString("{");
            IfaceWrite.kv(out, "name", IfaceWrite.nm(d.name()), true);
            IfaceWrite.genericKv(out, d);
            IfaceWrite.kv(out, "type", IfaceWrite.ty(d), true);
            IfaceWrite.kv(out, "init", String.withCString(IfaceWrite.globalInit(d, program)), false);
            out.appendCString("}");
        }
        out.appendCString("], \"globalsExported\": true,\n");
        // A type ALIAS. `typedef struct {…} Foo;` is already covered by the
        // struct export, which names the type; this carries the plain
        // `typedef <type> <alias>;` form so a client can spell the alias too.
        out.appendCString("\"typedefs\": [");
        bool tf = true;
        for (u32 i = (u32)0; program != (Node*)0 && i < program.kidCount(); i = i + (u32)1) {
            Node* d = program.kid(i);
            if (d == (Node*)0 || d.kind() != (u16)nkTypedefDecl) continue;
            if (d.hasFlag((u32)NF_EXTERNAL)) continue;
            if (IfaceWrite.ambient(d, prelude)) continue;
            if (d.name() == (String*)0 || d.name().byteLength() == (u32)0) continue;
            if (d.op() == (String*)0 || d.op().byteLength() == (u32)0) continue;
            if (!tf) out.appendCString(", ");
            tf = false;
            out.appendCString("{");
            IfaceWrite.kv(out, "name", IfaceWrite.nm(d.name()), true);
            IfaceWrite.kv(out, "target", IfaceWrite.esc(d.op()), false);
            out.appendCString("}");
        }
        // The C libraries this module's `#import <X>` named. A client
        // re-imports each through its own DWARF reader rather than trusting
        // a copy of their types here.
        out.appendCString("], \"cImports\": [");
        for (u32 i = (u32)0; cImports != (Array*)0 && i < cImports.count(); i = i + (u32)1) {
            if (i > (u32)0) out.appendCString(", ");
            out.appendFormat("\"%s\"", IfaceWrite.esc((String*)cImports.get(i)).cString());
        }
        out.appendCString("]");
        // Categories on imported classes, only when there are any, so an
        // interface without them reads exactly as before.
        if (cats.byteLength() > (u32)0) {
            out.appendCString(", \"categories\": [");
            out.append(cats);
            out.appendCString("]");
        }
        if (classTable != (String*)0 && classTable.byteLength() > (u32)0)
            out.appendFormat(", \"classTable\": \"%s\"", IfaceWrite.esc(classTable).cString());
        if (stdImports != (Array*)0 && stdImports.count() > (u32)0) {
            out.appendCString(", \"stdImports\": [");
            for (u32 i = (u32)0; i < stdImports.count(); i = i + (u32)1) {
                if (i > (u32)0) out.appendCString(", ");
                out.appendFormat("\"%s\"", IfaceWrite.esc((String*)stdImports.get(i)).cString());
            }
            out.appendCString("]");
        }
        if (stdState != (String*)0 && stdState.byteLength() > (u32)0)
            out.appendFormat(", \"stdState\": \"%s\"", IfaceWrite.esc(stdState).cString());
        if (stdHashes != (Map*)0 && stdHashes.count() > (u32)0) {
            Array* ks = stdHashes.allKeys();
            ks.sort();
            out.appendCString(", \"stdHashes\": {");
            for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1) {
                if (i > (u32)0) out.appendCString(", ");
                out.appendFormat("\"%s\": \"%s\"", IfaceWrite.esc((String*)ks.get(i)).cString(),
                                 IfaceWrite.esc((String*)stdHashes.get((Hashable*)ks.get(i))).cString());
            }
            out.appendCString("}");
        }
        if (defines != (Array*)0 && defines.count() > (u32)0) {
            out.appendCString(", \"defines\": [");
            for (u32 i = (u32)0; i < defines.count(); i = i + (u32)1) {
                if (i > (u32)0) out.appendCString(", ");
                out.appendFormat("\"%s\"", IfaceWrite.esc((String*)defines.get(i)).cString());
            }
            out.appendCString("]");
        }
        // The block signatures its types name (#1622). Only when there are any.
        IfaceWrite.blockSignatures(out, program);
        out.appendCString("\n");
        out.appendCString("}\n");
        IfaceWrite.indexNames((Node*)0);
        return IfaceWrite.genericPrunedCanonical(out);
    }
}
