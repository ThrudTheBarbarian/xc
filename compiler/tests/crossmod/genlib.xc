// genlib.xc — the library of iface-generics.sh: typed collections in a
// method's result and parameter, a field, a Map, a protocol method and a free
// function.
#import "Foundation.xc"

class Item
    {
    i32 v;
    static Item* of(i32 v) { Item* i = new Item(); i.v = v; return i; }
    }

protocol Lister
    {
    Array<String>* list(void);
    }

class Shelf <Lister>
    {
    Array<Item>* items;
    Map<String, Item>* byName;
    void init(void)
        {
        items = new Array();
        byName = new Map();
        items.add(Item.of(7));
        byName.set(String.withCString("seven"), Item.of(7));
        }
    Array<String>* names(Data* src)
        {
        Array<String>* a = new Array();
        a.add(String.withCString("first"));
        a.add(String.withCString("second"));
        return a;
        }
    Array<String>* list(void) { return names((Data*)0); }
    u32 put(Array<Item>* xs) { return xs.count(); }
    }

Array<String>* genNames(void)
    {
    Array<String>* a = new Array();
    a.add(String.withCString("free"));
    return a;
    }
