// test_workspace.xc — UXWorkspace.openFile and openURL plumbing, headless: a missing file answers
// false without asking the driver; the MIME type is inferred from the extension when none is given;
// openURL accepts only http/https (never another scheme) and passes the address through; the
// driver's answer comes back.  The driver is the AppKit one with openFile/openURL recorded (no app
// or browser is started).
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXWorkspace.xc"

pointer fopen(u8* path, u8* mode);
i32 fputs(u8* s, pointer f);
i32 strcmp(u8* a, u8* b);

i32 gCalls;
i32 gAnswer;
u8 gMime[64];
i32 gUrlCalls;
i32 gUrlAnswer;
u8 gUrl[128];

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
    i32 openURL(u8* url)
        {
        gUrlCalls = gUrlCalls + (i32)1;
        i32 k = (i32)0;
        while (url[k] != (u8)0 && k < (i32)127)
            {
            gUrl[k] = url[k];
            k = k + (i32)1;
            }
        gUrl[k] = (u8)0;
        return gUrlAnswer;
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

    check(!UXWorkspace.openURL((u8*)0), "a null URL is false");
    check(!UXWorkspace.openURL((u8*)""), "an empty URL is false");
    gUrlAnswer = (i32)1;
    check(!UXWorkspace.openURL((u8*)"javascript:alert(1)"), "javascript: is refused");
    check(!UXWorkspace.openURL((u8*)"file:///tmp/x"), "file: is refused");
    check(!UXWorkspace.openURL((u8*)"data:text/html,hi"), "data: is refused");
    check(!UXWorkspace.openURL((u8*)"mailto:a@example.org"), "mailto: is refused");
    check(!UXWorkspace.openURL((u8*)"https://"), "https with no host is false");
    check(!UXWorkspace.openURL((u8*)"https:///path"), "https with an empty host is false");
    check(!UXWorkspace.openURL((u8*)"http://example.org/a b"), "a space in the URL is refused");
    check(gUrlCalls == (i32)0, "  none of those asked the driver");
    check(UXWorkspace.openURL((u8*)"https://example.org/a?b=1#c"), "https opens: the driver's yes");
    check(gUrlCalls == (i32)1, "  the driver asked once");
    check(strcmp(&gUrl[0], (u8*)"https://example.org/a?b=1#c") == (i32)0, "  passed through as given");
    check(UXWorkspace.openURL((u8*)"HTTP://example.org/"), "the scheme is case-insensitive");
    check(gUrlCalls == (i32)2, "  the driver asked again");
    gUrlAnswer = (i32)0;
    check(!UXWorkspace.openURL((u8*)"http://example.org/"), "nothing opens it: false");

    remove((u8*)"/tmp/uxws_test.ics");
    remove((u8*)"/tmp/uxws_test.Unknownext");
    Stdio.printf(gFail == (i32)0 ? "PASS: workspace\n" : "FAIL: workspace (%d)\n", gFail);
    }
