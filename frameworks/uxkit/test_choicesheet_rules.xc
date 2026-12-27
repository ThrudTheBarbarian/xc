// test_choicesheet_rules.xc — UXChoiceSheet's answers with stand-in drivers (a phone's sheet, a desktop's menu): every
// question gets one answer and none that nobody gave -- a second sheet over the first answers the first,
// taking the first back leaves the second, a menu answered within the press guard is not left hanging, and
// a warning of one sentence keeps its words.  Run by run_choicesheet.sh.
#import <Stdio.xc>
#import <Process.xc>
#import "UXKit.xc"
#import "UXAppKitDriver.xc"
i32 gBad;
void ck(bool ok, u8* what)
    {
    Stdio.printf("%s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok) { gBad = gBad + (i32)1; }
    }
class Heard : Object
    {
    i32 calls;
    i32 last;
    void got(i32 c) { calls = calls + (i32)1; last = c; }
    }
void waitMs(i32 ms)
    {
    i64 end = MonotonicClock.monotonicNanos() + (i64)ms * (i64)1000000;
    while (MonotonicClock.monotonicNanos() < end) { }
    }
// a phone's sheet without a phone
class Phone : UXAppKitDriver
    {
    i32 up;
    i32 shows;
    i32 choiceSheetShow(i32 h, i32 x, i32 y, i32 w, i32 hh, u8* t, u8* m, pointer ts, pointer fs, i32 n, u8* c)
        { up = (i32)1; shows = shows + (i32)1; return (i32)1; }
    void choiceSheetDismiss(void) { up = (i32)0; }
    i32 choiceSheetIsUp(void) { return up; }
    void tap(i32 i) { up = (i32)0; uxChoiceSheetPressed(i); } // as the shims do: it closes, then tells
    }
// a desktop's menu that answers after so many ms (later ones after 400)
class Desk : UXAppKitDriver
    {
    i32 pick;
    i32 after;
    i32 shows;
    i32 menuPopUp(i32 h, pointer ts, pointer fs, i32 n, i32 x, i32 y)
        { shows = shows + (i32)1; if (shows > (i32)5) { return (i32)-1; } waitMs(shows == (i32)1 ? after : (i32)400); return pick; }
    i32 alertRun(i32 icon, u8* l, u8* bs, i32 df) { Stdio.printf("an alert: no screen here\n"); Process.exit((i32)3); return (i32)0; }
    }
class At : UXView
    {
    UXRect absoluteFrame(void) { return UXGeom.make((i32)10, (i32)10, (i32)50, (i32)20); }
    }
UXChoiceSheet* ask(u8* t)
    {
    UXChoiceSheet* s = UXChoiceSheet.with(t, (u8*)"");
    s.addChoice((u8*)"Trust", false);
    s.addChoice((u8*)"Remove", true);
    return s;
    }
Heard* desk(i32 pick, i32 after)
    {
    At* dv = new At();
    UXViewTree* tr = new UXViewTree();
    tr.winHandle = (i32)7;
    dv.owner = tr;
    Desk* d = new Desk();
    d.pick = pick;
    d.after = after;
    gDriver = d;
    Heard* e = new Heard();
    e.last = (i32)-9;
    UXChoiceSheet* q = ask((u8*)"");
    q.showFrom(dv, block void(i32 x) { e.got(x); });
    Stdio.printf("     (menu shown %d times, answers %d, last %d, open %d)\n", d.shows, e.calls, e.last, (i32)q.isOpen());
    return e;
    }
void main(void)
    {
    UXView* v = new UXView();
    Phone* p = new Phone();
    gDriver = p;
    Heard* a = new Heard();
    Heard* b = new Heard();
    Heard* c = new Heard();
    UXChoiceSheet* s = ask((u8*)"one");
    UXChoiceSheet* t = ask((u8*)"two");
    s.showFrom(v, block void(i32 x) { a.got(x); });
    p.tap((i32)0);
    ck(a.calls == (i32)0 && s.isOpen() && p.up == (i32)1 && p.shows == (i32)2, "phone: too soon isn't an answer, the sheet is shown again");
    waitMs((i32)400);
    p.tap((i32)-1);
    uxChoiceSheetPressed((i32)0);
    ck(a.calls == (i32)1 && a.last == (i32)-1 && !s.isOpen(), "phone: a tap outside is no answer, a second press nothing");
    s.showFrom(v, block void(i32 x) { c.got(x); });
    t.showFrom(v, block void(i32 x) { b.got(x); });
    ck(c.calls == (i32)1 && c.last == (i32)-1, "phone: another question over the first: the first is answered -1");
    s.dismiss();
    ck(p.up == (i32)1 && t.isOpen(), "phone: taking the first back leaves the second on the screen");
    waitMs((i32)400);
    p.tap((i32)1);
    ck(b.calls == (i32)1 && b.last == (i32)1, "phone: the second still hears its answer");
    ck(desk((i32)-1, (i32)10).calls == (i32)1, "desk: closed within a third of a second: not left hanging");
    ck(desk((i32)0, (i32)10).calls == (i32)1, "desk: picked within a third of a second: not left hanging");
    Heard* g = desk((i32)0, (i32)400);
    ck(g.calls == (i32)1 && g.last == (i32)0, "desk: a pick in good time is the answer");
    u8* w = (u8*)"This program was made by somebody whose address isn't checked. It can read what you type into it.";
    UXChoiceSheet* k = UXChoiceSheet.with((u8*)"Run it?", w);
    Stdio.printf("     (%s)\n", k.text);
    ck(UXStr.same(k.text, w), "a warning of one sentence is shown whole");
    Stdio.printf(gBad == (i32)0 ? "PASS: choice sheet answers\n" : "FAIL: %d check(s)\n", gBad);
    }
