// test_appkit_many_views.xc — more views in a window than 16 bits can number, on AppKit
// (many_views_body.xc): native buttons past the 256th and 1,000th places are pressed through their tags.
// Run by run_many_views.sh (no window is shown).
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXGeometry.xc"
#import "UXEvent.xc"

i32 ux_ak_test_click(i32 handle, i32 node);
void ux_ak_run_for(i32 ms);
i32 manyClick(i32 handle, i32 node) { return ux_ak_test_click(handle, node); }
void manyRun(void) { ux_ak_run_for((i32)300); }
#define MANY_BACKEND "AppKit"
#import "many_views_body.xc"

void main(void)
    {
    gDriver = new UXAppKitDriver();
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("FAIL: boot\n");
        return;
        }
    manyViewsBody();
    }
