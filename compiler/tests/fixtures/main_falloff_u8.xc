// A main returning u8 that reaches its closing brace exits with 0, as an
// i32 main does (#1014): it used to trap there.
#import "Stdio.xc"
u8 main(void)
{
    Stdio.printf("u8 main\n");
}
