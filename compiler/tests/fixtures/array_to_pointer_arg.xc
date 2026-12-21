// array_to_pointer_arg.xc — an array passed to a pointer parameter is its
// first element's address, whatever holds it (#1798). A global array went as
// a pointer to the whole aggregate, so once the callee was inlined and its
// loop vectorised each step moved by the array's size and wrote far past it
// (a bus error at -O2). A class's array ivar, read through the receiver or
// named bare in a method, went as the aggregate's contents.
#import "Stdio.xc"
u32 gArr[1000];
struct S { u32 n; u32 arr[1000]; }
S gS;
class K
    {
    u32 arr[1000];
    void fill(void) { for (u32 i = (u32)0; i < (u32)1000; i++) : serial put(arr, i, i + (u32)4); }
    }
void put(u32* a, u32 i, u32 v) { a[i] = v; }
u32 sum(u32* a, u32 n) { u32 s = (u32)0; for (u32 i = (u32)0; i < n; i++) s = s + a[i]; return s; }
i32 main(void)
    {
    u32 loc[1000];
    K* k = new K();
    for (u32 i = (u32)0; i < (u32)1000; i++) : serial put(gArr, i, i);
    for (u32 i = (u32)0; i < (u32)1000; i++) : serial put(loc, i, i + (u32)1);
    for (u32 i = (u32)0; i < (u32)1000; i++) : serial put(gS.arr, i, i + (u32)2);
    for (u32 i = (u32)0; i < (u32)1000; i++) : serial put(k.arr, i, i + (u32)3);
    Stdio.printf("%u %u %u %u\n", gArr[999], loc[999], gS.arr[999], k.arr[999]);
    k.fill();
    u32* p = gArr;
    u32* q = k.arr;
    Stdio.printf("%u %u %u %u\n", k.arr[999], p[10], q[10], sum(gArr, (u32)1000));
    return 0;
    }
