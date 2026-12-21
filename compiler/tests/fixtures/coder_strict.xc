//xtc-na: xt6502 — Coder is not available on xt6502
// coder_strict.xc — Coder.unarchiveStrict, for archives from somewhere the
// program does not trust (another process, a file from elsewhere).
//
//   S1  a SecureCodable graph round-trips, its fields read with
//       decodeObjectOfClass, a cycle included
//   S2  a root class not in the allowed set is refused BEFORE its init runs
//   S3  a field naming a class other than the one decodeObjectOfClass names
//       is refused, before that class's init runs
//   S4  a class not written for it (plain decodeObject) cannot pull in more
//   S5  plain decodeObject is refused in a strict decode
//   S6  compressed input, and input over the size limit, are refused
//   S7  the object-count, depth and collection-size limits
//   S8  a scalar out of its declared range is refused, not truncated
//   S9  an ordinary unarchive is unchanged
#import "Stdio.xc"
#import "Coder.xc"

i32 gBombs;

class Point <SecureCodable>
{
    i32 x;
    Point* next;
    Array* tags;

    void encodeWithCoder(Coder* c)
    {
        c.encodeI32(x, "x");
        c.encodeObject(next, "next");
        c.encodeObject(tags, "tags");
    }

    void initWithCoder(Coder* c)
    {
        x = c.decodeI32("x");
        next = (Point* ?)c.decodeObjectOfClass("next", "Point");
        tags = (Array* ?)c.decodeObjectOfClass("tags", "Array");
    }
}

// Its init has a side effect a strict decode must never trigger.
class Bomb <SecureCodable>
{
    i32 y;
    void init(void) { gBombs = gBombs + (i32)1; }
    void initWithCoder(Coder* c) { y = c.decodeI32("y"); }
}

// Codable (as every class is), not written for a strict decode.
class Loose
{
    i32 z;
    Object* more;
    void initWithCoder(Coder* c) { z = c.decodeI32("z"); more = c.decodeObject("more"); }
}

// Reads its field the old way.
class Old <SecureCodable>
{
    Object* o;
    void initWithCoder(Coder* c) { o = c.decodeObject("o"); }
}

class Small <SecureCodable>
{
    i8 v;
    void initWithCoder(Coder* c) { v = c.decodeI8("v"); }
}

Set* names(string a, string b)
{
    Set* s = new Set();
    s.add((Hashable*)String.withCString(a));
    if (b != (string)0) s.add((Hashable*)String.withCString(b));
    return s;
}

void strict(string label, string json, Set* allowed, CoderLimits* lim)
{
    try
        {
        Object* o = Coder.unarchiveStrict(Data.withString(String.withCString(json)), allowed, lim);
        Stdio.printf("%s: decoded %s\n", label, o == (Object*)0 ? "null" : o.className().cString());
        }
    catch (CoderError e)
        {
        Stdio.printf("%s: %s\n", label, e.message().cString());
        }
}

i32 main(void)
{
    // S1
    Point* a = new Point();
    Point* b = new Point();
    a.x = (i32)1; b.x = (i32)2;
    a.next = b; b.next = a;
    a.tags = new Array();
    a.tags.add((Object*)String.withCString("red"));
    Data* blob = Coder.archive(a, (u8)0);
    try
        {
        Point* back = (Point* ?)Coder.unarchiveStrict(blob, names("Point", (string)0), (CoderLimits*)0);
        Stdio.printf("S1: %ld %ld cycle=%ld tag=%s\n", back.x, back.next.x,
                     (i32)(back.next.next == back ? 1 : 0), ((String*)back.tags.get((u32)0)).cString());
        }
    catch (CoderError e)
        {
        Stdio.printf("S1: %s\n", e.message().cString());
        }

    // S2
    strict("S2", "{\"$archiver\":\"Coder\",\"$version\":1,\"$top\":{\"root\":{\"$ref\":1}},\"$objects\":[\"$null\",{\"$class\":\"Bomb\",\"y\":1}]}",
           names("Point", (string)0), (CoderLimits*)0);
    // S3: a Point whose next is a Bomb
    strict("S3", "{\"$archiver\":\"Coder\",\"$version\":1,\"$top\":{\"root\":{\"$ref\":1}},\"$objects\":[\"$null\",{\"$class\":\"Point\",\"x\":1,\"next\":{\"$ref\":2},\"tags\":{\"$ref\":0}},{\"$class\":\"Bomb\",\"y\":1}]}",
           names("Point", (string)0), (CoderLimits*)0);
    Stdio.printf("bomb inits: %ld\n", gBombs);
    // S4
    strict("S4", "{\"$archiver\":\"Coder\",\"$version\":1,\"$top\":{\"root\":{\"$ref\":1}},\"$objects\":[\"$null\",{\"$class\":\"Loose\",\"z\":1,\"more\":{\"$ref\":2}},{\"$class\":\"Bomb\",\"y\":1}]}",
           names("Loose", (string)0), (CoderLimits*)0);
    // S5
    strict("S5", "{\"$archiver\":\"Coder\",\"$version\":1,\"$top\":{\"root\":{\"$ref\":1}},\"$objects\":[\"$null\",{\"$class\":\"Old\",\"o\":{\"$ref\":2}},\"text\"]}",
           names("Old", (string)0), (CoderLimits*)0);
    // S6
    try
        {
        Coder.unarchiveStrict(Coder.archive(a, (u8)6), names("Point", (string)0), (CoderLimits*)0);
        Stdio.printf("S6 gzip: UNEXPECTEDLY decoded\n");
        }
    catch (CoderError e)
        {
        Stdio.printf("S6 gzip: %s\n", e.message().cString());
        }
    CoderLimits* tiny = new CoderLimits();
    tiny.maxBytes = (u32)40;
    strict("S6 size", "{\"$archiver\":\"Coder\",\"$version\":1,\"$top\":{\"root\":{\"$ref\":0}},\"$objects\":[\"$null\"]}",
           names("Point", (string)0), tiny);
    // S7
    CoderLimits* few = new CoderLimits();
    few.maxObjects = (u32)2;
    strict("S7 objects", "{\"$archiver\":\"Coder\",\"$version\":1,\"$top\":{\"root\":{\"$ref\":1}},\"$objects\":[\"$null\",\"a\",\"b\"]}",
           names("Point", (string)0), few);
    CoderLimits* shallow = new CoderLimits();
    shallow.maxDepth = (u32)1;
    try
        {
        Coder.unarchiveStrict(blob, names("Point", (string)0), shallow);
        Stdio.printf("S7 depth: UNEXPECTEDLY decoded\n");
        }
    catch (CoderError e)
        {
        Stdio.printf("S7 depth: %s\n", e.message().cString());
        }
    CoderLimits* narrow = new CoderLimits();
    narrow.maxElements = (u32)1;
    strict("S7 elements", "{\"$archiver\":\"Coder\",\"$version\":1,\"$top\":{\"root\":{\"$ref\":1}},\"$objects\":[\"$null\",{\"$class\":\"Array\",\"$items\":[2,2]},\"x\"]}",
           names("Array", (string)0), narrow);
    // S8
    strict("S8", "{\"$archiver\":\"Coder\",\"$version\":1,\"$top\":{\"root\":{\"$ref\":1}},\"$objects\":[\"$null\",{\"$class\":\"Small\",\"v\":300}]}",
           names("Small", (string)0), (CoderLimits*)0);
    // S9
    try
        {
        Object* o = Coder.unarchive(Coder.archive(a, (u8)0));
        Stdio.printf("S9: %s\n", o.className().cString());
        }
    catch (CoderError e)
        {
        Stdio.printf("S9: %s\n", e.message().cString());
        }
    Stdio.printf("bomb inits: %ld\n", gBombs);
    return (i32)0;
}
