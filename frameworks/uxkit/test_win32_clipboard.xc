// test_win32_clipboard.xc — UXPasteboard.general() is the system clipboard on Win32 (run_win32_clipboard.sh): its text goes
// to the system's clipboard and comes back from it, and the change count moves; another app's CF_HTML and
// CF_DIB arrive as public.html and public.png, and UXKit's copy puts CF_HTML and "PNG" there (clip_kinds_body.xc).
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPasteboard.xc"
UXWin32Driver* gD;
UXWindow* gW;
// another app's copy, through the Win32 calls themselves
void w32Put(u32 fmt, u8* b, i32 n, bool empty)
    {
    pointer mem = GlobalAlloc((u32)GMEM_MOVEABLE, (u64)(n + (i32)1));
    u8* p = (u8*)GlobalLock(mem);
    for (i32 i = (i32)0; i < n; i = i + (i32)1)
        {
        p[i] = b[i];
        }
    p[n] = (u8)0;
    GlobalUnlock(mem);
    OpenClipboard(gD.windowNative(gW.handle));
    if (empty)
        {
        EmptyClipboard();
        }
    SetClipboardData(fmt, mem);
    CloseClipboard();
    }
void w32PutText(u8* s)
    {
    i32 n = MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)s, (i32)-1, (pointer)0, (i32)0);
    pointer mem = GlobalAlloc((u32)GMEM_MOVEABLE, (u64)n * (u64)2);
    MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)s, (i32)-1, GlobalLock(mem), n);
    GlobalUnlock(mem);
    OpenClipboard(gD.windowNative(gW.handle));
    SetClipboardData((u32)CF_UNICODETEXT, mem);
    CloseClipboard();
    }
i32 gCkFails = 0;
void ckOtherHTML(u8* html, u8* text)
    {
    // CF_HTML as a browser writes it: offsets to the page and to the fragment
    String* pre = String.withCString((u8*)"<html><body><!--StartFragment-->");
    String* post = String.withCString((u8*)"<!--EndFragment--></body></html>");
    i32 hl = (i32)105;
    i32 sf = hl + (i32)pre.byteLength();
    i32 ef = sf + (i32)UXStr.len(html);
    i32 eh = ef + (i32)post.byteLength();
    u8 hdr[128];
    String* h = String.withCString((u8*)"Version:0.9\r\n");
    i32 vals[4];
    vals[0] = hl; vals[1] = eh; vals[2] = sf; vals[3] = ef;
    u8* names[4];
    names[0] = (u8*)"StartHTML:"; names[1] = (u8*)"EndHTML:"; names[2] = (u8*)"StartFragment:"; names[3] = (u8*)"EndFragment:";
    for (i32 k = (i32)0; k < (i32)4; k = k + (i32)1)
        {
        h.appendCString(names[k]);
        i32 v = vals[k];
        for (i32 i = (i32)9; i >= (i32)0; i = i - (i32)1)
            {
            hdr[i] = (u8)((i32)'0' + v % (i32)10);
            v = v / (i32)10;
            }
        hdr[10] = (u8)0;
        h.appendCString(&hdr[0]);
        h.appendCString((u8*)"\r\n");
        }
    h.append(pre);
    h.appendCString(html);
    h.append(post);
    w32Put(RegisterClipboardFormatA((u8*)"HTML Format"), h.cString(), (i32)h.byteLength(), true);
    w32PutText(text);
    }
void ckOtherPicture(i32 w, i32 h, u32* argb)
    {
    // a CF_DIB as Paint writes one: 24 bits a pixel, bottom row first, rows padded to four bytes
    i32 row = (w * (i32)3 + (i32)3) / (i32)4 * (i32)4;
    i32 n = (i32)40 + row * h;
    u8* b = new u8[n];
    for (i32 i = (i32)0; i < n; i = i + (i32)1)
        {
        b[i] = (u8)0;
        }
    b[0] = (u8)40;
    b[4] = (u8)w;
    b[8] = (u8)h;
    b[12] = (u8)1;
    b[14] = (u8)24;
    for (i32 y = (i32)0; y < h; y = y + (i32)1)
        {
        for (i32 x = (i32)0; x < w; x = x + (i32)1)
            {
            u32 p = argb[y * w + x];
            i32 o = (i32)40 + (h - (i32)1 - y) * row + x * (i32)3;
            b[o] = (u8)(p & (u32)255);
            b[o + (i32)1] = (u8)((p >> (u32)8) & (u32)255);
            b[o + (i32)2] = (u8)((p >> (u32)16) & (u32)255);
            }
        }
    w32Put((u32)CF_DIB, b, n, true);
    delete b;
    }
i32 ckSystemLength(i32 kind)
    {
    if (kind == (i32)UX_CLIP_TEXT)
        {
        u8* t = gD.clipboardText();
        return t != (u8*)0 ? (i32)UXStr.len(t) : (i32)-1;
        }
    Data* d = gD.w32ClipBytes(kind == (i32)UX_CLIP_HTML ? RegisterClipboardFormatA((u8*)"HTML Format") : RegisterClipboardFormatA((u8*)"PNG"));
    return d != (Data*)0 ? (i32)d.length() : (i32)-1;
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
bool same(u8* a, u8* b)
    {
    return a != (u8*)0 && b != (u8*)0 && String.withCString(a).equals(String.withCString(b));
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    gD = d;
    UXWindow* w = new UXWindow();   // the clipboard's owner, where the platform wants one
    gW = w;
    w.open((u8*)"Bridge", UXGeom.make((i16)40, (i16)40, (i16)200, (i16)100), new UXView());
    app.addWindow(w);
    w.displayAll();
    UXPasteboard* pb = UXPasteboard.general();
    i32 c0 = pb.currentChangeCount();
    pb.writeText((u8*)"x9-Bridge-Password");
    ck(same(d.clipboardText(), (u8*)"x9-Bridge-Password"), "writeText reaches the system clipboard");
    ck(pb.currentChangeCount() != c0, "...and the clipboard's change count moves");
    d.clipboardSetText((u8*)"copied elsewhere");
    ck(same(pb.text(), (u8*)"copied elsewhere"), "what the system clipboard holds is read back");
    clipKindsChecks(); // HTML and pictures, both ways
    gFails = gFails + gCkFails;
    Stdio.printf(gFails == (i32)0 ? "PASS: the clipboard (Win32)\n" : "FAIL: %d check(s)\n", gFails);
    }
