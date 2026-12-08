// test_uxrsc.xc — JSON forms compiled (UXRscJson), written, and read back by the rsc reader: the
// pairing form's two themes as two trees bonded by logical ids, frames at reference metrics (the
// phone's cancel edge to edge), the class override for a class with no GEM type, the placement rules
// kept in the layout attribute, the outlet and the action; and errors with file, line and view id.
#import <Stdio.xc>
#import "Foundation.xc"
#import "Files.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"
#import "UXRscRead.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
UXRscObject* named(UXRscObject* parent, u8* name)
    {
    for (i32 i = (i32)0; i < parent.childCount(); i = i + (i32)1)
        {
        UXRscObject* c = parent.childAt(i);
        if (c.name != (u8*)0 && String.withCString(c.name).equals(String.withCString(name)))
            {
            return c;
            }
        }
    return (UXRscObject*)0;
    }
bool frame(UXRscObject* o, i32 x, i32 y, i32 w, i32 h)
    {
    if (o == (UXRscObject*)0)
        {
        return false;
        }
    bool ok = o.x == x && o.y == y && o.w == w && o.h == h;
    if (!ok)
        {
        Stdio.printf("    (%s is %d,%d %dx%d)\n", o.name, o.x, o.y, o.w, o.h);
        }
    return ok;
    }
bool hasError(UXRscJson* c, u8* text)
    {
    for (u32 i = (u32)0; i < c.errors.count(); i = i + (u32)1)
        {
        if (((String*)c.errors.get(i)).contains(String.withCString(text)))
            {
            return true;
            }
        }
    Stdio.printf("    (no error with \"%s\"; got:", text);
    for (u32 i = (u32)0; i < c.errors.count(); i = i + (u32)1)
        {
        Stdio.printf(" [%s]", ((String*)c.errors.get(i)).cString());
        }
    Stdio.printf(")\n");
    return false;
    }
UXRscJson* compileText(u8* text)
    {
    UXRscJson* c = new UXRscJson();
    c.compile(String.withCString(text), String.withCString("t.json"));
    return c;
    }
void main(i32 argc, u8** argv)
    {
    String* text = Files.readText(String.withCString(argc > 1 ? argv[1] : (u8*)"tests/uxrsc/pairing.rsc.json"));
    UXRscJson* c = new UXRscJson();
    bool ok = c.compile(text, String.withCString("pairing.rsc.json"));
    for (u32 i = (u32)0; i < c.errors.count(); i = i + (u32)1)
        {
        Stdio.printf("    (%s)\n", ((String*)c.errors.get(i)).cString());
        }
    ck(ok, "the pairing form compiles");
    Data* bytes = UXRscWriter.write(c.doc);
    UXRscDoc* d = UXRscReader.read(bytes.bytes(), (i32)bytes.length());
    ck(d != (UXRscDoc*)0, "the .rsc reads back");
    if (d == (UXRscDoc*)0)
        {
        Stdio.printf("FAIL: %d\n", gFails);
        return;
        }
    ck(d.treeCount() == (i32)2 && d.formCount() == (i32)1, "one form, two trees (desktop and phone)");
    UXRscForm* f = d.formAt((i32)0);
    UXRscVariant* any = f.find((i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE);
    UXRscVariant* phone = f.find((i32)UXR_V_PHONE, (i32)UXR_V_ORIENT_NONE);
    ck(any != (UXRscVariant*)0 && phone != (UXRscVariant*)0, "the base is the desktop layout (as Rocks has it), the theme the phone's");
    UXRscObject* root = any.tree.root;
    ck(root.w == (i32)400 && root.h == (i32)600, "the form's size");
    UXRscObject* title = named(root, (u8*)"title");
    UXRscObject* scanner = named(root, (u8*)"scanner");
    UXRscObject* cancel = named(root, (u8*)"cancel");
    ck(title != (UXRscObject*)0 && title.type == (i32)UXR_T_STRING && String.withCString(title.text).equals(String.withCString("Pair a device")),
       "title: a label with its text");
    ck(cancel != (UXRscObject*)0 && cancel.type == (i32)UXR_T_BUTTON, "cancel: a button");
    ck(frame(title, (i32)20, (i32)20, (i32)360, (i32)20), "title's frame");
    // "Show my code instead" is 20 characters: 20*7+32 = 172 wide, centred in 400
    ck(frame(cancel, (i32)114, (i32)552, (i32)172, (i32)28), "cancel's frame: natural width, centred, 20 from the bottom");
    ck(frame(scanner, (i32)20, (i32)48, (i32)360, (i32)496), "scanner's frame: between title and cancel");
    ck(scanner != (UXRscObject*)0 && scanner.type == (i32)UXR_T_IBOX && String.withCString(d.classOf(any.tree, scanner)).equals(String.withCString("UXQRScanner")),
       "the scanner: an IBOX with the class override UXQRScanner");
    UXRscObject* pcancel = named(phone.tree.root, (u8*)"cancel");
    ck(frame(pcancel, (i32)0, (i32)552, (i32)400, (i32)28), "phone: cancel edge to edge");
    ck(pcancel != (UXRscObject*)0 && pcancel.logicalId == cancel.logicalId, "the same logical id in both trees");
    u8* lay = d.attrIn(f.formId, scanner.logicalId, (i32)UXR_ATTR_SHARED, (u8*)"layout");
    ck(lay != (u8*)0 && String.withCString(lay).contains(String.withCString("\"minHeight\":240")), "the scanner's rules are kept in its layout attribute");
    u32 bit = UXRscConnection.themeBit((i32)UXR_V_PHONE, (i32)UXR_V_ORIENT_NONE);
    u8* play = d.attrIn(f.formId, cancel.logicalId, (i32)bit, (u8*)"layout");
    ck(play != (u8*)0 && String.withCString(play).contains(String.withCString("\"left\":0")) && !String.withCString(play).contains(String.withCString("centreX")),
       "the phone's rules for cancel: its own layout attribute, centreX removed");
    bool outlet = false;
    bool action = false;
    for (u32 i = (u32)0; i < d.connections.count(); i = i + (u32)1)
        {
        UXRscConnection* cn = (UXRscConnection* ?)d.connections.get(i);
        String* m = String.withCString(cn.member);
        if (cn.kind == (i32)UXR_CONN_OUTLET && m.equals(String.withCString("scanner")) && cn.dst.space == (i32)UXR_REF_LOGICAL && cn.dst.b == scanner.logicalId)
            {
            outlet = true;
            }
        if (cn.kind == (i32)UXR_CONN_ACTION && m.equals(String.withCString("showCode")) && cn.src.b == cancel.logicalId)
            {
            action = true;
            }
        }
    ck(outlet, "the outlet: the owner's scanner is the scanner view");
    ck(action, "the action: cancel sends showCode to the owner");
    ck(String.withCString(d.ownerClass).equals(String.withCString("PairingController")), "the File's Owner's class");

    // the round trip: back to JSON gives what the source says, and compiling that gives the same bytes
    Map* back = UXRscJson.decompile(d);
    ck(UXRscJson.sameValue(c.src.value(), (Object*)back), "decompiled, it is the JSON it was compiled from (comments aside)");
    String* backText = (String*)0;
    try
        {
        backText = JSON.stringifyPretty((Object*)back);
        }
    catch (JSONError e)
        {
        }
    UXRscJson* c2 = new UXRscJson();
    ck(backText != (String*)0 && c2.compile(backText, String.withCString("back.json")), "...and it compiles");
    Data* bytes2 = UXRscWriter.write(c2.doc);
    ck(bytes2.length() == bytes.length() && memcmp((pointer)bytes2.bytes(), (pointer)bytes.bytes(), bytes.length()) == (i32)0,
       "...to the same bytes");

    // errors, with the file, the line and the view
    UXRscJson* e1 = compileText((u8*)"{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"F\",\n \"views\": [\n { \"id\": \"a\", \"top\": 0 },\n { \"id\": \"b\", \"below\": \"titel\" } ] } ] }");
    ck(hasError(e1, (u8*)"t.json:4: b: rules: no sibling view 'titel'"), "a missing sibling: file, line, view and name");
    UXRscJson* e2 = compileText((u8*)"{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"F\", \"views\": [ { \"id\": \"a\" } ],\n \"outlets\": { \"x\": \"nope\" } } ] }");
    ck(hasError(e2, (u8*)"t.json:2: x: outlet to no view 'nope'"), "an outlet to no view");
    UXRscJson* e3 = compileText((u8*)"{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"F\", \"views\": [ { \"id\": \"a\" },\n { \"id\": \"a\" } ] } ] }");
    ck(hasError(e3, (u8*)"t.json:2: a: a second view with the id 'a'"), "two views with one id");
    UXRscJson* e4 = compileText((u8*)"{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"F\", \"views\": [ { \"id\": \"a\" } ],\n \"themes\": { \"watch\": {} } } ] }");
    ck(hasError(e4, (u8*)"t.json:2: no theme (desktop, tablet, phone"), "an unknown theme");
    UXRscJson* e5 = compileText((u8*)"{ \"uxrsc\": 1,\n \"forms\": [ { \"form\": \"F\", \"views\": [ { \"id\": \"a\", } ] ");
    ck(e5.errors.count() == (u32)1 && hasError(e5, (u8*)"t.json: bad JSON at line 2"), "bad JSON: the line");
    // check --widths: two buttons that meet when the window is narrow
    UXRscJson* w1 = compileText((u8*)"{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Bar\", \"width\": 800, \"height\": 100, \"views\": [\n { \"id\": \"ok\", \"class\": \"UXButton\", \"left\": 20, \"width\": 200, \"top\": 10 },\n { \"id\": \"cancel\", \"class\": \"UXButton\", \"right\": 20, \"width\": 200, \"top\": 10 },\n { \"id\": \"panel\", \"top\": 50, \"left\": 20, \"right\": 20, \"height\": 40, \"minWidth\": 400 } ] } ] }");
    ck(w1.errors.count() == (u32)0, "a bar of two buttons compiles at its own width");
    Array<Number>* ws = new Array();
    ws.add(Number.withI64((i64)320));
    ws.add(Number.withI64((i64)800));
    w1.checkWidths(ws);
    ck(hasError(w1, (u8*)"t.json:2: at width 320, base: ok overlaps cancel by 120 x 28 px"), "at 320 the buttons overlap: the line, the width, by how much across and down");
    ck(hasError(w1, (u8*)"t.json:4: at width 320, base: panel falls outside its parent"), "...and the panel, held at its minimum width, spills out of the window");
    bool at800 = false;
    for (u32 i = (u32)0; i < w1.errors.count(); i = i + (u32)1)
        {
        at800 = at800 || ((String*)w1.errors.get(i)).contains(String.withCString("at width 800"));
        }
    ck(!at800, "at 800 nothing is wrong");
    UXRscObject* okObj = named(w1.doc.formAt((i32)0).variantAt((i32)0).tree.root, (u8*)"ok");
    UXRscObject* cancelObj = named(w1.doc.formAt((i32)0).variantAt((i32)0).tree.root, (u8*)"cancel");
    ck(w1.doc.formAt((i32)0).variantAt((i32)0).tree.root.w == (i32)800 && cancelObj != (UXRscObject*)0 && cancelObj.x == (i32)580 && okObj.x == (i32)20,
       "after the check, the form is back at its own width (what compile writes)");

    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: uxrsc compiles JSON forms\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
