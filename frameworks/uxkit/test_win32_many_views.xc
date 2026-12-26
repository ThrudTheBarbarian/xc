// test_win32_many_views.xc — more views in a window than 16 bits can number, on the Win32 backend
// (many_views_body.xc).  Run by run_many_views.sh under Wine.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXGeometry.xc"
#import "UXEvent.xc"

i32 manyClick(i32 handle, i32 node) { return (i32)0; }
void manyRun(void) { }
#define MANY_BACKEND "Win32"
#import "many_views_body.xc"

void main(void)
    {
    gDriver = new UXWin32Driver();
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    manyViewsBody();
    }
