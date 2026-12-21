// The library of auto-own-index.sh: put and putmix write through their
// pointer argument only at the element their index argument names; mix is
// pure; putNext writes the element after it.
u32 mix(u32 x) { return (x * (u32)2246822519) ^ (x >> (u32)13); }
void put(u32* a, u32 i, u32 v) { a[i] = v; }
void putmix(u32* a, u32 i, u32 v) { a[i] = a[i] + mix(v); }
void putNext(u32* a, u32 i, u32 v) { a[i + (u32)1] = v; }
