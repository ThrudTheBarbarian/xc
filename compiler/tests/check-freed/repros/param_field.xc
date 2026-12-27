// param_field.xc — #2001: an argument read from a field, and the field set
// again in the callee, frees the object while the parameter still names it.
// Under -fcheck-freed the read of b.n traps until #2001 is fixed.
#import "Stdio.xc"

class Leaf { i32 n; void dealloc(void) { n = (i32)-1; } }

class Holder
    {
    Leaf* leaf;
    void put(Leaf* a, Leaf* b) { leaf = a; Stdio.printf("b is %d\n", b.n); }
    }

i32 main(void)
    {
    Holder* h = new Holder();
    for (i32 i = 0; i < 3; i++)
        {
        h.leaf = new Leaf();
        h.leaf.n = i + (i32)1;
        Leaf* other = new Leaf();
        other.n = (i32)100 + i;
        h.put(other, h.leaf);
        }
    return 0;
    }
