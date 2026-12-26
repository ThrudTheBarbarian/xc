// test_appkit_textlinks.xc — links in a read-only NSTextView (textlinks_body.xc), pressed through the
// view's own mouseDown: and its tracking.
#import "UXAppKitDriver.xc"
#import "textlinks_body.xc"

extern i32 ux_ak_test_textview_click(i32 handle, i32 node, i32 byte, i32 drag);
extern void ux_ak_test_runloop();

i32 akClick(i32 h, i32 n, i32 byte, i32 drag)
    {
    return ux_ak_test_textview_click(h, n, byte, drag);
    }
void akPump()
    {
    ux_ak_test_runloop();
    }

void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Links", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)160), content);
    UXTextView* tv = tlMake(content);
    win.tree.finalise();
    win.displayAll();
    i32 f = tlRun(win, tv, &akClick, &akPump);
    Stdio.printf(f == (i32)0 ? "PASS: links in a read-only text view (AppKit)\n" : "FAIL: %d check(s)\n", f);
    }
