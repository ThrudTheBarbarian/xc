// test_workspace.xc — UXWorkspace.openFile's plumbing, headless: a missing file answers false without
// asking the driver; the MIME type is inferred from the extension when none is given; the driver's
// answer comes back.  The driver is the AppKit one with openFile recorded (no app is started).
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXWorkspace.xc"

pointer fopen(u8* path, u8* mode);
i32 fputs(u8* s, pointer f);
i32 strcmp(u8* a, u8* b);

i32 gCalls;
i32 gAnswer;
u8 gMime[64];

class RecDriver : UXAppKitDriver
    {
    i32 openFile(u8* path, u8* mime)
        {
        gCalls = gCalls + (i32)1;
        i32 k = (i32)0;
        while (mime[k] != (u8)0 && k < (i32)63)
            {
            gMime[k] = mime[k];
            k = k + (i32)1;
            }
        gMime[k] = (u8)0;
        return gAnswer;
        }
    }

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
    fputs((u8*)"BEGIN:VCALENDAR\r\nEND:VCALENDAR\r\n", f);
    fclose(f);
    }

void main(void)
    {
    gDriver = new RecDriver();
    writeFile((u8*)"/tmp/uxws_test.ics");
    writeFile((u8*)"/tmp/uxws_test.Unknownext");

    check(!UXWorkspace.openFile((u8*)"/tmp/uxws_no_such_file.ics", (u8*)0), "a missing file is false");
    check(gCalls == (i32)0, "  and the driver is not asked");
    check(!UXWorkspace.openFile((u8*)0, (u8*)0), "a null path is false");

    gAnswer = (i32)1;
    check(UXWorkspace.openFile((u8*)"/tmp/uxws_test.ics", (u8*)0), "an existing file: the driver's yes");
    check(gCalls == (i32)1, "  the driver asked once");
    check(strcmp(&gMime[0], (u8*)"text/calendar") == (i32)0, "  .ics inferred as text/calendar");

    check(UXWorkspace.openFile((u8*)"/tmp/uxws_test.ics", (u8*)"application/x-mine"), "a given MIME type");
    check(strcmp(&gMime[0], (u8*)"application/x-mine") == (i32)0, "  passed through as given");

    gAnswer = (i32)0;
    check(!UXWorkspace.openFile((u8*)"/tmp/uxws_test.Unknownext", (u8*)0), "nothing handles it: false");
    check(strcmp(&gMime[0], (u8*)"application/octet-stream") == (i32)0, "  unknown extension: octet-stream");

    check(strcmp(UXWorkspace.mimeFor((u8*)"/a/b.c/Invite.ICS"), (u8*)"text/calendar") == (i32)0, "mimeFor ignores case");
    check(strcmp(UXWorkspace.mimeFor((u8*)"/a/b.ics/noext"), (u8*)"application/octet-stream") == (i32)0, "mimeFor: a dot in a folder is not an extension");

    remove((u8*)"/tmp/uxws_test.ics");
    remove((u8*)"/tmp/uxws_test.Unknownext");
    Stdio.printf(gFail == (i32)0 ? "PASS: workspace\n" : "FAIL: workspace (%d)\n", gFail);
    }
