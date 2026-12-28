// check_freed_out_param.xc — a local stored through an out-parameter (T**)
// stays alive for the caller (#2012): the store retains it. Found by
// -fcheck-freed, whose weekly run kept it as a repro until the fix; it runs
// clean with and without the flag.
#import "Foundation.xc"

void fromLocal(String** out, i32 i) { String* s = String.withFormat("local %d", i); out[0] = s; }

i32 main(void)
    {
    for (i32 i = 0; i < 3; i++)
        {
        String* b = (String*)0;
        fromLocal(&b, i);
        Stdio.printf("[%s]\n", b.cString());
        }
    return 0;
    }
