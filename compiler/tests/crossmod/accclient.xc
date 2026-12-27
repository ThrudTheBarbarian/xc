// accclient.xc — access-lib.sh's client: what the library lets it use. A
// subclass in another module reads the protected field and method and adds a
// field of its own after the library's private ones.
#import "Stdio.xc"
#import <AccLib>

class Probe : Meter
    {
    u32 mine;
    void init(void) { super.init(); mine = (u32)5; }
    u32 hook(void) { return scaled() + scale + mine; }
    }

i32 main(void)
{
    Meter* m = new Meter();
    u32 a = m.raw();
    u32 b = m.raw();
    Probe* p = new Probe();
    Stdio.printf("raw %lu %lu reads %lu label %lu via %lu hook %lu plabel %lu\n", a, b, m.reads, m.label, m.viaPrivate(), p.hook(), p.label);
    return 0;
}
