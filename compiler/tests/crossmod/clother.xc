// clother.xc — uses only libClLib's Other, which no build of the library
// changes.
#import <ClLib>
#import "Stdio.xc"
i32 main(void) { Other* o = new Other(21); Stdio.printf("other %d\n", o.twice()); return 0; }
