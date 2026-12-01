// value_copy_collections.xc — `T c = a;` of a stack Array, String, Map, Set,
// Data or Bag makes an independent copy through the class's copy() (#944): changing
// one leaves the other as it was, and at scope exit each instance releases
// its own buffer and its own references to the elements, so every element is
// freed once, after the last of the two copies goes.
#import "Stdio.xc"
#import "Array.xc"
#import "String.xc"
#import "Map.xc"
#import "Set.xc"
#import "Data.xc"
#import "Bag.xc"

u32 freed = 0;

class Tag
    {
    u32 id;
    void dealloc(void) { freed = freed + 1; Stdio.printf("Tag %d dealloc\n", id); }
    }

void arrays(void)
    {
    Array a;
    Tag* t = new Tag();
    t.id = 1;
    a.add(t);
    t = (Tag*)0;
    Array c = a;
    Tag* u = new Tag();
    u.id = 2;
    c.add(u);
    u = (Tag*)0;
    Stdio.printf("Array: a %u, c %u\n", a.count(), c.count());
    }

void strings(void)
    {
    String a;
    a.appendCString("abc");
    String c = a;
    c.appendCString("def");
    Stdio.printf("String: a %s, c %s\n", a.cString(), c.cString());
    }

void maps(void)
    {
    Map a;
    a.set(String.withCString("k1"), String.withCString("v1"));
    Map c = a;
    c.set(String.withCString("k2"), String.withCString("v2"));
    c.remove(String.withCString("k1"));
    Stdio.printf("Map: a %u (k1 %d), c %u (k1 %d)\n", a.count(), a.contains(String.withCString("k1")) ? 1 : 0,
                 c.count(), c.contains(String.withCString("k1")) ? 1 : 0);
    }

void sets(void)
    {
    Set a;
    a.add(String.withCString("x"));
    Set c = a;
    c.add(String.withCString("y"));
    Stdio.printf("Set: a %u (y %d), c %u (y %d)\n", a.count(), a.contains(String.withCString("y")) ? 1 : 0,
                 c.count(), c.contains(String.withCString("y")) ? 1 : 0);
    }

void datas(void)
    {
    Data a;
    a.appendByte(1);
    a.appendByte(2);
    Data c = a;
    c.appendByte(3);
    Stdio.printf("Data: a %u, c %u\n", a.length(), c.length());
    }

void bags(void)
    {
    Bag a;
    a.add(String.withCString("x"));
    Bag c = a;
    c.add(String.withCString("x"));
    Stdio.printf("Bag: a %d, c %d\n", a.totalCount(), c.totalCount());
    }

i32 main(void)
    {
    arrays();
    Stdio.printf("Tag deallocs: %d (should be 2)\n", freed);
    strings();
    maps();
    sets();
    datas();
    bags();
    return 0;
    }
