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
class Ctl : Object
    {
    void answered(i32 state)
        {
        gAnswer = state;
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
    Stdio.printf(gFails == (i32)0 ? "PASS: notifications (AppKit, unbundled)\n" : "FAIL: %d check(s)\n", gFails);
    }
