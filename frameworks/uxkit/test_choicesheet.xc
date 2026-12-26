// test_choicesheet.xc — UXChoiceSheet's shared layer, with no screen (no driver: the sheet waits for
// pressChoice or dismiss): the block runs once whatever happens (a choice, Cancel, dismiss, a second
// show), isOpen, a press in the first third of a second is not taken, setSelected marks one choice, and
// titles are kept to their lines, cut with an ellipsis, with '&' and '_' left as they are.
#import <Stdio.xc>
#import "MonotonicClock.xc"
#import "RunLoop.xc"
#import "UXChoiceSheet.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
class Answers : Object
    {
    i32 calls;
    i32 last;
    void got(i32 c)
        {
        calls = calls + (i32)1;
        last = c;
        }
    }
void waitMs(i32 ms)
    {
    i64 end = MonotonicClock.monotonicNanos() + (i64)ms * (i64)1000000;
    while (MonotonicClock.monotonicNanos() < end)
        {
        }
    }
void settle(void)
    {
    RunLoop.main().runPending(); // the blocks run later, on the UI thread
    }

void main(void)
    {
    UXView* anchor = new UXView();
    UXChoiceSheet* s = UXChoiceSheet.with((u8*)"Delete this message?", (u8*)"It goes from every device.");
    s.addChoice((u8*)"Delete", true);
    s.addChoice((u8*)"Archive", false);
    ck(s.choiceCount() == (i32)2 && s.isDestructive((i32)0) && !s.isDestructive((i32)1), "two choices, the first destructive");

    Answers* a = new Answers();
    a.last = (i32)-9;
    s.showFrom(anchor, block void(i32 c) { a.got(c); });
    ck(s.isOpen(), "shown, it is open");
    s.pressChoice((i32)1);
    settle();
    ck(s.isOpen() && a.calls == (i32)0, "a press at once is not taken (a double tap must not choose)");
    waitMs((i32)400);
    s.pressChoice((i32)1);
    settle();
    ck(!s.isOpen() && a.calls == (i32)1 && a.last == (i32)1, "after a third of a second it is: the choice, once");
    s.pressChoice((i32)0);
    s.dismiss();
    settle();
    ck(a.calls == (i32)1, "nothing more once answered");

    Answers* b = new Answers();
    s.showFrom(anchor, block void(i32 c) { b.got(c); });
    waitMs((i32)400);
    s.pressChoice((i32)-1);
    settle();
    ck(b.calls == (i32)1 && b.last == (i32)-1 && !s.isOpen(), "Cancel answers -1");

    Answers* c = new Answers();
    s.showFrom(anchor, block void(i32 x) { c.got(x); });
    s.dismiss();
    settle();
    ck(c.calls == (i32)1 && c.last == (i32)-1 && !s.isOpen(), "dismiss() answers -1, at once");

    Answers* d1 = new Answers();
    Answers* d2 = new Answers();
    s.showFrom(anchor, block void(i32 x) { d1.got(x); });
    s.showFrom(anchor, block void(i32 x) { d2.got(x); });
    settle();
    ck(d1.calls == (i32)1 && d1.last == (i32)-1 && s.isOpen() && d2.calls == (i32)0, "a second show answers the first -1 and stays open");
    waitMs((i32)400);
    s.pressChoice((i32)0);
    settle();
    ck(d1.calls == (i32)1 && d2.calls == (i32)1 && d2.last == (i32)0, "...and the second gets its own answer, once each");

    // setSelected: the choice the platform shows ticked
    UXChoiceSheet* t = UXChoiceSheet.with((u8*)"Sort by", (u8*)0);
    t.addChoice((u8*)"Date", false);
    t.addChoice((u8*)"Sender", false);
    t.setSelected((i32)1);
    ck(t.selected == (i32)1, "setSelected marks one choice");

    // titles: text, cut to their lines
    UXChoiceSheet* u = UXChoiceSheet.with((u8*)"Tom & Jerry_s\nsecond line\nthird line", (u8*)"");
    u.addChoice((u8*)"Write to A&B_C <b>now</b>", false);
    u.addChoice((u8*)"An exceedingly long name that somebody gave themselves in their address book entry", false);
    u.addChoice((u8*)"two\nlines", false);
    ck(UXStr.same(u.title, (u8*)"Tom & Jerry_s\nsecond line\u2026"), "a title keeps two lines, cut with an ellipsis, & and _ as they are");
    ck(UXStr.same(u.choiceTitle((i32)0), (u8*)"Write to A&B_C <b>now</b>"), "a choice keeps & _ < > as text");
    ck(UXStr.len(u.choiceTitle((i32)1)) == (u32)67 && u.choiceTitle((i32)1)[64] == (u8)$E2, "a long choice is cut at 64 characters with an ellipsis");
    ck(UXStr.same(u.choiceTitle((i32)2), (u8*)"two lines"), "a choice is one line");

    Stdio.printf(gFails == (i32)0 ? "PASS: UXChoiceSheet's shared layer\n" : "FAIL: %d check(s)\n", gFails);
    }
