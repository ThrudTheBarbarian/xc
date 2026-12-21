// OiLib rebuilt with put writing the element after its index: a program
// that lifted a loop on the old put's summary must not load against it.
u32 mix(u32 x) { return (x * (u32)2246822519) ^ (x >> (u32)13); }
void put(u32* a, u32 i, u32 v) { a[i + (u32)1] = v; }
void putmix(u32* a, u32 i, u32 v) { a[i] = a[i] + mix(v); }
void putNext(u32* a, u32 i, u32 v) { a[i + (u32)1] = v; }
