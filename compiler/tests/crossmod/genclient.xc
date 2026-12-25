// genclient.xc — a client of iface-generics.sh: a library's typed results
// used with no cast, as a build from source uses them.
#import "Stdio.xc"
#import <GenLib>

i32 main(void)
    {
    Shelf* sh = new Shelf();
    for (String* s in sh.names((Data*)0))
        Stdio.printf("name %s\n", s.cString());
    Stdio.printf("len %u\n", sh.names((Data*)0).get(0).byteLength());
    Stdio.printf("list %s\n", sh.list().get(1).cString());
    Stdio.printf("free %s\n", genNames().get(0).cString());
    Stdio.printf("item %d\n", sh.items.get(0).v);
    Stdio.printf("map %d\n", sh.byName.get(String.withCString("seven")).v);
    Array<Item>* mine = new Array();
    mine.add(Item.of(1));
    Stdio.printf("put %u\n", sh.put(mine));
    return 0;
    }
