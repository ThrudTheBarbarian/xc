// test_token_lights.xc — a traffic light on UXTokenField's chips (run_token_lights.sh): UX_TOKEN_LIGHT_GREEN,
// _AMBER and _RED each light one of three lamps before the label (red at the top, amber, green), the
// others grey; the lit colours are brighter in the dark appearance; a screen reader hears "Safe",
// "Take care" or "Danger" first, so the colour is never the only sign.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTokenField.xc"
void ux_ak_set_capture(i32 on);
void ux_ak_test_set_appearance(i32 mode);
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
bool same(u8* a, u8* b)
    {
    return String.withCString(a).equals(String.withCString(b));
    }
bool gKeyFound; // d@'s style arrives after it is laid out, as a key lookup's answer does
class Lights : Object<UXTokenFieldDelegate>
    {
    i32 styleForToken(UXTokenField* f, u8* v)
        {
        if (same(v, (u8*)"g@example.org")) { return (i32)UX_TOKEN_LIGHT_GREEN; }
        if (same(v, (u8*)"a@example.org")) { return (i32)UX_TOKEN_LIGHT_AMBER; }
        if (same(v, (u8*)"r@example.org")) { return (i32)UX_TOKEN_LIGHT_RED; }
        if (same(v, (u8*)"s@example.org")) { return (i32)UX_TOKEN_LIGHT_GREEN | (i32)UX_TOKEN_SECURE; }
        if (same(v, (u8*)"x@example.org")) { return (i32)UX_TOKEN_LIGHT_GREEN | (i32)UX_TOKEN_LIGHT_RED; }
        if (same(v, (u8*)"d@example.org")) { return gKeyFound ? (i32)UX_TOKEN_LIGHT_AMBER | (i32)UX_TOKEN_OPEN_LOCK | (i32)UX_TOKEN_PROVISIONAL : (i32)0; }
        return (i32)0;
        }
    u8* labelForToken(UXTokenField* f, u8* v)
        {
        return (u8*)"Name";
        }
    }
UXTokenItem* item(UXTokenField* f, i32 k)
    {
    return (UXTokenItem* ?)f.tokens.get((u16)k);
    }
u32* gPx;
Lights* gLights; // the field holds its delegate weakly
UXWindow* gWin;
UXTokenField* gTo;
// the centre of lamp k (0 red, 1 amber, 2 green) of chip i, as the window shows it
u32 lamp(i32 i, i32 k)
    {
    ux_ak_window_snapshot(gWin.handle, (i32)0, (i32)0, (i32)600, (i32)200, gPx);
    UXRect ta = gTo.chips.absoluteFrame();
    UXTokenItem* it = item(gTo, i);
    i32 x = (i32)ta.x + (i32)it.x + (i32)6 + (i32)1 + (i32)2;
    i32 y = (i32)ta.y + (i32)it.y + (i32)4 + k * (i32)5 + (i32)2;
    return gPx[y * (i32)600 + x] & (u32)$FFFFFF;
    }
bool near(u32 p, u32 want)
    {
    i32 d = (i32)0;
    for (u32 sh = (u32)0; sh < (u32)24; sh = sh + (u32)8)
        {
        i32 x = (i32)((p >> sh) & (u32)255) - (i32)((want >> sh) & (u32)255);
        d = d + (x < (i32)0 ? (i32)0 - x : x);
        }
    return d < (i32)40;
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
    ux_ak_test_set_appearance((i32)1);
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Compose", UXGeom.make((i16)0, (i16)0, (i16)600, (i16)200), content);
    app.addWindow(gWin);
    gTo = new UXTokenField();
    content.addSubview(gTo, UXGeom.make((i16)10, (i16)20, (i16)580, (i16)60));
    gLights = new Lights();
    gTo.setDelegate(gLights);
    gWin.tree.finalise();
    gTo.addToken((u8*)"p@example.org");
    gTo.addToken((u8*)"g@example.org");
    gTo.addToken((u8*)"a@example.org");
    gTo.addToken((u8*)"r@example.org");
    gTo.addToken((u8*)"s@example.org");
    gTo.addToken((u8*)"x@example.org");
    gWin.displayAll();
    gPx = (u32*)malloc((u32)(600 * 200 * 4));
    i32 w0 = gTo.chipWidth(item(gTo, 0));
    ck(gTo.chipWidth(item(gTo, 1)) == w0 + (i32)8, "a light takes room before the label", gTo.chipWidth(item(gTo, 1)) - w0);
    ck(gTo.chipWidth(item(gTo, 4)) == w0 + (i32)20, "...and a lock after it", gTo.chipWidth(item(gTo, 4)) - w0);
    ck(near(lamp(1, 2), (u32)$1E8E3E) && near(lamp(1, 0), (u32)$C9C9C9) && near(lamp(1, 1), (u32)$C9C9C9),
       "green: the bottom lamp lit #1E8E3E, the others grey", (i32)lamp(1, 2));
    ck(near(lamp(2, 1), (u32)$C77700) && near(lamp(2, 2), (u32)$C9C9C9), "amber: the middle lamp lit #C77700", (i32)lamp(2, 1));
    ck(near(lamp(3, 0), (u32)$C5221F) && near(lamp(3, 2), (u32)$C9C9C9), "red: the top lamp lit #C5221F", (i32)lamp(3, 0));
    ck(near(lamp(5, 0), (u32)$C5221F) && near(lamp(5, 2), (u32)$C9C9C9), "one light at a time: red wins", (i32)lamp(5, 2));
    // a screen reader
    Array* acc = new Array();
    gTo.accessibilityItems(acc);
    UXAccItem* ag = (UXAccItem* ?)acc.get((u32)1);
    UXAccItem* ar = (UXAccItem* ?)acc.get((u32)3);
    UXAccItem* as = (UXAccItem* ?)acc.get((u32)4);
    UXAccItem* ap = (UXAccItem* ?)acc.get((u32)0);
    Stdio.printf("  (read: \"%s\" / \"%s\" / \"%s\")\n", ag.label, ar.label, as.label);
    ck(same(ag.label, (u8*)"Safe, Name") && same(ar.label, (u8*)"Danger, Name") && same(((UXAccItem* ?)acc.get((u32)2)).label, (u8*)"Take care, Name"),
       "read first as Safe, Take care, Danger", (i32)0);
    ck(same(as.label, (u8*)"Safe, Name, encrypted") && same(ap.label, (u8*)"Name"), "...before the lock's words; a chip with no light as before", (i32)0);
    // a chip whose style arrives after it was laid out (a light and an open lock, found later): the next
    // draw lays it out again, so its x does not land on its label
    gTo.addToken((u8*)"d@example.org");
    gWin.displayAll();
    i32 before = (i32)item(gTo, 6).w;
    gKeyFound = true;
    gWin.displayAll();
    ux_ak_window_snapshot(gWin.handle, (i32)0, (i32)0, (i32)600, (i32)200, gPx);
    ck((i32)item(gTo, 6).w == gTo.chipWidth(item(gTo, 6)) && (i32)item(gTo, 6).w == before + (i32)23,
       "a style that comes later: the chip is laid out again, wide enough for its light and open lock", (i32)item(gTo, 6).w - before);
    gKeyFound = false;
    gTo.stylesChanged();
    ck((i32)item(gTo, 6).w == before, "...and stylesChanged() lays it out at once", (i32)item(gTo, 6).w);
    gKeyFound = true;
    gTo.stylesChanged();
    // the dark appearance: brighter lit colours
    ux_ak_test_set_appearance((i32)2);
    ck(near(lamp(1, 2), (u32)$34C759) && near(lamp(2, 1), (u32)$FFB020) && near(lamp(3, 0), (u32)$FF5A52),
       "dark: green #34C759, amber #FFB020, red #FF5A52", (i32)lamp(1, 2));
    // the chip itself: a deep tint, not the light one (sampled inside the plain chip, before its label)
    ux_ak_window_snapshot(gWin.handle, (i32)0, (i32)0, (i32)600, (i32)200, gPx);
    UXRect ta2 = gTo.chips.absoluteFrame();
    u32 fill = gPx[((i32)ta2.y + (i32)item(gTo, 0).y + (i32)11) * (i32)600 + (i32)ta2.x + (i32)item(gTo, 0).x + (i32)4] & (u32)$FFFFFF;
    ck(near(fill, (u32)$263A5C), "dark: the chip is a deep blue (#263A5C)", (i32)fill);
    ux_ak_test_set_appearance((i32)0);
    Stdio.printf(gFails == (i32)0 ? "PASS: traffic lights on token chips\n" : "FAIL: %d check(s)\n", gFails);
    }
