// app.xc — Files on wasm32 (#1808): a directory made, text written, appended
// and read back, bytes written and read, a size, what exists and what does
// not. Under node the files are the working directory's; in a browser's
// worker run loop, the Origin Private File System's; through a page's
// file-system worker, the same. One line per step.
#use Stdio
#import "Files.xc"
#import "Data.xc"

void say(u8* what, bool ok)
    {
    Stdio.printf("%s: %s\n", what, ok ? "yes" : "no");
    }

i32 main(void)
    {
    String* dir = String.withCString("xcfiles");
    String* a = String.withCString("xcfiles/a.txt");
    String* b = String.withCString("xcfiles/b.bin");
    Files.createDirectory(dir);
    say("directory exists", Files.exists(dir));
    say("write text", Files.writeText(a, String.withCString("alpha\n")));
    say("append text", Files.appendText(a, String.withCString("beta\n")));
    String* t = Files.readText(a);
    Stdio.printf("read text: %s", t == 0 ? "(none)\n" : t.cString());
    Data* d = new Data();
    for (u32 i = (u32)0; i < (u32)300000; i = i + (u32)1)
        d.appendByte((u8)(i * (u32)7));
    say("write bytes", Files.writeData(b, d));
    Data* r = Files.readData(b);
    bool same = r != 0 && r.length() == d.length();
    for (u32 i = (u32)0; same && i < d.length(); i = i + (u32)1)
        same = r.bytes()[i] == d.bytes()[i];
    say("read bytes back", same);
    say("a.txt exists", Files.exists(a));
    say("a.txt exists exactly", Files.existsExact(a));
    say("nothing.txt exists", Files.exists(String.withCString("xcfiles/nothing.txt")));
    say("nothing.txt reads as missing", Files.readText(String.withCString("xcfiles/nothing.txt")) == 0);
    return 0;
    }
