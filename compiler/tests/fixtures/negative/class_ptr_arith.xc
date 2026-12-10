// The result of pointer arithmetic on a class pointer is a pointer into an
// array of instances, as `&cs[1]` is, with no count of its own: it may be
// compared, subtracted or cast, but not held by a strong pointer (#1266).
// xtc: error "the result of class-pointer arithmetic may be compared, subtracted or cast, but not stored in a strong or weak pointer: it points inside an array of instances or past an instance, which has no count; index the array and copy the element out (C c = a[i];), or allocate it with new"
class Cell : Object { u32 v; }
i32 main(void)
    {
    Cell* cs = new Cell[4];
    Cell* q = cs + 1;
    return (i32)q.v;
    }
