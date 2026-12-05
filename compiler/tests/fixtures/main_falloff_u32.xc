// A main returning u32 that reaches its closing brace exits with 0, as an
// i32 main does (#1014): it used to trap there.
#import "Stdio.xc"
u32 main(void)
{
    Stdio.printf("u32 main\n");
}
