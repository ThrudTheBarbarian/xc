// threads_spawn_receiver — Thread.spawn keeps a bound method's receiver
// alive while the thread runs (#1318). Each worker's last reference is
// dropped straight after spawn; the body sleeps, then checks a field that
// dealloc clears. The receiver must be freed once the body returns, by the
// time join does. A free function as the body (a tagged receiver word) runs
// too, with nothing retained for it.
//xtc-flags: target=arm64
#import "Stdio.xc"
#import "Foundation.xc"
#import "Thread.xc"

u32 gSeen[9];
u32 gDead[9];
u32 gFree;

class W
    {
    i32 _id;
    u32 _magic;

    void run(void)
        {
        Thread.sleepMs((u32)20);
        if (_magic == (u32)0x5EED && _id >= (i32)1 && _id <= (i32)8)
            gSeen[_id] = (u32)1;
        }

    void dealloc(void)
        {
        _magic = (u32)0;
        if (_id >= (i32)1 && _id <= (i32)8)
            gDead[_id] = (u32)1;
        }
    }

void freeBody(void)
    {
    Thread.sleepMs((u32)5);
    gFree = (u32)1;
    }

i32 main(void)
    {
    Array* ts = new Array();
    for (i32 t = (i32)1; t <= (i32)8; t = t + (i32)1)
        {
        W* w = new W();
        w._id = t;
        w._magic = (u32)0x5EED;
        ts.add((Object*)Thread.spawn(&w.run));
        }
    ts.add((Object*)Thread.spawn(&freeBody));
    for (u32 t = (u32)0; t < ts.count(); t = t + (u32)1)
        ((Thread*)ts.get(t)).join();
    u32 seen = (u32)0;
    u32 dead = (u32)0;
    for (u32 i = (u32)1; i <= (u32)8; i = i + (u32)1)
        {
        seen = seen + gSeen[i];
        dead = dead + gDead[i];
        }
    Stdio.printf("alive while running: %u of 8\n", seen);
    Stdio.printf("freed after join: %u of 8\n", dead);
    Stdio.printf("free function body ran: %u\n", gFree);
    return 0;
    }
