// test_rule_editor_shots.xc — UXRuleEditor's two layouts as pictures: the same rule in a phone-wide
// window (340, each line in two rows) and a desktop-wide one (900, one row a line), each written as
// rules-<width>.png for a person to look at: beside the program on AppKit (run_rule_editor_shots.sh),
// and in RULE_SHOTS_DIR from the iOS simulator at a phone's widths (run_ios_rule_editor_shots.sh).  Every kind
// of line is there: a field with an argument, a boolean, a date "in the last" (a duration), an action
// whose target has a long name, a number with its unit, an action with no argument.
#import <Stdio.xc>
#if OS_ios
#import "UXIosDriver.xc"
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
#else
#import "UXAppKitDriver.xc"
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXRuleEditor.xc"
#import "UXPngEncode.xc"
#import "UXFileIO.xc"

u8* getenv(u8* name);
i32 gFails;
UXRuleVocabulary* shotVocabulary(void)
    {
    UXRuleVocabulary* v = new UXRuleVocabulary();
    v.addField((u8*)"header", (u8*)"Any header", (i32)UX_RULE_TEXT).addArgument((u8*)"Header name");
    v.addField((u8*)"from", (u8*)"From", (i32)UX_RULE_TEXT);
    v.addField((u8*)"encrypted", (u8*)"Encrypted", (i32)UX_RULE_BOOL);
    v.addField((u8*)"date", (u8*)"Date received", (i32)UX_RULE_DATE);
    v.addAction((u8*)"move", (u8*)"Move to").addArgument((i32)UX_RULE_CHOICE, (u8*)"Folder")
        .addChoice((u8*)"money", (u8*)"Money and Household Accounts 2026").addChoice((u8*)"junk", (u8*)"Junk");
    v.addAction((u8*)"feed", (u8*)"Reduce feed rate").addArgument((i32)UX_RULE_NUMBER, (u8*)"Rate").setSuffix((u8*)"t/h");
    v.addAction((u8*)"read", (u8*)"Mark as read");
    return v;
    }
UXRule* shotRule(void)
    {
    UXRule* r = new UXRule();
    r.addCondition((u8*)"header", (u8*)"contains", (u8*)"yes").addArg((u8*)"X-Spam");
    r.addCondition((u8*)"from", (u8*)"contains", (u8*)"bob");
    r.addCondition((u8*)"encrypted", (u8*)"is", (u8*)"true");
    r.addCondition((u8*)"date", (u8*)"inLast", (u8*)"6 month");
    r.addAction((u8*)"move").addArg((u8*)"money");
    r.addAction((u8*)"feed").addArg((u8*)"12");
    r.addAction((u8*)"read");
    return r;
    }
void shot(UXApplication* app, i32 w, u8* name)
    {
    u8* dir = getenv((u8*)"RULE_SHOTS_DIR");
    String* full = String.withCString(dir != (u8*)0 ? dir : (u8*)".");
    full.append(String.withCString((u8*)"/"));
    full.append(String.withCString(name));
    u8* path = full.cString();
    UXView* content = new UXView();
    UXRuleEditor* ed = new UXRuleEditor();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Rules", UXGeom.make((i16)40, (i16)40, (i16)w, (i16)600), content);
    app.addWindow(win);
    content.addSubview(ed, UXGeom.make((i16)10, (i16)10, (i16)(w - (i32)20), (i16)10));
    ed.setVocabulary(shotVocabulary());
    ed.setRule(shotRule());
    win.displayAll();
    UXImage* img = win.snapshot((UXRect*)0);
    if (img == (UXImage*)0)
        {
        Stdio.printf("  FAIL %d wide: no snapshot\n", w);
        gFails = gFails + (i32)1;
        return;
        }
    bool wrote = UXFileIO.write(path, UXPngEncode.encode(img));
    Stdio.printf("  %s %d wide: %s, editor %d tall, written %s\n", wrote ? (u8*)"ok  " : (u8*)"FAIL", w,
                 ed.isNarrow() ? (u8*)"two rows a line" : (u8*)"one row a line", (i32)ed.frame().h, path);
    if (!wrote)
        {
        gFails = gFails + (i32)1;
        }
    }
#if OS_ios
void body(void)
    {
    gFails = (i32)0;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver(gDriver);
    app.running = true;
    gApp = app;
    shot(app, (i32)340, (u8*)"rules-ios-340.png");
    shot(app, (i32)380, (u8*)"rules-ios-380.png");
    Stdio.printf(gFails == (i32)0 ? "PASS: rule editor shots\n" : "FAIL: %d\n", gFails);
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&body);
    ux_ios_shell_run();
    }
#else
class Delegate : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        shot(app, (i32)340, (u8*)"rules-340.png");
        shot(app, (i32)900, (u8*)"rules-900.png");
        app.stop();
        return (i32)0;
        }
    }
void main(void)
    {
    gFails = (i32)0;
    UXAppKitDriver* d = new UXAppKitDriver();
    d.setInteractive(true);
    gDriver = d;
    UXApplication* app = new UXApplication();
    d.attachApp(app);
    gApp = app;
    app.setDelegate(new Delegate());
    app.run();
    Stdio.printf(gFails == (i32)0 ? "PASS: rule editor shots\n" : "FAIL: %d\n", gFails);
    }
#endif
