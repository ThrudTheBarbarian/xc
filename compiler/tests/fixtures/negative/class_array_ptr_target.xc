// A pointer into a heap array of instances needs the class-array arena
// (#636), which every target but xt6502 has; there it is refused.
// xtc: target xt6502
// xtc: error "'&cs[1]' points inside the array cs, and pointers into an array of instances are not supported on this target yet; copy the element out (P c = cs[1];), or allocate it with new"

class P : Object { i32 a; }

i32 main(void)
    {
    P* cs = new P[3];
    P* r = &cs[1];
    return r.a;
    }
