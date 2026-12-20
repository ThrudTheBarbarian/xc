// The library of auto-lib-effects.sh: two pure callees (a function and a
// static method), one that writes through its argument, one that writes a
// global, and one that reads through its argument.
u32 gTouched;
class Fx : Object
    {
    static u32 spread(u32 x) { return (x ^ (x >> (u32)5)) * (u32)2654435761; }
    }
u32 mix(u32 x) { return (x * (u32)2246822519) ^ (x >> (u32)13); }
void put(u32* a, u32 i, u32 v) { a[i] = v; }
u32 count(u32 x) { gTouched = gTouched + (u32)1; return x + (u32)1; }
u32 next(u32* a, u32 i, u32 n) { return a[(i + (u32)1) % n]; }
