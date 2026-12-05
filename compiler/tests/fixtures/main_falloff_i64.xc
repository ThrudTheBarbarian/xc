// A main returning i64 that reaches its closing brace exits with 0, as an
// i32 main does (#1014): it used to trap there.
#import "Stdio.xc"
i64 main(void)
{
    Stdio.printf("i64 main\n");
}
