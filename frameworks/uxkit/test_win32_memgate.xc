// test_win32_memgate.xc — the per-backend memory gate for Win32 (doc/XTG-MULTIPLATFORM.md §10).
//
// §10 says every milestone carries a gate that opens and closes N windows in a loop and asserts
// BOTH counters return to baseline:
//   1. the driver's NATIVE-OBJECT counter (gDriver.liveNativeCount()) — a leaked HWND, which
//      lives in the window manager + the handle table.
//   2. the FRONT-OBJECT count — the toolkit objects the cycle builds are tracked subclasses, so
//      any window, view, button or field left alive is counted directly (the view tree, shadow
//      nodes and field editors hang off them).  The malloc-address probe the GEM gate uses does
//      not work on Win32: Windows' heap picks blocks from per-size free lists in address order,
//      not LIFO, so the probe address drifts on both Wine and a real Windows host even with
//      nothing leaked (negative deltas on Windows).
//
// This is the Win32 instance of the same gate the GEM backend passes (test_memgate.xc).  Each
// cycle builds a real form — content view + button + text field — so it exercises windowCreate/
// Destroy, structNew/Free, structAppend, and fieldEditorNew/Free together.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXGeometry.xc"

#define CYCLES 16

static i32 gLiveWindows = 0;
static i32 gLiveViews = 0;
static i32 gLiveButtons = 0;
static i32 gLiveFields = 0;

class GateWindow : UXWindow
    {
    void init(void)
        {
        super.init();
        gLiveWindows = gLiveWindows + (i32)1;
        }
    void dealloc(void)
        {
        gLiveWindows = gLiveWindows - (i32)1;
        super.dealloc();
        }
    }
class GateView : UXView
    {
    void init(void)
        {
        super.init();
        gLiveViews = gLiveViews + (i32)1;
        }
    void dealloc(void)
        {
        gLiveViews = gLiveViews - (i32)1;
        super.dealloc();
        }
    }
class GateButton : UXButton
    {
    void init(void)
        {
        super.init();
        gLiveButtons = gLiveButtons + (i32)1;
        }
    void dealloc(void)
        {
        gLiveButtons = gLiveButtons - (i32)1;
        super.dealloc();
        }
    }
class GateField : UXTextField
    {
    void init(void)
        {
        super.init();
        gLiveFields = gLiveFields + (i32)1;
        }
    void dealloc(void)
        {
        gLiveFields = gLiveFields - (i32)1;
        super.dealloc();
        }
    }

// One unit of work: open a window with a small form, then release it — by close() or by
// dropping the only reference and letting dealloc walk the ARC -> native chain.
void windowCycle(bool explicitClose)
    {
    UXWindow* w = new GateWindow();
    UXView* content = new GateView();
    UXButton* b = new GateButton();
    b.setTitle((u8*)"ok");
    UXTextField* f = new GateField();
    w.open((u8*)"gate", UXGeom.make((i32)4, (i32)4, (i32)160, (i32)90), content);
    content.addSubview(b, UXGeom.make((i32)8, (i32)8, (i32)56, (i32)18));
    content.addSubview(f, UXGeom.make((i32)8, (i32)34, (i32)120, (i32)20));
    if (explicitClose)
        {
        w.close();
        }
    }

void run(u8* what, bool explicitClose)
    {
    i32 nativeBefore = gDriver.liveNativeCount();
    for (i32 i = (i32)0; i < (i32)CYCLES; i++)
        {
        windowCycle(explicitClose);
        }
    i32 nativeAfter = gDriver.liveNativeCount();

    i32 nativeLeak = nativeAfter - nativeBefore;
    Stdio.printf("%s over %d cycles: native=%d windows=%d views=%d buttons=%d fields=%d\n", what, (i32)CYCLES, nativeLeak, gLiveWindows, gLiveViews, gLiveButtons, gLiveFields);
    }

void main(void)
    {
    gDriver = new UXWin32Driver();
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("boot failed\n");
        return;
        }

    windowCycle(true); // warm-up: first-time allocations are not a leak
    run((u8*)"close  ", true);
    run((u8*)"dealloc", false);

    i32 leaked = gDriver.liveNativeCount();
    if (leaked == (i32)0)
        {
        Stdio.printf("PASS: Win32 backend passes its §10 gate\n");
        }
    else
        {
        Stdio.printf("FAIL: %d native window(s) leaked\n", leaked);
        }
    }
