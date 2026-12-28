// check_freed_param_field.xc — an argument read from a field stays alive when
// the callee sets that field again (#2001): the parameter keeps it. Found by
// -fcheck-freed, whose weekly run kept it as a repro until the fix; it runs
// clean with and without the flag.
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
