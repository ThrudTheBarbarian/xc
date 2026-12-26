// test_appkit_clipboard.xc — UXPasteboard.general() is the system clipboard on AppKit
// (run_appkit_clipboard.sh): its text reaches NSPasteboard for other apps, text another app copied is
// read back, and the change count is NSPasteboard's.  A private board put in its place (setGeneral)
// takes UXKit's copy and paste while the system clipboard keeps what it had; setGeneral(nil) puts the
// clipboard back.  What the clipboard held is put back after.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXPasteboard.xc"
#import "UXTextView.xc"
void ux_ak_set_capture(i32 on);
u8* ux_ak_clip_text(void);
void ux_ak_test_pasteboard_set(u8* s);
void ux_ak_test_pasteboard_html(u8* html, u8* text);
void ux_ak_test_pasteboard_picture(i32 w, i32 h, u32* argb);
i32 ux_ak_test_pasteboard_length(u8* uti);
i32 gCkFails = 0;
void ckOtherHTML(u8* html, u8* text)
    {
    ux_ak_test_pasteboard_html(html, text);
    }
void ckOtherPicture(i32 w, i32 h, u32* argb)
    {
    ux_ak_test_pasteboard_picture(w, h, argb); // a TIFF, as most Mac apps copy one
    }
i32 ckSystemLength(i32 kind)
    {
    return ux_ak_test_pasteboard_length(kind == (i32)UX_CLIP_TEXT ? (u8*)"public.utf8-plain-text" : (kind == (i32)UX_CLIP_HTML ? (u8*)"public.html" : (u8*)"public.png"));
    }
bool ckPictures(void)
    {
    return true;
    }
bool ckWritesPictures(void)
    {
    return true;
    }
#import "clip_kinds_body.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
UXEvent* keyMod(u16 k, u16 mods)
    {
    UXEvent* e = new UXEvent();
    e.key = k;
    e.modifiers = mods;
    return e;
    }
bool same(u8* a, u8* b)
    {
    return a != (u8*)0 && b != (u8*)0 && String.withCString(a).equals(String.withCString(b));
    }
void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    // what the clipboard held, to put back
    u8* was = ux_ak_clip_text();
    String* keep = was != (u8*)0 ? String.withCString(was) : (String*)0;
    UXPasteboard* pb = UXPasteboard.general();
    i32 c0 = pb.currentChangeCount();
    pb.writeText((u8*)"x9-Bridge-Password");
    ck(same(ux_ak_clip_text(), (u8*)"x9-Bridge-Password"), "writeText puts the text on NSPasteboard, for other apps");
    ck(pb.currentChangeCount() != c0, "...and NSPasteboard's change count moves");
    // another app copies
    i32 c1 = pb.currentChangeCount();
    ux_ak_test_pasteboard_set((u8*)"copied in Mail");
    ck(same(pb.text(), (u8*)"copied in Mail") && pb.hasType((u8*)"public.utf8-plain-text"), "text another app copied is read back");
    ck(pb.currentChangeCount() != c1, "...and its copy moves the change count too");
    // a pasteboard of one's own (a drag's) stays apart from the clipboard
    UXPasteboard* drag = new UXPasteboard();
    drag.writeText((u8*)"dragged");
    ck(same(ux_ak_clip_text(), (u8*)"copied in Mail") && same(drag.text(), (u8*)"dragged"), "a drag's own pasteboard does not touch the clipboard");
    // a private board in the clipboard's place (a tour's): Command-C and Command-V in drawn text views
    // use it, and the system clipboard keeps what it had
    ux_ak_test_pasteboard_set((u8*)"the user's own copy");
    UXPasteboard* mine = new UXPasteboard();
    UXPasteboard.setGeneral(mine);
    ck(UXPasteboard.general() == mine, "setGeneral: general() is the private board");
    UXTextView* from = new UXTextView();
    from.setText(String.withCString((u8*)"tour text here"));
    from.setSelectedRange(Range.make((i32)0, (i32)9));
    i32 m0 = mine.currentChangeCount();
    from.keyDown(keyMod((u16)'c', gUXCommandModifier));
    ck(same(mine.text(), (u8*)"tour text"), "Command-C in a drawn text view copies to the private board");
    ck(mine.currentChangeCount() != m0, "...and its own change count moves");
    ck(same(ux_ak_clip_text(), (u8*)"the user's own copy"), "...and the system clipboard is untouched");
    UXTextView* into = new UXTextView();
    into.setText(String.withCString((u8*)""));
    into.keyDown(keyMod((u16)'v', gUXCommandModifier));
    ck(same(into.text().cString(), (u8*)"tour text"), "Command-V pastes from the private board");
    UXPasteboard.setGeneral((UXPasteboard*)0);
    ck(UXPasteboard.general() != mine && same(UXPasteboard.general().text(), (u8*)"the user's own copy"),
       "setGeneral(nil): general() is the system clipboard again");
    UXTextView* back = new UXTextView();
    back.setText(String.withCString((u8*)""));
    back.keyDown(keyMod((u16)'v', gUXCommandModifier));
    ck(same(back.text().cString(), (u8*)"the user's own copy"), "...and Command-V pastes the system's text");

    clipKindsChecks(); // HTML and pictures, both ways
    gFails = gFails + gCkFails;

    ux_ak_test_pasteboard_set(keep != (String*)0 ? keep.cString() : (u8*)"");
    Stdio.printf(gFails == (i32)0 ? "PASS: the clipboard (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
