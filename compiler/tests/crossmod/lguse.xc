// lguse.xc — reads and writes each of libLgLib's public globals by name,
// with no declaration of its own: the library's interface declares them.
// The library's own accessors see every write, so they are one variable.
#import <LgLib>
#import "Stdio.xc"
i32 main(void)
{
    setup();
    gCount = gCount + 1;
    gSeed = gSeed * (u32)2;
    gBig = gBig + (i64)1;
    Stdio.printf("count %u/%u seed %u/%u big %lld/%lld box %d hidden %u\n", gCount, libCount(), gSeed, libSeed(),
                 gBig, libBig(), gBox.get() + 2, hidden());
    return 0;
}
