// A local array of class instances is refused with an ordinary error at the
// declaration (#1564): it was reported as an "unsupported" stop, with no
// error: label or caret and the column at the name.
// xtc: error "a local array of class instances (`P[3]`) is not supported; declare an array of references (`P* arr[N]`) instead"
#import "Stdio.xc"
class P { i32 a; }
i32 main(void)
    {
    P arr[3];
    return 0;
    }
