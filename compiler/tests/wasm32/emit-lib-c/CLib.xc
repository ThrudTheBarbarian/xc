// A wasm32 library whose work is done in C (clib.c), #1234.
#import "Foundation.xc"
extern i32 c_apply(i32 k, i32 v);
extern i32 c_namelen(i32 i);
extern i32 c_counter(void);
extern i32 c_third(void);
class CLib : Object
    {
    i32 apply(i32 k, i32 v) { return c_apply(k, v); }
    i32 namelen(i32 i) { return c_namelen(i); }
    i32 calls() { return c_counter(); }
    i32 third() { return c_third(); }
    }
