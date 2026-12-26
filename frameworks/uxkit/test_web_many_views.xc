// test_web_many_views.xc — more views in a window than 16 bits can number, on the web backend
// (many_views_body.xc), under node with the recording rig.  Run by run_many_views.sh.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXGeometry.xc"
#import "UXEvent.xc"

i32 manyClick(i32 handle, i32 node) { return (i32)0; }
void manyRun(void) { }
#define MANY_BACKEND "the web"
#import "many_views_body.xc"

void main(void)
    {
    gDriver = new UXWebDriver();
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    manyViewsBody();
    }
