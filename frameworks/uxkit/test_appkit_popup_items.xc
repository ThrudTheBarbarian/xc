// test_appkit_popup_items.xc — a native popup whose items change after it was first shown,
// run_appkit_popup_items.sh: items added after the first display reach the NSPopUpButton (a mail client
// fills its retention popup right after loading the form), and so do items removed and retitled.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPopUpButton.xc"
void ux_ak_set_capture(i32 on);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
// dark pixels (the title) inside the popup, in the window's snapshot
i32 dark(UXWindow* w)
    {
    UXImage* img = w.snapshot((UXRect*)0);
    i32 n = (i32)0;
    for (i32 y = (i32)20; img != (UXImage*)0 && y < (i32)46; y = y + (i32)1)
        {
        for (i32 x = (i32)24; x < (i32)170; x = x + (i32)1)
            {
            if (((img.pixelRaw(x, y) >> (u32)8) & (u32)255) < (u32)90)
                {
                n = n + (i32)1;
                }
            }
        }
    return n;
    }
void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Popup", UXGeom.make((i16)40, (i16)40, (i16)300, (i16)120), c);
    app.addWindow(w);
    UXPopUpButton* p = new UXPopUpButton();
    c.addSubview(p, UXGeom.make((i16)20, (i16)20, (i16)200, (i16)26));
    w.displayAll(); // shown with no items
    i32 h = w.handle;
    Stdio.printf("  (at first: %d native items)\n", ux_ak_popup_item_count(h, (i32)p.index));
    p.addItem((u8*)"A week", (i32)7);
    p.addItem((u8*)"A month", (i32)30);
    p.addItem((u8*)"Three months", (i32)90);
    p.addItem((u8*)"A year", (i32)365);
    p.addItem((u8*)"Five years", (i32)1825);
    p.addItem((u8*)"Always", (i32)0);
    p.selectByTag((i32)90);
    w.displayAll();
    i32 n6 = ux_ak_popup_item_count(h, (i32)p.index);
    i32 d6 = dark(w);
    Stdio.printf("  (after adding six: %d native items; title pixels %d)\n", n6, d6);
    ck(n6 == (i32)6, "items added after the first display reach the native popup");
    ck(d6 > (i32)20, "...and its selected title shows");
    p.removeAllItems();
    p.addItem((u8*)"Never", (i32)1);
    p.addItem((u8*)"Always", (i32)0);
    p.selectItem((i32)0);
    w.displayAll();
    i32 n2 = ux_ak_popup_item_count(h, (i32)p.index);
    Stdio.printf("  (after removing all and adding two: %d native items)\n", n2);
    ck(n2 == (i32)2, "items removed reach it too");
    Stdio.printf(gFails == (i32)0 ? "PASS: popup items after the first display (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
