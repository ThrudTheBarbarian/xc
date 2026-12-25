// genuseonly.xc — a client of iface-generics.sh that imports GenUse alone.
#import "Stdio.xc"
#import <GenUse>

i32 main(void)
    {
    Rack* r = new Rack();
    Stdio.printf("widgets %u\n", r.widgets().count());
    Stdio.printf("label %u\n", r.labels().get(0).byteLength());
    return 0;
    }
