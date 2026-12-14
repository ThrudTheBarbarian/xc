// test_win32_format_panels.xc — a Format menu's Show Fonts and Show Colours on Win32 (UXFormatPanels):
// the real ChooseFont and ChooseColor dialogs, opened from the menu items on the selection of the text
// view that has the keyboard (a RichEdit).  A hook (the driver's test slot, as in test_win32_pickers)
// reads what each REAL dialog opened on, then answers it as a user would: a family and a size, or a
// colour, and OK.  The choice must be on the selection, natively and in the view's HTML.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXFormatPanels.xc"
i32 SetDlgItemInt(pointer hwnd, i32 id, u32 v, i32 signed);
u32 GetDlgItemTextA(pointer hwnd, i32 id, u8* buf, i32 cap);
pointer SendDlgItemMessageA(pointer hwnd, i32 id, u32 msg, pointer wp, pointer lp);
pointer GetDlgItem(pointer hwnd, i32 id);
pointer SendMessageA(pointer hwnd, u32 msg, pointer wp, pointer lp);
void pickInList(pointer dlg, i32 id, u8* text)
    {
    SendDlgItemMessageA(dlg, id, (u32)$014D, (pointer)(i64)-1, (pointer)text); // CB_SELECTSTRING
    SendMessageA(dlg, (u32)$0111, (pointer)(i64)(((i32)1 << 16) | id), GetDlgItem(dlg, id)); // CBN_SELCHANGE
    }
i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool has(String* s, u8* sub)
    {
    return s != (String*)0 && s.contains(String.withCString(sub));
    }
// what the "user" does at the next dialog: 1 a colour + OK, 2 a font + OK, 3 cancel
i32 gAct;
i32 gSeen;
u8 gSeedFace[64];
i32 gSeedR;
i32 gSeedG;
i32 gSeedB;
pointer userAtDialog(pointer hwnd, u32 msg, pointer wp, pointer lp)
    {
    if (msg != (u32)$0110) // WM_INITDIALOG
        {
        return (pointer)0;
        }
    gSeen = gSeen + (i32)1;
    if (gAct == (i32)1)
        {
        // what it opened on: at WM_INITDIALOG lParam is the CHOOSECOLOR, and its rgbResult (a
        // COLORREF, 0x00BBGGRR, at byte 24 on win64) is the seed; the R/G/B boxes are not filled yet
        u32 seed = ((u32*)((u8*)lp + (i64)24))[0];
        gSeedR = (i32)(seed & (u32)$FF);
        gSeedG = (i32)((seed >> 8) & (u32)$FF);
        gSeedB = (i32)((seed >> 16) & (u32)$FF);
        SetDlgItemInt(hwnd, (i32)706, (u32)200, (i32)0);
        SetDlgItemInt(hwnd, (i32)707, (u32)100, (i32)0);
        SetDlgItemInt(hwnd, (i32)708, (u32)50, (i32)0);
        }
    if (gAct == (i32)2)
        {
        gSeedFace[0] = (u8)0;
        GetDlgItemTextA(hwnd, (i32)1136, &gSeedFace[0], (i32)64); // the family it opened on
        pickInList(hwnd, (i32)1136, (u8*)"Tahoma");
        pickInList(hwnd, (i32)1138, (u8*)"18");
        }
    PostMessageA(hwnd, (u32)$0111, (pointer)(gAct == (i32)3 ? (i32)2 : (i32)1), (pointer)0); // IDOK / IDCANCEL
    return (pointer)0;
    }

class Controller : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        UXWindow* win = new UXWindow();
        UXView* content = new UXView();
        win.open((u8*)"Format", UXGeom.make((i16)60, (i16)60, (i16)360, (i16)160), content);
        app.addWindow(win);
        UXTextView* tv = new UXTextView();
        content.addSubview(tv, UXGeom.make((i16)10, (i16)10, (i16)330, (i16)100));
        tv.setText(String.withCString((u8*)"plain then styled"));
        tv.setSelectedRange(Range.make((i32)11, (i32)6));
        win.makeFirstResponder((UXResponder*)tv);
        ck(UXFormatPanels.focusedText() == tv, "the focused text view is the one with the keyboard");
        UXMenu* m = new UXMenu();
        UXFormatPanels.addFormatItems(m);
        gW32TestDialogHook = (pointer)&userAtDialog;

        Stdio.printf("-- Show Fonts (ChooseFont)\n");
        gAct = (i32)2;
        m.items.get((u32)0).fire();
        ck(gSeen == (i32)1, "the menu item opened the real ChooseFont");
        UXTextStyle* st = tv.selectionStyle();
        Stdio.printf("  (opened on '%s'; now %s %d)\n", &gSeedFace[0], st.font != (String*)0 ? st.font.cString() : (u8*)"-", (i32)st.size);
        ck(st.font != (String*)0 && st.font.equals(String.withCString((u8*)"Tahoma")) && (i32)st.size == (i32)18, "the family and size chosen are on the selection");
        ck(has(tv.htmlText(), (u8*)"Tahoma"), "...and in the view's HTML");
        gAct = (i32)2;
        m.items.get((u32)0).fire();
        ck(gSeen == (i32)2 && UXStr.same(&gSeedFace[0], (u8*)"Tahoma"), "opened again, it shows the selection's font (Tahoma)");

        Stdio.printf("-- Show Colours (ChooseColor)\n");
        gAct = (i32)1;
        m.items.get((u32)1).fire();
        ck(gSeen == (i32)3 && gSeedR == (i32)0 && gSeedG == (i32)0 && gSeedB == (i32)0, "the menu item opened the real ChooseColor, on black (the view's ink)");
        ck(tv.selectionStyle().color == (i32)$C86432, "the colour chosen is on the selection");
        gAct = (i32)1;
        m.items.get((u32)1).fire();
        ck(gSeedR == (i32)200 && gSeedG == (i32)100 && gSeedB == (i32)50, "opened again, it shows the selection's colour");

        Stdio.printf("-- cancelled\n");
        gAct = (i32)3;
        m.items.get((u32)0).fire();
        m.items.get((u32)1).fire();
        ck(gSeen == (i32)6 && tv.selectionStyle().font.equals(String.withCString((u8*)"Tahoma")) && tv.selectionStyle().color == (i32)$C86432,
           "cancelling either dialog leaves the selection as it was");
        ck(tv.text().equals(String.withCString((u8*)"plain then styled")), "the text itself unchanged");

        win.close();
        Stdio.printf(gFails == (i32)0 ? "PASS: Win32 format panels apply the real dialogs' choice to the selection\n" : "FAIL: %d check(s)\n", gFails);
        app.stop();
        return (i32)0;
        }
    }

void main(void)
    {
    gFails = (i32)0;
    gSeen = (i32)0;
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    UXApplication* app = new UXApplication();
    app.setDelegate(new Controller());
    app.run();
    }
