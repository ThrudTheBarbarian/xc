// lgsame.xc — declares one of libLgLib's globals itself, with the library's
// type: the same variable. It names no other global of the library.
#import <LgLib>
#import "Stdio.xc"
extern u32 gCount;
i32 main(void) { setup(); gCount = gCount + (u32)4; Stdio.printf("same %u\n", libCount()); return 0; }
