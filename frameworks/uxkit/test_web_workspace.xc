// test_web_workspace.xc -- UXWorkspace.openFile and openURL on the web (run_web_workspace.sh,
// headless Chrome, the worker run loop): a file the app wrote is handed to the browser to download,
// under its own name and MIME type; a missing file is false; an http/https URL opens in a new window
// with no opener, and another scheme is refused.  The page (tools/web_workspace.html) checks them.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWorkspace.xc"

void main(void)
    {
    UXWebDriver* d = new UXWebDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    Data* ics = Data.withCapacity((u32)64);
    u8* body = (u8*)"BEGIN:VCALENDAR\r\nEND:VCALENDAR\r\n";
    i32 n = (i32)0;
    while (body[n] != (u8)0)
        {
        n = n + (i32)1;
        }
    ics.appendBytes(body, n);
    bool wrote = UXFileIO.write((u8*)"/tmp/invite.ics", ics);
    Stdio.printf("WROTE %d %d\n", wrote ? 1 : 0, n);
    Stdio.printf("OPEN %d\n", UXWorkspace.openFile((u8*)"/tmp/invite.ics", (u8*)0) ? 1 : 0);
    Stdio.printf("MISSING %d\n", UXWorkspace.openFile((u8*)"/tmp/none.ics", (u8*)0) ? 1 : 0);
    Stdio.printf("URL %d\n", UXWorkspace.openURL((u8*)"https://example.org/invite?x=1") ? 1 : 0);
    Stdio.printf("URLBAD %d\n", UXWorkspace.openURL((u8*)"javascript:alert(1)") ? 1 : 0);
    Stdio.printf("DONE\n");
    }
