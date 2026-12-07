// A throw in a par block's body is refused (#1072): its work items run where
// nothing that could catch the error calls them.
// xtc: error "a 'par' block cannot throw"
#import "Stdio.xc"
#import "Par.xc"
#import "Error.xc"
class ParErr <Error>
{
    u16 code;
    String* message(void) { return (String*)0; }
    void init(u16 c) { code = c; }
}
u16 out[8];
void run(void)
{
    par pb
    {
        for (u16 i in 0..8)
        {
            if (i == (u16)3) throw new ParErr(i);
            out[i] = i;
        }
    }
}
i32 main(void)
{
    run();
    Stdio.printf("%u\n", (u32)out[4]);
    return 0;
}
