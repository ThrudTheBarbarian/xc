// A main returning u16 that reaches its closing brace exits with 0, as an
// i32 main does (#1014): it used to trap there.
#import "Stdio.xc"
u16 main(void)
{
    Stdio.printf("u16 main\n");
}
