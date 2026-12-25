// genuse.xc — a library of iface-generics.sh that names GenWid's Widget only
// inside a collection's argument, and String in a plain result as well.
#import "Foundation.xc"
#import <GenWid>

class Rack
    {
    Array<Widget>* widgets(void)
        {
        Array<Widget>* a = new Array();
        a.add(Widget.of(3));
        return a;
        }
    Array<String>* labels(void)
        {
        Array<String>* a = new Array();
        a.add(String.withCString("label"));
        return a;
        }
    String* title(void) { return String.withCString("rack"); }
    }
