// xtc: error "takes the name of protocol Tool's handle class"
// A protocol with static members and no provider here gets a generated
// handle class, Tool.with(table) making a ToolHandle (#1458), so a class of
// the program already named ToolHandle is refused, naming the clash.
#import "Stdio.xc"
protocol Tool :version(1.0)
{
    static i32 run(i32 x);
}
class ToolHandle : Object
{
    i32 n;
}
i32 main(void)
{
    Stdio.printf("%d\n", Tool.run((i32)1));
    return 0;
}
