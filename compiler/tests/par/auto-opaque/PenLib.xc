// The library for auto-opaque.sh: a class whose method and static method
// write the object's count, and a free function that does too.
class Pen : Object
    {
    u32 n;
    void stroke(u32 i)
        {
        n = n + (u32)1;
        }
    static void bumpStatic(Pen* p, u32 i)
        {
        p.n = p.n + (u32)1;
        }
    }
void penBump(Pen* p, u32 i)
    {
    p.n = p.n + (u32)1;
    }
