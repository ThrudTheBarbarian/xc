// test_rsc_rules_load.xc — a JSON form loaded (UXRsc) on a real driver (the web driver, under node):
// its rules resolved again at load with the platform's sizes — the button's standard height for the
// form factor and its text's measured width, the platform's spacing — not the reference ones it was
// compiled at; the phone theme with its own height and its cancel edge to edge; the autoresize masks
// the rules imply; and the outlet and action reaching the owner.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXRsc.xc"
#import "UXDisclosure.xc"
#import "UXRscJson.xc"

// counts the form's onLayout calls (UXRscInstance.onLayout)
class LayoutCount : Object
    {
    i32 n;
    i32 stripH;
    UXView* strip;
    void laidOut(UXRscInstance* form)
        {
        n = n + (i32)1;
        stripH = (i32)strip.frame().h;
        }
    }
#import "UXRscWrite.xc"
#import "UXTokenField.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
class PairingController : Object<UXDesignable>
    {
    UXView* scanner;
    i32 actions;
    bool setOutlet(u8* name, Object* value)
        {
        if (String.withCString(name).equals(String.withCString("scanner")))
            {
            scanner = (UXView* ?)value;
            return scanner != (UXView*)0;
            }
        return false;
        }
    bool wireAction(u8* name, UXControl* control)
        {
        if (String.withCString(name).equals(String.withCString("showCode")))
            {
            actions = actions + (i32)1;
            return true;
            }
        return false;
        }
    }
// (UXQRScanner lands with the camera work; the form names it, and this stands in for it)
class TestScanner : UXView
    {
    }
Object* makeScanner(u8* cls)
    {
    if (String.withCString(cls).equals(String.withCString("UXQRScanner")) || String.withCString(cls).equals(String.withCString("TestStrip")))
        {
        return (Object*)new TestScanner();
        }
    return (Object*)0;
    }
UXView* viewNamed(UXRscInstance* ni, u8* name)
    {
    return ni.viewNamed(name); // UXRscInstance's own lookup
    }
bool frame(UXView* v, i32 x, i32 y, i32 w, i32 h, u8* what)
    {
    if (v == (UXView*)0)
        {
        return false;
        }
    UXRect f = v.frame();
    bool ok = (i32)f.x == x && (i32)f.y == y && (i32)f.w == w && (i32)f.h == h;
    if (!ok)
        {
        Stdio.printf("    (%s is %d,%d %dx%d, wanted %d,%d %dx%d)\n", what, (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h, x, y, w, h);
        }
    return ok;
    }
i32 gFired = 0;
class DiscTarget : Object
    {
    void toggled(UXControl* c)
        {
        gFired = gFired + (i32)1;
        }
    }
DiscTarget* gDisc = new DiscTarget();
void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXRsc.registerViewFactory((pointer)&makeScanner);
    UXRscJson* c = new UXRscJson();
    ck(c.compile(String.withCString("// The pairing screen (e3mail): read the other device's code, or show yours instead.\n{\n  \"uxrsc\": 1,\n  \"forms\": [\n    {\n      \"form\": \"Pairing\",\n      \"owner\": \"PairingController\",\n      \"width\": 400,\n      \"height\": 600,\n      \"views\": [\n        { \"id\": \"title\", \"class\": \"UXLabel\", \"text\": \"Pair a device\", \"top\": 20, \"left\": 20, \"right\": 20 },\n        {\n          \"id\": \"scanner\", \"class\": \"UXQRScanner\",\n          \"below\": \"title\", \"gap\": \"standard\", \"left\": 20, \"right\": 20,\n          \"bottom\": { \"above\": \"cancel\" }, \"minHeight\": 240,\n        },\n        { \"id\": \"cancel\", \"class\": \"UXButton\", \"text\": \"Show my code instead\", \"bottom\": 20, \"centreX\": true, \"action\": \"showCode\" },\n      ],\n      \"outlets\": { \"scanner\": \"scanner\" },\n      \"themes\": {\n        // full width on a phone\n        \"phone\": { \"cancel\": { \"left\": 0, \"right\": 0, \"centreX\": null } },\n      },\n    },\n  ],\n}\n"), String.withCString("pairing.rsc.json")), "the pairing form compiles");
    Data* bytes = UXRscWriter.write(c.doc);
    UXRscDoc* doc = UXRscReader.read(bytes.bytes(), (i32)bytes.length());
    // the desktop: no desktop theme, so the any layout
    PairingController* owner = new PairingController();
    UXRscInstance* ni = UXRsc.loadDocAs(doc, (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE, (UXDesignable*)owner, (UXView*)0);
    ck(ni != (UXRscInstance*)0, "the form loads");
    i32 rs = UXMetrics.rowSpacingFor((i32)UX_FORM_DESKTOP);
    i32 bh = UXMetrics.stdHeightFor((i32)UXKindButton, (i32)UX_FORM_DESKTOP);
    i32 lh = UXMetrics.stdHeightFor((i32)UXKindLabel, (i32)UX_FORM_DESKTOP);
    i32 tw = gDriver.textWidth((u8*)"Show my code instead", (i32)13) + (i32)32;
    i32 bw = tw > UXMetrics.minWidthFor((i32)UXKindButton, (i32)UX_FORM_DESKTOP) ? tw : UXMetrics.minWidthFor((i32)UXKindButton, (i32)UX_FORM_DESKTOP);
    Stdio.printf("  (desktop: row spacing %d, button %dx%d, label height %d)\n", rs, bw, bh, lh);
    UXView* title = viewNamed(ni, (u8*)"title");
    UXView* scanner = viewNamed(ni, (u8*)"scanner");
    UXView* cancel = viewNamed(ni, (u8*)"cancel");
    ck(frame(title, (i32)20, (i32)20, (i32)360, lh, (u8*)"title"), "title: the platform's label height");
    ck(frame(cancel, (i32)200 - bw / (i32)2, (i32)600 - (i32)20 - bh, bw, bh, (u8*)"cancel"), "cancel: its text's measured width, the platform's button height, centred");
    ck(frame(scanner, (i32)20, (i32)20 + lh + rs, (i32)360, (i32)600 - (i32)20 - bh - rs - ((i32)20 + lh + rs), (u8*)"scanner"),
       "scanner: between them by the platform's spacing");
    ck(owner.scanner == scanner && owner.actions == (i32)1, "the outlet and the action reach the owner");
    ck(scanner != (UXView*)0 && scanner.className().equals(String.withCString("TestScanner")), "the scanner is made by the app's factory for the class the form names");
    ck(title.autoresizeMask == ((i32)UX_ANCHOR_LEFT | (i32)UX_ANCHOR_RIGHT | (i32)UX_ANCHOR_TOP), "title stretches with the window, kept at the top");
    ck(cancel.autoresizeMask == (i32)UX_ANCHOR_BOTTOM, "cancel keeps to the bottom (centred: neither side)");
    ck((scanner.autoresizeMask & ((i32)UX_ANCHOR_TOP | (i32)UX_ANCHOR_BOTTOM | (i32)UX_ANCHOR_LEFT | (i32)UX_ANCHOR_RIGHT)) ==
           ((i32)UX_ANCHOR_TOP | (i32)UX_ANCHOR_BOTTOM | (i32)UX_ANCHOR_LEFT | (i32)UX_ANCHOR_RIGHT),
       "scanner grows both ways");
    // the phone: its theme, its own sizes
    PairingController* o2 = new PairingController();
    UXRscInstance* np = UXRsc.loadDocAs(doc, (i32)0, (i32)UXR_V_PHONE, (i32)UXR_V_ORIENT_NONE, (UXDesignable*)o2, (UXView*)0);
    ck(np != (UXRscInstance*)0 && np.klass == (i32)UXR_V_PHONE, "the phone theme loads");
    i32 pbh = UXMetrics.stdHeightFor((i32)UXKindButton, (i32)UX_FORM_DESKTOP);
    UXView* pc = viewNamed(np, (u8*)"cancel");
    ck(frame(pc, (i32)0, (i32)600 - (i32)20 - pbh, (i32)400, pbh, (u8*)"phone cancel"), "phone: cancel edge to edge");
    // "style" and "wrap" on labels: the label takes them, and is sized for them
    UXRscJson* c2 = new UXRscJson();
    ck(c2.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Words\", \"owner\": \"PairingController\", \"width\": 300, \"height\": 400, \"views\": [\n"
                                     "  { \"id\": \"head\", \"class\": \"UXLabel\", \"text\": \"Recovery\", \"style\": \"title\", \"top\": 20, \"left\": 20 },\n"
                                     "  { \"id\": \"note\", \"class\": \"UXLabel\", \"wrap\": true, \"below\": \"head\", \"left\": 20, \"right\": 20,\n"
                                     "    \"text\": \"These words are the master key to your encrypted mail. With them you can get all of it back.\" },\n"
                                     "  { \"id\": \"small\", \"class\": \"UXLabel\", \"text\": \"Keep them safe\", \"style\": \"caption\", \"below\": \"note\", \"left\": 20 } ] } ] }"),
                  String.withCString("words.rsc.json")),
       "a form with styled and wrapping labels compiles");
    Data* b2 = UXRscWriter.write(c2.doc);
    UXRscDoc* doc2 = UXRscReader.read(b2.bytes(), (i32)b2.length());
    UXRscInstance* wi = UXRsc.loadDocAs(doc2, (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE, (UXDesignable*)new PairingController(), (UXView*)0);
    UXLabel* head = (UXLabel* ?)(Object*)viewNamed(wi, (u8*)"head");
    UXLabel* note = (UXLabel* ?)(Object*)viewNamed(wi, (u8*)"note");
    UXLabel* small = (UXLabel* ?)(Object*)viewNamed(wi, (u8*)"small");
    ck(head != (UXLabel*)0 && note != (UXLabel*)0 && small != (UXLabel*)0, "the labels load");
    UXRect hf = head.frame();
    UXRect nf = note.frame();
    UXRect sf = small.frame();
    Stdio.printf("  (title %dx%d, wrapped %dx%d, caption %dx%d)\n", (i32)hf.w, (i32)hf.h, (i32)nf.w, (i32)nf.h,
                 (i32)sf.w, (i32)sf.h);
    ck(head.textStyle == (i32)UX_TEXT_TITLE && small.textStyle == (i32)UX_TEXT_CAPTION && note.textStyle == (i32)UX_TEXT_BODY, "\"style\" sets the text style");
    ck((i32)hf.h >= UXLabel.lineHeight(UXLabel.textSize((i32)UX_TEXT_TITLE, false)) &&
           (i32)hf.w >= gDriver.textWidth((u8*)"Recovery", UXLabel.textSize((i32)UX_TEXT_TITLE, false)),
       "a title is as tall and wide as its text at the title size");
    ck(note.wraps && !head.wraps, "\"wrap\" makes the label wrap");
    ck((i32)nf.w == (i32)260 && (i32)nf.h >= lh * (i32)2, "the wrapped label is several lines high at its width");
    ck((i32)sf.y >= (i32)nf.y + (i32)nf.h, "what follows it goes below all its lines");
    // a self-drawn view hidden in the form, shown from code: relayout gives it its place again
    UXRscJson* c3 = new UXRscJson();
    ck(c3.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Compose\", \"owner\": \"PairingController\", \"width\": 500, \"height\": 300, \"views\": [\n"
                                     "  { \"id\": \"to\", \"class\": \"UXTextField\", \"top\": 20, \"left\": 20, \"right\": 20 },\n"
                                     "  { \"id\": \"strip\", \"class\": \"TestStrip\", \"hidden\": true, \"height\": 46, \"below\": \"to\", \"gap\": \"small\", \"left\": 20, \"right\": 20 },\n"
                                     "  { \"id\": \"subject\", \"class\": \"UXTextField\", \"below\": \"strip\", \"left\": 20, \"right\": 20 } ] } ] }"),
                  String.withCString("compose.rsc.json")),
       "a form with a hidden self-drawn view compiles");
    Data* b3 = UXRscWriter.write(c3.doc);
    UXRscInstance* ci = UXRsc.loadDocAs(UXRscReader.read(b3.bytes(), (i32)b3.length()), (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE,
                                        (UXDesignable*)new PairingController(), (UXView*)0);
    UXView* strip = viewNamed(ci, (u8*)"strip");
    UXView* subj = viewNamed(ci, (u8*)"subject");
    UXRect s0 = strip.frame();
    UXRect j0 = subj.frame();
    Stdio.printf("  (hidden: strip %d,%d %dx%d hidden %d, subject y %d)\n", (i32)s0.x, (i32)s0.y, (i32)s0.w, (i32)s0.h, strip.isHidden() ? 1 : 0, (i32)j0.y);
    ck(strip.isHidden(), "the strip loads hidden");
    strip.setHidden(false);
    LayoutCount* lc = new LayoutCount();
    lc.strip = strip;
    ci.onLayout = &lc.laidOut;
    ci.relayout();
    ck(lc.n == (i32)1 && lc.stripH == (i32)46, "onLayout is called once, with the new frames in place");
    UXRect s1 = strip.frame();
    UXRect j1 = subj.frame();
    Stdio.printf("  (shown: strip %d,%d %dx%d hidden %d, subject y %d)\n", (i32)s1.x, (i32)s1.y, (i32)s1.w, (i32)s1.h, strip.isHidden() ? 1 : 0, (i32)j1.y);
    ck(!strip.isHidden() && (i32)s1.w == (i32)460 && (i32)s1.h == (i32)46, "shown and relaid out, it has its size");
    ck((i32)j1.y >= (i32)s1.y + (i32)46, "what follows moves below it");
    // wrapped text inside a column stack: the label gets its lines, the stack grows to hold them
    UXRscJson* c4 = new UXRscJson();
    ck(c4.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Restore\", \"owner\": \"PairingController\", \"width\": 480, \"height\": 300, \"views\": [\n"
                                     "  { \"id\": \"col\", \"class\": \"UXStack\", \"axis\": \"column\", \"top\": 20, \"left\": 24, \"right\": 24, \"views\": [\n"
                                     "    { \"id\": \"go\", \"class\": \"UXButton\", \"text\": \"Restore\" },\n"
                                     "    { \"id\": \"why\", \"class\": \"UXLabel\", \"style\": \"caption\", \"wrap\": true,\n"
                                     "      \"text\": \"Type the twelve words of your recovery phrase, in order, separated by spaces. Nothing you type here leaves this device.\" } ] },\n"
                                     "  { \"id\": \"after\", \"class\": \"UXLabel\", \"text\": \"Below\", \"below\": \"col\", \"left\": 24 } ] } ] }"),
                  String.withCString("restore.rsc.json")),
       "a form with wrapped text in a column stack compiles");
    Data* b4 = UXRscWriter.write(c4.doc);
    UXRscInstance* si = UXRsc.loadDocAs(UXRscReader.read(b4.bytes(), (i32)b4.length()), (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE,
                                        (UXDesignable*)new PairingController(), (UXView*)0);
    UXView* col = viewNamed(si, (u8*)"col");
    UXView* why = viewNamed(si, (u8*)"why");
    UXView* after = viewNamed(si, (u8*)"after");
    ck((UXButton* ?)(Object*)si.viewNamed((u8*)"go") != (UXButton*)0, "viewNamed: a control inside a stack, by its id");
    ck(si.viewNamed((u8*)"no-such-id") == (UXView*)0 && si.viewNamed((u8*)0) == (UXView*)0, "viewNamed: an id the form does not have is nil");
    UXRect cf = col.frame();
    UXRect wf = why.frame();
    UXRect af = after.frame();
    i32 cl = UXLabel.lineHeight(UXLabel.textSize((i32)UX_TEXT_CAPTION, false));
    Stdio.printf("  (stack %d,%d %dx%d; wrapped label %dx%d (a line %d); below at y %d)\n", (i32)cf.x, (i32)cf.y, (i32)cf.w, (i32)cf.h, (i32)wf.w,
                 (i32)wf.h, cl, (i32)af.y);
    ck((i32)wf.w == (i32)432 && (i32)wf.h >= cl * (i32)2, "wrapped text in a column stack gets its lines at the stack's width");
    ck((i32)cf.h >= (i32)wf.y + (i32)wf.h, "...the stack grows to hold them");
    ck((i32)af.y >= (i32)cf.y + (i32)cf.h, "...and what is below the stack goes below all of it");
    // accessibility, sensitive input and labelFor from the form
    UXRscJson* c5 = new UXRscJson();
    ck(c5.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Phrase\", \"owner\": \"PairingController\", \"width\": 480, \"height\": 300, \"views\": [\n"
                                     "  { \"id\": \"head\", \"class\": \"UXLabel\", \"text\": \"Recovery\", \"accessibilityRole\": \"heading\", \"top\": 20, \"left\": 20 },\n"
                                     "  { \"id\": \"lbl\", \"class\": \"UXLabel\", \"text\": \"Words\", \"labelFor\": \"words\", \"below\": \"head\", \"left\": 20 },\n"
                                     "  { \"id\": \"words\", \"class\": \"UXTextField\", \"sensitive\": true, \"accessibilityHint\": \"Twelve words, in order\", \"below\": \"lbl\", \"left\": 20, \"right\": 20 },\n"
                                     "  { \"id\": \"notes\", \"class\": \"UXTextView\", \"sensitive\": true, \"below\": \"words\", \"left\": 20, \"right\": 20, \"height\": 60 },\n"
                                     "  { \"id\": \"warn\", \"class\": \"UXLabel\", \"text\": \"Never share these words\", \"announce\": true, \"accessibilityLabel\": \"Warning: never share these words\", \"below\": \"notes\", \"left\": 20 },\n"
                                     "  { \"id\": \"badge\", \"class\": \"UXLabel\", \"text\": \"*\", \"accessibilityRole\": \"security badge\", \"below\": \"warn\", \"left\": 20 },\n"
                                     "  { \"id\": \"rule\", \"class\": \"UXLabel\", \"text\": \"-\", \"accessibilityHidden\": true, \"below\": \"badge\", \"left\": 20 } ] } ] }"),
                  String.withCString("phrase.rsc.json")),
       "a form with accessibility, sensitive and labelFor keys compiles");
    Data* b5 = UXRscWriter.write(c5.doc);
    UXRscInstance* pi = UXRsc.loadDocAs(UXRscReader.read(b5.bytes(), (i32)b5.length()), (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE,
                                        (UXDesignable*)new PairingController(), (UXView*)0);
    UXView* phead = viewNamed(pi, (u8*)"head");
    UXView* plbl = viewNamed(pi, (u8*)"lbl");
    UXTextField* pwords = (UXTextField* ?)(Object*)viewNamed(pi, (u8*)"words");
    UXTextView* pnotes = (UXTextView* ?)(Object*)viewNamed(pi, (u8*)"notes");
    UXView* pwarn = viewNamed(pi, (u8*)"warn");
    UXView* pbadge = viewNamed(pi, (u8*)"badge");
    UXView* prule = viewNamed(pi, (u8*)"rule");
    ck(phead.accRole == (i32)UX_ROLE_HEADING, "\"accessibilityRole\": \"heading\" makes it a heading");
    ck(pbadge.accRole == (i32)UX_ROLE_CUSTOM && UXIcon.same(pbadge.accRoleDesc, (u8*)"security badge"), "...other words are a custom role's description");
    ck(pwords != (UXTextField*)0 && pwords.accTitledBy == plbl && plbl.accHidden, "\"labelFor\" names the field with the label, and leaves the label out");
    ck(pwords.sensitive && pnotes != (UXTextView*)0 && pnotes.sensitive, "\"sensitive\" reaches a text field and a text view");
    ck(UXIcon.same(pwords.accHint, (u8*)"Twelve words, in order"), "\"accessibilityHint\" sets the hint");
    ck(pwarn.isAccessibilityLive() && UXIcon.same(pwarn.accLabel, (u8*)"Warning: never share these words"), "\"announce\" makes it live; \"accessibilityLabel\" sets its words");
    ck(prule.accHidden, "\"accessibilityHidden\" leaves it out");
    // a token field takes the lines its chips need at the width it gets; the field below moves down
    UXRscJson* c6 = new UXRscJson();
    ck(c6.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Compose\", \"owner\": \"PairingController\", \"width\": 320, \"height\": 400, \"views\": [\n"
                                     "  { \"id\": \"to\", \"class\": \"UXTokenField\", \"top\": 20, \"left\": 16, \"right\": 16 },\n"
                                     "  { \"id\": \"cc\", \"class\": \"UXTextField\", \"below\": \"to\", \"gap\": \"small\", \"left\": 16, \"right\": 16 } ] } ] }"),
                  String.withCString("compose.rsc.json")),
       "a form with a token field compiles");
    Data* b6 = UXRscWriter.write(c6.doc);
    UXRscInstance* ti = UXRsc.loadDocAs(UXRscReader.read(b6.bytes(), (i32)b6.length()), (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE,
                                        (UXDesignable*)new PairingController(), (UXView*)0);
    UXTokenField* tto = (UXTokenField* ?)(Object*)viewNamed(ti, (u8*)"to");
    UXView* tcc = viewNamed(ti, (u8*)"cc");
    UXRect t0 = tto.frame();
    tto.addToken((u8*)"bob.longname@example.net");
    tto.addToken((u8*)"dave.otherlongname@example.com");
    tto.addToken((u8*)"erin@example.org");
    ti.relayout();
    UXRect t1 = tto.frame();
    UXRect c1 = tcc.frame();
    Stdio.printf("  (token field %d high empty, %d with three tokens at %d wide; cc at y %d)\n", (i32)t0.h, (i32)t1.h, (i32)t1.w, (i32)c1.y);
    ck((i32)t1.h >= (i32)t0.h + (i32)UX_TOKEN_LINE, "a token field takes the lines its chips need at its width");
    ck((i32)c1.y >= (i32)t1.y + (i32)t1.h, "...and the field below moves down out of its way");
    // loaded into a view with a size, a JSON form fills it (a phone's window), not its drawn size
    UXView* phone = new UXView();
    UXWindow* pwin = new UXWindow();
    pwin.open((u8*)"Phone", UXGeom.make((i16)0, (i16)0, (i16)390, (i16)700), phone);
    UXRscInstance* fi = UXRsc.loadDocAs(UXRscReader.read(b6.bytes(), (i32)b6.length()), (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE,
                                        (UXDesignable*)new PairingController(), phone);
    UXRect fr = fi.root.frame();
    UXRect fcc = viewNamed(fi, (u8*)"cc").frame();
    Stdio.printf("  (form drawn 320 wide, loaded into 390: root %dx%d, cc %d wide)\n", (i32)fr.w, (i32)fr.h, (i32)fcc.w);
    ck((i32)fr.w == (i32)390 && (i32)fr.h == (i32)700 && (i32)fcc.w == (i32)390 - (i32)32, "a JSON form loaded into a view fills it, laid out at its size");
    // token fields in a form grid (labels above, a phone's layout): the row takes the field's lines, the
    // rows below and what is under the grid move down
    UXRscJson* c7 = new UXRscJson();
    ck(c7.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Compose\", \"owner\": \"PairingController\", \"width\": 320, \"height\": 500, \"views\": [\n"
                                     "  { \"id\": \"fields\", \"class\": \"UXFormGrid\", \"stack\": true, \"top\": 12, \"left\": 16, \"right\": 16, \"views\": [\n"
                                     "    { \"id\": \"toLabel\", \"class\": \"UXLabel\", \"text\": \"To\" },\n"
                                     "    { \"id\": \"to\", \"class\": \"UXTokenField\", \"minHeight\": 26 },\n"
                                     "    { \"id\": \"ccLabel\", \"class\": \"UXLabel\", \"text\": \"Cc\" },\n"
                                     "    { \"id\": \"cc\", \"class\": \"UXTokenField\", \"minHeight\": 26 } ] },\n"
                                     "  { \"id\": \"subject\", \"class\": \"UXTextField\", \"below\": \"fields\", \"gap\": \"small\", \"left\": 16, \"right\": 16 } ] } ] }"),
                  String.withCString("compose2.rsc.json")),
       "a form grid of token fields compiles");
    Data* b7 = UXRscWriter.write(c7.doc);
    UXRscInstance* gi = UXRsc.loadDocAs(UXRscReader.read(b7.bytes(), (i32)b7.length()), (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE,
                                        (UXDesignable*)new PairingController(), (UXView*)0);
    UXTokenField* gto = (UXTokenField* ?)(Object*)viewNamed(gi, (u8*)"to");
    UXRect g0 = gto.frame();
    gto.addToken((u8*)"bob.longname@example.net");
    gto.addToken((u8*)"dave.otherlongname@example.com");
    gi.relayout();
    UXRect g1 = gto.frame();
    UXRect gcl = viewNamed(gi, (u8*)"ccLabel").frame();
    UXRect ggr = viewNamed(gi, (u8*)"fields").frame();
    UXRect gsu = viewNamed(gi, (u8*)"subject").frame();
    Stdio.printf("  (grid To %d high empty, %d with tokens; Cc label at %d; grid %d high; subject at %d)\n", (i32)g0.h, (i32)g1.h, (i32)gcl.y, (i32)ggr.h,
                 (i32)gsu.y);
    ck((i32)g0.h >= (i32)26 && (i32)g1.h >= (i32)g0.h + (i32)UX_TOKEN_LINE, "a token field in a form grid takes the lines its chips need");
    ck((i32)gcl.y >= (i32)g1.y + (i32)g1.h, "...the next row moves below it");
    ck((i32)gsu.y >= (i32)ggr.y + (i32)ggr.h && (i32)ggr.h >= (i32)gcl.y + (i32)gcl.h, "...and the grid grows, with what is under it moving down");
    // a disclosure showing and hiding a group: closed, the button below sits under it; a toggle shows the
    // group, lays the form out again (the button moves down) and fires; toggled again it closes up
    UXRscJson* c8 = new UXRscJson();
    ck(c8.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Setup\", \"owner\": \"PairingController\", \"width\": 320, \"height\": 400, \"views\": [\n"
                                     "  { \"id\": \"more\", \"class\": \"UXDisclosure\", \"text\": \"Manual setup\", \"reveals\": \"manual\", \"top\": 12, \"left\": 16 },\n"
                                     "  { \"id\": \"manual\", \"class\": \"UXStack\", \"axis\": \"column\", \"below\": \"more\", \"gap\": \"small\", \"left\": 16, \"right\": 16, \"views\": [\n"
                                     "    { \"id\": \"server\", \"class\": \"UXTextField\" },\n"
                                     "    { \"id\": \"port\", \"class\": \"UXTextField\" } ] },\n"
                                     "  { \"id\": \"go\", \"class\": \"UXButton\", \"text\": \"Continue\", \"below\": \"manual\", \"gap\": \"standard\", \"left\": 16 },\n"
                                     "  { \"id\": \"open\", \"class\": \"UXDisclosure\", \"text\": \"Details\", \"reveals\": \"details, note\", \"expanded\": true, \"below\": \"go\", \"left\": 16 },\n"
                                     "  { \"id\": \"details\", \"class\": \"UXLabel\", \"text\": \"Shown\", \"below\": \"open\", \"left\": 16 },\n"
                                     "  { \"id\": \"note\", \"class\": \"UXLabel\", \"text\": \"Also shown\", \"below\": \"details\", \"left\": 16 } ] } ] }"),
                  String.withCString("setup2.rsc.json")),
       "a form with disclosures compiles");
    Data* b8 = UXRscWriter.write(c8.doc);
    UXRscInstance* di = UXRsc.loadDocAs(UXRscReader.read(b8.bytes(), (i32)b8.length()), (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE,
                                        (UXDesignable*)new PairingController(), (UXView*)0);
    UXDisclosure* more = (UXDisclosure* ?)(Object*)viewNamed(di, (u8*)"more");
    UXView* manual = viewNamed(di, (u8*)"manual");
    UXView* go = viewNamed(di, (u8*)"go");
    ck(more != (UXDisclosure*)0 && String.withCString(more.title).equals(String.withCString("Manual setup")), "a UXDisclosure is made, with its label");
    i32 goClosed = (i32)go.frame().y;
    UXRect mf = more.frame();
    Stdio.printf("  (closed: disclosure %d,%d %dx%d; group hidden %d; Continue at %d)\n", (i32)mf.x, (i32)mf.y, (i32)mf.w, (i32)mf.h, manual.isHidden() ? 1 : 0, goClosed);
    ck(!more.isExpanded() && manual.isHidden() && goClosed < (i32)mf.y + (i32)mf.h + (i32)30, "closed, its group is hidden and what follows closes up under it");
    ck(String.withCString(more.accValue).equals(String.withCString("collapsed")), "...and it reads as collapsed");
    gFired = (i32)0;
    more.setAction(&gDisc.toggled);
    more.toggle();
    i32 goOpen = (i32)go.frame().y;
    Stdio.printf("  (open: group hidden %d, %d high; Continue at %d; fired %d)\n", manual.isHidden() ? 1 : 0, (i32)manual.frame().h, goOpen, gFired);
    ck(more.isExpanded() && !manual.isHidden() && goOpen >= goClosed + (i32)manual.frame().h, "a toggle shows its group and lays the form out again: what follows moves down");
    ck(gFired == (i32)1 && String.withCString(more.accValue).equals(String.withCString("expanded")), "...fires its action, and reads as expanded");
    more.toggle();
    ck(manual.isHidden() && (i32)go.frame().y == goClosed, "toggled again, it closes up");
    UXDisclosure* open = (UXDisclosure* ?)(Object*)viewNamed(di, (u8*)"open");
    ck(open.isExpanded() && !viewNamed(di, (u8*)"details").isHidden() && !viewNamed(di, (u8*)"note").isHidden(), "\"expanded\": true starts it open, with all its targets shown");
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: JSON forms laid out at load\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
