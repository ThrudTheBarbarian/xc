// UXLoginItem.xc — opening the app when the user logs in, so it can keep working in the background
// (with UXApplication.setQuitsWhenLastWindowCloses(false) and a UXStatusItem to reach it by).
//
//     UXLoginItem.setEnabled(true);           // from a "Open at login" check box
//     if (UXLoginItem.launchedAtLogin())      // at start: no window, just the status item
//
// Where it is kept, under the app's identifier (setIdentifier; the program's file name by default):
// - macOS 13 and later: the system's login items for the app (SMAppService).  It needs an app bundle;
//   a program run on its own reports that it cannot (supported() false).
// - Windows: the user's Run key (HKCU\Software\Microsoft\Windows\CurrentVersion\Run).
// - Linux: an XDG autostart entry, $XDG_CONFIG_HOME/autostart/<identifier>.desktop (~/.config).
// On Windows and Linux the login launch carries the argument --login, which launchedAtLogin() reads.
// macOS does not mark a login launch for the app, so there launchedAtLogin() is true only when the
// app was started with --login itself.
// iOS, Android and the web have none: supported() is false.
#import "UXViewDriver.xc"
#import "UXString.xc"
#import <Process.xc>

u8* gUXLoginIdent;

class UXLoginItem
    {
    u8 _unused; // no instances: every entry point is static

    // The name the entry is kept under: letters, digits, '.', '-' and '_' (others become '-').
    static void setIdentifier(u8* ident)
        {
        u8* old = gUXLoginIdent;
        gUXLoginIdent = UXStr.keep(ident);
        if (gUXLoginIdent != (u8*)0)
            {
            for (i32 i = (i32)0; gUXLoginIdent[i] != (u8)0; i = i + (i32)1)
                {
                u8 c = gUXLoginIdent[i];
                bool ok = (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z') || (c >= (u8)'0' && c <= (u8)'9')
                          || c == (u8)'.' || c == (u8)'-' || c == (u8)'_';
                if (!ok)
                    {
                    gUXLoginIdent[i] = (u8)'-';
                    }
                }
            }
        UXStr.drop(old);
        }
    // The identifier: as set, else the program's file name without a directory or ".exe".
    static u8* identifier(void)
        {
        if (gUXLoginIdent == (u8*)0)
            {
            Array* args = Process.arguments();
            String* a0 = args.count() > (u32)0 ? (String* ?)args.get((u32)0) : (String*)0;
            u8* p = a0 != (String*)0 ? a0.cString() : (u8*)"app";
            i32 start = (i32)0;
            i32 end = (i32)0;
            for (i32 i = (i32)0; p[i] != (u8)0; i = i + (i32)1)
                {
                if (p[i] == (u8)'/' || p[i] == (u8)'\\')
                    {
                    start = i + (i32)1;
                    }
                end = i + (i32)1;
                }
            if (end - start > (i32)4 && p[end - (i32)4] == (u8)'.' && (p[end - (i32)3] == (u8)'e' || p[end - (i32)3] == (u8)'E'))
                {
                end = end - (i32)4;
                }
            u8* name = (u8*)malloc((u32)(end - start + (i32)1));
            for (i32 k = start; k < end; k = k + (i32)1)
                {
                name[k - start] = p[k];
                }
            name[end - start] = (u8)0;
            UXLoginItem.setIdentifier(end > start ? name : (u8*)"app");
            free((pointer)name);
            }
        return gUXLoginIdent;
        }
    static i32 state(void)
        {
        if (gDriver == (UXViewDriver*)0)
            {
            return (i32)-1;
            }
        callback f i32(u8* ident) = &gDriver.loginItemState;
        if (!f)
            {
            return (i32)-1;
            }
        return f(UXLoginItem.identifier());
        }
    // Whether this platform (and this build of the app) can open it at login.
    static bool supported(void)
        {
        return UXLoginItem.state() >= (i32)0;
        }
    // Whether it opens at login now (as the system has it: the user may have changed it there).
    static bool isEnabled(void)
        {
        return UXLoginItem.state() == (i32)1;
        }
    // Open the app at login, or stop; true when that is how it stands now.
    static bool setEnabled(bool on)
        {
        if (gDriver == (UXViewDriver*)0)
            {
            return false;
            }
        callback f i32(u8* ident, i32 on) = &gDriver.loginItemSet;
        if (!f)
            {
            return false;
            }
        if (f(UXLoginItem.identifier(), on ? (i32)1 : (i32)0) == (i32)0)
            {
            return false;
            }
        return UXLoginItem.isEnabled() == on;
        }
    // Whether this run was started at login (its arguments hold --login): start with no window.
    static bool launchedAtLogin(void)
        {
        Array* args = Process.arguments();
        for (u32 i = (u32)1; i < args.count(); i = i + (u32)1)
            {
            String* a = (String* ?)args.get(i);
            if (a != (String*)0 && a.equals(String.withCString((u8*)"--login")))
                {
                return true;
                }
            }
        return false;
        }
    }
