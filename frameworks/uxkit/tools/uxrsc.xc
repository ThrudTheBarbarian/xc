// uxrsc — JSON forms (UXRSC-JSON.md) to .rsc documents.
//
//   uxrsc compile Pairing.rsc.json -o Pairing.rsc
//   uxrsc check Pairing.rsc.json
//   uxrsc decompile Pairing.rsc -o Pairing.rsc.json   (what the .rsc says; the JSON's comments are not in it)
//
// Errors go to stderr as "file:line: id: what" and the exit status is 1; a usage mistake is 2.
#import <Stdio.xc>
#import "Foundation.xc"
#import "Files.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"
#import "UXRscRead.xc"

i32 usage(void)
    {
    Stdio.error(String.withCString("usage: uxrsc compile <form.json> -o <form.rsc>"));
    Stdio.error(String.withCString("       uxrsc check <form.json>"));
    Stdio.error(String.withCString("       uxrsc decompile <form.rsc> -o <form.json>"));
    return (i32)2;
    }
i32 main(i32 argc, u8** argv)
    {
    if (argc < (i32)3)
        {
        return usage();
        }
    String* cmd = String.withCString(argv[1]);
    String* inPath = String.withCString(argv[2]);
    String* out = (String*)0;
    for (i32 i = (i32)3; i + (i32)1 < argc; i = i + (i32)1)
        {
        if (String.withCString(argv[i]).equals(String.withCString("-o")))
            {
            out = String.withCString(argv[i + (i32)1]);
            }
        }
    if (cmd.equals(String.withCString("decompile")))
        {
        Data* raw = Files.readData(inPath);
        UXRscDoc* d = raw != (Data*)0 ? UXRscReader.read(raw.bytes(), (i32)raw.length()) : (UXRscDoc*)0;
        if (d == (UXRscDoc*)0 || out == (String*)0)
            {
            Stdio.error(String.withFormat("%s: cannot read it as an .rsc", inPath.cString()));
            return d == (UXRscDoc*)0 ? (i32)1 : usage();
            }
        String* json = (String*)0;
        try
            {
            json = JSON.stringifyPretty((Object*)UXRscJson.decompile(d));
            }
        catch (JSONError e)
            {
            Stdio.error(e.message());
            return (i32)1;
            }
        if (!Files.writeText(out, json))
            {
            Stdio.error(String.withFormat("%s: cannot write it", out.cString()));
            return (i32)1;
            }
        return (i32)0;
        }
    bool compiling = cmd.equals(String.withCString("compile"));
    if (!compiling && !cmd.equals(String.withCString("check")))
        {
        return usage();
        }
    if (compiling && out == (String*)0)
        {
        return usage();
        }
    String* text = Files.readText(inPath);
    if (text == (String*)0)
        {
        Stdio.error(String.withFormat("%s: cannot read it", inPath.cString()));
        return (i32)1;
        }
    UXRscJson* c = new UXRscJson();
    bool ok = c.compile(text, inPath);
    for (u32 i = (u32)0; i < c.errors.count(); i = i + (u32)1)
        {
        Stdio.error((String*)c.errors.get(i));
        }
    if (!ok)
        {
        return (i32)1;
        }
    if (compiling)
        {
        Data* bytes = UXRscWriter.write(c.doc);
        if (bytes == (Data*)0 || !Files.writeData(out, bytes))
            {
            Stdio.error(String.withFormat("%s: cannot write it", out.cString()));
            return (i32)1;
            }
        }
    return (i32)0;
    }
