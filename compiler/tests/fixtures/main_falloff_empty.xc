// An empty u32 main exits with 0 (#1014). The global's initialiser prints, so
// the program's output says it ran.
#import "Stdio.xc"
class Hello { u8 x; void init(void) { Stdio.printf("ran\n"); } }
Hello* h = new Hello();
u32 main(void)
{
}
