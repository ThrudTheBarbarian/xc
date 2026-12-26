// clip_kinds_body.xc — the system clipboard's HTML and pictures through UXPasteboard.general(), the same
// checks on every backend that reads them.  The test that imports it defines, before the import, its
// platform's ways to be another app: ckOtherHTML(html, text) copies a page, ckOtherPicture(w, h, argb)
// copies a picture as that platform's apps do, ckSystemLength(kind) answers how many bytes the system
// clipboard holds of a kind (UX_CLIP_*, -1 none), ckPictures() whether the backend reads pictures and
// ckWritesPictures() whether it writes them too; and
// gCkFails counts the failures.
#import "UXPasteboard.xc"
#import "UXTextView.xc"
#import "UXPng.xc"
#import "UXPngEncode.xc"

void ckk(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gCkFails = gCkFails + (i32)1;
        }
    }
bool ckHas(u8* s, u8* p)
    {
    if (s == (u8*)0)
        {
        return false;
        }
    for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
        {
        i32 j = (i32)0;
        while (p[j] != (u8)0 && s[i + j] == p[j])
            {
            j = j + (i32)1;
            }
        if (p[j] == (u8)0)
            {
            return true;
            }
        }
    return false;
    }
bool ckListed(Array<String>* ts, u8* t)
    {
    for (u32 i = (u32)0; i < ts.count(); i = i + (u32)1)
        {
        if (((String*)ts.get(i)).equals(String.withCString(t)))
            {
            return true;
            }
        }
    return false;
    }
bool ckSame(u8* a, u8* b)
    {
    return a != (u8*)0 && b != (u8*)0 && String.withCString(a).equals(String.withCString(b));
    }
UXEvent* ckKey(u16 k)
    {
    UXEvent* e = new UXEvent();
    e.key = k;
    e.modifiers = gUXCommandModifier;
    return e;
    }

void clipKindsChecks(void)
    {
    UXPasteboard* g = UXPasteboard.general();
    // another app copies a page: its HTML arrives beside its text
    ckOtherHTML((u8*)"<p>Hi <b>there</b></p>", (u8*)"Hi there");
    Array<String>* ts = g.types();
    ckk(ckListed(ts, (u8*)UX_PB_HTML) && ckListed(ts, (u8*)UX_PB_TEXT) && ((String*)ts.get((u32)0)).equals(String.withCString((u8*)UX_PB_HTML)),
        "HTML another app copied is listed, first, beside its text");
    ckk(ckHas(g.stringForType((u8*)UX_PB_HTML), (u8*)"<b>there</b>") && ckSame(g.text(), (u8*)"Hi there"), "...and read back as HTML");
    UXTextView* rich = new UXTextView();
    rich.setText(String.withCString((u8*)""));
    rich.keyDown(ckKey((u16)'v'));
    ckk(ckSame(rich.text().cString(), (u8*)"Hi there") && UXTextStyle.at(rich.attributedText(), (i32)3).bold,
        "the paste key in a drawn text view pastes it with its styles");
    // UXKit's own copy of styled text: its text and its HTML, in one copy
    UXTextView* src = new UXTextView();
    src.setText(String.withCString((u8*)"plain bold"));
    src.setSelectedRange(Range.make((i32)6, (i32)4));
    src.toggleBold();
    src.setSelectedRange(Range.make((i32)0, (i32)10));
    src.keyDown(ckKey((u16)'c'));
    ckk(ckSystemLength((i32)UX_CLIP_TEXT) == (i32)10 && ckSystemLength((i32)UX_CLIP_HTML) > (i32)10,
        "the copy key in a drawn text view puts its text and its HTML on the system clipboard");
    u8* ours = g.stringForType((u8*)UX_PB_HTML);
    ckk(ckHas(ours, (u8*)"bold") && !ckHas(ours, (u8*)"StartFragment:"), "...and that HTML reads back as the page, without the platform's framing");
    if (!ckPictures())
        {
        ckk(!UXPasteboard.general().hasType((u8*)UX_PB_PNG), "no pictures on this backend: public.png is never listed");
        return;
        }
    // another app copies a picture: it arrives as PNG with its pixels
    u32 px[4];
    px[0] = (u32)$FFFF0000;
    px[1] = (u32)$FF00FF00;
    px[2] = (u32)$FF0000FF;
    px[3] = (u32)$FFFFFFFF;
    ckOtherPicture((i32)2, (i32)2, &px[0]);
    ckk(ckListed(g.types(), (u8*)UX_PB_PNG) && g.hasType((u8*)UX_PB_PNG), "a picture another app copied is listed as public.png");
    Data* png = g.dataForType((u8*)UX_PB_PNG);
    UXImage* im = png != (Data*)0 ? UXPng.decode(png.bytes(), (i32)png.length()) : (UXImage*)0;
    ckk(im != (UXImage*)0 && im.w == (i32)2 && im.h == (i32)2 && (im.px[0] & (u32)$FFFFFF) == (u32)$FF0000 &&
        (im.px[1] & (u32)$FFFFFF) == (u32)$00FF00 && (im.px[2] & (u32)$FFFFFF) == (u32)$0000FF,
        "...and reads back as a PNG with its pixels");
    if (!ckWritesPictures())
        {
        return; // a picture is read here, not written
        }
    // a picture of the app's own, for other apps
    UXImage* mine = UXImage.make((i32)3, (i32)1);
    mine.px[0] = (u32)$FF112233;
    mine.px[1] = (u32)$FF445566;
    mine.px[2] = (u32)$FF778899;
    Data* enc = UXPngEncode.encode(mine);
    g.clearContents();
    g.setData(enc, (u8*)UX_PB_PNG);
    ckk(ckSystemLength((i32)UX_CLIP_PNG) > (i32)0, "setData puts a PNG on the system clipboard");
    Data* again = g.dataForType((u8*)UX_PB_PNG);
    UXImage* im2 = again != (Data*)0 ? UXPng.decode(again.bytes(), (i32)again.length()) : (UXImage*)0;
    ckk(im2 != (UXImage*)0 && im2.w == (i32)3 && (im2.px[1] & (u32)$FFFFFF) == (u32)$445566, "...and it reads back with its pixels");
    }
