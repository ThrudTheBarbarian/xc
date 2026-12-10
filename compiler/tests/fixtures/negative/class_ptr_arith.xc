// Pointer arithmetic on a class pointer is a pointer into an array of
// instances, as `&cs[1]` is, with no count of its own (#1266).
// xtc: error "pointer arithmetic on a class pointer points inside an array of instances, and a pointer into an array cannot be counted; index the array instead and copy the element out (C c = a[i];), or allocate it with new"
class Cell : Object { u32 v; }
i32 main(void)
    {
    Cell* cs = new Cell[4];
    Cell* q = cs + 1;
    return (i32)q.v;
    }
