// test_appkit_notify.xc — UXNotifier on macOS, as a bare executable (the gates run one): no notification
// centre without an app bundle, so the permission reads unavailable, asking answers unavailable, and a
// post shows nothing; the Dock tile takes the badge and takes it off; a notification the user opens
// reaches the app with its ident.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXNotifier.xc"

void ux_ak_set_capture(i32 on);
i32 ux_ak_test_badge(u8* out, i32 cap);
void ux_ak_test_notify_open(u8* ident);
i32 ux_ak_test_notify_category(u8* ident, u8* out, i32 cap);
void ux_ak_test_notify_respond(u8* ident, u8* action, u8* text);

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
void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    gCtl = new Ctl();
    ck(UXNotifier.permission() == (i32)UX_NOTIFY_UNAVAILABLE, "no app bundle: notifications unavailable");
    UXNotifier.requestPermission(&gCtl.answered);
    ck(gAnswer == (i32)UX_NOTIFY_UNAVAILABLE, "asking answers unavailable, at once");
    ck(!UXNotifier.post((u8*)"mail-1", (u8*)"Alice", (u8*)"Lunch?"), "a post shows nothing");
    u8 out[32];
    ck(UXNotifier.setBadge((i32)7) && ux_ak_test_badge(&out[0], (i32)32) != (i32)0 && UXIcon.same(&out[0], (u8*)"7"), "the Dock tile shows the badge, 7");
    ck(UXNotifier.setBadge((i32)0) && ux_ak_test_badge(&out[0], (i32)32) == (i32)0, "0 takes it off");
    UXNotifier.setOnOpen(&gCtl.opened);
    ux_ak_test_notify_open((u8*)"mail-1");
    ck(UXIcon.same(&gOpened[0], (u8*)"mail-1"), "a notification the user opens reaches the app with its ident");
    // buttons: a category of the app's own ids, built as the system's objects even with no centre here
    ck(!UXNotifier.supportsActions(), "no app bundle: no buttons on notifications");
    UXNotifyCategory* cat = UXNotifyCategory.make((u8*)"alert.release");
    cat.add((u8*)"fine", (u8*)"I'm fine", (i32)0).add((u8*)"help", (u8*)"Call for help", (i32)(UX_NOTIFY_ACTION_DESTRUCTIVE | UX_NOTIFY_ACTION_FOREGROUND));
    cat.addText((u8*)"reply", (u8*)"Reply", (u8*)"Send", (u8*)"A few words", (i32)0);
    ck(!UXNotifier.registerCategory(cat), "registering reports false with no centre");
    u8 spec[512];
    i32 na = ux_ak_test_notify_category((u8*)"alert.release", &spec[0], (i32)512);
    Stdio.printf("  (category: %s)\n", &spec[0]);
    ck(na == (i32)3 && UXIcon.same(&spec[0], (u8*)"fine|I'm fine|0||;help|Call for help|3||;reply|Reply|4|Send|A few words"),
       "...but the category is built as the system's: three actions, options and the text field as given");
    ck(!UXNotifier.postInCategory((u8*)"alert-1", (u8*)"Release", (u8*)"Are you all right?", (u8*)"alert.release"), "posting in it shows nothing here");
    UXNotifier.setOnAction(&gCtl.acted);
    gOpened[0] = (u8)0;
    ux_ak_test_notify_respond((u8*)"alert-1", (u8*)"fine", (u8*)0);
    ck(gActions == (i32)1 && UXIcon.same(&gActIdent[0], (u8*)"alert-1") && UXIcon.same(&gAction[0], (u8*)"fine") && gText[0] == (u8)0 && gOpened[0] == (u8)0,
       "a button picked reaches the app: the notification's ident and the action's id, not as an open");
    ux_ak_test_notify_respond((u8*)"alert-1", (u8*)"reply", (u8*)"On my way");
    ck(gActions == (i32)2 && UXIcon.same(&gAction[0], (u8*)"reply") && UXIcon.same(&gText[0], (u8*)"On my way"), "a text action brings the text typed");
    ux_ak_test_notify_respond((u8*)"alert-1", (u8*)"com.apple.UNNotificationDefaultActionIdentifier", (u8*)0);
    ck(gActions == (i32)2 && UXIcon.same(&gOpened[0], (u8*)"alert-1"), "a plain tap is still an open");
    ux_ak_test_notify_respond((u8*)"alert-1", (u8*)"com.apple.UNNotificationDismissActionIdentifier", (u8*)0);
    ck(gActions == (i32)2, "a dismissal is neither");
    Stdio.printf(gFails == (i32)0 ? "PASS: notifications (AppKit, unbundled)\n" : "FAIL: %d check(s)\n", gFails);
    }
