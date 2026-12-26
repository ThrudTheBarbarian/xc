// prog.xc — foundation-lib.sh's program: collections, a String, a value held
// by value, a class of its own made by name, and one archived and back.
#import "Foundation.xc"
#import "Coder.xc"

class Pt <Codable>
    {
    i32 x;
    void encodeWithCoder(Coder* c) { c.encodeI32(x, "x"); }
    void initWithCoder(Coder* c) { x = c.decodeI32("x"); }
    }

i32 main(void)
    {
    Array<String>* a = new Array();
    a.add(String.withCString("one"));
    a.add(String.withCString("two"));
    Map<String, Number>* m = new Map();
    m.set(String.withCString("k"), Number.withI64(7));
    Data d;
    d.appendByte(1);
    d.appendByte(2);
    Pt* p = new Pt();
    p.x = 42;
    Pt* q = nil;
    try
        {
        q = (Pt* ?)Coder.unarchive(Coder.archive((Object*)p, (u8)0));
        }
    catch (e)
        {
        q = nil;
        }
    Pt* r = (Pt* ?)Object.newInstanceOfClass(String.withCString("Pt"));
    Stdio.printf("%u %s %ld %u %d %s\n", a.count(), a.get(1).cString(), (i64)m.get(String.withCString("k")).value(),
                 d.length(), q == nil ? -1 : q.x, r == nil ? "none" : r.className().cString());
    return 0;
    }
