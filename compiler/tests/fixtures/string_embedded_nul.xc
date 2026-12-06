// A String holding an embedded NUL (Data.stringValue() of binary bytes) is
// copied whole (#1051): lowercased() and uppercased() copied it only up to
// the NUL and then walked its full length, writing past the copy's
// allocation; caseInsensitiveCompare and equalsIgnoringCase call them, and
// copy() cut the string short. Each result keeps every byte.
#import "Foundation.xc"
#import "Stdio.xc"
void show(String* what, String* s)
    {
    Stdio.printf("%s: %u [", what.cString(), s.byteLength());
    u8* b = s.cString();
    for (u32 i = 0; i < s.byteLength(); i++)
        {
        if (b[i] == (u8)0)
            Stdio.printf("\\0");
        else
            Stdio.printf("%c", (u32)b[i]);
        }
    Stdio.printf("]\n");
    }
i32 main(void)
    {
    u8 raw[12] = { (u8)'A', (u8)'b', (u8)'C', (u8)0, (u8)'D', (u8)'e', (u8)'F', (u8)'g', (u8)'H', (u8)'i', (u8)'J', (u8)'k' };
    String* s = Data.withBytes(raw, (u32)12).stringValue();
    show(String.withCString("source"), s);
    show(String.withCString("lowercased"), s.lowercased());
    show(String.withCString("uppercased"), s.uppercased());
    show(String.withCString("copy"), s.copy());
    show(String.withCString("withString"), String.withString(s));
    String* t = Data.withBytes(raw, (u32)12).stringValue();
    Stdio.printf("equalsIgnoringCase itself: %s\n", s.equalsIgnoringCase(t) ? "yes" : "no");
    Stdio.printf("caseInsensitiveCompare upper: %d\n", (i32)s.caseInsensitiveCompare(s.uppercased()));
    return (i32)0;
    }
