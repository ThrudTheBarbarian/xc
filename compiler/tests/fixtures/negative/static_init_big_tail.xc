// xtc: error "leave it uninitialised (zero) and fill it at run time"
// A static whose brace-list initialiser leaves a zero tail of 16 MB or more
// is refused (#1509): a global like it is zero-filled storage set up at
// startup, but a static has no startup code to do that, and writing the tail
// into the file would make it as large as the array.
#import "Stdio.xc"

i32 main(void)
    {
    static u8 buf[33554432] = { 1, 2, 3 };
    Stdio.printf("%u\n", (u32)buf[2]);
    return 0;
    }
