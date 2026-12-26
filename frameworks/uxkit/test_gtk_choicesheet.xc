// test_gtk_choicesheet.xc — UXChoiceSheet on GTK: a popover menu at the anchor, the title and text as
// its first, disabled items over a separator, then the choices; a pick answers the choice once, a menu
// closed with nothing picked answers -1; titles keep '&' and '_' as text (GTK's buttons take no
// mnemonics).  Run by run_gtk_choicesheet.sh.
#import <Stdio.xc>
#import "UXGtkDriver.xc"

extern void ux_gtk_test_menu_pick(i32 i);
extern u8* ux_gtk_test_menu_titles(void);
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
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

void main(void)
    {
    UXGtkDriver* d = new UXGtkDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no display for gtk_init\n");
        return;
        }
    UXApplication* app = new UXApplication();
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"choices", UXGeom.make(40, 40, 400, 300), content);
    app.addWindow(win);
    UXButton* b = new UXButton();
    b.setTitle((u8*)"More");
    content.addSubview(b, UXGeom.make(20, 20, 120, 28));
    win.tree.finalise();
    win.displayAll();

    UXChoiceSheet* s = UXChoiceSheet.with((u8*)"Tom & Jerry_s", (u8*)"Pick one");
    s.addChoice((u8*)"Delete A&B", true);
    s.addChoice((u8*)"Keep", false);
    s.setSelected((i32)1);
    s.setPressGuard((i32)0); // the test answers the menu the moment it opens
    Answers* a = new Answers();
    ux_gtk_test_menu_pick((i32)4); // title, text, separator, then the choices: the second choice
    s.showFrom(b, block void(i32 c) { a.got(c); });
    Stdio.printf("  (the menu: %s)\n", ux_gtk_test_menu_titles());
    ck(UXStr.same(ux_gtk_test_menu_titles(), (u8*)"Tom & Jerry_s|Pick one|-|Delete A&B|Keep"), "a menu at the anchor: the title, the text, a separator, the choices");
    ck(a.calls == (i32)1 && a.last == (i32)1 && !s.isOpen(), "a pick answers its choice, once");

    Answers* c = new Answers();
    ux_gtk_test_menu_pick((i32)-1); // closed with nothing picked (Escape, a click outside)
    s.showFrom(b, block void(i32 x) { c.got(x); });
    ck(c.calls == (i32)1 && c.last == (i32)-1 && !s.isOpen(), "a menu closed with nothing picked answers -1");

    UXChoiceSheet* t = UXChoiceSheet.with((u8*)"", (u8*)"");
    t.addChoice((u8*)"An exceedingly long name that somebody gave themselves in their address book entry", false);
    ck(UXStr.len(t.choiceTitle((i32)0)) == (u32)67, "a long choice is cut with an ellipsis");
    win.close();
    Stdio.printf(gFails == (i32)0 ? "PASS: UXChoiceSheet on GTK\n" : "FAIL: %d check(s)\n", gFails);
    }
