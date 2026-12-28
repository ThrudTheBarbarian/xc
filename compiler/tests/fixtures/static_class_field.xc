// static_class_field.xc — a static field reached as Class.field (#1991):
// read, written, op=, ++ and & inside its class; a public static and an
// internal static used from outside the class; an inherited static through
// the subclass's name; and a static reached through an instance.
#import "Stdio.xc"

class Hits
    {
    public static u32 count;
    internal static u32 misses;
    static u32 hidden;
    static u32 viaClass(void) { return Hits.count; }
    static void bump(void)
        {
        Hits.count = Hits.count + (u32)1;
        Hits.count += (u32)2;
        Hits.count++;
        ++Hits.count;
        u32* p = &Hits.count;
        *p = *p + (u32)10;
        Hits.hidden = Hits.hidden + (u32)7;
        }
    static u32 hiddenValue(void) { return Hits.hidden; }
    }

class More : Hits
    {
    static u32 viaSub(void) { return More.count; }
    }

i32 main(void)
    {
    Hits.bump();
    Stdio.printf("inside %u, hidden %u\n", Hits.viaClass(), Hits.hiddenValue());
    Hits.count = Hits.count * (u32)2;
    Hits.misses += (u32)3;
    Hits.misses++;
    u32* q = &Hits.misses;
    *q = *q * (u32)5;
    Stdio.printf("outside %u %u, through the subclass %u\n", Hits.count, Hits.misses, More.viaSub());
    Hits* h = new Hits();
    Stdio.printf("through an instance %u\n", h.count);
    return 0;
    }
