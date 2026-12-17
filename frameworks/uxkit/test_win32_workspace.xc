// test_win32_workspace.xc — UXWorkspace.openFile on Windows: the shell's "open" verb.  A file of a type
// no app is registered for answers false (SE_ERR_NOASSOC), and so does a missing one.  (A .txt is left
// out: it would leave the default app running.)
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWorkspace.xc"

pointer fopen(u8* path, u8* mode);
i32 fputs(u8* s, pointer f);

i32 gFail;
void check(bool ok, u8* what)
    {
    Stdio.printf("%s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok)
        {
        gFail = gFail + (i32)1;
        }
    }

void main(void)
    {
    gDriver = new UXWin32Driver();
    u8* odd = (u8*)"uxws_win32_test.zq9nohandler";
    pointer f = fopen(odd, (u8*)"wb");
    fputs((u8*)"UXWorkspace test\n", f);
    fclose(f);
    check(!UXWorkspace.openFile(odd, (u8*)0), "a type nothing handles: false");
    check(!UXWorkspace.openFile((u8*)"uxws_win32_missing.txt", (u8*)0), "a missing file: false");
    remove(odd);
    Stdio.printf(gFail == (i32)0 ? "PASS: win32 workspace\n" : "FAIL: win32 workspace (%d)\n", gFail);
    }
