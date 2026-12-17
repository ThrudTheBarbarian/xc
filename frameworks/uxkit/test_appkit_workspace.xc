// test_appkit_workspace.xc — UXWorkspace.openFile on AppKit: a plain text file opens in its default app
// (true), a file of a type nothing handles is false, and a missing file is false.  The app it started
// is quit again by its pid (only if this test started it).
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXWorkspace.xc"

pointer fopen(u8* path, u8* mode);
i32 fputs(u8* s, pointer f);
i32 usleep(u32 us);
i32 ux_ak_test_default_app_pid(u8* path);
i32 ux_ak_test_quit_pid(i32 pid);

i32 gFail;
void check(bool ok, u8* what)
    {
    Stdio.printf("%s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok)
        {
        gFail = gFail + (i32)1;
        }
    }

void writeFile(u8* path)
    {
    pointer f = fopen(path, (u8*)"wb");
    fputs((u8*)"UXWorkspace test\n", f);
    fclose(f);
    }

void main(void)
    {
    gDriver = new UXAppKitDriver();
    u8* txt = (u8*)"/tmp/uxws_appkit_test.txt";
    u8* odd = (u8*)"/tmp/uxws_appkit_test.zq9nohandler";
    writeFile(txt);
    writeFile(odd);

    i32 before = ux_ak_test_default_app_pid(txt);
    check(before >= (i32)0, "a .txt has a default app");
    check(UXWorkspace.openFile(txt, (u8*)0), "a .txt opens: true");
    if (before == (i32)0)
        {
        i32 pid = (i32)0;
        i32 tries = (i32)0;
        while (pid <= (i32)0 && tries < (i32)50)
            {
            usleep((u32)100000);
            pid = ux_ak_test_default_app_pid(txt);
            tries = tries + (i32)1;
            }
        check(pid > (i32)0, "  its app started");
        if (pid > (i32)0)
            {
            usleep((u32)500000);
            ux_ak_test_quit_pid(pid);
            }
        }
    check(!UXWorkspace.openFile(odd, (u8*)0), "a type nothing handles: false");
    check(!UXWorkspace.openFile((u8*)"/tmp/uxws_appkit_missing.txt", (u8*)0), "a missing file: false");

    remove(txt);
    remove(odd);
    Stdio.printf(gFail == (i32)0 ? "PASS: appkit workspace\n" : "FAIL: appkit workspace (%d)\n", gFail);
    }
