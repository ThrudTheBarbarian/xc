// cblib.xc — a library that stores a callback in a field and calls it. See
// callback-widen.sh.
#import "Stdio.xc"
class CbBox : Object
    {
    i32 tag;
    callback handler void(u8* path, i32 a, i32 b, i32 c);
    void setHandler(callback h void(u8* path, i32 a, i32 b, i32 c))
        {
        handler = h;
        }
    void fire(void)
        {
        callback h void(u8* path, i32 a, i32 b, i32 c) = handler;
        if (h) h((u8*)"x", (i32)1, (i32)2, (i32)3);
        }
    }
