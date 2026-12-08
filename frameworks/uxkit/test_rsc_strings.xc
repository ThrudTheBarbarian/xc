// test_rsc_strings.xc — string keys and form properties (UXRSC-JSON.md §5-6), on the web driver under
// node.  UXStrings: a key's text, the fallback to English and then to the key, numbered and sequential
// arguments, plural categories (English, French, Russian, Japanese); and a JSON form whose label,
// button and field placeholder are keys: shown in the current language, the button as wide as its
// looked-up text; a custom view taking "style" through UXFormProperties; a UXFormGrid loaded as itself.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXRsc.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"
#import "UXStrings.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool is(String* s, u8* want)
    {
    bool ok = s != (String*)0 && s.equals(String.withCString(want));
    if (!ok)
        {
        Stdio.printf("    (got '%s', wanted '%s')\n", s != (String*)0 ? s.cString() : (u8*)"(none)", want);
        }
    return ok;
    }
Data* dataOf(u8* s)
    {
    String* t = String.withCString(s);
    return Data.withBytes(t.cString(), t.byteLength());
    }
class SecurityLine : UXView <UXFormProperties>
    {
    String* style;
    bool setFormProperty(u8* key, u8* value)
        {
        if (String.withCString(key).equals(String.withCString("style")))
            {
            style = String.withCString(value);
            return true;
            }
        return false;
        }
    }
Object* factory(u8* cls)
    {
    if (String.withCString(cls).equals(String.withCString("E3SecurityLine")))
        {
        return (Object*)new SecurityLine();
        }
    return (Object*)0;
    }
class Owner : Object<UXDesignable>
    {
    bool setOutlet(u8* name, Object* value)
        {
        return false;
        }
    bool wireAction(u8* name, UXControl* control)
        {
        return false;
        }
    }
UXView* viewNamed(UXRscInstance* ni, u8* name)
    {
    for (u32 i = (u32)0; i < ni.objs.count(); i = i + (u32)1)
        {
        UXRscObject* o = (UXRscObject* ?)ni.objs.get(i);
        if (o.name != (u8*)0 && String.withCString(o.name).equals(String.withCString(name)))
            {
            return (UXView* ?)ni.views.get(i);
            }
        }
    return (UXView*)0;
    }
void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);

    // UXStrings
    Data* en = dataOf((u8*)"{ // English\n \"setup.title\": \"Add an account\",\n \"setup.go\": \"Continue\",\n \"setup.addr\": \"you@example.org\",\n \"warn.plain\": \"%1$@ will receive this unencrypted\",\n \"warn.two\": \"%2$@ and %1$@\",\n \"seq\": \"%@, %@ (100%%)\",\n \"inbox.unread\": { \"one\": \"%d unread message\", \"other\": \"%d unread messages\" },\n \"en.only\": \"English only\" }");
    ck(UXStrings.loadJSON((u8*)"en", en), "an English strings file loads (comments allowed)");
    UXStrings.loadJSON((u8*)"de", dataOf((u8*)"{ \"setup.title\": \"Konto hinzuf\u00fcgen\", \"setup.go\": \"Weiter\" }"));
    ck(is(UXStrings.text((u8*)"setup.title"), (u8*)"Add an account"), "a key's text (English by default)");
    UXStrings.setLanguage((u8*)"de");
    ck(is(UXStrings.text((u8*)"setup.title"), (u8*)"Konto hinzuf\u00fcgen"), "in German");
    ck(is(UXStrings.text((u8*)"en.only"), (u8*)"English only"), "a key German lacks falls back to English");
    ck(is(UXStrings.text((u8*)"no.such.key"), (u8*)"no.such.key"), "a key nobody has shows itself");
    UXStrings.setLanguage((u8*)"en");
    ck(is(UXStrings.format1((u8*)"warn.plain", String.withCString("Dave")), (u8*)"Dave will receive this unencrypted"), "a numbered argument");
    ck(is(UXStrings.format2((u8*)"warn.two", String.withCString("A"), String.withCString("B")), (u8*)"B and A"), "arguments out of order");
    ck(is(UXStrings.format2((u8*)"seq", String.withCString("x"), String.withCString("y")), (u8*)"x, y (100%)"), "sequential arguments and a percent sign");
    ck(is(UXStrings.plural((u8*)"inbox.unread", (i32)1), (u8*)"1 unread message") && is(UXStrings.plural((u8*)"inbox.unread", (i32)5), (u8*)"5 unread messages"),
       "English plurals");
    ck(is(UXStrings.category(String.withCString("fr"), (i32)0), (u8*)"one") && is(UXStrings.category(String.withCString("ru"), (i32)22), (u8*)"few") &&
           is(UXStrings.category(String.withCString("ru"), (i32)11), (u8*)"many") && is(UXStrings.category(String.withCString("ru"), (i32)21), (u8*)"one") &&
           is(UXStrings.category(String.withCString("ja"), (i32)1), (u8*)"other"),
       "plural categories: French 0, Russian 22/11/21, Japanese");

    // a form with keys and a custom property
    UXRsc.registerViewFactory((pointer)&factory);
    UXRscJson* c = new UXRscJson();
    ck(c.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Setup\", \"width\": 400, \"height\": 300, \"views\": [ { \"id\": \"title\", \"class\": \"UXLabel\", \"text\": { \"key\": \"setup.title\" }, \"top\": 20, \"left\": 20 }, { \"id\": \"addr\", \"class\": \"UXTextField\", \"placeholder\": { \"key\": \"setup.addr\" }, \"below\": \"title\", \"left\": 20, \"right\": 20 }, { \"id\": \"strip\", \"class\": \"E3SecurityLine\", \"style\": \"warning\", \"below\": \"addr\", \"left\": 0, \"right\": 0, \"height\": 4 }, { \"id\": \"go\", \"class\": \"UXButton\", \"text\": { \"key\": \"setup.go\" }, \"bottom\": 20, \"right\": 20, \"default\": true }, { \"id\": \"pw\", \"class\": \"UXTextField\", \"secure\": true, \"top\": 200, \"left\": 20, \"right\": 20 } ] } ] }"),
                 String.withCString("setup.json")),
       "a form with string keys compiles");
    for (u32 i = (u32)0; i < c.errors.count(); i = i + (u32)1)
        {
        Stdio.printf("    (%s)\n", ((String*)c.errors.get(i)).cString());
        }
    Data* bytes = UXRscWriter.write(c.doc);
    UXRscDoc* doc = UXRscReader.read(bytes.bytes(), (i32)bytes.length());
    UXStrings.setLanguage((u8*)"de");
    UXRscInstance* ni = UXRsc.loadDocAs(doc, (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE, (UXDesignable*)new Owner(), (UXView*)0);
    ck(ni != (UXRscInstance*)0, "it loads");
    UXLabel* title = (UXLabel* ?)(Object*)viewNamed(ni, (u8*)"title");
    UXButton* go = (UXButton* ?)(Object*)viewNamed(ni, (u8*)"go");
    UXTextField* addr = (UXTextField* ?)(Object*)viewNamed(ni, (u8*)"addr");
    SecurityLine* strip = (SecurityLine* ?)(Object*)viewNamed(ni, (u8*)"strip");
    ck(title != (UXLabel*)0 && is(String.withCString(title.title), (u8*)"Konto hinzuf\u00fcgen"), "the label shows its key's German text");
    ck(go != (UXButton*)0 && is(String.withCString(go.title), (u8*)"Weiter"), "the button too");
    ck(addr != (UXTextField*)0 && is(String.withCString(addr.place), (u8*)"you@example.org"), "the field's placeholder falls back to English");
    i32 want = gDriver.textWidth((u8*)"Weiter", (i32)13) + (i32)32;
    i32 minW = UXMetrics.minWidthFor((i32)UXKindButton, (i32)UX_FORM_DESKTOP);
    want = want > minW ? want : minW;
    ck(go != (UXButton*)0 && (i32)go.frame().w == want, "the button is as wide as its looked-up text (or its minimum)");
    ck(strip != (SecurityLine*)0 && is(strip.style, (u8*)"warning"), "the custom view took its style (UXFormProperties)");
    ck(ni.defaultButton != (UXControl*)0 && ni.defaultButton == (UXControl*)(Object*)go, "\"default\": true: the load hands back the button for the window");
    UXTextField* pw = (UXTextField* ?)(Object*)viewNamed(ni, (u8*)"pw");
    ck(pw != (UXTextField*)0 && pw.secure, "\"secure\": true masks a field");
    // a form grid loads as the container, not a placeholder, and lays its rows out at this platform's sizes
    UXStrings.setLanguage((u8*)"en");
    UXRscJson* c2 = new UXRscJson();
    ck(c2.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Account\", \"width\": 400, \"height\": 200, \"views\": [ { \"id\": \"grid\", \"class\": \"UXFormGrid\", \"top\": 10, \"left\": 10, \"right\": 10, \"bottom\": 10, \"columnGap\": 12, \"views\": [ { \"id\": \"l1\", \"class\": \"UXLabel\", \"text\": { \"key\": \"setup.go\" } }, { \"id\": \"f1\", \"class\": \"UXTextField\" } ] } ] } ] }"),
                  String.withCString("account.json")),
       "a form with a UXFormGrid compiles");
    for (u32 i = (u32)0; i < c2.errors.count(); i = i + (u32)1)
        {
        Stdio.printf("    (%s)\n", ((String*)c2.errors.get(i)).cString());
        }
    Data* b2 = UXRscWriter.write(c2.doc);
    UXRscDoc* d2 = UXRscReader.read(b2.bytes(), (i32)b2.length());
    UXRscInstance* n2 = UXRsc.loadDocAs(d2, (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE, (UXDesignable*)new Owner(), (UXView*)0);
    UXView* grid = viewNamed(n2, (u8*)"grid");
    UXView* l1 = viewNamed(n2, (u8*)"l1");
    UXView* f1 = viewNamed(n2, (u8*)"f1");
    ck(grid != (UXView*)0 && grid.className().equals(String.withCString("UXFormGrid")), "the grid is a UXFormGrid (not a placeholder)");
    i32 lw = gDriver.textWidth((u8*)"Continue", (i32)13) + (i32)6; // a label's text and its insets
    ck(l1 != (UXView*)0 && f1 != (UXView*)0 && (i32)l1.frame().w == lw && (i32)f1.frame().x == lw + (i32)12 && (i32)f1.frame().w == (i32)380 - lw - (i32)12,
       "its field starts after the label column (the label's measured text) and the gap, and fills the rest");
    // by name, relayout after code shows a hidden row, and a centred label
    UXRscJson* c3 = new UXRscJson();
    ck(c3.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"First\", \"views\": [ { \"id\": \"x\", \"top\": 0, \"left\": 0 } ], \"themes\": { \"phone\": { \"x\": { \"left\": 4 } } } }, { \"form\": \"Manual\", \"width\": 300, \"height\": 200, \"views\": [ { \"id\": \"a\", \"class\": \"UXLabel\", \"text\": \"Server\", \"top\": 10, \"left\": 10, \"height\": 20 }, { \"id\": \"server\", \"class\": \"UXTextField\", \"below\": \"a\", \"gap\": 8, \"left\": 10, \"right\": 10, \"height\": 24, \"hidden\": true }, { \"id\": \"after\", \"class\": \"UXLabel\", \"text\": \"123 456\", \"below\": \"server\", \"gap\": 8, \"left\": 10, \"right\": 10, \"height\": 20, \"align\": \"centre\" } ] } ] }"),
                  String.withCString("manual.json")),
       "two forms compile");
    Data* b3 = UXRscWriter.write(c3.doc);
    UXRscInstance* n3 = UXRsc.loadNamed(b3.bytes(), (i32)b3.length(), (u8*)"Manual", (UXDesignable*)new Owner(), (UXView*)0);
    ck(n3 != (UXRscInstance*)0 && viewNamed(n3, (u8*)"server") != (UXView*)0, "loadNamed: the second form by its name (its formId is not 1)");
    UXView* server = viewNamed(n3, (u8*)"server");
    UXView* after = viewNamed(n3, (u8*)"after");
    ck(server != (UXView*)0 && server.isHidden() && (i32)after.frame().y == (i32)38, "the hidden row is hidden and the next closes up");
    server.setHidden(false);
    n3.relayout();
    ck((i32)server.frame().h == (i32)24 && (i32)after.frame().y == (i32)70, "shown from code, relayout(): the row takes its place, the next moves down");
    server.setHidden(true);
    n3.relayout();
    ck((i32)after.frame().y == (i32)38, "...and hidden again it closes up");
    UXLabel* al = (UXLabel* ?)(Object*)after;
    ck(al != (UXLabel*)0 && al.alignment() == (i32)UX_ALIGN_CENTER, "\"align\": \"centre\" centres a label's text");
    ck(UXRsc.loadNamed(b3.bytes(), (i32)b3.length(), (u8*)"Nope", (UXDesignable*)new Owner(), (UXView*)0) == (UXRscInstance*)0, "no form by that name: 0");

    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: string keys and form properties\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
