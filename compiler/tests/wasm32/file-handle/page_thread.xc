// page_thread.xc — run.sh's page-thread leg: on the page's own thread a browser
// gives no OPFS synchronous handles, so FileHandle.open refuses with FILE_ERR_ACCESS.
#import <Stdio.xc>
#import "FileHandle.xc"
void main(void)
    {
    FileHandle* f = FileHandle.open(String.withCString("pt.dat"), (u32)(FILE_READ | FILE_WRITE | FILE_CREATE));
    Stdio.printf("open %s, error %d\n", f == (FileHandle*)0 ? "refused" : "taken", (i32)FileHandle.openError());
    }
