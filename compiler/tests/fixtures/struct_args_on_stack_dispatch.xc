// struct_args_on_stack_dispatch.xc — two 16-byte structs passed by value
// where the second no longer fits in the argument registers and goes on the
// stack: through a protocol, a virtual call, a function pointer and a direct
// call, the callee gets both whole.
#import "Stdio.xc"

struct R
    {
    i32 x;
    i32 y;
    i32 w;
    i32 h;
    }

protocol P
    {
    void f(u8* data, i32 w, i32 h, i32 format, R src, R dst, i32 alpha);
    }

class Base : Object
    {
    void g(u8* data, i32 w, i32 h, i32 format, R src, R dst, i32 alpha) { }
    }

void show(u8* how, u8* data, i32 w, i32 h, i32 format, R src, R dst, i32 alpha)
    {
    Stdio.printf("%s: data=%x w=%d h=%d fmt=%d src=(%d,%d,%d,%d) dst=(%d,%d,%d,%d) a=%d\n", how, (i32)data[0], w, h, format,
                 src.x, src.y, src.w, src.h, dst.x, dst.y, dst.w, dst.h, alpha);
    }

class C : Base<P>
    {
    void f(u8* data, i32 w, i32 h, i32 format, R src, R dst, i32 alpha) { show("protocol", data, w, h, format, src, dst, alpha); }
    void g(u8* data, i32 w, i32 h, i32 format, R src, R dst, i32 alpha) { show("virtual", data, w, h, format, src, dst, alpha); }
    }

void viaPointer(u8* data, i32 w, i32 h, i32 format, R src, R dst, i32 alpha)
    {
    show("pointer", data, w, h, format, src, dst, alpha);
    }

typedef void Draw_t(u8* data, i32 w, i32 h, i32 format, R src, R dst, i32 alpha);

R makeR(i32 x, i32 y, i32 w, i32 h)
    {
    R r;
    r.x = x;
    r.y = y;
    r.w = w;
    r.h = h;
    return r;
    }

i32 main(void)
    {
    u8 buf[4];
    buf[0] = (u8)255;
    R src = makeR(0, 0, 16, 16);
    R dst = makeR(65, 8, 32, 24);
    P* p = new C();
    p.f(&buf[0], 16, 16, 1, src, dst, 255);
    Base* b = new C();
    b.g(&buf[0], 16, 16, 1, src, dst, 255);
    Draw_t* fp = &viaPointer;
    fp(&buf[0], 16, 16, 1, src, dst, 255);
    viaPointer(&buf[0], 16, 16, 1, src, dst, 255);
    return 0;
    }
