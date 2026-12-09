// test_web_label_style.xc — UXLabel.setWraps and setTextStyle where the backend draws labels itself
// (the web driver, under node and its recording rig): a wrapping label draws several lines, each one
// line's height below the last, none wider than the label; a plain one draws one; a title draws at
// the title size, a headline bold, body at the page's own size.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"

extern i32 ux_test_op_count(i32 h, u8* name);
extern i32 ux_test_text_op(i32 h, i32 k, u8* out, i32 cap, i32* at);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
UXLabel* label(UXView* content, u8* text, i32 x, i32 y, i32 w, i32 h)
    {
    UXLabel* l = new UXLabel();
    l.setTitle(text);
    content.addSubview(l, UXGeom.make((i16)x, (i16)y, (i16)w, (i16)h));
    return l;
    }
void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("FAIL: boot\n");
        return;
        }
    // the driver reads the page's languages at boot (the run script sets them)
    Array<String>* langs = UXStrings.preferredLanguages();
    ck(langs.count() == (u32)2 && ((String*)langs.get(0)).equals(String.withCString("pt-BR")) && ((String*)langs.get(1)).equals(String.withCString("en")),
       "the page's languages, read at boot");
    gApp = new UXApplication();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Labels", UXGeom.make((i16)0, (i16)0, (i16)360, (i16)300), new UXView());
    gApp.addWindow(win);
    UXView* c = win.contentView;
    UXLabel* title = label(c, (u8*)"Title", (i32)10, (i32)10, (i32)300, (i32)30);
    title.setTextStyle((i32)UX_TEXT_TITLE);
    UXLabel* wrap = label(c, (u8*)"These words are the master key to your encrypted mail. With them you can get all of it back.", (i32)10, (i32)50, (i32)150, (i32)120);
    wrap.setWraps(true);
    UXLabel* plain = label(c, (u8*)"A plain label", (i32)10, (i32)180, (i32)300, (i32)18);
    UXLabel* head = label(c, (u8*)"Headline", (i32)10, (i32)210, (i32)300, (i32)20);
    head.setTextStyle((i32)UX_TEXT_HEADLINE);
    win.tree.finalise();
    win.displayAll();
    wd.webPresentAll(); // the frame is painted when the page presents it
    i32 h = win.handle;
    Stdio.printf("  (window %d: %d text ops, %d fills)\n", h, ux_test_op_count(h, (u8*)"text"), ux_test_op_count(h, (u8*)"fill"));
    u8 buf[256];
    i32 at[4];
    i32 titleSize = (i32)-1;
    i32 headBold = (i32)-1;
    i32 plainSize = (i32)-1;
    i32 wrapLines = (i32)0;
    i32 wrapWidest = (i32)0;
    i32 lastY = (i32)-1;
    bool stepped = true;
    for (i32 k = (i32)0; ux_test_text_op(h, k, &buf[0], (i32)256, &at[0]) >= (i32)0; k = k + (i32)1)
        {
        String* s = String.withCString(&buf[0]);
        if (s.equals(String.withCString("Title")))
            {
            titleSize = at[2];
            }
        else if (s.equals(String.withCString("Headline")))
            {
            headBold = at[3];
            }
        else if (s.equals(String.withCString("A plain label")))
            {
            plainSize = at[2];
            }
        else if (at[1] >= (i32)50 && at[1] < (i32)170)
            {
            wrapLines = wrapLines + (i32)1;
            i32 tw = gDriver.textWidth(&buf[0], (i32)13);
            wrapWidest = tw > wrapWidest ? tw : wrapWidest;
            if (lastY >= (i32)0 && at[1] - lastY != UXLabel.lineHeight((i32)13))
                {
                stepped = false;
                }
            lastY = at[1];
            }
        }
    Stdio.printf("  (title size %d, headline bold %d, plain size %d, wrapped into %d lines, widest %d px)\n", titleSize, headBold, plainSize,
                 wrapLines, wrapWidest);
    ck(titleSize == UXLabel.textSize((i32)UX_TEXT_TITLE, false), "a title draws at the title size");
    ck(headBold == (i32)1, "a headline draws bold");
    ck(plainSize == (i32)0, "body text at the page's own size");
    ck(wrapLines >= (i32)4, "a wrapping label draws several lines");
    ck(wrapWidest <= (i32)146, "none wider than the label (less its insets)");
    ck(stepped, "each a line's height below the last");
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: label wrapping and text styles (drawn)\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
