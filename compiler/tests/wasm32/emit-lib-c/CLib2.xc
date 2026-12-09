#import "Foundation.xc"
extern i32 c_report(i32 x);
class CLib2 : Object
    {
    i32 report(i32 x) { return c_report(x); }
    }
