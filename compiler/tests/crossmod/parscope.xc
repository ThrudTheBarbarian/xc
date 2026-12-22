// parscope.xc — a program whose loops --par-style=auto lifts, linked with
// libParHookLib. It never names Par, so it must not be told to import it
// (#1823). Built by par-lift-scope.sh.
#import "Stdio.xc"
#import <ParHookLib>

u32 vals[300000];

void main(void)
    {
    for (u32 i = (u32)0; i < (u32)300000; i = i + (u32)1)
        vals[i] = i & (u32)255;
    u64 s = (u64)0;
    for (u32 i = (u32)0; i < (u32)300000; i = i + (u32)1)
        s = s + (u64)vals[i];
    Stdio.printf("%llu %u\n", s, hookTotal((u32)100));
    }
