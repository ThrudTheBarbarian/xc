// test_android_notify.xc — UXNotifier on Android, on the emulator: the APK declares POST_NOTIFICATIONS
// and the gate grants it (as a user's Allow would); the permission reads granted, asking answers
// granted, a post is in the status bar with its title and text, the user opening one reaches the app
// with its ident, a removed one goes, and there is no icon badge here.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXNotifier.xc"

extern i32 ux_and_test_notify_showing(u8* ident, u8* out, i32 cap);
extern void ux_and_test_notify_open(u8* ident);
extern void ux_and_test_notify_resume(void);
extern i32 ux_and_test_notify_buttons(u8* ident, u8* out, i32 cap);
extern i32 ux_and_test_notify_press(u8* ident, i32 k, u8* text);
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);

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
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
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
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void removed(void)
    {
    u8 out[128];
    ck(ux_and_test_notify_showing((u8*)"mail-4712", &out[0], (i32)128) == (i32)0, "a removed one goes");
    ck(!UXNotifier.setBadge((i32)3), "no icon badge here");
    // buttons: a category of the app's own ids, a post in it, its buttons pressed through their intents
    ck(UXNotifier.supportsActions(), "notifications carry buttons here");
    UXNotifyCategory* cat = UXNotifyCategory.make((u8*)"alert.release");
    cat.add((u8*)"fine", (u8*)"I'm fine", (i32)0).add((u8*)"help", (u8*)"Call for help", (i32)UX_NOTIFY_ACTION_DESTRUCTIVE);
    cat.addText((u8*)"reply", (u8*)"Reply", (u8*)"Send", (u8*)"A few words", (i32)0);
    ck(UXNotifier.registerCategory(cat), "a category is registered");
    UXNotifier.setOnAction(&gCtl.acted);
    ck(UXNotifier.postInCategory((u8*)"alert-1", (u8*)"Release", (u8*)"Are you all right?", (u8*)"alert.release"), "a post in it is taken");
    ux_and_test_call_later((pointer)&withButtons, (i32)800);
    }
void withButtons(void)
    {
    u8 out[256];
    ux_and_test_notify_buttons((u8*)"alert-1", &out[0], (i32)256);
    Stdio.printf("  (buttons: %s)\n", &out[0]);
    ck(same(&out[0], (u8*)"I'm fine;Call for help;Reply>A few words"), "...in the status bar with its three buttons, the reply with its field");
    gOpened[0] = (u8)0;
    ck(ux_and_test_notify_press((u8*)"alert-1", (i32)0, (u8*)0) != (i32)0, "the first button pressed");
    ux_and_test_call_later((pointer)&pressedFine, (i32)800);
    }
void pressedFine(void)
    {
    u8 out[128];
    ck(gActions == (i32)1 && same(&gActIdent[0], (u8*)"alert-1") && same(&gAction[0], (u8*)"fine") && gText[0] == (u8)0,
       "...reaches the app: the notification's ident and the action's id");
    ck(ux_and_test_notify_showing((u8*)"alert-1", &out[0], (i32)128) == (i32)0, "...and the notification goes");
    ux_and_test_notify_resume();
    ck(gOpened[0] == (u8)0, "...without counting as an open");
    UXNotifier.postInCategory((u8*)"alert-2", (u8*)"Release", (u8*)"Still there?", (u8*)"alert.release");
    ux_and_test_call_later((pointer)&replyPosted, (i32)800);
    }
void replyPosted(void)
    {
    ck(ux_and_test_notify_press((u8*)"alert-2", (i32)2, (u8*)"On my way") != (i32)0, "the reply button, with text typed");
    ux_and_test_call_later((pointer)&replied, (i32)800);
    }
void replied(void)
    {
    ck(gActions == (i32)2 && same(&gActIdent[0], (u8*)"alert-2") && same(&gAction[0], (u8*)"reply") && same(&gText[0], (u8*)"On my way"),
       "...brings the text to the app with the action");
    Stdio.printf(gFails == (i32)0 ? "PASS: notifications (Android)\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_test_call_later((pointer)&finish, (i32)300);
    }
void resumed(void)
    {
    u8 out[128];
    ux_and_test_notify_resume();
    ck(same(&gOpened[0], (u8*)"mail-4711"), "the user opening it reaches the app with its ident");
    UXNotifier.post((u8*)"mail-4712", (u8*)"Bob", (u8*)"Minutes");
    UXNotifier.remove((u8*)"mail-4712");
    ux_and_test_call_later((pointer)&removed, (i32)800);
    }
void posted(void)
    {
    u8 out[128];
    ux_and_test_notify_showing((u8*)"mail-4711", &out[0], (i32)128);
    Stdio.printf("  (%s)\n", &out[0]);
    ck(same(&out[0], (u8*)"Alice|Lunch on Friday?"), "...and is in the status bar with its title and text");
    UXNotifier.setOnOpen(&gCtl.opened);
    ux_and_test_notify_open((u8*)"mail-4711"); // the tap; the app comes back to the front a moment later
    ux_and_test_call_later((pointer)&resumed, (i32)800);
    }
void later(void)
    {
    u8 out[128];
    ck(gAnswer == (i32)UX_NOTIFY_GRANTED, "asking answers granted");
    ck(UXNotifier.post((u8*)"mail-4711", (u8*)"Alice", (u8*)"Lunch on Friday?"), "a post is taken");
    ux_and_test_call_later((pointer)&posted, (i32)800); // the status bar takes it a moment later
    }
void testBody(void)
    {
    ux_and_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gCtl = new Ctl();
    ck(UXNotifier.permission() == (i32)UX_NOTIFY_GRANTED, "the permission reads granted (the gate granted it)");
    UXNotifier.requestPermission(&gCtl.answered);
    ux_and_test_call_later((pointer)&later, (i32)800);
    }
void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
