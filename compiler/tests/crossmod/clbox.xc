// clbox.xc — uses libClLib's Box: instantiates it, subclasses it and calls
// its methods.
#import <ClLib>
#import "Stdio.xc"
class Big : Box { i32 get(void) { return v + 100; } }
i32 main(void)
{
    Box* b = new Box(20);
    Box* g = new Big(1);
    Stdio.printf("box %d big %d made %d\n", b.get() + 1, g.get(), makeBox(5).get());
    return 0;
}
