//xtc-flags: expect=sema-error
// A function declared ABOVE its parameter's type: at that line `MTerr` is not
// a type yet. It used to read as an opaque `void*`, and the definition below
// the type then looked like a second signature (bug 557). An undeclared name
// before `*` is an unknown type now (#1755), so the error is at the line that
// uses the name too early.
// Refused: Unknown type 'MTerr'
#import "Stdio.xc"

i32 palTerrIndex(MTerr* t);
typedef struct { i32 idx; } MTerr;
i32 palTerrIndex(MTerr* t) { return t.idx; }

i32 main(void)
{
    MTerr m;
    m.idx = 3;
    Stdio.printf("%d\n", palTerrIndex(&m));
    return 0;
}
