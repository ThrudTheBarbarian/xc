// genwid.xc — a library of iface-generics.sh that declares a class.
#import "Foundation.xc"

class Widget
    {
    i32 n;
    static Widget* of(i32 n) { Widget* w = new Widget(); w.n = n; return w; }
    }
