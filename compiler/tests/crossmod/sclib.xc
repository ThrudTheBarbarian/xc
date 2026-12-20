// sclib.xc — a library that uses Number and exports a class of its own.
// Its client (scclient.xc) calls Number's code in this library.
#import "Stdio.xc"
#import "Number.xc"

class SCLib : Object
    {
    static void hello(void)
        {
        Stdio.printf("lib=hello\n");
        }
    }
