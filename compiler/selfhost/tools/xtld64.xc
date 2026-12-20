// xtld64.xc — assemble an arm64 `.s` and write a Mach-O executable.
// =================================================================
//
//   xtld64 <input.s> <output>
//
// The self-hosted counterpart of `xtcln-arm64`: no clang, no system `as`, no
// `codesign`. The input already has the runtime crt prepended by the driver, so
// the entry is `_xtc_start`, falling back to `_main` for a program built
// without it.

#import "Foundation.xc"
#import "Stdio.xc"
#import "Files.xc"
#import "Process.xc"
#import <U64>
#import <Arm64Asm>
#import <SectionBytes>
#import "Arm64AsmDefs.xc"
#import <MachO>
#import "MachODefs.xc"
#import <MachOObject>
#import "MachOObjectDefs.xc"
#import <MachOLink>

void main(void)
    {
    if (Process.argumentCount() < (u32)3)
        {
        Stdio.printf("usage: xtld64 <input.s> <output>\n");
        Process.exit((i32)2);
        return;
        }
    String* inPath = Process.argument((u32)1);
    String* outPath = Process.argument((u32)2);
    // `-platform macos|ios|ios-sim` after the two paths — same stamp flag the
    // reference linker takes (iOS.md Stage 0).
    String* platform = 0;
    for (u32 ai = (u32)3; ai + (u32)1 < Process.argumentCount(); ai = ai + (u32)1)
        {
        if (Process.argument(ai).equals(String.withCString("-platform")))
            platform = Process.argument(ai + (u32)1);
        }

    String* src = Files.readText(inPath);
    if (src == 0)
        {
        Stdio.printf("xtld64: cannot read '%s'\n", inPath.cString());
        Process.exit((i32)1);
        return;
        }

    Arm64Asm* a = new Arm64Asm();
    a.assemble(src);
    Array* bssCommons = a.takeCommons(); // bug 642: __bss, not __data (storage after the mod-init tail)
    if (a.failed())
        {
        Stdio.printf("xtld64: assembly failed: %s\n", a.why().cString());
        Process.exit((i32)1);
        return;
        }

    Object* entry = a.symbols().get((Hashable*)String.withCString("_xtc_start"));
    if (entry == (Object*)0)
        entry = a.symbols().get((Hashable*)String.withCString("_main"));
    if (entry == (Object*)0)
        {
        Stdio.printf("xtld64: no entry symbol (_xtc_start / _main)\n");
        Process.exit((i32)1);
        return;
        }

    // Bug 066: place the __mod_init_func pointer array at the END of __data and
    // shift its fixups to match, so the writer can describe that tail with an
    // S_MOD_INIT_FUNC_POINTERS section. It goes last because the reference
    // linker also appends every object's and archive's data before it, and the
    // two have to agree byte for byte.
    SectionBytes* dataBytes = a.dataBytes();
    Array* fixups = a.fixups();
    // The class tables' run becomes the __xt_vtbl section (#34), as the
    // reference linker lays it out: before the mod-init tail.
    Array* mObjc = new Array();
    MachOLink.addVtblRuns(a.symbols(), mObjc);
    Array* objcSects = MachOLink.repartitionObjc(dataBytes, mObjc, a.symbols(), a.dataSyms(), fixups);
    a.largeInitsFirst();   // the large globals' constructors first (#646)
        u32 miLen = a.modInitBytes().length();
    if (miLen > (u32)0)
        {
        dataBytes.padTo((u32)8);
        u32 base = dataBytes.length();
        dataBytes.append(a.modInitBytes());
        for (u32 i = (u32)0; i < a.modInitFixups().count(); i = i + (u32)1)
            {
            Arm64Fixup* f = (Arm64Fixup*)a.modInitFixups().get(i);
            fixups.add((Object*)Arm64Fixup.make(base + f.offset(), f.kind(),
                                                f.symbol(), f.scale()));
            }
        }

    // After the mod-init tail, so the __bss symbols sit past the data (642).
    if (Arm64Asm.bssEnd64(bssCommons, dataBytes, a.symbols()) > (u64)$FFFFFFFF)
        {
        Stdio.printf("xtld64: global data past 4 GB in the executable (#1780)\n");
        Process.exit((i32)1);
        return;
        }
    u32 bssLen = Arm64Asm.allocateBss(bssCommons, dataBytes, a.symbols(), a.dataSyms());
    MachO* m = new MachO();
    if (platform != 0)
        m.setApplePlatform(platform);
    m.executable(a.textBytes(), ((Number*)entry).asU32(), a.symbols(),
                 dataBytes, a.dataSyms(), fixups, miLen, objcSects, bssLen);

    Data* d = m.bytes();
    if (!Files.writeData(outPath, d))
        {
        Stdio.printf("xtld64: cannot write '%s'\n", outPath.cString());
        Process.exit((i32)1);
        return;
        }
    Files.setExecutable(outPath);
    }
