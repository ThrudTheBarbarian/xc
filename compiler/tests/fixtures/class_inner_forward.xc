// class_inner_forward.xc — an instance held by value inside another forwards
// to its owner (#636, stage 3): its owner's set-up writes its 8-byte header
// (the distance back and the forward word), so a strong pointer to the inner
// instance counts the owner. Two such pointers raise the owner's count from 1
// to 3 and back; one alone keeps the owner alive after its own last reference
// goes, and dropping it frees the owner (its dealloc runs once). The pointer
// is taken through a raw pointer until `&o.inner` itself may be held.
#import "Stdio.xc"
u32 freed = 0;
class Inner : Object { u32 v; }
class Outer : Object
    {
    u32 a;
    Inner inner;
    Inner second;
    void dealloc(void) { freed = freed + (u32)1; }
    }
u32 countOf(pointer o)
    {
#if ARCH_armv7 || ARCH_m68k || ARCH_6502
    return (u32)*(u16*)((u8*)o - 2);
#else
    return *(u32*)((u8*)o - 4);
#endif
    }
i32 main(void)
    {
    Outer* o = new Outer();
    o.inner.v = (u32)7;
    o.second.v = (u32)9;
    pointer raw = (pointer)&o.inner;
    pointer raw2 = (pointer)&o.second;
    Stdio.printf("A %u", countOf((pointer)o));
        {
        Inner* q = (Inner*)raw;
        Inner* q2 = (Inner*)raw2;
        Stdio.printf(" %u v=%u,%u", countOf((pointer)o), q.v, q2.v);
        }
    Stdio.printf(" %u\n", countOf((pointer)o));
    Inner* keep = (Inner*)raw;
    o = nil;
    Stdio.printf("B freed %u v=%u\n", freed, keep.v);
    keep = nil;
    Stdio.printf("C freed %u\n", freed);
    return 0;
    }
