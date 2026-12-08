// xtwobj.xc — dumps a wasm32 relocatable object as WasmObj reads it (#1092):
// its imports, functions, data segments, symbols and relocations, to check
// the reader against wasm-objdump.
//
//   xtwobj <object.o>
#import "Foundation.xc"
#import "Files.xc"
#import "Stdio.xc"
#import "Process.xc"
#import "WasmObj.xc"

i32 main(void)
    {
    if (Process.argumentCount() < (u32)2)
        {
        Stdio.printf("xtwobj: give a wasm32 object\n");
        return (i32)1;
        }
    Data* d = Files.readData(Process.argument((u32)1));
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
