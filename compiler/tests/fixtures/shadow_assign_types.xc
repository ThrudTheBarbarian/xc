// shadow_assign_types.xc — #1575. A block-scoped variable of a number type
// that shadows an outer class pointer of the same name, and is ASSIGNED in the
// block, took the outer pointer's ownership: the assignment released its old
// value as an object. On wasm32 that made the module invalid (a release of an
// f64); elsewhere it released whatever the register held. Each width is
// shadowed and assigned in turn, and the outer string is used after each
// block, so its own count must have survived.
#import "Foundation.xc"

void show(String* s) { Stdio.printf("%s\n", s.cString()); }

i32 main(void)
    {
    String* d = String.withCString("outer");
    show(d);
    if (d != nil) { double d = 1.5d; if (d > 0.0d) d = 0.0d - d; Stdio.printf("f64 %f\n", d); }
    show(d);
    if (d != nil) { float d = 2.5f; d = d + 1.0f; Stdio.printf("f32 %f\n", (double)d); }
    show(d);
    if (d != nil) { i64 d = (i64)40000000000; d = d + (i64)2; Stdio.printf("i64 %lld\n", d); }
    show(d);
    if (d != nil) { i32 d = 7; d = d * 6; Stdio.printf("i32 %d\n", d); }
    show(d);
    // A pointer shadowing a pointer keeps its own ownership, and the outer one
    // its own.
    if (d != nil) { String* d = String.withCString("inner"); d = String.withCString("inner2"); show(d); }
    show(d);
    return 0;
    }
