// uxrsc — JSON forms (UXRSC-JSON.md) to .rsc documents.
//
//   uxrsc compile Pairing.rsc.json -o Pairing.rsc
//   uxrsc check Pairing.rsc.json [--widths 320,768,1280]   (and lay each form out at those widths)
//   uxrsc decompile Pairing.rsc -o Pairing.rsc.json   (what the .rsc says; the JSON's comments are not in it)
//
// Errors go to stderr as "file:line: id: what" and the exit status is 1; a usage mistake is 2.
#import <Stdio.xc>
#import "Foundation.xc"
#import "Files.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"
#import "UXRscRead.xc"

// A line on stderr.
void say(String* s)
    {
    String* line = s.copy();
    line.appendCString("\n");
    Stdio.error(line);
    }
i32 usage(void)
    {
    say(String.withCString("usage: uxrsc compile <form.json> -o <form.rsc>"));
    say(String.withCString("       uxrsc check <form.json> [--widths 320,768,1280] [--strings en.json]"));
    say(String.withCString("       uxrsc decompile <form.rsc> -o <form.json>"));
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
    Array<Number>* widths = new Array();
    for (i32 i = (i32)3; i + (i32)1 < argc; i = i + (i32)1)
        {
        if (String.withCString(argv[i]).equals(String.withCString("--strings")))
            {
            // the app's strings, so text is measured (and shown) as it reads, not as its key
            Data* sd = Files.readData(String.withCString(argv[i + (i32)1]));
            if (sd == (Data*)0 || !UXStrings.loadJSON((u8*)"en", sd))
                {
                say(String.withFormat("%s: cannot read it as a strings file", argv[i + (i32)1]));
                return (i32)2;
                }
            }
        if (String.withCString(argv[i]).equals(String.withCString("-o")))
            {
            out = String.withCString(argv[i + (i32)1]);
            }
        if (String.withCString(argv[i]).equals(String.withCString("--widths")))
            {
            // a comma-separated list of whole numbers
            u8* p = argv[i + (i32)1];
            i32 v = (i32)0;
            bool any = false;
            for (i32 k = (i32)0; ; k = k + (i32)1)
                {
                u8 ch = p[k];
                if (ch >= (u8)48 && ch <= (u8)57)
                    {
                    v = v * (i32)10 + (i32)(ch - (u8)48);
                    any = true;
                    continue;
                    }
                if (any)
                    {
                    widths.add(Number.withI64((i64)v));
                    }
                v = (i32)0;
                any = false;
                if (ch == (u8)0)
                    {
                    break;
                    }
                }
            }
        }
    if (cmd.equals(String.withCString("decompile")))
        {
        Data* raw = Files.readData(inPath);
        UXRscDoc* d = raw != (Data*)0 ? UXRscReader.read(raw.bytes(), (i32)raw.length()) : (UXRscDoc*)0;
        if (d == (UXRscDoc*)0 || out == (String*)0)
            {
            say(String.withFormat("%s: cannot read it as an .rsc", inPath.cString()));
            return d == (UXRscDoc*)0 ? (i32)1 : usage();
            }
        String* json = (String*)0;
        try
            {
            json = JSON.stringifyPretty((Object*)UXRscJson.decompile(d));
            }
        catch (JSONError e)
            {
            say(e.message());
            return (i32)1;
            }
        if (!Files.writeText(out, json))
            {
            say(String.withFormat("%s: cannot write it", out.cString()));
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
        say(String.withFormat("%s: cannot read it", inPath.cString()));
        return (i32)1;
        }
    UXRscJson* c = new UXRscJson();
    bool ok = c.compile(text, inPath);
    if (ok && widths.count() > (u32)0)
        {
        c.checkWidths(widths);
        ok = c.errors.count() == (u32)0;
        }
    for (u32 i = (u32)0; i < c.errors.count(); i = i + (u32)1)
        {
        say((String*)c.errors.get(i));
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
            say(String.withFormat("%s: cannot write it", out.cString()));
            return (i32)1;
            }
        }
    return (i32)0;
    }
