//xtc-na: xt6502, m68k, arm9, wasm32, win64 — Process.run starts programs on macOS and Linux only
// process_run.xc — Process.run starts another program and waits for it: its
// exit status, 128 + the signal that ended it, or -1 when it could not start.
#import "Foundation.xc"
#import "Process.xc"

Array* args(string a, string b)
    {
    Array* r = new Array();
    if (a != (string)0) r.add((Object*)String.withCString(a));
    if (b != (string)0) r.add((Object*)String.withCString(b));
    return r;
    }

i32 main(void)
    {
    Stdio.printf("true %ld\n", Process.run(String.withCString("true"), (Array*)0));
    Stdio.printf("exit 3 %ld\n", Process.run(String.withCString("/bin/sh"), args("-c", "exit 3")));
    Stdio.printf("killed %ld\n", Process.run(String.withCString("/bin/sh"), args("-c", "kill -9 $$")));
    Stdio.printf("missing %ld\n", Process.run(String.withCString("no-such-program-xc"), (Array*)0));
    return (i32)0;
    }
