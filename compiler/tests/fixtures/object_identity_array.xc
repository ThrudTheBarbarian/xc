// object_identity_array.xc — an object held in a field and the same object
// read back from an Array are one object, and the Array's reference keeps it
// alive (#636). On Android every heap pointer carries a tag in its top byte
// (bit 63 set), which the arm64 runtime once took for its own mark of an
// element of an array of instances: an ordinary object was then never
// counted, and a copy that passed through a cast lost the bit and compared
// unequal to the original.
#import "Stdio.xc"
#import "Array.xc"

u32 freed = 0;

class Obj : Object
    {
    u32 v;
    void dealloc(void) { freed = freed + (u32)1; }
    }

class Holder : Object
    {
    Obj* view;
    }

i32 main(void)
    {
    Holder* h = new Holder();
    Array* a = new Array();
    Obj* o = new Obj();
    o.v = (u32)7;
    h.view = o;
    a.add((Object*)o);
    Obj* back = (Obj*)a.get((u32)0);
    Stdio.printf("same object: %s\n", h.view == back ? "yes" : "no");
    o = nil;
    back = nil;
    h.view = nil;
    Obj* still = (Obj*)a.get((u32)0);
    Stdio.printf("held by the array: freed %u, v %u\n", freed, still.v);
    still = nil;
    a = nil;
    Stdio.printf("array dropped: freed %u\n", freed);
    return 0;
    }
