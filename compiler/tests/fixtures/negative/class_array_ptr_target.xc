// A pointer into a heap array of instances needs the class-array arena
// (#636), which arm64 and x86-64 Linux (glibc) have; elsewhere it is refused.
// xtc: target m68k
// xtc: error "'&cs[1]' points inside the array cs, and pointers into an array of instances are not supported on this target yet; copy the element out (P c = cs[1];), or allocate it with new"

class P : Object { i32 a; }

i32 main(void)
    {
    P* cs = new P[3];
    P* r = &cs[1];
    return r.a;
    }
