// clkid.xc — library B of the class chain: Kid, a subclass of library A's
// Base (clbase.xc), with a field of its own after Base's.
#import <ClBase>
#import "Stdio.xc"
class Kid : Base
{
    i32 k;
    i32 both(void) { k = 3; return a * 10 + k; }
}
Kid* makeKid(i32 x) { return new Kid(x); }
