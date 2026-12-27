// out_param.xc — #2012: a local stored through an out-parameter (T**) is not
// retained, so the callee's release on return frees what the caller now
// holds. Under -fcheck-freed the call on it traps until #2012 is fixed.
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
