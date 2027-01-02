// No expectation: this file must produce NO warning.
//
// A read in the initialiser of another local, or in the RHS of a store to
// another local, is a use: u is read by s and by t before it is overwritten.
i32 main(void)
    {
    i32 u = (i32)3;
    i32 s = u * (i32)2;
    i32 t = (i32)0;
    t = u + (i32)1;
    u = (i32)5;
    return s + t + u;
    }
