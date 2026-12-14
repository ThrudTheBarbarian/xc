// test_web_motion.xc -- UXAccessibility.prefersReducedMotion in a REAL browser's worker run loop
// (run_web_motion.sh): the worker has no matchMedia, so it answers from what the page passed it at
// start (workerData.uxMotion, the page's prefers-reduced-motion).  It prints its answer, and
// tools/web_motion.html checks it against the page's own media query.  The run script runs Chrome
// with and without --force-prefers-reduced-motion, so both answers are seen.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"

void main(void)
    {
    UXWebDriver* d = new UXWebDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    bool reduced = UXAccessibility.prefersReducedMotion();
    Stdio.printf("reduced: %d\n", reduced ? (i32)1 : (i32)0);
    Stdio.printf("PASS: the worker answered prefers-reduced-motion\n");
    }
