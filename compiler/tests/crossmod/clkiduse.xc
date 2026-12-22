// clkiduse.xc — a program that names only library B's Kid; its parent Base
// lives in library A.
#import <ClKid>
#import "Stdio.xc"
i32 main(void)
{
    Kid* k = new Kid(4);
    Stdio.printf("kid %d made %d\n", k.both(), makeKid(5).both());
    return 0;
}
