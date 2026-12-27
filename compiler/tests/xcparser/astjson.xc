// astjson.xc — emit-ast.sh's client of libXcParser: the JSON of the tree the
// library parses from a file's preprocessed text (`xcc -E`), keeping the
// declarations from the file, for comparison with `xcc --emit-ast`.
//
//   astjson <preprocessed text> <the source file's name, as the compile gave it>
#import "Stdio.xc"
#import "Files.xc"
#import "Process.xc"
#import <XcParser>

i32 main(void)
{
    if (Process.argumentCount() < (u32)3)
        {
        Stdio.printf("usage: astjson <preprocessed> <file>\n");
        return 2;
        }
    String* text = Files.readText(Process.argument(1));
    if (text == nil)
        {
        Stdio.printf("astjson: cannot read %s\n", Process.argument(1).cString());
        return 2;
        }
    String* file = Process.argument(2);
    XcParse* p = XcParser.parse(text, file);
    Stdio.printf("%s", p.json(file).cString());
    return p.ok() ? 0 : 1;
}
