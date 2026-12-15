#import "Stdio.xc"
i32 deallocs;
class T { i32 id; void dealloc(void) { deallocs = deallocs + 1; } }
i32 main(void)
    {
    deallocs = 0;
    // an outer strong pointer, an inner weak one of the same name
    T* w = new T(); w.id = 1;
    if (true)
        {
        weak:T* w = new T();
        Stdio.printf("inner weak nil %d\n", w == nil);
        }
    Stdio.printf("outer w %d deallocs %d\n", w.id, deallocs);
    // an outer weak pointer, an inner strong one of the same name
    T* keep = new T(); keep.id = 7;
    weak:T* v = keep;
    if (true)
        {
        T* v = new T(); v.id = 8;
        Stdio.printf("inner strong v %d\n", v.id);
        }
    Stdio.printf("outer v %d deallocs %d\n", v.id, deallocs);
    keep = nil;
    Stdio.printf("outer v nil %d deallocs %d\n", v == nil, deallocs);
    return 0;
    }
