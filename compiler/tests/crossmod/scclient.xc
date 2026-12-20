// scclient.xc — static calls into a class whose code is in a library:
// libSCLib provides Number.xc, so the client's import of it binds the
// library's copy rather than compiling its own. The client names Number
// itself (libSCLib's API does not), so it imports the file it uses.
// The first call is the one that runs Number's static init in the library.
#import <SCLib>
#import "Number.xc"
#import "Stdio.xc"

void main(void)
    {
    Stdio.printf("start\n");
    Number* big = Number.with((i64)5000000000);
    Number* small = Number.with((i32)-7);
    Number* d = Number.withDouble(2.5d);
    Stdio.printf("big=%lld\n", big.asI64());
    Stdio.printf("small=%d\n", small.asI32());
    Stdio.printf("d=%d\n", (i32)(d.asDouble() * 2.0d));
    SCLib.hello();
    }
