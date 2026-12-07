// test_qrcode.xc — UXQRCode: the version, size and level chosen for some data, and the modules of each
// code printed (one row a line, after "QR <expected text>"), for run_qrcode.sh to have a reader decode;
// and UXQRView drawing one (AppKit headless), its pixels printed the same way, a module a pixel.
#import <Stdio.xc>
#import "UXQRCode.xc"
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXQRView.xc"

void ux_ak_set_capture(i32 on);
i32 ux_ak_window_snapshot(i32 handle, i32 x, i32 y, i32 w, i32 h, u32* out);

i32 gFails = 0;
void ck(bool ok, u8* what, i32 v)
    {
    Stdio.printf("  %s %s (%d)\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what, v);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
void dump(UXQRCode* q, u8* text)
    {
    Stdio.printf("QR %s\n", text);
    u8 row[200];
    for (i32 y = (i32)0; y < q.size; y = y + (i32)1)
        {
        for (i32 x = (i32)0; x < q.size; x = x + (i32)1)
            {
            row[x] = q.dark(x, y) ? (u8)49 : (u8)48;
            }
        row[q.size] = (u8)0;
        Stdio.printf("%s\n", &row[0]);
        }
    Stdio.printf("END\n");
    }
void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXQRCode* a = UXQRCode.encodeText((u8*)"HELLO WORLD", (i32)UX_QR_M);
    ck(a.version == (i32)1 && a.size == (i32)21, "eleven bytes at M: version 1, 21 modules", a.version);
    ck(a.ecl == (i32)UX_QR_Q, "...raised to Q, which still fits version 1", a.ecl);
    dump(a, (u8*)"HELLO WORLD");
    u8* pair = (u8*)"e3pair:v1:6Q2Z9A7B-KX4M-PL8R-TW3E-YH5N:relay.example.net:443";
    UXQRCode* b = UXQRCode.encodeText(pair, (i32)UX_QR_M);
    ck(b.version >= (i32)3 && b.size == (i32)17 + (i32)4 * b.version, "a pairing link: a bigger version", b.version);
    dump(b, pair);
    u8 big[300];
    for (i32 i = (i32)0; i < (i32)299; i = i + (i32)1)
        {
        big[i] = (u8)((i32)65 + i % (i32)26);
        }
    big[299] = (u8)0;
    UXQRCode* c = UXQRCode.encodeText(&big[0], (i32)UX_QR_H);
    ck(c.version >= (i32)7 && c.ecl == (i32)UX_QR_H, "299 bytes at H: version 7 or more (version information drawn)", c.version);
    dump(c, &big[0]);
    u8 huge[3000];
    for (i32 i = (i32)0; i < (i32)2999; i = i + (i32)1)
        {
        huge[i] = (u8)97;
        }
    huge[2999] = (u8)0;
    ck(UXQRCode.encodeText(&huge[0], (i32)UX_QR_L) == (UXQRCode*)0, "2999 bytes do not fit version 40", (i32)0);
    huge[2900] = (u8)0;
    for (i32 i = (i32)0; i < (i32)2900; i = i + (i32)1)
        {
        huge[i] = (u8)((i32)48 + i % (i32)10);
        }
    UXQRCode* d = UXQRCode.encodeText(&huge[0], (i32)UX_QR_L);
    ck(d != (UXQRCode*)0 && d.version == (i32)40 && d.size == (i32)177, "2900 bytes at L: version 40, 177 modules", d == (UXQRCode*)0 ? (i32)0 : d.version);
    dump(d, &huge[0]);
    // the view: a pairing code drawn, read off the window's pixels
    UXAppKitDriver* drv = new UXAppKitDriver();
    gDriver = drv;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    drv.boot(&sw, &sh);
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Pair", UXGeom.make((i16)0, (i16)0, (i16)300, (i16)300), content);
    UXQRView* qv = new UXQRView();
    content.addSubview(qv, UXGeom.make((i16)10, (i16)10, (i16)280, (i16)280));
    qv.setText(pair);
    win.tree.finalise();
    win.displayAll();
    i32 m = qv.moduleSize();
    i32 n = qv.qrCode().size;
    ck(m >= (i32)2 && (n + (i32)8) * m <= (i32)280, "the view fits the code and its quiet zone at whole pixels a module", m);
    u32* px = (u32*)malloc((u32)(300 * 300 * 4));
    ux_ak_window_snapshot(win.handle, (i32)0, (i32)0, (i32)300, (i32)300, px);
    i32 ox = (i32)10 + ((i32)280 - n * m) / (i32)2;
    i32 oy = (i32)10 + ((i32)280 - n * m) / (i32)2;
    Stdio.printf("QR %s\n", pair);
    u8 row[200];
    i32 wrong = (i32)0;
    for (i32 y = (i32)0; y < n; y = y + (i32)1)
        {
        for (i32 x = (i32)0; x < n; x = x + (i32)1)
            {
            u32 p = px[(oy + y * m + m / (i32)2) * (i32)300 + ox + x * m + m / (i32)2];
            bool dk = (p & (u32)255) < (u32)128;
            row[x] = dk ? (u8)49 : (u8)48;
            wrong = wrong + (dk != qv.qrCode().dark(x, y) ? (i32)1 : (i32)0);
            }
        row[n] = (u8)0;
        Stdio.printf("%s\n", &row[0]);
        }
    Stdio.printf("END\n");
    ck(wrong == (i32)0, "every module drawn as the code has it", wrong);
    u32 qz = px[(oy - (i32)2) * (i32)300 + ox - (i32)2];
    ck((qz & (u32)255) > (u32)200, "the quiet zone is white", (i32)(qz & (u32)255));
    free((pointer)px);
    Stdio.printf(gFails == (i32)0 ? "PASS: QR codes made\n" : "FAIL: %d check(s)\n", gFails);
    }
