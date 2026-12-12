// test_ios_notify.xc — UXNotifier on iOS, in the simulator: a freshly installed app has not been asked,
// so the permission reads not asked and a post shows nothing (asking shows the system's prompt, which a
// person answers, so the gate does not ask); the badge call is taken; a notification the user opens
// reaches the app with its ident.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXNotifier.xc"

extern void ux_ios_test_notify_open(u8* ident);
extern i32 ux_ios_test_notify_category(u8* ident, u8* out, i32 cap);
extern i32 ux_ios_test_notify_center_category(u8* ident);
extern void ux_ios_test_notify_respond(u8* ident, u8* action, u8* text);
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
i32 gAnswer = (i32)-1;
u8 gOpened[64];
u8 gActIdent[64];
u8 gAction[64];
u8 gText[64];
i32 gActions = (i32)0;
void keep(u8* dst, u8* src)
    {
    i32 i = (i32)0;
    while (src[i] != (u8)0 && i < (i32)63)
        {
        dst[i] = src[i];
        i = i + (i32)1;
        }
    dst[i] = (u8)0;
    }
class Ctl : Object
    {
    void answered(i32 state)
        {
        gAnswer = state;
        }
    void acted(u8* ident, u8* action, u8* text)
        {
        gActions = gActions + (i32)1;
        keep(&gActIdent[0], ident);
        keep(&gAction[0], action);
        keep(&gText[0], text);
        }
    void opened(u8* ident)
        {
        i32 i = (i32)0;
        while (ident[i] != (u8)0 && i < (i32)63)
            {
            gOpened[i] = ident[i];
            i = i + (i32)1;
            }
        gOpened[i] = (u8)0;
        }
    }
Ctl* gCtl;
void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void testBody(void)
    {
    ux_ios_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gCtl = new Ctl();
    ck(UXNotifier.permission() == (i32)UX_NOTIFY_UNKNOWN, "a fresh install has not been asked");
    ck(!UXNotifier.post((u8*)"mail-1", (u8*)"Alice", (u8*)"Lunch?"), "a post before the user allows it shows nothing");
    ck(UXNotifier.setBadge((i32)3), "the badge is taken");
    UXNotifier.setOnOpen(&gCtl.opened);
    ux_ios_test_notify_open((u8*)"mail-1");
    ck(UXIcon.same(&gOpened[0], (u8*)"mail-1"), "a notification the user opens reaches the app with its ident");
    UXNotifier.setBadge((i32)0);
    // buttons: a category of the app's own ids, in the notification centre itself
    ck(UXNotifier.supportsActions(), "notifications carry buttons here");
    UXNotifyCategory* cat = UXNotifyCategory.make((u8*)"alert.release");
    cat.add((u8*)"fine", (u8*)"I'm fine", (i32)0).add((u8*)"help", (u8*)"Call for help", (i32)(UX_NOTIFY_ACTION_DESTRUCTIVE | UX_NOTIFY_ACTION_FOREGROUND));
    cat.addText((u8*)"reply", (u8*)"Reply", (u8*)"Send", (u8*)"A few words", (i32)0);
    ck(UXNotifier.registerCategory(cat), "a category is registered");
    u8 spec[512];
    ux_ios_test_notify_category((u8*)"alert.release", &spec[0], (i32)512);
    Stdio.printf("  (category: %s)\n", &spec[0]);
    ck(UXIcon.same(&spec[0], (u8*)"fine|I'm fine|0||;help|Call for help|3||;reply|Reply|4|Send|A few words"), "...built as the system's: three actions, options and the text field as given");
    i32 inCentre = ux_ios_test_notify_center_category((u8*)"alert.release");
    ck(inCentre == (i32)3, "...and the notification centre has it, with its three actions");
    ck(!UXNotifier.postInCategory((u8*)"alert-1", (u8*)"Release", (u8*)"Are you all right?", (u8*)"alert.release"), "a post in it before the user allows notifications shows nothing");
    UXNotifier.setOnAction(&gCtl.acted);
    gOpened[0] = (u8)0;
    ux_ios_test_notify_respond((u8*)"alert-1", (u8*)"fine", (u8*)0);
    ck(gActions == (i32)1 && UXIcon.same(&gActIdent[0], (u8*)"alert-1") && UXIcon.same(&gAction[0], (u8*)"fine") && gText[0] == (u8)0 && gOpened[0] == (u8)0,
       "a button picked reaches the app: the notification's ident and the action's id, not as an open");
    ux_ios_test_notify_respond((u8*)"alert-1", (u8*)"reply", (u8*)"On my way");
    ck(gActions == (i32)2 && UXIcon.same(&gText[0], (u8*)"On my way"), "a text action brings the text typed");
    ux_ios_test_notify_respond((u8*)"alert-1", (u8*)"com.apple.UNNotificationDefaultActionIdentifier", (u8*)0);
    ck(gActions == (i32)2 && UXIcon.same(&gOpened[0], (u8*)"alert-1"), "a plain tap is still an open");
    ux_ios_test_notify_respond((u8*)"alert-1", (u8*)"com.apple.UNNotificationDismissActionIdentifier", (u8*)0);
    ck(gActions == (i32)2, "a dismissal is neither");
    Stdio.printf(gFails == (i32)0 ? "PASS: notifications (iOS)\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
