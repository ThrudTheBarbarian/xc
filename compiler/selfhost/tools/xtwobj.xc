// xtwobj.xc — dumps a wasm32 relocatable object as WasmObj reads it (#1092):
// its imports, functions, data segments, symbols and relocations, to check
// the reader against wasm-objdump.
//
//   xtwobj <object.o>                 the dump
//   xtwobj --wat <object.o> <out.wasm> a standalone module of it: its
//       functions decoded to the back end's text (WasmObjText) and assembled
//       by xcc's assembler, its data placed at the offsets clang wrote, its
//       undefined functions imported from "env"
#import "Foundation.xc"
#import "Files.xc"
#import "Stdio.xc"
#import "Process.xc"
#import <WasmObj>
#import <WasmObjText>
#import <Wasm>

// The standalone module's table: the element list's functions from slot 1.
class TestResolver : WasmObjResolver
    {
    WasmObj* o;
    u32 tableSlot(WasmObj* ob, u32 sym)
        {
        WasmObjSym* s = (WasmObjSym*)ob.syms().get(sym);
        for (u32 i = (u32)0; i < ob.tableFuncs().count(); i = i + (u32)1)
            if (((Number*)ob.tableFuncs().get(i)).asU32() == s.index)
                return i + (u32)1;
        return (u32)0;
        }
    String* globalName(WasmObj* ob, u32 sym)
        {
        return String.withCString("$__sp");
        }
    }

// The data bytes as a WAT string, with each R_WASM_*_I32 relocation in them
// filled in.
String* dataText(WasmObj* o, WasmObjSeg* s, WasmObjResolver* r)
    {
    u8* b = new u8[s.len + (u32)1];
    for (u32 i = (u32)0; i < s.len; i = i + (u32)1)
        b[i] = o.bytes()[s.start + i];
    for (u32 i = (u32)0; i < o.dataRelocs().count(); i = i + (u32)1)
        {
        WasmObjReloc* rl = (WasmObjReloc*)o.dataRelocs().get(i);
        if (rl.at < s.start || rl.at >= s.start + s.len)
            continue;
        u32 v = (u32)0;
        if (rl.type == (u32)WOBJ_R_MEMORY_ADDR_I32)
            v = r.dataAddr(o, rl.index) + (u32)rl.addend;
        else if (rl.type == (u32)WOBJ_R_TABLE_INDEX_I32)
            v = r.tableSlot(o, rl.index);
        else
            continue;
        u32 at = rl.at - s.start;
        for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
            b[at + k] = (u8)((v >> ((u32)8 * k)) & (u32)$FF);
        }
    String* t = String.withCString("\"");
    for (u32 i = (u32)0; i < s.len; i = i + (u32)1)
        t.appendFormat("\\%02x", (u32)b[i]);
    t.appendCString("\"");
    delete b;
    return t;
    }

i32 watMode(WasmObj* o, String* outPath)
    {
    TestResolver* r = new TestResolver();
    WasmObjText* tx = new WasmObjText(o, r);
    String* m = String.withCString("(module\n");
    for (u32 i = (u32)0; i < o.syms().count(); i = i + (u32)1)
        {
        WasmObjSym* s = (WasmObjSym*)o.syms().get(i);
        if (s.kind != (u32)WOBJ_SYM_FUNCTION || s.defined())
            continue;
        u32 seen = (u32)0;
        for (u32 k = (u32)0; k < o.imports().count(); k = k + (u32)1)
            {
            WasmObjImport* im = (WasmObjImport*)o.imports().get(k);
            if (im.kind != (u32)0)
                continue;
            if (seen == s.index)
                m.appendFormat("  (import \"%s\" \"%s\" (func $%s%s))\n",
                               im.module.equals(String.withCString("env")) ? "env" : im.module.cString(),
                               im.field.cString(), o.symName(s).cString(),
                               tx.signature((WasmObjType*)o.types().get(im.type)).cString());
            seen = seen + (u32)1;
            }
        }
    for (u32 i = (u32)0; i < o.types().count(); i = i + (u32)1)
        m.appendFormat("  (type $wobj_t%u (func%s))\n", i, tx.signature((WasmObjType*)o.types().get(i)).cString());
    m.appendCString("  (memory (export \"memory\") 4)\n");
    m.appendCString("  (global $__sp (export \"__sp\") (mut i32) (i32.const 131072))\n");
    bool tableImported = false;
    for (u32 k = (u32)0; k < o.imports().count(); k = k + (u32)1)
        if (((WasmObjImport*)o.imports().get(k)).kind == (u32)1)
            tableImported = true;
    if (o.tableFuncs().count() == (u32)0 && tableImported)
        m.appendCString("  (table 1 funcref)\n");
    if (o.tableFuncs().count() > (u32)0)
        {
        m.appendFormat("  (table %u funcref)\n  (elem (i32.const 1)", o.tableFuncs().count() + (u32)1);
        for (u32 i = (u32)0; i < o.tableFuncs().count(); i = i + (u32)1)
            {
            u32 fi = ((Number*)o.tableFuncs().get(i)).asU32();
            for (u32 k = (u32)0; k < o.syms().count(); k = k + (u32)1)
                {
                WasmObjSym* s = (WasmObjSym*)o.syms().get(k);
                if (s.kind == (u32)WOBJ_SYM_FUNCTION && s.index == fi)
                    {
                    m.appendFormat(" $%s", o.symName(s).cString());
                    break;
                    }
                }
            }
        m.appendCString(")\n");
        }
    for (u32 i = (u32)0; i < o.syms().count(); i = i + (u32)1)
        {
        WasmObjSym* s = (WasmObjSym*)o.syms().get(i);
        if (s.kind != (u32)WOBJ_SYM_FUNCTION || !s.defined())
            continue;
        String* nm = o.symName(s);
        String* f = tx.function(s.index - o.importFuncs(), String.withFormat("$%s", nm.cString()),
                                s.local() ? (string)0 : nm.cString());
        if (f == (String*)0)
            {
            Stdio.printf("xtwobj: %s: %s\n", nm.cString(), tx.why().cString());
            return (i32)1;
            }
        m.append(f);
        }
    for (u32 i = (u32)0; i < o.segs().count(); i = i + (u32)1)
        {
        WasmObjSeg* s = (WasmObjSeg*)o.segs().get(i);
        m.appendFormat("  (data (i32.const %u) %s)\n", s.offset, dataText(o, s, r).cString());
        }
    m.appendCString(")\n");
    Files.writeText(outPath.appending(String.withCString(".wat")), m);
    WasmWriter* w = new WasmWriter();
    Data* bin = w.moduleFromWat(m);
    if (bin == (Data*)0)
        {
        Stdio.printf("xtwobj: the assembler refused it: %s\n", w.why() == 0 ? (u8*)"?" : w.why().cString());
        return (i32)1;
        }
    Files.writeData(outPath, bin);
    return (i32)0;
    }

i32 main(void)
    {
    if (Process.argumentCount() < (u32)2)
        {
        Stdio.printf("xtwobj: give a wasm32 object\n");
        return (i32)1;
        }
    bool wat = Process.argument((u32)1).equals(String.withCString("--wat"));
    Data* d = Files.readData(Process.argument(wat ? (u32)2 : (u32)1));
    if (d == (Data*)0)
        {
        Stdio.printf("xtwobj: cannot read it\n");
        return (i32)1;
        }
    WasmObj* o = new WasmObj();
    if (!o.parse(d))
        {
        Stdio.printf("xtwobj: %s\n", o.why().cString());
        return (i32)1;
        }
    if (wat)
        return watMode(o, Process.argument((u32)3));
    Stdio.printf("types %u, imports %u (functions %u, globals %u), functions %u, segments %u\n",
                 o.types().count(), o.imports().count(), o.importFuncs(), o.importGlobals(),
                 o.funcs().count(), o.segs().count());
    for (u32 i = (u32)0; i < o.imports().count(); i = i + (u32)1)
        {
        WasmObjImport* im = (WasmObjImport*)o.imports().get(i);
        Stdio.printf("import %s.%s kind %u type %u\n", im.module.cString(), im.field.cString(), im.kind, im.type);
        }
    for (u32 i = (u32)0; i < o.funcs().count(); i = i + (u32)1)
        {
        WasmObjFunc* f = (WasmObjFunc*)o.funcs().get(i);
        Stdio.printf("func %u type %u body [%u, %u)\n", i + o.importFuncs(), f.type, f.start, f.end);
        }
    for (u32 i = (u32)0; i < o.segs().count(); i = i + (u32)1)
        {
        WasmObjSeg* s = (WasmObjSeg*)o.segs().get(i);
        Stdio.printf("segment %u %s offset %u size %u align %u\n", i,
                     s.name != (String*)0 ? s.name.cString() : (u8*)"-", s.offset, s.len, s.align);
        }
    for (u32 i = (u32)0; i < o.syms().count(); i = i + (u32)1)
        {
        WasmObjSym* s = (WasmObjSym*)o.syms().get(i);
        Stdio.printf("symbol %u kind %u flags %u %s", i, s.kind, s.flags, o.symName(s).cString());
        if (s.kind == (u32)WOBJ_SYM_DATA && s.defined())
            Stdio.printf(" seg %u off %u size %u", s.seg, s.off, s.size);
        else
            Stdio.printf(" index %u", s.index);
        Stdio.printf("\n");
        }
    for (u32 i = (u32)0; i < o.dataRelocs().count(); i = i + (u32)1)
        {
        WasmObjReloc* r = (WasmObjReloc*)o.dataRelocs().get(i);
        Stdio.printf("reloc type %u at %u index %u addend %d\n", r.type, r.at, r.index, r.addend);
        }
    return (i32)0;
    }
