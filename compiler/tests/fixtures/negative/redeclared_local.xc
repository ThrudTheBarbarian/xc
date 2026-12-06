// A local declared twice in one scope is refused (#988). A parameter
// redeclared in the body, a for-loop's variable redeclared in its body and an
// inner block's shadowing are all allowed, as in the reference.
// xtc: error "Redefinition of 'sh'"
#import "Stdio.xc"
class Box { u32 n; }
i32 f(i32 x) { i32 x = 2; return x; }
i32 main(void)
{
    i32 sh = 5;
    Box* sh = new Box();
    for (u32 i = 0; i < 2; i++) { u32 i = 7; Stdio.printf("%u\n", i); }
    { i32 sh = 3; Stdio.printf("%d\n", sh); }
    Stdio.printf("%d\n", f(1));
    return 0;
}
