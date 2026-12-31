// arc_block_receiver_kept_alive.xc — a block called straight from a field, an
// array element or a global stays alive while it runs, even when the block
// itself replaces that slot (#2197). A block's invoke does not retain its self
// on entry the way an ordinary method does — the block body is the call — so
// the receiver read out of a slot is held for the full-expression, as the
// local copy already was.
//
// Each block captures the one Actor it is the sole owner of; the body asks the
// caller to replace the slot holding the block, then uses the captured Actor.
// The Actor is freed once, at the end of the call: the "freed" line comes
// after the block's own line, and the tag it prints is still its own.
#import "Stdio.xc"

i32 live = (i32)0;
block gSlot void(void);
bool gHas = false;

class Actor
    {
    i32 id;
    i32 arg;
    static Actor* make(i32 id, i32 arg)
        {
        Actor* a = new Actor();
        a.id = id;
        a.arg = arg;
        live = live + (i32)1;
        return a;
        }
    void dealloc(void) { live = live - (i32)1; Stdio.printf("  freed %d\n", id); id = (i32)-1; }
    void show(void) { Stdio.printf("actor %d sees arg %d\n", id, arg); }
    }

class Slots
    {
    block onTap void(void);
    block taps[2] void(void);
    bool hasTap;
    bool hasElem;
    void viaIvar(void) { if (hasTap) onTap(); }
    void viaElem(void) { if (hasElem) taps[1](); }
    void viaLocal(void) { if (hasTap) { block b void(void) = onTap; b(); } }
    void replaceIvar(void) { onTap = block void(void) { Stdio.printf("  replaced ivar\n"); }; }
    void replaceElem(void) { taps[1] = block void(void) { Stdio.printf("  replaced elem\n"); }; }
    void setIvar(Actor* me)
        {
        Slots* slots = self;
        onTap = block void(void) { me.arg = me.arg + 1; slots.replaceIvar(); me.show(); };
        hasTap = true;
        }
    void setElem(Actor* me)
        {
        Slots* slots = self;
        taps[1] = block void(void) { me.arg = me.arg + 1; slots.replaceElem(); me.show(); };
        hasElem = true;
        }
    }

void callGlobal(void) { if (gHas) gSlot(); }

void setGlobal(Actor* me)
    {
    gSlot = block void(void)
        {
        me.arg = me.arg + 1;
        gSlot = block void(void) { Stdio.printf("  replaced global\n"); };
        me.show();
        };
    gHas = true;
    }

i32 main(void)
    {
    Slots* s = new Slots();

    Stdio.printf("ivar:\n");
    Actor* a0 = Actor.make((i32)0, (i32)10);
    s.setIvar(a0);
    a0 = (Actor*)0;
    s.viaIvar();

    Stdio.printf("local copy:\n");
    Actor* a1 = Actor.make((i32)1, (i32)20);
    s.setIvar(a1);
    a1 = (Actor*)0;
    s.viaLocal();

    Stdio.printf("array element:\n");
    Actor* a2 = Actor.make((i32)2, (i32)30);
    s.setElem(a2);
    a2 = (Actor*)0;
    s.viaElem();

    Stdio.printf("global:\n");
    Actor* a3 = Actor.make((i32)3, (i32)40);
    setGlobal(a3);
    a3 = (Actor*)0;
    callGlobal();

    Stdio.printf("live %d\n", live);
    return (i32)0;
    }
