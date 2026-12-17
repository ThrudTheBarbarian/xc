// A block type whose parameters are typed collections (#1673): a field, a
// parameter and a local of that type take a literal, whatever type arguments
// each spells — they are no part of a block's signature, as they are none of
// an override's.
#import <Stdio.xc>
class Holder
    {
    block void(Array<String>*, String*) cb;
    block u32(Array<Array<String>>*) deep;
    void set(block void(Array<String>*, String*) b) { cb = b; }
    }
i32 main(void)
    {
    Holder* h = new Holder();
    h.set(block void(Array<String>* ids, String* note) { Stdio.printf("%u ids, %s\n", (u32)ids.count(), note.cString()); });
    Array<String>* a = new Array();
    a.add(String.withCString("x"));
    a.add(String.withCString("y"));
    block void(Array<String>*, String*) b = h.cb;
    b(a, String.withCString("via a local"));
    h.cb(a, String.withCString("via the field"));
    h.set(block void(Array* ids, String* note) { Stdio.printf("erased %u, %s\n", (u32)ids.count(), note.cString()); });
    h.cb(a, String.withCString("set without type arguments"));
    h.deep = block u32(Array<Array<String>>* rows) { return rows.count(); };
    Array<Array<String>>* rows = new Array();
    rows.add(a); rows.add(a); rows.add(a);
    Stdio.printf("deep %u\n", h.deep(rows));
    return 0;
    }
