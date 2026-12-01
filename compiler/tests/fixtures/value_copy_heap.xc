//xtc-na: xt6502 — its library has no BinaryHeap
// value_copy_heap.xc — `BinaryHeap c = a;` of a stack heap makes an independent
// copy through its copy(): taking members out of one leaves the other whole,
// and each member is freed once, after both heaps are gone.
#import "Stdio.xc"
#import "BinaryHeap.xc"

i32 freed;

class Job
    {
    i32 id;
    void dealloc(void) { freed = freed + 1; }
    }

void scope(void)
    {
    BinaryHeap a;
    for (i32 i = 0; i < 3; i++)
        {
        Job* j = new Job();
        j.id = i;
        a.insert(j, 10 - i);
        }
    BinaryHeap c = a;
    Job* first = (Job*)c.removeMinimum();
    Stdio.printf("c took %d, a %d, c %d\n", first.id, a.count(), c.count());
    first = (Job*)0;
    Stdio.printf("freed in scope %d\n", freed);
    }

i32 main(void)
    {
    scope();
    Stdio.printf("freed %d\n", freed);
    return 0;
    }
