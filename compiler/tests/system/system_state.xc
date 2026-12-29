// system_state.xc — SystemState's readings, one line each for run_system_state.sh
// to check (#2113, #2109):
//
//   idle=<seconds since the last user input, -1 unknown>
//   power=<known> <onMains> <hasBattery> <charging> <percent> <secondsLeft>
//   thermal=<ThermalState value>
//   pargpu=<Par.gpuIdentity()>
//   gpus=<n>
//   gpu<TAB><totalBytes><TAB><freeBytes><TAB><remote><TAB><name>   (n lines; the name has spaces)
#import "Foundation.xc"
#import "SystemState.xc"
#import "Stdio.xc"

i32 main(void)
    {
    Stdio.printf("idle=%ld\n", SystemState.idleSeconds());
    PowerState* p = SystemState.power();
    Stdio.printf("power=%d %d %d %d %d %ld\n", p.known ? (i32)1 : (i32)0, p.onMains ? (i32)1 : (i32)0,
                 p.hasBattery ? (i32)1 : (i32)0, p.charging ? (i32)1 : (i32)0, p.percent, p.secondsLeft);
    Stdio.printf("thermal=%d\n", SystemState.thermal());
    Array* g = SystemState.gpus();
    Stdio.printf("pargpu=%s\n", Par.gpuIdentity().cString());
    Stdio.printf("gpus=%lu\n", (u64)g.count());
    for (u32 i = (u32)0; i < g.count(); i = i + (u32)1)
        {
        GPUInfo* gi = (GPUInfo*)g.get(i);
        Stdio.printf("gpu\t%lu\t%lu\t%d\t%s\n", gi.totalBytes, gi.freeBytes, gi.remote ? (i32)1 : (i32)0, gi.name.cString());
        }
    return (i32)0;
    }
