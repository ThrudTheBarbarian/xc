// UXWin32Driver.xc — the Win32 realization of UXViewDriver.  The sibling of UXGemDriver: it
// implements the SAME neutral interface, so the neutral toolkit (UXView/UXWindow/UXViewTree/
// the widgets) runs on Win32 unchanged.
//
// Where GEM had the AES's OBJECT[] and objc_draw/objc_find, this driver keeps its own SHADOW
// TREE (a flat node array with parent/sibling links) and walks it itself — for painting
// (WM_PAINT -> the neutral draw seam via the registered callbacks) and hit-testing.  HWNDs are
// pointer-width, so they live in a small table indexed by the i32 handle the protocol uses.
//
// Menus, field editors, scrolling, tables/outlines, the toolbar and the common dialogs are all
// live here now; what is NOT is listed against the protocol methods that return a constant —
// notably windowSetSubtitle/Info/Icon/Modified, which Win32 has no window-chrome equivalent for.
#import <Stdio.xc>
#import "UXViewDriver.xc"
#import "UXMenu.xc"        // uxMenuWillOpen / uxMenuPicked: the menu hooks this driver calls
#import "UXControl.xc"          // UXCheckbox / UXRadioButton — the driver reads their toggle state
#import "UXTableView.xc"        // the native SysListView32 reads columns/rows from the peer UXTableView
#import "UXOutlineView.xc"      // the native SysTreeView32 reads the item tree from the peer UXOutlineView
#import "UXAuthLoopback.xc"     // sign-in: the loopback redirect
#import "UXSlider.xc"           // native trackbar (msctls_trackbar32)
#import "UXPopUpButton.xc"      // native combobox (CBS_DROPDOWNLIST)
#import "UXStepper.xc"          // native up-down (msctls_updown32)
#import "UXProgressBar.xc"      // native progress bar (msctls_progress32)
#import "UXSegmentedControl.xc" // native ToolbarWindow32 check-group (connected buttons, one/many selected)
#import "UXToolbar.xc"          // native ToolbarWindow32 button row
#import "UXTextView.xc"         // native RichEdit
#import "UXWebView2.xc"         // UXHTMLView: a sandboxed WebView2, started without the loader DLL
#import "Array.xc"
#import "UXWin32.h.xc"
#import "UXDate.xc" // localOffsetMinutes compares civil days
#import "UXGdiGraphics.xc"
#import "UXGeometry.xc"
#import "UXPng.xc"       // the clipboard: a DIB or a PNG read back as pixels
#import "UXPngEncode.xc" // ...and pixels as PNG
#import "UXEvent.xc"
#import "UXLibc.xc"
#import "UXWin32Acc.xc" // accessibility: MSAA annotations, the client object, UIA announcements
#import "UXPDF.xc"   // UXPrint.viewToPDF: the toolkit writes the PDF (no printer needed)
#import "UXPrint.xc" // a print job reports its end

// The draw-seam callbacks, as callable function-pointer types (xtc can call these directly).
typedef void UXContentFn(i32 handle, i32 wx, i32 wy, i32 ww, i32 wh, pointer ud);
typedef i32 UXUserDrawFn(pointer tree, i32 obj, pointer ud);

// ── the shadow tree ─────────────────────────────────────────────────────────
// One node per view.  next = next sibling (-1 = last); head/tail = child span; parent for
// absolute-frame walks.  The neutral layer only ever names the INDEX.
struct W32Node
    {
    i32 kind;
    i32 x;
    i32 y;
    i32 w;
    i32 h;
    i32 hidden;
    i32 selected;
    i32 enabled;
    i32 clips;
    i32 clipR;     // a clipping node's corner radius (structSetClipShape)
    i32 clipIn;    // ...and the inset of its clip from its frame
    i32 selectable;
    i32 editable;
    pointer spec;
    i32 next;
    i32 head;
    i32 tail;
    i32 parent;
    pointer ctrl; // the native child HWND realizeTree created for this node (0 = none / custom-drawn)
    pointer peer; // the neutral widget (UXCheckbox/UXRadioButton), for reading toggle state
    i32 gone;     // its view was taken out for good and its control destroyed (structNodeGone)
    } struct W32Tree
    {
    W32Node* nodes;
    i32 count;
    i32 cap;
    }

    // A field editor: the app's buffer, its capacity, and an optional per-position validation
    // string (see UXTextField.setValidation).  On GEM this is a TEDINFO the AES's objc_edit drives;
    // Win32 has no edit engine for a custom view, so the driver does the editing — insert, Backspace,
    // caret, and per-character validation — against this.
    // field=neutral UXTextField; place=cue banner
    struct W32Field
    {
    u8* buf;
    i32 cap;
    u8* valid;
    pointer field;
    u8* place;
    i32 secure;
    i32 sensitive;
    pointer ctl;      // the EDIT, once made
    }

    // ── driver state ────────────────────────────────────────────────────────────
    i32 gW32Native;     // §10 native-object counter (live windows)
pointer gW32Hwnds[64];
bool gW32Fs[64];         // full screen now (UXWindow.setFullScreen)
pointer gW32FsStyle[64];  // the style it had before
i32 gW32FsRect[256];      // and its rectangle (x, y, w, h each)
u32 gW32SegSig[262144];   // [handle*4096 + node] -> the segments last given a native segmented control (nativeSegsSig)
u32 gW32PopupSig[262144]; // [handle*4096 + node] -> the items last given a native combo box (nativeItemsSig)
i32 gW32ToolbarGen[262144]; // [handle*4096 + node] -> the toolbar arrangement its control was built from
i32 gW32SheetOf[64];    // a sheet's parent handle (UXWindow.openSheet), or 0  // i32 handle -> HWND (handles start at 1)
bool gW32Cover[64];      // a screensaver cover window (UXScreenSaver, UXWindow.openCover)
i32 gW32CoverDisplay[64]; // the monitor it covers (index into the enumerated monitors)
bool gW32CoverCursor[64]; // ShowCursor(FALSE) was called for it and not yet undone
pointer gW32EmbedParent[64]; // an embedded window's parent HWND (windowCreateEmbedded), or 0
pointer gW32Owner[64];   // a window owned by a foreign HWND (windowSetOwner), or 0
bool gW32OwnerOff[64];   // the owner was disabled while the window is up
i32 EnumDisplayMonitors(pointer hdc, pointer clip, pointer proc, pointer data);
i32 ShowCursor(i32 show);
i32 ProcessIdToSessionId(u32 pid, u32* session);
i32 GetLastInputInfo(pointer plii);
i32 IsWindow(pointer hwnd);
i32 gW32Mons[40];        // up to 8 monitors: x, y, w, h, primary each
i32 gW32MonCount;
i32 w32MonProc(pointer hmon, pointer hdc, pointer rc, pointer data)
    {
    if (gW32MonCount < (i32)8)
        {
        i32 mi[10];
        mi[0] = (i32)40;
        i32 l = (i32)0;
        i32 t = (i32)0;
        i32 r = (i32)0;
        i32 b = (i32)0;
        i32 prim = (i32)0;
        if (GetMonitorInfoA(hmon, (pointer)&mi[0]) != (i32)0)
            {
            l = mi[1];
            t = mi[2];
            r = mi[3];
            b = mi[4];
            prim = (mi[9] & (i32)1) != (i32)0 ? (i32)1 : (i32)0;
            }
        else if (rc != (pointer)0)
            {
            l = ((i32*)rc)[0];
            t = ((i32*)rc)[1];
            r = ((i32*)rc)[2];
            b = ((i32*)rc)[3];
            }
        i32 k = gW32MonCount * (i32)5;
        gW32Mons[k] = l;
        gW32Mons[k + (i32)1] = t;
        gW32Mons[k + (i32)2] = r - l;
        gW32Mons[k + (i32)3] = b - t;
        gW32Mons[k + (i32)4] = prim;
        gW32MonCount = gW32MonCount + (i32)1;
        }
    return (i32)1;
    }
void w32EnumMons(void)
    {
    gW32MonCount = (i32)0;
    EnumDisplayMonitors((pointer)0, (pointer)0, (pointer)&w32MonProc, (pointer)0);
    }
// Tests only: a hook for the common dialogs (ChooseColor, ChooseFont, GetOpenFileName,
// GetSaveFileName).  It sees the real dialog's messages first, so a gate can answer the dialog as a
// user would; 0 in an app.
pointer gW32TestDialogHook;
// The parts a Windows title is composed of (UXKit's title, subtitle and modified flag), by handle.
u8* gW32Title[64];
u8* gW32Subtitle[64];
bool gW32Modified[64];
i32 gW32WinH[64];       // handle -> window client height (for the scroll range)
i32 gW32WinW[64];       // handle -> window client width
i32 gW32ScrollY[64];    // handle -> current vertical scroll offset
i32 gW32ScrollX[64];    // handle -> current horizontal scroll offset
i32 gW32ScrollMax[64];  // handle -> max vertical scroll offset (content - visible)
i32 gW32ScrollMaxX[64]; // handle -> max horizontal scroll offset
i32 gW32NextHandle;
pointer gW32Inst;       // HINSTANCE
UXGdiGraphics* gW32Gfx; // the one context, bound per paint
// UXView.renderAt: a memory DC on a 32-bit DIB section, and the context bound into it per view
UXGdiGraphics* gW32OffGfx;
pointer gW32OffDC;
pointer gW32OffBmp;
pointer gW32OffOld;
u32* gW32OffBits;
i32 gW32OffW;
i32 gW32OffH;
pointer gW32ContentFn;  // the window content callback (ux_window_draw)
pointer gW32UserFn;     // the per-view draw callback (ux_userdraw)
pointer gW32UserUd;
pointer gW32CurHdc; // the DC of the paint in flight
i32 gW32DrawOX;     // draw-origin offset for a scroll child's subtree paint (else 0)
// The clip treeDraw was handed, in the DC's coordinates (absolute minus the draw offset): drawOne
// skips the drawing of a node wholly outside it.  Without this a scroll container repainted its
// entire document on every step -- 400 cards for a 12px scroll, a full frame each (bench_win32_scroll).
i32 gW32ClipOn;
i32 gW32ClipX0;
i32 gW32ClipY0;
i32 gW32ClipX1;
i32 gW32ClipY1;
i32 gW32DrawOY;
W32Tree* gW32DrawTree;   // the tree being painted (so the recursion can reach nodes)
pointer gW32Menu;        // the app menu bar (an HMENU), attached to every window
pointer gW32Accel;       // its shortcuts as an accelerator table (menuBuild), or 0
bool gW32MenuSuspended; // a shortcut being recorded: the accelerator table is not consulted
u8 gW32AccelBuf[1536];   // the ACCEL entries it was made from: 6 bytes each, up to 256
i32 gW32AccelN;
i32 gW32AccelCmd;        // the command a shortcut just chose (the proc notes it for nextEvent), 0 none
pointer gW32Font;        // the control font (w32UiFont), set on every native control
u32 gW32Face;            // the dialog face colour (COLOR_BTNFACE), as a COLORREF
pointer gW32FaceBrush;   // ...its brush: window background + control-label backdrop
pointer gW32TbImages;    // the hand-drawn toolbar image list (built once, shared by all toolbars)
UXEvent* gW32ClickEvent; // reused synthetic event handed to a control's mouseDown
pointer gW32MeasureDC;   // a screen-compatible DC kept for text measurement (textWidth)
// Set while the driver is WRITING a selection into a native list.  Every LVM_SETITEMSTATE fires
// LVN_ITEMCHANGED straight back — "the user changed the selection" — and letting that reach
// applyNativeSelection mid-push means the model is overwritten with a half-finished state, one row
// at a time, and ends up agreeing with nothing.
i32 gW32SelPush;

// ── the settings file ───────────────────────────────────────────────────────
// %APPDATA%\UXKit\UXKit.ini, resolved once.  A free function rather than a method because it is pure
// path arithmetic, and globals rather than locals because the answer outlives the call.
u8 gW32SetPath[320];
// The sentinel default handed to GetPrivateProfileStringA, so that "the key holds an empty string"
// and "there is no key" can be told apart.  Built from BYTES rather than written "\x01": xtc does
// not interpret hex escapes in a literal, and a sentinel that is really four printable characters
// silently makes every missing key look present.
u8 gW32NoValue[2];

i32 w32PutStr(u8* dst, i32 at, u8* s)
    {
    i32 i = (i32)0;
    while (s[i] != (u8)0)
        {
        dst[at + i] = s[i];
        i = i + (i32)1;
        }
    dst[at + i] = (u8)0;
    return at + i;
    }
u8* w32SettingsFile(void)
    {
    if (gW32SetPath[(i32)0] != (u8)0)
        {
        return &gW32SetPath[(i32)0];
        }
    u32 n = GetEnvironmentVariableA((pointer) "APPDATA", (pointer)&gW32SetPath[(i32)0], (u32)256);
    i32 at = (i32)n;
    if (n == (u32)0 || n > (u32)255)
        {
        at = w32PutStr(&gW32SetPath[(i32)0], (i32)0, (u8*)".");
        }
    at = w32PutStr(&gW32SetPath[(i32)0], at, (u8*)"\\UXKit");
    CreateDirectoryA((pointer)&gW32SetPath[(i32)0], (pointer)0); // first run: no directory yet
    w32PutStr(&gW32SetPath[(i32)0], at, (u8*)"\\UXKit.ini");
    return &gW32SetPath[(i32)0];
    }
u8* w32NoValue(void)
    {
    gW32NoValue[(i32)0] = (u8)1;
    gW32NoValue[(i32)1] = (u8)0;
    return &gW32NoValue[(i32)0];
    }

// Visual styles: activate the comctl32 v6 manifest that shell32.dll carries (resource 124) for the
// life of the UI thread, then load v6 under it and register its classes.  From then on a "BUTTON"
// or a list view made on this thread is v6's, themed.  False when the activation fails (the classic
// look, as before).  The context stays active: deactivating it would take the themed classes away.
u8 gW32SysPath[300];
u64 gW32ActCookie;
bool gW32Themed;
bool w32VisualStyles(pointer icc)
    {
    u32 n = GetSystemDirectoryA((pointer)&gW32SysPath[(i32)0], (u32)260);
    if (n == (u32)0 || n > (u32)260)
        {
        return false;
        }
    w32PutStr(&gW32SysPath[(i32)0], (i32)n, (u8*)"\\shell32.dll");
    ACTCTXA ac;
    ac.cbSize = (u32)56;
    ac.dwFlags = (u32)ACTCTX_FLAG_RESOURCE_NAME_VALID;
    ac.lpSource = (pointer)&gW32SysPath[(i32)0];
    ac.wProcessorArchitecture = (u16)0;
    ac.wLangId = (u16)0;
    ac._p0 = (u32)0;
    ac.lpAssemblyDirectory = (pointer)0;
    ac.lpResourceName = (pointer)124;
    ac.lpApplicationName = (pointer)0;
    ac.hModule = (pointer)0;
    pointer ctx = CreateActCtxA((pointer)&ac);
    if (ctx == (pointer)INVALID_HANDLE_VALUE || ActivateActCtx(ctx, (pointer)&gW32ActCookie) == (i32)0)
        {
        return false;
        }
    // the import table already bound v5; LoadLibrary under the active context finds v6 beside it
    pointer cc = LoadLibraryA("comctl32.dll");
    W32InitCommonControlsExFn* init = (W32InitCommonControlsExFn*)GetProcAddress(cc, (u8*)"InitCommonControlsEx");
    if (init == (W32InitCommonControlsExFn*)0 || init(icc) == (i32)0)
        {
        return false;
        }
    gW32Themed = true;
    return true;
    }

// DPI: the process stays DPI-unaware, so every frame and click is in the 96-dpi pixels the toolkit
// lays out in, but asks for GDI scaling (Windows 10 1809 on): at 125-200% Windows draws the text and
// the controls at the screen's resolution instead of stretching a 96-dpi bitmap, which would blur.
// Nothing changes at 100%, and an older Windows (or Wine), which has no such call, keeps the stretch.
void w32DpiScaling(void)
    {
    W32SetDpiContextFn* set = (W32SetDpiContextFn*)GetProcAddress(LoadLibraryA("user32.dll"),
                                                                 (u8*)"SetProcessDpiAwarenessContext");
    if (set != (W32SetDpiContextFn*)0)
        {
        set((pointer)(i64)DPI_AWARENESS_CONTEXT_UNAWARE_GDISCALED);
        }
    }

// The control font: Segoe UI (Windows 10's UI face) at a 13 px em, the size every backend uses, not
// DEFAULT_GUI_FONT (MS Sans Serif, 11 px).  textWidth measures with the same face.
u8* gW32UiFace = (u8*)"Segoe UI";
i32 W32_UI_PX = (i32)13;
pointer w32UiFont(i32 px)
    {
    return CreateFontA((i32)0 - px, (i32)0, (i32)0, (i32)0, (i32)400,
                       (u32)0, (u32)0, (u32)0, (u32)1, (u32)0, (u32)0, (u32)5, (u32)0, gW32UiFace); // 5: CLEARTYPE_QUALITY
    }
// Where a label's TextOut goes, from its frame's top: TextOut places the top of the font's cell, and
// the cell starts with the internal leading (5 px in Segoe UI at 13, about none in MS Sans Serif).
// Taking it off and adding 3 puts the capitals 3 px under the frame's top, where AppKit, GTK and the
// web draw them.
i32 gW32LabelDY = (i32)4;
i32 gW32FontH = (i32)16; // the control font's cell, set with gW32LabelDY
i32 w32LabelDY(pointer font)
    {
    pointer dc = CreateCompatibleDC((pointer)0);
    pointer old = SelectObject(dc, font);
    TEXTMETRICA tm;
    tm.tmInternalLeading = (i32)0;
    GetTextMetricsA(dc, (pointer)&tm);
    SelectObject(dc, old);
    DeleteDC(dc);
    gW32FontH = tm.tmHeight;
    return (i32)3 - tm.tmInternalLeading;
    }

// A native control's place for a frame, where the control should not just take the frame:
//   popup    the window also holds the dropped list (the 120 below); the closed box is set to the
//            frame's height through the selection field's item height (CB_SETITEMHEIGHT -1), by
//            what the box measures (the border differs between Windows and Wine), and never below
//            the font's cell
//   stepper  the up-down at its natural width (a scroll bar's), centred, not stretched
//   segmented its buttons fitted across the frame (w32SegFit)
// A field: an EDIT that fills its frame.  A single-line EDIT draws its text at the top of its client
// area, so w32FieldProc gives it a client one text line tall, centred: the bands above and below
// become non-client area, painted in the field's background, and a click in them is the field's.
pointer gW32EditProc; // the EDIT class's own proc, which w32FieldProc passes everything on to
// The band above the client, in window coordinates: the client's top inset less its left inset
// (the border, the same on every side).
// A report list's last column fills what the others leave of its client width (the list less its border
// and a vertical scroll bar), as AppKit's last column does: a table whose columns fit shows no horizontal
// scroll bar.  Called when it is filled and when it moves; at least 40 wide.
void w32TableFitLast(pointer lv, i32 ncol)
    {
    if (lv == (pointer)0 || ncol <= (i32)0)
        {
        return;
        }
    RECT cr;
    GetClientRect(lv, (pointer)&cr);
    i32 others = (i32)0;
    for (i32 c = (i32)0; c < ncol - (i32)1; c = c + (i32)1)
        {
        others = others + (i32)(i64)SendMessageA(lv, (u32)LVM_GETCOLUMNWIDTH, (pointer)c, (pointer)0);
        }
    i32 last = (i32)(cr.right - cr.left) - others;
    if (last < (i32)40)
        {
        last = (i32)40;
        }
    if ((i32)(i64)SendMessageA(lv, (u32)LVM_GETCOLUMNWIDTH, (pointer)(ncol - (i32)1), (pointer)0) != last)
        {
        SendMessageA(lv, (u32)LVM_SETCOLUMNWIDTH, (pointer)(ncol - (i32)1), (pointer)last);
        }
    }
i32 w32FieldBand(pointer hwnd, i32* box)
    {
    RECT wr;
    GetWindowRect(hwnd, (pointer)&wr);
    RECT cr;
    GetClientRect(hwnd, (pointer)&cr);
    POINT o;
    o.x = (i32)0;
    o.y = (i32)0;
    ClientToScreen(hwnd, (pointer)&o);
    box[0] = o.x - wr.left;
    box[1] = o.y - wr.top;
    box[2] = box[0] + cr.right;
    box[3] = box[1] + cr.bottom;
    return box[1] - box[0];
    }
void w32FieldBands(pointer hwnd, pointer hdc)
    {
    i32 b[4];
    i32 pad = w32FieldBand(hwnd, &b[0]);
    if (pad <= (i32)0)
        {
        return;
        }
    u32 st = (u32)(u64)GetWindowLongPtrA(hwnd, (i32)GWL_STYLE);
    bool grey = IsWindowEnabled(hwnd) == (i32)0 || (st & (u32)ES_READONLY) != (u32)0;
    pointer br = CreateSolidBrush(GetSysColor(grey ? (i32)COLOR_BTNFACE : (i32)COLOR_WINDOW));
    RECT r;
    r.left = b[0];
    r.right = b[2];
    r.top = b[1] - pad;
    r.bottom = b[1];
    FillRect(hdc, (pointer)&r, br);
    r.top = b[3];
    r.bottom = b[3] + pad;
    FillRect(hdc, (pointer)&r, br);
    DeleteObject(br);
    }
// The themed edge over a printed child with a client edge (a field, a text view): on screen the
// themed control's WM_NCPAINT draws it, but WM_PRINT draws the classic sunken one.  The edit border
// part, in the control's state: 1 normal, 3 focused, 4 disabled.
W32OpenThemeDataFn* gW32OpenTheme;
W32DrawThemeBackgroundFn* gW32DrawTheme;
W32CloseThemeDataFn* gW32CloseTheme;
u16 gW32EditClass[5] = { (u16)69, (u16)100, (u16)105, (u16)116, (u16)0 }; // L"Edit"
void w32FieldEdge(pointer hwnd, pointer hdc)
    {
    if (!gW32Themed)
        {
        return;
        }
    if (gW32OpenTheme == (W32OpenThemeDataFn*)0)
        {
        pointer ux = LoadLibraryA("uxtheme.dll");
        gW32OpenTheme = (W32OpenThemeDataFn*)GetProcAddress(ux, (u8*)"OpenThemeData");
        gW32DrawTheme = (W32DrawThemeBackgroundFn*)GetProcAddress(ux, (u8*)"DrawThemeBackground");
        gW32CloseTheme = (W32CloseThemeDataFn*)GetProcAddress(ux, (u8*)"CloseThemeData");
        if (gW32OpenTheme == (W32OpenThemeDataFn*)0 || gW32DrawTheme == (W32DrawThemeBackgroundFn*)0
            || gW32CloseTheme == (W32CloseThemeDataFn*)0)
            {
            gW32Themed = false; // no uxtheme: the classic edge stays
            return;
            }
        }
    pointer th = gW32OpenTheme(hwnd, (pointer)&gW32EditClass[(i32)0]);
    if (th == (pointer)0)
        {
        return;
        }
    RECT wr;
    GetWindowRect(hwnd, (pointer)&wr);
    i32 b[4];
    i32 pad = w32FieldBand(hwnd, &b[0]);
    // the edge only: the client (and a field's bands) is clipped out, so it is left as printed
    pointer clip = CreateRectRgn(b[0], b[1] - pad, b[2], b[3] + pad);
    pointer all = CreateRectRgn((i32)0, (i32)0, wr.right - wr.left, wr.bottom - wr.top);
    CombineRgn(all, all, clip, (i32)RGN_DIFF);
    SelectClipRgn(hdc, all);
    RECT r;
    r.left = (i32)0;
    r.top = (i32)0;
    r.right = wr.right - wr.left;
    r.bottom = wr.bottom - wr.top;
    i32 state = IsWindowEnabled(hwnd) == (i32)0 ? (i32)4 : GetFocus() == hwnd ? (i32)3 : (i32)1;
    gW32DrawTheme(th, hdc, (i32)EP_EDITBORDER_NOSCROLL, state, (pointer)&r, (pointer)0);
    SelectClipRgn(hdc, (pointer)0);
    DeleteObject(all);
    DeleteObject(clip);
    gW32CloseTheme(th);
    }
// ---- a clipboard of the app's own (UXPasteboard.setGeneral with a private board) ---------------------
// While gW32ClipPriv is set, an EDIT's (a field's, the toolbar's search) and a text view's RichEdit's
// cut, copy and paste go through gW32PrivText, and the system clipboard is left alone: WM_CUT, WM_COPY
// and WM_PASTE, which an EDIT's own keys, its context menu and the Edit menu send, and a RichEdit's own
// key chords (Control-C, -X, -V, Control-Insert, Shift-Insert, Shift-Delete), which it carries out
// without those messages.  A password's text is never copied, and a read-only control is not changed.
bool gW32ClipPriv;
u8* gW32PrivText;   // UTF-8 with LF line ends, or 0
i32 gW32PrivCount;
void w32PrivKeep(u8* s)
    {
    if (gW32PrivText != (u8*)0)
        {
        free((pointer)gW32PrivText);
        gW32PrivText = (u8*)0;
        }
    if (s != (u8*)0)
        {
        i32 n = (i32)0;
        while (s[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        gW32PrivText = (u8*)malloc((u32)(n + (i32)1));
        for (i32 k = (i32)0; k <= n; k = k + (i32)1)
            {
            gW32PrivText[k] = s[k];
            }
        }
    gW32PrivCount = gW32PrivCount + (i32)1;
    }
// The selected text as UTF-8 with LF line ends (the caller frees it), or 0 when nothing is selected.  A
// RichEdit counts a paragraph's end as one CR; an EDIT's text has CR LF, two.
u8* w32PrivSelText(pointer hwnd, bool rich)
    {
    i32 a = (i32)0;
    i32 b = (i32)0;
    i32 n = (i32)0;
    u16* w = (u16*)0;
    if (rich)
        {
        i32 cr[2];
        cr[0] = (i32)0;
        cr[1] = (i32)0;
        SendMessageW(hwnd, (u32)EM_EXGETSEL, (pointer)0, (pointer)&cr[0]);
        a = cr[0];
        b = cr[1];
        if (b <= a)
            {
            return (u8*)0;
            }
        u8 gl[8];
        ((u32*)&gl[0])[0] = (u32)10; // GTL_NUMCHARS | GTL_PRECISE
        ((u32*)&gl[0])[1] = (u32)CP_UTF16;
        i32 len = (i32)(i64)SendMessageA(hwnd, (u32)EM_GETTEXTLENGTHEX, (pointer)&gl[0], (pointer)0);
        if (len < (i32)0)
            {
            len = (i32)0;
            }
        w = (u16*)malloc((u32)(len + (i32)1) * (u32)2);
        u32 gt[8];
        for (i32 k = (i32)0; k < (i32)8; k = k + (i32)1)
            {
            gt[k] = (u32)0;
            }
        gt[0] = (u32)(len + (i32)1) * (u32)2;
        gt[2] = (u32)CP_UTF16;
        n = (i32)(i64)SendMessageA(hwnd, (u32)EM_GETTEXTEX, (pointer)&gt[0], (pointer)w);
        if (n < (i32)0 || n > len)
            {
            n = (i32)0;
            }
        }
    else
        {
        u32 sa = (u32)0;
        u32 sb = (u32)0;
        SendMessageW(hwnd, (u32)$00B0, (pointer)&sa, (pointer)&sb); // EM_GETSEL
        a = (i32)sa;
        b = (i32)sb;
        if (b <= a)
            {
            return (u8*)0;
            }
        i32 len = GetWindowTextLengthW(hwnd);
        w = (u16*)malloc((u32)(len + (i32)1) * (u32)2);
        n = GetWindowTextW(hwnd, (pointer)w, len + (i32)1);
        }
    if (b > n)
        {
        b = n;
        }
    u16* s = (u16*)malloc((u32)(b - a + (i32)1) * (u32)2);
    i32 k = (i32)0;
    for (i32 i = a; i < b; i = i + (i32)1)
        {
        if (w[i] == (u16)13)
            {
            s[k] = (u16)10;
            k = k + (i32)1;
            if (i + (i32)1 < b && w[i + (i32)1] == (u16)10)
                {
                i = i + (i32)1;
                }
            }
        else
            {
            s[k] = w[i];
            k = k + (i32)1;
            }
        }
    free((pointer)w);
    i32 nb = k > (i32)0 ? WideCharToMultiByte((u32)CP_UTF8, (u32)0, (pointer)s, k, (pointer)0, (i32)0, (pointer)0, (pointer)0) : (i32)0;
    u8* out = (u8*)malloc((u32)(nb + (i32)1));
    if (nb > (i32)0)
        {
        WideCharToMultiByte((u32)CP_UTF8, (u32)0, (pointer)s, k, (pointer)out, nb, (pointer)0, (pointer)0);
        }
    out[nb] = (u8)0;
    free((pointer)s);
    return out;
    }
// Text typed over the selection, as a paste does (undoable): UTF-8 with LF ends, as CR LF in an EDIT (a
// single-line one takes the first line only, as its own paste does) and CR in a RichEdit.
void w32PrivReplace(pointer hwnd, bool rich, u8* t, bool multi)
    {
    i32 nb = (i32)0;
    while (t[nb] != (u8)0)
        {
        nb = nb + (i32)1;
        }
    i32 len = nb > (i32)0 ? MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)t, nb, (pointer)0, (i32)0) : (i32)0;
    u16* u = (u16*)malloc((u32)(len + (i32)1) * (u32)2);
    if (len > (i32)0)
        {
        MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)t, nb, (pointer)u, len);
        }
    u16* w = (u16*)malloc((u32)(len * (i32)2 + (i32)1) * (u32)2);
    i32 k = (i32)0;
    for (i32 i = (i32)0; i < len; i = i + (i32)1)
        {
        if (u[i] == (u16)10)
            {
            if (!rich && !multi)
                {
                break;
                }
            w[k] = (u16)13;
            k = k + (i32)1;
            if (!rich)
                {
                w[k] = (u16)10;
                k = k + (i32)1;
                }
            }
        else
            {
            w[k] = u[i];
            k = k + (i32)1;
            }
        }
    w[k] = (u16)0;
    free((pointer)u);
    if (rich)
        {
        u32 st[2];
        st[0] = (u32)3; // ST_KEEPUNDO | ST_SELECTION: the selection replaced, as typing does
        st[1] = (u32)CP_UTF16;
        SendMessageA(hwnd, (u32)EM_SETTEXTEX, (pointer)&st[0], (pointer)w);
        }
    else
        {
        SendMessageW(hwnd, (u32)EM_REPLACESEL, (pointer)1, (pointer)w);
        }
    free((pointer)w);
    }
// The message (or a RichEdit's key) taken for the private clipboard: true when it was, and the control's
// own procedure is not to see it.
bool w32PrivClipMsg(pointer hwnd, u32 msg, pointer wp, bool rich)
    {
    if (!gW32ClipPriv)
        {
        return false;
        }
    i32 op = (i32)0; // 1 copy, 2 cut, 3 paste
    if (msg == (u32)$0301)
        {
        op = (i32)1;
        }
    else if (msg == (u32)$0300)
        {
        op = (i32)2;
        }
    else if (msg == (u32)$0302 || (rich && msg == (u32)$0440)) // WM_PASTE, EM_PASTESPECIAL
        {
        op = (i32)3;
        }
    else if (rich && (msg == (u32)WM_KEYDOWN || msg == (u32)WM_CHAR))
        {
        bool ctrl = (i32)GetKeyState((i32)$11) < (i32)0;
        bool shift = (i32)GetKeyState((i32)$10) < (i32)0;
        bool alt = (i32)GetKeyState((i32)$12) < (i32)0;
        u32 k = (u32)(u64)wp;
        if (alt)
            {
            return false;
            }
        if (msg == (u32)WM_CHAR)
            {
            // the characters the chords make (3, 24, 22): not typed while the clipboard is the app's
            return ctrl && (k == (u32)3 || k == (u32)24 || k == (u32)22);
            }
        if (ctrl && !shift && (k == (u32)'C' || k == (u32)$2D))
            {
            op = (i32)1;
            }
        else if ((ctrl && !shift && k == (u32)'X') || (shift && !ctrl && k == (u32)$2E))
            {
            op = (i32)2;
            }
        else if ((ctrl && !shift && k == (u32)'V') || (shift && !ctrl && k == (u32)$2D))
            {
            op = (i32)3;
            }
        }
    if (op == (i32)0)
        {
        return false;
        }
    u32 style = (u32)(u64)GetWindowLongPtrA(hwnd, (i32)GWL_STYLE);
    bool ro = (style & (u32)ES_READONLY) != (u32)0;
    if (op == (i32)3)
        {
        if (!ro && gW32PrivText != (u8*)0)
            {
            w32PrivReplace(hwnd, rich, gW32PrivText, rich || (style & (u32)ES_MULTILINE) != (u32)0);
            }
        return true;
        }
    if (!rich && (style & (u32)ES_PASSWORD) != (u32)0)
        {
        return true; // a password is not copied
        }
    if (op == (i32)2 && ro)
        {
        return true; // a read-only control's cut does nothing, as its own does
        }
    u8* t = w32PrivSelText(hwnd, rich);
    if (t == (u8*)0)
        {
        return true;
        }
    w32PrivKeep(t);
    free((pointer)t);
    if (op == (i32)2)
        {
        w32PrivReplace(hwnd, rich, (u8*)"", true);
        }
    return true;
    }
pointer w32FieldProc(pointer hwnd, u32 msg, pointer wp, pointer lp)
    {
    if (w32PrivClipMsg(hwnd, msg, wp, false))
        {
        return (pointer)0;
        }
    if (msg == (u32)WM_NCCALCSIZE)
        {
        pointer res = CallWindowProcW(gW32EditProc, hwnd, msg, wp, lp);
        RECT* r = (RECT*)lp; // the client rect, wParam TRUE or not
        i32 pad = (r.bottom - r.top - gW32FontH) / (i32)2;
        if (pad > (i32)0)
            {
            r.top = r.top + pad;
            r.bottom = r.bottom - pad;
            }
        return res;
        }
    if (msg == (u32)WM_NCPAINT)
        {
        pointer res = CallWindowProcW(gW32EditProc, hwnd, msg, wp, lp);
        pointer wdc = GetWindowDC(hwnd);
        w32FieldBands(hwnd, wdc);
        ReleaseDC(hwnd, wdc);
        return res;
        }
    if (msg == (u32)WM_PRINT)
        {
        pointer res = CallWindowProcW(gW32EditProc, hwnd, msg, wp, lp);
        if (((u32)(u64)lp & (u32)PRF_NONCLIENT) != (u32)0)
            {
            w32FieldBands(hwnd, wp);
            }
        return res;
        }
    if (msg == (u32)WM_NCHITTEST)
        {
        pointer res = CallWindowProcW(gW32EditProc, hwnd, msg, wp, lp);
        if ((i64)res != (i64)HTCLIENT)
            {
            RECT wr;
            GetWindowRect(hwnd, (pointer)&wr);
            i32 sx = (i32)(i16)(u32)(u64)lp;
            i32 sy = (i32)(i16)((u32)(u64)lp >> (u32)16);
            if (sx >= wr.left && sx < wr.right && sy >= wr.top && sy < wr.bottom)
                {
                return (pointer)HTCLIENT;
                }
            }
        return res;
        }
    return CallWindowProcW(gW32EditProc, hwnd, msg, wp, lp);
    }
// Subclass a new field's EDIT and have it work out its client again.
void w32FieldSubclass(pointer c)
    {
    // the wide form, so the EDIT stays a Unicode window: subclassed with the ANSI call, every message to it
    // went through the ANSI code page, and text outside it (an emoji) came back as "?"
    pointer prev = SetWindowLongPtrW(c, (i32)GWLP_WNDPROC, (pointer)&w32FieldProc);
    gW32EditProc = prev;
    SetWindowPos(c, (pointer)0, (i32)0, (i32)0, (i32)0, (i32)0,
                 (u32)SWP_NOMOVE | (u32)SWP_NOSIZE | (u32)SWP_NOZORDER | (u32)SWP_NOACTIVATE | (u32)SWP_FRAMECHANGED);
    }

// A segmented control: its buttons across the frame, widths that add up to w, the frame's height.
void w32SegFit(pointer c, i32 w, i32 h)
    {
    i32 n = (i32)SendMessageA(c, (u32)TB_BUTTONCOUNT, (pointer)0, (pointer)0);
    if (n <= (i32)0)
        {
        return;
        }
    SendMessageA(c, (u32)TB_SETPADDING, (pointer)0, (pointer)0);
    SendMessageA(c, (u32)TB_SETBUTTONSIZE, (pointer)0, (pointer)(i64)(((h & (i32)$FFFF) << (i32)16) | ((w / n) & (i32)$FFFF)));
    for (i32 j = (i32)0; j < n; j = j + (i32)1)
        {
        TBBUTTONINFOA bi;
        bi.cbSize = (u32)48;
        bi.dwMask = (u32)TBIF_SIZE;
        bi.cx = (u16)((j + (i32)1) * w / n - j * w / n);
        SendMessageA(c, (u32)TB_SETBUTTONINFOA, (pointer)j, (pointer)&bi);
        }
    }

void w32Place(pointer c, i32 k, i32 x, i32 y, i32 w, i32 h)
    {
    if (k == (i32)UXKindPopup)
        {
        MoveWindow(c, x, y, w, h + (i32)120, (i32)1);
        // Wine's CB_GETITEMHEIGHT answers 2 more than was set, so only the first guess comes from it:
        // after that, the value set is corrected by what the closed box measures
        RECT r;
        GetWindowRect(c, (pointer)&r); // the closed box
        i32 ih = (i32)SendMessageA(c, (u32)CB_GETITEMHEIGHT, (pointer)(i64)-1, (pointer)0) + h - (r.bottom - r.top);
        for (i32 pass = (i32)0; pass < (i32)2; pass = pass + (i32)1)
            {
            ih = ih > gW32FontH ? ih : gW32FontH;
            SendMessageA(c, (u32)CB_SETITEMHEIGHT, (pointer)(i64)-1, (pointer)ih);
            GetWindowRect(c, (pointer)&r);
            ih = ih + h - (r.bottom - r.top);
            }
        return;
        }
    if (k == (i32)UXKindSegmented)
        {
        MoveWindow(c, x, y, w, h, (i32)1);
        w32SegFit(c, w, h);
        return;
        }
    if (k == (i32)UXKindStepper)
        {
        i32 sw = GetSystemMetrics((i32)SM_CXVSCROLL);
        sw = sw < w ? sw : w;
        MoveWindow(c, x + (w - sw) / (i32)2, y, sw, h, (i32)1);
        return;
        }
    MoveWindow(c, x, y, w, h, (i32)1);
    }

// HWND -> our window handle, as a free function: the window PROC needs it too, and it is not a method.
i32 w32HandleOf(pointer hwnd)
    {
    for (i32 i = (i32)1; i < gW32NextHandle; i = i + (i32)1)
        {
        if (gW32Hwnds[i] == hwnd)
            {
            return i;
            }
        }
    return (i32)0;
    }

// ---- drags, drops, context menus and the drag line ---------------------------------------------
pointer gW32TreeOf[64];        // handle -> the shadow tree realizeTree last saw, for hit tests
i32 gW32MinW[64];              // handle -> the smallest content size (setMinimumSize), 0 = none
i32 gW32MinH[64];
pointer gW32LineWin[64];       // handle -> its line window (a click-through layer over the content)
i32 gW32LineV[512];            // handle * 8: x0 y0 x1 y1, then the framed rect
i32 gW32LineClass;
i32 gW32LineOn[64];            // handle -> whether its line is up
i32 gW32MenuTestPick = (i32)-2; // a test's answer for the next pop-up menu (-2: show it)
// A submenu's own item in the menu bar has no command id (its id is its HMENU), so enabling it goes by
// its place: the menu holding it and its position there, by the id its ordinal would have.
pointer gW32SubHolder[4096];
i32 gW32SubPos[4096];
// A pop-up menu from n titles and flags (1 a separator, 2 disabled, 4 a submenu's item holding the
// entries up to the matching 8): its command ids are the entries' indexes + 1.
pointer w32PopupMenu(u8** ts, i32* fs, i32 n)
    {
    pointer m = CreatePopupMenu();
    pointer open[16];
    i32 openAt[16];
    i32 depth = (i32)0;
    open[0] = m;
    for (i32 i = (i32)0; i < n; i = i + (i32)1)
        {
        pointer cur = open[depth];
        if ((fs[i] & (i32)8) != (i32)0)
            {
            // a submenu ends: its popup item into the menu holding it
            if (depth > (i32)0)
                {
                i32 b = openAt[depth];
                u32 fl = (u32)MF_POPUP | ((fs[b] & (i32)2) != (i32)0 ? (u32)MF_GRAYED : (u32)0);
                w32AppendMenu(open[depth - (i32)1], fl, cur, ts[b]);
                depth = depth - (i32)1;
                }
            }
        else if ((fs[i] & (i32)4) != (i32)0 && depth < (i32)15)
            {
            depth = depth + (i32)1;
            open[depth] = CreatePopupMenu();
            openAt[depth] = i;
            }
        else if ((fs[i] & (i32)1) != (i32)0)
            {
            AppendMenuA(cur, (u32)MF_SEPARATOR, (pointer)0, (pointer)0);
            }
        else
            {
            u32 fl = (u32)MF_STRING | ((fs[i] & (i32)2) != (i32)0 ? (u32)MF_GRAYED : (u32)0);
            w32AppendMenu(cur, fl, (pointer)(i + (i32)1), ts[i]);
            }
        }
    return m;
    }
u8 gW32MenuTestTitles[512];

// The app's window a child window is in: its handle, and its HWND into top.
i32 w32TopHandle(pointer hwnd, pointer* top)
    {
    pointer h = hwnd;
    while (h != (pointer)0)
        {
        i32 k = w32HandleOf(h);
        if (k != (i32)0)
            {
            top[0] = h;
            return k;
            }
        h = GetParent(h);
        }
    return (i32)0;
    }
// A row dragged out of a list or a tree, from (sx, sy) in src's client coords: the mouse is held
// until the button comes up, every move is reported to the app as a hover in the window's content
// coords, and the release as a drop there.  A tree's drag first reports where it began, so a line
// can start at the row, and the tree row under the pointer is highlighted as a drop target.
void w32RowDrag(pointer src, bool isTree, u8* text, bool right, i32 sx, i32 sy)
    {
    pointer top = (pointer)0;
    i32 handle = w32TopHandle(src, &top);
    if (handle == (i32)0 || gApp == (UXApplication*)0 || text == (u8*)0)
        {
        return;
        }
    POINT p;
    p.x = sx;
    p.y = sy;
    ClientToScreen(src, (pointer)&p);
    ScreenToClient(top, (pointer)&p);
    if (isTree)
        {
        gApp.deliverItemHover(text, handle, p.x, p.y);
        }
    SetCapture(top);
    MSG m;
    bool drop = false;
    pointer lit = (pointer)0;
    i32 ex = (i32)0;
    i32 ey = (i32)0;
    while (GetMessageA((pointer)&m, (pointer)0, (u32)0, (u32)0) > (i32)0)
        {
        if (m.message == (u32)WM_MOUSEMOVE)
            {
            // captured, the move's point is in top's client coords (signed 16-bit halves)
            POINT q;
            q.x = (i32)(i16)((u32)m.lParam & (u32)$FFFF);
            q.y = (i32)(i16)(((u32)m.lParam >> (u32)16) & (u32)$FFFF);
            if (isTree)
                {
                POINT tq;
                tq.x = q.x;
                tq.y = q.y;
                ClientToScreen(top, (pointer)&tq);
                ScreenToClient(src, (pointer)&tq);
                TVHITTESTINFO hi;
                hi.ptx = tq.x;
                hi.pty = tq.y;
                hi.flags = (u32)0;
                hi.hItem = (pointer)0;
                pointer it = SendMessageA(src, (u32)TVM_HITTEST, (pointer)0, (pointer)&hi);
                if (it != lit)
                    {
                    SendMessageA(src, (u32)TVM_SELECTITEM, (pointer)TVGN_DROPHILITE, it);
                    lit = it;
                    }
                }
            gApp.deliverItemHover(text, handle, q.x, q.y);
            continue;
            }
        if (m.message == (right ? (u32)WM_RBUTTONUP : (u32)WM_LBUTTONUP))
            {
            ex = (i32)(i16)((u32)m.lParam & (u32)$FFFF);
            ey = (i32)(i16)(((u32)m.lParam >> (u32)16) & (u32)$FFFF);
            drop = true;
            break;
            }
        if (m.message == (u32)WM_KEYDOWN && (u32)m.wParam == (u32)VK_ESCAPE)
            {
            break;
            }
        TranslateMessage((pointer)&m);
        DispatchMessageA((pointer)&m);
        }
    ReleaseCapture();
    if (isTree)
        {
        SendMessageA(src, (u32)TVM_SELECTITEM, (pointer)TVGN_DROPHILITE, (pointer)0);
        }
    gApp.deliverItemHover(text, handle, (i32)-1, (i32)-1);
    if (drop)
        {
        gApp.deliverItemDrop(text, handle, ex, ey);
        }
    }
// Whether two C strings are the same.
bool w32Same(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
// A native control's text, made `s` if it says something else: a title changed after it was made.
void w32SyncText(pointer c, u8* s)
    {
    if (c == (pointer)0 || s == (u8*)0)
        {
        return;
        }
    u8 buf[256];
    w32GetText(c, (u8*)&buf[0], (i32)256);
    if (!w32Same(&buf[0], s))
        {
        w32SetText(c, (u8*)s);
        }
    }
// Posted work (UXViewDriver.setPostedHook).  A worker's wake is a PostMessageA to a message-only
// window: a thread message would be lost inside a modal loop (a menu, a window drag, a MessageBox),
// a window message is not.  One wake message at a time: the flag is cleared before fn runs, and a
// block is queued before its wake, so fn always sees what a skipped wake would have shown it.
#define UX_W32_WM_POSTED $8001 // WM_APP + 1
turnHook_t* gW32PostedFn;
pointer gW32PostedWin;
i32 gW32PostedQueued;
// Busy (UXApplication.beginBusy): Windows 10 and later throttle a process whose windows are out of
// sight (EcoQoS).  ProcessPowerThrottling with the execution-speed bit in the control mask and clear
// in the state mask turns that off; an empty control mask hands the choice back to Windows.  Found
// at run time: older Windows has no SetProcessInformation, and no throttling either.
struct W32PowerThrottling { u32 version; u32 controlMask; u32 stateMask; }
typedef i32 W32SetProcessInformationFn(pointer process, i32 infoClass, pointer info, u32 size);
pointer GetCurrentProcess(void);
void w32SetBusy(bool busy)
    {
    W32SetProcessInformationFn* set = (W32SetProcessInformationFn*)GetProcAddress(LoadLibraryA("kernel32.dll"),
                                                                                  (u8*)"SetProcessInformation");
    if (set == (W32SetProcessInformationFn*)0)
        {
        return;
        }
    W32PowerThrottling t;
    t.version = (u32)1;
    t.controlMask = busy ? (u32)1 : (u32)0; // PROCESS_POWER_THROTTLING_EXECUTION_SPEED
    t.stateMask = (u32)0;
    set(GetCurrentProcess(), (i32)4, (pointer)&t, (u32)12); // ProcessPowerThrottling
    }

pointer UXPosted32Proc(pointer hwnd, u32 msg, pointer wp, pointer lp)
    {
    if (msg == (u32)UX_W32_WM_POSTED)
        {
        gW32PostedQueued = (i32)0;
        if (gW32PostedFn != (turnHook_t*)0)
            {
            gW32PostedFn();
            }
        return (pointer)0;
        }
    return DefWindowProcA(hwnd, msg, wp, lp);
    }

// ---- the tray (UXStatusItem): Shell_NotifyIconA on a hidden top-level window ----------------------
// Each icon's mouse messages come to the window as UX_W32_WM_TRAY (wp: the icon's id, lp: the mouse
// message); a left button up is the primary click, a right button up the secondary.  The menu is
// TrackPopupMenu with that window in front, as Windows asks for a tray menu.
#define UX_W32_WM_TRAY $8002 // WM_APP + 2
#define UX_W32_MAX_TRAY 16
// NOTIFYICONDATAA as 64-bit Windows lays it out (528 bytes), the padding written in
struct W32NotifyIconData
    {
    u32 cbSize;
    u32 _p0;
    pointer hWnd;
    u32 uID;
    u32 uFlags;
    u32 uCallbackMessage;
    u32 _p1;
    pointer hIcon;
    u8 szTip[128];
    u32 dwState;
    u32 dwStateMask;
    u8 szInfo[256];
    u32 uVersion;
    u8 szInfoTitle[64];
    u32 dwInfoFlags;
    u32 guid0;
    u32 guid1;
    u32 guid2;
    u32 guid3;
    pointer hBalloonIcon;
    }
typedef i32 W32ShellNotifyIconFn(u32 msg, pointer data);
pointer gW32TrayWin;
pointer gW32TrayIcon[16];
u8* gW32TrayTip[16];
u8* gW32TrayBadge[16];
u8* gW32TrayLabel[16];
bool gW32TrayUsed[16];
bool gW32TrayAdded[16];
bool gW32TrayHidden[16];
i32 gW32TrayLastOk = (i32)-1;   // the last Shell_NotifyIconA's answer (1 done, 0 refused): for tests
// "TaskbarCreated": broadcast to top-level windows when the taskbar comes back (Explorer restarted), which
// forgets every tray icon; each shown status item is added again.  0 until the tray window is made.
u32 gW32TaskbarCreated;
i32 gW32TrayReadded = (i32)0;    // icons added again after a TaskbarCreated: for tests
u8 gW32TrayLastTip[128];         // the tooltip it was given last: for tests
bool w32TrayNotify(i32 id, u32 msg);
pointer UXTray32Proc(pointer hwnd, u32 msg, pointer wp, pointer lp)
    {
    if (gW32TaskbarCreated != (u32)0 && msg == gW32TaskbarCreated)
        {
        for (i32 id = (i32)1; id < (i32)UX_W32_MAX_TRAY; id = id + (i32)1)
            {
            if (gW32TrayUsed[id])
                {
                // NIM_ADD: the new taskbar has none; if the shell still knows it, NIM_MODIFY instead
                gW32TrayAdded[id] = w32TrayNotify(id, (u32)0) || w32TrayNotify(id, (u32)1);
                if (gW32TrayAdded[id])
                    {
                    gW32TrayReadded = gW32TrayReadded + (i32)1;
                    }
                }
            }
        return (pointer)0;
        }
    if (msg == (u32)UX_W32_WM_TRAY)
        {
        u32 m = (u32)(i64)lp & (u32)$FFFF;
        i32 id = (i32)(i64)wp;
        if (m == (u32)WM_LBUTTONUP)
            {
            ux_status_clicked(id, (i32)0);
            }
        else if (m == (u32)WM_RBUTTONUP)
            {
            ux_status_clicked(id, (i32)1);
            }
        return (pointer)0;
        }
    return DefWindowProcA(hwnd, msg, wp, lp);
    }
pointer w32TrayWindow()
    {
    if (gW32TrayWin == (pointer)0)
        {
        WNDCLASSA tc;
        tc.style = (u32)0;
        tc._p0 = (u32)0;
        tc.lpfnWndProc = &UXTray32Proc;
        tc.cbClsExtra = (i32)0;
        tc.cbWndExtra = (i32)0;
        tc.hInstance = gW32Inst;
        tc.hIcon = (pointer)0;
        tc.hCursor = (pointer)0;
        tc.hbrBackground = (pointer)0;
        tc.lpszMenuName = (pointer)0;
        tc.lpszClassName = (pointer) "UXTray32";
        RegisterClassA((pointer)&tc);
        gW32TaskbarCreated = RegisterWindowMessageA((u8*)"TaskbarCreated");
        // top-level and never shown: a tray menu needs a window that can come to the front, and only a
        // top-level window hears TaskbarCreated
        gW32TrayWin = w32Create((u32)0, (pointer) "UXTray32", (pointer) "", (u32)0, (i32)0, (i32)0, (i32)0, (i32)0,
                                (pointer)0, (pointer)0, gW32Inst, (pointer)0);
        }
    return gW32TrayWin;
    }
// Tell the shell about icon id: msg is NIM_ADD (0), NIM_MODIFY (1) or NIM_DELETE (2).  The tooltip is the
// tooltip, else the accessibility label, then the badge in brackets.
bool w32TrayNotify(i32 id, u32 msg)
    {
    W32ShellNotifyIconFn* f = (W32ShellNotifyIconFn*)GetProcAddress(LoadLibraryA("shell32.dll"), (u8*)"Shell_NotifyIconA");
    if (f == (W32ShellNotifyIconFn*)0)
        {
        gW32TrayLastOk = (i32)0;
        return false;
        }
    W32NotifyIconData d;
    u8* raw = (u8*)&d;
    for (i32 k = (i32)0; k < (i32)528; k = k + (i32)1)
        {
        raw[k] = (u8)0;
        }
    d.cbSize = (u32)528;
    d.hWnd = w32TrayWindow();
    d.uID = (u32)id;
    d.uFlags = (u32)$1 | (u32)$4 | (u32)$8 | (u32)$80; // NIF_MESSAGE | NIF_TIP | NIF_STATE | NIF_SHOWTIP
    d.uCallbackMessage = (u32)UX_W32_WM_TRAY;
    if (gW32TrayIcon[id] != (pointer)0)
        {
        d.uFlags = d.uFlags | (u32)$2; // NIF_ICON
        d.hIcon = gW32TrayIcon[id];
        }
    d.dwState = gW32TrayHidden[id] ? (u32)1 : (u32)0; // NIS_HIDDEN
    d.dwStateMask = (u32)1;
    u8* base = gW32TrayTip[id] != (u8*)0 && gW32TrayTip[id][0] != (u8)0 ? gW32TrayTip[id] : gW32TrayLabel[id];
    i32 at = (i32)0;
    for (i32 k = (i32)0; base != (u8*)0 && base[k] != (u8)0 && at < (i32)120; k = k + (i32)1)
        {
        d.szTip[at] = base[k];
        at = at + (i32)1;
        }
    u8* b = gW32TrayBadge[id];
    if (b != (u8*)0 && b[0] != (u8)0 && at < (i32)120)
        {
        if (at > (i32)0)
            {
            d.szTip[at] = (u8)' ';
            at = at + (i32)1;
            }
        d.szTip[at] = (u8)'(';
        at = at + (i32)1;
        for (i32 k = (i32)0; b[k] != (u8)0 && at < (i32)125; k = k + (i32)1)
            {
            d.szTip[at] = b[k];
            at = at + (i32)1;
            }
        d.szTip[at] = (u8)')';
        at = at + (i32)1;
        }
    d.szTip[at] = (u8)0;
    for (i32 k = (i32)0; k <= at; k = k + (i32)1)
        {
        gW32TrayLastTip[k] = d.szTip[k];
        }
    i32 r = f(msg, (pointer)&d);
    gW32TrayLastOk = r != (i32)0 ? (i32)1 : (i32)0;
    return r != (i32)0;
    }
// The running program's path, for the login entry ("<path>" --login).
typedef u32 W32GetModuleFileNameFn(pointer module, u8* buf, u32 size);
u8* w32ExePath(void)
    {
    W32GetModuleFileNameFn* f = (W32GetModuleFileNameFn*)GetProcAddress(LoadLibraryA("kernel32.dll"), (u8*)"GetModuleFileNameA");
    u8* buf = (u8*)malloc((u32)1024);
    buf[0] = (u8)0;
    if (f != (W32GetModuleFileNameFn*)0)
        {
        u32 n = f((pointer)0, buf, (u32)1023);
        buf[n < (u32)1023 ? n : (u32)1023] = (u8)0;
        }
    return buf;
    }
// The user's Run key, through advapi32 (looked up: the settings store declares its own).
typedef i32 W32RegOpenKeyFn(pointer key, u8* sub, u32 opts, u32 sam, pointer out);
typedef i32 W32RegQueryValueFn(pointer key, u8* name, pointer reserved, pointer type, pointer data, pointer len);
typedef i32 W32RegSetValueFn(pointer key, u8* name, u32 reserved, u32 type, u8* data, u32 len);
typedef i32 W32RegDeleteValueFn(pointer key, u8* name);
typedef i32 W32RegCloseKeyFn(pointer key);
pointer w32Advapi(u8* name)
    {
    return GetProcAddress(LoadLibraryA("advapi32.dll"), name);
    }
pointer w32RunKey(u32 sam)
    {
    W32RegOpenKeyFn* open = (W32RegOpenKeyFn*)w32Advapi((u8*)"RegOpenKeyExA");
    pointer h = (pointer)0;
    if (open == (W32RegOpenKeyFn*)0 ||
        open((pointer)(i64)(i32)$80000001, (u8*)"Software\\Microsoft\\Windows\\CurrentVersion\\Run", (u32)0, sam, (pointer)&h) != (i32)0)
        {
        return (pointer)0;
        }
    return h;
    }

// The line window's paint: the colour key everywhere (so the layer is clear), then the S-curve, a
// frame round the target and a dot at the pointer.
pointer UXLine32Proc(pointer hwnd, u32 msg, pointer wp, pointer lp)
    {
    if (msg == (u32)WM_PAINT)
        {
        i32 h = (i32)GetWindowLongPtrA(hwnd, (i32)GWLP_USERDATA);
        PAINTSTRUCT ps;
        pointer dc = BeginPaint(hwnd, (pointer)&ps);
        RECT rc;
        GetClientRect(hwnd, (pointer)&rc);
        pointer key = CreateSolidBrush((u32)$00FF00FF);
        FillRect(dc, (pointer)&rc, key);
        DeleteObject(key);
        i32* L = &gW32LineV[h * (i32)8];
        pointer pen = CreatePen((i32)PS_SOLID, (i32)2, (u32)$00F27326); // RGB(38, 115, 242), as BGR
        pointer oldPen = SelectObject(dc, pen);
        pointer oldBrush = SelectObject(dc, GetStockObject((i32)NULL_BRUSH));
        if (L[6] > (i32)0 && L[7] > (i32)0)
            {
            Rectangle(dc, L[4] - (i32)1, L[5] - (i32)1, L[4] + L[6] + (i32)1, L[5] + L[7] + (i32)1);
            }
        i32 dx = L[2] - L[0];
        i32 ad = dx < (i32)0 ? (i32)0 - dx : dx;
        i32 k = ad / (i32)2 > (i32)30 ? ad / (i32)2 : (i32)30;
        i32 dir = dx < (i32)0 ? (i32)-1 : (i32)1;
        POINT pts[3];
        pts[0].x = L[0] + dir * k;
        pts[0].y = L[1];
        pts[1].x = L[2] - dir * k;
        pts[1].y = L[3];
        pts[2].x = L[2];
        pts[2].y = L[3];
        MoveToEx(dc, L[0], L[1], (pointer)0);
        PolyBezierTo(dc, (pointer)&pts[0], (u32)3);
        SelectObject(dc, oldBrush);
        pointer dotBrush = CreateSolidBrush((u32)$00F27326);
        pointer prevBrush = SelectObject(dc, dotBrush);
        Ellipse(dc, L[2] - (i32)3, L[3] - (i32)3, L[2] + (i32)4, L[3] + (i32)4);
        SelectObject(dc, prevBrush);
        DeleteObject(dotBrush);
        SelectObject(dc, oldPen);
        DeleteObject(pen);
        EndPaint(hwnd, (pointer)&ps);
        return (pointer)0;
        }
    return DefWindowProcA(hwnd, msg, wp, lp);
    }
// For tests: whether window `handle`'s line is up, and its far end.
i32 w32TestLine(i32 handle, i32* x1, i32* y1)
    {
    pointer lw = handle > (i32)0 && handle < (i32)64 ? gW32LineWin[handle] : (pointer)0;
    if (lw == (pointer)0 || gW32LineOn[handle] == (i32)0)
        {
        return (i32)0;
        }
    x1[0] = gW32LineV[handle * (i32)8 + (i32)2];
    y1[0] = gW32LineV[handle * (i32)8 + (i32)3];
    return (i32)1;
    }

// The live UXScroll32 containers, and the window each belongs to.  A scroll child is a SEPARATE
// HWND that paints its own slice of the tree, so invalidating the window's client area does not
// touch it — an app-driven change inside a scroll view (a row appended, a selection set from code)
// would sit unpainted until something else happened to expose the child.  windowInvalidate* walks
// this table so the neutral "this window needs a repaint" reaches the containers too.
#define W32_MAX_SCROLLERS 64
pointer gW32Scrollers[W32_MAX_SCROLLERS];
i32 gW32ScrollerWin[W32_MAX_SCROLLERS]; // owning window handle
i32 gW32ScrollerN;

// Remember a freshly created container (no-op past the table's capacity — the app just loses the
// programmatic repaint for that one, rather than corrupting the table).
void w32ScrollerAdd(pointer hwnd, i32 winHandle)
    {
    if (gW32ScrollerN >= (i32)W32_MAX_SCROLLERS)
        {
        return;
        }
    gW32Scrollers[gW32ScrollerN] = hwnd;
    gW32ScrollerWin[gW32ScrollerN] = winHandle;
    gW32ScrollerN = gW32ScrollerN + (i32)1;
    }
// Forget one container, destroyed with the view it stood for (structNodeGone).
void w32ScrollerForget(pointer hwnd)
    {
    i32 w = (i32)0;
    for (i32 i = (i32)0; i < gW32ScrollerN; i = i + (i32)1)
        {
        if (gW32Scrollers[i] != hwnd)
            {
            gW32Scrollers[w] = gW32Scrollers[i];
            gW32ScrollerWin[w] = gW32ScrollerWin[i];
            w = w + (i32)1;
            }
        }
    gW32ScrollerN = w;
    }
// Forget a closed window's containers: DestroyWindow took the children with it, so leaving them
// here would hand InvalidateRect a dangling HWND (and one Windows may have recycled).
void w32ScrollerDropWindow(i32 winHandle)
    {
    i32 w = (i32)0;
    for (i32 i = (i32)0; i < gW32ScrollerN; i = i + (i32)1)
        {
        if (gW32ScrollerWin[i] != winHandle)
            {
            gW32Scrollers[w] = gW32Scrollers[i];
            gW32ScrollerWin[w] = gW32ScrollerWin[i];
            w = w + (i32)1;
            }
        }
    gW32ScrollerN = w;
    }
// Repaint every container of one window.  The whole child, not a rect, and every container rather
// than the ones the damage rect crosses: the damage is in the tree's UNSCROLLED absolute space, so
// a change to a row scrolled out of reach reports a rect that misses the container's frame entirely
// — the one case that most needs the repaint.  Containers are few and small, so this is cheap.
// erase = FALSE: UXScroll32Proc's WM_PAINT fills the exposed area itself, and letting the class
// brush clear it first only adds a flash.
void w32ScrollersInvalidate(i32 winHandle)
    {
    for (i32 i = (i32)0; i < gW32ScrollerN; i = i + (i32)1)
        {
        if (gW32ScrollerWin[i] == winHandle)
            {
            InvalidateRect(gW32Scrollers[i], (pointer)0, (i32)0);
            }
        }
    }

// A native value control (trackbar/updown/combo) reported a new number: adopt it into the peer widget
// by type, then fire the widget's action.  The run loop's gNeedsDisplay check redisplays (which
// re-realizes, so e.g. a progress bar driven by a slider updates).  Win32 twin of xgAKValueChanged.
void w32ValueChanged(pointer ctrl, i32 value)
    {
    UXControl* c = (UXControl* ?)(Object*)GetWindowLongPtrA(ctrl, (i32)GWLP_USERDATA);
    if (c == (UXControl*)0)
        {
        return;
        }
    UXSlider* sl = (UXSlider* ?)c;
    if (sl != (UXSlider*)0)
        {
        sl.applyNativeValue(value);
        }
    UXStepper* st = (UXStepper* ?)c;
    if (st != (UXStepper*)0)
        {
        st.applyNativeValue(value);
        }
    UXPopUpButton* pu = (UXPopUpButton* ?)c;
    if (pu != (UXPopUpButton*)0)
        {
        pu.applyNativeSelection(value);
        }
    c.fire();
    }
#define W32_CTRL_ID_BASE 1000 // control ids start here so they never collide with menu-item ids

// CreateWindowExW with UTF-8 class and window names: a system control (BUTTON, EDIT, ...) made this
// way is a Unicode window, so its text is never squeezed through the ANSI code page.
pointer w32Create(u32 ex, pointer cls, pointer name, u32 style, i32 x, i32 y, i32 w, i32 h, pointer par,
                  pointer menu, pointer inst, pointer p)
    {
    u16 cb[64];
    u16 nb[256];
    i32 cn = (i32)0;
    i32 nn = (i32)0;
    u16* wc = w32Wide((u8*)cls, (i32)-1, &cb[0], (i32)64, &cn);
    u16* wn = w32Wide((u8*)name, (i32)-1, &nb[0], (i32)256, &nn);
    pointer hwnd = CreateWindowExW(ex, (pointer)wc, (pointer)wn, style, x, y, w, h, par, menu, inst, p);
    w32WideDone(wc, &cb[0]);
    w32WideDone(wn, &nb[0]);
    return hwnd;
    }

// A window's text, set and read as UTF-8.
void w32SetText(pointer hwnd, u8* s)
    {
    u16 b[256];
    i32 n = (i32)0;
    u16* w = w32Wide(s, (i32)-1, &b[0], (i32)256, &n);
    SetWindowTextW(hwnd, (pointer)w);
    w32WideDone(w, &b[0]);
    }
// Into `out` (cap bytes, NUL included), cut at a character boundary when it does not fit; the bytes
// written, without the NUL.
i32 w32GetText(pointer hwnd, u8* out, i32 cap)
    {
    i32 n = GetWindowTextLengthW(hwnd);
    u16* w = (u16*)malloc((u32)(n + (i32)1) * (u32)2);
    n = GetWindowTextW(hwnd, (pointer)w, n + (i32)1);
    i32 len = n > (i32)0 ? WideCharToMultiByte((u32)CP_UTF8, (u32)0, (pointer)w, n, (pointer)0, (i32)0, (pointer)0, (pointer)0) : (i32)0;
    while (len > cap - (i32)1 && n > (i32)0)
        {
        n = n - (i32)1;
        if (n > (i32)0 && w[n] >= (u16)$DC00 && w[n] < (u16)$E000)
            {
            n = n - (i32)1; // not half a surrogate pair
            }
        len = n > (i32)0 ? WideCharToMultiByte((u32)CP_UTF8, (u32)0, (pointer)w, n, (pointer)0, (i32)0, (pointer)0, (pointer)0) : (i32)0;
        }
    if (len > (i32)0)
        {
        WideCharToMultiByte((u32)CP_UTF8, (u32)0, (pointer)w, n, (pointer)out, len, (pointer)0, (pointer)0);
        }
    out[len] = (u8)0;
    free((pointer)w);
    return len;
    }
// A menu item with a UTF-8 label (a menu is not a window, so AppendMenuA would use the code page).
// A menu title as Windows shows it literally: an '&' would mark the next letter as its access key, so
// each is doubled (a toolkit title is text, perhaps another person's, never a shortcut mark).
u8* w32MenuLabel(u8* label)
    {
    i32 n = (i32)0;
    i32 amps = (i32)0;
    while (label[n] != (u8)0)
        {
        if (label[n] == (u8)'&')
            {
            amps = amps + (i32)1;
            }
        n = n + (i32)1;
        }
    u8* o = (u8*)malloc((u32)(n + amps + (i32)1));
    i32 k = (i32)0;
    for (i32 i = (i32)0; i < n; i = i + (i32)1)
        {
        o[k] = label[i];
        k = k + (i32)1;
        if (label[i] == (u8)'&')
            {
            o[k] = (u8)'&';
            k = k + (i32)1;
            }
        }
    o[k] = (u8)0;
    return o;
    }
i32 w32AppendMenu(pointer menu, u32 flags, pointer idOrSubmenu, u8* label)
    {
    u16 b[256];
    i32 n = (i32)0;
    u8* lit = w32MenuLabel(label != (u8*)0 ? label : (u8*)"");
    u16* w = w32Wide(lit, (i32)-1, &b[0], (i32)256, &n);
    free((pointer)lit);
    i32 r = AppendMenuW(menu, flags, idOrSubmenu, (pointer)w);
    w32WideDone(w, &b[0]);
    return r;
    }
// A message whose lParam is a UTF-8 string, sent as UTF-16 (CB_ADDSTRING, say).
pointer w32Send(pointer hwnd, u32 msg, pointer wp, u8* s)
    {
    u16 b[256];
    i32 n = (i32)0;
    u16* w = w32Wide(s, (i32)-1, &b[0], (i32)256, &n);
    pointer r = SendMessageW(hwnd, msg, wp, (pointer)w);
    w32WideDone(w, &b[0]);
    return r;
    }

// A sensitive control's input scope (msctf's SetInputScope, looked up once: absent, nothing is done).
W32SetInputScopeFn* gW32SetInputScope;
bool gW32InputScopeLooked;
void w32SetSensitive(pointer hwnd, i32 on)
    {
    if (!gW32InputScopeLooked)
        {
        gW32InputScopeLooked = true;
        pointer m = LoadLibraryA("msctf.dll");
        gW32SetInputScope = m != (pointer)0 ? (W32SetInputScopeFn*)GetProcAddress(m, (u8*)"SetInputScope") : (W32SetInputScopeFn*)0;
        }
    if (gW32SetInputScope != (W32SetInputScopeFn*)0)
        {
        gW32SetInputScope(hwnd, on != (i32)0 ? (i32)31 : (i32)0); // IS_PASSWORD / IS_DEFAULT
        }
    if (on != (i32)0)
        {
        SendMessageA(hwnd, (u32)EM_EMPTYUNDOBUFFER, (pointer)0, (pointer)0);
        }
    }

// Draw a UTF-8 string through the WIDE text API.  The neutral toolkit hands us UTF-8 (u8*); TextOutA
// would read those bytes as the ANSI code page and mangle any multibyte char (e.g. an em dash shows
// as "â€""), so convert to UTF-16 and use TextOutW.  A stack buffer avoids a per-glyph malloc; strings
// longer than it (MultiByteToWideChar returns 0 = won't fit) are simply skipped, which no label hits.
void w32DrawText(pointer hdc, i32 x, i32 y, u8* s)
    {
    u16 wbuf[512];
    i32 wch = MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)s, (i32)-1, (pointer)&wbuf[0], (i32)512);
    // wch counts the NUL
    if (wch > (i32)1)
        {
        TextOutW(hdc, x, y, (pointer)&wbuf[0], wch - (i32)1);
        }
    }

// Zero a TVITEM so only the masked fields carry meaning (comctl reads the whole struct).
void w32TvitemInit(TVITEM* it)
    {
    it.mask = (u32)0;
    it._pad0 = (i32)0;
    it.hItem = (pointer)0;
    it.state = (u32)0;
    it.stateMask = (u32)0;
    it.pszText = (pointer)0;
    it.cchTextMax = (i32)0;
    it.iImage = (i32)0;
    it.iSelectedImage = (i32)0;
    it.cChildren = (i32)0;
    it.lParam = (pointer)0;
    }

// Set a scroll child's vertical range from the content height + its client height (SetScrollPos then
// re-clamps the position).  0 range = the content fits, no thumb.
void w32ScrollRange(pointer hwnd, i32 contentH, i32 winH)
    {
    RECT rc;
    GetClientRect(hwnd, (pointer)&rc);
    i32 clientH = rc.bottom - rc.top;
    if (clientH <= (i32)0)
        {
        clientH = winH;
        }
    i32 mx = contentH - clientH;
    if (mx < (i32)0)
        {
        mx = (i32)0;
        }
    SetScrollRange(hwnd, (i32)SB_VERT, (i32)0, mx, (i32)1);
    SetScrollPos(hwnd, (i32)SB_VERT, GetScrollPos(hwnd, (i32)SB_VERT), (i32)1); // re-clamp
    }

// A rounded panel's edge: the rounded region framed 1px in the panel's border colour (the system's
// window-frame colour when only the radius is set, so the WS_BORDER it replaces keeps its look).  The
// edge crosses the client area at the corners and the scrollbar along the right, so it is framed after
// both paint: over the window DC from WM_NCPAINT, over the client from WM_PAINT (whose origin is the
// window's (1,1), hence the -1 offset).  Nothing for a square, unbordered panel.
void w32ScrollFrame(pointer hwnd, pointer hdc, i32 off)
    {
    UXScrollView* sv = (UXScrollView* ?)(Object*)GetWindowLongPtrA(hwnd, (i32)GWLP_USERDATA);
    if (sv == (UXScrollView*)0)
        {
        return;
        }
    i32 r = sv.nativeCornerRadius();
    i32 rgb = sv.nativeBorderRGB();
    if (r <= (i32)0 && rgb < (i32)0)
        {
        return;
        }
    UXRect f = sv.frame();
    u32 col = rgb >= (i32)0
            ? ((u32)(rgb & (i32)255) << (u32)16) | ((u32)((rgb >> (i32)8) & (i32)255) << (u32)8) | (u32)((rgb >> (i32)16) & (i32)255)
            : GetSysColor((i32)COLOR_WINDOWFRAME);
    pointer rgn = CreateRoundRectRgn(-off, -off, (i32)f.w + (i32)1 - off, (i32)f.h + (i32)1 - off, r * (i32)2, r * (i32)2);
    pointer br = CreateSolidBrush(col);
    FrameRgn(hdc, rgn, br, (i32)1, (i32)1);
    DeleteObject(br);
    DeleteObject(rgn);
    }
// After the bar moves: SetScrollPos repaints the bar straight over the edge, so frame it again.
void w32ScrollReframe(pointer hwnd)
    {
    pointer wdc = GetWindowDC(hwnd);
    w32ScrollFrame(hwnd, wdc, (i32)0);
    ReleaseDC(hwnd, wdc);
    }

// The scroll-child window proc: WS_VSCROLL owns the bar; WM_PAINT draws the peer UXScrollView's
// DOCUMENT subtree offset by the scroll position, into this child's client (its own 0,0).
// The scroller's client, painted into hdc: the document subtree at the scroll offset, then its frame.
// WM_PAINT and WM_PRINTCLIENT (a snapshot printing the window's children) both come here.
void w32ScrollPaint(pointer hwnd, pointer hdc)
    {
    SelectObject(hdc, gW32Font);
    RECT rc;
    GetClientRect(hwnd, (pointer)&rc);
    FillRect(hdc, (pointer)&rc, gW32FaceBrush); // clear the exposed area
    UXScrollView* sv = (UXScrollView* ?)(Object*)GetWindowLongPtrA(hwnd, (i32)GWLP_USERDATA);
    if (sv != (UXScrollView*)0)
        {
        i32 pos = GetScrollPos(hwnd, (i32)SB_VERT);
        UXRect svAbs = sv.absoluteFrame(); // the child's position in the parent window
        pointer was = gW32CurHdc;
        gW32CurHdc = hdc;
        // abs -> child-client, scrolled: a view at (vx,vy) draws at (vx-svAbs.x, vy-svAbs.y-pos).
        gDriver.setDrawOffset((i32)svAbs.x, (i32)svAbs.y + pos);
        gDriver.treeSetUserDraw((pointer)&ux_surface_userdraw, (pointer)sv.owner);
        gDriver.treeDraw((pointer)sv.owner.objects(), sv.nativeDocNode(),
                         (i32)0, (i32)0, (i32)(rc.right - rc.left), (i32)(rc.bottom - rc.top));
        gDriver.setDrawOffset((i32)0, (i32)0);
        gW32CurHdc = was;
        }
    w32ScrollFrame(hwnd, hdc, (i32)1);
    }

// The scroll-child window proc: WS_VSCROLL owns the bar; WM_PAINT draws the peer UXScrollView's
// DOCUMENT subtree offset by the scroll position, into this child's client (its own 0,0).
pointer UXScroll32Proc(pointer hwnd, u32 msg, pointer wp, pointer lp)
    {
    if (msg == (u32)WM_PAINT)
        {
        PAINTSTRUCT ps;
        pointer hdc = BeginPaint(hwnd, (pointer)&ps);
        w32ScrollPaint(hwnd, hdc);
        EndPaint(hwnd, (pointer)&ps);
        return (pointer)0;
        }
    if (msg == (u32)$0318) // WM_PRINTCLIENT
        {
        w32ScrollPaint(hwnd, wp);
        return (pointer)0;
        }
    if (msg == (u32)WM_NCPAINT)
        {
        pointer res = DefWindowProcA(hwnd, msg, wp, lp); // the bar and the square border
        w32ScrollReframe(hwnd);
        return res;
        }
    if (msg == (u32)WM_VSCROLL)
        {
        i32 code = (i32)((u32)wp & (u32)$FFFF);
        i32 pos = GetScrollPos(hwnd, (i32)SB_VERT);
        if (code == (i32)SB_LINEUP)
            {
            pos = pos - (i32)20;
            }
        else if (code == (i32)SB_LINEDOWN)
            {
            pos = pos + (i32)20;
            }
        else if (code == (i32)SB_PAGEUP)
            {
            pos = pos - (i32)100;
            }
        else if (code == (i32)SB_PAGEDOWN)
            {
            pos = pos + (i32)100;
            }
        else if (code == (i32)SB_THUMBPOSITION || code == (i32)SB_THUMBTRACK)
            {
            pos = (i32)(((u32)wp >> (u32)16) & (u32)$FFFF);
            }
        SetScrollPos(hwnd, (i32)SB_VERT, pos, (i32)1); // clamps to the range
        w32ScrollReframe(hwnd);
        InvalidateRect(hwnd, (pointer)0, (i32)1);
        return (pointer)0;
        }
    // A click lands on THIS child, not the canvas, so nextEvent never sees it and the subtree the
    // container paints (a self-drawn list) could not be clicked.  Map it to the parent's client, as it
    // shows on screen, and post it to the parent, where the toolkit's dispatchMouse hit-tests it like
    // any other click; the toolkit adds the scroll position itself (UXWindow.hitScrolled), so a real
    // click and a synthetic one agree.
    // Posted input outranks WM_PAINT, so invalidating now repaints AFTER the click has been handled.
    if (msg == (u32)WM_LBUTTONDOWN)
        {
        UXScrollView* sv = (UXScrollView* ?)(Object*)GetWindowLongPtrA(hwnd, (i32)GWLP_USERDATA);
        pointer par = GetParent(hwnd);
        if (sv != (UXScrollView*)0 && par != (pointer)0)
            {
            u32 lpw = (u32)lp;
            UXRect svAbs = sv.absoluteFrame();
            i32 x = (i32)(i16)lpw + (i32)svAbs.x;
            i32 y = (i32)(i16)(lpw >> (u32)16) + (i32)svAbs.y;
            PostMessageA(par, (u32)WM_LBUTTONDOWN, wp,
                         (pointer)(((u32)y << (u32)16) | ((u32)x & (u32)$FFFF)));
            InvalidateRect(hwnd, (pointer)0, (i32)1);
            }
        return (pointer)0;
        }
    if (msg == (u32)WM_MOUSEWHEEL)
        {
        i32 delta = (i32)(((u32)wp >> (u32)16) & (u32)$FFFF);
        if (delta >= (i32)32768)
            {
            delta = delta - (i32)65536;
            }
        i32 pos = GetScrollPos(hwnd, (i32)SB_VERT) - (delta / (i32)120) * (i32)40;
        SetScrollPos(hwnd, (i32)SB_VERT, pos, (i32)1);
        w32ScrollReframe(hwnd);
        InvalidateRect(hwnd, (pointer)0, (i32)1);
        return (pointer)0;
        }
    return DefWindowProcA(hwnd, msg, wp, lp);
    }

// ── the window proc: the driver ─────────────────────────────────────────────
// WM_PAINT flows backend -> the neutral content callback -> treeDraw -> drawRect.
// ---- the native text view (UXTextView): a RichEdit -------------------------------------------------
// The RichEdit holds UTF-16 with a CR at each paragraph's end; the toolkit's side is UTF-8 with LF, so
// text is converted here, one CR for one LF (the offsets stay in step).  A style is set over a range by
// selecting it; reading the runs back asks for the format of growing ranges, which the RichEdit reports
// as mixed (a bit cleared in the mask) once a range covers two.  The RichEdit's own undo is off, because
// the view keeps one that covers its styles as well (as on GTK and the web).
Array* gW32TextViews;
pointer gW32RichLib;
pointer gW32RichProc; // the RICHEDIT50W class's own proc, which w32RichProc passes everything on to
typedef i32 W32CapsFn(pointer hdc, i32 index);
// The font families runs name, by index (1-63): the driver's textFontName.
Array<String>* gW32Fonts;
String* uxW32FontName(i32 k)
    {
    if (k <= (i32)0 || gW32Fonts == (Array<String>*)0 || k > (i32)gW32Fonts.count())
        {
        return (String*)0;
        }
    return (String* ?)gW32Fonts.get((u32)(k - (i32)1));
    }
// The index of a RichEdit face (UTF-16, 32 units) in the table; 0 when it is none of them.
i32 uxW32FontIndexOf(u16* face)
    {
    if (gW32Fonts == (Array<String>*)0)
        {
        return (i32)0;
        }
    for (u32 i = (u32)0; i < gW32Fonts.count(); i = i + (u32)1)
        {
        String* nm = (String* ?)gW32Fonts.get(i);
        if (nm == (String*)0)
            {
            continue;
            }
        u8* f = nm.cString();
        i32 k = (i32)0;
        while (k < (i32)31 && f[k] != (u8)0 && (u16)f[k] == face[k])
            {
            k = k + (i32)1;
            }
        if ((k == (i32)31 || f[k] == (u8)0) && face[k] == (u16)0)
            {
            return (i32)i + (i32)1;
            }
        }
    return (i32)0;
    }

class W32TextView : Object
    {
    pointer hwnd;
    UXTextView* tv;
    i32 handle;
    i32 node;
    i32 quiet;      // a change the toolkit is making is not reported back to it
    bool userMoved; // the next selection change is the user's (a click, a drag, a moving key)
    i32 defHeight;  // the default font's height, in twips
    u16 defFace[32];
    bool readOnly;  // the user's edits refused (EM_SETREADONLY); the toolkit's own still go in
    i32 lookInk;    // the look: the ink (0x01RRGGBB or 0), the default size (0: the font's), monospace
    i32 lookSize;
    bool lookMono;
    u8* placeholder; // shown, dimmed, while the text is empty (this object's own copy), or 0
    i32 phPaints;    // times the placeholder was painted (for tests)
    i32 pressChar;   // a press in the read-only view: the UTF-16 index of the character under it, or -1
    i32 pressX;
    i32 pressY;

    static W32TextView* of(pointer h)
        {
        if (gW32TextViews == (Array*)0 || h == (pointer)0)
            {
            return (W32TextView*)0;
            }
        for (u32 k = (u32)0; k < gW32TextViews.count(); k = k + (u32)1)
            {
            W32TextView* r = (W32TextView* ?)gW32TextViews.get(k);
            if (r != (W32TextView*)0 && r.hwnd == h)
                {
                return r;
                }
            }
        return (W32TextView*)0;
        }
    static W32TextView* at(i32 handle, i32 node)
        {
        if (gW32TextViews == (Array*)0)
            {
            return (W32TextView*)0;
            }
        for (u32 k = (u32)0; k < gW32TextViews.count(); k = k + (u32)1)
            {
            W32TextView* r = (W32TextView* ?)gW32TextViews.get(k);
            if (r != (W32TextView*)0 && r.handle == handle && r.node == node)
                {
                return r;
                }
            }
        return (W32TextView*)0;
        }
    // The record of a rich edit being destroyed (structNodeGone) goes, and with it its hold on the view.
    static void forget(pointer h)
        {
        if (gW32TextViews == (Array*)0 || h == (pointer)0)
            {
            return;
            }
        for (u32 k = gW32TextViews.count(); k > (u32)0; k = k - (u32)1)
            {
            W32TextView* r = (W32TextView* ?)gW32TextViews.get(k - (u32)1);
            if (r != (W32TextView*)0 && r.hwnd == h)
                {
                gW32TextViews.removeAt(k - (u32)1);
                }
            }
        }
    static W32TextView* make(i32 handle, i32 node, pointer parent, i32 x, i32 y, i32 w, i32 h, UXTextView* tv)
        {
        if (gW32RichLib == (pointer)0)
            {
            gW32RichLib = LoadLibraryA("Msftedit.dll");
            }
        u32 st = (u32)WS_CHILD | (u32)WS_VISIBLE | (u32)WS_VSCROLL | (u32)WS_TABSTOP | (u32)ES_MULTILINE |
                 (u32)ES_AUTOVSCROLL | (u32)ES_WANTRETURN;
        pointer c = w32Create((u32)WS_EX_CLIENTEDGE, (pointer) "RICHEDIT50W", (pointer) "", st, x, y, w, h, parent,
                                    (pointer)(W32_CTRL_ID_BASE + node), gW32Inst, (pointer)0);
        if (c == (pointer)0)
            {
            return (W32TextView*)0;
            }
        W32TextView* r = new W32TextView();
        r.pressChar = (i32)-1;
        r.hwnd = c;
        r.tv = tv;
        r.handle = handle;
        r.node = node;
        r.quiet = (i32)0;
        r.userMoved = false;
        r.lookInk = (i32)0;
        r.lookSize = (i32)0;
        r.lookMono = false;
        pointer prevProc = SetWindowLongPtrA(c, (i32)GWLP_WNDPROC, (pointer)&w32RichProc); // to paint the placeholder
        if (gW32RichProc == (pointer)0)
            {
            gW32RichProc = prevProc;
            }
        SendMessageA(c, (u32)WM_SETFONT, gW32Font, (pointer)1);
        SendMessageA(c, (u32)EM_SETUNDOLIMIT, (pointer)0, (pointer)0);
        SendMessageA(c, (u32)EM_SETEVENTMASK, (pointer)0, (pointer)((u32)ENM_CHANGE | (u32)ENM_SELCHANGE));
        u8 cf[116];
        r.zero(&cf[0], (i32)116);
        ((u32*)&cf[0])[0] = (u32)116;
        SendMessageA(c, (u32)EM_GETCHARFORMAT, (pointer)SCF_DEFAULT, (pointer)&cf[0]);
        r.defHeight = ((i32*)&cf[12])[0];
        u16* face = (u16*)&cf[26];
        for (i32 k = (i32)0; k < (i32)32; k = k + (i32)1)
            {
            r.defFace[k] = face[k];
            }
        if (gW32TextViews == (Array*)0)
            {
            gW32TextViews = new Array();
            }
        // a window's handle and its nodes are reused once it is closed: an entry left from a text view
        // of a closed window at the same handle and node would answer at() in place of this one
        for (u32 k = gW32TextViews.count(); k > (u32)0; k = k - (u32)1)
            {
            W32TextView* old = (W32TextView* ?)gW32TextViews.get(k - (u32)1);
            if (old != (W32TextView*)0 && old.handle == handle && old.node == node)
                {
                gW32TextViews.removeAt(k - (u32)1);
                }
            }
        gW32TextViews.add(r);
        return r;
        }

    // The edge (UX_TV_EDGE_*) the key vk would take the caret over, or 0: up on the first display
    // line, down on the last, left or Backspace at the start, right or Delete at the end, with nothing
    // selected.
    i32 edgeOf(u32 vk)
        {
        i32 cr[2];
        SendMessageA(hwnd, (u32)EM_EXGETSEL, (pointer)0, (pointer)&cr[0]);
        if (cr[0] != cr[1])
            {
            return (i32)0;
            }
        u32 gl[2];
        gl[0] = (u32)10; // GTL_NUMCHARS | GTL_PRECISE
        gl[1] = (u32)1200;
        i32 n = (i32)(i64)SendMessageA(hwnd, (u32)$045F, (pointer)&gl[0], (pointer)0); // EM_GETTEXTLENGTHEX
        i32 at = cr[0];
        if (vk == (u32)$25)
            {
            return at == (i32)0 ? (i32)3 : (i32)0; // VK_LEFT
            }
        if (vk == (u32)$27)
            {
            return at >= n ? (i32)4 : (i32)0; // VK_RIGHT
            }
        if (vk == (u32)$08)
            {
            return at == (i32)0 ? (i32)5 : (i32)0; // VK_BACK
            }
        if (vk == (u32)$2E)
            {
            return at >= n ? (i32)6 : (i32)0; // VK_DELETE
            }
        i32 line = (i32)(i64)SendMessageA(hwnd, (u32)$0436, (pointer)0, (pointer)(i64)at); // EM_EXLINEFROMCHAR
        if (vk == (u32)$26)
            {
            return line == (i32)0 ? (i32)1 : (i32)0; // VK_UP
            }
        if (vk == (u32)$28)
            {
            i32 lines = (i32)(i64)SendMessageA(hwnd, (u32)$00BA, (pointer)0, (pointer)0); // EM_GETLINECOUNT
            return line >= lines - (i32)1 ? (i32)2 : (i32)0; // VK_DOWN
            }
        return (i32)0;
        }

    // Shift with the arrow vk, the selection's moving end at the text's edge (UXTextView's extend edges:
    // 11 up on the first line, 12 down on the last, 13 left at the start, 14 right at the end), or 0.
    i32 extendOf(u32 vk)
        {
        i32 cr[2];
        SendMessageA(hwnd, (u32)EM_EXGETSEL, (pointer)0, (pointer)&cr[0]);
        u32 gl[2];
        gl[0] = (u32)10; // GTL_NUMCHARS | GTL_PRECISE
        gl[1] = (u32)1200;
        i32 n = (i32)(i64)SendMessageA(hwnd, (u32)$045F, (pointer)&gl[0], (pointer)0); // EM_GETTEXTLENGTHEX
        i32 a = cr[0] < cr[1] ? cr[0] : cr[1];
        i32 z = cr[0] < cr[1] ? cr[1] : cr[0];
        if (vk == (u32)$25)
            {
            return a == (i32)0 ? (i32)13 : (i32)0; // VK_LEFT
            }
        if (vk == (u32)$27)
            {
            return z >= n ? (i32)14 : (i32)0; // VK_RIGHT
            }
        if (vk == (u32)$26)
            {
            return (i32)(i64)SendMessageA(hwnd, (u32)$0436, (pointer)0, (pointer)(i64)a) == (i32)0 ? (i32)11 : (i32)0; // VK_UP
            }
        if (vk == (u32)$28)
            {
            i32 lines = (i32)(i64)SendMessageA(hwnd, (u32)$00BA, (pointer)0, (pointer)0); // EM_GETLINECOUNT
            return (i32)(i64)SendMessageA(hwnd, (u32)$0436, (pointer)0, (pointer)(i64)z) >= lines - (i32)1 ? (i32)12 : (i32)0; // VK_DOWN
            }
        return (i32)0;
        }

    void zero(u8* p, i32 n)
        {
        for (i32 k = (i32)0; k < n; k = k + (i32)1)
            {
            p[k] = (u8)0;
            }
        }

    // ---- the text: UTF-16 with CRs, the caller frees it ----
    u16* wide(i32* n)
        {
        u8 gl[8];
        ((u32*)&gl[0])[0] = (u32)10; // GTL_NUMCHARS | GTL_PRECISE
        ((u32*)&gl[0])[1] = (u32)CP_UTF16;
        i32 len = (i32)SendMessageA(hwnd, (u32)EM_GETTEXTLENGTHEX, (pointer)&gl[0], (pointer)0);
        if (len < (i32)0)
            {
            len = (i32)0;
            }
        u16* buf = (u16*)malloc((u32)(len + (i32)1) * (u32)2);
        u8 gt[32];
        self.zero(&gt[0], (i32)32);
        ((u32*)&gt[0])[0] = (u32)(len + (i32)1) * (u32)2;
        ((u32*)&gt[0])[2] = (u32)CP_UTF16;
        i32 got = (i32)SendMessageA(hwnd, (u32)EM_GETTEXTEX, (pointer)&gt[0], (pointer)buf);
        if (got < (i32)0 || got > len)
            {
            got = (i32)0;
            }
        buf[got] = (u16)0;
        n[0] = got;
        return buf;
        }
    // UTF-16 (CR) to UTF-8 (LF); the caller frees it
    static u8* utf8Of(u16* w, i32 n, i32* nb)
        {
        for (i32 k = (i32)0; k < n; k = k + (i32)1)
            {
            if (w[k] == (u16)13)
                {
                w[k] = (u16)10;
                }
            }
        i32 len = WideCharToMultiByte((u32)CP_UTF8, (u32)0, (pointer)w, n, (pointer)0, (i32)0, (pointer)0, (pointer)0);
        u8* out = (u8*)malloc((u32)len + (u32)1);
        WideCharToMultiByte((u32)CP_UTF8, (u32)0, (pointer)w, n, (pointer)out, len, (pointer)0, (pointer)0);
        out[len] = (u8)0;
        nb[0] = len;
        return out;
        }
    // UTF-8 (LF) to UTF-16 (CR); the caller frees it
    static u16* wideOf(u8* t, i32 nb, i32* n)
        {
        i32 len = nb > (i32)0 ? MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)t, nb, (pointer)0, (i32)0) : (i32)0;
        u16* out = (u16*)malloc((u32)(len + (i32)1) * (u32)2);
        if (len > (i32)0)
            {
            MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)t, nb, (pointer)out, len);
            }
        for (i32 k = (i32)0; k < len; k = k + (i32)1)
            {
            if (out[k] == (u16)10)
                {
                out[k] = (u16)13;
                }
            }
        out[len] = (u16)0;
        n[0] = len;
        return out;
        }
    // a byte offset into UTF-8 t as a UTF-16 index (backed off to a character's start)
    static i32 u16At(u8* t, i32 nb, i32 bytes)
        {
        i32 b = bytes > nb ? nb : bytes;
        if (b <= (i32)0)
            {
            return (i32)0;
            }
        while (b > (i32)0 && b < nb && (t[b] & (u8)$C0) == (u8)$80)
            {
            b = b - (i32)1;
            }
        return MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)t, b, (pointer)0, (i32)0);
        }
    // a UTF-16 index into w as a byte offset (an index inside a surrogate pair counts its start)
    static i32 u8At(u16* w, i32 n, i32 i)
        {
        i32 k = i > n ? n : i;
        if (k <= (i32)0)
            {
            return (i32)0;
            }
        if (k < n && w[k] >= (u16)$DC00 && w[k] < (u16)$E000)
            {
            k = k - (i32)1;
            }
        return WideCharToMultiByte((u32)CP_UTF8, (u32)0, (pointer)w, k, (pointer)0, (i32)0, (pointer)0, (pointer)0);
        }

    // ---- the selection and the styles, in UTF-16 indices ----
    void select(i32 a, i32 b)
        {
        i32 cr[2];
        cr[0] = a;
        cr[1] = b;
        SendMessageA(hwnd, (u32)EM_EXSETSEL, (pointer)0, (pointer)&cr[0]);
        }
    void selection(i32* a, i32* b)
        {
        i32 cr[2];
        cr[0] = (i32)0;
        cr[1] = (i32)0;
        SendMessageA(hwnd, (u32)EM_EXGETSEL, (pointer)0, (pointer)&cr[0]);
        a[0] = cr[0];
        b[0] = cr[1];
        }
    // the selection's character style
    void setFormat(i32 flags, i32 colour, i32 size)
        {
        u8 cf[116];
        self.zero(&cf[0], (i32)116);
        ((u32*)&cf[0])[0] = (u32)116;
        ((u32*)&cf[0])[1] = (u32)CFM_BOLD | (u32)CFM_ITALIC | (u32)CFM_UNDERLINE | (u32)CFM_STRIKEOUT | (u32)CFM_COLOR | (u32)CFM_SIZE | (u32)CFM_FACE |
                            (u32)CFM_BACKCOLOR;
        u32 fx = (u32)(flags & (i32)7); // CFE_BOLD 1, CFE_ITALIC 2, CFE_UNDERLINE 4: the same bits
        // the size word: the size in bits 0-7, the highlight above (0xRRGGBB, 0 none, 1 black)
        i32 hi = (size >> (i32)8) & (i32)$FFFFFF;
        size = size & (i32)255;
        if (hi != (i32)0)
            {
            i32 hr = hi == (i32)1 ? (i32)0 : hi;
            ((u32*)&cf[0])[24] = (u32)(((hr >> (i32)16) & (i32)255) | (hr & (i32)$FF00) | ((hr & (i32)255) << (i32)16)); // crBackColor
            }
        else
            {
            fx = fx | (u32)CFE_AUTOBACKCOLOR;
            }
        if ((flags & (i32)64) != (i32)0)
            {
            fx = fx | (u32)CFE_STRIKEOUT;
            }
        i32 shown = (colour & (i32)$1000000) != (i32)0 ? colour : lookInk;
        if ((shown & (i32)$1000000) != (i32)0)
            {
            i32 rgb = shown & (i32)$FFFFFF;
            ((u32*)&cf[0])[5] = (u32)(((rgb >> (i32)16) & (i32)255) | (rgb & (i32)$FF00) | ((rgb & (i32)255) << (i32)16));
            }
        else
            {
            fx = fx | (u32)CFE_AUTOCOLOR;
            }
        ((u32*)&cf[0])[2] = fx;
        ((i32*)&cf[0])[3] = size > (i32)0 ? size * (i32)15 : self.defaultHeight(); // a pixel is 15 twips at 96 dpi
        u16* face = (u16*)&cf[26];
        if ((flags & (i32)8) != (i32)0 || lookMono)
            {
            u8* mono = (u8*)"Consolas";
            for (i32 k = (i32)0; k < (i32)9; k = k + (i32)1)
                {
                face[k] = (u16)mono[k];
                }
            }
        else if (uxW32FontName((flags >> (i32)17) & (i32)63) != (String*)0)
            {
            // the run's font family (bits 17-22: its index in the font table)
            u8* fn = uxW32FontName((flags >> (i32)17) & (i32)63).cString();
            i32 k = (i32)0;
            while (k < (i32)31 && fn[k] != (u8)0)
                {
                face[k] = (u16)fn[k];
                k = k + (i32)1;
                }
            face[k] = (u16)0;
            }
        else
            {
            for (i32 k = (i32)0; k < (i32)32; k = k + (i32)1)
                {
                face[k] = defFace[k];
                }
            }
        SendMessageA(hwnd, (u32)EM_SETCHARFORMAT, (pointer)SCF_SELECTION, (pointer)&cf[0]);
        }
    // the alignment of the paragraphs the selection touches (UX_ALIGN_*)
    void setAlignment(i32 al)
        {
        u8 pf[188];
        self.zero(&pf[0], (i32)188);
        ((u32*)&pf[0])[0] = (u32)188;
        ((u32*)&pf[0])[1] = (u32)PFM_ALIGNMENT;
        ((u16*)&pf[24])[0] = (u16)(al == (i32)1 ? (i32)2 : (al == (i32)2 ? (i32)3 : (al == (i32)3 ? (i32)4 : (i32)1)));
        SendMessageA(hwnd, (u32)EM_SETPARAFORMAT, (pointer)0, (pointer)&pf[0]);
        }
    // A paragraph's quote level (bits 8-10 of a run's flags) and list bit (2048): an indent of 24 pixels a
    // level, and a list item's later lines hanging 18 past its marker (a pixel is 15 twips at 96 dpi).
    // The heading level (bits 12-13) and indent steps (bits 14-16) go in the paragraph's style word
    // (sStyle, $100 | heading | indent << 2) as well: the indent adds to the quote's.
    void setParagraph(i32 flags)
        {
        i32 q = (flags >> (i32)8) & (i32)7;
        i32 hd = (flags >> (i32)12) & (i32)3;
        i32 ind = (flags >> (i32)14) & (i32)7;
        bool list = (flags & (i32)2048) != (i32)0;
        u8 pf[188];
        self.zero(&pf[0], (i32)188);
        ((u32*)&pf[0])[0] = (u32)188;
        ((u32*)&pf[0])[1] = (u32)PFM_STARTINDENT | (u32)PFM_OFFSET | (u32)PFM_STYLE;
        ((i16*)&pf[168])[0] = (i32)((i32)$100 | hd | (ind << (i32)2)); // sStyle
        ((i32*)&pf[0])[3] = (q + ind) * (i32)24 * (i32)15; // dxStartIndent
        ((i32*)&pf[0])[5] = list ? (i32)18 * (i32)15 : (i32)0; // dxOffset: the later lines' extra indent
        SendMessageA(hwnd, (u32)EM_SETPARAFORMAT, (pointer)0, (pointer)&pf[0]);
        }
    // ...and read back, as those run flags.
    i32 paragraphAt(i32 a)
        {
        self.select(a, a);
        u8 pf[188];
        self.zero(&pf[0], (i32)188);
        ((u32*)&pf[0])[0] = (u32)188;
        SendMessageA(hwnd, (u32)EM_GETPARAFORMAT, (pointer)0, (pointer)&pf[0]);
        i32 start = ((i32*)&pf[0])[3];
        i32 off = ((i32*)&pf[0])[5];
        i32 st = (i32)((i16*)&pf[168])[0] & (i32)$FFFF;
        i32 hd = (st & (i32)$FF00) == (i32)$100 ? st & (i32)3 : (i32)0;
        i32 ind = (st & (i32)$FF00) == (i32)$100 ? (st >> (i32)2) & (i32)7 : (i32)0;
        i32 q = (start + (i32)180) / ((i32)24 * (i32)15) - ind;
        q = q < (i32)0 ? (i32)0 : (q > (i32)7 ? (i32)7 : q);
        return (q << (i32)8) | (off > (i32)0 ? (i32)2048 : (i32)0) | (hd << (i32)12) | (ind << (i32)14);
        }
    // the style of [a, b): flags, colour and size, and whether it is the same all through
    bool formatOf(i32 a, i32 b, i32* flags, i32* colour, i32* size)
        {
        self.select(a, b);
        u8 cf[116];
        self.zero(&cf[0], (i32)116);
        ((u32*)&cf[0])[0] = (u32)116;
        SendMessageA(hwnd, (u32)EM_GETCHARFORMAT, (pointer)SCF_SELECTION, (pointer)&cf[0]);
        u32 mask = ((u32*)&cf[0])[1]; // a bit is clear where the range is mixed
        u32 need = (u32)CFM_BOLD | (u32)CFM_ITALIC | (u32)CFM_UNDERLINE | (u32)CFM_STRIKEOUT | (u32)CFM_COLOR | (u32)CFM_SIZE | (u32)CFM_FACE |
                   (u32)CFM_BACKCOLOR;
        u32 fx = ((u32*)&cf[0])[2];
        i32 f = (i32)(fx & (u32)7);
        if ((fx & (u32)CFE_STRIKEOUT) != (u32)0)
            {
            f = f | (i32)64;
            }
        u16* face = (u16*)&cf[26];
        if (face[0] == (u16)'C' && face[1] == (u16)'o' && face[2] == (u16)'n' && face[3] == (u16)'s' && !lookMono)
            {
            f = f | (i32)8;
            }
        else
            {
            f = f | (uxW32FontIndexOf(face) << (i32)17); // a family from the font table
            }
        i32 c = (i32)0;
        if ((fx & (u32)CFE_AUTOCOLOR) == (u32)0)
            {
            i32 bgr = (i32)((u32*)&cf[0])[5];
            c = (i32)$1000000 | ((bgr & (i32)255) << (i32)16) | (bgr & (i32)$FF00) | ((bgr >> (i32)16) & (i32)255);
            if (c == lookInk)
                {
                c = (i32)0; // the view's ink: no colour of its own
                }
            }
        i32 yh = ((i32*)&cf[0])[3];
        i32 z = (yh == self.defaultHeight()) ? (i32)0 : (yh + (i32)7) / (i32)15;
        if ((fx & (u32)CFE_AUTOBACKCOLOR) == (u32)0)
            {
            i32 bb = (i32)((u32*)&cf[0])[24];
            i32 hv = ((bb & (i32)255) << (i32)16) | (bb & (i32)$FF00) | ((bb >> (i32)16) & (i32)255);
            z = z | ((hv != (i32)0 ? hv : (i32)1) << (i32)8);
            }
        flags[0] = f;
        colour[0] = c;
        size[0] = z;
        return (mask & need) == need;
        }
    // the height of text with no size of its own, in twips
    i32 defaultHeight(void)
        {
        return lookSize > (i32)0 ? lookSize * (i32)15 : defHeight;
        }
    // The look: the background, and the ink, size and face of text with no style of its own.  A
    // RichEdit has no caret or selection colour of its own to set: those stay the system's.
    void setLook(i32 bg, i32 ink, i32 size, bool mono)
        {
        lookInk = ink;
        lookSize = size;
        lookMono = mono;
        if ((bg & (i32)$1000000) != (i32)0)
            {
            i32 rgb = bg & (i32)$FFFFFF;
            u32 bgr = (u32)(((rgb >> (i32)16) & (i32)255) | (rgb & (i32)$FF00) | ((rgb & (i32)255) << (i32)16));
            SendMessageA(hwnd, (u32)$0443, (pointer)0, (pointer)bgr); // EM_SETBKGNDCOLOR
            }
        else
            {
            SendMessageA(hwnd, (u32)$0443, (pointer)1, (pointer)0); // the system's
            }
        }

    i32 alignmentAt(i32 a)
        {
        self.select(a, a);
        u8 pf[188];
        self.zero(&pf[0], (i32)188);
        ((u32*)&pf[0])[0] = (u32)188;
        SendMessageA(hwnd, (u32)EM_GETPARAFORMAT, (pointer)0, (pointer)&pf[0]);
        i32 wa = (i32)((u16*)&pf[24])[0];
        return wa == (i32)2 ? (i32)1 : (wa == (i32)3 ? (i32)2 : (wa == (i32)4 ? (i32)3 : (i32)0));
        }
    // runs over UTF-8 t applied to the UTF-16 range starting at base (runs are relative to t)
    void applyRuns(u8* t, i32 nb, i32 base, i32* runs, i32 nruns)
        {
        for (i32 k = (i32)0; k < nruns; k = k + (i32)1)
            {
            i32 o = k * (i32)5;
            i32 a = base + W32TextView.u16At(t, nb, runs[o]);
            i32 b = base + W32TextView.u16At(t, nb, runs[o] + runs[o + (i32)1]);
            self.select(a, b);
            self.setFormat(runs[o + (i32)2], runs[o + (i32)3], runs[o + (i32)4]);
            i32 al = (runs[o + (i32)2] >> (i32)4) & (i32)3;
            if (al != (i32)0)
                {
                self.setAlignment(al);
                }
            self.setParagraph(runs[o + (i32)2]); // its indent, 0 when it has none
            }
        }

    // ---- the seam ----
    // Read-only: the RichEdit refuses the user's typing and pasting, and still selects and copies.
    // The placeholder ("" or nil: none); repainted at once.
    void setPlaceholder(u8* s)
        {
        u8* old = placeholder;
        placeholder = s != (u8*)0 && s[0] != (u8)0 ? UXStr.dup(s) : (u8*)0;
        if (old != (u8*)0)
            {
            free((pointer)old);
            }
        InvalidateRect(hwnd, (pointer)0, (i32)1);
        }
    // After the RichEdit has painted: the placeholder, grey, at its formatting rectangle, while the text
    // is empty.
    void paintPlaceholder(void)
        {
        if (placeholder == (u8*)0 || GetWindowTextLengthW(hwnd) != (i32)0)
            {
            return;
            }
        pointer dc = GetDC(hwnd);
        RECT fr;
        SendMessageA(hwnd, (u32)$00B2, (pointer)0, (pointer)&fr); // EM_GETRECT
        pointer oldFont = SelectObject(dc, gW32Font);
        SetBkMode(dc, (i32)1); // TRANSPARENT
        SetTextColor(dc, (u32)$8E8E8E);
        w32DrawText(dc, fr.left, fr.top, placeholder);
        SelectObject(dc, oldFont);
        ReleaseDC(hwnd, dc);
        phPaints = phPaints + (i32)1;
        }
    // Embedded in a document: no client edge and no scroll bar, so the block reads as part of the page;
    // the document sizes it to its text, so it never scrolls inside itself.
    void setEmbedded(bool on)
        {
        u32 st = (u32)(u64)GetWindowLongPtrA(hwnd, (i32)GWL_STYLE);
        u32 ex = (u32)(u64)GetWindowLongPtrA(hwnd, (i32)GWL_EXSTYLE);
        st = on ? (st & ~(u32)WS_VSCROLL) : (st | (u32)WS_VSCROLL);
        ex = on ? (ex & ~(u32)WS_EX_CLIENTEDGE) : (ex | (u32)WS_EX_CLIENTEDGE);
        SetWindowLongPtrA(hwnd, (i32)GWL_STYLE, (pointer)(u64)st);
        SetWindowLongPtrA(hwnd, (i32)GWL_EXSTYLE, (pointer)(u64)ex);
        SetWindowPos(hwnd, (pointer)0, (i32)0, (i32)0, (i32)0, (i32)0,
                     (u32)SWP_NOMOVE | (u32)SWP_NOSIZE | (u32)SWP_NOZORDER | (u32)SWP_NOACTIVATE | (u32)SWP_FRAMECHANGED);
        // a text block in a document leaves dropped files to the document: RichEdit tells its parent
        // (EN_DROPFILES) instead of taking them, and the parent hands them to the toolkit's drop
        u32 mask = (u32)(u64)SendMessageA(hwnd, (u32)EM_GETEVENTMASK, (pointer)0, (pointer)0);
        mask = on ? (mask | (u32)ENM_DROPFILES) : (mask & ~(u32)ENM_DROPFILES);
        SendMessageA(hwnd, (u32)EM_SETEVENTMASK, (pointer)0, (pointer)(u64)mask);
        DragAcceptFiles(hwnd, on ? (i32)1 : (i32)0);
        }
    // Misspellings marked as the user types (bit 0), where RichEdit checks spelling (Windows 8 on): its
    // red underlines, with suggestions on its context menu.  RichEdit checks no grammar.
    void setSpelling(i32 flags)
        {
        i32 lo = (i32)(i64)SendMessageA(hwnd, (u32)EM_GETLANGOPTIONS, (pointer)0, (pointer)0);
        if ((flags & (i32)1) != (i32)0)
            {
            SendMessageA(hwnd, (u32)EM_SETEDITSTYLE, (pointer)(i64)SES_USECTF, (pointer)(i64)SES_USECTF);
            lo = lo | (i32)IMF_SPELLCHECKING;
            }
        else
            {
            lo = lo & ~(i32)IMF_SPELLCHECKING;
            }
        SendMessageA(hwnd, (u32)EM_SETLANGOPTIONS, (pointer)0, (pointer)(i64)lo);
        }
    i32 spelling(void)
        {
        i32 lo = (i32)(i64)SendMessageA(hwnd, (u32)EM_GETLANGOPTIONS, (pointer)0, (pointer)0);
        return (lo & (i32)IMF_SPELLCHECKING) != (i32)0 ? (i32)1 : (i32)0;
        }
    void setReadOnly(bool on)
        {
        readOnly = on;
        SendMessageA(hwnd, (u32)EM_SETREADONLY, (pointer)(i64)(on ? (i32)1 : (i32)0), (pointer)0);
        }
    // the toolkit's own change goes in while read-only: the flag off around it
    void ownChange(bool begin)
        {
        if (readOnly)
            {
            SendMessageA(hwnd, (u32)EM_SETREADONLY, (pointer)(i64)(begin ? (i32)0 : (i32)1), (pointer)0);
            }
        }
    // The height the window needs to show all its text at width w (its own width when w is 0): the text's
    // (EM_FORMATRANGE, measured without drawing, to the bottom of the last line) plus what the window
    // takes round its formatting rectangle (border and margins).  The window takes that width first (the
    // frame the toolkit is about to give it), so the measurement and the fallback both lay out at it.
    i32 contentHeight(i32 w)
        {
        RECT cw;
        GetWindowRect(hwnd, (pointer)&cw);
        if (w > (i32)0 && w != cw.right - cw.left)
            {
            SetWindowPos(hwnd, (pointer)0, (i32)0, (i32)0, w, cw.bottom - cw.top, (u32)$0016); // NOMOVE, NOZORDER, NOACTIVATE
            }
        RECT cr;
        GetClientRect(hwnd, (pointer)&cr);
        RECT wr;
        GetWindowRect(hwnd, (pointer)&wr);
        RECT fr;
        SendMessageA(hwnd, (u32)$00B2, (pointer)0, (pointer)&fr); // EM_GETRECT: the formatting rectangle
        pointer dc = GetDC(hwnd);
        W32CapsFn* caps = (W32CapsFn*)GetProcAddress(LoadLibraryA("gdi32.dll"), (u8*)"GetDeviceCaps");
        i32 dpi = caps != (W32CapsFn*)0 ? caps(dc, (i32)90) : (i32)96; // LOGPIXELSY
        if (dpi <= (i32)0)
            {
            dpi = (i32)96;
            }
        u8 fmt[56]; // FORMATRANGE, 64-bit layout: hdc, hdcTarget, rc, rcPage, chrg
        for (i32 i = (i32)0; i < (i32)56; i = i + (i32)1)
            {
            fmt[i] = (u8)0;
            }
        *(pointer*)&fmt[0] = dc;
        *(pointer*)&fmt[8] = dc;
        i32 wTw = (fr.right - fr.left) * (i32)1440 / dpi; // twips
        *(i32*)&fmt[16] = (i32)0;
        *(i32*)&fmt[20] = (i32)0;
        *(i32*)&fmt[24] = wTw;
        *(i32*)&fmt[28] = (i32)$3FFFFFFF; // bottomless
        *(i32*)&fmt[40] = wTw;
        *(i32*)&fmt[44] = (i32)$3FFFFFFF;
        *(i32*)&fmt[48] = (i32)0;  // chrg: all of it
        *(i32*)&fmt[52] = (i32)-1;
        SendMessageA(hwnd, (u32)$0439, (pointer)0, (pointer)&fmt[0]); // EM_FORMATRANGE, measuring only
        i32 textTw = *(i32*)&fmt[28];
        SendMessageA(hwnd, (u32)$0439, (pointer)0, (pointer)0);       // free the RichEdit's cache
        ReleaseDC(hwnd, dc);
        i32 text = (textTw * dpi + (i32)1439) / (i32)1440;
        if (textTw <= (i32)0 || textTw >= (i32)$3FFFFFFF)
            {
            // no measurement (Wine's RichEdit does not measure a range): from the characters' places, the
            // first line's top to the last line's, and a line more
            i32 n = (i32)SendMessageA(hwnd, (u32)$000E, (pointer)0, (pointer)0); // WM_GETTEXTLENGTH
            POINT p0;
            POINT pn;
            SendMessageA(hwnd, (u32)$00D6, (pointer)&p0, (pointer)(i64)0); // EM_POSFROMCHAR
            SendMessageA(hwnd, (u32)$00D6, (pointer)&pn, (pointer)(i64)n);
            i32 lines = (i32)SendMessageA(hwnd, (u32)$00BA, (pointer)0, (pointer)0); // EM_GETLINECOUNT
            i32 lineH = lines > (i32)1 && pn.y > p0.y ? (pn.y - p0.y) / (lines - (i32)1) : (defHeight * dpi * (i32)5 / (i32)4 + (i32)1439) / (i32)1440;
            if (lineH <= (i32)0)
                {
                lineH = (i32)16;
                }
            text = pn.y - p0.y + lineH;
            }
        i32 around = (wr.bottom - wr.top) - (fr.bottom - fr.top);
        return text + around;
        }
    void setAll(u8* text, i32 nb, i32* runs, i32 nruns)
        {
        quiet = quiet + (i32)1;
        self.ownChange(true);
        SendMessageA(hwnd, (u32)WM_SETREDRAW, (pointer)0, (pointer)0);
        i32 n = (i32)0;
        u16* w = W32TextView.wideOf(text, nb, &n);
        u8 st[8];
        ((u32*)&st[0])[0] = (u32)0; // ST_DEFAULT: the whole content
        ((u32*)&st[0])[1] = (u32)CP_UTF16;
        SendMessageA(hwnd, (u32)EM_SETTEXTEX, (pointer)&st[0], (pointer)w);
        free((pointer)w);
        self.select((i32)0, (i32)-1);
        self.setFormat((i32)0, (i32)0, (i32)0);
        self.setAlignment((i32)0);
        self.applyRuns(text, nb, (i32)0, runs, nruns);
        self.select((i32)0, (i32)0);
        SendMessageA(hwnd, (u32)WM_SETREDRAW, (pointer)1, (pointer)0);
        InvalidateRect(hwnd, (pointer)0, (i32)1);
        self.ownChange(false);
        quiet = quiet - (i32)1;
        }
    void replace(i32 start, i32 len, u8* text, i32 nb, i32* runs, i32 nruns, i32 attrsOnly)
        {
        quiet = quiet + (i32)1;
        self.ownChange(true);
        SendMessageA(hwnd, (u32)WM_SETREDRAW, (pointer)0, (pointer)0);
        i32 s0 = (i32)0;
        i32 s1 = (i32)0;
        self.selection(&s0, &s1);
        i32 n = (i32)0;
        u16* w = self.wide(&n);
        i32 cb = (i32)0;
        u8* cur = W32TextView.utf8Of(w, n, &cb);
        i32 a = W32TextView.u16At(cur, cb, start);
        i32 b = W32TextView.u16At(cur, cb, start + len);
        free((pointer)w);
        free((pointer)cur);
        self.select(a, b);
        if (attrsOnly == (i32)0)
            {
            i32 pn = (i32)0;
            u16* pw = W32TextView.wideOf(text, nb, &pn);
            u8 st[8];
            ((u32*)&st[0])[0] = (u32)ST_SELECTION;
            ((u32*)&st[0])[1] = (u32)CP_UTF16;
            SendMessageA(hwnd, (u32)EM_SETTEXTEX, (pointer)&st[0], (pointer)pw);
            free((pointer)pw);
            }
        self.applyRuns(text, nb, a, runs, nruns);
        self.select(s0, s1);
        SendMessageA(hwnd, (u32)WM_SETREDRAW, (pointer)1, (pointer)0);
        InvalidateRect(hwnd, (pointer)0, (i32)1);
        self.ownChange(false);
        quiet = quiet - (i32)1;
        }
    // the content's UTF-8 and its runs, merged; with runs 0 only counts.  Returns the run count.
    i32 walk(u8* buf, i32 cap, i32* runs, i32 maxRuns, i32* nbytes)
        {
        quiet = quiet + (i32)1;
        SendMessageA(hwnd, (u32)WM_SETREDRAW, (pointer)0, (pointer)0);
        i32 s0 = (i32)0;
        i32 s1 = (i32)0;
        self.selection(&s0, &s1);
        i32 n = (i32)0;
        u16* w = self.wide(&n);
        u16* w2 = (u16*)malloc((u32)(n + (i32)1) * (u32)2);
        for (i32 k = (i32)0; k <= n; k = k + (i32)1)
            {
            w2[k] = w[k];
            }
        i32 tb = (i32)0;
        u8* t = W32TextView.utf8Of(w2, n, &tb); // w2 now has LFs; w keeps the CRs for offsets
        if (buf != (u8*)0)
            {
            i32 m = tb < cap - (i32)1 ? tb : cap - (i32)1;
            for (i32 k = (i32)0; k < m; k = k + (i32)1)
                {
                buf[k] = t[k];
                }
            buf[m] = (u8)0;
            }
        i32 count = (i32)0;
        i32 pf = (i32)-1;
        i32 pc = (i32)0;
        i32 pz = (i32)0;
        i32 ps = (i32)0;
        while (ps < n)
            {
            // one paragraph: [ps, pe), its CR included
            i32 pe = ps;
            while (pe < n && w[pe] != (u16)13)
                {
                pe = pe + (i32)1;
                }
            if (pe < n)
                {
                pe = pe + (i32)1;
                }
            i32 al = self.alignmentAt(ps);
            i32 para = self.paragraphAt(ps);
            i32 i = ps;
            while (i < pe)
                {
                // the run from i: the longest uniform [i, lo), found by doubling then halving.
                // A single character is always uniform.
                i32 f = (i32)0;
                i32 c = (i32)0;
                i32 z = (i32)0;
                i32 lo = i + (i32)1;
                i32 hi = (i32)-1; // the shortest end known to be mixed
                i32 step = (i32)2;
                while (hi < (i32)0 && lo < pe)
                    {
                    i32 e = i + step > pe ? pe : i + step;
                    if (self.formatOf(i, e, &f, &c, &z))
                        {
                        lo = e;
                        step = step * (i32)2;
                        }
                    else
                        {
                        hi = e;
                        }
                    }
                while (hi > (i32)0 && hi - lo > (i32)1)
                    {
                    i32 mid = (lo + hi) / (i32)2;
                    if (self.formatOf(i, mid, &f, &c, &z))
                        {
                        lo = mid;
                        }
                    else
                        {
                        hi = mid;
                        }
                    }
                self.formatOf(i, i + (i32)1, &f, &c, &z);
                f = f | (al << (i32)4) | para;
                i32 b0 = W32TextView.u8At(w, n, i);
                i32 b1 = W32TextView.u8At(w, n, lo);
                if (count > (i32)0 && f == pf && c == pc && z == pz)
                    {
                    if (runs != (i32*)0 && count - (i32)1 < maxRuns)
                        {
                        runs[(count - (i32)1) * (i32)5 + (i32)1] = b1 - runs[(count - (i32)1) * (i32)5];
                        }
                    }
                else
                    {
                    if (runs != (i32*)0 && count < maxRuns)
                        {
                        i32 o = count * (i32)5;
                        runs[o] = b0;
                        runs[o + (i32)1] = b1 - b0;
                        runs[o + (i32)2] = f;
                        runs[o + (i32)3] = c;
                        runs[o + (i32)4] = z;
                        }
                    count = count + (i32)1;
                    pf = f;
                    pc = c;
                    pz = z;
                    }
                i = lo;
                }
            ps = pe;
            }
        free((pointer)w);
        free((pointer)w2);
        free((pointer)t);
        self.select(s0, s1);
        SendMessageA(hwnd, (u32)WM_SETREDRAW, (pointer)1, (pointer)0);
        quiet = quiet - (i32)1;
        if (nbytes != (i32*)0)
            {
            nbytes[0] = tb;
            }
        return count;
        }
    // The byte offset a caret takes at point (x, y) of the RichEdit (UXTextView.indexAtPoint).
    i32 indexAtBytes(i32 x, i32 y)
        {
        POINT p;
        p.x = x;
        p.y = y;
        i32 ci = (i32)SendMessageA(hwnd, (u32)$00D7, (pointer)0, (pointer)&p); // EM_CHARFROMPOS (POINTL*)
        if (ci < (i32)0)
            {
            return (i32)-1;
            }
        i32 n = (i32)0;
        u16* w = self.wide(&n);
        i32 b = W32TextView.u8At(w, n, ci > n ? n : ci);
        free((pointer)w);
        return b;
        }
    // The UTF-16 index of the character whose box holds (x, y) of the RichEdit, or -1 off the text
    // (EM_CHARFROMPOS answers the nearest character, past a line's end too).
    i32 charUnder(i32 x, i32 y)
        {
        POINT p;
        p.x = x;
        p.y = y;
        i32 ci = (i32)SendMessageA(hwnd, (u32)$00D7, (pointer)0, (pointer)&p); // EM_CHARFROMPOS (POINTL*)
        i32 total = (i32)SendMessageA(hwnd, (u32)$000E, (pointer)0, (pointer)0); // WM_GETTEXTLENGTH
        if (ci < (i32)0 || ci >= total)
            {
            return (i32)-1;
            }
        POINT a;
        a.x = (i32)0;
        a.y = (i32)0;
        SendMessageA(hwnd, (u32)$00D6, (pointer)&a, (pointer)(i64)ci); // EM_POSFROMCHAR
        POINT b;
        b.x = (i32)0;
        b.y = (i32)0;
        SendMessageA(hwnd, (u32)$00D6, (pointer)&b, (pointer)(i64)(ci + (i32)1));
        i32 lh = defHeight > (i32)0 ? defHeight / (i32)15 + (i32)4 : (i32)18; // twips at 96 dpi, and leading
        if (b.y != a.y || x < a.x || x >= b.x || y < a.y || y >= a.y + lh)
            {
            return (i32)-1;
            }
        return ci;
        }
    // The press was let go (WM_LBUTTONUP at x, y): with no drag and nothing selected, a click at the
    // character under the press, told to the toolkit's view (a link there goes to its delegate).
    void released(i32 x, i32 y)
        {
        i32 ci = pressChar;
        pressChar = (i32)-1;
        i32 dx = x - pressX;
        i32 dy = y - pressY;
        if (ci < (i32)0 || !readOnly || tv == (UXTextView*)0 || dx > (i32)3 || -dx > (i32)3 || dy > (i32)3 || -dy > (i32)3)
            {
            return;
            }
        i32 a = (i32)0;
        i32 b = (i32)0;
        self.selection(&a, &b);
        if (a != b)
            {
            return;
            }
        i32 n = (i32)0;
        u16* w = self.wide(&n);
        i32 byte = W32TextView.u8At(w, n, ci);
        free((pointer)w);
        tv.nativeClicked(byte);
        if (gApp != (UXApplication*)0)
            {
            gApp.displayIfNeeded();
            }
        }
    // Where a caret at byte offset index is drawn: its top-left and height in the RichEdit
    // (UXTextView.caretRectAt).  The height is the line's: the next line's top less this one's, or the
    // font's where there is no next line.
    bool caretRectBytes(i32 index, i32* x, i32* y, i32* h)
        {
        i32 n = (i32)0;
        u16* w = self.wide(&n);
        i32 tb = (i32)0;
        u8* t = W32TextView.utf8Of(w, n, &tb);
        i32 ci = W32TextView.u16At(t, tb, index);
        free((pointer)w);
        free((pointer)t);
        POINT p;
        p.x = (i32)0;
        p.y = (i32)0;
        SendMessageA(hwnd, (u32)$00D6, (pointer)&p, (pointer)(i64)ci); // EM_POSFROMCHAR
        x[0] = p.x;
        y[0] = p.y;
        i32 line = (i32)SendMessageA(hwnd, (u32)$00C9, (pointer)(i64)ci, (pointer)0);        // EM_LINEFROMCHAR
        i32 next = (i32)SendMessageA(hwnd, (u32)$00BB, (pointer)(i64)(line + (i32)1), (pointer)0); // EM_LINEINDEX
        i32 lh = (i32)0;
        if (next > ci)
            {
            POINT q;
            q.x = (i32)0;
            q.y = (i32)0;
            SendMessageA(hwnd, (u32)$00D6, (pointer)&q, (pointer)(i64)next);
            lh = q.y - p.y;
            }
        if (lh <= (i32)0 || lh > (i32)200)
            {
            lh = (i32)18; // the default face's line at 96 dpi
            }
        h[0] = lh;
        return true;
        }
    void selectionBytes(i32* start, i32* len)
        {
        i32 a = (i32)0;
        i32 b = (i32)0;
        self.selection(&a, &b);
        i32 n = (i32)0;
        u16* w = self.wide(&n);
        i32 x = W32TextView.u8At(w, n, a);
        i32 y = W32TextView.u8At(w, n, b);
        free((pointer)w);
        start[0] = x < y ? x : y;
        len[0] = x < y ? y - x : x - y;
        }
    void setSelectionBytes(i32 start, i32 len)
        {
        i32 n = (i32)0;
        u16* w = self.wide(&n);
        i32 tb = (i32)0;
        u8* t = W32TextView.utf8Of(w, n, &tb);
        i32 a = W32TextView.u16At(t, tb, start);
        i32 b = W32TextView.u16At(t, tb, start + len);
        free((pointer)w);
        free((pointer)t);
        quiet = quiet + (i32)1;
        self.select(a, b);
        SendMessageA(hwnd, (u32)EM_SCROLLCARET, (pointer)0, (pointer)0);
        quiet = quiet - (i32)1;
        }
    // the style typing gets: a RichEdit keeps it for an empty selection until the caret moves
    void setTyping(i32 flags, i32 colour, i32 size)
        {
        quiet = quiet + (i32)1;
        self.setFormat(flags, colour, size);
        quiet = quiet - (i32)1;
        }

    // ---- from the RichEdit ----
    void changed(void)
        {
        if (quiet != (i32)0 || tv == (UXTextView*)0)
            {
            return;
            }
        tv.nativeDidChange();
        if (gApp != (UXApplication*)0)
            {
            gApp.displayIfNeeded();
            }
        }
    void selected(void)
        {
        if (quiet != (i32)0 || tv == (UXTextView*)0 || !userMoved)
            {
            return;
            }
        userMoved = false;
        tv.nativeDidSelect();
        if (gApp != (UXApplication*)0)
            {
            gApp.displayIfNeeded();
            }
        }
    void undoKey(bool redo)
        {
        if (tv == (UXTextView*)0)
            {
            return;
            }
        if (redo)
            {
            tv.redo();
            }
        else
            {
            tv.undo();
            }
        if (gApp != (UXApplication*)0)
            {
            gApp.displayIfNeeded();
            }
        }
    }
// A text view's RichEdit: its own proc, and after a paint the placeholder while the text is empty.
// Control-B, -I and -U are the toolkit's (the message loop toggles the style and consumes the key), but
// the characters those chords make (2, a Tab, 21) can still reach the RichEdit by another way than the
// loop (on real Windows a Control-I typed a Tab over the selection): with Control held and Alt not,
// they are dropped here.  A Tab key without Control, and Control-Tab (taken in the loop), are not
// these.
pointer w32RichProc(pointer hwnd, u32 msg, pointer wp, pointer lp)
    {
    if (w32PrivClipMsg(hwnd, msg, wp, true))
        {
        return (pointer)0;
        }
    if (msg == (u32)WM_CHAR || msg == (u32)$0286 || msg == (u32)$0109) // WM_CHAR, WM_IME_CHAR, WM_UNICHAR
        {
        u32 ch = (u32)(u64)wp;
        if ((ch == (u32)$02 || ch == (u32)$09 || ch == (u32)$15) &&
            (i32)GetKeyState((i32)$11) < (i32)0 && (i32)GetKeyState((i32)$12) >= (i32)0)
            {
            return (pointer)0;
            }
        }
    // a press and its release in a read-only view: a click on a link (W32TextView.released)
    if (msg == (u32)$0201) // WM_LBUTTONDOWN
        {
        W32TextView* pr = W32TextView.of(hwnd);
        if (pr != (W32TextView*)0)
            {
            u32 lpw = (u32)(u64)lp;
            pr.pressX = (i32)(i16)lpw;
            pr.pressY = (i32)(i16)(lpw >> (u32)16);
            pr.pressChar = pr.readOnly ? pr.charUnder(pr.pressX, pr.pressY) : (i32)-1;
            }
        }
    pointer res = CallWindowProcA(gW32RichProc, hwnd, msg, wp, lp);
    if (msg == (u32)$0202) // WM_LBUTTONUP
        {
        W32TextView* rr = W32TextView.of(hwnd);
        if (rr != (W32TextView*)0)
            {
            u32 lpw = (u32)(u64)lp;
            rr.released((i32)(i16)lpw, (i32)(i16)(lpw >> (u32)16));
            }
        }
    if (msg == (u32)WM_PAINT)
        {
        W32TextView* r = W32TextView.of(hwnd);
        if (r != (W32TextView*)0)
            {
            r.paintPlaceholder();
            }
        }
    return res;
    }

// ---- the source-list look on a SysTreeView32 (UXOutlineView.setSourceList) --------------------------
// No lines or border, full-row selection in the Explorer theme, 24-pixel rows on the sidebar's tint;
// headings bold and grey and never selected (TVN_SELCHANGING refused); the icon (the toolkit's glyph,
// in the room a blank image list leaves before the title) and the badge (a grey count at the right)
// drawn in custom draw's post-paint.
typedef i32 W32SetWindowThemeFn(pointer hwnd, pointer app, pointer idList);
#define W32_TVS_FULLROWSELECT $1000
#define W32_TVS_NOHSCROLL $8000
#define W32_TVM_SETIMAGELIST $1109
#define W32_TVM_SETITEMHEIGHT $111B
#define W32_TVM_SETBKCOLOR $111D
#define W32_TVM_GETITEMRECT $1104
#define W32_TVIF_IMAGE $0002
#define W32_TVIF_STATE $0008
#define W32_TVIF_SELECTEDIMAGE $0020
#define W32_TVIS_BOLD $0010
#define W32_TVN_SELCHANGINGA $FFFFFE6F
#define W32_TVN_SELCHANGINGW $FFFFFE3E
#define W32_NM_CUSTOMDRAW $FFFFFFF4
#define W32_SL_TINT $00EEECEC // RGB(236, 236, 238) as a COLORREF
void w32SourceListStyle(pointer c)
    {
    pointer ux = LoadLibraryA("uxtheme.dll");
    W32SetWindowThemeFn* set = ux != (pointer)0 ? (W32SetWindowThemeFn*)GetProcAddress(ux, (u8*)"SetWindowTheme") : (W32SetWindowThemeFn*)0;
    if (set != (W32SetWindowThemeFn*)0)
        {
        u16 explorer[9];
        u8* e = (u8*)"Explorer";
        for (i32 k = (i32)0; k < (i32)8; k = k + (i32)1)
            {
            explorer[k] = (u16)e[k];
            }
        explorer[8] = (u16)0;
        set(c, (pointer)&explorer[0], (pointer)0);
        }
    SendMessageA(c, (u32)W32_TVM_SETITEMHEIGHT, (pointer)24, (pointer)0);
    SendMessageA(c, (u32)W32_TVM_SETBKCOLOR, (pointer)0, (pointer)W32_SL_TINT);
    // an empty 20 x 16 image list: the tree leaves that room before an item that names image 0
    pointer himl = ImageList_Create((i32)20, (i32)16, (u32)ILC_COLOR32, (i32)1, (i32)1);
    SendMessageA(c, (u32)W32_TVM_SETIMAGELIST, (pointer)0, himl);
    }
// WM_NOTIFY for a source-list tree: 1 in handled when it answered (the result is returned).
// ---- an outline item's context menu (UXOutlineDataSource.menuForItem) --------------------------------
// A right click on a SysTreeView32: the item under the pointer (TVM_HITTEST), its row, and the outline's
// menu for it at the pointer in the window's content.
// A right click on a customisable toolbar: its More... menu (the items off the bar, then Customize
// Toolbar...) at the pointer.
bool w32ToolbarRClick(NMHDR* nh)
    {
    if (nh.code != (u32)$FFFFFFFB) // NM_RCLICK
        {
        return false;
        }
    u8 cls[32];
    if (GetClassNameA(nh.hwndFrom, (pointer)&cls[0], (i32)32) == (i32)0 || !UXIcon.same(&cls[0], (u8*)"ToolbarWindow32"))
        {
        return false;
        }
    UXToolbar* tb = (UXToolbar* ?)(Object*)GetWindowLongPtrA(nh.hwndFrom, (i32)GWLP_USERDATA);
    if (tb == (UXToolbar*)0 || tb.allowedCount() == (i32)0)
        {
        return false;
        }
    POINT p;
    GetCursorPos((pointer)&p);
    ScreenToClient(nh.hwndFrom, (pointer)&p);
    tb.showMoreMenu((i32)p.x, (i32)p.y);
    return true;
    }
pointer w32TreeRClick(NMHDR* nh, pointer lp, i32* handled)
    {
    handled[0] = (i32)0;
    if (nh.code != (u32)$FFFFFFFB) // NM_RCLICK
        {
        return (pointer)0;
        }
    u8 cls[32];
    if (GetClassNameA(nh.hwndFrom, (pointer)&cls[0], (i32)32) == (i32)0 || !UXIcon.same(&cls[0], (u8*)"SysTreeView32"))
        {
        return (pointer)0;
        }
    UXOutlineView* o = (UXOutlineView* ?)(Object*)GetWindowLongPtrA(nh.hwndFrom, (i32)GWLP_USERDATA);
    if (o == (UXOutlineView*)0)
        {
        return (pointer)0;
        }
    POINT p;
    GetCursorPos((pointer)&p);
    ScreenToClient(nh.hwndFrom, (pointer)&p);
    TVHITTESTINFO hi;
    hi.ptx = p.x;
    hi.pty = p.y;
    hi.flags = (u32)0;
    hi.hItem = (pointer)0;
    pointer it = SendMessageA(nh.hwndFrom, (u32)TVM_HITTEST, (pointer)0, (pointer)&hi);
    if (it == (pointer)0)
        {
        return (pointer)0;
        }
    TVITEM ti;
    w32TvitemInit(&ti);
    ti.mask = (u32)(TVIF_PARAM | TVIF_HANDLE);
    ti.hItem = it;
    SendMessageA(nh.hwndFrom, (u32)TVM_GETITEMA, (pointer)0, (pointer)&ti);
    i32 row = o.rowForItem(ti.lParam);
    UXRect ab = o.absoluteFrame();
    if (row >= (i32)0 && o.showRowMenu(row, (i32)ab.x + p.x, (i32)ab.y + p.y))
        {
        handled[0] = (i32)1;
        return (pointer)1; // no default processing
        }
    return (pointer)0;
    }
// WM_CONTEXTMENU from the keyboard (Shift-F10, the Apps key: the point is -1, -1) on a native table or
// tree: the selected row's menu.  True when one was shown.
// A key at a native table (SysListView32) or tree (SysTreeView32) that has the keyboard: offered to the
// toolkit (the app's tableKey, then the table's keyDown) before the control's own handling (arrows,
// incremental search).  Characters are offered as their WM_CHAR, the keys without one (arrows, Delete,
// Backspace, Return, Escape, F10, the menu key) as their WM_KEYDOWN.  Control and Alt stay the control's
// and the menus'.  True when the toolkit took it (the message goes no further).
bool w32TableKey(pointer ctl, u32 message, u32 wp)
    {
    u8 cls[32];
    if (ctl == (pointer)0 || GetClassNameA(ctl, (pointer)&cls[0], (i32)32) == (i32)0)
        {
        return false;
        }
    if (!UXIcon.same(&cls[0], (u8*)"SysListView32") && !UXIcon.same(&cls[0], (u8*)"SysTreeView32"))
        {
        return false;
        }
    if ((i32)GetKeyState((i32)$11) < (i32)0 || (i32)GetKeyState((i32)$12) < (i32)0) // Control, Alt
        {
        return false;
        }
    UXTableView* tv = (UXTableView* ?)(Object*)GetWindowLongPtrA(ctl, (i32)GWLP_USERDATA);
    if (tv == (UXTableView*)0)
        {
        return false;
        }
    u16 key = (u16)0;
    if (message == (u32)WM_KEYDOWN)
        {
        if (wp == (u32)$0D)
            {
            key = (u16)$0D; // Return
            }
        else if ((wp >= (u32)$21 && wp <= (u32)$28) || wp == (u32)$2E || wp == (u32)$08 || wp == (u32)$1B || wp == (u32)$79 || wp == (u32)$5D)
            {
            key = w32Key(wp); // PgUp..Down, Delete, Backspace, Escape, F10, the menu key
            }
        }
    else if (message == (u32)WM_CHAR)
        {
        u32 c = wp & (u32)$FF;
        if (c >= (u32)$20 && c != (u32)$7F) // the keys without a character were offered as WM_KEYDOWN
            {
            key = (u16)c;
            }
        }
    if (key == (u16)0)
        {
        return false;
        }
    return tv.nativeKey((i32)key, (i32)w32Mods());
    }
// Scroll a native table or tree the least that brings its row r into view.
void w32TableEnsureVisible(pointer ctl, i32 r)
    {
    u8 cls[32];
    if (ctl == (pointer)0 || r < (i32)0 || GetClassNameA(ctl, (pointer)&cls[0], (i32)32) == (i32)0)
        {
        return;
        }
    if (UXIcon.same(&cls[0], (u8*)"SysListView32"))
        {
        SendMessageA(ctl, (u32)$1013, (pointer)r, (pointer)0); // LVM_ENSUREVISIBLE, the whole row
        return;
        }
    if (UXIcon.same(&cls[0], (u8*)"SysTreeView32"))
        {
        pointer it = SendMessageA(ctl, (u32)TVM_GETNEXTITEM, (pointer)0, (pointer)0); // TVGN_ROOT
        i32 n = r;
        while (n > (i32)0 && it != (pointer)0)
            {
            it = SendMessageA(ctl, (u32)TVM_GETNEXTITEM, (pointer)6, it); // TVGN_NEXTVISIBLE
            n = n - (i32)1;
            }
        if (it != (pointer)0)
            {
            SendMessageA(ctl, (u32)$1114, (pointer)0, it); // TVM_ENSUREVISIBLE
            }
        }
    }
bool w32KeyContextMenu(pointer ctl, pointer lp)
    {
    if ((u64)lp != (u64)$FFFFFFFF && (i64)lp != (i64)-1)
        {
        return false;
        }
    u8 cls[32];
    if (ctl == (pointer)0 || GetClassNameA(ctl, (pointer)&cls[0], (i32)32) == (i32)0)
        {
        return false;
        }
    if (!UXIcon.same(&cls[0], (u8*)"SysListView32") && !UXIcon.same(&cls[0], (u8*)"SysTreeView32"))
        {
        return false;
        }
    UXTableView* tv = (UXTableView* ?)(Object*)GetWindowLongPtrA(ctl, (i32)GWLP_USERDATA);
    return tv != (UXTableView*)0 && tv.showMenuForSelection();
    }
pointer w32SourceListNotify(NMHDR* nh, pointer lp, i32* handled)
    {
    handled[0] = (i32)0;
    if (nh.code != (u32)W32_TVN_SELCHANGINGA && nh.code != (u32)W32_TVN_SELCHANGINGW && nh.code != (u32)W32_NM_CUSTOMDRAW)
        {
        return (pointer)0;
        }
    // only a tree's user data is its outline (other controls keep other things there)
    u8 cls[32];
    if (GetClassNameA(nh.hwndFrom, (pointer)&cls[0], (i32)32) == (i32)0 || !UXIcon.same(&cls[0], (u8*)"SysTreeView32"))
        {
        return (pointer)0;
        }
    UXOutlineView* o = (UXOutlineView* ?)(Object*)GetWindowLongPtrA(nh.hwndFrom, (i32)GWLP_USERDATA);
    if (o == (UXOutlineView*)0 || o.nativeIsSourceList() == (i32)0)
        {
        return (pointer)0;
        }
    if (nh.code == (u32)W32_TVN_SELCHANGINGA || nh.code == (u32)W32_TVN_SELCHANGINGW)
        {
        NMTREEVIEW* nt = (NMTREEVIEW*)lp;
        handled[0] = (i32)1;
        return o.nativeItemIsGroup(nt.nLParam) != (i32)0 ? (pointer)1 : (pointer)0;
        }
    if (nh.code != (u32)W32_NM_CUSTOMDRAW)
        {
        return (pointer)0;
        }
    // NMTVCUSTOMDRAW: the stage at 24, the hdc at 32, the row at 40, the item at 56, its lParam at 72,
    // the text colour at 80
    u8* b = (u8*)lp;
    u32 stage = *((u32*)&b[24]);
    handled[0] = (i32)1;
    if (stage == (u32)1) // CDDS_PREPAINT
        {
        return (pointer)$20; // CDRF_NOTIFYITEMDRAW
        }
    pointer item = *((pointer*)&b[72]);
    if (stage == (u32)$10001) // CDDS_ITEMPREPAINT
        {
        if (o.nativeItemIsGroup(item) != (i32)0)
            {
            *((u32*)&b[80]) = (u32)$00848080; // a heading's grey
            }
        return (pointer)$10; // CDRF_NOTIFYPOSTPAINT
        }
    if (stage != (u32)$10002) // CDDS_ITEMPOSTPAINT
        {
        return (pointer)0;
        }
    pointer hdc = *((pointer*)&b[32]);
    i32* rc = (i32*)&b[40];
    UXRect row = UXGeom.make((i32)rc[0], (i32)rc[1], (i32)(rc[2] - rc[0]), (i32)(rc[3] - rc[1]));
    u8* badge = o.nativeItemBadge(item);
    u8* icon = o.nativeItemIsGroup(item) != (i32)0 ? (u8*)0 : o.nativeItemIcon(item);
    gW32Gfx.bind(hdc, row);
    if (icon != (u8*)0)
        {
        // the title's own rect: the icon goes in the room the image list left before it
        i32 tr[4];
        pointer* tp = (pointer*)&tr[0];
        tp[0] = *((pointer*)&b[56]);
        if (SendMessageA(nh.hwndFrom, (u32)W32_TVM_GETITEMRECT, (pointer)1, (pointer)&tr[0]) != (pointer)0)
            {
            UXIcon.draw(gW32Gfx, icon, tr[0] - (i32)20 - row.x + (i32)2, (i32)row.h / (i32)2 - (i32)8, (i32)1);
            }
        }
    if (badge != (u8*)0)
        {
        i32 tw = UXTextLayout.spanWidth(badge, (i32)0, UXTextLayout.slen(badge), (i32)12);
        gW32Gfx.drawTextFontRGBA(badge, (i32)((i32)row.w - tw - (i32)12), (i32)((i32)row.h / (i32)2 - (i32)7), (u8*)0, (i32)12,
                                 (i32)400, false, (i32)110, (i32)110, (i32)115, (i32)255);
        }
    return (pointer)0;
    }

// ---- an outline's self-drawn cells on a SysTreeView32 (viewForItem / attributedValueForItem) ----------
// Custom draw: an item whose cell draws itself has its own text hidden (drawn in the background colour)
// and the toolkit's cell drawn over its label, out to the tree's right edge, after the tree has drawn its
// lines and button.  A tree view has one item height, so items of their own heights (heightOfItem) all
// take the tallest.
void w32TreeItemHeight(pointer c, UXOutlineView* o)
    {
    i32 tallest = (i32)0;
    for (i32 r = (i32)0; r < o.nrows; r = r + (i32)1)
        {
        i32 rh = o.nativeRowHeight(r);
        tallest = rh > tallest ? rh : tallest;
        }
    if (tallest > (i32)0 && (i32)(i64)SendMessageA(c, (u32)$111C, (pointer)0, (pointer)0) != tallest) // TVM_GETITEMHEIGHT
        {
        SendMessageA(c, (u32)W32_TVM_SETITEMHEIGHT, (pointer)(i64)tallest, (pointer)0);
        }
    }
pointer w32OutlineCellNotify(NMHDR* nh, pointer lp, i32* handled)
    {
    handled[0] = (i32)0;
    if (nh.code != (u32)W32_NM_CUSTOMDRAW)
        {
        return (pointer)0;
        }
    u8 cls[32];
    if (GetClassNameA(nh.hwndFrom, (pointer)&cls[0], (i32)32) == (i32)0 || !UXIcon.same(&cls[0], (u8*)"SysTreeView32"))
        {
        return (pointer)0;
        }
    UXOutlineView* o = (UXOutlineView* ?)(Object*)GetWindowLongPtrA(nh.hwndFrom, (i32)GWLP_USERDATA);
    if (o == (UXOutlineView*)0 || o.nativeIsSourceList() != (i32)0)
        {
        return (pointer)0;
        }
    // NMTVCUSTOMDRAW: the stage at 24, the hdc at 32, the row at 40, the item at 56, its lParam at 72,
    // the text colour at 80, its background at 84
    u8* b = (u8*)lp;
    u32 stage = *((u32*)&b[24]);
    handled[0] = (i32)1;
    if (stage == (u32)1) // CDDS_PREPAINT
        {
        return (pointer)$20; // CDRF_NOTIFYITEMDRAW
        }
    i32 row = o.rowForItem(*((pointer*)&b[72]));
    bool drawn = row >= (i32)0 && o.nativeCellIsDrawn(row, (i32)0) != (i32)0;
    if (stage == (u32)$10001) // CDDS_ITEMPREPAINT
        {
        if (!drawn)
            {
            return (pointer)0;
            }
        *((u32*)&b[80]) = *((u32*)&b[84]); // the item's own text, unseen
        return (pointer)$10;               // CDRF_NOTIFYPOSTPAINT
        }
    if (stage != (u32)$10002 || !drawn) // CDDS_ITEMPOSTPAINT
        {
        return (pointer)0;
        }
    i32 tr[4];
    pointer* tp = (pointer*)&tr[0];
    tp[0] = *((pointer*)&b[56]);
    if (SendMessageA(nh.hwndFrom, (u32)W32_TVM_GETITEMRECT, (pointer)1, (pointer)&tr[0]) == (pointer)0)
        {
        return (pointer)0;
        }
    RECT cr;
    GetClientRect(nh.hwndFrom, (pointer)&cr);
    i32* rc = (i32*)&b[40];
    UXTableCell* cell = o.shadowCell(row, (i32)0);
    if (cell == (UXTableCell*)0)
        {
        return (pointer)0;
        }
    pointer hdc = *((pointer*)&b[32]);
    UXRect abs = cell.absoluteFrame();
    i32 x = tr[0];
    i32 y = rc[1];
    pointer was = gW32CurHdc;
    gW32CurHdc = hdc;
    gDriver.setDrawOffset((i32)abs.x - x, (i32)abs.y - y);
    gDriver.treeSetUserDraw((pointer)&ux_surface_userdraw, (pointer)o.owner);
    gDriver.treeDraw((pointer)o.owner.objects(), (i32)cell.index, x, y, cr.right - x, rc[3] - rc[1]);
    gDriver.setDrawOffset((i32)0, (i32)0);
    gW32CurHdc = was;
    return (pointer)0;
    }

// ---- a table's self-drawn cells on a SysListView32 (viewForCell / attributedValueForCell) ------------
// Custom draw at the sub-item stage: a cell that draws itself is drawn by the toolkit into the list's
// DC over its sub-item rectangle (the table's own cell, offset to land there), and the native text is
// skipped; the rest draw as before.  A report-view ListView has one row height, so rows of their own
// heights (heightOfRow) all take the tallest (a blank image list of that height sets it).
#define W32_LVM_GETSUBITEMRECT $1038
#define W32_LVM_SETIMAGELIST $1003
pointer w32TableNotify(NMHDR* nh, pointer lp, i32* handled)
    {
    handled[0] = (i32)0;
    if (nh.code != (u32)W32_NM_CUSTOMDRAW && nh.code != (u32)$FFFFFFFB) // NM_RCLICK
        {
        return (pointer)0;
        }
    u8 cls[32];
    if (GetClassNameA(nh.hwndFrom, (pointer)&cls[0], (i32)32) == (i32)0 || !UXIcon.same(&cls[0], (u8*)"SysListView32"))
        {
        return (pointer)0;
        }
    UXTableView* tv = (UXTableView* ?)(Object*)GetWindowLongPtrA(nh.hwndFrom, (i32)GWLP_USERDATA);
    if (tv == (UXTableView*)0)
        {
        return (pointer)0;
        }
    u8* b = (u8*)lp;
    if (nh.code == (u32)$FFFFFFFB)
        {
        // a right click (NMITEMACTIVATE: the item at 24, the point in the list at 44): the row's swipe
        // actions as a context menu, Windows having no swipe
        i32 row = *((i32*)&b[24]);
        if (row < (i32)0)
            {
            return (pointer)0;
            }
        UXRect ab = tv.absoluteFrame();
        if (tv.nativeRowSecondaryClick(row, (i32)ab.x + *((i32*)&b[44]), (i32)ab.y + *((i32*)&b[48])))
            {
            handled[0] = (i32)1;
            return (pointer)1; // nonzero: no default processing (no WM_CONTEXTMENU after it)
            }
        return (pointer)0;
        }
    // NMLVCUSTOMDRAW: the stage at 24, the hdc at 32, the item at 56, the sub-item at 88
    u32 stage = *((u32*)&b[24]);
    handled[0] = (i32)1;
    if (stage == (u32)1) // CDDS_PREPAINT
        {
        return (pointer)$20; // CDRF_NOTIFYITEMDRAW
        }
    if (stage == (u32)$10001) // CDDS_ITEMPREPAINT
        {
        return (pointer)$20; // CDRF_NOTIFYSUBITEMDRAW
        }
    if (stage != (u32)$30001) // CDDS_ITEMPREPAINT | CDDS_SUBITEM
        {
        return (pointer)0;
        }
    i32 row = (i32)*((i64*)&b[56]);
    i32 col = *((i32*)&b[88]);
    if (tv.nativeCellIsDrawn(row, col) == (i32)0)
        {
        return (pointer)0; // CDRF_DODEFAULT: its text
        }
    RECT rc;
    rc.top = col;
    rc.left = (i32)0; // LVIR_BOUNDS
    SendMessageA(nh.hwndFrom, (u32)W32_LVM_GETSUBITEMRECT, (pointer)(i64)row, (pointer)&rc);
    if (col == (i32)0)
        {
        // sub-item 0's bounds are the whole row: its column alone
        rc.right = rc.left + tv.columnWidth((i32)0);
        }
    UXTableCell* cell = tv.shadowCell(row, col);
    if (cell == (UXTableCell*)0)
        {
        return (pointer)0;
        }
    pointer hdc = *((pointer*)&b[32]);
    UXRect abs = cell.absoluteFrame();
    pointer was = gW32CurHdc;
    gW32CurHdc = hdc;
    gDriver.setDrawOffset((i32)abs.x - rc.left, (i32)abs.y - rc.top);
    gDriver.treeSetUserDraw((pointer)&ux_surface_userdraw, (pointer)tv.owner);
    gDriver.treeDraw((pointer)tv.owner.objects(), (i32)cell.index, rc.left, rc.top, rc.right - rc.left, rc.bottom - rc.top);
    gDriver.setDrawOffset((i32)0, (i32)0);
    gW32CurHdc = was;
    return (pointer)4; // CDRF_SKIPDEFAULT: the cell is drawn
    }

// ---- a toolbar search field (UXToolbar.addSearchField) on a ToolbarWindow32 --------------------------
// The toolbar keeps a separator button as wide as the field, and an EDIT (a child of the toolbar, with
// a cue banner for the placeholder) sits over it.  Its control id is W32_SEARCH_ID + the item's tag;
// its user data is the UXToolbar.  The toolbar forwards the edit's EN_CHANGE to the window as
// WM_COMMAND; a subclass hears Return.  gW32SearchQuiet keeps the app's own setSearchText from being
// reported as an edit.
#define W32_SEARCH_ID $7000
#define W32_EM_SETCUEBANNER $1501
#define W32_TB_GETITEMRECT $041D
i32 gW32SearchQuiet;
i32 gW32FieldQuiet; // the app's text going into a field's EDIT: its EN_CHANGE syncs the buffer, no onChange
pointer gW32SearchPrev; // the EDIT class's own procedure, which the subclass forwards to
UXToolbar* w32SearchToolbar(pointer edit)
    {
    i32 id = (i32)(i64)GetWindowLongPtrA(edit, (i32)-12); // GWLP_ID
    if (id < (i32)W32_SEARCH_ID || id >= (i32)W32_SEARCH_ID + (i32)$1000)
        {
        return (UXToolbar*)0;
        }
    return (UXToolbar* ?)(Object*)GetWindowLongPtrA(edit, (i32)GWLP_USERDATA);
    }
pointer w32SearchProc(pointer hwnd, u32 msg, pointer wp, pointer lp)
    {
    if (w32PrivClipMsg(hwnd, msg, wp, false))
        {
        return (pointer)0;
        }
    if (msg == (u32)WM_KEYDOWN && (u32)(u64)wp == (u32)$0D)
        {
        UXToolbar* tb = w32SearchToolbar(hwnd);
        if (tb != (UXToolbar*)0)
            {
            tb.nativeSearchSubmitted((i32)(i64)GetWindowLongPtrA(hwnd, (i32)-12) - (i32)W32_SEARCH_ID);
            }
        return (pointer)0;
        }
    if (msg == (u32)WM_CHAR && (u32)(u64)wp == (u32)$0D)
        {
        return (pointer)0; // no beep for Return in a single-line edit
        }
    return CallWindowProcA(gW32SearchPrev, hwnd, msg, wp, lp);
    }
// The edit's text changed: to the toolbar (unless the app set it).
void w32SearchChanged(pointer edit)
    {
    UXToolbar* tb = w32SearchToolbar(edit);
    if (tb == (UXToolbar*)0 || gW32SearchQuiet != (i32)0)
        {
        return;
        }
    i32 n = GetWindowTextLengthW(edit);
    u16* w = (u16*)malloc((u32)(n + (i32)1) * (u32)2);
    GetWindowTextW(edit, (pointer)w, n + (i32)1);
    i32 len = WideCharToMultiByte((u32)CP_UTF8, (u32)0, (pointer)w, (i32)-1, (pointer)0, (i32)0, (pointer)0, (pointer)0);
    u8* u = (u8*)malloc((u32)(len + (i32)1));
    WideCharToMultiByte((u32)CP_UTF8, (u32)0, (pointer)w, (i32)-1, (pointer)u, len, (pointer)0, (pointer)0);
    u[len] = (u8)0;
    tb.nativeSearchChanged((i32)(i64)GetWindowLongPtrA(edit, (i32)-12) - (i32)W32_SEARCH_ID, u);
    free((pointer)w);
    free((pointer)u);
    }

// Accessibility: where a window's content is scrolled to, for the elements' screen frames.
// ---- tooltips (UXViewDriver.toolTipsSync) -------------------------------------------------------------
// One tooltip control per window, made again each time the window's tooltips change: a node with a
// native child window becomes a tool of that window (TTF_IDISHWND), any other region a rectangle tool of
// the window's client area, both relayed by the control itself (TTF_SUBCLASS), which shows the words
// after Windows' own delay.
struct W32ToolInfo // TTTOOLINFOW, version 2 (64 bytes on win64)
    {
    u32 cbSize;
    u32 uFlags;
    pointer hwnd;
    pointer uId;
    i32 left;
    i32 top;
    i32 right;
    i32 bottom;
    pointer hinst;
    pointer text;
    pointer lParam;
    }
pointer gW32TipWin[64]; // handle -> its tooltip control, 0 = none
void w32TipsSync(i32 handle, Array* a)
    {
    if (handle <= (i32)0 || handle >= (i32)64 || gW32Hwnds[handle] == (pointer)0)
        {
        return;
        }
    if (gW32TipWin[handle] != (pointer)0)
        {
        DestroyWindow(gW32TipWin[handle]);
        gW32TipWin[handle] = (pointer)0;
        }
    if (a.count() == (u32)0)
        {
        return;
        }
    // WS_POPUP | TTS_ALWAYSTIP | TTS_NOPREFIX, topmost; owned by the window
    pointer tw = w32Create((u32)$0008, (pointer) "tooltips_class32", (pointer) "", (u32)$80000003, (i32)0, (i32)0, (i32)0, (i32)0,
                           gW32Hwnds[handle], (pointer)0, gW32Inst, (pointer)0);
    if (tw == (pointer)0)
        {
        return;
        }
    gW32TipWin[handle] = tw;
    SendMessageW(tw, (u32)$0418, (pointer)0, (pointer)(i64)400); // TTM_SETMAXTIPWIDTH: long words wrap
    W32Tree* t = (W32Tree*)gW32TreeOf[handle];
    for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
        {
        UXToolTipRegion* r = (UXToolTipRegion*)a.get(i);
        W32ToolInfo ti;
        ti.cbSize = (u32)64;
        ti.hwnd = gW32Hwnds[handle];
        ti.hinst = (pointer)0;
        ti.lParam = (pointer)0;
        pointer c = t != (W32Tree*)0 && r.node >= (i32)0 && r.node < t.count ? t.nodes[r.node].ctrl : (pointer)0;
        if (c != (pointer)0)
            {
            ti.uFlags = (u32)$0011; // TTF_IDISHWND | TTF_SUBCLASS
            ti.uId = c;
            ti.left = (i32)0;
            ti.top = (i32)0;
            ti.right = (i32)0;
            ti.bottom = (i32)0;
            }
        else
            {
            ti.uFlags = (u32)$0010; // TTF_SUBCLASS
            ti.uId = (pointer)(i64)(i + (u32)1);
            ti.left = r.x - gW32ScrollX[handle];
            ti.top = r.y - gW32ScrollY[handle];
            ti.right = ti.left + r.w;
            ti.bottom = ti.top + r.h;
            }
        i32 n = MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)r.text, (i32)-1, (pointer)0, (i32)0);
        u16* wtext = (u16*)malloc((u32)(n + (i32)1) * (u32)2);
        MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)r.text, (i32)-1, (pointer)wtext, n);
        wtext[n] = (u16)0;
        ti.text = (pointer)wtext;
        SendMessageW(tw, (u32)$0432, (pointer)0, (pointer)&ti); // TTM_ADDTOOLW: the control keeps a copy
        free((pointer)wtext);
        }
    }
// For tests: the tooltip of the native toolbar button with command id `tag` at node in window handle, read
// back from the toolbar's own tooltip control (TTM_GETTEXTW); nil when there is none.
String* w32TestToolbarTip(i32 handle, i32 node, i32 tag)
    {
    W32Tree* t = handle > (i32)0 && handle < (i32)64 ? (W32Tree*)gW32TreeOf[handle] : (W32Tree*)0;
    pointer tb = t != (W32Tree*)0 && node >= (i32)0 && node < t.count ? t.nodes[node].ctrl : (pointer)0;
    pointer tt = tb != (pointer)0 ? SendMessageA(tb, (u32)$0423, (pointer)0, (pointer)0) : (pointer)0;
    if (tt == (pointer)0)
        {
        return (String*)0;
        }
    u16 wbuf[512];
    wbuf[0] = (u16)0;
    W32ToolInfo ti;
    ti.cbSize = (u32)64;
    ti.uFlags = (u32)0;
    ti.hwnd = tb;
    ti.uId = (pointer)(i64)tag;
    ti.text = (pointer)&wbuf[0];
    SendMessageW(tt, (u32)$0438, (pointer)512, (pointer)&ti); // TTM_GETTEXTW
    u8 words[512];
    i32 nb = WideCharToMultiByte((u32)CP_UTF8, (u32)0, (pointer)&wbuf[0], (i32)-1, (pointer)&words[0], (i32)511, (pointer)0, (pointer)0);
    words[nb > (i32)0 ? nb - (i32)1 : (i32)0] = (u8)0;
    return String.withCString(&words[0]);
    }
// For tests: the window's tooltip tools, read back from its tooltip control (TTM_GETTOOLCOUNT).
i32 w32TestTipCount(i32 handle)
    {
    if (handle <= (i32)0 || handle >= (i32)64 || gW32TipWin[handle] == (pointer)0)
        {
        return (i32)0;
        }
    return (i32)(i64)SendMessageW(gW32TipWin[handle], (u32)$040D, (pointer)0, (pointer)0);
    }
// ...tool k (TTM_ENUMTOOLSW) as "x,y,w,h|words" (client coordinates), or "hwnd|words" for a control's
// own tool; nil when there is no such tool.
String* w32TestTip(i32 handle, i32 k)
    {
    if (handle <= (i32)0 || handle >= (i32)64 || gW32TipWin[handle] == (pointer)0)
        {
        return (String*)0;
        }
    u16 wbuf[512];
    W32ToolInfo ti;
    ti.cbSize = (u32)64;
    ti.text = (pointer)&wbuf[0];
    wbuf[0] = (u16)0;
    if ((i64)SendMessageW(gW32TipWin[handle], (u32)$043A, (pointer)(i64)k, (pointer)&ti) == (i64)0)
        {
        return (String*)0;
        }
    u8 words[512];
    i32 nb = WideCharToMultiByte((u32)CP_UTF8, (u32)0, (pointer)&wbuf[0], (i32)-1, (pointer)&words[0], (i32)511, (pointer)0, (pointer)0);
    words[nb > (i32)0 ? nb - (i32)1 : (i32)0] = (u8)0;
    if ((ti.uFlags & (u32)1) != (u32)0)
        {
        return String.withFormat("hwnd|%s", &words[0]);
        }
    return String.withFormat("%d,%d,%d,%d|%s", ti.left, ti.top, ti.right - ti.left, ti.bottom - ti.top, &words[0]);
    }

void w32AccOrigin(i32 handle, i32* dx, i32* dy)
    {
    dx[0] = handle > (i32)0 && handle < (i32)64 ? gW32ScrollX[handle] : (i32)0;
    dy[0] = handle > (i32)0 && handle < (i32)64 ? gW32ScrollY[handle] : (i32)0;
    }
// The session is ending: Windows asks every top-level window, so the app is asked once, through the
// window with the lowest handle.  UX_QUIT_LATER keeps the session from ending with the app's reason on
// the shut-down screen (the user may still end it there); replyToQuit then lifts the block, and a yes
// ends the app.  The session does not go on by itself: Windows has no way to resume it.
pointer gW32QuitBlock; // the window that holds the block, or 0
pointer w32QueryEndSession(pointer hwnd)
    {
    pointer first = (pointer)0;
    for (i32 i = (i32)1; i < (i32)64 && first == (pointer)0; i = i + (i32)1)
        {
        first = gW32Hwnds[i];
        }
    if (first != hwnd)
        {
        return (pointer)1;
        }
    i32 ans = uxAskQuit((i32)UX_QUIT_REASON_SESSION);
    if (ans == (i32)UX_QUIT_NOW)
        {
        return (pointer)1;
        }
    if (ans == (i32)UX_QUIT_LATER && gW32QuitBlock == (pointer)0 && gApp != (UXApplication*)0)
        {
        u16 rb[256];
        i32 rn = (i32)0;
        u16* wr = w32Wide(gApp.quitReasonText(), (i32)-1, &rb[0], (i32)256, &rn);
        ShutdownBlockReasonCreate(hwnd, (pointer)wr);
        w32WideDone(wr, &rb[0]);
        gW32QuitBlock = hwnd;
        }
    return (pointer)0;
    }
pointer UXWin32Proc(pointer hwnd, u32 msg, pointer wp, pointer lp)
    {
    if (msg == (u32)WM_QUERYENDSESSION)
        {
        return w32QueryEndSession(hwnd);
        }
    // WM_GETOBJECT: a screen reader asks for the window's client object -- one with the drawn views
    // as its elements, once the window has had an accessibility pass
    if (msg == (u32)$003D)
        {
        for (i32 ah = (i32)1; ah < (i32)64; ah = ah + (i32)1)
            {
            if (gW32Hwnds[ah] == hwnd)
                {
                pointer acc = wa_getObject(ah, hwnd, wp, lp);
                if (acc != (pointer)0)
                    {
                    return acc;
                    }
                break;
                }
            }
        }
    // WM_PRINTCLIENT (anything printing the window into a DC): the same paint, into that DC
    if (msg == (u32)$0318)
        {
        pointer pud = GetWindowLongPtrA(hwnd, (i32)GWLP_USERDATA);
        pointer was = gW32CurHdc;
        gW32CurHdc = wp;
        SelectObject(gW32CurHdc, gW32Font);
        if (pud != (pointer)0 && gW32ContentFn != (pointer)0)
            {
            RECT prc;
            GetClientRect(hwnd, (pointer)&prc);
            UXContentFn* pf = (UXContentFn*)gW32ContentFn;
            pf((i32)0, (i32)0, (i32)0, prc.right, prc.bottom, pud);
            }
        gW32CurHdc = was;
        return (pointer)0;
        }
    // Files dragged in from Explorer: each to the app, at the point in the content.
    if (msg == (u32)WM_DROPFILES)
        {
        i32 dh = w32HandleOf(hwnd);
        POINT dp;
        DragQueryPoint(wp, (pointer)&dp);
        u32 nf = DragQueryFileA(wp, (u32)$FFFFFFFF, (pointer)0, (u32)0);
        for (u32 f = (u32)0; f < nf; f = f + (u32)1)
            {
            u8 path[1024];
            DragQueryFileA(wp, f, (pointer)&path[0], (u32)1024);
            if (gApp != (UXApplication*)0)
                {
                gApp.deliverFileDrop(&path[0], dh, dp.x, dp.y);
                }
            }
        DragFinish(wp);
        return (pointer)0;
        }
    // The smallest the window may be made: the content's minimum, grown to the outer size.
    if (msg == (u32)WM_GETMINMAXINFO)
        {
        i32 mh = w32HandleOf(hwnd);
        if (mh > (i32)0 && gW32MinW[mh] > (i32)0)
            {
            RECT mr;
            mr.left = (i32)0;
            mr.top = (i32)0;
            mr.right = gW32MinW[mh];
            mr.bottom = gW32MinH[mh];
            AdjustWindowRect((pointer)&mr, (u32)WS_OVERLAPPEDWINDOW, gW32Menu != (pointer)0 ? (i32)1 : (i32)0);
            MINMAXINFO* mm = (MINMAXINFO*)lp;
            mm.minTrackX = mr.right - mr.left;
            mm.minTrackY = mr.bottom - mr.top;
            return (pointer)0;
            }
        }
    if (msg == (u32)WM_PAINT)
        {
        pointer ud = GetWindowLongPtrA(hwnd, (i32)GWLP_USERDATA); // the UXWindow (reverse map)
        PAINTSTRUCT ps;
        gW32CurHdc = BeginPaint(hwnd, (pointer)&ps);
        SelectObject(gW32CurHdc, gW32Font); // the OS UI font for all custom-drawn text (labels, cells)
        if (ud != (pointer)0 && gW32ContentFn != (pointer)0)
            {
            RECT crc;
            GetClientRect(hwnd, (pointer)&crc); // the WHOLE client area, not a fixed guess
            UXContentFn* f = (UXContentFn*)gW32ContentFn;
            f((i32)0, (i32)0, (i32)0, crc.right, crc.bottom, ud);
            }
        EndPaint(hwnd, (pointer)&ps);
        return (pointer)0;
        }
    // A native label/check/radio asks the parent for its text backdrop; hand back the dialog-face grey
    // (transparent text over it) so they blend into the window instead of sitting on a white block.
    // THE CLOSE BOX.  It arrives as WM_SYSCOMMAND/SC_CLOSE, and letting DefWindowProc have it is
    // fatal: DefWindowProc SENDS WM_CLOSE, and a sent message goes straight to this proc and never
    // enters the queue — while the toolkit's close handling lives in nextEvent, which only sees what
    // GetMessage returns.  So DefWindowProc destroyed the window itself, the app never learned, no
    // PostQuitMessage was ever issued, and the run loop waited for ever on a window that was already
    // gone: `make win32` hung on exit and had to be force-quit.  Posting it puts the close back on
    // the queue, where nextEvent turns it into a tagged UXEventClose like any other.
    if (msg == (u32)WM_SYSCOMMAND && (((u32)wp) & (u32)$FFF0) == (u32)SC_CLOSE)
        {
        PostMessageA(hwnd, (u32)WM_CLOSE, (pointer)0, (pointer)0);
        return (pointer)0;
        }
    if (msg == (u32)WM_CTLCOLORSTATIC || msg == (u32)WM_CTLCOLORBTN)
        {
        SetBkColor((pointer)wp, gW32Face);
        return gW32FaceBrush;
        }
    // Menu mode begins: the bar is clicked or its keyboard access pressed, or TranslateAcceleratorA is
    // about to fire an item's shortcut (it sends WM_INITMENU first, then sends no WM_COMMAND for a
    // disabled item).  Either way the items are validated now (UXMenuBar.setValidator).
    if (msg == (u32)WM_INITMENU)
        {
        uxMenuWillOpen((i32)-1);
        return (pointer)0;
        }
    // A menu shortcut (TranslateAcceleratorA, in nextEvent) SENDS its WM_COMMAND here, notified 1; a
    // menu item's is queued.  Note it for nextEvent, which hands it on as the same menu selection.
    if (msg == (u32)WM_COMMAND && lp == (pointer)0 && (((u32)wp >> (u32)16) & (u32)$FFFF) == (u32)1)
        {
        gW32AccelCmd = (i32)((u32)wp & (u32)$FFFF);
        return (pointer)0;
        }
    // A native CONTROL's WM_COMMAND is SENT straight here (not queued like a menu's), so it must be
    // handled in the proc, not nextEvent.  lParam = the control HWND; its neutral widget rides the
    // control's userdata.  A button/check/radio -> mouseDown (fires the action, toggles); an EDIT's
    // EN_CHANGE -> sync the field buffer.
    // A native TOOLBAR / SEGMENTED button: WM_COMMAND, note==BN_CLICKED, lParam=the ToolbarWindow32 whose
    // userdata is the UXToolbar/UXSegmentedControl peer.  The command id encodes the button (segment index
    // / item tag), NOT a node id, so route it here before the node-id path.  Gating on BN_CLICKED keeps the
    // checked casts safe (an EDIT's WM_COMMAND carries an EN_* note and a non-Object userdata).
    if (msg == (u32)WM_COMMAND && lp != (pointer)0 && (((u32)wp >> (u32)16) & (u32)$FFFF) == (u32)EN_CHANGE &&
        w32SearchToolbar(lp) != (UXToolbar*)0)
        {
        w32SearchChanged(lp);
        return (pointer)0;
        }
    if (msg == (u32)WM_COMMAND && lp != (pointer)0 && (((u32)wp >> (u32)16) & (u32)$FFFF) == (u32)BN_CLICKED)
        {
        i32 cid = (i32)((u32)wp & (u32)$FFFF);
        UXControl* pc = (UXControl* ?)(Object*)GetWindowLongPtrA(lp, (i32)GWLP_USERDATA);
        UXSegmentedControl* sg = (UXSegmentedControl* ?)pc;
        if (sg != (UXSegmentedControl*)0)
            {
            sg.applyNativeSelection(cid);
            sg.fire();
            return (pointer)0;
            }
        UXToolbar* tbw = (UXToolbar* ?)pc;
        if (tbw != (UXToolbar*)0)
            {
            tbw.applyNativeItemClick(cid);
            tbw.fire();
            return (pointer)0;
            }
        }
    if (msg == (u32)WM_COMMAND && lp != (pointer)0)
        {
        i32 id = (i32)((u32)wp & (u32)$FFFF);
        if (id >= (i32)W32_CTRL_ID_BASE)
            {
            i32 note = (i32)(((u32)wp >> (u32)16) & (u32)$FFFF);
            // GATE ON THE EXACT NOTIFICATION — an EDIT sends EN_UPDATE/EN_SETFOCUS/… too, and its
            // userdata is a W32Field STRUCT, not an UXControl: casting that to UXControl and calling
            // mouseDown reads a garbage vtable and crashes.  Only EN_CHANGE syncs the field; only
            // BN_CLICKED (0) fires a button/check/radio (whose userdata IS an UXControl).
            W32TextView* rtv = W32TextView.of(lp);
            if (rtv != (W32TextView*)0)
                {
                if (note == (i32)EN_CHANGE)
                    {
                    rtv.changed();
                    if (rtv.placeholder != (u8*)0)
                        {
                        InvalidateRect(lp, (pointer)0, (i32)1); // the placeholder comes or goes with the whole text
                        }
                    }
                return (pointer)0;
                }
            if (note == (i32)EN_SETFOCUS && w32SearchToolbar(lp) == (UXToolbar*)0)
                {
                // a click or Tab into the EDIT: the window's first responder follows
                W32Field* sf = (W32Field*)GetWindowLongPtrA(lp, (i32)GWLP_USERDATA);
                if (sf != (W32Field*)0 && sf.field != (pointer)0 && gApp != (UXApplication*)0)
                    {
                    gApp.controlTookFocus((UXView*)(UXTextField*)sf.field);
                    }
                return (pointer)0;
                }
            if (note == (i32)EN_KILLFOCUS && w32SearchToolbar(lp) == (UXToolbar*)0) // (a toolbar's search box is not a W32Field)
                {
                // editing is over, however the focus left (a click elsewhere, Tab): the field's onEndEditing
                W32Field* kf = (W32Field*)GetWindowLongPtrA(lp, (i32)GWLP_USERDATA);
                if (kf != (W32Field*)0 && kf.field != (pointer)0)
                    {
                    ((UXTextField*)kf.field).fieldDidEndEditing();
                    }
                return (pointer)0;
                }
            if (note == (i32)EN_CHANGE)
                {
                W32Field* f = (W32Field*)GetWindowLongPtrA(lp, (i32)GWLP_USERDATA);
                if (f != (W32Field*)0)
                    {
                    w32GetText(lp, (u8*)&f.buf[0], f.cap); // sync the buffer first
                    if (f.sensitive != (i32)0)
                        {
                        SendMessageA(lp, (u32)EM_EMPTYUNDOBUFFER, (pointer)0, (pointer)0); // no undo copy of it
                        }
                    if (f.field != (pointer)0 && gW32FieldQuiet == (i32)0)
                        {
                        ((UXTextField*)f.field).fieldDidChange();
                        }
                    }
                return (pointer)0;
                }
            if (note == (i32)BN_CLICKED)
                {
                UXControl* ctl = (UXControl* ?)(Object*)GetWindowLongPtrA(lp, (i32)GWLP_USERDATA);
                if (ctl != (UXControl*)0)
                    {
                    if (gW32ClickEvent == (UXEvent*)0)
                        {
                        gW32ClickEvent = new UXEvent();
                        }
                    gW32ClickEvent.kind = (u8)UXEventMouseDown;
                    // Position it at the control's centre and announce it to the tap BEFORE acting.
                    // The OS gave us a notification, not a click, but a recorder needs something it
                    // can replay — and a positioned event replays through the ordinary hit test
                    // straight back to this control.  Without this the tap saw nothing on Win32,
                    // because a native control's notification never reaches the app's dispatch.
                    UXRect cf = ctl.absoluteFrame();
                    gW32ClickEvent.x = (i32)((i32)cf.x + (i32)cf.w / (i32)2);
                    gW32ClickEvent.y = (i32)((i32)cf.y + (i32)cf.h / (i32)2);
                    gW32ClickEvent.handle = w32HandleOf(GetParent(lp));
                    if (gEventTap != (callback void(UXEvent * e))0)
                        {
                        gEventTap(gW32ClickEvent);
                        }
                    ctl.mouseDown(gW32ClickEvent); // action runs; effects show on the next display
                    }
                }
            // a native COMBOBOX (popup) picked an item
            if (note == (i32)CBN_SELCHANGE)
                {
                i32 idx = (i32)SendMessageA(lp, (u32)CB_GETCURSEL, (pointer)0, (pointer)0);
                w32ValueChanged(lp, idx);
                }
            return (pointer)0;
            }
        }
    // The context-menu key or Shift-F10 on a native table or tree: the selected row's menu.
    if (msg == (u32)$007B && w32KeyContextMenu(wp, lp)) // WM_CONTEXTMENU
        {
        return (pointer)0;
        }
    // The native table's selection changed: mirror the ListView's selected rows into the neutral
    // UXTableView (which fires tableSelectionDidChange), exactly as the AppKit shim does.
    if (msg == (u32)WM_NOTIFY)
        {
        NMHDR* nh = (NMHDR*)lp;
        i32 slHandled = (i32)0;
        pointer slResult = w32SourceListNotify(nh, lp, &slHandled);
        if (slHandled != (i32)0)
            {
            return slResult;
            }
        pointer tcResult = w32TableNotify(nh, lp, &slHandled);
        if (slHandled != (i32)0)
            {
            return tcResult;
            }
        pointer ocResult = w32OutlineCellNotify(nh, lp, &slHandled);
        if (slHandled != (i32)0)
            {
            return ocResult;
            }
        pointer trResult = w32TreeRClick(nh, lp, &slHandled);
        if (slHandled != (i32)0)
            {
            return trResult;
            }
        if (w32ToolbarRClick(nh))
            {
            return (pointer)1;
            }
        // files dropped on a document's text block: to the toolkit's drop, at the window point
        if (nh.code == (u32)EN_DROPFILES)
            {
            ENDROPFILES* df = (ENDROPFILES*)lp;
            pointer root = GetAncestor(nh.hwndFrom, (u32)2);
            i32 dh = w32HandleOf(root);
            POINT dp;
            DragQueryPoint(df.hDrop, (pointer)&dp);
            ClientToScreen(nh.hwndFrom, (pointer)&dp);
            ScreenToClient(root, (pointer)&dp);
            u32 nf = DragQueryFileA(df.hDrop, (u32)$FFFFFFFF, (pointer)0, (u32)0);
            for (u32 f = (u32)0; f < nf; f = f + (u32)1)
                {
                u8 path[1024];
                DragQueryFileA(df.hDrop, f, (pointer)&path[0], (u32)1024);
                if (gApp != (UXApplication*)0)
                    {
                    gApp.deliverFileDrop(&path[0], dh, dp.x, dp.y);
                    }
                }
            return (pointer)0; // the RichEdit inserts nothing itself
            }
        if (nh.code == (u32)EN_SELCHANGE)
            {
            W32TextView* stv = W32TextView.of(nh.hwndFrom);
            if (stv != (W32TextView*)0)
                {
                stv.selected();
                }
            return (pointer)0;
            }
        // A row dragged out of a list (the left button) or a tree (either button): the app's drag
        if (nh.code == (u32)LVN_BEGINDRAG || nh.code == (u32)LVN_BEGINRDRAG)
            {
            UXTableView* dtv = (UXTableView* ?)(Object*)GetWindowLongPtrA(nh.hwndFrom, (i32)GWLP_USERDATA);
            NMLISTVIEW* nl = (NMLISTVIEW*)lp;
            if (dtv != (UXTableView*)0 && dtv.nativeDragsRows() != (i32)0 && nl.iItem >= (i32)0)
                {
                dtv.noteRowDragBegan(nl.iItem);
                w32RowDrag(nh.hwndFrom, false, dtv.nativeCellText(nl.iItem, (i32)0), nh.code == (u32)LVN_BEGINRDRAG, nl.ptx, nl.pty);
                }
            return (pointer)0;
            }
        if (nh.code == (u32)TVN_BEGINDRAGA || nh.code == (u32)TVN_BEGINRDRAGA)
            {
            UXOutlineView* dov = (UXOutlineView* ?)(Object*)GetWindowLongPtrA(nh.hwndFrom, (i32)GWLP_USERDATA);
            NMTREEVIEW* dnt = (NMTREEVIEW*)lp;
            if (dov != (UXOutlineView*)0)
                {
                w32RowDrag(nh.hwndFrom, true, dov.nativeDragText(dnt.nLParam), nh.code == (u32)TVN_BEGINRDRAGA, dnt.ptx, dnt.pty);
                }
            return (pointer)0;
            }
        if (nh.code == (u32)LVN_ITEMCHANGED)
            {
            // our own write echoing back
            if (gW32SelPush != (i32)0)
                {
                return (pointer)0;
                }
            UXTableView* tv = (UXTableView* ?)(Object*)GetWindowLongPtrA(nh.hwndFrom, (i32)GWLP_USERDATA);
            if (tv != (UXTableView*)0)
                {
                i32 rows[256];
                i32 n = (i32)0;
                i32 idx = (i32)-1;
                for (;;)
                    {
                    idx = (i32)SendMessageA(nh.hwndFrom, (u32)LVM_GETNEXTITEM, (pointer)idx, (pointer)LVNI_SELECTED);
                    if (idx < (i32)0 || n >= (i32)256)
                        {
                        break;
                        }
                    rows[n] = idx;
                    n = n + (i32)1;
                    }
                tv.applyNativeSelection(&rows[0], n);
                }
            return (pointer)0;
            }
        // Native TREE (SysTreeView32 / UXOutlineView): an item expanded/collapsed -> keep the neutral
        // flattened row list in step; the selection changed -> map the item back to a row and fire.
        if (nh.code == (u32)TVN_ITEMEXPANDEDA)
            {
            UXOutlineView* o = (UXOutlineView* ?)(Object*)GetWindowLongPtrA(nh.hwndFrom, (i32)GWLP_USERDATA);
            if (o != (UXOutlineView*)0)
                {
                NMTREEVIEW* nt = (NMTREEVIEW*)lp;
                o.nativeDidExpand(nt.nLParam, nt.action == (u32)TVACT_EXPAND ? (i32)1 : (i32)0);
                if (o.nativeIsSourceList() == (i32)0)
                    {
                    w32TreeItemHeight(nh.hwndFrom, o); // the items it revealed may be taller
                    }
                }
            return (pointer)0;
            }
        if (nh.code == (u32)TVN_SELCHANGEDA)
            {
            UXOutlineView* o = (UXOutlineView* ?)(Object*)GetWindowLongPtrA(nh.hwndFrom, (i32)GWLP_USERDATA);
            if (o != (UXOutlineView*)0)
                {
                pointer hSel = SendMessageA(nh.hwndFrom, (u32)TVM_GETNEXTITEM, (pointer)TVGN_CARET, (pointer)0);
                if (hSel != (pointer)0)
                    {
                    TVITEM it;
                    w32TvitemInit(&it);
                    it.mask = (u32)(TVIF_PARAM | TVIF_HANDLE);
                    it.hItem = hSel;
                    SendMessageA(nh.hwndFrom, (u32)TVM_GETITEMA, (pointer)0, (pointer)&it);
                    i32 row = o.rowForItem(it.lParam);
                    if (row >= (i32)0)
                        {
                        i32 rr[1];
                        rr[0] = row;
                        o.applyNativeSelection(&rr[0], (i32)1);
                        }
                    }
                }
            return (pointer)0;
            }
        }
    // maybe an UPDOWN (stepper)
    if (msg == (u32)WM_VSCROLL && lp != (pointer)0)
        {
        UXStepper* stp = (UXStepper* ?)(Object*)GetWindowLongPtrA(lp, (i32)GWLP_USERDATA);
        if (stp != (UXStepper*)0)
            {
            // The up-down fires WM_VSCROLL on the arrow press AND again (SB_ENDSCROLL) on release, at the
            // same position — route only the press so the action fires once per click, not twice.
            i32 code = (i32)((u32)wp & (u32)$FFFF);
            if (code != (i32)SB_ENDSCROLL)
                {
                i32 pos = (i32)SendMessageA(lp, (u32)UDM_GETPOS32, (pointer)0, (pointer)0);
                w32ValueChanged(lp, pos);
                }
            return (pointer)0;
            }
        }
    if (msg == (u32)WM_VSCROLL)
        {
        i32 handle = (i32)0;
        for (i32 i = (i32)1; i < gW32NextHandle; i = i + (i32)1)
            {
            if (gW32Hwnds[i] == hwnd)
                {
                handle = i;
                break;
                }
            }
        if (handle != (i32)0)
            {
            i32 code = (i32)((u32)wp & (u32)$FFFF);
            i32 y = gW32ScrollY[handle];
            if (code == (i32)SB_LINEUP)
                {
                y = y - (i32)10;
                }
            else if (code == (i32)SB_LINEDOWN)
                {
                y = y + (i32)10;
                }
            else if (code == (i32)SB_PAGEUP)
                {
                y = y - (i32)50;
                }
            else if (code == (i32)SB_PAGEDOWN)
                {
                y = y + (i32)50;
                }
            else if (code == (i32)SB_THUMBPOSITION || code == (i32)SB_THUMBTRACK)
                {
                y = (i32)(((u32)wp >> (u32)16) & (u32)$FFFF);
                }
            if (y < (i32)0)
                {
                y = (i32)0;
                }
            if (y > gW32ScrollMax[handle])
                {
                y = gW32ScrollMax[handle];
                }
            gW32ScrollY[handle] = y;
            SetScrollPos(hwnd, (i32)SB_VERT, y, (i32)1);
            InvalidateRect(hwnd, (pointer)0, (i32)1);
            UpdateWindow(hwnd);
            }
        return (pointer)0;
        }
    if (msg == (u32)WM_MOUSEWHEEL)
        {
        i32 handle = (i32)0;
        for (i32 i = (i32)1; i < gW32NextHandle; i = i + (i32)1)
            {
            if (gW32Hwnds[i] == hwnd)
                {
                handle = i;
                break;
                }
            }
        if (handle != (i32)0)
            {
            i32 delta = (i32)(((u32)wp >> (u32)16) & (u32)$FFFF); // hi word of wParam...
            // ...as a SIGNED short
            if (delta >= (i32)32768)
                {
                delta = delta - (i32)65536;
                }
            // Windows convention: wheel up (delta > 0) scrolls the content up -> smaller offset.  One
            // notch (120) = three lines; the WM_VSCROLL line step is 10px, so 30px/notch.
            i32 y = gW32ScrollY[handle] - (delta / (i32)120) * (i32)30;
            if (y < (i32)0)
                {
                y = (i32)0;
                }
            if (y > gW32ScrollMax[handle])
                {
                y = gW32ScrollMax[handle];
                }
            gW32ScrollY[handle] = y;
            SetScrollPos(hwnd, (i32)SB_VERT, y, (i32)1);
            InvalidateRect(hwnd, (pointer)0, (i32)1);
            UpdateWindow(hwnd);
            }
        return (pointer)0;
        }
    // a TRACKBAR (slider) sent this, not the window bar
    if (msg == (u32)WM_HSCROLL && lp != (pointer)0)
        {
        i32 pos = (i32)SendMessageA(lp, (u32)TBM_GETPOS, (pointer)0, (pointer)0);
        w32ValueChanged(lp, pos);
        return (pointer)0;
        }
    if (msg == (u32)WM_HSCROLL)
        {
        i32 handle = (i32)0;
        for (i32 i = (i32)1; i < gW32NextHandle; i = i + (i32)1)
            {
            if (gW32Hwnds[i] == hwnd)
                {
                handle = i;
                break;
                }
            }
        if (handle != (i32)0)
            {
            i32 code = (i32)((u32)wp & (u32)$FFFF);
            i32 x = gW32ScrollX[handle];
            if (code == (i32)SB_LINEUP)
                {
                x = x - (i32)10;
                }
            else if (code == (i32)SB_LINEDOWN)
                {
                x = x + (i32)10;
                }
            else if (code == (i32)SB_PAGEUP)
                {
                x = x - (i32)50;
                }
            else if (code == (i32)SB_PAGEDOWN)
                {
                x = x + (i32)50;
                }
            else if (code == (i32)SB_THUMBPOSITION || code == (i32)SB_THUMBTRACK)
                {
                x = (i32)(((u32)wp >> (u32)16) & (u32)$FFFF);
                }
            if (x < (i32)0)
                {
                x = (i32)0;
                }
            if (x > gW32ScrollMaxX[handle])
                {
                x = gW32ScrollMaxX[handle];
                }
            gW32ScrollX[handle] = x;
            SetScrollPos(hwnd, (i32)SB_HORZ, x, (i32)1);
            InvalidateRect(hwnd, (pointer)0, (i32)1);
            UpdateWindow(hwnd);
            }
        return (pointer)0;
        }
    // A system setting changed, told to every top-level window; one of them is the light/dark switch
    // ("ImmersiveColorSet"), and UXApplication asks again and tells the app only if it changed.
    if (msg == (u32)WM_SETTINGCHANGE)
        {
        uxReducedMotionChanged(); // "Show animations" may be what changed
        uxAppearanceChanged();
        w32DarkFrames(); // the frames follow the system's (unless the app chose its own)
        }
    // NB: no PostQuitMessage on WM_DESTROY — that quit the whole app when ANY window closed (a secondary
    // window like the colour picker would terminate the program).  The app decides when to quit (last
    // window -> UXApplication.closeWindow -> stop), and windowDestroy posts the quit only when none remain.
    return DefWindowProcA(hwnd, msg, wp, lp);
    }

// ── the dark title bar ──────────────────────────────────────────────────────
// A window's frame (title bar, borders) is dark when the app is: DWM's immersive dark mode attribute,
// 20 from Windows 10 20H1 and 19 before it.  dwmapi is loaded by name, so an executable still starts
// where it is missing (Wine without it, older Windows), and a frame there stays light.
typedef i32 W32DwmSetWindowAttributeFn(pointer hwnd, u32 attr, pointer value, u32 size);
W32DwmSetWindowAttributeFn* gW32DwmSet;
bool gW32DwmTried;
i32 gW32DarkFrame[64]; // per window: -1 not set, else the value DWM took (0 light, 1 dark)
i32 gW32DarkFrameHr[64]; // per window: what DWM answered last (0 = S_OK)
void w32DarkFrame(i32 handle, pointer hwnd, bool dark)
    {
    if (!gW32DwmTried)
        {
        gW32DwmTried = true;
        pointer m = LoadLibraryA("dwmapi.dll");
        gW32DwmSet = m != (pointer)0 ? (W32DwmSetWindowAttributeFn*)GetProcAddress(m, (u8*)"DwmSetWindowAttribute")
                                     : (W32DwmSetWindowAttributeFn*)0;
        }
    if (hwnd == (pointer)0 || handle <= (i32)0 || handle >= (i32)64)
        {
        return;
        }
    gW32DarkFrame[handle] = (i32)-1;
    if (gW32DwmSet == (W32DwmSetWindowAttributeFn*)0)
        {
        gW32DarkFrameHr[handle] = (i32)-1;
        return;
        }
    i32 v = dark ? (i32)1 : (i32)0;
    i32 hr = gW32DwmSet(hwnd, (u32)20, (pointer)&v, (u32)4); // DWMWA_USE_IMMERSIVE_DARK_MODE
    if (hr != (i32)0)
        {
        hr = gW32DwmSet(hwnd, (u32)19, (pointer)&v, (u32)4); // its number before 20H1
        }
    gW32DarkFrameHr[handle] = hr;
    if (hr == (i32)0)
        {
        gW32DarkFrame[handle] = v;
        }
    }
// Every open window's frame, to the app's appearance as it is now.
void w32DarkFrames(void)
    {
    bool dark = uxAskDarkAppearance();
    for (i32 i = (i32)1; i < gW32NextHandle && i < (i32)64; i = i + (i32)1)
        {
        if (gW32Hwnds[i] != (pointer)0)
            {
            w32DarkFrame(i, gW32Hwnds[i], dark);
            }
        }
    }
// For tests: the value a window's frame took (-1 none) and what DWM answered.
i32 ux_w32_test_dark_frame(i32 handle)
    {
    return handle > (i32)0 && handle < (i32)64 ? gW32DarkFrame[handle] : (i32)-1;
    }
i32 ux_w32_test_dark_frame_hr(i32 handle)
    {
    return handle > (i32)0 && handle < (i32)64 ? gW32DarkFrameHr[handle] : (i32)-1;
    }

// ── the input shield (UXKindShield) ─────────────────────────────────────────
// A child window covering a region, kept top of the sibling z-order, whose only
// job is to take the press and hand it to the parent -- so a click on a design
// surface reaches the toolkit instead of operating the BUTTON under it.
//
// It paints NOTHING (a null class brush, and WM_ERASEBKGND answered "done"), so
// the real controls underneath still show: what is intercepted is the input,
// not the rendering.  The forwarding is the same translation the scroll
// container above does -- child client coords back into the parent's client
// space, which is where the shadow tree's absolute frames live -- and then the
// window's ordinary dispatchMouse hit-tests it like any other click.
//
// NOT VERIFIED ON REAL WINDOWS: written against the Win32 documentation and the
// scroll container's proven pattern, and exercised only as far as wine goes.
// When a Windows box is next to hand, run the appkit-shield scenario here: a
// click on a shielded native button must reach the toolkit and must NOT fire
// the button.
pointer gW32Shield[64]; // the shield child per window handle, so it can be re-raised
pointer UXShield32Proc(pointer hwnd, u32 msg, pointer wp, pointer lp)
    {
    // transparent: leave what is beneath
    if (msg == (u32)WM_ERASEBKGND)
        {
        return (pointer)1;
        }
    if (msg == (u32)WM_LBUTTONDOWN)
        {
        UXView* sh = (UXView* ?)(Object*)GetWindowLongPtrA(hwnd, (i32)GWLP_USERDATA);
        pointer par = GetParent(hwnd);
        if (sh != (UXView*)0 && par != (pointer)0)
            {
            u32 lpw = (u32)lp;
            UXRect a = sh.absoluteFrame();
            i32 x = (i32)(i16)lpw + (i32)a.x;
            i32 y = (i32)(i16)(lpw >> (u32)16) + (i32)a.y;
            PostMessageA(par, (u32)WM_LBUTTONDOWN, wp,
                         (pointer)(((u32)y << (u32)16) | ((u32)x & (u32)$FFFF)));
            }
        return (pointer)0;
        }
    return DefWindowProcA(hwnd, msg, wp, lp);
    }

// ── the GL surface (UXKindGLView) ───────────────────────────────────────────
// The seam's split, exactly as on AppKit: this driver owns the SURFACE -- the child
// window, its device context, the pixel format, the swap -- and the app owns the
// renderer.  A GL view that never asks for a context costs nothing: no surface is made
// until the view is realized and no context until makeGL.
//
// THE LOADER LIVES HERE, and that is the whole reason glProc() is on the seam.  The
// toolchain's Win64 import map carries the GDI and USER entry points but NOT opengl32's
// wgl*, and an import that is not in the map does not link.  So the library is opened at
// run time and the entry points are resolved by name -- which is how a GL program finds
// them on this platform in any case, and which keeps the platform out of the renderer.
pointer gW32GlLib;       // opengl32.dll, opened on the first GL view
pointer gW32GlPeer[8];   // the neutral view pointer -> its surface
pointer gW32GlHwnd[8];
pointer gW32GlDc[8];     // the surface's own device context (CS_OWNDC: stable for its life)
pointer gW32GlCtx[8];
i32 gW32GlCount;
i32 gW32GlSwap = (i32)1; // 1 = the swap waits for the display (glSetSwapInterval)
pointer gW32WglCreate;   // wglCreateContext
pointer gW32WglMakeCur;  // wglMakeCurrent
pointer gW32WglDeleteCtx;
pointer gW32WglGetProc;
pointer gW32WglCreateAttribs; // wglCreateContextAttribsARB, or 0 (the core-profile request)
pointer gW32WglSwapInterval;  // wglSwapIntervalEXT, or 0
pointer gW32GlViewport;       // glViewport, resolved with the rest
pointer gW32GlGetInt;         // glGetIntegerv: the GPU's size limits
i32 gW32GlTestMax;            // a test's lower limit on the drawable (0 = the GPU's own)

typedef pointer WglCreateFn(pointer hdc);
typedef pointer WglCreateAttribsFn(pointer hdc, pointer share, i32* attribs);
typedef pointer WglMakeCurFn(pointer hdc, pointer ctx);
typedef i32 WglDeleteCtxFn(pointer ctx);
typedef pointer WglGetProcFn(u8* name);
typedef i32 WglSwapIntervalFn(i32 interval);
typedef void GlViewportFn(i32 x, i32 y, i32 w, i32 h);
typedef void GlGetIntFn(u32 pname, i32* out);

// ── the offscreen surface (the one-surface model, as on AppKit) ───────────────────────────
// The GL never draws to the screen.  It renders into a framebuffer object the driver owns -- the
// renderer's default framebuffer, so it does not know -- and presentGL reads the frame back into a
// bottom-up DIB, which the paint pass blits with StretchDIBits where the GL view sits, in tree
// order.  So a 2-D view after the map in the tree is painted OVER it.  As a visible child window
// it could not be: Windows clips a parent's painting around its children, so nothing the toolkit
// draws can land on the map at all.  The child window stays, HIDDEN, because the pixel format and
// the context belong to a window; a GL with no framebuffer objects keeps it visible and swaps, the
// old plane, rather than draw nothing.
u32 gW32GlFbo[8];
u32 gW32GlRb[8];
pointer gW32GlPx[8];      // the last presented frame, BGRA, bottom-up
i32 gW32GlPW[8];          // its size in pixels
i32 gW32GlPH[8];
i32 gW32GlOff[8];         // 1 = offscreen (hidden child, blitted); 0 = the visible child plane
pointer gW32GenFb;        // glGenFramebuffers ... resolved once, core name or the EXT one
pointer gW32BindFb;
pointer gW32DelFb;
pointer gW32GenRb;
pointer gW32BindRb;
pointer gW32DelRb;
pointer gW32RbStorage;
pointer gW32FbRb;
pointer gW32FbStatus;
pointer gW32ReadPx;
pointer gW32StretchDIBits; // gdi32, by name: it is not in the toolchain's import map
i32 gW32FboTried;
pointer gW32SaveDC;          // a view's clip, by name like the rest: SaveDC / IntersectClipRect / RestoreDC
pointer gW32RestoreDC;
pointer gW32IntersectClip;
typedef i32 W32SaveDCFn(pointer hdc);
typedef i32 W32RestoreDCFn(pointer hdc, i32 n);
typedef i32 W32IntersectClipFn(pointer hdc, i32 l, i32 t, i32 r, i32 b);
typedef void W32GlGenFn(i32 n, u32* out);
typedef void W32GlBindFn(u32 target, u32 id);
typedef void W32GlRbStorageFn(u32 target, u32 fmt, i32 w, i32 h);
typedef void W32GlFbRbFn(u32 target, u32 att, u32 rbtarget, u32 rb);
typedef u32 W32GlStatusFn(u32 target);
typedef void W32GlReadPixelsFn(i32 x, i32 y, i32 w, i32 h, u32 fmt, u32 type, pointer px);
typedef i32 W32StretchDIBitsFn(pointer hdc, i32 xd, i32 yd, i32 wd, i32 hd, i32 xs, i32 ys, i32 ws,
                               i32 hs, pointer bits, pointer bmi, u32 usage, u32 rop);
struct W32BmiHeader
    {
    u32 biSize;
    i32 biWidth;
    i32 biHeight;
    u16 biPlanes;
    u16 biBitCount;
    u32 biCompression;
    u32 biSizeImage;
    i32 biXPelsPerMeter;
    i32 biYPelsPerMeter;
    u32 biClrUsed;
    u32 biClrImportant;
    }

// ── printing a picture (UXPrint.view) ───────────────────────────────────────
// The print dialog (PrintDlg) gives a printer's device context, and the picture goes onto one page
// through GDI: scaled to fit the printable area, keeping its aspect, at its top left, as GTK and AppKit
// place it.  The calls are loaded by name (the toolchain's import map has neither the print dialog nor
// the document calls).  Saved to a PDF with no dialog, the toolkit writes the file itself (UXPDF):
// Windows saves a PDF only through a printer, which may not be installed.
typedef i32 W32PrintDlgFn(pointer pd);
typedef u32 W32CommDlgErrFn();
typedef pointer W32CreateDCFn(u8* driver, u8* device, pointer port, pointer devmode);
typedef i32 W32StartDocFn(pointer hdc, pointer docinfo);
typedef i32 W32HdcFn(pointer hdc);
typedef i32 W32DevCapsFn(pointer hdc, i32 index);
typedef i32 W32StretchModeFn(pointer hdc, i32 mode);
typedef pointer W32GlobalFreeFn(pointer h);
W32PrintDlgFn* gW32PrintDlg;
W32CommDlgErrFn* gW32CommDlgErr;
W32CreateDCFn* gW32CreateDC;
W32StartDocFn* gW32StartDoc;
W32HdcFn* gW32StartPage;
W32HdcFn* gW32EndPage;
W32HdcFn* gW32EndDoc;
W32HdcFn* gW32AbortDoc;
W32DevCapsFn* gW32DevCaps;
W32StretchModeFn* gW32StretchMode;
W32StretchDIBitsFn* gW32PrintBlit;
W32GlobalFreeFn* gW32GlobalFree;
bool gW32PrintLoaded;
// Tests only: print to this printer, into this file, with no dialog (both 0 in an app).
u8* gW32TestPrinter;
u8* gW32TestPrintOutput;
bool w32PrintLoad()
    {
    if (!gW32PrintLoaded)
        {
        gW32PrintLoaded = true;
        pointer cd = LoadLibraryA("comdlg32.dll");
        pointer gdi = LoadLibraryA("gdi32.dll");
        pointer k32 = LoadLibraryA("kernel32.dll");
        if (cd != (pointer)0)
            {
            gW32PrintDlg = (W32PrintDlgFn*)GetProcAddress(cd, (u8*)"PrintDlgA");
            gW32CommDlgErr = (W32CommDlgErrFn*)GetProcAddress(cd, (u8*)"CommDlgExtendedError");
            }
        if (gdi != (pointer)0)
            {
            gW32CreateDC = (W32CreateDCFn*)GetProcAddress(gdi, (u8*)"CreateDCA");
            gW32StartDoc = (W32StartDocFn*)GetProcAddress(gdi, (u8*)"StartDocA");
            gW32StartPage = (W32HdcFn*)GetProcAddress(gdi, (u8*)"StartPage");
            gW32EndPage = (W32HdcFn*)GetProcAddress(gdi, (u8*)"EndPage");
            gW32EndDoc = (W32HdcFn*)GetProcAddress(gdi, (u8*)"EndDoc");
            gW32AbortDoc = (W32HdcFn*)GetProcAddress(gdi, (u8*)"AbortDoc");
            gW32DevCaps = (W32DevCapsFn*)GetProcAddress(gdi, (u8*)"GetDeviceCaps");
            gW32StretchMode = (W32StretchModeFn*)GetProcAddress(gdi, (u8*)"SetStretchBltMode");
            gW32PrintBlit = (W32StretchDIBitsFn*)GetProcAddress(gdi, (u8*)"StretchDIBits");
            }
        if (k32 != (pointer)0)
            {
            gW32GlobalFree = (W32GlobalFreeFn*)GetProcAddress(k32, (u8*)"GlobalFree");
            }
        }
    return gW32PrintDlg != (W32PrintDlgFn*)0 && gW32CreateDC != (W32CreateDCFn*)0 && gW32StartDoc != (W32StartDocFn*)0
           && gW32StartPage != (W32HdcFn*)0 && gW32EndPage != (W32HdcFn*)0 && gW32EndDoc != (W32HdcFn*)0
           && gW32AbortDoc != (W32HdcFn*)0 && gW32DevCaps != (W32DevCapsFn*)0 && gW32StretchMode != (W32StretchModeFn*)0
           && gW32PrintBlit != (W32StretchDIBitsFn*)0;
    }
void w32PutPtr(u8* b, i32 off, pointer v)
    {
    *(pointer*)(b + off) = v;
    }
// One page holding the picture, on a printer's device context: 1 printed, -1 failed.  output (non-0)
// sends the job to that file (DOCINFO's lpszOutput), as a test does with a PDF printer.
i32 w32PrintPicture(pointer hdc, u8* rgba, i32 w, i32 h, u8* title, u8* output)
    {
    u8 di[40]; // DOCINFOA, 64-bit layout
    for (i32 i = (i32)0; i < (i32)40; i = i + (i32)1)
        {
        di[i] = (u8)0;
        }
    *(i32*)&di[0] = (i32)40;
    w32PutPtr(&di[0], (i32)8, (pointer)(title != (u8*)0 ? title : (u8*)"UXKit"));
    w32PutPtr(&di[0], (i32)16, (pointer)output);
    if (gW32StartDoc(hdc, (pointer)&di[0]) <= (i32)0)
        {
        return (i32)-1;
        }
    if (gW32StartPage(hdc) <= (i32)0)
        {
        gW32AbortDoc(hdc);
        return (i32)-1;
        }
    i32 pw = gW32DevCaps(hdc, (i32)8);  // HORZRES: the printable width, in device pixels
    i32 ph = gW32DevCaps(hdc, (i32)10); // VERTRES
    i32 dw = pw;
    i32 dh = (i32)((i64)h * (i64)pw / (i64)w);
    if (dh > ph)
        {
        dh = ph;
        dw = (i32)((i64)w * (i64)ph / (i64)h);
        }
    // a top-down 32-bit DIB, B G R x, composited onto white (paper has no alpha)
    u32 n = (u32)w * (u32)h;
    u8* bgra = new u8[n * (u32)4];
    for (u32 i = (u32)0; i < n; i = i + (u32)1)
        {
        u32 a = (u32)rgba[i * (u32)4 + (u32)3];
        for (u32 c = (u32)0; c < (u32)3; c = c + (u32)1)
            {
            u32 v = (u32)rgba[i * (u32)4 + c];
            bgra[i * (u32)4 + (u32)2 - c] = (u8)((v * a + (u32)255 * ((u32)255 - a) + (u32)127) / (u32)255);
            }
        bgra[i * (u32)4 + (u32)3] = (u8)0;
        }
    W32BmiHeader bmi;
    u8* z = (u8*)&bmi;
    for (i32 i = (i32)0; i < (i32)40; i = i + (i32)1)
        {
        z[i] = (u8)0;
        }
    bmi.biSize = (u32)40;
    bmi.biWidth = w;
    bmi.biHeight = (i32)0 - h;
    bmi.biPlanes = (u16)1;
    bmi.biBitCount = (u16)32;
    gW32StretchMode(hdc, (i32)4); // HALFTONE: a scaled picture, not dropped pixels
    i32 lines = gW32PrintBlit(hdc, (i32)0, (i32)0, dw, dh, (i32)0, (i32)0, w, h, (pointer)bgra, (pointer)&bmi, (u32)0,
                              (u32)$00CC0020); // DIB_RGB_COLORS, SRCCOPY
    _coder_free((pointer)bgra);
    if (lines <= (i32)0 || gW32EndPage(hdc) <= (i32)0)
        {
        gW32AbortDoc(hdc);
        return (i32)-1;
        }
    return gW32EndDoc(hdc) > (i32)0 ? (i32)1 : (i32)-1;
    }
// The print dialog, then the picture on the printer chosen: 1 printed, 0 cancelled, -1 failed.
i32 w32PrintWithDialog(u8* rgba, i32 w, i32 h, u8* title)
    {
    if (gW32TestPrinter != (u8*)0) // a gate: straight to the printer named, no dialog
        {
        pointer tdc = gW32CreateDC((u8*)"WINSPOOL", gW32TestPrinter, (pointer)0, (pointer)0);
        if (tdc == (pointer)0)
            {
            return (i32)-1;
            }
        i32 tr = w32PrintPicture(tdc, rgba, w, h, title, gW32TestPrintOutput);
        DeleteDC(tdc);
        return tr;
        }
    u8 pd[120]; // PRINTDLGA, 64-bit layout
    for (i32 i = (i32)0; i < (i32)120; i = i + (i32)1)
        {
        pd[i] = (u8)0;
        }
    *(u32*)&pd[0] = (u32)120;
    w32PutPtr(&pd[0], (i32)8, gW32Hwnds[(i32)1]);
    u32 flags = (u32)$0100 | (u32)$0004 | (u32)$0008 | (u32)$00040000; // RETURNDC, NOSELECTION, NOPAGENUMS, the copies the driver makes
    if (gW32TestDialogHook != (pointer)0)
        {
        flags = flags | (u32)$1000; // PD_ENABLEPRINTHOOK
        w32PutPtr(&pd[0], (i32)72, gW32TestDialogHook);
        }
    *(u32*)&pd[40] = flags;
    *(u16*)&pd[48] = (u16)1; // nMinPage
    *(u16*)&pd[50] = (u16)1; // nMaxPage
    *(u16*)&pd[52] = (u16)1; // nCopies
    i32 r = (i32)0;
    if (gW32PrintDlg((pointer)&pd[0]) == (i32)0)
        {
        // cancelled, or no dialog at all (no printer installed): CommDlgExtendedError tells them apart
        u32 err = gW32CommDlgErr != (W32CommDlgErrFn*)0 ? gW32CommDlgErr() : (u32)0;
        r = err == (u32)0 ? (i32)0 : (i32)-1;
        }
    else
        {
        pointer hdc = *(pointer*)&pd[32];
        r = hdc != (pointer)0 ? w32PrintPicture(hdc, rgba, w, h, title, (u8*)0) : (i32)-1;
        if (hdc != (pointer)0)
            {
            DeleteDC(hdc);
            }
        }
    if (gW32GlobalFree != (W32GlobalFreeFn*)0)
        {
        pointer dm = *(pointer*)&pd[16];
        pointer dn = *(pointer*)&pd[24];
        if (dm != (pointer)0)
            {
            gW32GlobalFree(dm);
            }
        if (dn != (pointer)0)
            {
            gW32GlobalFree(dn);
            }
        }
    return r;
    }

// The print dialog for a page (UXPrint.html), which WebView2 then prints: the printer chosen (its name
// into name, up to 256 bytes) and the copies.  1 chosen, 0 cancelled, -1 no dialog (no printer).
i32 w32PrintAsk(u8* name, i32* copies)
    {
    name[0] = (u8)0;
    copies[0] = (i32)1;
    if (gW32TestPrinter != (u8*)0) // a gate: the printer named, no dialog
        {
        i32 k = (i32)0;
        while (k < (i32)255 && gW32TestPrinter[k] != (u8)0)
            {
            name[k] = gW32TestPrinter[k];
            k = k + (i32)1;
            }
        name[k] = (u8)0;
        return (i32)1;
        }
    u8 pd[120]; // PRINTDLGA, 64-bit layout
    for (i32 i = (i32)0; i < (i32)120; i = i + (i32)1)
        {
        pd[i] = (u8)0;
        }
    *(u32*)&pd[0] = (u32)120;
    w32PutPtr(&pd[0], (i32)8, gW32Hwnds[(i32)1]);
    u32 flags = (u32)$0004 | (u32)$0008 | (u32)$00040000; // NOSELECTION, NOPAGENUMS, the copies in the DEVMODE
    if (gW32TestDialogHook != (pointer)0)
        {
        flags = flags | (u32)$1000; // PD_ENABLEPRINTHOOK
        w32PutPtr(&pd[0], (i32)72, gW32TestDialogHook);
        }
    *(u32*)&pd[40] = flags;
    *(u16*)&pd[48] = (u16)1;
    *(u16*)&pd[50] = (u16)1;
    *(u16*)&pd[52] = (u16)1;
    i32 r = (i32)1;
    if (gW32PrintDlg((pointer)&pd[0]) == (i32)0)
        {
        u32 err = gW32CommDlgErr != (W32CommDlgErrFn*)0 ? gW32CommDlgErr() : (u32)0;
        r = err == (u32)0 ? (i32)0 : (i32)-1;
        }
    pointer dm = *(pointer*)&pd[16];
    pointer dn = *(pointer*)&pd[24];
    if (r == (i32)1 && dn != (pointer)0)
        {
        u8* names = (u8*)GlobalLock(dn); // DEVNAMES: offsets (in characters) to the driver, device, port
        if (names != (u8*)0)
            {
            u8* dev = names + (i32)*(u16*)(names + (i32)2);
            i32 k = (i32)0;
            while (k < (i32)255 && dev[k] != (u8)0)
                {
                name[k] = dev[k];
                k = k + (i32)1;
                }
            name[k] = (u8)0;
            GlobalUnlock(dn);
            }
        }
    if (r == (i32)1 && dm != (pointer)0)
        {
        u8* mode = (u8*)GlobalLock(dm); // DEVMODEA: dmCopies at 54
        if (mode != (u8*)0)
            {
            i32 c = (i32)*(i16*)(mode + (i32)54);
            copies[0] = c > (i32)0 ? c : (i32)1;
            GlobalUnlock(dm);
            }
        }
    if (gW32GlobalFree != (W32GlobalFreeFn*)0)
        {
        if (dm != (pointer)0)
            {
            gW32GlobalFree(dm);
            }
        if (dn != (pointer)0)
            {
            gW32GlobalFree(dn);
            }
        }
    if (r == (i32)1 && name[0] == (u8)0)
        {
        r = (i32)-1;
        }
    return r;
    }
void uxW32PrintDone(i32 job, i32 result)
    {
    UXPrint.finished(job, result);
    }

// The window snapshot's GDI and user32 calls, by name like StretchDIBits.
pointer gW32CreateDIBSection;
pointer gW32BitBlt;
i32 gW32SnapLoaded;
i32 gW32UnderWine; // Wine keeps a surface per window, and its controls ignore WM_PRINT
pointer gW32GetWindow;
pointer gW32IsVisible;
typedef pointer W32GetWindowFn(pointer hwnd, u32 cmd);
typedef i32 W32IsVisibleFn(pointer hwnd);
typedef pointer W32CreateDIBSectionFn(pointer hdc, pointer bmi, u32 usage, pointer* bits, pointer section, u32 offset);
typedef i32 W32BitBltFn(pointer hdc, i32 x, i32 y, i32 w, i32 h, pointer src, i32 sx, i32 sy, u32 rop);
void w32_snap_load(void)
    {
    if (gW32SnapLoaded != (i32)0)
        {
        return;
        }
    gW32SnapLoaded = (i32)1;
    pointer gdi = LoadLibraryA("gdi32.dll");
    pointer usr = LoadLibraryA("user32.dll");
    if (gdi != (pointer)0)
        {
        gW32CreateDIBSection = GetProcAddress(gdi, (u8*)"CreateDIBSection");
        gW32BitBlt = GetProcAddress(gdi, (u8*)"BitBlt");
        }
    if (usr != (pointer)0)
        {
        gW32GetWindow = GetProcAddress(usr, (u8*)"GetWindow");
        gW32IsVisible = GetProcAddress(usr, (u8*)"IsWindowVisible");
        }
    pointer nt = LoadLibraryA("ntdll.dll");
    gW32UnderWine = nt != (pointer)0 && GetProcAddress(nt, (u8*)"wine_get_version") != (pointer)0 ? (i32)1 : (i32)0;
    }
// Each visible child window printed into its own bitmap and copied into `out` (root's client, cw x
// ch words) at its place: WM_PRINT, which every control answers by painting itself (its children
// too) into the DC it is given.  The compositor's copy (PrintWindow's full content) was the source
// once, but for a window made a moment ago it holds nothing yet, or black.  The bitmap starts as a
// marker whose alpha byte GDI never writes, and only what the child painted is copied, so a window
// that paints nothing (the click shield) leaves the render under it.  The GL surface is in the
// render already.
void w32PrintChildren(pointer root, u32* out, i32 cw, i32 ch)
    {
    if (gW32GetWindow == (pointer)0 || gW32IsVisible == (pointer)0)
        {
        return;
        }
    W32GetWindowFn* gw = (W32GetWindowFn*)gW32GetWindow;
    W32IsVisibleFn* vis = (W32IsVisibleFn*)gW32IsVisible;
    W32CreateDIBSectionFn* mk = (W32CreateDIBSectionFn*)gW32CreateDIBSection;
    u32 marker = (u32)$01FF00FF;
    pointer c = gw(root, (u32)5); // GW_CHILD
    while (c != (pointer)0)
        {
        RECT wr;
        GetWindowRect(c, (pointer)&wr);
        i32 w = wr.right - wr.left;
        i32 h = wr.bottom - wr.top;
        u8 cls[16];
        GetClassNameA(c, (pointer)&cls[(i32)0], (i32)16);
        if (vis(c) != (i32)0 && w > (i32)0 && h > (i32)0 && !w32Same(&cls[(i32)0], (u8*)"UXGl32"))
            {
            POINT tl;
            tl.x = wr.left;
            tl.y = wr.top;
            ScreenToClient(root, (pointer)&tl);
            W32BmiHeader bmi;
            u8* z = (u8*)&bmi;
            for (i32 i = (i32)0; i < (i32)40; i = i + (i32)1)
                {
                z[i] = (u8)0;
                }
            bmi.biSize = (u32)40;
            bmi.biWidth = w;
            bmi.biHeight = (i32)0 - h; // top-down
            bmi.biPlanes = (u16)1;
            bmi.biBitCount = (u16)32;
            pointer bits = (pointer)0;
            pointer dib = mk((pointer)0, (pointer)&bmi, (u32)0, &bits, (pointer)0, (u32)0);
            if (dib != (pointer)0 && bits != (pointer)0)
                {
                pointer mem = CreateCompatibleDC((pointer)0);
                pointer old = SelectObject(mem, dib);
                u32* px = (u32*)bits;
                for (i32 q = (i32)0; q < w * h; q = q + (i32)1)
                    {
                    px[q] = marker;
                    }
                SendMessageA(c, (u32)WM_PRINT, mem, (pointer)(PRF_NONCLIENT | PRF_CLIENT | PRF_ERASEBKGND | PRF_CHILDREN));
                if (((u32)(u64)GetWindowLongPtrA(c, (i32)GWL_EXSTYLE) & (u32)WS_EX_CLIENTEDGE) != (u32)0)
                    {
                    w32FieldEdge(c, mem);
                    }
                for (i32 y = (i32)0; y < h; y = y + (i32)1)
                    {
                    for (i32 x = (i32)0; x < w; x = x + (i32)1)
                        {
                        i32 ox = tl.x + x;
                        i32 oy = tl.y + y;
                        if (ox >= (i32)0 && oy >= (i32)0 && ox < cw && oy < ch && px[y * w + x] != marker)
                            {
                            out[oy * cw + ox] = px[y * w + x];
                            }
                        }
                    }
                SelectObject(mem, old);
                DeleteDC(mem);
                }
            if (dib != (pointer)0)
                {
                DeleteObject(dib);
                }
            }
        c = gw(c, (u32)2); // GW_HWNDNEXT
        }
    }

// Open opengl32 and resolve what the DRIVER needs.  wglGetProcAddress is the documented way
// to reach the extension entry points (the core-profile request, the swap interval); the
// base ones opengl32 exports by name and GetProcAddress finds them.
void w32_gl_load(void)
    {
    if (gW32GlLib != (pointer)0)
        {
        return;
        }
    gW32GlLib = LoadLibraryA("opengl32.dll");
    if (gW32GlLib == (pointer)0)
        {
        return;
        }
    gW32WglCreate = GetProcAddress(gW32GlLib, (u8*)"wglCreateContext");
    gW32WglMakeCur = GetProcAddress(gW32GlLib, (u8*)"wglMakeCurrent");
    gW32WglDeleteCtx = GetProcAddress(gW32GlLib, (u8*)"wglDeleteContext");
    gW32WglGetProc = GetProcAddress(gW32GlLib, (u8*)"wglGetProcAddress");
    gW32GlViewport = GetProcAddress(gW32GlLib, (u8*)"glViewport");
    gW32GlGetInt = GetProcAddress(gW32GlLib, (u8*)"glGetIntegerv");
    if (gW32WglGetProc != (pointer)0)
        {
        WglGetProcFn* g = (WglGetProcFn*)gW32WglGetProc;
        gW32WglCreateAttribs = g((u8*)"wglCreateContextAttribsARB");
        gW32WglSwapInterval = g((u8*)"wglSwapIntervalEXT");
        }
    }

i32 w32_gl_find(pointer peer)
    {
    for (i32 i = (i32)0; i < gW32GlCount; i = i + (i32)1)
        {
        if (gW32GlPeer[i] == peer)
            {
            return i;
            }
        }
    return (i32)-1;
    }

// The viewport belongs to the driver here as it does everywhere: it is the drawable's size
// in pixels, and on this backend the client rect IS in pixels (there is no point/pixel
// split to reconcile).  Called when the context is made and again whenever the surface
// moves or resizes, so a renderer never sets one and never asks what it is.
void w32_gl_viewport(pointer peer)
    {
    i32 i = w32_gl_find(peer);
    if (i < (i32)0 || gW32GlCtx[i] == (pointer)0 || gW32GlViewport == (pointer)0 || gW32WglMakeCur == (pointer)0)
        {
        return;
        }
    WglMakeCurFn* mc = (WglMakeCurFn*)gW32WglMakeCur;
    if (mc(gW32GlDc[i], gW32GlCtx[i]) == (pointer)0)
        {
        return;
        }
    RECT r;
    r.left = (i32)0;
    r.top = (i32)0;
    r.right = (i32)0;
    r.bottom = (i32)0;
    GetClientRect(gW32GlHwnd[i], (pointer)&r);
    i32 w = r.right - r.left;
    i32 hh = r.bottom - r.top;
    // Offscreen, the drawable is the framebuffer, which may have been clamped below the view's size.
    if (gW32GlOff[i] != (i32)0 && gW32GlPW[i] > (i32)0)
        {
        w = gW32GlPW[i];
        hh = gW32GlPH[i];
        }
    if (w < (i32)1)
        {
        w = (i32)1;
        }
    if (hh < (i32)1)
        {
        hh = (i32)1;
        }
    GlViewportFn* vp = (GlViewportFn*)gW32GlViewport;
    vp((i32)0, (i32)0, w, hh);
    }

// An extension entry point by its core name, or its EXT name (a 2.1 context has only the latter).
pointer w32_gl_ext(u8* core, u8* ext)
    {
    pointer p = (pointer)0;
    if (gW32WglGetProc != (pointer)0)
        {
        WglGetProcFn* g = (WglGetProcFn*)gW32WglGetProc;
        p = g(core);
        if (p == (pointer)0)
            {
            p = g(ext);
            }
        }
    return p;
    }
// The framebuffer entry points, resolved once with a context current (wglGetProcAddress needs one).
void w32_gl_fbo_load(void)
    {
    if (gW32FboTried != (i32)0)
        {
        return;
        }
    gW32FboTried = (i32)1;
    gW32GenFb = w32_gl_ext((u8*)"glGenFramebuffers", (u8*)"glGenFramebuffersEXT");
    gW32BindFb = w32_gl_ext((u8*)"glBindFramebuffer", (u8*)"glBindFramebufferEXT");
    gW32DelFb = w32_gl_ext((u8*)"glDeleteFramebuffers", (u8*)"glDeleteFramebuffersEXT");
    gW32GenRb = w32_gl_ext((u8*)"glGenRenderbuffers", (u8*)"glGenRenderbuffersEXT");
    gW32BindRb = w32_gl_ext((u8*)"glBindRenderbuffer", (u8*)"glBindRenderbufferEXT");
    gW32DelRb = w32_gl_ext((u8*)"glDeleteRenderbuffers", (u8*)"glDeleteRenderbuffersEXT");
    gW32RbStorage = w32_gl_ext((u8*)"glRenderbufferStorage", (u8*)"glRenderbufferStorageEXT");
    gW32FbRb = w32_gl_ext((u8*)"glFramebufferRenderbuffer", (u8*)"glFramebufferRenderbufferEXT");
    gW32FbStatus = w32_gl_ext((u8*)"glCheckFramebufferStatus", (u8*)"glCheckFramebufferStatusEXT");
    gW32ReadPx = GetProcAddress(gW32GlLib, (u8*)"glReadPixels");
    pointer gdi = LoadLibraryA("gdi32.dll");
    if (gdi != (pointer)0)
        {
        gW32StretchDIBits = GetProcAddress(gdi, (u8*)"StretchDIBits");
        }
    }
i32 w32_gl_has_fbo(void)
    {
    return gW32GenFb != (pointer)0 && gW32BindFb != (pointer)0 && gW32GenRb != (pointer)0 && gW32BindRb != (pointer)0
        && gW32RbStorage != (pointer)0 && gW32FbRb != (pointer)0 && gW32FbStatus != (pointer)0
        && gW32ReadPx != (pointer)0 && gW32StretchDIBits != (pointer)0 ? (i32)1 : (i32)0;
    }
void w32_gl_free_offscreen(i32 i)
    {
    if (gW32GlFbo[i] != (u32)0 && gW32DelFb != (pointer)0)
        {
        W32GlGenFn* d = (W32GlGenFn*)gW32DelFb; // same shape: (n, ids)
        d((i32)1, &gW32GlFbo[i]);
        }
    if (gW32GlRb[i] != (u32)0 && gW32DelRb != (pointer)0)
        {
        W32GlGenFn* d = (W32GlGenFn*)gW32DelRb;
        d((i32)1, &gW32GlRb[i]);
        }
    if (gW32GlPx[i] != (pointer)0)
        {
        free(gW32GlPx[i]);
        }
    gW32GlFbo[i] = (u32)0;
    gW32GlRb[i] = (u32)0;
    gW32GlPx[i] = (pointer)0;
    gW32GlPW[i] = (i32)0;
    gW32GlPH[i] = (i32)0;
    }
// The largest drawable the current context can render: a renderbuffer and a viewport must both
// hold it (GL_MAX_RENDERBUFFER_SIZE, GL_MAX_VIEWPORT_DIMS), and the texture limit is the one an old
// integrated GPU runs out of first (GL_MAX_TEXTURE_SIZE).  0 = unknown.
i32 w32_gl_max_px()
    {
    i32 m = (i32)0;
    if (gW32GlGetInt != (pointer)0)
        {
        GlGetIntFn* gi = (GlGetIntFn*)gW32GlGetInt;
        i32 v[2];
        v[0] = (i32)0;
        v[1] = (i32)0;
        gi((u32)$0D33, &v[0]); // GL_MAX_TEXTURE_SIZE
        m = v[0];
        v[0] = (i32)0;
        gi((u32)$84E8, &v[0]); // GL_MAX_RENDERBUFFER_SIZE
        if (v[0] > (i32)0 && (m <= (i32)0 || v[0] < m)) { m = v[0]; }
        v[0] = (i32)0;
        v[1] = (i32)0;
        gi((u32)$0D3A, &v[0]); // GL_MAX_VIEWPORT_DIMS
        if (v[0] > (i32)0 && (m <= (i32)0 || v[0] < m)) { m = v[0]; }
        if (v[1] > (i32)0 && (m <= (i32)0 || v[1] < m)) { m = v[1]; }
        }
    if (gW32GlTestMax > (i32)0 && (m <= (i32)0 || gW32GlTestMax < m))
        {
        m = gW32GlTestMax;
        }
    return m;
    }
// Make (or remake at the child window's client size) the framebuffer the renderer draws into, and
// leave it bound.  A size beyond the GPU's limit (a maximised window at 150-200% scaling on an old
// integrated GPU, or one stretched across two monitors) is scaled down by one factor on both sides,
// keeping the aspect; the paint's StretchDIBits stretches the frame back over the view.  1 on success; 0 = no framebuffer objects here, keep the visible plane.
i32 w32_gl_offscreen(i32 i)
    {
    w32_gl_fbo_load();
    if (w32_gl_has_fbo() == (i32)0)
        {
        return (i32)0;
        }
    RECT r;
    GetClientRect(gW32GlHwnd[i], (pointer)&r);
    i32 w = (i32)(r.right - r.left);
    i32 h = (i32)(r.bottom - r.top);
    i32 m = w32_gl_max_px();
    if (m > (i32)0 && (w > m || h > m))
        {
        if (w >= h)
            {
            h = (h * m) / w;
            w = m;
            }
        else
            {
            w = (w * m) / h;
            h = m;
            }
        }
    if (w < (i32)1) { w = (i32)1; }
    if (h < (i32)1) { h = (i32)1; }
    W32GlBindFn* bind = (W32GlBindFn*)gW32BindFb;
    if (gW32GlFbo[i] != (u32)0 && gW32GlPW[i] == w && gW32GlPH[i] == h)
        {
        bind((u32)$8D40, gW32GlFbo[i]); // GL_FRAMEBUFFER
        return (i32)1;
        }
    w32_gl_free_offscreen(i);
    W32GlGenFn* genRb = (W32GlGenFn*)gW32GenRb;
    W32GlBindFn* bindRb = (W32GlBindFn*)gW32BindRb;
    W32GlRbStorageFn* store = (W32GlRbStorageFn*)gW32RbStorage;
    W32GlGenFn* genFb = (W32GlGenFn*)gW32GenFb;
    W32GlFbRbFn* attach = (W32GlFbRbFn*)gW32FbRb;
    W32GlStatusFn* status = (W32GlStatusFn*)gW32FbStatus;
    genRb((i32)1, &gW32GlRb[i]);
    bindRb((u32)$8D41, gW32GlRb[i]);                 // GL_RENDERBUFFER
    store((u32)$8D41, (u32)$8058, w, h);             // GL_RGBA8
    genFb((i32)1, &gW32GlFbo[i]);
    bind((u32)$8D40, gW32GlFbo[i]);
    attach((u32)$8D40, (u32)$8CE0, (u32)$8D41, gW32GlRb[i]); // COLOR_ATTACHMENT0
    if (status((u32)$8D40) != (u32)$8CD5)                    // FRAMEBUFFER_COMPLETE
        {
        bind((u32)$8D40, (u32)0);
        w32_gl_free_offscreen(i);
        return (i32)0;
        }
    gW32GlPx[i] = malloc((u32)(w * h * (i32)4));
    gW32GlPW[i] = w;
    gW32GlPH[i] = h;
    return (i32)1;
    }
// Paint a GL view's last presented frame into the paint in flight, at (x,y,w,h).  1 if it drew.
i32 w32_gl_blit(pointer peer, i32 x, i32 y, i32 w, i32 h)
    {
    i32 i = w32_gl_find(peer);
    if (i < (i32)0 || gW32GlOff[i] == (i32)0 || gW32GlPx[i] == (pointer)0 || gW32CurHdc == (pointer)0)
        {
        return (i32)0;
        }
    W32BmiHeader bmi;
    bmi.biSize = (u32)40;
    bmi.biWidth = gW32GlPW[i];
    bmi.biHeight = gW32GlPH[i]; // positive: bottom-up, which is the order glReadPixels returns
    bmi.biPlanes = (u16)1;
    bmi.biBitCount = (u16)32;
    bmi.biCompression = (u32)0; // BI_RGB
    bmi.biSizeImage = (u32)0;
    bmi.biXPelsPerMeter = (i32)0;
    bmi.biYPelsPerMeter = (i32)0;
    bmi.biClrUsed = (u32)0;
    bmi.biClrImportant = (u32)0;
    W32StretchDIBitsFn* sd = (W32StretchDIBitsFn*)gW32StretchDIBits;
    sd(gW32CurHdc, x, y, w, h, (i32)0, (i32)0, gW32GlPW[i], gW32GlPH[i], gW32GlPx[i], (pointer)&bmi,
       (u32)0, (u32)$00CC0020); // DIB_RGB_COLORS, SRCCOPY
    return (i32)1;
    }

// Take the surface: a device context of its own and the pixel format chosen for it.  The
// format is set ONCE per window -- the OS permits no second SetPixelFormat -- which is why
// it happens at realization and the context at makeGL.
void w32_gl_attach(pointer peer, pointer hwnd)
    {
    w32_gl_load();
    if (gW32GlLib == (pointer)0 || gW32GlCount >= (i32)8)
        {
        return;
        }
    // Key the surface on the NEUTRAL VIEW, which is what makeGLContext is handed and the
    // only handle it has.  A plain view registers no peer, so the FIRST realization -- the
    // one that happens before makeGL -- arrives here with none; the surface is taken on
    // the realization that FOLLOWS makeGL, and it is taken ONCE per view.  So this is
    // find-or-create by peer and a no-op once the peer has one.
    if (peer == (pointer)0 || w32_gl_find(peer) >= (i32)0)
        {
        return;
        }
    pointer dc = GetDC(hwnd);
    if (dc == (pointer)0)
        {
        return;
        }
    PIXELFORMATDESCRIPTOR pfd;
    pfd.nSize = (u16)sizeof(PIXELFORMATDESCRIPTOR);
    pfd.nVersion = (u16)1;
    pfd.dwFlags = (u32)PFD_DRAW_TO_WINDOW | (u32)PFD_SUPPORT_OPENGL | (u32)PFD_DOUBLEBUFFER;
    pfd.iPixelType = (u8)PFD_TYPE_RGBA;
    pfd.iColorBits = (u8)24;
    pfd.iRedBits = (u8)0; pfd.iRedShift = (u8)0;
    pfd.iGreenBits = (u8)0; pfd.iGreenShift = (u8)0;
    pfd.iBlueBits = (u8)0; pfd.iBlueShift = (u8)0;
    pfd.iAlphaBits = (u8)8; pfd.iAlphaShift = (u8)0;
    pfd.iAccumBits = (u8)0; pfd.iAccumRedBits = (u8)0; pfd.iAccumGreenBits = (u8)0;
    pfd.iAccumBlueBits = (u8)0; pfd.iAccumAlphaBits = (u8)0;
    pfd.iDepthBits = (u8)0;
    pfd.iStencilBits = (u8)0;
    pfd.iAuxBuffers = (u8)0;
    pfd.iLayerType = (u8)0;
    pfd.bReserved = (u8)0;
    pfd.dwLayerMask = (u32)0;
    pfd.dwVisibleMask = (u32)0;
    pfd.dwDamageMask = (u32)0;
    i32 fmt = ChoosePixelFormat(dc, (pointer)&pfd);
    if (fmt == (i32)0 || SetPixelFormat(dc, fmt, (pointer)&pfd) == (i32)0)
        {
        ReleaseDC(hwnd, dc);
        return; // no surface: the view keeps its drawRect fallback
        }
    i32 i = gW32GlCount;
    gW32GlPeer[i] = peer;
    gW32GlHwnd[i] = hwnd;
    gW32GlDc[i] = dc;
    gW32GlCtx[i] = (pointer)0;
    gW32GlCount = i + (i32)1;
    }

// The GL surface window.  It erases nothing (the swap has already put the picture up, and
// erasing would flash the background between frames) and paints nothing (the app draws into
// the surface, not the toolkit).  A press is translated to the parent's coordinates and
// posted there, the same forwarding the input shield does, so a click on the map reaches
// the toolkit's own hit-test.
pointer UXGl32Proc(pointer hwnd, u32 msg, pointer wp, pointer lp)
    {
    if (msg == (u32)WM_ERASEBKGND)
        {
        return (pointer)1;
        }
    if (msg == (u32)WM_PAINT)
        {
        return (pointer)0;
        }
    if (msg == (u32)WM_LBUTTONDOWN)
        {
        UXView* gv = (UXView* ?)(Object*)GetWindowLongPtrA(hwnd, (i32)GWLP_USERDATA);
        pointer par = GetParent(hwnd);
        if (gv != (UXView*)0 && par != (pointer)0)
            {
            u32 lpw = (u32)lp;
            UXRect a = gv.absoluteFrame();
            i32 x = (i32)(i16)lpw + (i32)a.x;
            i32 y = (i32)(i16)(lpw >> (u32)16) + (i32)a.y;
            PostMessageA(par, (u32)WM_LBUTTONDOWN, wp,
                         (pointer)(((u32)y << (u32)16) | ((u32)x & (u32)$FFFF)));
            }
        return (pointer)0;
        }
    return DefWindowProcA(hwnd, msg, wp, lp);
    }

// ---- sound (UXSound.play) ------------------------------------------------------------------
// One waveOut stream per sound: Windows mixes concurrent streams, so sounds overlap.  The samples are
// copied into the stream's own buffer; a finished stream (WHDR_DONE) is closed and freed on the next
// play.  winmm's entry points are resolved by name, as the other extras are.
struct W32WaveFormat
    {
    u16 wFormatTag;
    u16 nChannels;
    u32 nSamplesPerSec;
    u32 nAvgBytesPerSec;
    u16 nBlockAlign;
    u16 wBitsPerSample;
    u16 cbSize;
    }
struct W32WaveHdr
    {
    pointer lpData;
    u32 dwBufferLength;
    u32 dwBytesRecorded;
    pointer dwUser;
    u32 dwFlags;
    u32 dwLoops;
    pointer lpNext;
    pointer reserved;
    }
typedef u32 W32WaveOpenFn(pointer* hwo, u32 dev, pointer fmt, pointer cb, pointer inst, u32 flags);
typedef u32 W32WaveHdrFn(pointer hwo, pointer hdr, u32 size);
typedef u32 W32WaveCloseFn(pointer hwo);
#define W32_MAXSOUNDS 32
pointer gW32WaveOut[32];      // the open streams (0 = free slot)
W32WaveHdr* gW32WaveHdr[32];  // their headers (malloc'd, as the samples are)
pointer gW32WinMM;
// Close and free every stream that has finished.  Returns how many are still playing.
i32 w32_sound_prune()
    {
    if (gW32WinMM == (pointer)0)
        {
        return (i32)0;
        }
    W32WaveHdrFn* unprep = (W32WaveHdrFn*)GetProcAddress(gW32WinMM, (u8*)"waveOutUnprepareHeader");
    W32WaveCloseFn* close = (W32WaveCloseFn*)GetProcAddress(gW32WinMM, (u8*)"waveOutClose");
    i32 live = (i32)0;
    for (i32 k = (i32)0; k < (i32)W32_MAXSOUNDS; k = k + (i32)1)
        {
        if (gW32WaveOut[k] == (pointer)0)
            {
            continue;
            }
        W32WaveHdr* hd = gW32WaveHdr[k];
        if ((hd.dwFlags & (u32)1) == (u32)0) // WHDR_DONE
            {
            live = live + (i32)1;
            continue;
            }
        unprep(gW32WaveOut[k], (pointer)hd, (u32)48);
        close(gW32WaveOut[k]);
        free(hd.lpData);
        free((pointer)hd);
        gW32WaveOut[k] = (pointer)0;
        gW32WaveHdr[k] = (W32WaveHdr*)0;
        }
    return live;
    }
bool w32_sound_play(i16* pcm, i32 frames, i32 rate)
    {
    if (gW32WinMM == (pointer)0)
        {
        gW32WinMM = LoadLibraryA("winmm.dll");
        if (gW32WinMM == (pointer)0)
            {
            return false;
            }
        }
    w32_sound_prune();
    i32 slot = (i32)-1;
    for (i32 k = (i32)0; k < (i32)W32_MAXSOUNDS && slot < (i32)0; k = k + (i32)1)
        {
        if (gW32WaveOut[k] == (pointer)0)
            {
            slot = k;
            }
        }
    W32WaveOpenFn* open = (W32WaveOpenFn*)GetProcAddress(gW32WinMM, (u8*)"waveOutOpen");
    W32WaveHdrFn* prep = (W32WaveHdrFn*)GetProcAddress(gW32WinMM, (u8*)"waveOutPrepareHeader");
    W32WaveHdrFn* write = (W32WaveHdrFn*)GetProcAddress(gW32WinMM, (u8*)"waveOutWrite");
    W32WaveCloseFn* close = (W32WaveCloseFn*)GetProcAddress(gW32WinMM, (u8*)"waveOutClose");
    if (slot < (i32)0 || open == (W32WaveOpenFn*)0 || prep == (W32WaveHdrFn*)0 || write == (W32WaveHdrFn*)0)
        {
        return false;
        }
    W32WaveFormat fmt;
    fmt.wFormatTag = (u16)1; // PCM
    fmt.nChannels = (u16)1;
    fmt.nSamplesPerSec = (u32)rate;
    fmt.nAvgBytesPerSec = (u32)(rate * (i32)2);
    fmt.nBlockAlign = (u16)2;
    fmt.wBitsPerSample = (u16)16;
    fmt.cbSize = (u16)0;
    pointer hwo = (pointer)0;
    if (open(&hwo, (u32)$FFFFFFFF, (pointer)&fmt, (pointer)0, (pointer)0, (u32)0) != (u32)0) // WAVE_MAPPER, CALLBACK_NULL
        {
        return false;
        }
    u8* data = (u8*)malloc((u32)(frames * (i32)2));
    u8* src = (u8*)pcm;
    for (i32 i = (i32)0; i < frames * (i32)2; i = i + (i32)1)
        {
        data[i] = src[i];
        }
    W32WaveHdr* hd = (W32WaveHdr*)calloc((u32)1, (u32)48);
    hd.lpData = (pointer)data;
    hd.dwBufferLength = (u32)(frames * (i32)2);
    if (prep(hwo, (pointer)hd, (u32)48) != (u32)0 || write(hwo, (pointer)hd, (u32)48) != (u32)0)
        {
        close(hwo);
        free((pointer)data);
        free((pointer)hd);
        return false;
        }
    gW32WaveOut[slot] = hwo;
    gW32WaveHdr[slot] = hd;
    return true;
    }

// ---- the application icon (UXApplication.setIcon) -------------------------------------------
// An HICON from a 32-bit DIB section with its alpha (Windows Vista on draws icon alpha straight), set
// as both the big icon (taskbar, Alt-Tab) and the small one (title bar) on every window, and kept so a
// window opened later gets it too.  The entry points are resolved by name, as the paint path does,
// because they are not in the toolchain's import map.
struct W32IconInfo
    {
    i32 fIcon;
    u32 xHotspot;
    u32 yHotspot;
    pointer hbmMask;
    pointer hbmColor;
    }
typedef pointer W32CreateDIBFn(pointer hdc, pointer bmi, u32 usage, pointer* bits, pointer section, u32 offset);
typedef pointer W32CreateBitmapFn(i32 w, i32 h, u32 planes, u32 bpp, pointer bits);
typedef pointer W32CreateIconFn(pointer info);
typedef i32 W32DestroyIconFn(pointer icon);
typedef pointer W32SHGetFileInfoWFn(pointer path, u32 attrs, pointer info, u32 cb, u32 flags);
// shell32's SHGetFileInfoW and user32's DestroyIcon, looked up as appSetIcon does
pointer w32SHGetFileInfoW(pointer path, u32 attrs, pointer info, u32 cb, u32 flags)
    {
    W32SHGetFileInfoWFn* f = (W32SHGetFileInfoWFn*)GetProcAddress(LoadLibraryA("shell32.dll"), (u8*)"SHGetFileInfoW");
    return f != (W32SHGetFileInfoWFn*)0 ? f(path, attrs, info, cb, flags) : (pointer)0;
    }
void w32DestroyIcon(pointer icon)
    {
    W32DestroyIconFn* d = (W32DestroyIconFn*)GetProcAddress(LoadLibraryA("user32.dll"), (u8*)"DestroyIcon");
    if (d != (W32DestroyIconFn*)0)
        {
        d(icon);
        }
    }
pointer gW32AppIcon;
pointer w32_app_icon_make(u8* data, i32 w, i32 h, i32 fmt)
    {
    pointer gdi = LoadLibraryA("gdi32.dll");
    pointer usr = LoadLibraryA("user32.dll");
    if (gdi == (pointer)0 || usr == (pointer)0)
        {
        return (pointer)0;
        }
    W32CreateDIBFn* mkDib = (W32CreateDIBFn*)GetProcAddress(gdi, (u8*)"CreateDIBSection");
    W32CreateBitmapFn* mkBmp = (W32CreateBitmapFn*)GetProcAddress(gdi, (u8*)"CreateBitmap");
    W32CreateIconFn* mkIcon = (W32CreateIconFn*)GetProcAddress(usr, (u8*)"CreateIconIndirect");
    if (mkDib == (W32CreateDIBFn*)0 || mkBmp == (W32CreateBitmapFn*)0 || mkIcon == (W32CreateIconFn*)0)
        {
        return (pointer)0;
        }
    W32BmiHeader bmi;
    bmi.biSize = (u32)40;
    bmi.biWidth = w;
    bmi.biHeight = (i32)0 - h; // negative: top-down, as the pixels are
    bmi.biPlanes = (u16)1;
    bmi.biBitCount = (u16)32;
    bmi.biCompression = (u32)0;
    bmi.biSizeImage = (u32)0;
    bmi.biXPelsPerMeter = (i32)0;
    bmi.biYPelsPerMeter = (i32)0;
    bmi.biClrUsed = (u32)0;
    bmi.biClrImportant = (u32)0;
    pointer bits = (pointer)0;
    pointer color = mkDib((pointer)0, (pointer)&bmi, (u32)0, &bits, (pointer)0, (u32)0);
    if (color == (pointer)0 || bits == (pointer)0)
        {
        return (pointer)0;
        }
    u8* out = (u8*)bits; // B, G, R, A per pixel
    for (i32 k = (i32)0; k < w * h; k = k + (i32)1)
        {
        u8* q = data + k * (i32)4;
        out[k * (i32)4] = fmt == (i32)1 ? q[0] : q[2];
        out[k * (i32)4 + (i32)1] = q[1];
        out[k * (i32)4 + (i32)2] = fmt == (i32)1 ? q[2] : q[0];
        out[k * (i32)4 + (i32)3] = q[3];
        }
    pointer mask = mkBmp(w, h, (u32)1, (u32)1, (pointer)0); // all zero: the alpha does the masking
    W32IconInfo ii;
    ii.fIcon = (i32)1;
    ii.xHotspot = (u32)0;
    ii.yHotspot = (u32)0;
    ii.hbmMask = mask;
    ii.hbmColor = color;
    pointer icon = mkIcon((pointer)&ii);
    DeleteObject(color); // the icon holds its own copies
    DeleteObject(mask);
    return icon;
    }
void w32_app_icon_apply(pointer hwnd)
    {
    if (gW32AppIcon != (pointer)0 && hwnd != (pointer)0)
        {
        SendMessageA(hwnd, (u32)$0080, (pointer)1, gW32AppIcon); // WM_SETICON, ICON_BIG
        SendMessageA(hwnd, (u32)$0080, (pointer)0, gW32AppIcon); // ICON_SMALL
        }
    }

// The modifier keys held now, as the toolkit's UX_MOD_* (UXEvent.xc).
u16 w32Mods(void)
    {
    u16 m = (u16)0;
    if ((i32)GetKeyState((i32)$10) < (i32)0) // VK_SHIFT
        {
        m = m | (u16)UX_MOD_SHIFT;
        }
    if ((i32)GetKeyState((i32)$11) < (i32)0) // VK_CONTROL
        {
        m = m | (u16)UX_MOD_CTRL;
        }
    if ((i32)GetKeyState((i32)$12) < (i32)0) // VK_MENU (Alt)
        {
        m = m | (u16)UX_MOD_ALT;
        }
    return m;
    }
u32 MapVirtualKeyA(u32 code, u32 mapType);
// A virtual key as the toolkit has it (GEM's (scancode << 8) | ascii): the keys with no character
// as GEM's scan codes, the others as their character (for a release, which has no WM_CHAR).
u16 w32Key(u32 vk)
    {
    if (vk == (u32)$26) { return (u16)UX_KEY_UP; }
    if (vk == (u32)$28) { return (u16)UX_KEY_DOWN; }
    if (vk == (u32)$25) { return (u16)UX_KEY_LEFT; }
    if (vk == (u32)$27) { return (u16)UX_KEY_RIGHT; }
    if (vk == (u32)$24) { return (u16)UX_KEY_HOME; }
    if (vk == (u32)$23) { return (u16)UX_KEY_END; }
    if (vk == (u32)$21) { return (u16)UX_KEY_PAGEUP; }
    if (vk == (u32)$22) { return (u16)UX_KEY_PAGEDOWN; }
    if (vk == (u32)$79) { return (u16)UX_KEY_F10; }  // VK_F10: Shift-F10 opens a context menu
    if (vk == (u32)$5D) { return (u16)UX_KEY_MENU; } // VK_APPS, the context-menu key
    if (vk == (u32)$2E) { return (u16)UX_KEY_DELETE; }
    if (vk == (u32)$08) { return (u16)UX_KEY_BACKSPACE; }
    if (vk == (u32)$1B) { return (u16)UX_KEY_ESCAPE; }
    u32 c = MapVirtualKeyA(vk, (u32)2) & (u32)$FFFF; // MAPVK_VK_TO_CHAR: upper case for a letter
    if (c >= (u32)'A' && c <= (u32)'Z' && (w32Mods() & (u16)UX_MOD_SHIFT) == (u16)0)
        {
        c = c + (u32)32;
        }
    return (u16)(c & (u32)$FF);
    }
// A key pressed in a chord, as the toolkit has it: w32Key's, and the function keys as GEM's scan codes
// (F1-F10 $3B-$44, F11 and F12 $85 and $86).
u16 w32ChordKey(u32 vk)
    {
    if (vk >= (u32)$70 && vk <= (u32)$79)
        {
        return (u16)(((u32)$3B + vk - (u32)$70) << (u32)8);
        }
    if (vk == (u32)$7A || vk == (u32)$7B)
        {
        return (u16)(((u32)$85 + vk - (u32)$7A) << (u32)8);
        }
    return w32Key(vk);
    }
// Shift, Control, Alt (either side), the Windows keys and Caps Lock: held for a chord, not one alone.
bool w32ModifierKey(u32 vk)
    {
    return (vk >= (u32)$10 && vk <= (u32)$12) || (vk >= (u32)$A0 && vk <= (u32)$A5) || vk == (u32)$5B || vk == (u32)$5C || vk == (u32)$14;
    }
// Whether vk is a key that types no character (it reaches the toolkit as WM_KEYDOWN, not WM_CHAR).
bool w32NamedKey(u32 vk)
    {
    return (vk >= (u32)$21 && vk <= (u32)$28) || vk == (u32)$2E;
    }

u8* gW32ClipText; // the clipboard's text as last read (UTF-8)
class UXWin32Driver : Object<UXViewDriver>
    {
    void init(void)
        {
        }

    // ---- boot ----------------------------------------------------------------
    // Reduce motion: Settings > Accessibility > Visual effects > Animation effects off, which is
    // SPI_GETCLIENTAREAANIMATION false.  Motion allowed where the call fails (before Windows 8).
    bool reducedMotion(void)
        {
        i32 on = (i32)1;
        if (SystemParametersInfoW((u32)SPI_GETCLIENTAREAANIMATION, (u32)0, (pointer)&on, (u32)0) == (i32)0)
            {
            return false;
            }
        return on == (i32)0;
        }
    // Dark where the user chose dark for apps (Settings > Personalisation > Colours): AppsUseLightTheme
    // 0 under HKCU's Themes\Personalize.  Light where the value is missing (before Windows 10 1809).
    bool appearanceIsDark(void)
        {
        u32 v = (u32)1;
        u32 size = (u32)4;
        pointer hkcu = (pointer)(i64)(i32)$80000001; // HKEY_CURRENT_USER, sign-extended as Windows has it
        if (RegGetValueA(hkcu, (u8*)"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", (u8*)"AppsUseLightTheme",
                         (u32)RRF_RT_REG_DWORD, (pointer)0, (pointer)&v, (pointer)&size) != (i32)0)
            {
            return false;
            }
        return v == (u32)0;
        }
    // The app's own appearance (UXApplication.setAppearance): the windows' frames follow it.
    void appearanceSet(i32 mode)
        {
        w32DarkFrames();
        }
    // Printing a page (UXPrint.html) through WebView2, under the same lock as UXHTMLView: to a PDF
    // with no dialog (PrintToPdf), or the print dialog then the printer chosen.  false with no WebView2.
    bool printHTML(i32 job, u8* doc, i32 n, u8* title, u8* pdfPath)
        {
        UXPrintJob* j = UXPrint.jobOf(job);
        if (j == (UXPrintJob*)0 || j.page == (UXHTMLView*)0 || w2Available() == (i32)0)
            {
            return false;
            }
        u8* text = (u8*)malloc((u32)(n + (i32)1));
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            text[i] = doc[i];
            }
        text[n] = (u8)0;
        Data* page = j.page.withDataParts(UXHTMLView.withoutRefresh(text).bytes());
        free((pointer)text);
        if (pdfPath != (u8*)0)
            {
            return w2Print(job, page.bytes(), pdfPath, (u8*)0, (i32)1, (pointer)&uxW32PrintDone);
            }
        if (!w32PrintLoad())
            {
            return false;
            }
        u8 name[256];
        i32 copies = (i32)1;
        i32 asked = w32PrintAsk(&name[0], &copies);
        if (asked != (i32)1)
            {
            UXPrint.finished(job, asked);
            return true;
            }
        if (!w2Print(job, page.bytes(), (u8*)0, &name[0], copies, (pointer)&uxW32PrintDone))
            {
            UXPrint.finished(job, (i32)-1);
            }
        return true;
        }
    // Printing a picture (UXPrint.view): the print dialog and GDI, or the toolkit's own PDF with none.
    bool printImage(i32 job, u8* rgba, i32 w, i32 h, u8* title, u8* pdfPath)
        {
        if (rgba == (u8*)0 || w <= (i32)0 || h <= (i32)0)
            {
            return false;
            }
        if (pdfPath != (u8*)0)
            {
            bool ok = UXPDF.writeImage(rgba, w, h, title, pdfPath);
            UXPrint.finished(job, ok ? (i32)1 : (i32)-1);
            return ok;
            }
        if (!w32PrintLoad())
            {
            return false;
            }
        UXPrint.finished(job, w32PrintWithDialog(rgba, w, h, title));
        return true;
        }
    bool boot(i32* screenW, i32* screenH)
        {
        gW32Inst = GetModuleHandleA((pointer)0);
        w32DpiScaling();
        gW32NextHandle = (i32)1;
        gW32ScrollerN = (i32)0;
        gW32Gfx = new UXGdiGraphics();
        WNDCLASSA wc;
        wc.style = (u32)CS_HREDRAW | (u32)CS_VREDRAW;
        wc._p0 = (u32)0;
        wc.lpfnWndProc = &UXWin32Proc;
        wc.cbClsExtra = (i32)0;
        wc.cbWndExtra = (i32)0;
        wc.hInstance = gW32Inst;
        wc.hIcon = (pointer)0;
        wc.hCursor = (pointer)0;
        gW32Face = GetSysColor((i32)COLOR_BTNFACE);   // the system's (F0F0F0 on Windows 10; C0C0C0 was 95's)
        gW32FaceBrush = CreateSolidBrush(gW32Face);
        wc.hbrBackground = gW32FaceBrush;              // the whole window is the dialog face by default
        wc.lpszMenuName = (pointer)0;
        wc.lpszClassName = (pointer) "UXWin32";
        RegisterClassA((pointer)&wc);
        // The scroll-view child class (WS_VSCROLL container that paints an UXKit subtree).
        WNDCLASSA sc;
        sc.style = (u32)CS_HREDRAW | (u32)CS_VREDRAW;
        sc._p0 = (u32)0;
        sc.lpfnWndProc = &UXScroll32Proc;
        sc.cbClsExtra = (i32)0;
        sc.cbWndExtra = (i32)0;
        sc.hInstance = gW32Inst;
        sc.hIcon = (pointer)0;
        sc.hCursor = (pointer)0;
        sc.hbrBackground = gW32FaceBrush;
        sc.lpszMenuName = (pointer)0;
        sc.lpszClassName = (pointer) "UXScroll32";
        RegisterClassA((pointer)&sc);
        // The input-shield child class.  A NULL background brush is what makes it
        // transparent: with no brush the default erase paints nothing at all.
        WNDCLASSA hc;
        hc.style = (u32)0;
        hc._p0 = (u32)0;
        hc.lpfnWndProc = &UXShield32Proc;
        hc.cbClsExtra = (i32)0;
        hc.cbWndExtra = (i32)0;
        hc.hInstance = gW32Inst;
        hc.hIcon = (pointer)0;
        hc.hCursor = (pointer)0;
        hc.hbrBackground = (pointer)0;
        hc.lpszMenuName = (pointer)0;
        hc.lpszClassName = (pointer) "UXShield32";
        RegisterClassA((pointer)&hc);
        // The GL surface class.  CS_OWNDC is the point of it: the window gets a device
        // context of its own, which is what makes the pixel format chosen for it stick.
        WNDCLASSA gc;
        gc.style = (u32)CS_OWNDC;
        gc._p0 = (u32)0;
        gc.lpfnWndProc = &UXGl32Proc;
        gc.cbClsExtra = (i32)0;
        gc.cbWndExtra = (i32)0;
        gc.hInstance = gW32Inst;
        gc.hIcon = (pointer)0;
        gc.hCursor = (pointer)0;
        gc.hbrBackground = (pointer)0; // no brush: nothing is ever erased behind the swap
        gc.lpszMenuName = (pointer)0;
        gc.lpszClassName = (pointer) "UXGl32";
        RegisterClassA((pointer)&gc);
        // The posted-work window: message-only (parent HWND_MESSAGE), never shown.
        WNDCLASSA pc;
        pc.style = (u32)0;
        pc._p0 = (u32)0;
        pc.lpfnWndProc = &UXPosted32Proc;
        pc.cbClsExtra = (i32)0;
        pc.cbWndExtra = (i32)0;
        pc.hInstance = gW32Inst;
        pc.hIcon = (pointer)0;
        pc.hCursor = (pointer)0;
        pc.hbrBackground = (pointer)0;
        pc.lpszMenuName = (pointer)0;
        pc.lpszClassName = (pointer) "UXPosted32";
        RegisterClassA((pointer)&pc);
        if (gW32PostedWin == (pointer)0)
            {
            gW32PostedWin = w32Create((u32)0, (pointer) "UXPosted32", (pointer) "", (u32)0, (i32)0, (i32)0, (i32)0, (i32)0,
                                            (pointer)(i64)-3, (pointer)0, gW32Inst, (pointer)0);
            }
        gW32Font = w32UiFont(W32_UI_PX); // for every native control
        gW32LabelDY = w32LabelDY(gW32Font);
        INITCOMMONCONTROLSEX icc;
        icc.dwSize = (u32)8;
        icc.dwICC = (u32)ICC_LISTVIEW_CLASSES | (u32)ICC_TREEVIEW_CLASSES | (u32)ICC_BAR_CLASSES | (u32)ICC_TAB_CLASSES | (u32)ICC_UPDOWN_CLASS | (u32)ICC_PROGRESS_CLASS;
        if (!w32VisualStyles((pointer)&icc))
            {
            InitCommonControlsEx((pointer)&icc); // ListView/TreeView + trackbar/toolbar/tab/updown/progress, classic
            }
        screenW[0] = (i32)1024;
        screenH[0] = (i32)768; // GetSystemMetrics would be exact
        return true;
        }

    // ---- windows -------------------------------------------------------------
    // Whether every column of a table has an empty title: it shows no header row.
    bool untitled(UXTableView* tv)
        {
        for (i32 c = (i32)0; c < tv.numberOfColumns(); c = c + (i32)1)
            {
            u8* ti = tv.columnTitle(c);
            if (ti != (u8*)0 && ti[0] != (u8)0)
                {
                return false;
                }
            }
        return true;
        }
    // Move and resize: the outer rectangle that gives a w x h client area at (x, y).
    // ---- the system clipboard's text (UXPasteboard.general) ---------------------------------------
    // Set: UTF-16 in a moveable block, owned by one of the app's windows (Windows wants an owner to take
    // the data).  Read: the clipboard's Unicode text, as UTF-8 kept until the next read.
    bool clipboardSetText(u8* s)
        {
        pointer owner = (pointer)0;
        for (i32 i = (i32)1; i < gW32NextHandle && i < (i32)64; i = i + (i32)1)
            {
            if (gW32Hwnds[i] != (pointer)0)
                {
                owner = gW32Hwnds[i];
                break;
                }
            }
        if (owner == (pointer)0)
            {
            return false;
            }
        u8* src = s != (u8*)0 ? s : (u8*)"";
        i32 n = MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)src, (i32)-1, (pointer)0, (i32)0);
        if (n <= (i32)0)
            {
            return false;
            }
        pointer mem = GlobalAlloc((u32)GMEM_MOVEABLE, (u64)n * (u64)2);
        if (mem == (pointer)0)
            {
            return false;
            }
        pointer w = GlobalLock(mem);
        MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)src, (i32)-1, w, n);
        GlobalUnlock(mem);
        if (OpenClipboard(owner) == (i32)0)
            {
            return false;
            }
        EmptyClipboard();
        bool ok = SetClipboardData((u32)CF_UNICODETEXT, mem) != (pointer)0;
        CloseClipboard();
        return ok;
        }
    u8* clipboardText(void)
        {
        if (IsClipboardFormatAvailable((u32)CF_UNICODETEXT) == (i32)0 || OpenClipboard((pointer)0) == (i32)0)
            {
            return (u8*)0;
            }
        u8* out = (u8*)0;
        pointer mem = GetClipboardData((u32)CF_UNICODETEXT);
        pointer w = mem != (pointer)0 ? GlobalLock(mem) : (pointer)0;
        if (w != (pointer)0)
            {
            i32 n = WideCharToMultiByte((u32)CP_UTF8, (u32)0, w, (i32)-1, (pointer)0, (i32)0, (pointer)0, (pointer)0);
            if (n > (i32)0)
                {
                if (gW32ClipText != (u8*)0)
                    {
                    free((pointer)gW32ClipText);
                    }
                gW32ClipText = (u8*)malloc((u32)n);
                WideCharToMultiByte((u32)CP_UTF8, (u32)0, w, (i32)-1, (pointer)gW32ClipText, n, (pointer)0, (pointer)0);
                out = gW32ClipText;
                }
            GlobalUnlock(mem);
            }
        CloseClipboard();
        return out;
        }
    i32 clipboardChangeCount(void)
        {
        return (i32)GetClipboardSequenceNumber();
        }
    // ---- the clipboard's HTML and pictures (UXPasteboard.types, dataForType, setData) ------------------
    // HTML is "HTML Format" (CF_HTML: a header of byte offsets, then the page); a picture is "PNG" where an
    // app put one, else a CF_DIB/CF_DIBV5 made into PNG.  A write puts CF_UNICODETEXT, CF_HTML, "PNG" and a
    // CF_DIB (for apps that take no PNG), in one go.
    u32 w32HtmlFormat(void)
        {
        return RegisterClipboardFormatA((u8*)"HTML Format");
        }
    u32 w32PngFormat(void)
        {
        return RegisterClipboardFormatA((u8*)"PNG");
        }
    i32 clipboardKinds(void)
        {
        i32 k = (i32)0;
        if (IsClipboardFormatAvailable((u32)CF_UNICODETEXT) != (i32)0)
            {
            k = k | (i32)UX_CLIP_TEXT;
            }
        if (IsClipboardFormatAvailable(self.w32HtmlFormat()) != (i32)0)
            {
            k = k | (i32)UX_CLIP_HTML;
            }
        if (IsClipboardFormatAvailable(self.w32PngFormat()) != (i32)0 || IsClipboardFormatAvailable((u32)CF_DIB) != (i32)0 ||
            IsClipboardFormatAvailable((u32)CF_DIBV5) != (i32)0)
            {
            k = k | (i32)UX_CLIP_PNG;
            }
        return k;
        }
    // A format's bytes as they are, or nil.
    Data* w32ClipBytes(u32 format)
        {
        if (IsClipboardFormatAvailable(format) == (i32)0 || OpenClipboard((pointer)0) == (i32)0)
            {
            return (Data*)0;
            }
        Data* d = (Data*)0;
        pointer mem = GetClipboardData(format);
        pointer p = mem != (pointer)0 ? GlobalLock(mem) : (pointer)0;
        if (p != (pointer)0)
            {
            u64 n = GlobalSize(mem);
            if (n < (u64)$7FFFFFFF)
                {
                d = Data.withBytes((u8*)p, (u32)n);
                }
            GlobalUnlock(mem);
            }
        CloseClipboard();
        return d;
        }
    // CF_HTML's page: from StartHTML to EndHTML (the fragment where those are -1), as UTF-8.
    static i32 w32HtmlOffset(u8* b, i32 n, u8* key)
        {
        i32 kl = UXStr.len(key) > (u32)0 ? (i32)UXStr.len(key) : (i32)0;
        for (i32 i = (i32)0; i + kl < n && i < (i32)400; i = i + (i32)1)
            {
            i32 j = (i32)0;
            while (j < kl && b[i + j] == key[j])
                {
                j = j + (i32)1;
                }
            if (j == kl)
                {
                i32 v = (i32)0;
                i32 k = i + kl;
                bool neg = k < n && b[k] == (u8)'-';
                while (k < n && ((b[k] >= (u8)'0' && b[k] <= (u8)'9') || b[k] == (u8)'-'))
                    {
                    if (b[k] != (u8)'-')
                        {
                        v = v * (i32)10 + (i32)(b[k] - (u8)'0');
                        }
                    k = k + (i32)1;
                    }
                return neg ? (i32)-1 : v;
                }
            }
        return (i32)-1;
        }
    static Data* w32HtmlOf(Data* cf)
        {
        u8* b = cf.bytes();
        i32 n = (i32)cf.length();
        while (n > (i32)0 && b[n - (i32)1] == (u8)0)
            {
            n = n - (i32)1; // the block may be longer than the text, padded with NULs
            }
        i32 s = UXWin32Driver.w32HtmlOffset(b, n, (u8*)"StartHTML:");
        i32 e = UXWin32Driver.w32HtmlOffset(b, n, (u8*)"EndHTML:");
        if (s < (i32)0 || e <= s)
            {
            s = UXWin32Driver.w32HtmlOffset(b, n, (u8*)"StartFragment:");
            e = UXWin32Driver.w32HtmlOffset(b, n, (u8*)"EndFragment:");
            }
        if (s < (i32)0 || e <= s || e > n)
            {
            return (Data*)0;
            }
        return Data.withBytes(&b[s], (u32)(e - s));
        }
    // A DIB (BITMAPINFOHEADER and on: 24 or 32 bits a pixel, either way up) as a picture, or nil.
    static UXImage* w32DibImage(Data* dib)
        {
        u8* b = dib.bytes();
        i32 n = (i32)dib.length();
        if (n < (i32)40)
            {
            return (UXImage*)0;
            }
        i32 hs = (i32)((u32)b[0] | ((u32)b[1] << (u32)8) | ((u32)b[2] << (u32)16) | ((u32)b[3] << (u32)24));
        i32 w = (i32)((u32)b[4] | ((u32)b[5] << (u32)8) | ((u32)b[6] << (u32)16) | ((u32)b[7] << (u32)24));
        i32 h = (i32)((u32)b[8] | ((u32)b[9] << (u32)8) | ((u32)b[10] << (u32)16) | ((u32)b[11] << (u32)24));
        i32 bpp = (i32)((u32)b[14] | ((u32)b[15] << (u32)8));
        i32 comp = (i32)((u32)b[16] | ((u32)b[17] << (u32)8));
        bool up = h > (i32)0; // bottom row first
        h = h < (i32)0 ? -h : h;
        if ((bpp != (i32)24 && bpp != (i32)32) || (comp != (i32)0 && comp != (i32)3) || !UXImage.sizeOK(w, h) || hs < (i32)40 || hs > n)
            {
            return (UXImage*)0;
            }
        i32 off = hs + (comp == (i32)3 && hs == (i32)40 ? (i32)12 : (i32)0); // BI_BITFIELDS: three masks after it
        i64 row = ((i64)w * (i64)bpp / (i64)8 + (i64)3) / (i64)4 * (i64)4;
        if ((i64)off + row * (i64)h > (i64)n)
            {
            return (UXImage*)0;
            }
        UXImage* im = UXImage.make(w, h);
        if (im == (UXImage*)0)
            {
            return im;
            }
        bool anyAlpha = false;
        for (i32 y = (i32)0; y < h; y = y + (i32)1)
            {
            u8* r = &b[off + (i32)((i64)(up ? h - (i32)1 - y : y) * row)];
            for (i32 x = (i32)0; x < w; x = x + (i32)1)
                {
                u8* q = &r[x * (bpp / (i32)8)];
                u32 a = bpp == (i32)32 ? (u32)q[3] : (u32)255;
                anyAlpha = anyAlpha || a != (u32)0;
                im.px[y * w + x] = (a << (u32)24) | ((u32)q[2] << (u32)16) | ((u32)q[1] << (u32)8) | (u32)q[0];
                }
            }
        if (!anyAlpha)
            {
            for (i32 i = (i32)0; i < w * h; i = i + (i32)1)
                {
                im.px[i] = im.px[i] | (u32)$FF000000; // a 32-bit DIB with no alpha written: opaque
                }
            }
        return im;
        }
    Data* clipRead;
    i32 clipReadKind;
    u32 clipReadSeq;
    i32 clipboardRead(i32 kind, u8* out, i32 cap)
        {
        u32 seq = GetClipboardSequenceNumber();
        if (clipReadKind != kind || clipReadSeq != seq || clipRead == (Data*)0)
            {
            Data* d = (Data*)0;
            if (kind == (i32)UX_CLIP_TEXT)
                {
                u8* t = self.clipboardText();
                d = t != (u8*)0 ? UXStr.toData(t) : (Data*)0;
                }
            else if (kind == (i32)UX_CLIP_HTML)
                {
                Data* cf = self.w32ClipBytes(self.w32HtmlFormat());
                d = cf != (Data*)0 ? UXWin32Driver.w32HtmlOf(cf) : (Data*)0;
                }
            else if (kind == (i32)UX_CLIP_PNG)
                {
                d = self.w32ClipBytes(self.w32PngFormat());
                if (d == (Data*)0)
                    {
                    Data* dib = self.w32ClipBytes((u32)CF_DIBV5);
                    if (dib == (Data*)0)
                        {
                        dib = self.w32ClipBytes((u32)CF_DIB);
                        }
                    UXImage* im = dib != (Data*)0 ? UXWin32Driver.w32DibImage(dib) : (UXImage*)0;
                    d = im != (UXImage*)0 ? UXPngEncode.encode(im) : (Data*)0;
                    }
                }
            clipRead = d;
            clipReadKind = kind;
            clipReadSeq = seq;
            if (d == (Data*)0)
                {
                return (i32)-1;
                }
            }
        i32 n = (i32)clipRead.length();
        u8* src = clipRead.bytes();
        for (i32 i = (i32)0; i < n && i < cap; i = i + (i32)1)
            {
            out[i] = src[i];
            }
        return n;
        }
    Data* clipOutText;
    Data* clipOutHtml;
    Data* clipOutPng;
    bool clipWriting;
    bool clipboardWriteBegin(void)
        {
        clipOutText = (Data*)0;
        clipOutHtml = (Data*)0;
        clipOutPng = (Data*)0;
        clipWriting = true;
        return true;
        }
    void clipboardWriteAdd(i32 kind, u8* bytes, i32 n)
        {
        Data* d = Data.withBytes(bytes, (u32)(n > (i32)0 ? n : (i32)0));
        if (kind == (i32)UX_CLIP_TEXT)
            {
            clipOutText = d;
            }
        else if (kind == (i32)UX_CLIP_HTML)
            {
            clipOutHtml = d;
            }
        else if (kind == (i32)UX_CLIP_PNG)
            {
            clipOutPng = d;
            }
        }
    // A moveable block holding these bytes (and n0 NULs after), for SetClipboardData.
    static pointer w32Block(u8* b, i32 n, i32 n0)
        {
        pointer mem = GlobalAlloc((u32)GMEM_MOVEABLE, (u64)(n + n0));
        if (mem == (pointer)0)
            {
            return mem;
            }
        u8* p = (u8*)GlobalLock(mem);
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            p[i] = b[i];
            }
        for (i32 i = (i32)0; i < n0; i = i + (i32)1)
            {
            p[n + i] = (u8)0;
            }
        GlobalUnlock(mem);
        return mem;
        }
    // CF_HTML: the header with the page's byte offsets (ten digits each), then the page, its fragment
    // being all of it.
    static Data* w32CfHtml(Data* html)
        {
        u8* pre = (u8*)"<html><body>\r\n<!--StartFragment-->";
        u8* post = (u8*)"<!--EndFragment-->\r\n</body></html>";
        i32 head = (i32)105; // "Version:0.9\r\n" (13), then four "Name:dddddddddd\r\n" lines (22, 20, 26, 24)
        i32 sh = head;
        i32 sf = sh + (i32)UXStr.len(pre);
        i32 ef = sf + (i32)html.length();
        i32 eh = ef + (i32)UXStr.len(post);
        Data* o = Data.withCapacity((u32)(eh + (i32)1));
        UXWin32Driver.w32Line(o, (u8*)"Version:0.9", (i32)-1);
        UXWin32Driver.w32Line(o, (u8*)"StartHTML:", sh);
        UXWin32Driver.w32Line(o, (u8*)"EndHTML:", eh);
        UXWin32Driver.w32Line(o, (u8*)"StartFragment:", sf);
        UXWin32Driver.w32Line(o, (u8*)"EndFragment:", ef);
        o.appendBytes(pre, UXStr.len(pre));
        o.appendBytes(html.bytes(), html.length());
        o.appendBytes(post, UXStr.len(post));
        return o;
        }
    static void w32Line(Data* o, u8* name, i32 v)
        {
        o.appendBytes(name, UXStr.len(name));
        if (v >= (i32)0)
            {
            u8 dg[10];
            i32 x = v;
            for (i32 i = (i32)9; i >= (i32)0; i = i - (i32)1)
                {
                dg[i] = (u8)((i32)'0' + x % (i32)10);
                x = x / (i32)10;
                }
            o.appendBytes(&dg[0], (u32)10);
            }
        o.appendByte((u8)13);
        o.appendByte((u8)10);
        }
    // A picture as a CF_DIB: 32 bits a pixel, bottom row first.
    static Data* w32DibOf(UXImage* im)
        {
        i32 w = im.w;
        i32 h = im.h;
        Data* o = Data.withCapacity((u32)((i64)40 + (i64)w * (i64)h * (i64)4));
        u8 hd[40];
        for (i32 i = (i32)0; i < (i32)40; i = i + (i32)1)
            {
            hd[i] = (u8)0;
            }
        hd[0] = (u8)40;
        u32 uw = (u32)w;
        u32 uh = (u32)h;
        for (i32 i = (i32)0; i < (i32)4; i = i + (i32)1)
            {
            hd[4 + i] = (u8)((uw >> (u32)(i * (i32)8)) & (u32)255);
            hd[8 + i] = (u8)((uh >> (u32)(i * (i32)8)) & (u32)255);
            }
        hd[12] = (u8)1;
        hd[14] = (u8)32;
        o.appendBytes(&hd[0], (u32)40);
        for (i32 y = h - (i32)1; y >= (i32)0; y = y - (i32)1)
            {
            for (i32 x = (i32)0; x < w; x = x + (i32)1)
                {
                u32 p = im.px[y * w + x];
                o.appendByte((u8)(p & (u32)255));
                o.appendByte((u8)((p >> (u32)8) & (u32)255));
                o.appendByte((u8)((p >> (u32)16) & (u32)255));
                o.appendByte((u8)((p >> (u32)24) & (u32)255));
                }
            }
        return o;
        }
    bool clipboardWriteEnd(void)
        {
        if (!clipWriting)
            {
            return false;
            }
        clipWriting = false;
        pointer owner = (pointer)0;
        for (i32 i = (i32)1; i < gW32NextHandle && i < (i32)64; i = i + (i32)1)
            {
            if (gW32Hwnds[i] != (pointer)0)
                {
                owner = gW32Hwnds[i];
                break;
                }
            }
        if (owner == (pointer)0 || OpenClipboard(owner) == (i32)0)
            {
            return false;
            }
        EmptyClipboard();
        bool ok = true;
        if (clipOutText != (Data*)0)
            {
            u8* t = UXStr.cstr(clipOutText);
            i32 n = MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)t, (i32)-1, (pointer)0, (i32)0);
            pointer mem = n > (i32)0 ? GlobalAlloc((u32)GMEM_MOVEABLE, (u64)n * (u64)2) : (pointer)0;
            if (mem != (pointer)0)
                {
                MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)t, (i32)-1, GlobalLock(mem), n);
                GlobalUnlock(mem);
                ok = SetClipboardData((u32)CF_UNICODETEXT, mem) != (pointer)0 && ok;
                }
            delete t;
            }
        if (clipOutHtml != (Data*)0)
            {
            Data* cf = UXWin32Driver.w32CfHtml(clipOutHtml);
            ok = SetClipboardData(self.w32HtmlFormat(), UXWin32Driver.w32Block(cf.bytes(), (i32)cf.length(), (i32)1)) != (pointer)0 && ok;
            }
        if (clipOutPng != (Data*)0)
            {
            ok = SetClipboardData(self.w32PngFormat(), UXWin32Driver.w32Block(clipOutPng.bytes(), (i32)clipOutPng.length(), (i32)0)) != (pointer)0 && ok;
            UXImage* im = UXPng.decode(clipOutPng.bytes(), (i32)clipOutPng.length());
            if (im != (UXImage*)0)
                {
                Data* dib = UXWin32Driver.w32DibOf(im);
                SetClipboardData((u32)CF_DIB, UXWin32Driver.w32Block(dib.bytes(), (i32)dib.length(), (i32)0));
                }
            }
        CloseClipboard();
        clipOutText = (Data*)0;
        clipOutHtml = (Data*)0;
        clipOutPng = (Data*)0;
        return ok;
        }
    // a clipboard of the app's own (UXPasteboard.setGeneral): the fields' and text views' own cut, copy
    // and paste go through gW32PrivText while it is on (w32PrivClipMsg)
    bool clipboardSetPrivate(bool on)
        {
        gW32ClipPriv = on;
        w32PrivKeep((u8*)0);
        return true;
        }
    void clipboardPrivateSetText(u8* s)
        {
        w32PrivKeep(s != (u8*)0 ? s : (u8*)"");
        }
    u8* clipboardPrivateText(void)
        {
        return gW32PrivText;
        }
    i32 clipboardPrivateChangeCount(void)
        {
        return gW32PrivCount;
        }
    bool windowSetFrame(i32 handle, i32 x, i32 y, i32 w, i32 h)
        {
        if (handle <= (i32)0 || handle >= gW32NextHandle || gW32Hwnds[handle] == (pointer)0 || w <= (i32)0 || h <= (i32)0)
            {
            return false;
            }
        RECT rc;
        rc.left = (i32)0;
        rc.top = (i32)0;
        rc.right = w;
        rc.bottom = h;
        AdjustWindowRect((pointer)&rc, (u32)WS_OVERLAPPEDWINDOW, gW32Menu != (pointer)0 ? (i32)1 : (i32)0);
        SetWindowPos(gW32Hwnds[handle], (pointer)0, x, y, rc.right - rc.left, rc.bottom - rc.top, (u32)(SWP_NOZORDER | SWP_NOACTIVATE));
        return true;
        }
    // Where an open window is: its outer top-left on the screen (as windowSetFrame places it) and its
    // client size.
    bool windowGetFrame(i32 handle, i32* x, i32* y, i32* w, i32* h)
        {
        if (handle <= (i32)0 || handle >= gW32NextHandle || gW32Hwnds[handle] == (pointer)0)
            {
            return false;
            }
        RECT wr;
        RECT cr;
        if (GetWindowRect(gW32Hwnds[handle], (pointer)&wr) == (i32)0 || GetClientRect(gW32Hwnds[handle], (pointer)&cr) == (i32)0)
            {
            return false;
            }
        x[0] = wr.left;
        y[0] = wr.top;
        w[0] = cr.right - cr.left;
        h[0] = cr.bottom - cr.top;
        return true;
        }
    // For tests: whether the native list at node lets several rows be selected (-1: no list there).
    i32 testTableMulti(i32 handle, i32 node)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32TreeOf[handle] == (pointer)0)
            {
            return (i32)-1;
            }
        W32Tree* t = (W32Tree*)gW32TreeOf[handle];
        if (node < (i32)0 || node >= t.count || t.nodes[node].ctrl == (pointer)0)
            {
            return (i32)-1;
            }
        pointer c = t.nodes[node].ctrl;
        return ((u64)GetWindowLongPtrA(c, (i32)GWL_STYLE) & (u64)LVS_SINGLESEL) != (u64)0 ? (i32)0 : (i32)1;
        }
    // The smallest the window's content may be made by hand (WM_GETMINMAXINFO).
    void windowSetMinSize(i32 handle, i32 w, i32 h)
        {
        if (handle > (i32)0 && handle < (i32)64)
            {
            gW32MinW[handle] = w;
            gW32MinH[handle] = h;
            }
        }
    // The item of the native tree at `node` under window point (x, y): TVM_HITTEST, then its lParam.
    pointer outlineItemAt(i32 handle, i32 node, i32 x, i32 y)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32TreeOf[handle] == (pointer)0)
            {
            return (pointer)0;
            }
        W32Tree* t = (W32Tree*)gW32TreeOf[handle];
        if (node < (i32)0 || node >= t.count)
            {
            return (pointer)0;
            }
        pointer c = t.nodes[node].ctrl;
        if (c == (pointer)0 || self.effectiveHidden(gW32TreeOf[handle], node) != (i32)0)
            {
            return (pointer)0; // the toolkit's own say, not the OS's: a covered window is still there
            }
        POINT p;
        p.x = x;
        p.y = y;
        ClientToScreen(gW32Hwnds[handle], (pointer)&p);
        ScreenToClient(c, (pointer)&p);
        RECT r;
        GetClientRect(c, (pointer)&r);
        if (p.x < (i32)0 || p.y < (i32)0 || p.x >= r.right || p.y >= r.bottom)
            {
            return (pointer)0;
            }
        TVHITTESTINFO hi;
        hi.ptx = p.x;
        hi.pty = p.y;
        hi.flags = (u32)0;
        hi.hItem = (pointer)0;
        pointer it = SendMessageA(c, (u32)TVM_HITTEST, (pointer)0, (pointer)&hi);
        if (it == (pointer)0)
            {
            return (pointer)0;
            }
        TVITEM ti;
        w32TvitemInit(&ti);
        ti.mask = (u32)(TVIF_PARAM | TVIF_HANDLE);
        ti.hItem = it;
        SendMessageA(c, (u32)TVM_GETITEMA, (pointer)0, (pointer)&ti);
        return ti.lParam;
        }
    // A connection's line above the native controls: a click-through layered window over the
    // content, keyed on one colour so only the line shows.
    void windowLine(i32 handle, i32 on, i32 x0, i32 y0, i32 x1, i32 y1, i32 hx, i32 hy, i32 hw, i32 hh)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32Hwnds[handle] == (pointer)0)
            {
            return;
            }
        if (on == (i32)0)
            {
            if (gW32LineWin[handle] != (pointer)0)
                {
                ShowWindow(gW32LineWin[handle], (i32)SW_HIDE);
                }
            gW32LineOn[handle] = (i32)0;
            return;
            }
        i32 b = handle * (i32)8;
        gW32LineV[b] = x0;
        gW32LineV[b + (i32)1] = y0;
        gW32LineV[b + (i32)2] = x1;
        gW32LineV[b + (i32)3] = y1;
        gW32LineV[b + (i32)4] = hx;
        gW32LineV[b + (i32)5] = hy;
        gW32LineV[b + (i32)6] = hw;
        gW32LineV[b + (i32)7] = hh;
        pointer main = gW32Hwnds[handle];
        RECT rc;
        GetClientRect(main, (pointer)&rc);
        POINT o;
        o.x = (i32)0;
        o.y = (i32)0;
        ClientToScreen(main, (pointer)&o);
        if (gW32LineClass == (i32)0)
            {
            WNDCLASSA wc;
            wc.style = (u32)0;
            wc.cbClsExtra = (i32)0;
            wc.cbWndExtra = (i32)0;
            wc.hIcon = (pointer)0;
            wc.hCursor = (pointer)0;
            wc.hbrBackground = (pointer)0;
            wc.lpszMenuName = (pointer)0;
            wc.lpfnWndProc = (pointer)&UXLine32Proc;
            wc.hInstance = gW32Inst;
            wc.lpszClassName = (pointer) "UXLine32";
            RegisterClassA((pointer)&wc);
            gW32LineClass = (i32)1;
            }
        if (gW32LineWin[handle] == (pointer)0)
            {
            pointer lw = w32Create((u32)(WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE),
                                         (pointer) "UXLine32", (pointer) "", (u32)WS_POPUP,
                                         o.x, o.y, rc.right, rc.bottom, main, (pointer)0, gW32Inst, (pointer)0);
            SetLayeredWindowAttributes(lw, (u32)$00FF00FF, (u8)255, (u32)LWA_COLORKEY);
            SetWindowLongPtrA(lw, (i32)GWLP_USERDATA, (pointer)handle);
            gW32LineWin[handle] = lw;
            }
        pointer w = gW32LineWin[handle];
        SetWindowPos(w, (pointer)0, o.x, o.y, rc.right, rc.bottom, (u32)(SWP_NOZORDER | SWP_NOACTIVATE));
        ShowWindow(w, (i32)SW_SHOWNOACTIVATE);
        gW32LineOn[handle] = (i32)1;
        InvalidateRect(w, (pointer)0, (i32)1);
        UpdateWindow(w);
        }
    // A context menu: TrackPopupMenu, which returns the pick (TPM_RETURNCMD) once the menu closes.
    i32 menuPopUp(i32 handle, pointer titles, pointer flags, i32 n, i32 x, i32 y)
        {
        u8** ts = (u8**)titles;
        i32* fs = (i32*)flags;
        if (gW32MenuTestPick != (i32)-2)
            {
            i32 at = (i32)0;
            for (i32 i = (i32)0; i < n && at < (i32)500; i = i + (i32)1)
                {
                if (i > (i32)0)
                    {
                    gW32MenuTestTitles[at] = (u8)'|';
                    at = at + (i32)1;
                    }
                u8* t = (fs[i] & (i32)1) != (i32)0 ? (u8*)"-" : (fs[i] & (i32)8) != (i32)0 ? (u8*)"<" : ts[i];
                for (i32 j = (i32)0; t[j] != (u8)0 && at < (i32)500; j = j + (i32)1)
                    {
                    gW32MenuTestTitles[at] = t[j];
                    at = at + (i32)1;
                    }
                if ((fs[i] & (i32)4) != (i32)0 && at < (i32)500)
                    {
                    gW32MenuTestTitles[at] = (u8)'>';
                    at = at + (i32)1;
                    }
                }
            gW32MenuTestTitles[at] = (u8)0;
            i32 pick = gW32MenuTestPick;
            gW32MenuTestPick = (i32)-2;
            return pick;
            }
        if (handle <= (i32)0 || handle >= (i32)64 || gW32Hwnds[handle] == (pointer)0 || n <= (i32)0)
            {
            return (i32)-1;
            }
        pointer m = w32PopupMenu(ts, fs, n);
        POINT p;
        p.x = x;
        p.y = y;
        ClientToScreen(gW32Hwnds[handle], (pointer)&p);
        i32 r = TrackPopupMenu(m, (u32)(TPM_RETURNCMD | TPM_NONOTIFY), p.x, p.y, (i32)0, gW32Hwnds[handle], (pointer)0);
        DestroyMenu(m);
        return r - (i32)1;
        }
    // ---- status items: tray icons (Shell_NotifyIconA) -------------------------------------------------
    i32 statusItemCreate(void)
        {
        for (i32 i = (i32)1; i < (i32)UX_W32_MAX_TRAY; i = i + (i32)1)
            {
            if (!gW32TrayUsed[i])
                {
                gW32TrayUsed[i] = true;
                gW32TrayHidden[i] = false;
                gW32TrayAdded[i] = w32TrayNotify(i, (u32)0); // NIM_ADD
                return i;
                }
            }
        return (i32)0;
        }
    void w32TrayUpdate(i32 id)
        {
        if (id <= (i32)0 || id >= (i32)UX_W32_MAX_TRAY || !gW32TrayUsed[id])
            {
            return;
            }
        if (gW32TrayAdded[id])
            {
            w32TrayNotify(id, (u32)1); // NIM_MODIFY
            }
        else
            {
            gW32TrayAdded[id] = w32TrayNotify(id, (u32)0);
            }
        }
    void statusItemImage(i32 id, u32* px, i32 w, i32 h, i32 template)
        {
        if (id <= (i32)0 || id >= (i32)UX_W32_MAX_TRAY || !gW32TrayUsed[id])
            {
            return;
            }
        pointer old = gW32TrayIcon[id];
        gW32TrayIcon[id] = w32_app_icon_make((u8*)px, w, h, (i32)1); // 0xAARRGGBB words: B, G, R, A bytes
        self.w32TrayUpdate(id);
        if (old != (pointer)0)
            {
            w32DestroyIcon(old);
            }
        }
    void statusItemTitle(i32 id, u8* title)
        {
        if (id > (i32)0 && id < (i32)UX_W32_MAX_TRAY)
            {
            UXStr.drop(gW32TrayBadge[id]);
            gW32TrayBadge[id] = UXStr.keep(title);
            self.w32TrayUpdate(id);
            }
        }
    void statusItemToolTip(i32 id, u8* tip)
        {
        if (id > (i32)0 && id < (i32)UX_W32_MAX_TRAY)
            {
            UXStr.drop(gW32TrayTip[id]);
            gW32TrayTip[id] = UXStr.keep(tip);
            self.w32TrayUpdate(id);
            }
        }
    void statusItemAccessibilityLabel(i32 id, u8* label)
        {
        if (id > (i32)0 && id < (i32)UX_W32_MAX_TRAY)
            {
            UXStr.drop(gW32TrayLabel[id]);
            gW32TrayLabel[id] = UXStr.keep(label);
            self.w32TrayUpdate(id);
            }
        }
    void statusItemVisible(i32 id, i32 on)
        {
        if (id > (i32)0 && id < (i32)UX_W32_MAX_TRAY)
            {
            gW32TrayHidden[id] = on == (i32)0;
            self.w32TrayUpdate(id);
            }
        }
    void statusItemRemove(i32 id)
        {
        if (id <= (i32)0 || id >= (i32)UX_W32_MAX_TRAY || !gW32TrayUsed[id])
            {
            return;
            }
        if (gW32TrayAdded[id])
            {
            w32TrayNotify(id, (u32)2); // NIM_DELETE
            }
        if (gW32TrayIcon[id] != (pointer)0)
            {
            w32DestroyIcon(gW32TrayIcon[id]);
            }
        gW32TrayIcon[id] = (pointer)0;
        gW32TrayUsed[id] = false;
        gW32TrayAdded[id] = false;
        }
    // The tray menu: at the pointer, with the tray window in front (else it does not close on a click
    // elsewhere), and a message after it (else it may not show the second time).
    i32 statusItemMenu(i32 id, pointer titles, pointer flags, i32 n)
        {
        if (gW32MenuTestPick != (i32)-2)
            {
            return self.menuPopUp((i32)0, titles, flags, n, (i32)0, (i32)0); // a test's answer, as for a context menu
            }
        pointer tw = w32TrayWindow();
        if (tw == (pointer)0 || n <= (i32)0)
            {
            return (i32)-1;
            }
        u8** ts = (u8**)titles;
        i32* fs = (i32*)flags;
        pointer m = w32PopupMenu(ts, fs, n);
        POINT p;
        p.x = (i32)0;
        p.y = (i32)0;
        GetCursorPos((pointer)&p);
        SetForegroundWindow(tw);
        i32 r = TrackPopupMenu(m, (u32)(TPM_RETURNCMD | TPM_NONOTIFY), p.x, p.y, (i32)0, tw, (pointer)0);
        PostMessageA(tw, (u32)0, (pointer)0, (pointer)0); // WM_NULL
        DestroyMenu(m);
        return r - (i32)1;
        }
    // ---- opening at login: the user's Run key, "<program>" --login ---------------------------------------
    i32 loginItemState(u8* ident)
        {
        pointer h = w32RunKey((u32)$20019); // KEY_READ
        if (h == (pointer)0)
            {
            return (i32)0;
            }
        W32RegQueryValueFn* q = (W32RegQueryValueFn*)w32Advapi((u8*)"RegQueryValueExA");
        W32RegCloseKeyFn* c = (W32RegCloseKeyFn*)w32Advapi((u8*)"RegCloseKey");
        bool there = q != (W32RegQueryValueFn*)0 && q(h, ident, (pointer)0, (pointer)0, (pointer)0, (pointer)0) == (i32)0;
        if (c != (W32RegCloseKeyFn*)0)
            {
            c(h);
            }
        return there ? (i32)1 : (i32)0;
        }
    i32 loginItemSet(u8* ident, i32 on)
        {
        pointer h = w32RunKey((u32)$20006); // KEY_WRITE
        if (h == (pointer)0)
            {
            return (i32)0;
            }
        i32 r = (i32)-1;
        if (on != (i32)0)
            {
            W32RegSetValueFn* set = (W32RegSetValueFn*)w32Advapi((u8*)"RegSetValueExA");
            u8* exe = w32ExePath();
            u8* cmd = UXStr.append(UXStr.append(UXStr.append((u8*)"\"", exe), (u8*)"\""), (u8*)" --login");
            u32 len = (u32)0;
            while (cmd[len] != (u8)0)
                {
                len = len + (u32)1;
                }
            if (set != (W32RegSetValueFn*)0)
                {
                r = set(h, ident, (u32)0, (u32)1, cmd, len + (u32)1); // REG_SZ, with its NUL
                }
            free((pointer)exe);
            }
        else
            {
            W32RegDeleteValueFn* del = (W32RegDeleteValueFn*)w32Advapi((u8*)"RegDeleteValueA");
            r = del != (W32RegDeleteValueFn*)0 ? del(h, ident) : (i32)-1;
            if (r == (i32)2)
                {
                r = (i32)0; // ERROR_FILE_NOT_FOUND: it was not there
                }
            }
        W32RegCloseKeyFn* c = (W32RegCloseKeyFn*)w32Advapi((u8*)"RegCloseKey");
        if (c != (W32RegCloseKeyFn*)0)
            {
            c(h);
            }
        return r == (i32)0 ? (i32)1 : (i32)0;
        }
    i32 windowCreate(i32 x, i32 y, i32 w, i32 h)
        {
        // The neutral w,h is the CONTENT size; grow it to the outer window size so the client area
        // (where the toolkit lays out) actually gets w x h.  No WS_*SCROLL — the toolkit's scrollable
        // views (the table) own their own scrolling; a window-level bar would be spurious.
        u32 style = (u32)WS_OVERLAPPEDWINDOW;
        RECT rc;
        rc.left = (i32)0;
        rc.top = (i32)0;
        rc.right = w;
        rc.bottom = h;
        AdjustWindowRect((pointer)&rc, style, gW32Menu != (pointer)0 ? (i32)1 : (i32)0);
        pointer hwnd = w32Create((u32)0, (pointer) "UXWin32", (pointer) "UXKit",
                                       style, x, y, rc.right - rc.left, rc.bottom - rc.top, (pointer)0, (pointer)0, gW32Inst, (pointer)0);
        i32 handle = (i32)0; // reuse a freed slot if there is one,
        // so create/destroy loops stay bounded
        for (i32 i = (i32)1; i < gW32NextHandle; i = i + (i32)1)
            {
            if (gW32Hwnds[i] == (pointer)0)
                {
                handle = i;
                break;
                }
            }
        if (handle == (i32)0)
            {
            handle = gW32NextHandle;
            gW32NextHandle = gW32NextHandle + (i32)1;
            }
        gW32Hwnds[handle] = hwnd;
        DragAcceptFiles(hwnd, (i32)1); // files dragged in from Explorer: WM_DROPFILES
        gW32MinW[handle] = (i32)0;
        gW32MinH[handle] = (i32)0;
        w32_app_icon_apply(hwnd); // an app icon set before this window opened
        w32DarkFrame(handle, hwnd, uxAskDarkAppearance()); // a dark app's window opens with a dark frame
        gW32WinH[handle] = h;
        gW32ScrollY[handle] = (i32)0;
        gW32ScrollMax[handle] = (i32)0;
        gW32WinW[handle] = w;
        gW32ScrollX[handle] = (i32)0;
        gW32ScrollMaxX[handle] = (i32)0;
        gW32Native = gW32Native + (i32)1;
        // app menu is per-window on Win32
        if (gW32Menu != (pointer)0)
            {
            SetMenu(hwnd, gW32Menu);
            }
        return handle;
        }
    void windowSetContent(i32 handle, pointer fn, pointer ud)
        {
        gW32ContentFn = fn;
        SetWindowLongPtrA(gW32Hwnds[handle], (i32)GWLP_USERDATA, ud); // reverse map
        }
    // A sheet: owned by its parent (on top of it, minimised with it, out of the taskbar), no minimise or
    // maximise box, centred over it, and the parent takes no input until the sheet closes -- as a modal
    // dialog of that window does.  Windows has no sheet that slides out of the title bar.
    void windowMakeSheet(i32 handle, i32 parent, i32 style)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || parent <= (i32)0 || parent >= (i32)64 || gW32Hwnds[parent] == (pointer)0)
            {
            return;
            }
        pointer hw = gW32Hwnds[handle];
        pointer ph = gW32Hwnds[parent];
        gW32SheetOf[handle] = parent;
        SetWindowLongPtrA(hw, (i32)-8, ph); // GWLP_HWNDPARENT: the owner
        u32 st = (u32)(i64)GetWindowLongPtrA(hw, (i32)GWL_STYLE);
        st = st & ~((u32)$00020000 | (u32)$00010000); // WS_MINIMIZEBOX | WS_MAXIMIZEBOX
        SetWindowLongPtrA(hw, (i32)GWL_STYLE, (pointer)(i64)st);
        RECT pr;
        GetWindowRect(ph, (pointer)&pr);
        RECT sr;
        GetWindowRect(hw, (pointer)&sr);
        i32 sw = sr.right - sr.left;
        i32 sh = sr.bottom - sr.top;
        i32 x = pr.left + (pr.right - pr.left - sw) / (i32)2;
        i32 y = pr.top + (i32)40;
        SetWindowPos(hw, (pointer)0, x, y, sw, sh, (u32)$0024); // SWP_NOZORDER | SWP_FRAMECHANGED
        EnableWindow(ph, (i32)0);
        }
    // A utility window: owned by owner (it stays above it and goes with it), a tool window's small
    // title bar and no taskbar button, no minimise or maximise box -- and not modal: the owner stays
    // enabled.
    void windowMakeUtility(i32 handle, i32 owner)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32Hwnds[handle] == (pointer)0)
            {
            return;
            }
        pointer hw = gW32Hwnds[handle];
        if (owner > (i32)0 && owner < (i32)64 && gW32Hwnds[owner] != (pointer)0)
            {
            SetWindowLongPtrA(hw, (i32)-8, gW32Hwnds[owner]); // GWLP_HWNDPARENT: the owner
            }
        u32 st = (u32)(i64)GetWindowLongPtrA(hw, (i32)GWL_STYLE);
        st = st & ~((u32)$00020000 | (u32)$00010000); // WS_MINIMIZEBOX | WS_MAXIMIZEBOX
        SetWindowLongPtrA(hw, (i32)GWL_STYLE, (pointer)(i64)st);
        u32 ex = (u32)(i64)GetWindowLongPtrA(hw, (i32)-20); // GWL_EXSTYLE
        ex = ex | (u32)$00000080;                          // WS_EX_TOOLWINDOW
        SetWindowLongPtrA(hw, (i32)-20, (pointer)(i64)ex);
        SetWindowPos(hw, (pointer)0, (i32)0, (i32)0, (i32)0, (i32)0, (u32)$0027); // NOSIZE|NOMOVE|NOZORDER|FRAMECHANGED
        }
    void windowOpen(i32 handle, i32 x, i32 y, i32 w, i32 h)
        {
        ShowWindow(gW32Hwnds[handle], (i32)SW_SHOW); // just map it; the caller's displayAll paints
        }
    // The displays (UXApplication.displays): each monitor's rectangle (top-down virtual-screen
    // coordinates, the primary's top-left at the origin) and whether it is the primary one.
    i32 displayList(i32* out, i32 cap)
        {
        w32EnumMons();
        for (i32 i = (i32)0; i < gW32MonCount && i < cap; i = i + (i32)1)
            {
            for (i32 k = (i32)0; k < (i32)5; k = k + (i32)1)
                {
                out[i * (i32)5 + k] = gW32Mons[i * (i32)5 + k];
                }
            }
        return gW32MonCount;
        }
    // A cover window (UXScreenSaver, UXWindow.openCover): a borderless topmost popup, not in the
    // taskbar, sized to the monitor it covers.
    i32 windowCreateCover(i32 x, i32 y, i32 w, i32 h, i32 display)
        {
        w32EnumMons();
        i32 mx = x;
        i32 my = y;
        i32 mw = w;
        i32 mh = h;
        if (display >= (i32)0 && display < gW32MonCount)
            {
            i32 k = display * (i32)5;
            mx = gW32Mons[k];
            my = gW32Mons[k + (i32)1];
            mw = gW32Mons[k + (i32)2];
            mh = gW32Mons[k + (i32)3];
            }
        pointer hwnd = w32Create((u32)$00000008 | (u32)$00000080, (pointer) "UXWin32", (pointer) "UXKit",
                                 (u32)WS_POPUP, mx, my, mw, mh, (pointer)0, (pointer)0, gW32Inst, (pointer)1);
        if (hwnd == (pointer)0)
            {
            return (i32)0;
            }
        i32 handle = (i32)0;
        for (i32 i = (i32)1; i < gW32NextHandle; i = i + (i32)1)
            {
            if (gW32Hwnds[i] == (pointer)0)
                {
                handle = i;
                break;
                }
            }
        if (handle == (i32)0)
            {
            handle = gW32NextHandle;
            gW32NextHandle = gW32NextHandle + (i32)1;
            }
        gW32Hwnds[handle] = hwnd;
        gW32Cover[handle] = true;
        gW32CoverDisplay[handle] = display;
        gW32CoverCursor[handle] = false;
        gW32Fs[handle] = false;
        gW32Native = gW32Native + (i32)1;
        return handle;
        }
    void windowOpenCover(i32 handle)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32Hwnds[handle] == (pointer)0)
            {
            return;
            }
        pointer hw = gW32Hwnds[handle];
        i32 k = gW32CoverDisplay[handle] * (i32)5;
        if (gW32CoverDisplay[handle] >= (i32)0 && gW32CoverDisplay[handle] < gW32MonCount)
            {
            SetWindowPos(hw, (pointer)-1, gW32Mons[k], gW32Mons[k + (i32)1], gW32Mons[k + (i32)2], gW32Mons[k + (i32)3],
                         (u32)$0040); // SWP_SHOWWINDOW
            ShowWindow(hw, (i32)SW_SHOW);
            }
        else
            {
            ShowWindow(hw, (i32)SW_SHOW);
            }
        SetForegroundWindow(hw);
        SetFocus(hw);
        if (!gW32CoverCursor[handle])
            {
            ShowCursor((i32)0);
            gW32CoverCursor[handle] = true;
            }
        }
    // An embedded window (UXWindow.openEmbedded, the Windows .scr /p preview): a child of the foreign
    // parent HWND, sized to the parent's client area, shown with windowOpen.
    i32 windowCreateEmbedded(pointer parent, i32 x, i32 y, i32 w, i32 h)
        {
        if (parent == (pointer)0)
            {
            return (i32)0;
            }
        i32 cw = w;
        i32 ch = h;
        RECT cr;
        if (GetClientRect(parent, (pointer)&cr) != (i32)0)
            {
            cw = cr.right - cr.left;
            ch = cr.bottom - cr.top;
            }
        if (cw < (i32)1)
            {
            cw = (i32)1;
            }
        if (ch < (i32)1)
            {
            ch = (i32)1;
            }
        pointer hwnd = w32Create((u32)0, (pointer) "UXWin32", (pointer) "UXKit",
                                 (u32)(WS_CHILD | WS_VISIBLE), x, y, cw, ch, parent, (pointer)0, gW32Inst, (pointer)0);
        if (hwnd == (pointer)0)
            {
            return (i32)0;
            }
        i32 handle = (i32)0;
        for (i32 i = (i32)1; i < gW32NextHandle; i = i + (i32)1)
            {
            if (gW32Hwnds[i] == (pointer)0)
                {
                handle = i;
                break;
                }
            }
        if (handle == (i32)0)
            {
            handle = gW32NextHandle;
            gW32NextHandle = gW32NextHandle + (i32)1;
            }
        gW32Hwnds[handle] = hwnd;
        gW32EmbedParent[handle] = parent;
        gW32MinW[handle] = (i32)0;
        gW32MinH[handle] = (i32)0;
        gW32WinW[handle] = cw;
        gW32WinH[handle] = ch;
        gW32Fs[handle] = false;
        gW32Native = gW32Native + (i32)1;
        return handle;
        }
    // Re-fit the embedded window to its parent's client area; 0 once the parent (or the window) is gone.
    i32 windowEmbeddedSync(i32 handle)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32Hwnds[handle] == (pointer)0 || gW32EmbedParent[handle] == (pointer)0)
            {
            return (i32)0;
            }
        pointer parent = gW32EmbedParent[handle];
        pointer hw = gW32Hwnds[handle];
        if (IsWindow(parent) == (i32)0 || IsWindow(hw) == (i32)0)
            {
            return (i32)0;
            }
        RECT cr;
        if (GetClientRect(parent, (pointer)&cr) == (i32)0)
            {
            return (i32)0;
            }
        i32 cw = cr.right - cr.left;
        i32 ch = cr.bottom - cr.top;
        if (cw < (i32)1)
            {
            cw = (i32)1;
            }
        if (ch < (i32)1)
            {
            ch = (i32)1;
            }
        RECT wr;
        if (GetWindowRect(hw, (pointer)&wr) != (i32)0 && (wr.right - wr.left != cw || wr.bottom - wr.top != ch))
            {
            SetWindowPos(hw, (pointer)0, (i32)0, (i32)0, cw, ch, (u32)(SWP_NOZORDER | SWP_NOMOVE | SWP_NOACTIVATE));
            }
        return (i32)1;
        }
    // Owned by a foreign HWND (the .scr /c:<hwnd> configure window): the parent of the window, in the
    // Win32 sense (GWLP_HWNDPARENT), which takes no input until the window closes.
    void windowSetOwner(i32 handle, pointer owner)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32Hwnds[handle] == (pointer)0 || owner == (pointer)0)
            {
            return;
            }
        SetWindowLongPtrA(gW32Hwnds[handle], (i32)-8, owner); // GWLP_HWNDPARENT
        gW32Owner[handle] = owner;
        if (IsWindow(owner) != (i32)0 && IsWindowEnabled(owner) != (i32)0)
            {
            EnableWindow(owner, (i32)0);
            gW32OwnerOff[handle] = true;
            }
        }
    // The system's idle time in seconds (no keyboard or mouse input on this desktop session), or -1
    // in a session with no interactive desktop (a service, session 0).  GetLastInputInfo counts
    // milliseconds in a 32-bit tick, so the difference is taken unsigned.
    i64 idleSeconds(void)
        {
        u32 sid = (u32)0;
        if (ProcessIdToSessionId((u32)GetCurrentProcessId(), &sid) != (i32)0 && sid == (u32)0)
            {
            return (i64)-1;
            }
        u32 lii[2];
        lii[0] = (u32)8;
        lii[1] = (u32)0;
        if (GetLastInputInfo((pointer)&lii[0]) == (i32)0)
            {
            return (i64)-1;
            }
        u32 now = GetTickCount();
        u32 elapsed = now - lii[1];
        return (i64)(elapsed / (u32)1000);
        }
    void windowDestroy(i32 handle)
        {
        // a sheet's parent takes input again BEFORE the sheet goes, so Windows gives it the activation
        i32 sp = gW32SheetOf[handle];
        gW32SheetOf[handle] = (i32)0;
        if (sp > (i32)0 && gW32Hwnds[sp] != (pointer)0)
            {
            EnableWindow(gW32Hwnds[sp], (i32)1);
            }
        w32ScrollerDropWindow(handle); // BEFORE the destroy: its children die with it
        // Every window carries the one app menu (menuShow), and DestroyWindow destroys the menu a window
        // carries: taken off first, or closing any second window would destroy every window's menu.
        if (gW32Menu != (pointer)0 && GetMenu(gW32Hwnds[handle]) == gW32Menu)
            {
            SetMenu(gW32Hwnds[handle], (pointer)0);
            }
        DestroyWindow(gW32Hwnds[handle]);
        gW32Hwnds[handle] = (pointer)0;
        // The slot is reused by the next window: nothing of this one's may carry over (a stale line
        // window, already destroyed with its owner, or a modified mark in the next window's title).
        gW32LineWin[handle] = (pointer)0;
        gW32LineOn[handle] = (i32)0;
        for (i32 k = (i32)0; k < (i32)8; k = k + (i32)1)
            {
            gW32LineV[handle * (i32)8 + k] = (i32)0;
            }
        gW32TreeOf[handle] = (pointer)0;
        gW32Fs[handle] = false;
        gW32FsStyle[handle] = (pointer)0;
        if (gW32Title[handle] != (u8*)0)
            {
            free((pointer)gW32Title[handle]);
            gW32Title[handle] = (u8*)0;
            }
        if (gW32Subtitle[handle] != (u8*)0)
            {
            free((pointer)gW32Subtitle[handle]);
            gW32Subtitle[handle] = (u8*)0;
            }
        gW32Modified[handle] = false;
        for (i32 n = (i32)0; n < (i32)4096; n = n + (i32)1)
            {
            gW32PopupSig[handle * (i32)4096 + n] = (u32)0;
            gW32SegSig[handle * (i32)4096 + n] = (u32)0;
            gW32ToolbarGen[handle * (i32)4096 + n] = (i32)0;
            }
        if (gW32Owner[handle] != (pointer)0)
            {
            if (gW32OwnerOff[handle] && IsWindow(gW32Owner[handle]) != (i32)0)
                {
                EnableWindow(gW32Owner[handle], (i32)1);
                }
            gW32Owner[handle] = (pointer)0;
            gW32OwnerOff[handle] = false;
            }
        gW32EmbedParent[handle] = (pointer)0;
        if (gW32Cover[handle])
            {
            if (gW32CoverCursor[handle])
                {
                ShowCursor((i32)1);
                gW32CoverCursor[handle] = false;
                }
            gW32Cover[handle] = false;
            gW32CoverDisplay[handle] = (i32)-1;
            }
        // No WM_QUIT here, even for the last window: whether the app ends with it is the app's choice
        // (UXApplication.setQuitsWhenLastWindowCloses), and its stop() wakes the loop (requestStop).
        gW32Native = gW32Native - (i32)1;
        }
    // Windows has one title, so UXKit's title, subtitle and modified flag are COMPOSED into it the
    // way Windows applications do it: "*Notes - draft" -- a leading "*" for unsaved changes (as
    // Notepad shows "*Untitled"), and the subtitle after a dash.
    // UXWorkspace.openURL and sign-in through the system browser (the loopback redirect waited on):
    // ShellExecuteW opens the URL in the default browser.  UXWorkspace has checked the scheme.
    i32 openURL(u8* url)
        {
        u16 wb[2048];
        i32 wn = (i32)0;
        u16* wu = w32Wide(url, (i32)-1, &wb[0], (i32)2048, &wn);
        u16 op[5];
        op[0] = (u16)111; op[1] = (u16)112; op[2] = (u16)101; op[3] = (u16)110; op[4] = (u16)0; // "open"
        pointer r = ShellExecuteW((pointer)0, (pointer)&op[0], (pointer)wu, (pointer)0, (pointer)0, (i32)1); // SW_SHOWNORMAL
        w32WideDone(wu, &wb[0]);
        return (i64)r > (i64)32 ? (i32)1 : (i32)0;
        }
    // UXWorkspace.openFile: the shell's "open" verb on the file.  Above 32 is success; SE_ERR_NOASSOC
    // (31: no app for the type) and every other error answer 0.  A '/' in the path becomes '\\'.
    i32 openFile(u8* path, u8* mime)
        {
        u8 nb[1024];
        i32 k = (i32)0;
        while (path[k] != (u8)0 && k < (i32)1023)
            {
            nb[k] = path[k] == (u8)'/' ? (u8)'\\' : path[k];
            k = k + (i32)1;
            }
        nb[k] = (u8)0;
        return self.openURL(&nb[0]);
        }
    i32 authStart(i32 handle, u8* url, u8* scheme, i32 ephemeral, pointer sess)
        {
        return ux_auth_loopback_start(url, sess, &self.openURL);
        }
    void authCancel(pointer sess)
        {
        ux_auth_loopback_cancel(sess);
        }
    void windowSetTitle(i32 handle, u8* s)
        {
        if (handle <= (i32)0 || handle >= (i32)64)
            {
            return;
            }
        if (gW32Title[handle] != (u8*)0)
            {
            free((pointer)gW32Title[handle]);
            }
        gW32Title[handle] = UXStr.dup(s != (u8*)0 ? s : (u8*)"");
        self.composeTitle(handle);
        }
    void composeTitle(i32 handle)
        {
        u8* base = gW32Title[handle] != (u8*)0 ? gW32Title[handle] : (u8*)"";
        u8* t = gW32Modified[handle] ? UXStr.append((u8*)"*", base) : base;
        if (gW32Subtitle[handle] != (u8*)0 && gW32Subtitle[handle][(i32)0] != (u8)0)
            {
            t = UXStr.append(UXStr.append(t, (u8*)" - "), gW32Subtitle[handle]);
            }
        // The window's class is ANSI, so SetWindowTextW would pass the title through UXWin32Proc in the
        // code page, and a character outside it would come out as "?".  DefWindowProcW stores the UTF-16
        // title as it is, and the caption is drawn from that.
        u16 wb[256];
        i32 wn = (i32)0;
        u16* w = w32Wide(t, (i32)-1, &wb[0], (i32)256, &wn);
        DefWindowProcW(gW32Hwnds[handle], (u32)WM_SETTEXT, (pointer)0, (pointer)w);
        w32WideDone(w, &wb[0]);
        }
    void windowSetSubtitle(i32 handle, u8* s)
        {
        if (handle <= (i32)0 || handle >= (i32)64)
            {
            return;
            }
        if (gW32Subtitle[handle] != (u8*)0)
            {
            free((pointer)gW32Subtitle[handle]);
            }
        gW32Subtitle[handle] = UXStr.dup(s != (u8*)0 ? s : (u8*)"");
        self.composeTitle(handle);
        }
    void windowSetInfo(i32 handle, u8* s)
        {
        }
    // One waveOut stream per sound; Windows mixes them.
    bool audioPlay(i16* pcm, i32 frames, i32 rate)
        {
        return w32_sound_play(pcm, frames, rate);
        }
    // The taskbar, Alt-Tab and title-bar icon of every window, now and opened later.
    bool appSetIcon(u8* data, i32 w, i32 h, i32 format)
        {
        pointer icon = w32_app_icon_make(data, w, h, format);
        if (icon == (pointer)0)
            {
            return false;
            }
        pointer old = gW32AppIcon;
        gW32AppIcon = icon;
        for (i32 k = (i32)1; k < (i32)64; k = k + (i32)1) // every slot of gW32Hwnds
            {
            w32_app_icon_apply(gW32Hwnds[k]);
            }
        if (old != (pointer)0)
            {
            pointer usr = LoadLibraryA("user32.dll");
            W32DestroyIconFn* d = (W32DestroyIconFn*)GetProcAddress(usr, (u8*)"DestroyIcon");
            if (d != (W32DestroyIconFn*)0)
                {
                d(old); // no window holds it any more
                }
            }
        return true;
        }
    // The window's icon is its DOCUMENT's: given a file path, the file's own shell icon (what
    // Explorer shows for it), set big and small with WM_SETICON -- the counterpart of AppKit's proxy
    // icon.  Anything that is not a file (a theme slice name, "") goes back to the app's icon.
    void windowSetIcon(i32 handle, u8* slice)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32Hwnds[handle] == (pointer)0)
            {
            return;
            }
        pointer big = (pointer)0;
        pointer small = (pointer)0;
        if (slice != (u8*)0 && slice[(i32)0] != (u8)0)
            {
            u16 wpath[520];
            if (MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)slice, (i32)-1, (pointer)&wpath[0], (i32)520) > (i32)0)
                {
                SHFILEINFOW fi;
                if (w32SHGetFileInfoW((pointer)&wpath[0], (u32)0, (pointer)&fi, (u32)sizeof(SHFILEINFOW), (u32)(SHGFI_ICON | SHGFI_LARGEICON)) != (pointer)0)
                    {
                    big = fi.hIcon;
                    }
                if (w32SHGetFileInfoW((pointer)&wpath[0], (u32)0, (pointer)&fi, (u32)sizeof(SHFILEINFOW), (u32)(SHGFI_ICON | SHGFI_SMALLICON)) != (pointer)0)
                    {
                    small = fi.hIcon;
                    }
                }
            }
        // no document: the app's own icon (appSetIcon), or none
        if (big == (pointer)0)
            {
            big = gW32AppIcon;
            }
        if (small == (pointer)0)
            {
            small = gW32AppIcon;
            }
        pointer oldBig = SendMessageA(gW32Hwnds[handle], (u32)WM_SETICON, (pointer)ICON_BIG, big);
        pointer oldSmall = SendMessageA(gW32Hwnds[handle], (u32)WM_SETICON, (pointer)ICON_SMALL, small);
        // the document icons this window had before are its own to free -- never the app's icon,
        // which every window shares
        if (oldBig != (pointer)0 && oldBig != big && oldBig != gW32AppIcon)
            {
            w32DestroyIcon(oldBig);
            }
        if (oldSmall != (pointer)0 && oldSmall != small && oldSmall != gW32AppIcon && oldSmall != oldBig)
            {
            w32DestroyIcon(oldSmall);
            }
        }
    void windowSetModified(i32 handle, bool m)
        {
        if (handle <= (i32)0 || handle >= (i32)64)
            {
            return;
            }
        gW32Modified[handle] = m;
        self.composeTitle(handle);
        }
    // Report the content extent: set the scrollbar range to content-minus-visible.  The native
    // bar then owns the thumb/track; the neutral layoutFor subtracts windowScrollY, so the tree
    // and hit-testing scroll together (§11 — "hit-testing scrolls for free").
    void windowContentSize(i32 handle, i32 w, i32 h)
        {
        i32 visV = gW32WinH[handle] - (i32)40; // approx client height (frame/scrollbar)
        i32 maxV = h - visV;
        if (maxV < (i32)0)
            {
            maxV = (i32)0;
            }
        gW32ScrollMax[handle] = maxV;
        if (gW32ScrollY[handle] > maxV)
            {
            gW32ScrollY[handle] = maxV;
            }
        SetScrollRange(gW32Hwnds[handle], (i32)SB_VERT, (i32)0, maxV, (i32)1);
        SetScrollPos(gW32Hwnds[handle], (i32)SB_VERT, gW32ScrollY[handle], (i32)1);

        i32 visH = gW32WinW[handle] - (i32)24; // approx client width
        i32 maxH = w - visH;
        if (maxH < (i32)0)
            {
            maxH = (i32)0;
            }
        gW32ScrollMaxX[handle] = maxH;
        if (gW32ScrollX[handle] > maxH)
            {
            gW32ScrollX[handle] = maxH;
            }
        SetScrollRange(gW32Hwnds[handle], (i32)SB_HORZ, (i32)0, maxH, (i32)1);
        SetScrollPos(gW32Hwnds[handle], (i32)SB_HORZ, gW32ScrollX[handle], (i32)1);
        }
    i32 windowScrollX(i32 handle)
        {
        return gW32ScrollX[handle];
        }
    i32 windowScrollY(i32 handle)
        {
        return gW32ScrollY[handle];
        }
    void windowSetScroll(i32 handle, i32 x, i32 y)
        {
        if (y < (i32)0)
            {
            y = (i32)0;
            }
        if (y > gW32ScrollMax[handle])
            {
            y = gW32ScrollMax[handle];
            }
        if (x < (i32)0)
            {
            x = (i32)0;
            }
        if (x > gW32ScrollMaxX[handle])
            {
            x = gW32ScrollMaxX[handle];
            }
        gW32ScrollY[handle] = y;
        gW32ScrollX[handle] = x;
        SetScrollPos(gW32Hwnds[handle], (i32)SB_VERT, y, (i32)1);
        SetScrollPos(gW32Hwnds[handle], (i32)SB_HORZ, x, (i32)1);
        InvalidateRect(gW32Hwnds[handle], (pointer)0, (i32)1);
        UpdateWindow(gW32Hwnds[handle]);
        }
    // the client rect
    void windowContentGeometry(i32 handle, i32* w, i32* h)
        {
        RECT rc;
        rc.left = (i32)0;
        rc.top = (i32)0;
        rc.right = (i32)0;
        rc.bottom = (i32)0;
        GetClientRect(gW32Hwnds[handle], (pointer)&rc);
        w[0] = rc.right - rc.left;
        h[0] = rc.bottom - rc.top;
        }
    // Into a 32-bit top-down DIB section.  On Windows the driver renders the window's own content
    // itself (the content pass WM_PAINT runs, the GL frame included), which holds whether or not the
    // window is composited: the compositor's copy of a window on a desktop nobody is looking at may
    // never get the toolkit's paint.  Each child control then prints itself over it (WM_PRINT, see
    // w32PrintChildren).  Under Wine, the window DC's pixels: Wine keeps a surface for each window,
    // children included, even when covered.
    i32 windowSnapshot(i32 handle, i32 x, i32 y, i32 w, i32 h, u32* out)
        {
        pointer hwnd = handle > (i32)0 && handle < (i32)64 ? gW32Hwnds[handle] : (pointer)0;
        w32_snap_load();
        if (hwnd == (pointer)0 || gW32CreateDIBSection == (pointer)0 || gW32BitBlt == (pointer)0)
            {
            return (i32)0;
            }
        RECT crc;
        GetClientRect(hwnd, (pointer)&crc);
        i32 cw = crc.right;
        i32 ch = crc.bottom;
        if (cw <= (i32)0 || ch <= (i32)0 || x + w > cw || y + h > ch)
            {
            return (i32)0;
            }
        W32BmiHeader bmi;
        u8* z = (u8*)&bmi;
        for (i32 i = (i32)0; i < (i32)40; i = i + (i32)1)
            {
            z[i] = (u8)0;
            }
        bmi.biSize = (u32)40;
        bmi.biWidth = cw;
        bmi.biHeight = (i32)0 - ch; // top-down
        bmi.biPlanes = (u16)1;
        bmi.biBitCount = (u16)32;
        pointer bits = (pointer)0;
        W32CreateDIBSectionFn* mk = (W32CreateDIBSectionFn*)gW32CreateDIBSection;
        pointer dib = mk((pointer)0, (pointer)&bmi, (u32)0, &bits, (pointer)0, (u32)0);
        if (dib == (pointer)0 || bits == (pointer)0)
            {
            return (i32)0;
            }
        pointer mem = CreateCompatibleDC((pointer)0);
        pointer old = SelectObject(mem, dib);
        i32 ok = (i32)0;
        if (gW32UnderWine == (i32)0)
            {
            // the window's own paint into the bitmap -- the content pass WM_PAINT runs, the GL frame
            // blitted in it -- and then each child control printing itself over it
            RECT all;
            all.left = (i32)0;
            all.top = (i32)0;
            all.right = cw;
            all.bottom = ch;
            FillRect(mem, (pointer)&all, gW32FaceBrush); // the class background
            pointer ud = GetWindowLongPtrA(hwnd, (i32)GWLP_USERDATA);
            if (ud != (pointer)0 && gW32ContentFn != (pointer)0)
                {
                pointer was = gW32CurHdc;
                gW32CurHdc = mem;
                SelectObject(mem, gW32Font);
                UXContentFn* f = (UXContentFn*)gW32ContentFn;
                f((i32)0, (i32)0, (i32)0, cw, ch, ud);
                gW32CurHdc = was;
                }
            // each child control printing itself over the render
            w32PrintChildren(hwnd, (u32*)bits, cw, ch);
            ok = (i32)1;
            }
        else
            {
            pointer wdc = GetDC(hwnd);
            W32BitBltFn* bb = (W32BitBltFn*)gW32BitBlt;
            ok = bb(mem, (i32)0, (i32)0, cw, ch, wdc, (i32)0, (i32)0, (u32)$00CC0020); // SRCCOPY
            ReleaseDC(hwnd, wdc);
            }
        u32* px = (u32*)bits;
        for (i32 j = (i32)0; j < h; j = j + (i32)1)
            {
            for (i32 i = (i32)0; i < w; i = i + (i32)1)
                {
                out[j * w + i] = (u32)$FF000000 | (px[(y + j) * cw + x + i] & (u32)$00FFFFFF);
                }
            }
        SelectObject(mem, old);
        DeleteDC(mem);
        DeleteObject(dib);
        return ok != (i32)0 ? (i32)1 : (i32)0;
        }
    void windowInvalidate(i32 handle)
        {
        InvalidateRect(gW32Hwnds[handle], (pointer)0, (i32)1);
        w32ScrollersInvalidate(handle); // the scroll containers are separate HWNDs — see the table
        UpdateWindow(gW32Hwnds[handle]);
        }
    void windowOrderFront(i32 handle)
        {
        BringWindowToTop(gW32Hwnds[handle]);
        SetForegroundWindow(gW32Hwnds[handle]);
        }
    // UXWindow.minimize/zoom/restore: 0 normal, 1 minimised, 2 maximised.
    void windowSetState(i32 handle, i32 state)
        {
        if (handle <= (i32)0 || gW32Hwnds[handle] == (pointer)0)
            {
            return;
            }
        ShowWindow(gW32Hwnds[handle], state == (i32)1 ? (i32)SW_MINIMIZE : state == (i32)2 ? (i32)SW_MAXIMIZE : (i32)SW_RESTORE);
        }
    i32 windowState(i32 handle)
        {
        if (handle <= (i32)0 || gW32Hwnds[handle] == (pointer)0)
            {
            return (i32)0;
            }
        if (IsIconic(gW32Hwnds[handle]) != (i32)0)
            {
            return (i32)1;
            }
        return IsZoomed(gW32Hwnds[handle]) != (i32)0 ? (i32)2 : (i32)0;
        }
    // UXWindow.setFullScreen: Windows has no full-screen mode of its own, so the window loses its frame
    // and covers its monitor (as a video player or a browser's F11 does); leaving puts back its style and
    // the rectangle it had.
    void windowSetFullScreen(i32 handle, i32 on)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32Hwnds[handle] == (pointer)0 || (on != (i32)0) == gW32Fs[handle])
            {
            return;
            }
        pointer h = gW32Hwnds[handle];
        if (on != (i32)0)
            {
            gW32FsStyle[handle] = GetWindowLongPtrA(h, (i32)GWL_STYLE);
            RECT wr;
            GetWindowRect(h, (pointer)&wr);
            gW32FsRect[handle * (i32)4] = wr.left;
            gW32FsRect[handle * (i32)4 + (i32)1] = wr.top;
            gW32FsRect[handle * (i32)4 + (i32)2] = wr.right - wr.left;
            gW32FsRect[handle * (i32)4 + (i32)3] = wr.bottom - wr.top;
            i32 mi[10];
            mi[0] = (i32)40;
            i32 mx = (i32)0;
            i32 my = (i32)0;
            i32 mw = GetSystemMetrics((i32)0);
            i32 mh = GetSystemMetrics((i32)1);
            if (GetMonitorInfoA(MonitorFromWindow(h, (u32)MONITOR_DEFAULTTONEAREST), (pointer)&mi[0]) != (i32)0)
                {
                mx = mi[1];
                my = mi[2];
                mw = mi[3] - mi[1];
                mh = mi[4] - mi[2];
                }
            u64 st = (u64)gW32FsStyle[handle];
            st = (st & ~(u64)WS_OVERLAPPEDWINDOW) | (u64)WS_POPUP;
            SetWindowLongPtrA(h, (i32)GWL_STYLE, (pointer)st);
            SetWindowPos(h, (pointer)0, mx, my, mw, mh, (u32)SWP_FRAMECHANGED | (u32)SWP_NOZORDER);
            gW32Fs[handle] = true;
            return;
            }
        SetWindowLongPtrA(h, (i32)GWL_STYLE, gW32FsStyle[handle]);
        SetWindowPos(h, (pointer)0, gW32FsRect[handle * (i32)4], gW32FsRect[handle * (i32)4 + (i32)1],
                     gW32FsRect[handle * (i32)4 + (i32)2], gW32FsRect[handle * (i32)4 + (i32)3],
                     (u32)SWP_FRAMECHANGED | (u32)SWP_NOZORDER);
        gW32Fs[handle] = false;
        }
    i32 windowFullScreen(i32 handle)
        {
        return handle > (i32)0 && handle < (i32)64 && gW32Fs[handle] ? (i32)1 : (i32)0;
        }
    // UXMenuItem.setTitle: the item's label is the title and, after a tab, its shortcut; the new title
    // keeps the shortcut part the label has now.
    void menuSetTitle(pointer menu, i32 titleOrd, i32 itemOrd, u8* title)
        {
        i32 id = self.menuId(titleOrd, itemOrd);
        pointer m = menu;
        u32 at = (u32)id;
        u32 by = (u32)MF_BYCOMMAND;
        if (id >= (i32)0 && id < (i32)4096 && gW32SubHolder[id] != (pointer)0)
            {
            m = gW32SubHolder[id];
            at = (u32)gW32SubPos[id];
            by = (u32)MF_BYPOSITION;
            }
        u32 st = GetMenuState(m, at, by);
        if (st == (u32)$FFFFFFFF)
            {
            return;
            }
        u8 old[256];
        old[0] = (u8)0;
        GetMenuStringA(m, at, (pointer)&old[0], (i32)256, by);
        u8* tail = (u8*)"";
        for (i32 i = (i32)0; old[i] != (u8)0; i = i + (i32)1)
            {
            if (old[i] == (u8)9)
                {
                tail = &old[i];
                break;
                }
            }
        u8* label = UXStr.append(title, tail);
        u16 b[256];
        i32 n = (i32)0;
        u16* w = w32Wide(label, (i32)-1, &b[0], (i32)256, &n);
        pointer idOrSub = (pointer)id;
        if (by == (u32)MF_BYPOSITION)
            {
            idOrSub = (pointer)(u64)GetMenuItemID(m, (i32)at);
            }
        ModifyMenuW(m, at, by | (u32)MF_STRING | (st & ((u32)MF_CHECKED | (u32)MF_GRAYED)), idOrSub, (pointer)w);
        w32WideDone(w, &b[0]);
        UXStr.drop(label);
        }
    // For tests: an item's label as the menu shows it (title, tab, shortcut).
    u8* testMenuTitle(pointer menu, i32 titleOrd, i32 itemOrd)
        {
        i32 id = self.menuId(titleOrd, itemOrd);
        u8* buf = (u8*)malloc((u32)256);
        buf[0] = (u8)0;
        if (id >= (i32)0 && id < (i32)4096 && gW32SubHolder[id] != (pointer)0)
            {
            GetMenuStringA(gW32SubHolder[id], (u32)gW32SubPos[id], (pointer)buf, (i32)256, (u32)MF_BYPOSITION);
            }
        else
            {
            GetMenuStringA(menu, (u32)id, (pointer)buf, (i32)256, (u32)MF_BYCOMMAND);
            }
        return buf;
        }
    // UXWindow.hide/show: SW_HIDE keeps the window and its child controls; SW_SHOW maps it again where it was.
    void windowSetVisible(i32 handle, bool on)
        {
        if (handle <= (i32)0 || gW32Hwnds[handle] == (pointer)0)
            {
            return;
            }
        ShowWindow(gW32Hwnds[handle], on ? (i32)SW_SHOW : (i32)SW_HIDE);
        if (on)
            {
            SetForegroundWindow(gW32Hwnds[handle]);
            }
        }
    // The common file dialogs, GetOpenFileName and GetSaveFileName.  (They were once thought to hang
    // under Wine; as with ChooseColor, what hung was a test with nothing to answer the modal dialog.)
    bool hasNativeFileOpen(void)
        {
        return true;
        }
    // no platform navigation stack here: UXNavigationController draws its own bar
    bool hasNativeNavigation(void)
        {
        return false;
        }
    pointer navAttach(i32 win, i32 navId, i32 x, i32 y, i32 w, i32 h)
        {
        return (pointer)0;
        }
    void navPush(pointer nav, u8* title, i32 animated)
        {
        }
    void navPop(pointer nav, i32 animated)
        {
        }
    bool hasNativeFileSave(void)
        {
        return true;
        }
    i32 fileSave(u8* prompt, u8* startDir, u8* defaultName, u8* out, i32 outCap)
        {
        return self.w32FileDialog(true, prompt, startDir, defaultName, out, outCap);
        }
    // The common colour dialog, ChooseColor, opened full (the custom-colour half with its R/G/B
    // fields) and seeded with the current colour.  (It was once thought to hang under Wine; what
    // hung was a test with nothing to answer the modal dialog.  A gate answers it through the hook.)
    bool hasNativeColorPicker(void)
        {
        return true;
        }
    i32 pickColor(i32 r, i32 g, i32 b, i32* outR, i32* outG, i32* outB)
        {
        u32 cust[16];
        for (i32 i = (i32)0; i < (i32)16; i = i + (i32)1)
            {
            cust[i] = (u32)$FFFFFF;
            }
        CHOOSECOLORA cc;
        u8* z = (u8*)&cc;
        for (i32 i = (i32)0; i < (i32)72; i = i + (i32)1)
            {
            z[i] = (u8)0;
            }
        cc.lStructSize = (u32)72;
        cc.hwndOwner = gW32Hwnds[(i32)1];
        cc.rgbResult = ((u32)b << 16) | ((u32)g << 8) | (u32)r; // a COLORREF is 0x00BBGGRR
        cc.lpCustColors = (pointer)&cust[0];
        cc.Flags = (u32)CC_RGBINIT | (u32)CC_FULLOPEN;
        if (gW32TestDialogHook != (pointer)0)
            {
            cc.Flags = cc.Flags | (u32)CC_ENABLEHOOK;
            cc.lpfnHook = gW32TestDialogHook;
            }
        if (ChooseColorA((pointer)&cc) == (i32)0)
            {
            return (i32)0;
            }
        outR[0] = (i32)(cc.rgbResult & (u32)$FF);
        outG[0] = (i32)((cc.rgbResult >> 8) & (u32)$FF);
        outB[0] = (i32)((cc.rgbResult >> 16) & (u32)$FF);
        return (i32)1;
        }
    // The common font dialog, ChooseFont, seeded with the family, size (points), weight and slant.
    bool hasNativeFontPicker(void)
        {
        return true;
        }
    i32 pickFont(u8* inF, i32 inS, i32 inB, i32 inI, u8* outF, i32 cap, i32* outS, i32* outB, i32* outI)
        {
        LOGFONTA lf;
        u8* z = (u8*)&lf;
        for (i32 i = (i32)0; i < (i32)60; i = i + (i32)1)
            {
            z[i] = (u8)0;
            }
        lf.lfHeight = (i32)0 - (inS * (i32)96 + (i32)36) / (i32)72; // points -> pixels at 96 dpi
        lf.lfWeight = inB != (i32)0 ? (i32)700 : (i32)400;
        lf.lfItalic = inI != (i32)0 ? (u8)1 : (u8)0;
        i32 k = (i32)0;
        while (inF != (u8*)0 && inF[k] != (u8)0 && k < (i32)31)
            {
            lf.lfFaceName[k] = inF[k];
            k = k + (i32)1;
            }
        lf.lfFaceName[k] = (u8)0;
        CHOOSEFONTA cf;
        u8* y = (u8*)&cf;
        for (i32 i = (i32)0; i < (i32)104; i = i + (i32)1)
            {
            y[i] = (u8)0;
            }
        cf.lStructSize = (u32)104;
        cf.hwndOwner = gW32Hwnds[(i32)1];
        cf.lpLogFont = (pointer)&lf;
        cf.iPointSize = inS * (i32)10;
        cf.Flags = (u32)CF_SCREENFONTS | (u32)CF_INITTOLOGFONTSTRUCT | (u32)CF_NOVERTFONTS;
        if (gW32TestDialogHook != (pointer)0)
            {
            cf.Flags = cf.Flags | (u32)CF_ENABLEHOOK;
            cf.lpfnHook = gW32TestDialogHook;
            }
        if (ChooseFontA((pointer)&cf) == (i32)0)
            {
            return (i32)0;
            }
        i32 n = (i32)0;
        while (lf.lfFaceName[n] != (u8)0 && n < cap - (i32)1 && n < (i32)31)
            {
            outF[n] = lf.lfFaceName[n];
            n = n + (i32)1;
            }
        outF[n] = (u8)0;
        outS[0] = (cf.iPointSize + (i32)5) / (i32)10; // tenths of a point -> points
        outB[0] = lf.lfWeight >= (i32)600 ? (i32)1 : (i32)0;
        outI[0] = lf.lfItalic != (u8)0 ? (i32)1 : (i32)0;
        return (i32)1;
        }
    // Measure in a DC of our own, not gW32CurHdc: line breaking happens during layout, outside any
    // WM_PAINT, when that handle is stale.  One screen-compatible DC, made on first use and kept.
    i32 nowMs(void)
        {
        return (i32)GetTickCount();
        }
    // The fine clock is the coarse one in microseconds: this backend's clock has no more
    // resolution than a millisecond, and inventing bits that are not there would make a
    // frame-time measurement look precise on a backend where it is not.
    i32 nowUs(void)
        {
        return (i32)GetTickCount() * (i32)1000;
        }
    // The offset as the DIFFERENCE between local and UTC civil time, rather than
    // GetTimeZoneInformation's bias-plus-daylight-bias arithmetic: fewer ways to get the sign wrong,
    // and DST is already in whatever GetLocalTime returns.  Rounded to the minute; the date rollover
    // is handled by comparing day numbers, not by assuming the two are the same day.
    i32 localOffsetMinutes(void)
        {
        SYSTEMTIME u;
        SYSTEMTIME l;
        GetSystemTime((pointer)&u);
        GetLocalTime((u16*)&l);
        i32 du = UXDate.make((i32)u.year, (i32)u.month, (i32)u.day).dayNumber();
        i32 dl = UXDate.make((i32)l.year, (i32)l.month, (i32)l.day).dayNumber();
        i32 mu = (i32)u.hour * (i32)60 + (i32)u.minute;
        i32 ml = (i32)l.hour * (i32)60 + (i32)l.minute;
        return (dl - du) * (i32)1440 + (ml - mu);
        }

    // Settings, in an .ini under %APPDATA%\UXKit.  The profile API is already a (section, key) -> string
    // store, and it does the read-modify-write of one key inside an existing file — which is the only
    // hard part of a settings file — so there is no format of ours to get wrong.  Section = domain.
    u8* settingSection(u8* domain)
        {
        if (domain == (u8*)0 || domain[(i32)0] == (u8)0)
            {
            return (u8*)"Shared";
            }
        return domain;
        }
    bool settingGet(u8* domain, u8* key, u8* out, i32 cap)
        {
        if (out == (u8*)0 || cap <= (i32)0)
            {
            return false;
            }
        // A SENTINEL default, not "": an empty string is a legal stored value, and the API cannot
        // otherwise tell "the key holds nothing" from "there is no key".
        GetPrivateProfileStringA((pointer)self.settingSection(domain), (pointer)key,
                                 (pointer)w32NoValue(), (pointer)out, cap, (pointer)w32SettingsFile());
        if (out[(i32)0] == (u8)1 && out[(i32)1] == (u8)0)
            {
            out[(i32)0] = (u8)0;
            return false;
            }
        return true;
        }
    bool settingSet(u8* domain, u8* key, u8* value)
        {
        return WritePrivateProfileStringA((pointer)self.settingSection(domain), (pointer)key,
                                          (pointer)value, (pointer)w32SettingsFile()) != (i32)0;
        }
    bool settingRemove(u8* domain, u8* key)
        {
        // A null value is the profile API's delete.
        return WritePrivateProfileStringA((pointer)self.settingSection(domain), (pointer)key,
                                          (pointer)0, (pointer)w32SettingsFile()) != (i32)0;
        }

    // SYSTEMTIME is already UTC civil components; its resolution stops at milliseconds.
    void nowUTC(i32* out7)
        {
        SYSTEMTIME st;
        GetSystemTime((pointer)&st);
        out7[(i32)0] = (i32)st.year;
        out7[(i32)1] = (i32)st.month;
        out7[(i32)2] = (i32)st.day;
        out7[(i32)3] = (i32)st.hour;
        out7[(i32)4] = (i32)st.minute;
        out7[(i32)5] = (i32)st.second;
        out7[(i32)6] = (i32)st.millis * (i32)1000;
        }
    i32 textWidth(u8* s, i32 size)
        {
        if (gW32MeasureDC == (pointer)0)
            {
            gW32MeasureDC = CreateCompatibleDC((pointer)0);
            }
        if (gW32MeasureDC == (pointer)0)
            {
            return (i32)0;
            }
        i32 n = (i32)0;
        while (s[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        pointer fnt = gW32Font;
        if (size > (i32)0)
            {
            fnt = w32UiFont(size);
            }
        pointer old = SelectObject(gW32MeasureDC, fnt);
        SIZE sz;
        sz.cx = (i32)0;
        sz.cy = (i32)0;
        u16 wb[256];
        i32 wn = (i32)0;
        u16* ws = w32Wide(s, n, &wb[0], (i32)256, &wn);
        GetTextExtentPoint32W(gW32MeasureDC, (pointer)ws, wn, (pointer)&sz);
        w32WideDone(ws, &wb[0]);
        SelectObject(gW32MeasureDC, old);
        if (size > (i32)0)
            {
            DeleteObject(fnt);
            }
        return sz.cx;
        }

    i32 textWidthStyled(u8* s, u8* family, i32 size, bool bold, bool italic)
        {
        return self.textWidthWeight(s, family, size,
                                    bold ? (i32)UXWEIGHT_SEMIBOLD : (i32)UXWEIGHT_NORMAL, italic);
        }
    // GDI's CreateFontA takes the 0..1000 weight directly, so the measure and the drawing call build
    // the SAME face from the same number (see UXGdiGraphics.drawTextFontRGBA).
    i32 textWidthWeight(u8* s, u8* family, i32 size, i32 weight, bool italic)
        {
        if (gW32MeasureDC == (pointer)0)
            {
            gW32MeasureDC = CreateCompatibleDC((pointer)0);
            }
        if (gW32MeasureDC == (pointer)0)
            {
            return (i32)0;
            }
        i32 n = (i32)0;
        while (s[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        i32 h = (i32)0 - (size > (i32)0 ? size : (i32)12);
        i32 w = weight > (i32)0 ? weight : (i32)400;
        pointer fnt = CreateFontA(h, (i32)0, (i32)0, (i32)0, w,
                                  italic ? (u32)1 : (u32)0, (u32)0, (u32)0, (u32)1, (u32)0, (u32)0, (u32)0, (u32)0, family);
        pointer old = SelectObject(gW32MeasureDC, fnt);
        SIZE sz;
        sz.cx = (i32)0;
        sz.cy = (i32)0;
        u16 wb[256];
        i32 wn = (i32)0;
        u16* ws = w32Wide(s, n, &wb[0], (i32)256, &wn);
        GetTextExtentPoint32W(gW32MeasureDC, (pointer)ws, wn, (pointer)&sz);
        w32WideDone(ws, &wb[0]);
        SelectObject(gW32MeasureDC, old);
        DeleteObject(fnt);
        return sz.cx;
        }
    // TextOutA puts y at the TOP of the cell, so the baseline is tmAscent below it.
    i32 textAscent(u8* family, i32 size, i32 weight, bool italic)
        {
        if (gW32MeasureDC == (pointer)0)
            {
            gW32MeasureDC = CreateCompatibleDC((pointer)0);
            }
        if (gW32MeasureDC == (pointer)0)
            {
            return (size > (i32)0 ? size : (i32)12);
            }
        i32 h = (i32)0 - (size > (i32)0 ? size : (i32)12);
        i32 w = weight > (i32)0 ? weight : (i32)400;
        pointer fnt = CreateFontA(h, (i32)0, (i32)0, (i32)0, w,
                                  italic ? (u32)1 : (u32)0, (u32)0, (u32)0, (u32)1, (u32)0, (u32)0, (u32)0, (u32)0, family);
        pointer old = SelectObject(gW32MeasureDC, fnt);
        TEXTMETRICA tm;
        tm.tmHeight = (i32)0;
        tm.tmAscent = (i32)0;
        tm.tmDescent = (i32)0;
        tm.tmInternalLeading = (i32)0;
        GetTextMetricsA(gW32MeasureDC, (pointer)&tm);
        SelectObject(gW32MeasureDC, old);
        DeleteObject(fnt);
        return tm.tmAscent > (i32)0 ? tm.tmAscent : (size > (i32)0 ? size : (i32)12);
        }

    // The native COMBOBOX drops its own list and reports CBN_SELCHANGE — nothing to run here.
    i32 runPopupMenu(pointer peer, i32 x, i32 y)
        {
        return (i32)-1;
        }
    // A curated list of common Windows faces for the toolkit chooser; drawTextFont hands the name to
    // CreateFontA, which substitutes a close face when the exact one is not installed (e.g. under Wine).
    u8* w32Family(i32 i)
        {
        if (i == (i32)0)
            {
            return (u8*)"Arial";
            }
        if (i == (i32)1)
            {
            return (u8*)"Times New Roman";
            }
        if (i == (i32)2)
            {
            return (u8*)"Courier New";
            }
        if (i == (i32)3)
            {
            return (u8*)"Verdana";
            }
        if (i == (i32)4)
            {
            return (u8*)"Georgia";
            }
        if (i == (i32)5)
            {
            return (u8*)"Tahoma";
            }
        if (i == (i32)6)
            {
            return (u8*)"Trebuchet MS";
            }
        if (i == (i32)7)
            {
            return (u8*)"Comic Sans MS";
            }
        if (i == (i32)8)
            {
            return (u8*)"Impact";
            }
        if (i == (i32)9)
            {
            return (u8*)"Consolas";
            }
        if (i == (i32)10)
            {
            return (u8*)"Palatino Linotype";
            }
        return (u8*)"Segoe UI";
        }
    i32 fontFamilyCount(void)
        {
        return (i32)12;
        }
    i32 fontFamilyName(i32 idx, u8* out, i32 cap)
        {
        if (idx < (i32)0 || idx >= (i32)12)
            {
            return (i32)-1;
            }
        u8* nm = self.w32Family(idx);
        i32 i = (i32)0;
        while (nm[i] != (u8)0 && i < cap - (i32)1)
            {
            out[i] = nm[i];
            i = i + (i32)1;
            }
        out[i] = (u8)0;
        return i;
        }
    i32 fileOpen(u8* prompt, u8* startDir, u8* out, i32 outCap)
        {
        return self.w32FileDialog(false, prompt, startDir, (u8*)0, out, outCap);
        }
    // Both file dialogs.  save asks about replacing an existing file itself (OFN_OVERWRITEPROMPT), and
    // starts with defaultName in the name box.  The chosen path is written into out.
    i32 w32FileDialog(bool save, u8* prompt, u8* startDir, u8* defaultName, u8* out, i32 outCap)
        {
        // A non-NULL, double-NUL-terminated filter ("All Files" / *.*): a NULL filter faults some
        // comdlg32 builds, and the modern dialog needs the thread in a COM apartment.
        u8 filt[16];
        filt[(i32)0] = (u8)'A';
        filt[(i32)1] = (u8)'l';
        filt[(i32)2] = (u8)'l';
        filt[(i32)3] = (u8)0;
        filt[(i32)4] = (u8)'*';
        filt[(i32)5] = (u8)'.';
        filt[(i32)6] = (u8)'*';
        filt[(i32)7] = (u8)0;
        filt[(i32)8] = (u8)0;
        OPENFILENAMEA ofn;
        u8* z = (u8*)&ofn;
        // zero the struct
        for (i32 i = (i32)0; i < (i32)152; i = i + (i32)1)
            {
            z[i] = (u8)0;
            }
        i32 n = (i32)0;
        while (save && defaultName != (u8*)0 && defaultName[n] != (u8)0 && n < outCap - (i32)1)
            {
            out[n] = defaultName[n];
            n = n + (i32)1;
            }
        out[n] = (u8)0;
        ofn.lStructSize = (u32)152;
        ofn.hwndOwner = gW32Hwnds[(i32)1];
        ofn.lpstrFilter = (u8*)&filt[0];
        ofn.lpstrFile = out;
        ofn.nMaxFile = (u32)outCap;
        ofn.lpstrInitialDir = startDir;
        ofn.lpstrTitle = prompt;
        ofn.Flags = (u32)OFN_PATHMUSTEXIST | (u32)OFN_HIDEREADONLY | (u32)OFN_NOCHANGEDIR | (u32)OFN_EXPLORER;
        ofn.Flags = ofn.Flags | (save ? (u32)OFN_OVERWRITEPROMPT : (u32)OFN_FILEMUSTEXIST);
        if (gW32TestDialogHook != (pointer)0)
            {
            ofn.Flags = ofn.Flags | (u32)OFN_ENABLEHOOK;
            ofn.lpfnHook = gW32TestDialogHook;
            }
        OleInitialize((pointer)0);
        i32 ok = save ? GetSaveFileNameA((pointer)&ofn) : GetOpenFileNameA((pointer)&ofn);
        OleUninitialize();
        if (ok == (i32)0)
            {
            out[0] = (u8)0;
            return (i32)0;
            }
        return (i32)1;
        }
    i32 listDir(u8* path, u8* out, i32 outCap)
        {
        u8 pat[600];
        i32 n = (i32)0; // pattern = path + "\*"
        while (path[n] != (u8)0 && n < (i32)590)
            {
            pat[n] = path[n];
            n = n + (i32)1;
            }
        pat[n] = (u8)92;
        pat[n + (i32)1] = (u8)42;
        pat[n + (i32)2] = (u8)0; // '\' '*'
        WIN32_FIND_DATAA wfd;
        u8* h = FindFirstFileA(&pat[0], (u8*)&wfd);
        if ((pointer)h == (pointer)INVALID_HANDLE_VALUE)
            {
            out[0] = (u8)0;
            return (i32)-1;
            }
        i32 off = (i32)0;
        i32 cnt = (i32)0;
        i32 more = (i32)1;
        while (more != (i32)0)
            {
            u8* nm = (u8*)&wfd.cFileName[0];
            i32 skip = (nm[0] == (u8)46 && (nm[1] == (u8)0 || (nm[1] == (u8)46 && nm[2] == (u8)0))) ? (i32)1 : (i32)0;
            if (skip == (i32)0 && off < outCap - (i32)300)
                {
                bool isdir = (wfd.dwFileAttributes & (u32)FILE_ATTRIBUTE_DIRECTORY) != (u32)0;
                out[off] = isdir ? (u8)100 : (u8)102; // 'd'/'f'
                off = off + (i32)1;
                out[off] = (u8)9;
                off = off + (i32)1; // '\t'
                // size (bytes, low dword — plenty for a file panel), then a tab
                u32 v = isdir ? (u32)0 : wfd.nFileSizeLow;
                if (v == (u32)0)
                    {
                    out[off] = (u8)48;
                    off = off + (i32)1;
                    }
                else
                    {
                    u8 tmp[12];
                    i32 tl = (i32)0;
                    while (v > (u32)0)
                        {
                        tmp[tl] = (u8)((u32)48 + (v % (u32)10));
                        tl = tl + (i32)1;
                        v = v / (u32)10;
                        }
                    while (tl > (i32)0)
                        {
                        tl = tl - (i32)1;
                        out[off] = tmp[tl];
                        off = off + (i32)1;
                        }
                    }
                out[off] = (u8)9;
                off = off + (i32)1; // '\t'
                i32 k = (i32)0;
                while (nm[k] != (u8)0)
                    {
                    out[off] = nm[k];
                    off = off + (i32)1;
                    k = k + (i32)1;
                    }
                out[off] = (u8)10;
                off = off + (i32)1; // '\n'
                cnt = cnt + (i32)1;
                }
            more = FindNextFileA(h, (u8*)&wfd);
            }
        FindClose(h);
        out[off] = (u8)0;
        return cnt;
        }
    i32 fileDelete(u8* path)
        {
        return DeleteFileA(path) != (i32)0 ? (i32)1 : (i32)0;
        }
    i32 fileRename(u8* src, u8* dst)
        {
        return MoveFileA((pointer)src, (pointer)dst) != (i32)0 ? (i32)1 : (i32)0;
        }
    i32 fileCopy(u8* src, u8* dst)
        {
        return CopyFileA((pointer)src, (pointer)dst, (i32)0) != (i32)0 ? (i32)1 : (i32)0;
        }
    // Honour the damage rect: UXWindow.display() clips the repaint to it (UXWindow.xc — a node outside
    // the damage is skipped), so we must invalidate ONLY that rect.  Invalidating the whole client with
    // erase=TRUE would clear every pixel and then repaint just the damaged nodes, wiping anything else out
    // (e.g. a slider drag marks only slider+progress dirty -> the collection view below vanished).
    void windowInvalidateRect(i32 handle, i32 x, i32 y, i32 w, i32 h)
        {
        RECT rc;
        rc.left = x;
        rc.top = y;
        rc.right = x + w;
        rc.bottom = y + h;
        InvalidateRect(gW32Hwnds[handle], (pointer)&rc, (i32)1);
        w32ScrollersInvalidate(handle); // the damage rect can't address a scrolled child — see above
        UpdateWindow(gW32Hwnds[handle]);
        }
    // Which of OUR windows is at a screen point.  This answered "1" from the days when the driver
    // opened one window; the kitchen sink has had several (Windows menu) for a while, and anything
    // reaching UXApplication.windowAt would have been told the wrong one.  Clicks do not go through
    // here — the driver tags ev.handle, which the run loop prefers — so it stayed wrong quietly.
    // Walk the table topmost-first: later handles are the more recently opened windows.
    i32 windowAtPoint(i32 x, i32 y)
        {
        RECT r;
        for (i32 i = gW32NextHandle - (i32)1; i >= (i32)1; i = i - (i32)1)
            {
            pointer hw = gW32Hwnds[i];
            if (hw == (pointer)0)
                {
                continue;
                }
            if (GetWindowRect(hw, (pointer)&r) == (i32)0)
                {
                continue;
                }
            if (x >= r.left && x < r.right && y >= r.top && y < r.bottom)
                {
                return i;
                }
            }
        return (i32)0; // no window of ours there
        }
    // A toolkit-drawn drag (a split divider): poll the real-time button + cursor (native controls do
    // their own drag).  While the left button is held, return the cursor in window-local coords; the
    // caller repaints via windowInvalidate, which UpdateWindows a synchronous WM_PAINT, so it's live.
    // a view may loop on trackDragStep inside its mouseDown
    bool dragTrackingIsModal(void)
        {
        return true;
        }
    i32 trackDragStep(i32* x, i32* y)
        {
        i32 scripted = uxScriptedDragStep(x, y, (i32)0);
        if (scripted >= (i32)0)
            {
            return scripted; // a path a test scripted (UXWindow.scriptDragTo): not the platform's pointer
            }
        // see gInputReplay (UXEvent.xc)
        if (gInputReplay)
            {
            return (i32)0;
            }
        // released: no button held (a drag may have begun with the right or the middle one)
        if ((GetAsyncKeyState((i32)VK_LBUTTON) & (i32)$8000) == (i32)0 &&
            (GetAsyncKeyState((i32)$02) & (i32)$8000) == (i32)0 && // VK_RBUTTON
            (GetAsyncKeyState((i32)$04) & (i32)$8000) == (i32)0)   // VK_MBUTTON
            {
            return (i32)0;
            }
        gUXModifiers = w32Mods(); // as held at this step
        POINT p;
        GetCursorPos((pointer)&p);
        ScreenToClient(GetActiveWindow(), (pointer)&p); // screen -> window-local (matches mouseDown)
        x[0] = p.x + gUXDragDX; // in the press's terms: a drag that began on a scrolled document
        y[0] = p.y + gUXDragDY;
        Sleep((u32)8); // ~120 Hz, don't spin the CPU
        return (i32)1;
        }
    // The app's window under the pointer (a drag crossing from one of its windows to another), with the
    // point in its client area.  0 over anything else.
    i32 pointerWindow(i32* x, i32* y)
        {
        POINT p;
        GetCursorPos((pointer)&p);
        i64 packed = ((i64)p.y << (i64)32) | ((i64)p.x & (i64)$FFFFFFFF);
        pointer hw = WindowFromPoint(packed);
        if (hw == (pointer)0)
            {
            return (i32)0;
            }
        pointer top = GetAncestor(hw, (u32)2); // GA_ROOT: the window it is a control of
        i32 h = w32HandleOf(top != (pointer)0 ? top : hw);
        if (h <= (i32)0)
            {
            return (i32)0;
            }
        ScreenToClient(gW32Hwnds[h], (pointer)&p);
        x[0] = p.x;
        y[0] = p.y;
        return h;
        }
    // Tests: the pointer to (x, y) in window handle's client area.
    i32 testWarpPointer(i32 handle, i32 x, i32 y)
        {
        if (handle <= (i32)0 || handle >= gW32NextHandle || gW32Hwnds[handle] == (pointer)0)
            {
            return (i32)0;
            }
        POINT p;
        p.x = x;
        p.y = y;
        ClientToScreen(gW32Hwnds[handle], (pointer)&p);
        return SetCursorPos(p.x, p.y) != (i32)0 ? (i32)1 : (i32)0;
        }
    // Polled, as trackDragStep is, until the pointer leaves (x, y), the buttons come up, or ms go by.
    i32 trackDragStepWithin(i32* x, i32* y, i32 ms)
        {
        i32 scripted = uxScriptedDragStep(x, y, ms > (i32)0 ? ms : (i32)1);
        if (scripted >= (i32)0)
            {
            return scripted; // a path a test scripted (UXWindow.scriptDragTo): not the platform's pointer
            }
        i32 end = self.nowMs() + ms;
        i32 nx = x[0];
        i32 ny = y[0];
        for (;;)
            {
            i32 r = self.trackDragStep(&nx, &ny);
            if (r == (i32)0 || nx != x[0] || ny != y[0])
                {
                x[0] = nx;
                y[0] = ny;
                return r;
                }
            if (self.nowMs() - end >= (i32)0)
                {
                return (i32)2;
                }
            }
        }

    // ---- the shadow tree -----------------------------------------------------
    pointer structNew(void)
        {
        W32Tree* t = (W32Tree*)malloc((u32)sizeof(W32Tree));
        t.cap = (i32)16;
        t.count = (i32)0;
        t.nodes = (W32Node*)calloc((u32)t.cap, (u32)sizeof(W32Node));
        return (pointer)t;
        }
    void structFree(pointer h)
        {
        if (h == (pointer)0)
            {
            return;
            }
        W32Tree* t = (W32Tree*)h;
        if (t.nodes != (W32Node*)0)
            {
            free((pointer)t.nodes);
            }
        free(h);
        }
    // no .rsc on Win32
    void structAdopt(pointer h, pointer t, i32 n)
        {
        }
    // The "raw structure" the draw seam passes to treeDraw/treeHitTest.  On GEM that is the
    // OBJECT[] array; here it is the tree itself, so those ops reach .nodes.  Opaque either way.
    pointer structObjects(pointer h)
        {
        return h;
        }
    i32 structLength(pointer h)
        {
        return ((W32Tree*)h).count;
        }

    void structGrow(pointer h, i32 want)
        {
        W32Tree* t = (W32Tree*)h;
        if (want <= t.cap)
            {
            return;
            }
        i32 cap = t.cap;
        while (cap < want)
            {
            cap = cap * (i32)2;
            }
        t.nodes = (W32Node*)realloc((pointer)t.nodes, (u32)cap * (u32)sizeof(W32Node));
        t.cap = cap;
        }
    i32 structAppend(pointer h, i32 kind, i32 x, i32 y, i32 w, i32 ht)
        {
        W32Tree* t = (W32Tree*)h;
        self.structGrow(h, t.count + (i32)1);
        i32 i = t.count;
        W32Node* n = &t.nodes[i];
        n.kind = kind;
        n.x = (i32)x;
        n.y = (i32)y;
        n.w = (i32)w;
        n.h = (i32)ht;
        n.hidden = (i32)0;
        n.selected = (i32)0;
        n.enabled = (i32)1;
        n.clips = (i32)0;
        n.clipR = (i32)0;
        n.clipIn = (i32)0;
        n.selectable = (i32)0;
        n.editable = (i32)0;
        n.spec = (pointer)0;
        n.next = (i32)-1;
        n.head = (i32)-1;
        n.tail = (i32)-1;
        n.parent = (i32)-1;
        // EVERY field, explicitly: the first 16 nodes ride the calloc, but a
        // grown tree's tail is raw realloc memory — a garbage non-null ctrl
        // here made realizeTree MoveWindow a bogus handle instead of creating
        // the control, and node 17+ of any window lost its native widgets.
        n.ctrl = (pointer)0;
        n.peer = (pointer)0;
        n.gone = (i32)0;
        t.count = i + (i32)1;
        return i;
        }
    void structAddChild(pointer h, i32 parent, i32 child)
        {
        W32Node* t = ((W32Tree*)h).nodes;
        t[child].parent = parent;
        t[child].next = (i32)-1;
        if (t[parent].head == (i32)-1)
            {
            t[parent].head = child;
            }
        else
            {
            t[t[parent].tail].next = child;
            }
        t[parent].tail = child;
        }
    void structRemoveChild(pointer h, i32 parent, i32 child)
        {
        W32Node* t = ((W32Tree*)h).nodes;
        i32 c = t[parent].head;
        if (c == child)
            {
            t[parent].head = t[child].next;
            }
        else
            {
            while (c != (i32)-1 && t[c].next != child)
                {
                c = t[c].next;
                }
            if (c != (i32)-1)
                {
                t[c].next = t[child].next;
                }
            }
        if (t[parent].tail == child)
            {
            t[parent].tail = c;
            }
        t[child].next = (i32)-1;
        t[child].parent = (i32)-1;
        self.pushHiddenSubtree(h, child); // it is off the tree; take it off screen
        }
    // no OF_LASTOB needed
    void structFinalise(pointer h)
        {
        }

    // Move the native child NOW — see the note on the AppKit driver's copy.
    // Win32 shared the same gap: shadow-only, with the real move deferred to a
    // realizeTree that setFrame does not trigger.
    void structSetFrame(pointer h, i32 i, i32 x, i32 y, i32 w, i32 ht)
        {
        W32Tree* t = (W32Tree*)h;
        W32Node* n = &t.nodes[i];
        n.x = (i32)x;
        n.y = (i32)y;
        n.w = (i32)w;
        n.h = (i32)ht;
        if (n.ctrl != (pointer)0)
            {
            i32 ax = (i32)0;
            i32 ay = (i32)0;
            i32 aw = (i32)0;
            i32 ah = (i32)0;
            self.structAbsFrame(h, i, &ax, &ay, &aw, &ah);
            w32Place(n.ctrl, (i32)n.kind, ax, ay, aw, ah);
            if ((i32)n.kind == (i32)UXKindGLView)
                {
                w32_gl_viewport(n.peer); // the drawable moved: the viewport is the driver's
                }
            }
        }
    // Drive the UXScroll32 child: SetScrollPos clamps to the range the container already set from
    // the content height, so an out-of-range request lands at the nearest legal offset rather than
    // scrolling into blank space.  Repaint, because the child draws the subtree at -pos itself.
    // A TABLE's internal scroll view gets no UXScroll32 of its own — the native ListView scrolls
    // itself — so the container for such a node is the enclosing list, found by walking up.  Returns
    // 0 when neither exists.  `isList` says which of the two it is: they are driven differently.
    pointer scrollContainer(pointer h, i32 node, i32* isList)
        {
        W32Tree* t = (W32Tree*)h;
        isList[(i32)0] = (i32)0;
        if (t.nodes[node].ctrl != (pointer)0)
            {
            return t.nodes[node].ctrl;
            }
        i32 p = (i32)t.nodes[node].parent;
        while (p >= (i32)0)
            {
            if (t.nodes[p].ctrl != (pointer)0 && (i32)t.nodes[p].kind == (i32)UXKindTable)
                {
                isList[(i32)0] = (i32)1;
                return t.nodes[p].ctrl;
                }
            p = (i32)t.nodes[p].parent;
            }
        return (pointer)0;
        }
    // The height of one row in a report-mode list, from the control rather than from the toolkit's
    // idea of it — LVM_SCROLL counts in rows here, so the conversion has to match what is on screen.
    i32 listRowHeight(pointer lv)
        {
        RECT r;
        r.left = (i32)0;
        r.top = (i32)0;
        r.right = (i32)0;
        r.bottom = (i32)0;
        if (SendMessageA(lv, (u32)LVM_GETITEMRECT, (pointer)0, (pointer)&r) == (pointer)0)
            {
            return (i32)0;
            }
        i32 hh = r.bottom - r.top;
        return hh > (i32)0 ? hh : (i32)0;
        }
    // A SysTreeView32's item height (TVM_GETITEMHEIGHT), 0 for any other control.
    i32 treeItemHeight(pointer c)
        {
        i32 ih = (i32)SendMessageA(c, (u32)$111C, (pointer)0, (pointer)0); // TVM_GETITEMHEIGHT
        return ih > (i32)0 ? ih : (i32)0;
        }
    void nativeScrollTo(pointer h, i32 node, i32 px)
        {
        i32 isList = (i32)0;
        pointer c = self.scrollContainer(h, node, &isList);
        if (c == (pointer)0)
            {
            return;
            }
        if (isList != (i32)0)
            {
            // LVM_SCROLL is a DELTA in PIXELS — rounded to whole lines in report view, which is the
            // one detail worth getting right: passing the delta in ROWS scrolls by a couple of pixels
            // and rounds to nothing, so a seek arrives a row short and never quite returns to 0.
            i32 rh = self.listRowHeight(c);
            if (rh <= (i32)0)
                {
                // Not a ListView: an outline's SysTreeView32, which ignores LVM_* (and a ListView
                // ignores TVM_*, so each probe answers 0 on the other).  A tree scrolls in items.
                // It ignores a thumb position in WM_VSCROLL, so make the item `px / ih` rows down
                // the first visible one: walk TVGN_NEXTVISIBLE from the first root item, then
                // TVM_SELECTITEM(TVGN_FIRSTVISIBLE), which scrolls without changing the selection.
                i32 ih = self.treeItemHeight(c);
                if (ih > (i32)0)
                    {
                    pointer it = SendMessageA(c, (u32)TVM_GETNEXTITEM, (pointer)0, (pointer)0); // TVGN_ROOT
                    i32 n = px / ih;
                    while (n > (i32)0 && it != (pointer)0)
                        {
                        pointer nx = SendMessageA(c, (u32)TVM_GETNEXTITEM, (pointer)6, it); // TVGN_NEXTVISIBLE
                        if (nx == (pointer)0)
                            {
                            break;
                            }
                        it = nx;
                        n = n - (i32)1;
                        }
                    if (it != (pointer)0)
                        {
                        SendMessageA(c, (u32)TVM_SELECTITEM, (pointer)5, it); // TVGN_FIRSTVISIBLE
                        }
                    }
                return;
                }
            i32 want = px / rh;
            i32 top = (i32)SendMessageA(c, (u32)LVM_GETTOPINDEX, (pointer)0, (pointer)0);
            if (want == top)
                {
                return;
                }
            SendMessageA(c, (u32)LVM_SCROLL, (pointer)0, (pointer)((want - top) * rh));
            return;
            }
        SetScrollPos(c, (i32)SB_VERT, px, (i32)1);
        InvalidateRect(c, (pointer)0, (i32)1);
        UpdateWindow(c);
        }
    i32 nativeScrollPx(pointer h, i32 node)
        {
        i32 isList = (i32)0;
        pointer c = self.scrollContainer(h, node, &isList);
        if (c == (pointer)0)
            {
            return (i32)0;
            }
        if (isList != (i32)0)
            {
            i32 rh = self.listRowHeight(c);
            if (rh <= (i32)0)
                {
                i32 ih = self.treeItemHeight(c); // a tree: its bar counts items
                return ih > (i32)0 ? GetScrollPos(c, (i32)SB_VERT) * ih : (i32)0;
                }
            return (i32)SendMessageA(c, (u32)LVM_GETTOPINDEX, (pointer)0, (pointer)0) * rh;
            }
        return GetScrollPos(c, (i32)SB_VERT);
        }
    void structFrame(pointer h, i32 i, i32* x, i32* y, i32* w, i32* ht)
        {
        W32Node* n = &((W32Tree*)h).nodes[i];
        x[0] = (i32)n.x;
        y[0] = (i32)n.y;
        w[0] = (i32)n.w;
        ht[0] = (i32)n.h;
        }
    void structSetHidden(pointer h, i32 i, i32 on)
        {
        ((W32Tree*)h).nodes[i].hidden = (i32)on;
        self.pushHiddenSubtree(h, i);
        }

    // HIDDEN IS INHERITED — see UXAppKitDriver.effectiveHidden for the full
    // reasoning.  In short: a native control is its own platform view, so it
    // does not disappear because an ancestor did; the app-drawn walk skips a
    // hidden subtree while native controls stayed visible, and the two halves
    // of one tree disagreed about what "hidden" means.
    //
    // VERIFIED on Win32 by test_hiddeninherit_win32.xc (gate `hiddeninherit-win32`):
    // a container of native controls, hidden AFTER realize, swapped both ways.
    // Node 0 is the root.  Walking parents must reach it; hitting -1 first
    // means this node was removed from the tree and is merely still occupying
    // its slot in the array.
    i32 isDetached(pointer h, i32 i)
        {
        W32Node* t = ((W32Tree*)h).nodes;
        i32 cur = i;
        i32 guard = (i32)0;
        while (guard <= (i32)256)
            {
            // reached the root
            if (cur == (i32)0)
                {
                return (i32)0;
                }
            if (t[cur].parent < (i32)0)
                {
                return (i32)1;
                }
            cur = (i32)t[cur].parent;
            guard = guard + (i32)1;
            }
        return (i32)0;
        }
    i32 effectiveHidden(pointer h, i32 i)
        {
        W32Node* t = ((W32Tree*)h).nodes;
        // DETACHED COUNTS AS HIDDEN.  structRemoveChild unlinks a node and
        // leaves parent = -1, but realizeTree walks every node in the array,
        // and structAbsFrame on a parentless node returns its LOCAL
        // coordinates — so a removed view was re-realized at the window's
        // top-left, on top of everything.  A node that cannot be reached from
        // the root is not in the interface, so it is not shown.
        if (self.isDetached(h, i) != (i32)0)
            {
            return (i32)1;
            }
        i32 cur = i;
        i32 guard = (i32)0;
        while (cur >= (i32)0 && guard <= (i32)256)
            {
            if (t[cur].hidden != (i32)0)
                {
                return (i32)1;
                }
            cur = (i32)t[cur].parent;
            guard = guard + (i32)1; // a malformed tree must not hang the UI
            }
        return (i32)0;
        }
    // Push the effective state to a node and everything under it, so hiding a
    // container takes effect on the next paint rather than the next realize.
    void pushHiddenSubtree(pointer h, i32 i)
        {
        W32Tree* t = (W32Tree*)h;
        if (i < (i32)0 || i >= t.count)
            {
            return;
            }
        if (t.nodes[i].ctrl != (pointer)0)
            {
            ShowWindow(t.nodes[i].ctrl, self.effectiveHidden(h, i) != (i32)0 ? (i32)0 : (i32)SW_SHOW);
            }
        i32 c = (i32)t.nodes[i].head;
        i32 guard = (i32)0;
        while (c >= (i32)0 && c < t.count && guard <= t.count)
            {
            self.pushHiddenSubtree(h, c);
            c = (i32)t.nodes[c].next;
            guard = guard + (i32)1;
            }
        }
    i32 structIsHidden(pointer h, i32 i)
        {
        return (i32)((W32Tree*)h).nodes[i].hidden;
        }
    void structSetEnabled(pointer h, i32 i, i32 on)
        {
        ((W32Tree*)h).nodes[i].enabled = (i32)on;
        pointer c = ((W32Tree*)h).nodes[i].ctrl;
        if (c != (pointer)0)
            {
            EnableWindow(c, on);
            }
        }
    i32 structIsEnabled(pointer h, i32 i)
        {
        return (i32)((W32Tree*)h).nodes[i].enabled;
        }
    void structSetSelected(pointer h, i32 i, i32 on)
        {
        ((W32Tree*)h).nodes[i].selected = (i32)on;
        }
    i32 structIsSelected(pointer h, i32 i)
        {
        return (i32)((W32Tree*)h).nodes[i].selected;
        }
    void structSetClips(pointer h, i32 i, i32 on)
        {
        ((W32Tree*)h).nodes[i].clips = (i32)on;
        }
    void structSetClipShape(pointer h, i32 i, i32 radius, i32 inset)
        {
        ((W32Tree*)h).nodes[i].clipR = (i32)radius;
        ((W32Tree*)h).nodes[i].clipIn = (i32)inset;
        }
    void structSetSpec(pointer h, i32 i, pointer spec)
        {
        ((W32Tree*)h).nodes[i].spec = spec;
        }
    // checkbox/radio state
    void structSetPeer(pointer h, i32 i, pointer peer)
        {
        ((W32Tree*)h).nodes[i].peer = peer;
        if (peer != (pointer)0)
            {
            ((W32Tree*)h).nodes[i].gone = (i32)0; // put back: realizeTree makes its control again
            }
        }
    // A peer's view taken out of the window for good: its child window is destroyed (its user data, which
    // holds the view, cleared first), and so are the controls inside it, which their nodes forget, so no
    // message reaches the view.  The node is not realized again until a view is its peer once more.  An
    // HTML view stays: its WebView2 controller has no way to be closed here yet, so its view is kept.
    i32 structNodeGone(pointer h, i32 i)
        {
        W32Tree* t = (W32Tree*)h;
        if (i < (i32)0 || i >= t.count || t.nodes[i].kind == (i32)UXKindGLView)
            {
            return (i32)0; // a GL view's surface is the shim's own, keyed on the view: it is kept
            }
        if (t.nodes[i].kind == (i32)UXKindHTMLView && t.nodes[i].ctrl != (pointer)0)
            {
            return (i32)0;
            }
        pointer c = t.nodes[i].ctrl;
        if (c != (pointer)0)
            {
            // a control inside this one goes with it: its node must not keep the handle
            for (i32 k = (i32)0; k < t.count; k = k + (i32)1)
                {
                pointer d = t.nodes[k].ctrl;
                if (k != i && d != (pointer)0)
                    {
                    pointer up = GetParent(d);
                    i32 guard = (i32)0;
                    while (up != (pointer)0 && up != c && guard < (i32)64)
                        {
                        up = GetParent(up);
                        guard = guard + (i32)1;
                        }
                    if (up == c)
                        {
                        SetWindowLongPtrA(d, (i32)GWLP_USERDATA, (pointer)0);
                        w32ScrollerForget(d);
                        W32TextView.forget(d);
                        t.nodes[k].ctrl = (pointer)0;
                        }
                    }
                }
            SetWindowLongPtrA(c, (i32)GWLP_USERDATA, (pointer)0);
            w32ScrollerForget(c);
            W32TextView.forget(c);
            DestroyWindow(c);
            t.nodes[i].ctrl = (pointer)0;
            }
        for (i32 w = (i32)1; w < (i32)64; w = w + (i32)1)
            {
            if (gW32TreeOf[w] == h && i < (i32)4096)
                {
                gW32PopupSig[w * (i32)4096 + i] = (u32)0;
                gW32SegSig[w * (i32)4096 + i] = (u32)0;
                gW32ToolbarGen[w * (i32)4096 + i] = (i32)0;
                }
            }
        t.nodes[i].peer = (pointer)0;
        t.nodes[i].gone = (i32)1;
        return (i32)1;
        }
    // Node i used again for a new view (UXViewTree.recycle gave it back once its view was freed): any
    // native widget left there is taken down as structNodeGone does, and the node starts again as
    // structAppend makes it.  The tree has already taken it out of its parent and its children out of
    // it; a node still linked, or one structNodeGone keeps (a GL view's surface), is not used again.
    i32 structReuse(pointer h, i32 i, i32 kind, i32 x, i32 y, i32 w, i32 ht)
        {
        W32Tree* t = (W32Tree*)h;
        if (i < (i32)0 || i >= t.count || t.nodes[i].parent != (i32)-1 || t.nodes[i].head != (i32)-1)
            {
            return (i32)0;
            }
        if (t.nodes[i].gone == (i32)0 && self.structNodeGone(h, i) != (i32)1)
            {
            return (i32)0;
            }
        i32 count = t.count;
        t.count = i; // structAppend makes the node at t.count
        self.structAppend(h, kind, x, y, w, ht);
        t.count = count;
        return (i32)1;
        }
    // Win32 driver draws fixed layouts
    void structSetAutoresize(pointer h, i32 i, i32 mask)
        {
        }
    // the neutral layer lays Win32 out
    // Accessibility: a native control's window takes its item's words and role as annotations (hidden
    // ones are annotated invisible); anything drawn becomes an element of the window's client object.
    void toolTipsSync(i32 handle, pointer regions)
        {
        w32TipsSync(handle, (Array*)regions);
        }
    void accSync(i32 handle, pointer items)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32Hwnds[handle] == (pointer)0)
            {
            return;
            }
        Array* a = (Array*)items;
        W32Tree* t = (W32Tree*)gW32TreeOf[handle];
        wa_setOrigin((pointer)&w32AccOrigin);
        wa_begin(handle, gW32Hwnds[handle]);
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            {
            UXAccItem* it = (UXAccItem*)a.get(i);
            pointer c = t != (W32Tree*)0 && it.node >= (i32)0 && it.node < t.count ? t.nodes[it.node].ctrl : (pointer)0;
            if (c != (pointer)0)
                {
                wa_control(c, it.hidden, it.role, it.label, it.hint, it.value, it.roleDescription);
                }
            else if (!it.hidden)
                {
                wa_element(handle, it.x, it.y, it.w, it.h, it.role, it.label != (u8*)0 ? it.label : it.text, it.hint, it.value,
                           it.roleDescription);
                }
            }
        wa_end(handle);
        }
    void accAnnounce(i32 handle, u8* text)
        {
        i32 h = handle;
        if (h <= (i32)0 || h >= (i32)64 || gW32Hwnds[h] == (pointer)0) // 0: the window in front
            {
            pointer fg = GetForegroundWindow();
            h = (i32)0;
            for (i32 k = (i32)1; k < (i32)64; k = k + (i32)1)
                {
                if (gW32Hwnds[k] != (pointer)0 && (h == (i32)0 || gW32Hwnds[k] == fg))
                    {
                    h = k;
                    }
                }
            }
        wa_announce(h, h > (i32)0 ? gW32Hwnds[h] : (pointer)0, text);
        }
    bool driverAutoresizes(void)
        {
        return false;
        }
    void structSetSelectable(pointer h, i32 i, i32 on)
        {
        ((W32Tree*)h).nodes[i].selectable = (i32)on;
        }
    void structSetEditable(pointer h, i32 i, i32 on)
        {
        ((W32Tree*)h).nodes[i].editable = (i32)on;
        }

    void treeOffset(pointer tree, i32 obj, i32* ax, i32* ay)
        {
        ax[0] = (i32)0;
        ay[0] = (i32)0;
        }
    void structAbsFrame(pointer h, i32 i, i32* x, i32* y, i32* w, i32* ht)
        {
        W32Node* t = ((W32Tree*)h).nodes;
        i32 ax = (i32)t[i].x;
        i32 ay = (i32)t[i].y;
        i32 p = t[i].parent;
        while (p >= (i32)0)
            {
            ax = ax + (i32)t[p].x;
            ay = ay + (i32)t[p].y;
            p = t[p].parent;
            }
        x[0] = ax;
        y[0] = ay;
        w[0] = (i32)t[i].w;
        ht[0] = (i32)t[i].h;
        }

    // Deepest visible node whose ABSOLUTE rect contains (px,py), or -1.  (objc_find, in xtc.)
    i32 hitOne(W32Node* t, i32 i, i32 ox, i32 oy, i32 px, i32 py)
        {
        if (i < (i32)0 || t[i].hidden != (i32)0)
            {
            return (i32)-1;
            }
        i32 ax = ox + (i32)t[i].x;
        i32 ay = oy + (i32)t[i].y;
        i32 inside = (px >= ax && px < ax + (i32)t[i].w && py >= ay && py < ay + (i32)t[i].h) ? (i32)1 : (i32)0;
        if (inside == (i32)0 && t[i].clips != (i32)0)
            {
            return (i32)-1; // a clipping view cuts its subtree to its frame: nothing under it is hit outside it
            }
        i32 best = inside != (i32)0 ? i : (i32)-1; // this node, if hit
        i32 c = t[i].head;                         // a child hit wins (deeper)
        while (c >= (i32)0)
            {
            i32 hc = self.hitOne(t, (i32)c, ax, ay, px, py);
            if (hc >= (i32)0)
                {
                best = hc;
                }
            c = t[c].next;
            }
        return best;
        }
    i32 treeHitTest(pointer tree, i32 start, i32 x, i32 y)
        {
        return self.hitOne(((W32Tree*)tree).nodes, start, (i32)0, (i32)0, x, y);
        }

    // ---- painting ------------------------------------------------------------
    void treeSetUserDraw(pointer fn, pointer ud)
        {
        gW32UserFn = fn;
        gW32UserUd = ud;
        }
    // Reconcile native child controls with the shadow tree — the Win32 twin of AppKit's realizeTree.
    // Create the missing HWNDs (real BUTTON/… so the OS owns the look), reposition the rest.  Called
    // from UXWindow.display/displayAll, outside WM_PAINT.
    // True if any ancestor of node i is a table/outline: the native SysListView32 / SysTreeView32
    // overlays that whole subtree (rows AND the internal scroll), so nothing under it may be realized
    // as its own native control — an overlapping UXScroll32 would cover the tree and steal its clicks.
    i32 isUnderTable(W32Tree* t, i32 i)
        {
        i32 p = t.nodes[i].parent;
        while (p >= (i32)0)
            {
            if (t.nodes[p].kind == (i32)UXKindTable)
                {
                return (i32)1;
                }
            p = t.nodes[p].parent;
            }
        return (i32)0;
        }

    // Each search item's EDIT, over the separator that keeps its room (the toolbar's button index j).
    void w32SearchFields(pointer tb, UXToolbar* tbw)
        {
        i32 btn = (i32)0;
        for (i32 j = (i32)0; j < tbw.nativeItemCount(); j = j + (i32)1)
            {
            if (tbw.nativeItemType(j) == (i32)UXTB_SEARCH)
                {
                RECT r;
                SendMessageA(tb, (u32)W32_TB_GETITEMRECT, (pointer)(i64)btn, (pointer)&r);
                i32 eh = (i32)22;
                i32 ey = r.top + ((r.bottom - r.top) - eh) / (i32)2;
                pointer e = w32Create((u32)WS_EX_CLIENTEDGE, (pointer) "EDIT", (pointer) "",
                                      (u32)WS_CHILD | (u32)WS_VISIBLE | (u32)ES_AUTOHSCROLL,
                                      r.left, ey, r.right - r.left, eh, tb, (pointer)(i64)((i32)W32_SEARCH_ID + tbw.nativeItemTag(j)),
                                      gW32Inst, (pointer)0);
                SendMessageA(e, (u32)WM_SETFONT, gW32Font, (pointer)1);
                u16 pb[128];
                i32 pn = (i32)0;
                u16* pw = w32Wide(tbw.nativeItemPlaceholder(j), (i32)-1, &pb[0], (i32)127, &pn);
                SendMessageW(e, (u32)W32_EM_SETCUEBANNER, (pointer)1, (pointer)pw);
                w32WideDone(pw, &pb[0]);
                SetWindowLongPtrA(e, (i32)GWLP_USERDATA, (pointer)tbw);
                gW32SearchPrev = SetWindowLongPtrA(e, (i32)GWLP_WNDPROC, (pointer)&w32SearchProc);
                }
            btn = btn + (i32)1; // every item is one toolbar button (spaces and separators are separator buttons)
            }
        }
    // A native toolbar makes its search fields itself; the app's text is set without an edit report.
    i32 nativeToolbarSearch(void)
        {
        return (i32)1;
        }
    // Grey out or enable a native toolbar button (UXToolbar.setItemEnabled): its command id is its tag.
    void toolbarSetItemEnabled(i32 handle, i32 node, i32 tag, i32 on)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32TreeOf[handle] == (pointer)0)
            {
            return;
            }
        W32Tree* t = (W32Tree*)gW32TreeOf[handle];
        if (node < (i32)0 || node >= t.count || t.nodes[node].ctrl == (pointer)0)
            {
            return;
            }
        SendMessageA(t.nodes[node].ctrl, (u32)TB_ENABLEBUTTON, (pointer)(u64)(u32)tag, (pointer)(u64)(u32)(on != (i32)0 ? 1 : 0));
        }
    // For tests: 1 if the native toolbar button with this tag is enabled, 0 if greyed out, -1 if none.
    i32 testToolbarItemEnabled(i32 handle, i32 node, i32 tag)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32TreeOf[handle] == (pointer)0)
            {
            return (i32)-1;
            }
        W32Tree* t = (W32Tree*)gW32TreeOf[handle];
        if (node < (i32)0 || node >= t.count || t.nodes[node].ctrl == (pointer)0)
            {
            return (i32)-1;
            }
        if (SendMessageA(t.nodes[node].ctrl, (u32)TB_COMMANDTOINDEX, (pointer)(u64)(u32)tag, (pointer)0) == (pointer)(i64)-1)
            {
            return (i32)-1;
            }
        return SendMessageA(t.nodes[node].ctrl, (u32)TB_ISBUTTONENABLED, (pointer)(u64)(u32)tag, (pointer)0) != (pointer)0 ? (i32)1 : (i32)0;
        }
    void toolbarSearchSetText(i32 handle, i32 node, i32 tag, u8* text)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32TreeOf[handle] == (pointer)0)
            {
            return;
            }
        W32Tree* t = (W32Tree*)gW32TreeOf[handle];
        if (node < (i32)0 || node >= t.count || t.nodes[node].ctrl == (pointer)0)
            {
            return;
            }
        pointer e = GetDlgItem(t.nodes[node].ctrl, (i32)W32_SEARCH_ID + tag);
        if (e == (pointer)0)
            {
            return;
            }
        u16 tbuf[256];
        i32 tn = (i32)0;
        u16* tw = w32Wide(text, (i32)-1, &tbuf[0], (i32)256, &tn);
        gW32SearchQuiet = gW32SearchQuiet + (i32)1;
        SetWindowTextW(e, (pointer)tw);
        gW32SearchQuiet = gW32SearchQuiet - (i32)1;
        w32WideDone(tw, &tbuf[0]);
        }
    // The EDIT of the toolbar search item with this tag, or null.
    pointer w32SearchEdit(i32 handle, i32 node, i32 tag)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32TreeOf[handle] == (pointer)0)
            {
            return (pointer)0;
            }
        W32Tree* t = (W32Tree*)gW32TreeOf[handle];
        if (node < (i32)0 || node >= t.count || t.nodes[node].ctrl == (pointer)0)
            {
            return (pointer)0;
            }
        return GetDlgItem(t.nodes[node].ctrl, (i32)W32_SEARCH_ID + tag);
        }
    // The keyboard in the search EDIT, its window in front, its text selected so typing replaces it.
    i32 toolbarSearchFocus(i32 handle, i32 node, i32 tag)
        {
        pointer e = self.w32SearchEdit(handle, node, tag);
        if (e == (pointer)0)
            {
            return (i32)0;
            }
        pointer top = GetAncestor(e, (u32)2); // GA_ROOT
        if (top != (pointer)0)
            {
            SetForegroundWindow(top);
            }
        SetFocus(e);
        SendMessageW(e, (u32)$00B1, (pointer)(i64)0, (pointer)(i64)-1); // EM_SETSEL 0, -1: all of it
        return (i32)1;
        }
    i32 toolbarSearchHasFocus(i32 handle, i32 node, i32 tag)
        {
        pointer e = self.w32SearchEdit(handle, node, tag);
        return e != (pointer)0 && GetFocus() == e ? (i32)1 : (i32)0;
        }

    // ---- native ToolbarWindow32 (UXToolbar button row + UXSegmentedControl check-group) ----------
    // A ToolbarWindow32 normally snaps to the top of its parent; the CCS_NORESIZE|NOPARENTALIGN|NODIVIDER
    // trio pins it to the frame the neutral layout computed.  TB_BUTTONSTRUCTSIZE MUST precede any button.
    pointer w32MakeToolbar(pointer parent, i32 nodeIdx, i32 ax, i32 ay, i32 w, i32 hh)
        {
        u32 st = (u32)WS_CHILD | (u32)WS_VISIBLE | (u32)TBSTYLE_LIST | (u32)CCS_NORESIZE | (u32)CCS_NOPARENTALIGN | (u32)CCS_NODIVIDER |
                 (u32)$0100; // TBSTYLE_TOOLTIPS: a tool per button, given its words below (w32ToolbarTips)
        pointer c = w32Create((u32)0, (pointer) "ToolbarWindow32", (pointer) "",
                                    st, ax, ay, w, hh, parent, (pointer)(W32_CTRL_ID_BASE + nodeIdx), gW32Inst, (pointer)0);
        SendMessageA(c, (u32)TB_BUTTONSTRUCTSIZE, (pointer)32, (pointer)0); // sizeof(TBBUTTON) on Win64
        SendMessageA(c, (u32)WM_SETFONT, gW32Font, (pointer)1);
        return c;
        }
    void w32TbbInit(TBBUTTON* b)
        {
        b.iBitmap = (i32)0;
        b.idCommand = (i32)0;
        b.fsState = (u8)0;
        b.fsStyle = (u8)0;
        b.r0 = (u8)0;
        b.r1 = (u8)0;
        b.r2 = (u8)0;
        b.r3 = (u8)0;
        b.r4 = (u8)0;
        b.r5 = (u8)0;
        b.dwData = (pointer)0;
        b.iString = (pointer)0;
        }
    // Add one text button.  TB_ADDSTRINGW registers the label (a double-NUL-terminated UTF-16 list) and
    // returns an index the button's iString points at.
    // image = a standard-image index (STD_*), or -2 (I_IMAGENONE) for no icon (the segmented check-group).
    void w32ToolbarAdd(pointer tb, i32 idCommand, u8* label, i32 fsStyle, i32 checked, i32 image)
        {
        u16 buf[128];
        i32 n = (i32)0;
        u16* w = w32Wide(label, (i32)-1, &buf[0], (i32)127, &n);
        if (w != &buf[0])
            {
            w32WideDone(w, &buf[0]); // over 126 UTF-16 units: no label is
            n = (i32)0;
            buf[0] = (u16)0;
            }
        buf[n + (i32)1] = (u16)0;
        i32 si = (i32)SendMessageW(tb, (u32)TB_ADDSTRINGW, (pointer)0, (pointer)&buf[0]);
        TBBUTTON b;
        self.w32TbbInit(&b);
        b.iBitmap = image;
        b.idCommand = idCommand;
        b.fsState = (u8)((u32)TBSTATE_ENABLED | (checked != (i32)0 ? (u32)TBSTATE_CHECKED : (u32)0));
        b.fsStyle = (u8)fsStyle;
        b.iString = (pointer)si;
        SendMessageA(tb, (u32)TB_ADDBUTTONS, (pointer)1, (pointer)&b);
        }
    // ---- the hand-drawn toolbar image list ---------------------------------------------------------
    // Fill a colour block in a memory DC (COLORREF is 0x00BBGGRR).  A brush per call — cheap; runs 4x/glyph.
    void w32FillRC(pointer hdc, i32 x, i32 y, i32 w, i32 h, u32 color)
        {
        RECT r;
        r.left = x;
        r.top = y;
        r.right = x + w;
        r.bottom = y + h;
        pointer br = CreateSolidBrush(color);
        FillRect(hdc, (pointer)&r, br);
        DeleteObject(br);
        }
    // One 16x16 picture into a memory DC over the dialog face, so it blends into the button: the
    // UXIcon glyph for a name, or an image of the app's scaled to fit.
    void w32DrawPicture(pointer hdc, u8* icon, UXImage* img)
        {
        self.w32FillRC(hdc, (i32)0, (i32)0, (i32)16, (i32)16, gW32Face);
        UXGdiGraphics* g = new UXGdiGraphics();
        g.bind(hdc, UXGeom.make((i32)0, (i32)0, (i32)16, (i32)16));
        if (img != (UXImage*)0)
            {
            img.drawIn(g, UXGeom.make((i32)0, (i32)0, (i32)img.width(), (i32)img.height()),
                       UXGeom.make((i32)0, (i32)0, (i32)16, (i32)16), (i32)255);
            }
        else
            {
            UXIcon.draw(g, icon, (i32)0, (i32)0, (i32)1);
            }
        }
    // Add one picture to the shared image list; its index.
    i32 w32AddPicture(pointer himl, u8* icon, UXImage* img)
        {
        pointer scr = GetDC((pointer)0);
        pointer memdc = CreateCompatibleDC(scr);
        pointer bmp = CreateCompatibleBitmap(scr, (i32)16, (i32)16);
        pointer old = SelectObject(memdc, bmp);
        self.w32DrawPicture(memdc, icon, img);
        SelectObject(memdc, old);
        i32 at = (i32)ImageList_Add(himl, bmp, (pointer)0);
        DeleteObject(bmp);
        DeleteDC(memdc);
        ReleaseDC((pointer)0, scr);
        return at;
        }
    // The shared image list, made once: the UXIcon glyphs in UXIcon's order (so an icon's index is
    // UXIcon.indexOf), drawn rather than loaded because Wine's TB_LOADIMAGES gives an empty list.  An
    // app's own images are added after them as they come.
    pointer w32IconList(void)
        {
        if (gW32TbImages != (pointer)0)
            {
            return gW32TbImages;
            }
        pointer himl = ImageList_Create((i32)16, (i32)16, (u32)ILC_COLOR32, (i32)UX_ICON_COUNT, (i32)8);
        for (i32 k = (i32)0; k < (i32)UX_ICON_COUNT; k = k + (i32)1)
            {
            self.w32AddPicture(himl, UXIcon.nameAt(k), (UXImage*)0);
            }
        gW32TbImages = himl;
        return himl;
        }
    // An item's image index: its own picture (added now), its UXIcon, or I_IMAGENONE (a text button).
    i32 w32ItemImage(UXToolbar* tbw, i32 j)
        {
        UXImage* img = tbw.nativeItemImage(j);
        if (img != (UXImage*)0)
            {
            return self.w32AddPicture(self.w32IconList(), (u8*)"", img);
            }
        i32 k = UXIcon.indexOf(tbw.nativeItemIcon(j));
        return k >= (i32)0 ? k : (i32)-2;
        }
    // Each button's tooltip (UXToolbar.nativeItemToolTip) in the toolbar's own tooltip control, whose
    // tool for a button is keyed by its command id (the item's tag).
    void w32ToolbarTips(pointer tb, UXToolbar* tbw)
        {
        pointer tt = SendMessageA(tb, (u32)$0423, (pointer)0, (pointer)0); // TB_GETTOOLTIPS
        if (tt == (pointer)0)
            {
            return;
            }
        for (i32 j = (i32)0; j < tbw.nativeItemCount(); j = j + (i32)1)
            {
            u8* tip = tbw.nativeItemType(j) == (i32)UXTB_ITEM ? tbw.nativeItemToolTip(j) : (u8*)0;
            if (tip == (u8*)0)
                {
                continue;
                }
            i32 n = MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)tip, (i32)-1, (pointer)0, (i32)0);
            u16* wtext = (u16*)malloc((u32)(n + (i32)1) * (u32)2);
            MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)tip, (i32)-1, (pointer)wtext, n);
            wtext[n] = (u16)0;
            W32ToolInfo ti;
            ti.cbSize = (u32)64;
            ti.uFlags = (u32)0;
            ti.hwnd = tb;
            ti.uId = (pointer)(i64)tbw.nativeItemTag(j);
            ti.hinst = (pointer)0;
            ti.text = (pointer)wtext;
            ti.lParam = (pointer)0;
            SendMessageW(tt, (u32)$0439, (pointer)0, (pointer)&ti); // TTM_UPDATETIPTEXTW: the control keeps a copy
            free((pointer)wtext);
            }
        }
    void w32ToolbarAddSep(pointer tb)
        {
        TBBUTTON b;
        self.w32TbbInit(&b);
        b.iBitmap = (i32)8; // separator width in pixels
        b.fsState = (u8)TBSTATE_ENABLED;
        b.fsStyle = (u8)BTNS_SEP;
        SendMessageA(tb, (u32)TB_ADDBUTTONS, (pointer)1, (pointer)&b);
        }
    // A control's text alignment, read from its PEER (alignment lives on the
    // control, not in the shadow tree).  Pushed by rewriting the STATIC/EDIT
    // style bits, because Win32 carries alignment in the style rather than as a
    // settable property -- so the control must also be told to repaint.
    //
    // NOT VERIFIED ON REAL WINDOWS: written against the Win32 documentation and
    // smoke-tested under wine.  When a Windows box is to hand, check a column of
    // right-aligned labels lines its colons up.
    i32 alignOf(pointer peer)
        {
        UXControl* c = (UXControl* ?)(Object*)peer;
        if (c == (UXControl*)0)
            {
            return (i32)UX_ALIGN_LEFT;
            }
        return c.alignment();
        }
    void pushAlign(pointer ctrl, i32 kind, i32 a)
        {
        if (ctrl == (pointer)0)
            {
            return;
            }
        i32 bits = a == (i32)UX_ALIGN_RIGHT    ? (i32)SS_RIGHT
                   : a == (i32)UX_ALIGN_CENTER ? (i32)SS_CENTER
                                               : (i32)SS_LEFT;
        if (kind == (i32)UXKindField)
            {
            bits = a == (i32)UX_ALIGN_RIGHT    ? (i32)ES_RIGHT
                   : a == (i32)UX_ALIGN_CENTER ? (i32)ES_CENTER
                                               : (i32)0;
            }
        pointer st = GetWindowLongPtrA(ctrl, (i32)GWL_STYLE);
        u32 cleared = (u32)st & ~(u32)3; // both families use the low 2 bits
        SetWindowLongPtrA(ctrl, (i32)GWL_STYLE, (pointer)(cleared | (u32)bits));
        InvalidateRect(ctrl, (pointer)0, (i32)1);
        }

    // ---- the native text view (UXTextView): a RichEdit; the undo is the view's own --------------
    void textViewSetAll(i32 handle, i32 node, u8* text, i32 nbytes, i32* runs, i32 nruns)
        {
        W32TextView* r = W32TextView.at(handle, node);
        if (r != (W32TextView*)0)
            {
            r.setAll(text, nbytes, runs, nruns);
            }
        }
    void textViewReplace(i32 handle, i32 node, i32 start, i32 len, u8* text, i32 nbytes, i32* runs, i32 nruns,
                         i32 attrsOnly)
        {
        W32TextView* r = W32TextView.at(handle, node);
        if (r != (W32TextView*)0)
            {
            r.replace(start, len, text, nbytes, runs, nruns, attrsOnly);
            }
        }
    void textViewSetPlaceholder(i32 handle, i32 node, u8* text)
        {
        W32TextView* r = W32TextView.at(handle, node);
        if (r != (W32TextView*)0)
            {
            r.setPlaceholder(text);
            }
        }
    void textViewSetEmbedded(i32 handle, i32 node, i32 on)
        {
        W32TextView* r = W32TextView.at(handle, node);
        if (r != (W32TextView*)0)
            {
            r.setEmbedded(on != (i32)0);
            }
        }
    void textViewSetEditable(i32 handle, i32 node, i32 on)
        {
        W32TextView* r = W32TextView.at(handle, node);
        if (r != (W32TextView*)0)
            {
            r.setReadOnly(on == (i32)0);
            }
        }
    i32 textViewContentHeight(i32 handle, i32 node, i32 width)
        {
        W32TextView* r = W32TextView.at(handle, node);
        return r != (W32TextView*)0 ? r.contentHeight(width) : (i32)0;
        }
    void textViewSize(i32 handle, i32 node, i32* nbytes, i32* nruns)
        {
        W32TextView* r = W32TextView.at(handle, node);
        nbytes[0] = (i32)0;
        nruns[0] = (i32)0;
        if (r != (W32TextView*)0)
            {
            nruns[0] = r.walk((u8*)0, (i32)0, (i32*)0, (i32)0, nbytes);
            }
        }
    i32 textViewRead(i32 handle, i32 node, u8* buf, i32 cap, i32* runs, i32 maxRuns)
        {
        W32TextView* r = W32TextView.at(handle, node);
        if (r == (W32TextView*)0 || cap <= (i32)0)
            {
            return (i32)0;
            }
        i32 k = r.walk(buf, cap, runs, maxRuns, (i32*)0);
        return k < maxRuns ? k : maxRuns;
        }
    void textViewSelection(i32 handle, i32 node, i32* start, i32* len)
        {
        W32TextView* r = W32TextView.at(handle, node);
        start[0] = (i32)0;
        len[0] = (i32)0;
        if (r != (W32TextView*)0)
            {
            r.selectionBytes(start, len);
            }
        }
    i32 textViewIndexAt(i32 handle, i32 node, i32 x, i32 y)
        {
        W32TextView* r = W32TextView.at(handle, node);
        return r != (W32TextView*)0 ? r.indexAtBytes(x, y) : (i32)-1;
        }
    i32 textViewCaretRect(i32 handle, i32 node, i32 index, i32* x, i32* y, i32* h)
        {
        W32TextView* r = W32TextView.at(handle, node);
        return r != (W32TextView*)0 && r.caretRectBytes(index, x, y, h) ? (i32)1 : (i32)0;
        }
    void textViewSetSelection(i32 handle, i32 node, i32 start, i32 len)
        {
        W32TextView* r = W32TextView.at(handle, node);
        if (r != (W32TextView*)0)
            {
            r.setSelectionBytes(start, len);
            }
        }
    void textViewSetTyping(i32 handle, i32 node, i32 flags, i32 colour, i32 size)
        {
        W32TextView* r = W32TextView.at(handle, node);
        if (r != (W32TextView*)0)
            {
            r.setTyping(flags, colour, size);
            }
        }
    void textFontName(i32 index, u8* name)
        {
        if (gW32Fonts == (Array<String>*)0)
            {
            gW32Fonts = new Array();
            }
        while ((i32)gW32Fonts.count() < index)
            {
            gW32Fonts.add(String.withCString((u8*)""));
            }
        gW32Fonts.set((u32)(index - (i32)1), String.withCString(name));
        }
    // A view the toolkit draws took the keyboard (a document's part selected): the window takes the
    // focus from any native control in it, so the keys come to the toolkit.
    void fieldFocus(pointer ed, i32 handle, i32 node)
        {
        W32Field* f = (W32Field*)ed;
        if (f != (W32Field*)0 && f.ctl != (pointer)0 && GetFocus() != f.ctl)
            {
            SetFocus(f.ctl);
            }
        }
    void viewTookFocus(i32 handle, i32 node)
        {
        if (handle > (i32)0 && handle < (i32)64 && gW32Hwnds[handle] != (pointer)0)
            {
            SetFocus(gW32Hwnds[handle]);
            }
        }
    void textViewFocus(i32 handle, i32 node)
        {
        W32TextView* r = W32TextView.at(handle, node);
        if (r != (W32TextView*)0)
            {
            SetFocus(r.hwnd);
            }
        }
    i32 textViewHasFocus(i32 handle, i32 node)
        {
        W32TextView* r = W32TextView.at(handle, node);
        return r != (W32TextView*)0 && r.hwnd != (pointer)0 && GetFocus() == r.hwnd ? (i32)1 : (i32)0;
        }
    void textViewSetLook(i32 handle, i32 node, i32 background, i32 ink, i32 caret, i32 selection, i32 size,
                         i32 monospace)
        {
        W32TextView* r = W32TextView.at(handle, node);
        if (r != (W32TextView*)0)
            {
            r.setLook(background, ink, size, monospace != (i32)0);
            }
        }

    // A link the user clicked in a WebView2: to the UXHTMLView on that node, never followed.
    static void htmlLinked(i32 handle, i32 node, u8* url)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32TreeOf[handle] == (pointer)0)
            {
            return;
            }
        W32Tree* t = (W32Tree*)gW32TreeOf[handle];
        if (node < (i32)0 || node >= t.count)
            {
            return;
            }
        UXHTMLView* hv = (UXHTMLView* ?)(Object*)t.nodes[node].peer;
        if (hv != (UXHTMLView*)0)
            {
            hv.nativeLinkActivated(url);
            }
        }
    i32 htmlViewAvailable(void)
        {
        return w2Available();
        }
    // The browser has no cid:, so the page's parts go in as data: addresses first.
    void htmlViewLoad(i32 handle, i32 node, u8* html, i32 nbytes)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || node < (i32)0 || node >= (i32)4096 || gW32TreeOf[handle] == (pointer)0)
            {
            return;
            }
        W32Tree* t = (W32Tree*)gW32TreeOf[handle];
        UXHTMLView* hv = node >= (i32)0 && node < t.count ? (UXHTMLView* ?)(Object*)t.nodes[node].peer : (UXHTMLView*)0;
        if (hv == (UXHTMLView*)0)
            {
            return;
            }
        Data* page = hv.withDataParts(UXHTMLView.withoutRefresh(html).bytes());
        w2Load(handle * (i32)4096 + node, page.bytes());
        }

    void realizeTree(i32 handle, pointer tree)
        {
        W32Tree* t = (W32Tree*)tree;
        pointer parent = gW32Hwnds[handle];
        if (handle > (i32)0 && handle < (i32)64)
            {
            gW32TreeOf[handle] = tree;
            }
        // a window's native controls have 4096 places (the tables here are handle * 4096 + node): a view past
        // them has no control, rather than one in the next window's places
        for (i32 i = (i32)0; i < t.count && i < (i32)4096; i = i + (i32)1)
            {
            if (t.nodes[i].gone != (i32)0)
                {
                continue; // taken out for good: its control is gone and stays gone
                }
            i32 k = t.nodes[i].kind;
            i32 ax = (i32)0;
            i32 ay = (i32)0;
            i32 w = (i32)0;
            i32 hh = (i32)0;
            self.structAbsFrame(tree, i, &ax, &ay, &w, &hh);
            if (k == (i32)UXKindHTMLView)
                {
                if (t.nodes[i].ctrl == (pointer)0)
                    {
                    // a plain child window holds the WebView2 controller, so the node moves and hides
                    // like every other control
                    pointer host = w32Create((u32)0, (pointer) "STATIC", (pointer) "",
                                             (u32)WS_CHILD | (u32)WS_VISIBLE | (u32)W2_WS_CLIPCHILDREN,
                                             ax, ay, w, hh, parent, (pointer)(W32_CTRL_ID_BASE + i), gW32Inst, (pointer)0);
                    t.nodes[i].ctrl = host;
                    w2SetLinkHook((pointer)&UXWin32Driver.htmlLinked);
                    w2Make(handle * (i32)4096 + i, host, w, hh);
                    UXHTMLView* hvp = (UXHTMLView* ?)(Object*)t.nodes[i].peer;
                    if (hvp != (UXHTMLView*)0)
                        {
                        hvp.nativeAttach(handle, i);
                        }
                    }
                else
                    {
                    MoveWindow(t.nodes[i].ctrl, ax, ay, w, hh, (i32)1);
                    ShowWindow(t.nodes[i].ctrl, self.effectiveHidden(tree, i) != (i32)0 ? (i32)0 : (i32)SW_SHOW);
                    w2Resize(handle * (i32)4096 + i, w, hh);
                    }
                }
            else if (k == (i32)UXKindTextView)
                {
                if (t.nodes[i].ctrl == (pointer)0)
                    {
                    UXTextView* tvp = (UXTextView* ?)(Object*)t.nodes[i].peer;
                    W32TextView* rv = W32TextView.make(handle, i, parent, ax, ay, w, hh, tvp);
                    if (rv != (W32TextView*)0)
                        {
                        t.nodes[i].ctrl = rv.hwnd;
                        if (tvp != (UXTextView*)0)
                            {
                            tvp.nativeAttach(handle, i);
                            }
                        }
                    }
                else
                    {
                    MoveWindow(t.nodes[i].ctrl, ax, ay, w, hh, (i32)1);
                    ShowWindow(t.nodes[i].ctrl, self.effectiveHidden(tree, i) != (i32)0 ? (i32)0 : (i32)SW_SHOW);
                    EnableWindow(t.nodes[i].ctrl, (i32)t.nodes[i].enabled);
                    }
                }
            else if (k == (i32)UXKindShield)
                {
                if (t.nodes[i].ctrl == (pointer)0)
                    {
                    pointer c = w32Create((u32)0, (pointer) "UXShield32", (pointer) "",
                                                (u32)WS_CHILD | (u32)WS_VISIBLE,
                                                ax, ay, w, hh, parent, (pointer)(W32_CTRL_ID_BASE + i), gW32Inst, (pointer)0);
                    SetWindowLongPtrA(c, (i32)GWLP_USERDATA, t.nodes[i].peer); // for the coord translation
                    t.nodes[i].ctrl = c;
                    }
                else
                    {
                    MoveWindow(t.nodes[i].ctrl, ax, ay, w, hh, (i32)1);
                    }
                gW32Shield[handle] = t.nodes[i].ctrl;
                ShowWindow(t.nodes[i].ctrl, self.effectiveHidden(tree, i) != (i32)0 ? (i32)0 : (i32)SW_SHOW);
                }
            else if (k == (i32)UXKindGLView)
                {
                // The surface, made with the tree and not before: a GL view that never calls
                // makeGL still pays for a child window, which is the price of having one the
                // driver owns.  The context is NOT made here -- that is makeGLContext's job.
                // The attach is tried on EVERY realization, because the view's peer only
                // exists from makeGL on: the child window is made on the first realization
                // and the SURFACE is taken on the one that follows the first makeGL.
                if (t.nodes[i].ctrl == (pointer)0)
                    {
                    pointer c = w32Create((u32)0, (pointer) "UXGl32", (pointer) "",
                                                (u32)WS_CHILD | (u32)WS_VISIBLE | (u32)WS_CLIPSIBLINGS,
                                                ax, ay, w, hh, parent, (pointer)(W32_CTRL_ID_BASE + i), gW32Inst, (pointer)0);
                    t.nodes[i].ctrl = c;
                    w32_gl_attach(t.nodes[i].peer, c);
                    }
                else
                    {
                    MoveWindow(t.nodes[i].ctrl, ax, ay, w, hh, (i32)1);
                    w32_gl_attach(t.nodes[i].peer, t.nodes[i].ctrl);
                    w32_gl_viewport(t.nodes[i].peer);
                    }
                // An OFFSCREEN surface's child stays hidden: the frame is blitted by the paint, and a
                // visible child would clip it (and everything drawn over it) away.
                i32 gi = w32_gl_find(t.nodes[i].peer);
                bool offscreen = gi >= (i32)0 && gW32GlOff[gi] != (i32)0;
                ShowWindow(t.nodes[i].ctrl, (self.effectiveHidden(tree, i) != (i32)0 || offscreen) ? (i32)0 : (i32)SW_SHOW);
                }
            else if (k == (i32)UXKindButton)
                {
                if (t.nodes[i].ctrl == (pointer)0)
                    {
                    u8* title = t.nodes[i].spec != (pointer)0 ? (u8*)t.nodes[i].spec : (u8*)"";
                    pointer c = w32Create((u32)0, (pointer) "BUTTON", (pointer)title,
                                                (u32)WS_CHILD | (u32)WS_VISIBLE | (u32)WS_TABSTOP | (u32)BS_PUSHBUTTON,
                                                ax, ay, w, hh, parent, (pointer)(W32_CTRL_ID_BASE + i), gW32Inst, (pointer)0);
                    SendMessageA(c, (u32)WM_SETFONT, gW32Font, (pointer)1);
                    SetWindowLongPtrA(c, (i32)GWLP_USERDATA, t.nodes[i].peer); // the UXButton -> fire on click
                    t.nodes[i].ctrl = c;
                    }
                else
                    {
                    MoveWindow(t.nodes[i].ctrl, ax, ay, w, hh, (i32)1);
                    w32SyncText(t.nodes[i].ctrl, (u8*)t.nodes[i].spec); // a title changed since
                    }
                }
            else if (k == (i32)UXKindField)
                {
                W32Field* f = (W32Field*)t.nodes[i].spec;
                if (t.nodes[i].ctrl == (pointer)0)
                    {
                    u8* init = f != (W32Field*)0 ? (u8*)&f.buf[0] : (u8*)"";
                    // the edge as WS_EX_CLIENTEDGE, not WS_BORDER, which an EDIT draws inside its client
                    u32 est = (u32)WS_CHILD | (u32)WS_VISIBLE | (u32)WS_TABSTOP | (u32)ES_AUTOHSCROLL;
                    // •••• masking
                    if (f != (W32Field*)0 && f.secure != (i32)0)
                        {
                        est = est | (u32)ES_PASSWORD;
                        }
                    pointer c = w32Create((u32)WS_EX_CLIENTEDGE, (pointer) "EDIT", (pointer)init, est,
                                                ax, ay, w, hh, parent, (pointer)(W32_CTRL_ID_BASE + i), gW32Inst, (pointer)0);
                    SendMessageA(c, (u32)WM_SETFONT, gW32Font, (pointer)1);
                    w32FieldSubclass(c); // its line of text centred in the frame
                    SetWindowLongPtrA(c, (i32)GWLP_USERDATA, (pointer)f); // so EN_CHANGE can sync the buffer
                    f.field = (pointer)t.nodes[i].peer;                   // and reach the field for onChange
                    f.ctl = c;
                    if (f.sensitive != (i32)0)
                        {
                        w32SetSensitive(c, f.sensitive);
                        }
                    // grey cue banner while empty
                    if (f.place != (u8*)0)
                        {
                        u16 wbuf[256];
                        i32 wch = MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)f.place, (i32)-1, (pointer)&wbuf[0], (i32)256);
                        if (wch > (i32)1)
                            {
                            SendMessageA(c, (u32)EM_SETCUEBANNER, (pointer)1, (pointer)&wbuf[0]);
                            }
                        }
                    t.nodes[i].ctrl = c;
                    }
                else
                    {
                    w32Place(t.nodes[i].ctrl, k, ax, ay, w, hh);
                    }
                // Push the model buffer into the EDIT when the app changed it (e.g. Clear): only if it
                // differs, so this never fights live typing (which keeps buffer == EDIT via EN_CHANGE).
                if (f != (W32Field*)0)
                    {
                    u8 cur[256];
                    w32GetText(t.nodes[i].ctrl, (u8*)&cur[0], (i32)256);
                    if (self.strdiff(&cur[0], &f.buf[0]) != (i32)0)
                        {
                        w32SetText(t.nodes[i].ctrl, (u8*)&f.buf[0]);
                        }
                    }
                }
            else if (k == (i32)UXKindCheckbox || k == (i32)UXKindRadio)
                {
                // A native check box / radio button.  The OS draws it (round radio, ticked box) in the
                // OS style; the neutral widget still owns the state + (for radios) group exclusion, so
                // realizeTree pushes that state into the control with BM_SETCHECK every display.
                i32 style = k == (i32)UXKindRadio ? (i32)BS_AUTORADIOBUTTON : (i32)BS_AUTOCHECKBOX;
                if (t.nodes[i].ctrl == (pointer)0)
                    {
                    u8* title = t.nodes[i].spec != (pointer)0 ? (u8*)t.nodes[i].spec : (u8*)"";
                    pointer c = w32Create((u32)0, (pointer) "BUTTON", (pointer)title,
                                                (u32)WS_CHILD | (u32)WS_VISIBLE | (u32)WS_TABSTOP | (u32)style,
                                                ax, ay, w, hh, parent, (pointer)(W32_CTRL_ID_BASE + i), gW32Inst, (pointer)0);
                    SendMessageA(c, (u32)WM_SETFONT, gW32Font, (pointer)1);
                    SetWindowLongPtrA(c, (i32)GWLP_USERDATA, t.nodes[i].peer); // the UXCheckbox/UXRadioButton
                    t.nodes[i].ctrl = c;
                    }
                else
                    {
                    MoveWindow(t.nodes[i].ctrl, ax, ay, w, hh, (i32)1);
                    w32SyncText(t.nodes[i].ctrl, (u8*)t.nodes[i].spec); // a title changed since
                    }
                i32 on = self.toggleState(t.nodes[i].peer, k);
                SendMessageA(t.nodes[i].ctrl, (u32)BM_SETCHECK, (pointer)on, (pointer)0); // model -> visual
                }
            else if (k == (i32)UXKindSlider)
                {
                UXSlider* sv = (UXSlider* ?)(Object*)t.nodes[i].peer;
                if (sv != (UXSlider*)0)
                    {
                    if (t.nodes[i].ctrl == (pointer)0)
                        {
                        pointer c = w32Create((u32)0, (pointer) "msctls_trackbar32", (pointer) "",
                                                    (u32)WS_CHILD | (u32)WS_VISIBLE | (u32)WS_TABSTOP | (u32)TBS_HORZ | (u32)TBS_AUTOTICKS,
                                                    ax, ay, w, hh, parent, (pointer)(W32_CTRL_ID_BASE + i), gW32Inst, (pointer)0);
                        SendMessageA(c, (u32)TBM_SETRANGEMIN, (pointer)0, (pointer)sv.nativeMin());
                        SendMessageA(c, (u32)TBM_SETRANGEMAX, (pointer)1, (pointer)sv.nativeMax());
                        SendMessageA(c, (u32)TBM_SETPOS, (pointer)1, (pointer)sv.nativeValue());
                        SetWindowLongPtrA(c, (i32)GWLP_USERDATA, (pointer)sv); // WM_HSCROLL -> the slider
                        t.nodes[i].ctrl = c;
                        }
                    else
                        {
                        MoveWindow(t.nodes[i].ctrl, ax, ay, w, hh, (i32)1);
                        SendMessageA(t.nodes[i].ctrl, (u32)TBM_SETPOS, (pointer)1, (pointer)sv.nativeValue());
                        }
                    }
                }
            else if (k == (i32)UXKindPopup)
                {
                UXPopUpButton* pv = (UXPopUpButton* ?)(Object*)t.nodes[i].peer;
                if (pv != (UXPopUpButton*)0)
                    {
                    if (t.nodes[i].ctrl == (pointer)0)
                        {
                        // the combo's height must include the dropped-down list, so add headroom
                        pointer c = w32Create((u32)0, (pointer) "COMBOBOX", (pointer) "",
                                                    (u32)WS_CHILD | (u32)WS_VISIBLE | (u32)WS_TABSTOP | (u32)WS_VSCROLL | (u32)CBS_DROPDOWNLIST,
                                                    ax, ay, w, hh + (i32)120, parent, (pointer)(W32_CTRL_ID_BASE + i), gW32Inst, (pointer)0);
                        SendMessageA(c, (u32)WM_SETFONT, gW32Font, (pointer)1);
                        for (i32 j = (i32)0; j < pv.nativeItemCount(); j = j + (i32)1)
                            {
                            w32Send(c, (u32)CB_ADDSTRING, (pointer)0, (u8*)pv.nativeItemTitle(j));
                            }
                        SendMessageA(c, (u32)CB_SETCURSEL, (pointer)pv.nativeSelected(), (pointer)0);
                        if (i < (i32)4096)
                            {
                            gW32PopupSig[handle * (i32)4096 + i] = pv.nativeItemsSig();
                            }
                        SetWindowLongPtrA(c, (i32)GWLP_USERDATA, (pointer)pv); // CBN_SELCHANGE -> the popup
                        t.nodes[i].ctrl = c;
                        w32Place(c, k, ax, ay, w, hh);
                        }
                    else
                        {
                        w32Place(t.nodes[i].ctrl, k, ax, ay, w, hh);
                        // items added, removed or retitled since: given again
                        if (i < (i32)4096 && pv.nativeItemsSig() != gW32PopupSig[handle * (i32)4096 + i])
                            {
                            SendMessageA(t.nodes[i].ctrl, (u32)CB_RESETCONTENT, (pointer)0, (pointer)0);
                            for (i32 j = (i32)0; j < pv.nativeItemCount(); j = j + (i32)1)
                                {
                                w32Send(t.nodes[i].ctrl, (u32)CB_ADDSTRING, (pointer)0, (u8*)pv.nativeItemTitle(j));
                                }
                            gW32PopupSig[handle * (i32)4096 + i] = pv.nativeItemsSig();
                            }
                        SendMessageA(t.nodes[i].ctrl, (u32)CB_SETCURSEL, (pointer)pv.nativeSelected(), (pointer)0);
                        }
                    }
                }
            else if (k == (i32)UXKindStepper)
                {
                UXStepper* sv = (UXStepper* ?)(Object*)t.nodes[i].peer;
                if (sv != (UXStepper*)0)
                    {
                    if (t.nodes[i].ctrl == (pointer)0)
                        {
                        pointer c = w32Create((u32)0, (pointer) "msctls_updown32", (pointer) "",
                                                    (u32)WS_CHILD | (u32)WS_VISIBLE | (u32)UDS_ARROWKEYS,
                                                    ax, ay, w, hh, parent, (pointer)(W32_CTRL_ID_BASE + i), gW32Inst, (pointer)0);
                        SendMessageA(c, (u32)UDM_SETRANGE32, (pointer)sv.nativeMin(), (pointer)sv.nativeMax());
                        SendMessageA(c, (u32)UDM_SETPOS32, (pointer)0, (pointer)sv.nativeValue());
                        SetWindowLongPtrA(c, (i32)GWLP_USERDATA, (pointer)sv); // WM_VSCROLL -> the stepper
                        t.nodes[i].ctrl = c;
                        w32Place(c, k, ax, ay, w, hh);
                        }
                    else
                        {
                        w32Place(t.nodes[i].ctrl, k, ax, ay, w, hh);
                        SendMessageA(t.nodes[i].ctrl, (u32)UDM_SETPOS32, (pointer)0, (pointer)sv.nativeValue());
                        }
                    }
                }
            else if (k == (i32)UXKindProgress)
                {
                UXProgressBar* pgv = (UXProgressBar* ?)(Object*)t.nodes[i].peer;
                if (pgv != (UXProgressBar*)0)
                    {
                    if (t.nodes[i].ctrl == (pointer)0)
                        {
                        pointer c = w32Create((u32)0, (pointer) "msctls_progress32", (pointer) "",
                                                    (u32)WS_CHILD | (u32)WS_VISIBLE,
                                                    ax, ay, w, hh, parent, (pointer)(W32_CTRL_ID_BASE + i), gW32Inst, (pointer)0);
                        SendMessageA(c, (u32)PBM_SETRANGE32, (pointer)0, (pointer)1000);
                        t.nodes[i].ctrl = c;
                        }
                    else
                        {
                        MoveWindow(t.nodes[i].ctrl, ax, ay, w, hh, (i32)1);
                        }
                    // A themed bar animates up to a higher position, so for a moment (and in a
                    // snapshot taken then) it shows the old one; it jumps to a lower one.  Going one
                    // past the value and back shows the value at once.
                    i32 pm = pgv.nativeFractionMille();
                    if (pm < (i32)1000)
                        {
                        SendMessageA(t.nodes[i].ctrl, (u32)PBM_SETPOS, (pointer)(pm + (i32)1), (pointer)0);
                        }
                    SendMessageA(t.nodes[i].ctrl, (u32)PBM_SETPOS, (pointer)pm, (pointer)0);
                    }
                }
            else if (k == (i32)UXKindSegmented)
                {
                UXSegmentedControl* sg = (UXSegmentedControl* ?)(Object*)t.nodes[i].peer;
                if (sg != (UXSegmentedControl*)0)
                    {
                    if (t.nodes[i].ctrl == (pointer)0)
                        {
                        // CHECKGROUP = radio (single); CHECK = independent toggles (multi).  Win32 enforces
                        // the exclusion, and applyNativeSelection mirrors either into the model.
                        i32 bstyle = (sg.nativeMultiSelect() != (i32)0 ? (i32)BTNS_CHECK : (i32)BTNS_CHECKGROUP) | (i32)BTNS_SHOWTEXT;
                        pointer c = self.w32MakeToolbar(parent, i, ax, ay, w, hh);
                        // no icons on a segmented control
                        for (i32 j = (i32)0; j < sg.nativeSegCount(); j = j + (i32)1)
                            {
                            self.w32ToolbarAdd(c, j, sg.nativeSegLabel(j), bstyle, sg.nativeSegSelected(j), (i32)-2);
                            }
                        w32SegFit(c, w, hh);
                        SetWindowLongPtrA(c, (i32)GWLP_USERDATA, (pointer)sg); // WM_COMMAND -> the segmented control
                        t.nodes[i].ctrl = c;
                        gW32SegSig[handle * (i32)4096 + i] = sg.nativeSegsSig();
                        }
                    else
                        {
                        w32Place(t.nodes[i].ctrl, k, ax, ay, w, hh);
                        // segments added or relabelled since the control was made: its buttons made again
                        if (sg.nativeSegsSig() != gW32SegSig[handle * (i32)4096 + i])
                            {
                            pointer c = t.nodes[i].ctrl;
                            while ((i32)SendMessageA(c, (u32)TB_BUTTONCOUNT, (pointer)0, (pointer)0) > (i32)0)
                                {
                                SendMessageA(c, (u32)TB_DELETEBUTTON, (pointer)0, (pointer)0);
                                }
                            i32 bstyle = (sg.nativeMultiSelect() != (i32)0 ? (i32)BTNS_CHECK : (i32)BTNS_CHECKGROUP) | (i32)BTNS_SHOWTEXT;
                            for (i32 j = (i32)0; j < sg.nativeSegCount(); j = j + (i32)1)
                                {
                                self.w32ToolbarAdd(c, j, sg.nativeSegLabel(j), bstyle, sg.nativeSegSelected(j), (i32)-2);
                                }
                            w32SegFit(c, w, hh);
                            gW32SegSig[handle * (i32)4096 + i] = sg.nativeSegsSig();
                            }
                        // model -> visual
                        for (i32 j = (i32)0; j < sg.nativeSegCount(); j = j + (i32)1)
                            {
                            SendMessageA(t.nodes[i].ctrl, (u32)TB_CHECKBUTTON, (pointer)j, (pointer)sg.nativeSegSelected(j));
                            }
                        }
                    }
                }
            else if (k == (i32)UXKindToolbar)
                {
                UXToolbar* tbw = (UXToolbar* ?)(Object*)t.nodes[i].peer;
                if (tbw != (UXToolbar*)0)
                    {
                    // rearranged since it was built (customisation, Reset): made again from the items
                    if (t.nodes[i].ctrl != (pointer)0 && gW32ToolbarGen[handle * (i32)4096 + i] != tbw.nativeGeneration())
                        {
                        DestroyWindow(t.nodes[i].ctrl);
                        t.nodes[i].ctrl = (pointer)0;
                        }
                    if (t.nodes[i].ctrl == (pointer)0)
                        {
                        gW32ToolbarGen[handle * (i32)4096 + i] = tbw.nativeGeneration();
                        pointer c = self.w32MakeToolbar(parent, i, ax, ay, w, hh);
                        // Attach our hand-drawn 16x16 glyphs (New/Open/Delete/generic), the Win32 counterpart
                        // of the mac NSToolbar's per-item symbol.  (Wine's TB_LOADIMAGES gives an empty list.)
                        SendMessageA(c, (u32)TB_SETIMAGELIST, (pointer)0, self.w32IconList());
                        for (i32 j = (i32)0; j < tbw.nativeItemCount(); j = j + (i32)1)
                            {
                            if (tbw.nativeItemType(j) == (i32)UXTB_SEARCH)
                                {
                                // the room for the field: a separator button as wide as it
                                TBBUTTON sb;
                                self.w32TbbInit(&sb);
                                sb.iBitmap = (i32)tbw.nativeItemWidth(j);
                                sb.idCommand = (i32)W32_SEARCH_ID + tbw.nativeItemTag(j);
                                sb.fsStyle = (u8)BTNS_SEP;
                                SendMessageA(c, (u32)TB_ADDBUTTONS, (pointer)1, (pointer)&sb);
                                }
                            else if (tbw.nativeItemType(j) == (i32)UXTB_ITEM)
                                {
                                self.w32ToolbarAdd(c, tbw.nativeItemTag(j), tbw.nativeItemLabel(j),
                                                   (i32)BTNS_BUTTON | (i32)BTNS_SHOWTEXT | (i32)BTNS_AUTOSIZE, (i32)0,
                                                   self.w32ItemImage(tbw, j));
                                }
                            else
                                {
                                self.w32ToolbarAddSep(c); // space / flex / separator -> a native gap
                                }
                            }
                        SendMessageA(c, (u32)TB_AUTOSIZE, (pointer)0, (pointer)0);
                        // the greyed-out items (UXToolbar.setItemEnabled), kept through every rebuild
                        for (i32 j = (i32)0; j < tbw.nativeItemCount(); j = j + (i32)1)
                            {
                            if (tbw.nativeItemType(j) == (i32)UXTB_ITEM && tbw.nativeItemEnabled(j) == (i32)0)
                                {
                                SendMessageA(c, (u32)TB_ENABLEBUTTON, (pointer)(u64)(u32)tbw.nativeItemTag(j), (pointer)0);
                                }
                            }
                        self.w32ToolbarTips(c, tbw);
                        self.w32SearchFields(c, tbw);
                        tbw.nativeAttachSearch(handle, i);
                        SetWindowLongPtrA(c, (i32)GWLP_USERDATA, (pointer)tbw); // WM_COMMAND -> the toolbar
                        t.nodes[i].ctrl = c;
                        }
                    else
                        {
                        MoveWindow(t.nodes[i].ctrl, ax, ay, w, hh, (i32)1);
                        }
                    }
                }
            else if (k == (i32)UXKindTable)
                {
                UXTableView* tv = (UXTableView* ?)(Object*)t.nodes[i].peer;
                // A tree made before setSourceList (the tree is filled once, so it is made again):
                // its style says which look it has (full-row selection is the source list's).
                UXOutlineView* slw = (UXOutlineView* ?)tv;
                if (t.nodes[i].ctrl != (pointer)0 && slw != (UXOutlineView*)0 && slw.nativeIsOutline() != (i32)0)
                    {
                    bool has = ((u32)(u64)GetWindowLongPtrA(t.nodes[i].ctrl, (i32)-16) & (u32)W32_TVS_FULLROWSELECT) != (u32)0;
                    if (has != (slw.nativeIsSourceList() != (i32)0))
                        {
                        DestroyWindow(t.nodes[i].ctrl);
                        t.nodes[i].ctrl = (pointer)0;
                        }
                    }
                if (t.nodes[i].ctrl == (pointer)0)
                    {
                    if (tv != (UXTableView*)0 && tv.nativeIsOutline() != (i32)0)
                        {
                        // A native TREE: SysTreeView32, populated from the outline's item hooks.
                        u32 tvs = (u32)WS_CHILD | (u32)WS_VISIBLE | (u32)WS_BORDER | (u32)TVS_HASBUTTONS | (u32)TVS_HASLINES | (u32)TVS_LINESATROOT | (u32)TVS_SHOWSELALWAYS;
                        UXOutlineView* slo = (UXOutlineView* ?)tv;
                        bool sl = slo != (UXOutlineView*)0 && slo.nativeIsSourceList() != (i32)0;
                        if (sl)
                            {
                            tvs = (u32)WS_CHILD | (u32)WS_VISIBLE | (u32)TVS_HASBUTTONS | (u32)TVS_LINESATROOT | (u32)TVS_SHOWSELALWAYS |
                                  (u32)W32_TVS_FULLROWSELECT | (u32)W32_TVS_NOHSCROLL;
                            }
                        pointer c = w32Create((u32)0, (pointer) "SysTreeView32", (pointer) "",
                                                    tvs, ax, ay, w, hh, parent, (pointer)(W32_CTRL_ID_BASE + i), gW32Inst, (pointer)0);
                        SendMessageA(c, (u32)WM_SETFONT, gW32Font, (pointer)1);
                        if (sl)
                            {
                            w32SourceListStyle(c);
                            }
                        SetWindowLongPtrA(c, (i32)GWLP_USERDATA, (pointer)tv); // WM_NOTIFY maps back to the outline
                        t.nodes[i].ctrl = c;
                        self.treeFill(c, (UXOutlineView* ?)tv, (pointer)0, (pointer)0);   // NULL parent = root
                        if (!sl)
                            {
                            w32TreeItemHeight(c, (UXOutlineView* ?)tv);
                            }
                        }
                    else
                        {
                        u32 lvs = (u32)WS_CHILD | (u32)WS_VISIBLE | (u32)WS_BORDER | (u32)LVS_REPORT | (u32)LVS_SHOWSELALWAYS;
                        if (tv == (UXTableView*)0 || tv.nativeAllowsMultiple() == (i32)0)
                            {
                            lvs = lvs | (u32)LVS_SINGLESEL;
                            }
                        if (tv != (UXTableView*)0 && self.untitled(tv))
                            {
                            lvs = lvs | (u32)LVS_NOCOLUMNHEADER; // no titles: no header row
                            }
                        pointer c = w32Create((u32)0, (pointer) "SysListView32", (pointer) "",
                                                    lvs, ax, ay, w, hh, parent, (pointer)(W32_CTRL_ID_BASE + i), gW32Inst, (pointer)0);
                        SendMessageA(c, (u32)WM_SETFONT, gW32Font, (pointer)1);
                        SendMessageA(c, (u32)LVM_SETEXTENDEDLISTVIEWSTYLE,
                                     (pointer)(LVS_EX_FULLROWSELECT | LVS_EX_GRIDLINES), (pointer)(LVS_EX_FULLROWSELECT | LVS_EX_GRIDLINES));
                        SetWindowLongPtrA(c, (i32)GWLP_USERDATA, (pointer)tv); // WM_NOTIFY maps back to the table
                        t.nodes[i].ctrl = c;
                        self.tableFill(c, tv);
                        w32TableFitLast(c, tv != (UXTableView*)0 ? tv.numberOfColumns() : (i32)0);
                        }
                    }
                else
                    {
                    MoveWindow(t.nodes[i].ctrl, ax, ay, w, hh, (i32)1);
                    // reloadData() only moved the toolkit's shadow rows; the native list still holds
                    // what it was filled with at creation.  Empty it and refill from the datasource,
                    // or a filtered table shows its original contents for ever.
                    // An OUTLINE is an UXTableView subclass on a SysTreeView32 — a ListView message
                    // would be meaningless there, and its rows come from the item hooks, not the
                    // table datasource.  Tables only.
                    // an outline's tree: its one item height follows the rows (they come after it is made)
                    UXOutlineView* ohv = tv != (UXTableView*)0 && tv.nativeIsOutline() != (i32)0 ? (UXOutlineView* ?)tv : (UXOutlineView*)0;
                    if (ohv != (UXOutlineView*)0 && ohv.nativeIsSourceList() == (i32)0)
                        {
                        w32TreeItemHeight(t.nodes[i].ctrl, ohv);
                        }
                    if (tv != (UXTableView*)0 && tv.nativeIsOutline() == (i32)0 && tv.nativeNeedsReload())
                        {
                        SendMessageA(t.nodes[i].ctrl, (u32)LVM_DELETEALLITEMS, (pointer)0, (pointer)0);
                        self.tableFill(t.nodes[i].ctrl, tv);
                        tv.clearNativeReload();
                        }
                    if (tv != (UXTableView*)0 && tv.nativeIsOutline() == (i32)0)
                        {
                        w32TableFitLast(t.nodes[i].ctrl, tv.numberOfColumns());
                        // allowsMultipleSelection set (or cleared) since the list was made: LVS_SINGLESEL
                        // follows it (a list view takes the style change as it stands)
                        u64 st = (u64)GetWindowLongPtrA(t.nodes[i].ctrl, (i32)GWL_STYLE);
                        bool single = (st & (u64)LVS_SINGLESEL) != (u64)0;
                        if (single != (tv.nativeAllowsMultiple() == (i32)0))
                            {
                            st = single ? st & ~(u64)LVS_SINGLESEL : st | (u64)LVS_SINGLESEL;
                            SetWindowLongPtrA(t.nodes[i].ctrl, (i32)GWL_STYLE, (pointer)st);
                            }
                        }
                    // A selection the MODEL made (replay, app code) goes back into the native list.
                    // Only when the model asked for it: pushing on every realize would fight a user
                    // who is mid-click, and applyNativeSelection clears the flag precisely because a
                    // selection that came FROM the control needs no sending back.
                    if (tv != (UXTableView*)0 && tv.nativeIsOutline() == (i32)0 && tv.nativeSelectionNeedsPush())
                        {
                        self.tablePushSelection(t.nodes[i].ctrl, tv);
                        }
                    // a row scrollRowToVisible asked for
                    if (tv != (UXTableView*)0 && tv.nativeScrollTarget() >= (i32)0)
                        {
                        w32TableEnsureVisible(t.nodes[i].ctrl, tv.nativeScrollTarget());
                        tv.clearNativeScroll();
                        }
                    }
                }
            else if (k == (i32)UXKindScroll && self.isUnderTable(t, i) == (i32)0)
                {
                UXScrollView* sv = (UXScrollView* ?)(Object*)t.nodes[i].peer;
                i32 ch = sv != (UXScrollView*)0 ? sv.nativeContentHeight() : (i32)0;
                if (t.nodes[i].ctrl == (pointer)0)
                    {
                    u32 style = (u32)WS_CHILD | (u32)WS_VISIBLE | (u32)WS_VSCROLL | (u32)WS_BORDER;
                    pointer c = w32Create((u32)0, (pointer) "UXScroll32", (pointer) "",
                                                style, ax, ay, w, hh, parent, (pointer)(W32_CTRL_ID_BASE + i), gW32Inst, (pointer)0);
                    SetWindowLongPtrA(c, (i32)GWLP_USERDATA, (pointer)sv); // WM_PAINT reads the peer off this
                    SendMessageA(c, (u32)WM_SETFONT, gW32Font, (pointer)1);
                    w32ScrollerAdd(c, handle); // so windowInvalidate* reaches this child too
                    t.nodes[i].ctrl = c;
                    w32ScrollRange(c, ch, hh);
                    }
                else
                    {
                    MoveWindow(t.nodes[i].ctrl, ax, ay, w, hh, (i32)1);
                    w32ScrollRange(t.nodes[i].ctrl, ch, hh);
                    }
                // Rounded: the window region clips the child (and its bar) to the rounded shape, every
                // pass, as the size may have changed; square drops the region.  The system owns it.
                i32 cr = sv != (UXScrollView*)0 ? sv.nativeCornerRadius() : (i32)0;
                SetWindowRgn(t.nodes[i].ctrl,
                             cr > (i32)0 ? CreateRoundRectRgn((i32)0, (i32)0, w + (i32)1, hh + (i32)1, cr * (i32)2, cr * (i32)2)
                                         : (pointer)0, (i32)1);
                }
            // apply the node's INITIAL state to a control created THIS pass:
            // the model setters above only reach a ctrl that already exists,
            // and a widget disabled/hidden before its first realize stayed
            // pristine (the state-pair portraits caught it)
            if (t.nodes[i].ctrl != (pointer)0)
                {
                if (t.nodes[i].enabled == (i32)0)
                    {
                    EnableWindow(t.nodes[i].ctrl, (i32)0);
                    }
                if (self.effectiveHidden(tree, i) != (i32)0)
                    {
                    ShowWindow(t.nodes[i].ctrl, (i32)0);
                    }
                // Alignment every pass, not only the first: an editor changes it
                // after realize.
                if (k == (i32)UXKindLabel || k == (i32)UXKindField)
                    {
                    self.pushAlign(t.nodes[i].ctrl, k, self.alignOf(t.nodes[i].peer));
                    }
                // a read-only field (UXTextField.setEditable(false)): its text still selects and copies
                UXTextField* rof = (UXTextField* ?)(Object*)t.nodes[i].peer;
                if (k == (i32)UXKindField && rof != (UXTextField*)0)
                    {
                    bool ro = ((u64)GetWindowLongPtrA(t.nodes[i].ctrl, (i32)GWL_STYLE) & (u64)ES_READONLY) != (u64)0;
                    if (ro != !rof.isEditable())
                        {
                        SendMessageA(t.nodes[i].ctrl, (u32)EM_SETREADONLY, (pointer)(rof.isEditable() ? 0 : 1), (pointer)0);
                        }
                    }
                }
            }
        // Controls created THIS pass went in above the shield, so put it back on
        // top of the sibling z-order.  A shield that works only until the next
        // widget appears works exactly as long as you are testing it.
        if (handle >= (i32)0 && handle < (i32)64 && gW32Shield[handle] != (pointer)0)
            {
            BringWindowToTop(gW32Shield[handle]);
            }
        }

    // Push the MODEL's selection into the native list — the direction that never worked.
    //
    // The trap: clearing "everything" with LVM_SETITEMSTATE and wParam -1 (the documented broadcast)
    // does nothing under Wine, exactly as LVM_GETNEXTITEM with -1 does nothing here, so the old rows
    // stayed selected and the control ended up holding the UNION of the old selection and the new
    // one.  Clearing row by row is O(rows) and actually works.  The echo guard covers the whole
    // operation, so the model is not overwritten by its own half-finished state.
    i32 tablesNative(void)
        {
        return (i32)1;
        }
    void tablePushSelection(pointer lv, UXTableView* tv)
        {
        i32 want[256];
        i32 n = tv.selectedRowList(&want[(i32)0], (i32)256);
        i32 count = (i32)SendMessageA(lv, (u32)LVM_GETITEMCOUNT, (pointer)0, (pointer)0);
        LVITEM it;
        it.mask = (u32)0;
        it.iSubItem = (i32)0;
        it.pszText = (pointer)0;
        it.cchTextMax = (i32)0;
        it.iImage = (i32)0;
        it.lParam = (pointer)0;
        it.iIndent = (i32)0;
        it.stateMask = (u32)LVIS_SELECTED;

        gW32SelPush = (i32)1;
        it.state = (u32)0; // clear, one row at a time
        for (i32 r = (i32)0; r < count; r = r + (i32)1)
            {
            it.iItem = r;
            SendMessageA(lv, (u32)LVM_SETITEMSTATE, (pointer)r, (pointer)&it);
            }
        it.state = (u32)LVIS_SELECTED; // then set exactly what the model holds
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            it.iItem = want[i];
            SendMessageA(lv, (u32)LVM_SETITEMSTATE, (pointer)want[i], (pointer)&it);
            }
        gW32SelPush = (i32)0;
        tv.clearNativeSelectionPush();
        }

    // Populate a fresh ListView with the peer table's columns + rows (same neutral datasource the
    // GEM/AppKit tables read).  Columns first (header), then a row per record, cell per column.
    void tableFill(pointer lv, UXTableView* tv)
        {
        if (tv == (UXTableView*)0)
            {
            return;
            }
        i32 ncol = tv.numberOfColumns();
        // a refill (reloadData) starts from no columns: the ones it was filled with before go, or each
        // reload added another set (and a horizontal scroll bar with them)
        while (SendMessageA(lv, (u32)LVM_DELETECOLUMN, (pointer)0, (pointer)0) != (pointer)0)
            {
            }
        for (i32 c = (i32)0; c < ncol; c = c + (i32)1)
            {
            LVCOLUMN col;
            col.mask = (u32)(LVCF_TEXT | LVCF_WIDTH | LVCF_SUBITEM);
            col.fmt = (i32)0;
            col.cx = (i32)tv.columnWidth(c);
            u16 cb[128];
            i32 cn = (i32)0;
            u16* cw = w32Wide((u8*)tv.columnTitle(c), (i32)-1, &cb[0], (i32)128, &cn);
            col.pszText = (pointer)cw;
            col.cchTextMax = (i32)0;
            col.iSubItem = c;
            col.iImage = (i32)0;
            col.iOrder = (i32)0;
            col._pad0 = (i32)0;
            SendMessageW(lv, (u32)LVM_INSERTCOLUMNW, (pointer)c, (pointer)&col);
            w32WideDone(cw, &cb[0]);
            }
        i32 nrow = tv.nativeRowCount();
        // rows of their own heights: the list's one height is the tallest (a blank image list sets it)
        i32 tallest = (i32)0;
        for (i32 r = (i32)0; r < nrow; r = r + (i32)1)
            {
            i32 rh = tv.nativeRowHeight(r);
            tallest = rh > tallest ? rh : tallest;
            }
        if (tallest > (i32)0)
            {
            SendMessageA(lv, (u32)W32_LVM_SETIMAGELIST, (pointer)1, ImageList_Create((i32)1, tallest, (u32)ILC_COLOR32, (i32)1, (i32)1)); // LVSIL_SMALL
            }
        for (i32 r = (i32)0; r < nrow; r = r + (i32)1)
            {
            LVITEM it;
            self.lvitemInit(&it);
            it.mask = (u32)LVIF_TEXT;
            it.iItem = r;
            it.iSubItem = (i32)0;
            u16 ib[256];
            i32 iwn = (i32)0;
            u16* iw = w32Wide((u8*)tv.nativeCellText(r, (i32)0), (i32)-1, &ib[0], (i32)256, &iwn);
            it.pszText = (pointer)iw;
            SendMessageW(lv, (u32)LVM_INSERTITEMW, (pointer)0, (pointer)&it);
            w32WideDone(iw, &ib[0]);
            for (i32 c = (i32)1; c < ncol; c = c + (i32)1)
                {
                LVITEM si;
                self.lvitemInit(&si);
                si.mask = (u32)LVIF_TEXT;
                si.iItem = r;
                si.iSubItem = c;
                u16 sb[256];
                i32 sn = (i32)0;
                u16* sw = w32Wide((u8*)tv.nativeCellText(r, c), (i32)-1, &sb[0], (i32)256, &sn);
                si.pszText = (pointer)sw;
                SendMessageW(lv, (u32)LVM_SETITEMTEXTW, (pointer)r, (pointer)&si);
                w32WideDone(sw, &sb[0]);
                }
            }
        }
    // Populate a SysTreeView32 from the outline's ITEM hooks: insert every child of `item` under
    // `hParent`, storing the item pointer as the TreeView item's lParam (so a selection/expand maps
    // back), and recurse.  Honour the neutral outline's initial expansion.
    void treeFill(pointer tv, UXOutlineView* o, pointer item, pointer hParent)
        {
        if (o == (UXOutlineView*)0)
            {
            return;
            }
        i32 n = o.nativeChildren(item);
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            pointer child = o.nativeChild(item, i);
            TVINSERTSTRUCT ins;
            ins.hParent = hParent;
            ins.hInsertAfter = (pointer)TVI_LAST;
            ins.mask = (u32)(TVIF_TEXT | TVIF_PARAM);
            if (o.nativeIsSourceList() != (i32)0)
                {
                // a heading in bold; an item with an icon names the blank image, for the room
                if (o.nativeItemIsGroup(child) != (i32)0)
                    {
                    ins.mask = ins.mask | (u32)W32_TVIF_STATE;
                    }
                ins.mask = ins.mask | (u32)W32_TVIF_IMAGE | (u32)W32_TVIF_SELECTEDIMAGE;
                }
            ins._pad0 = (i32)0;
            ins.hItem = (pointer)0;
            ins.state = (u32)0;
            ins.stateMask = (u32)0;
            bool slItem = o.nativeIsSourceList() != (i32)0;
            if (slItem && o.nativeItemIsGroup(child) != (i32)0)
                {
                ins.state = (u32)W32_TVIS_BOLD;
                ins.stateMask = (u32)W32_TVIS_BOLD;
                }
            u16 tb[256];
            i32 tn = (i32)0;
            u16* tw = w32Wide((u8*)o.nativeItemValue(child, (i32)0), (i32)-1, &tb[0], (i32)256, &tn);
            ins.pszText = (pointer)tw;
            ins.cchTextMax = (i32)0;
            // I_IMAGENONE (-2) takes no room; image 0 (blank) leaves the icon's
            i32 img = slItem && o.nativeItemIcon(child) != (u8*)0 && o.nativeItemIsGroup(child) == (i32)0 ? (i32)0 : (i32)-2;
            ins.iImage = img;
            ins.iSelectedImage = img;
            ins.cChildren = (i32)0;
            ins.lParam = child;
            pointer hChild = SendMessageW(tv, (u32)TVM_INSERTITEMW, (pointer)0, (pointer)&ins);
            w32WideDone(tw, &tb[0]);
            if (o.nativeExpandable(child) != (i32)0)
                {
                self.treeFill(tv, o, child, hChild); // its children
                if (o.nativeIsItemExpanded(child) != (i32)0)
                    {
                    SendMessageA(tv, (u32)TVM_EXPAND, (pointer)TVE_EXPAND, hChild);
                    }
                }
            }
        }

    // Zero an LVITEM so only the fields we set carry meaning (comctl reads the whole struct).
    void lvitemInit(LVITEM* it)
        {
        it.mask = (u32)0;
        it.iItem = (i32)0;
        it.iSubItem = (i32)0;
        it.state = (u32)0;
        it.stateMask = (u32)0;
        it._pad0 = (i32)0;
        it.pszText = (pointer)0;
        it.cchTextMax = (i32)0;
        it.iImage = (i32)0;
        it.lParam = (pointer)0;
        it.iIndent = (i32)0;
        it._pad1 = (i32)0;
        }

    // 1 if the two NUL-terminated strings differ (so we only push the field buffer when it actually changed).
    i32 strdiff(u8* a, u8* b)
        {
        i32 i = (i32)0;
        while (a[i] != (u8)0 && b[i] != (u8)0)
            {
            if (a[i] != b[i])
                {
                return (i32)1;
                }
            i = i + (i32)1;
            }
        if (a[i] != b[i])
            {
            return (i32)1;
            }
        return (i32)0;
        }
    // Read a checkbox's / radio's checked state from its neutral peer widget.
    i32 toggleState(pointer peer, i32 k)
        {
        if (k == (i32)UXKindCheckbox)
            {
            UXCheckbox* cb = (UXCheckbox* ?)(Object*)peer;
            if (cb != (UXCheckbox*)0 && cb.isChecked())
                {
                return (i32)1;
                }
            }
        else
            {
            UXRadioButton* rb = (UXRadioButton* ?)(Object*)peer;
            if (rb != (UXRadioButton*)0 && rb.isSelected())
                {
                return (i32)1;
                }
            }
        return (i32)0;
        }

    // An EDIT changed: copy its text back into the neutral field's buffer (parked on the control's
    // userdata at creation).  Keeps UXTextField.text() truthful when the app reads it.
    void syncFieldFromControl(pointer ctrl)
        {
        W32Field* f = (W32Field*)GetWindowLongPtrA(ctrl, (i32)GWLP_USERDATA);
        if (f != (W32Field*)0)
            {
            w32GetText(ctrl, (u8*)&f.buf[0], f.cap);
            }
        }
    // Walk the shadow tree; a custom view calls back into drawRect, a label paints its text.
    void drawOne(W32Tree* t, i32 i)
        {
        if (i < (i32)0 || t.nodes[i].hidden != (i32)0)
            {
            return;
            }
        // Wholly outside the clip: nothing of this node would reach the DC, so skip its drawing.
        // Its children are still walked -- a child may lie outside its parent's frame.
        if (gW32ClipOn != (i32)0)
            {
            i32 cx = (i32)0;
            i32 cy = (i32)0;
            i32 cw = (i32)0;
            i32 ch = (i32)0;
            self.structAbsFrame((pointer)t, i, &cx, &cy, &cw, &ch);
            cx = cx - gW32DrawOX;
            cy = cy - gW32DrawOY;
            if (cx >= gW32ClipX1 || cy >= gW32ClipY1 || cx + cw <= gW32ClipX0 || cy + ch <= gW32ClipY0)
                {
                if (!self.paintsOwnSubtree(t, i))
                    {
                    self.drawChildren(t, i);
                    }
                return;
                }
            }
        i32 k = t.nodes[i].kind;
        // native trackbar/combo/updown/progress/toolbar/segmented paint themselves — don't self-draw under them
        if ((k == (i32)UXKindSlider || k == (i32)UXKindPopup || k == (i32)UXKindStepper || k == (i32)UXKindProgress || k == (i32)UXKindSegmented || k == (i32)UXKindToolbar || k == (i32)UXKindTextView) && t.nodes[i].ctrl != (pointer)0)
            {
            return;
            }
        // A GL view with an offscreen surface is PAINTED HERE: its last frame, blitted, in tree order,
        // so whatever comes after it in the tree is drawn over the map.
        if (k == (i32)UXKindGLView)
            {
            i32 gax = (i32)0;
            i32 gay = (i32)0;
            i32 gaw = (i32)0;
            i32 gah = (i32)0;
            self.structAbsFrame((pointer)t, i, &gax, &gay, &gaw, &gah);
            // in the surface's own space, as every other drawing here is: a scroll child's subtree
            // paints with an origin of its own (setDrawOffset)
            if (w32_gl_blit(t.nodes[i].peer, gax - gW32DrawOX, gay - gW32DrawOY, gaw, gah) != (i32)0)
                {
                return;
                }
            }
        // A SHIELD is app-drawn too: it intercepts input, it is not invisible.  A GL view is
        // here for the same reason: what it draws is its SOFTWARE FALLBACK, and once makeGL
        // has bound a context the neutral ux_userdraw declines to enter app code at all, so
        // the surface is the picture and this costs one virtual call.  A self-surface view is
        // here because Win32 makes no surface to hold its paint: it DECLINES, and drawing the
        // view inline as a UXKindView is exactly that decline.
        if ((k == (i32)UXKindView || k == (i32)UXKindShield || k == (i32)UXKindGLView || k == (i32)UXKindSurface) && gW32UserFn != (pointer)0)
            {
            // A view's drawing stays INSIDE ITS FRAME, as an NSView's does.
            i32 saved = self.clipToNode(t, i);
            UXUserDrawFn* f = (UXUserDrawFn*)gW32UserFn;
            f((pointer)t.nodes, i, gW32UserUd);
            self.unclip(saved);
            }
        else if (k == (i32)UXKindButton && t.nodes[i].ctrl != (pointer)0)
            {
            // A native BUTTON control (realizeTree) paints itself — nothing to draw here.
            }
        else if (k == (i32)UXKindButton)
            {
            // Fallback stock button (no native control): a raised grey box with its title.
            i32 ax = (i32)0;
            i32 ay = (i32)0;
            i32 w = (i32)0;
            i32 hh = (i32)0;
            self.structAbsFrame((pointer)t, i, &ax, &ay, &w, &hh);
            RECT rc;
            rc.left = ax;
            rc.top = ay;
            rc.right = ax + w;
            rc.bottom = ay + hh;
            FillRect(gW32CurHdc, (pointer)&rc, gW32FaceBrush);
            DrawEdge(gW32CurHdc, (pointer)&rc, (u32)EDGE_RAISED, (u32)BF_RECT); // the 3D Windows button
            if (t.nodes[i].spec != (pointer)0)
                {
                SetBkMode(gW32CurHdc, (i32)TRANSPARENT);
                SetTextColor(gW32CurHdc, t.nodes[i].enabled != (i32)0 ? (u32)0 : (u32)$00808080); // grey if disabled
                w32DrawText(gW32CurHdc, ax + (i32)6, ay + (i32)4, (u8*)t.nodes[i].spec);
                }
            }
        else if (k == (i32)UXKindField && t.nodes[i].ctrl != (pointer)0)
            {
            // A native EDIT control paints itself — nothing to draw here.
            }
        else if (k == (i32)UXKindField)
            {
            // Fallback field (no native control): a white sunken box with the editor's text.
            i32 ax = (i32)0;
            i32 ay = (i32)0;
            i32 w = (i32)0;
            i32 hh = (i32)0;
            self.structAbsFrame((pointer)t, i, &ax, &ay, &w, &hh);
            RECT rc;
            rc.left = ax;
            rc.top = ay;
            rc.right = ax + w;
            rc.bottom = ay + hh;
            pointer br = CreateSolidBrush((u32)$00FFFFFF);
            FillRect(gW32CurHdc, (pointer)&rc, br);
            DeleteObject(br);
            DrawEdge(gW32CurHdc, (pointer)&rc, (u32)EDGE_SUNKEN, (u32)BF_RECT); // the sunken Windows field
            W32Field* f = (W32Field*)t.nodes[i].spec;
            if (f != (W32Field*)0 && f.buf[0] != (u8)0)
                {
                SetBkMode(gW32CurHdc, (i32)TRANSPARENT);
                SetTextColor(gW32CurHdc, (u32)0);
                w32DrawText(gW32CurHdc, ax + (i32)4, ay + (i32)3, (u8*)&f.buf[0]);
                }
            }
        else if (k == (i32)UXKindScroll && t.nodes[i].ctrl != (pointer)0)
            {
            return; // a native WS_VSCROLL child paints its own subtree (offset) — don't recurse here
            }
        else if (k == (i32)UXKindTable && t.nodes[i].ctrl != (pointer)0)
            {
            return; // a native SysListView32 paints itself AND its rows — don't draw the box or recurse
            }
        else if (k == (i32)UXKindTable)
            {
            // Fallback list box (no native ListView): a WHITE sunken area drawn under the row subtree.
            i32 ax = (i32)0;
            i32 ay = (i32)0;
            i32 w = (i32)0;
            i32 hh = (i32)0;
            self.structAbsFrame((pointer)t, i, &ax, &ay, &w, &hh);
            RECT rc;
            rc.left = ax;
            rc.top = ay;
            rc.right = ax + w;
            rc.bottom = ay + hh;
            pointer br = CreateSolidBrush((u32)$00FFFFFF);
            FillRect(gW32CurHdc, (pointer)&rc, br);
            DeleteObject(br);
            DrawEdge(gW32CurHdc, (pointer)&rc, (u32)EDGE_SUNKEN, (u32)BF_RECT);
            }
        else if (k == (i32)UXKindLabel && t.nodes[i].spec != (pointer)0)
            {
            i32 ax = (i32)0;
            i32 ay = (i32)0;
            i32 w = (i32)0;
            i32 hh = (i32)0;
            self.structAbsFrame((pointer)t, i, &ax, &ay, &w, &hh);
            SetBkMode(gW32CurHdc, (i32)TRANSPARENT);
            SetTextColor(gW32CurHdc, (u32)0);
            // wrapped to the width when the label wraps; a style other than body in its own size and
            // weight (UXLabel), body in the control font as before
            UXLabel* dl = (UXLabel* ?)(Object*)t.nodes[i].peer;
            i32 st = dl != (UXLabel*)0 ? dl.textStyle : (i32)UX_TEXT_BODY;
            pointer fnt = (pointer)0;
            pointer oldFnt = (pointer)0;
            i32 sz = UXLabel.textSize(st, false);
            i32 lineH = gW32FontH;
            if (st != (i32)UX_TEXT_BODY)
                {
                fnt = CreateFontA((i32)0 - sz, (i32)0, (i32)0, (i32)0, UXLabel.textWeight(st), (u32)0, (u32)0, (u32)0, (u32)1, (u32)0, (u32)0,
                                  (u32)0, (u32)0, (u8*)"Segoe UI");
                oldFnt = SelectObject(gW32CurHdc, fnt);
                lineH = UXLabel.lineHeight(sz);
                }
            u8* txt = (u8*)t.nodes[i].spec;
            Array<Range>* lines = UXLabel.linesOfWeight(txt, w - (i32)6, st == (i32)UX_TEXT_BODY ? (i32)W32_UI_PX : sz, UXLabel.textWeight(st), dl != (UXLabel*)0 && dl.wraps);
            i32 ly = ay + gW32LabelDY;
            for (u32 li = (u32)0; li < lines.count(); li = li + (u32)1)
                {
                Range* rg = (Range* ?)lines.get(li);
                // a line too long for the label ends in "..." (a wrapped line already fits)
                u8* piece = UXLabel.fitted(&txt[rg.loc], rg.len, w - (i32)6, st == (i32)UX_TEXT_BODY ? (i32)W32_UI_PX : sz);
                w32DrawText(gW32CurHdc, ax + (i32)3, ly, piece);
                free((pointer)piece);
                ly = ly + lineH;
                }
            if (fnt != (pointer)0)
                {
                SelectObject(gW32CurHdc, oldFnt);
                DeleteObject(fnt);
                }
            }
        self.drawChildren(t, i);
        }
    // A node whose native control draws its whole subtree itself (a scroll container, a list, the
    // self-painting controls): drawOne returns at it without walking the children, so the clip test
    // must too.
    bool paintsOwnSubtree(W32Tree* t, i32 i)
        {
        if (t.nodes[i].ctrl == (pointer)0)
            {
            return false;
            }
        i32 k = t.nodes[i].kind;
        return k == (i32)UXKindScroll || k == (i32)UXKindTable || k == (i32)UXKindSlider || k == (i32)UXKindPopup || k == (i32)UXKindStepper || k == (i32)UXKindProgress || k == (i32)UXKindSegmented || k == (i32)UXKindToolbar || k == (i32)UXKindTextView;
        }
    void drawChildren(W32Tree* t, i32 i)
        {
        // A clipping view (setClipsOf) keeps its whole subtree inside its frame, as on the other platforms.
        i32 saved = t.nodes[i].clips != (i32)0 ? self.clipToNode(t, i) : (i32)0;
        i32 c = t.nodes[i].head;
        while (c >= (i32)0)
            {
            self.drawOne(t, (i32)c);
            c = t.nodes[c].next;
            }
        self.unclip(saved);
        }
    // Narrow the paint in flight to node i's frame; the saved state for unclip (0: nothing to undo).
    i32 clipToNode(W32Tree* t, i32 i)
        {
        if (gW32SaveDC == (pointer)0)
            {
            pointer gdi = LoadLibraryA("gdi32.dll");
            if (gdi != (pointer)0)
                {
                gW32SaveDC = GetProcAddress(gdi, (u8*)"SaveDC");
                gW32RestoreDC = GetProcAddress(gdi, (u8*)"RestoreDC");
                gW32IntersectClip = GetProcAddress(gdi, (u8*)"IntersectClipRect");
                }
            }
        if (gW32SaveDC == (pointer)0 || gW32RestoreDC == (pointer)0 || gW32IntersectClip == (pointer)0 || gW32CurHdc == (pointer)0)
            {
            return (i32)0;
            }
        i32 vx = (i32)0;
        i32 vy = (i32)0;
        i32 vw = (i32)0;
        i32 vh = (i32)0;
        self.structAbsFrame((pointer)t, i, &vx, &vy, &vw, &vh);
        vx = vx - gW32DrawOX;
        vy = vy - gW32DrawOY;
        W32SaveDCFn* sd = (W32SaveDCFn*)gW32SaveDC;
        i32 saved = sd(gW32CurHdc);
        W32IntersectClipFn* ic = (W32IntersectClipFn*)gW32IntersectClip;
        ic(gW32CurHdc, vx, vy, vx + vw, vy + vh);
        return saved;
        }
    void unclip(i32 saved)
        {
        if (saved != (i32)0)
            {
            W32RestoreDCFn* rd = (W32RestoreDCFn*)gW32RestoreDC;
            rd(gW32CurHdc, saved);
            }
        }
    void treeDraw(pointer tree, i32 start, i32 clx, i32 cly, i32 clw, i32 clh)
        {
        gW32DrawTree = (W32Tree*)tree;
        gW32ClipOn = clw > (i32)0 && clh > (i32)0 ? (i32)1 : (i32)0;
        gW32ClipX0 = clx;
        gW32ClipY0 = cly;
        gW32ClipX1 = clx + clw;
        gW32ClipY1 = cly + clh;
        self.drawOne((W32Tree*)tree, start);
        gW32ClipOn = (i32)0;
        }
    // the view is clipped to its frame by this driver's own tree walk
    void endViewDraw(void)
        {
        }
    // ---- offscreen drawing: UXView.renderAt ----
    // GDI has no alpha channel: the bitmap starts white and comes back opaque, as the window's would.
    bool offscreenBegin(i32 w, i32 h)
        {
        if (w <= (i32)0 || h <= (i32)0 || gW32OffDC != (pointer)0)
            {
            return false;
            }
        if (gGdiPixTried == (i32)0)
            {
            gGdiPixTried = (i32)1;
            pointer gdi = LoadLibraryA("gdi32.dll");
            if (gdi != (pointer)0)
                {
                gGdiCreateDIBSection = GetProcAddress(gdi, (u8*)"CreateDIBSection");
                gGdiAlphaBlend = GetProcAddress(gdi, (u8*)"GdiAlphaBlend");
                }
            }
        if (gGdiCreateDIBSection == (pointer)0)
            {
            return false;
            }
        pointer dc = CreateCompatibleDC((pointer)0);
        if (dc == (pointer)0)
            {
            return false;
            }
        GdiBmiHeader bmi;
        bmi.biSize = (u32)40;
        bmi.biWidth = w;
        bmi.biHeight = (i32)0 - h; // top-down
        bmi.biPlanes = (u16)1;
        bmi.biBitCount = (u16)32;
        bmi.biCompression = (u32)0;
        bmi.biSizeImage = (u32)0;
        bmi.biXPelsPerMeter = (i32)0;
        bmi.biYPelsPerMeter = (i32)0;
        bmi.biClrUsed = (u32)0;
        bmi.biClrImportant = (u32)0;
        pointer bits = (pointer)0;
        GdiCreateDIBSectionFn* mk = (GdiCreateDIBSectionFn*)gGdiCreateDIBSection;
        pointer bmp = mk(dc, (pointer)&bmi, (u32)0, &bits, (pointer)0, (u32)0);
        if (bmp == (pointer)0 || bits == (pointer)0)
            {
            DeleteDC(dc);
            return false;
            }
        gW32OffBits = (u32*)bits;
        for (i32 i = (i32)0; i < w * h; i = i + (i32)1)
            {
            gW32OffBits[i] = (u32)$00FFFFFF;
            }
        gW32OffOld = SelectObject(dc, bmp);
        gW32OffDC = dc;
        gW32OffBmp = bmp;
        gW32OffW = w;
        gW32OffH = h;
        if (gW32OffGfx == (UXGdiGraphics*)0)
            {
            gW32OffGfx = new UXGdiGraphics();
            }
        return true;
        }
    UXGraphics* offscreenBind(i32 x, i32 y, i32 w, i32 h, i32 cx, i32 cy, i32 cw, i32 ch)
        {
        if (gW32OffDC == (pointer)0)
            {
            return (UXGraphics*)0;
            }
        pointer rgn = CreateRectRgn(cx, cy, cx + cw, cy + ch);
        SelectClipRgn(gW32OffDC, rgn);
        DeleteObject(rgn);
        gW32OffGfx.bind(gW32OffDC, UXGeom.make((i32)x, (i32)y, (i32)w, (i32)h));
        return gW32OffGfx;
        }
    bool offscreenEnd(u32* out)
        {
        if (gW32OffDC == (pointer)0)
            {
            return false;
            }
        GdiFlush();
        for (i32 i = (i32)0; i < gW32OffW * gW32OffH; i = i + (i32)1)
            {
            out[i] = (u32)$FF000000 | (gW32OffBits[i] & (u32)$00FFFFFF); // BGRA in memory: 0x00RRGGBB words
            }
        SelectObject(gW32OffDC, gW32OffOld);
        DeleteObject(gW32OffBmp);
        DeleteDC(gW32OffDC);
        gW32OffDC = (pointer)0;
        gW32OffBmp = (pointer)0;
        gW32OffBits = (u32*)0;
        return true;
        }
    UXGraphics* beginViewDraw(i32 ax, i32 ay, i32 aw, i32 ah)
        {
        gW32Gfx.bind(gW32CurHdc, UXGeom.make((i32)(ax - gW32DrawOX), (i32)(ay - gW32DrawOY), (i32)aw, (i32)ah));
        return gW32Gfx;
        }
    // The clip treeDraw was handed, back in absolute coordinates (UXViewDriver.drawClip).
    bool drawClip(i32* x, i32* y, i32* w, i32* h)
        {
        if (gW32ClipOn == (i32)0)
            {
            return false;
            }
        x[(i32)0] = gW32ClipX0 + gW32DrawOX;
        y[(i32)0] = gW32ClipY0 + gW32DrawOY;
        w[(i32)0] = gW32ClipX1 - gW32ClipX0;
        h[(i32)0] = gW32ClipY1 - gW32ClipY0;
        return true;
        }
    void setDrawOffset(i32 x, i32 y)
        {
        gW32DrawOX = x;
        gW32DrawOY = y;
        }
    // a WS_VSCROLL child owns the offset
    bool scrollsNatively(void)
        {
        return true;
        }

    // ---- text editing --------------------------------------------------------
    // GEM hands this to objc_edit; here the driver is the edit engine.  Small on purpose:
    // insert a printable char, Backspace, and carry the caret in/out — the field's whole job.
    pointer fieldEditorNew(u8* buf, i32 cap)
        {
        W32Field* f = (W32Field*)malloc((u32)sizeof(W32Field));
        f.buf = buf;
        f.cap = cap;
        f.valid = (u8*)0;
        f.field = (pointer)0;
        f.place = (u8*)0;
        f.secure = (i32)0;
        f.sensitive = (i32)0;
        f.ctl = (pointer)0;
        return (pointer)f;
        }
    void fieldEditorSetValid(pointer ed, u8* valid)
        {
        ((W32Field*)ed).valid = valid;
        }
    void fieldEditorSetPlaceholder(pointer ed, u8* s)
        {
        W32Field* f = (W32Field*)ed;
        f.place = s;
        // a field already made takes the new cue banner at once (EM_SETCUEBANNER; "" clears it)
        if (f.ctl != (pointer)0)
            {
            u16 wbuf[256];
            wbuf[0] = (u16)0;
            if (s != (u8*)0)
                {
                MultiByteToWideChar((u32)CP_UTF8, (u32)0, (pointer)s, (i32)-1, (pointer)&wbuf[0], (i32)256);
                }
            SendMessageA(f.ctl, (u32)EM_SETCUEBANNER, (pointer)1, (pointer)&wbuf[0]);
            }
        }
    void fieldEditorSetSecure(pointer ed, i32 on)
        {
        ((W32Field*)ed).secure = on;
        }
    // Sensitive text: the password input scope (no touch-keyboard prediction or learning; the text stays
    // shown, that is ES_PASSWORD's job, not the scope's) and no undo (an EDIT keeps one level: emptied on
    // every change; the text view's RichEdit has none, its undo being the toolkit's).  Windows attaches
    // no spell checker to these controls unless asked.
    // The selection of a field's EDIT in code points: the EDIT counts UTF-16 units, so positions go
    // through its own wide text (a surrogate pair is one code point).
    static i32 w32FieldCp(pointer hwnd, i32 unit, bool toCp)
        {
        i32 n = GetWindowTextLengthW(hwnd);
        u16* w = (u16*)malloc((u32)(n + (i32)1) * (u32)2);
        n = GetWindowTextW(hwnd, (pointer)w, n + (i32)1);
        i32 r = (i32)0;
        if (toCp)
            {
            for (i32 i = (i32)0; i < unit && i < n; i = i + (i32)1)
                {
                if (w[i] < (u16)$DC00 || w[i] >= (u16)$E000)
                    {
                    r = r + (i32)1; // a low surrogate ends a character already counted
                    }
                }
            }
        else
            {
            i32 cp = (i32)0;
            i32 i = (i32)0;
            while (i < n && cp < unit)
                {
                i = i + ((w[i] >= (u16)$D800 && w[i] < (u16)$DC00) ? (i32)2 : (i32)1);
                cp = cp + (i32)1;
                }
            r = i > n ? n : i;
            }
        free((pointer)w);
        return r;
        }
    i32 fieldGetSelection(pointer ed, i32 handle, i32 node, i32* start, i32* length)
        {
        W32Field* f = (W32Field*)ed;
        if (f == (W32Field*)0 || f.ctl == (pointer)0)
            {
            return (i32)0;
            }
        u32 a = (u32)0;
        u32 b = (u32)0;
        SendMessageW(f.ctl, (u32)$00B0, (pointer)&a, (pointer)&b); // EM_GETSEL
        i32 s0 = UXWin32Driver.w32FieldCp(f.ctl, (i32)a, true);
        *start = s0;
        *length = UXWin32Driver.w32FieldCp(f.ctl, (i32)b, true) - s0;
        return (i32)1;
        }
    i32 fieldSetSelection(pointer ed, i32 handle, i32 node, i32 start, i32 length)
        {
        W32Field* f = (W32Field*)ed;
        if (f == (W32Field*)0 || f.ctl == (pointer)0)
            {
            return (i32)0;
            }
        i32 a = UXWin32Driver.w32FieldCp(f.ctl, start, false);
        i32 b = UXWin32Driver.w32FieldCp(f.ctl, start + length, false);
        SendMessageW(f.ctl, (u32)$00B1, (pointer)(i64)a, (pointer)(i64)b); // EM_SETSEL
        return (i32)1;
        }
    // The app's text into the EDIT now (UXTextField.setText): WM_SETTEXT, its EN_CHANGE muted.
    i32 fieldSetText(pointer ed, i32 handle, i32 node, u8* text)
        {
        W32Field* f = (W32Field*)ed;
        if (f == (W32Field*)0 || f.ctl == (pointer)0)
            {
            return (i32)0;
            }
        u8 cur[256];
        w32GetText(f.ctl, (u8*)&cur[0], (i32)256);
        if (self.strdiff(&cur[0], text) == (i32)0)
            {
            return (i32)2;
            }
        gW32FieldQuiet = gW32FieldQuiet + (i32)1;
        w32SetText(f.ctl, text);
        gW32FieldQuiet = gW32FieldQuiet - (i32)1;
        return (i32)1;
        }
    // EM_REPLACESEL, undoable: the EDIT sends one EN_CHANGE, which syncs the buffer and fires onChange
    i32 fieldReplaceSelection(pointer ed, i32 handle, i32 node, u8* text)
        {
        W32Field* f = (W32Field*)ed;
        if (f == (W32Field*)0 || f.ctl == (pointer)0)
            {
            return (i32)0;
            }
        w32Send(f.ctl, (u32)$00C2, (pointer)1, text); // EM_REPLACESEL, can undo
        return (i32)1;
        }
    void fieldEditorSetSensitive(pointer ed, i32 on)
        {
        W32Field* f = (W32Field*)ed;
        f.sensitive = on;
        if (f.ctl != (pointer)0)
            {
            w32SetSensitive(f.ctl, on);
            }
        }
    void textViewSetSpelling(i32 handle, i32 node, i32 flags)
        {
        W32TextView* r = W32TextView.at(handle, node);
        if (r != (W32TextView*)0)
            {
            r.setSpelling(flags);
            }
        }
    i32 textViewSpelling(i32 handle, i32 node)
        {
        W32TextView* r = W32TextView.at(handle, node);
        return r != (W32TextView*)0 ? r.spelling() : (i32)-1;
        }
    // Windows checks spelling with its own dictionaries, on the device.
    i32 spellCheckerIsLocal(void)
        {
        return (i32)1;
        }
    void textViewSetSensitive(i32 handle, i32 node, i32 on)
        {
        W32TextView* r = W32TextView.at(handle, node);
        if (r != (W32TextView*)0)
            {
            w32SetSensitive(r.hwnd, on);
            }
        }
    void fieldEditorFree(pointer ed)
        {
        if (ed != (pointer)0)
            {
            free(ed);
            }
        }

    // A validation code (the char at the caret's position in the validation string) vs a typed
    // char: '9' digit, 'A' upper+space, 'a' letters, 'X'/unknown anything.  Same alphabet GEM's
    // edit engine enforces (UXTextField.setValidation).
    bool validOk(u8 code, i32 ch)
        {
        // '9'
        if (code == (u8)57)
            {
            return ch >= (i32)48 && ch <= (i32)57;
            }
        // 'A'
        if (code == (u8)65)
            {
            return (ch >= (i32)65 && ch <= (i32)90) || ch == (i32)32;
            }
        // 'a'
        if (code == (u8)97)
            {
            return (ch >= (i32)97 && ch <= (i32)122) || (ch >= (i32)65 && ch <= (i32)90);
            }
        return true; // 'X' / anything
        }

    i32 editText(pointer tree, i32 obj, i32 key, i32* caret, i32 mode)
        {
        W32Field* f = (W32Field*)((W32Tree*)tree).nodes[obj].spec;
        if (f == (W32Field*)0)
            {
            return (i32)0;
            }
        u8* b = f.buf;
        i32 len = (i32)0;
        while (b[len] != (u8)0)
            {
            len = len + (i32)1;
            }
        i32 c = caret[0];
        if (c < (i32)0)
            {
            c = (i32)0;
            }
        if (c > len)
            {
            c = len;
            }

        if (mode == (i32)UXEditBegin || mode == (i32)UXEditEnd)
            {
            caret[0] = len;
            return (i32)1;
            }

        i32 ch = key & (i32)$FF; // the ASCII byte (see UXEvent)
        // Backspace
        if (ch == (i32)8)
            {
            if (c == (i32)0)
                {
                return (i32)1;
                }
            for (i32 i = c - (i32)1; i < len; i = i + (i32)1)
                {
                b[i] = b[i + (i32)1];
                }
            caret[0] = c - (i32)1;
            return (i32)1;
            }
        // a printable char, inserted at the caret
        if (ch >= (i32)32 && ch < (i32)127)
            {
            // full: consume, don't overflow
            if (len >= f.cap - (i32)1)
                {
                return (i32)1;
                }
            // per-position validation, if set
            if (f.valid != (u8*)0)
                {
                i32 vn = (i32)0;
                while (f.valid[vn] != (u8)0)
                    {
                    vn = vn + (i32)1;
                    }
                // reject: consume, no insert
                if (c < vn && !self.validOk(f.valid[c], ch))
                    {
                    return (i32)1;
                    }
                }
            for (i32 i = len; i > c; i = i - (i32)1)
                {
                b[i] = b[i - (i32)1];
                }
            b[c] = (u8)ch;
            b[len + (i32)1] = (u8)0;
            caret[0] = c + (i32)1;
            return (i32)1;
            }
        return (i32)0; // Tab/Return/etc. -> climb the chain
        }

    // ---- menus ---------------------------------------------------------------
    // The neutral model is app-level (one UXMenuBar); Win32 has no screen bar, so the driver
    // realizes it as a per-window HMENU on EVERY window (windowCreate attaches it too, so a
    // window opened after the menu still gets it).  A menu item fires WM_COMMAND(id); the id
    // encodes (title, item) ordinals directly, so menuItemOrd is the identity and the neutral
    // UXMenuBar.handleSelection routes it with no GEM-shaped remapping.
    i32 menuId(i32 titleOrd, i32 itemOrd)
        {
        return titleOrd * (i32)256 + itemOrd + (i32)1;
        }

    // True: a submenu is a popup HMENU of its own (MF_POPUP).
    bool menuSubmenus(void)
        {
        return true;
        }
    pointer menuBuild(pointer defs, i32 n, i32 screenW)
        {
        UXMenuDef* d = (UXMenuDef*)defs;
        pointer bar = CreateMenu();
        pointer open[16];   // the menu being filled at each depth
        u8* openTitle[16];  // a submenu's title and flags, for its MF_POPUP item when it ends
        u32 openFlags[16];
        i32 openId[16];
        for (i32 k = (i32)0; k < (i32)4096; k = k + (i32)1)
            {
            gW32SubHolder[k] = (pointer)0; // a bar built again: none of the last one's places
            }
        gW32AccelN = (i32)0; // and its shortcuts afresh
        for (i32 t = (i32)0; t < n; t = t + (i32)1)
            {
            i32 depth = (i32)0;
            open[0] = CreatePopupMenu();
            pointer top = open[0];
            u8** items = d[t].items;
            for (i32 j = (i32)0; j < d[t].nitems; j = j + (i32)1)
                {
                u8* s = items[j];
                pointer sub = open[depth];
                // \x04: a submenu ends: its popup item goes into the menu that holds it
                if (s[0] == (u8)4)
                    {
                    if (depth > (i32)0)
                        {
                        pointer holder = open[depth - (i32)1];
                        i32 id = openId[depth];
                        if (id >= (i32)0 && id < (i32)4096)
                            {
                            gW32SubHolder[id] = holder;
                            gW32SubPos[id] = GetMenuItemCount(holder);
                            }
                        w32AppendMenu(holder, (u32)MF_POPUP | openFlags[depth], sub, openTitle[depth]);
                        depth = depth - (i32)1;
                        }
                    continue;
                    }
                // \x03: a submenu's item, its entries following until the \x04
                if (s[0] == (u8)3 && depth < (i32)15)
                    {
                    u8* st = &s[1];
                    depth = depth + (i32)1;
                    open[depth] = CreatePopupMenu();
                    openFlags[depth] = st[0] == (u8)2 ? (u32)MF_GRAYED : (u32)0;
                    openTitle[depth] = UXMenuKey.title(st[0] == (u8)1 || st[0] == (u8)2 ? &st[1] : st);
                    openId[depth] = self.menuId(t, j);
                    continue;
                    }
                // "-" : a separator
                if (s[0] == (u8)45 && s[1] == (u8)0)
                    {
                    AppendMenuA(sub, (u32)MF_SEPARATOR, (pointer)0, (pointer)0);
                    }
                else
                    {
                    u32 flags = (u32)MF_STRING;
                    u8* text = s;
                    // pre-ticked
                    if (s[0] == (u8)1)
                        {
                        flags = flags | (u32)MF_CHECKED;
                        text = &s[1];
                        }
                    // disabled
                    else if (s[0] == (u8)2)
                        {
                        flags = flags | (u32)MF_GRAYED;
                        text = &s[1];
                        }
                    // a shortcut is spelled out after a tab, which Windows right-aligns
                    w32AppendMenu(sub, flags, (pointer)self.menuId(t, j), UXMenuKey.labelledMods(text, (u8*)"\t", (u8*)"Ctrl+", (u8*)"Alt+", (u8*)"Shift+"));
                    self.accelAdd(text, self.menuId(t, j));
                    }
                }
            w32AppendMenu(bar, (u32)MF_POPUP, top, (u8*)d[t].title);
            }
        if (gW32Accel != (pointer)0)
            {
            DestroyAcceleratorTable(gW32Accel);
            gW32Accel = (pointer)0;
            }
        if (gW32AccelN > (i32)0)
            {
            gW32Accel = CreateAcceleratorTableA((pointer)&gW32AccelBuf[(i32)0], gW32AccelN);
            }
        return bar;
        }
    // A changed shortcut, in place: the item's entry in the accelerator table replaced (the table made
    // again) and its label written again, its check and greying kept.
    // A shortcut being recorded: the accelerator table is left out, so the chord reaches the window as a
    // key press (the editor's) instead of choosing a menu item.
    void menuSuspendShortcuts(i32 on)
        {
        gW32MenuSuspended = on != (i32)0;
        }
    void menuSetShortcut(pointer menu, i32 titleOrd, i32 itemOrd, u8* encoded)
        {
        i32 id = self.menuId(titleOrd, itemOrd);
        u8* text = encoded[0] == (u8)1 || encoded[0] == (u8)2 ? &encoded[1] : encoded;
        // the entries for this command out, then its new one in
        i32 kept = (i32)0;
        for (i32 i = (i32)0; i < gW32AccelN; i = i + (i32)1)
            {
            i32 o = i * (i32)6;
            i32 cmd = (i32)gW32AccelBuf[o + (i32)4] | ((i32)gW32AccelBuf[o + (i32)5] << (i32)8);
            if (cmd != id)
                {
                i32 d = kept * (i32)6;
                for (i32 b = (i32)0; b < (i32)6; b = b + (i32)1)
                    {
                    gW32AccelBuf[d + b] = gW32AccelBuf[o + b];
                    }
                kept = kept + (i32)1;
                }
            }
        gW32AccelN = kept;
        self.accelAdd(text, id);
        if (gW32Accel != (pointer)0)
            {
            DestroyAcceleratorTable(gW32Accel);
            gW32Accel = (pointer)0;
            }
        if (gW32AccelN > (i32)0)
            {
            gW32Accel = CreateAcceleratorTableA((pointer)&gW32AccelBuf[(i32)0], gW32AccelN);
            }
        // the label: the title and the shortcut spelled out after a tab
        u32 st = GetMenuState(menu, (u32)id, (u32)MF_BYCOMMAND);
        if (st == (u32)$FFFFFFFF)
            {
            return;
            }
        u32 keep = st & ((u32)MF_CHECKED | (u32)MF_GRAYED);
        u16 b[256];
        i32 n = (i32)0;
        u16* w = w32Wide(UXMenuKey.labelledMods(text, (u8*)"\t", (u8*)"Ctrl+", (u8*)"Alt+", (u8*)"Shift+"), (i32)-1, &b[0], (i32)256, &n);
        ModifyMenuW(menu, (u32)id, (u32)MF_BYCOMMAND | (u32)MF_STRING | keep, (pointer)id, (pointer)w);
        w32WideDone(w, &b[0]);
        for (i32 i = (i32)1; i < gW32NextHandle; i = i + (i32)1)
            {
            if (gW32Hwnds[i] != (pointer)0 && gW32Menu == menu)
                {
                DrawMenuBar(gW32Hwnds[i]);
                }
            }
        }
    // An item's shortcut into the accelerator table being gathered: its virtual key and Control, Alt
    // and Shift as off Apple's platforms (UXMenuKey), firing command `id`.  None for an item without one.
    void accelAdd(u8* text, i32 id)
        {
        u8 k = UXMenuKey.keyFor(text, false);
        i32 vk = UXWin32Driver.accelVk(k);
        if (k == (u8)0 || vk == (i32)0 || gW32AccelN >= (i32)256)
            {
            return;
            }
        i32 m = UXMenuKey.modsFor(text, false);
        i32 fv = (i32)1; // FVIRTKEY
        if ((m & (i32)UX_MOD_SHIFT) != (i32)0)
            {
            fv = fv | (i32)4; // FSHIFT
            }
        if ((m & (i32)UX_MOD_CTRL) != (i32)0)
            {
            fv = fv | (i32)8; // FCONTROL
            }
        if ((m & (i32)UX_MOD_ALT) != (i32)0)
            {
            fv = fv | (i32)16; // FALT
            }
        i32 o = gW32AccelN * (i32)6;
        gW32AccelBuf[o] = (u8)fv;
        gW32AccelBuf[o + (i32)1] = (u8)0;
        gW32AccelBuf[o + (i32)2] = (u8)(vk & (i32)$FF);
        gW32AccelBuf[o + (i32)3] = (u8)(vk >> (i32)8);
        gW32AccelBuf[o + (i32)4] = (u8)(id & (i32)$FF);
        gW32AccelBuf[o + (i32)5] = (u8)((id >> (i32)8) & (i32)$FF);
        gW32AccelN = gW32AccelN + (i32)1;
        }
    // a shortcut's key byte (UXMenuKey) as a virtual-key code (US layout for the marks); 0 for none
    static i32 accelVk(u8 k)
        {
        if ((k >= (u8)'A' && k <= (u8)'Z') || (k >= (u8)'0' && k <= (u8)'9'))
            {
            return (i32)k;
            }
        if (k >= (u8)UX_MK_F1 && k < (u8)((i32)UX_MK_F1 + (i32)12))
            {
            return (i32)$70 + (i32)k - (i32)UX_MK_F1;
            }
        if (k == (u8)UX_MK_BACKSPACE) { return (i32)$08; }
        if (k == (u8)UX_MK_TAB) { return (i32)$09; }
        if (k == (u8)UX_MK_RETURN) { return (i32)$0D; }
        if (k == (u8)UX_MK_ESCAPE) { return (i32)$1B; }
        if (k == (u8)UX_MK_SPACE) { return (i32)$20; }
        if (k == (u8)UX_MK_DELETE) { return (i32)$2E; }
        if (k == (u8)UX_MK_LEFT) { return (i32)$25; }
        if (k == (u8)UX_MK_UP) { return (i32)$26; }
        if (k == (u8)UX_MK_RIGHT) { return (i32)$27; }
        if (k == (u8)UX_MK_DOWN) { return (i32)$28; }
        if (k == (u8)UX_MK_HOME) { return (i32)$24; }
        if (k == (u8)UX_MK_END) { return (i32)$23; }
        if (k == (u8)UX_MK_PAGEUP) { return (i32)$21; }
        if (k == (u8)UX_MK_PAGEDOWN) { return (i32)$22; }
        if (k == (u8)'[') { return (i32)$DB; }
        if (k == (u8)']') { return (i32)$DD; }
        if (k == (u8)'\\') { return (i32)$DC; }
        if (k == (u8)';') { return (i32)$BA; }
        if (k == (u8)'=') { return (i32)$BB; }
        if (k == (u8)',') { return (i32)$BC; }
        if (k == (u8)'-') { return (i32)$BD; }
        if (k == (u8)'.') { return (i32)$BE; }
        if (k == (u8)'/') { return (i32)$BF; }
        if (k == (u8)'`') { return (i32)$C0; }
        if (k == (u8)'\'') { return (i32)$DE; }
        return (i32)0;
        }
    void menuShow(pointer menu, i32 show)
        {
        gW32Menu = show != (i32)0 ? menu : (pointer)0;
        // attach to every live window
        for (i32 i = (i32)1; i < gW32NextHandle; i = i + (i32)1)
            {
            if (gW32Hwnds[i] != (pointer)0)
                {
                SetMenu(gW32Hwnds[i], gW32Menu);
                DrawMenuBar(gW32Hwnds[i]);
                }
            }
        }
    // ids ARE ordinals
    i32 menuItemOrd(pointer menu, i32 titleOrd, i32 itemObj)
        {
        return itemObj;
        }
    void menuCheck(pointer menu, i32 titleOrd, i32 itemOrd, i32 on)
        {
        CheckMenuItem(menu, (u32)self.menuId(titleOrd, itemOrd),
                      (u32)MF_BYCOMMAND | (on != (i32)0 ? (u32)MF_CHECKED : (u32)MF_UNCHECKED));
        }
    void menuEnable(pointer menu, i32 titleOrd, i32 itemOrd, i32 on)
        {
        i32 id = self.menuId(titleOrd, itemOrd);
        u32 st = on != (i32)0 ? (u32)MF_ENABLED : (u32)MF_GRAYED;
        // a submenu's own item: by its place (MF_BYCOMMAND reaches only items with ids, in any submenu)
        if (id >= (i32)0 && id < (i32)4096 && gW32SubHolder[id] != (pointer)0)
            {
            EnableMenuItem(gW32SubHolder[id], (u32)gW32SubPos[id], (u32)MF_BYPOSITION | st);
            return;
            }
        EnableMenuItem(menu, (u32)id, (u32)MF_BYCOMMAND | st);
        }

    // ---- events (message pump) -----------------------------------------------
    // Is this HWND one of our top-level windows (its own canvas), rather than a native child control?
    i32 isUXWindow(pointer hwnd)
        {
        return self.handleOf(hwnd) != (i32)0 ? (i32)1 : (i32)0;
        }
    // Does this HWND's window class name the standard single-line edit control?  The class is
    // spelled "Edit", not "EDIT": the API that REGISTERS it (CreateWindowExA) takes the name
    // case-insensitively, which is how comparing GetClassNameA's answer against "EDIT" looks right
    // and matches nothing.  Fold the four letters to upper case first.
    i32 isEditClass(pointer hwnd)
        {
        u8 cn[16];
        if (GetClassNameA(hwnd, (pointer)&cn[0], (i32)16) <= (i32)0)
            {
            return (i32)0;
            }
        if (cn[0] == (u8)'e') { cn[0] = (u8)'E'; }
        if (cn[1] == (u8)'d') { cn[1] = (u8)'D'; }
        if (cn[2] == (u8)'i') { cn[2] = (u8)'I'; }
        if (cn[3] == (u8)'t') { cn[3] = (u8)'T'; }
        return (cn[0] == (u8)'E' && cn[1] == (u8)'D' && cn[2] == (u8)'I' && cn[3] == (u8)'T' && cn[4] == (u8)0)
                   ? (i32)1
                   : (i32)0;
        }
    // Is the focused control a native text control (an EDIT, or a RichEdit text view)?
    pointer editFocus(void)
        {
        pointer f = GetFocus();
        if (f == (pointer)0)
            {
            return (pointer)0;
            }
        if (self.isEditClass(f) != (i32)0)
            {
            return f;
            }
        u8 cn[16];
        if (GetClassNameA(f, (pointer)&cn[0], (i32)16) > (i32)0 && (cn[0] == (u8)'R' || cn[0] == (u8)'r') && (cn[1] == (u8)'I' || cn[1] == (u8)'i')
            && (cn[2] == (u8)'C' || cn[2] == (u8)'c') && (cn[3] == (u8)'H' || cn[3] == (u8)'h'))
            {
            return f;
            }
        return (pointer)0;
        }
    // An Edit role carried out by the focused native text control, for a menu item nothing in the
    // toolkit took (the control's own copy, cut, paste, select all, delete, undo and redo).
    i32 editRoleNative(u8* role)
        {
        pointer f = self.editFocus();
        if (f == (pointer)0)
            {
            return (i32)0;
            }
        u32 msg = (u32)0;
        pointer wp = (pointer)0;
        pointer lp = (pointer)0;
        if (UXIcon.same(role, (u8*)"copy")) { msg = (u32)$0301; }
        else if (UXIcon.same(role, (u8*)"cut")) { msg = (u32)$0300; }
        else if (UXIcon.same(role, (u8*)"paste")) { msg = (u32)$0302; }
        else if (UXIcon.same(role, (u8*)"delete")) { msg = (u32)$0303; }
        else if (UXIcon.same(role, (u8*)"undo")) { msg = (u32)$0304; }
        else if (UXIcon.same(role, (u8*)"redo")) { msg = (u32)$0454; } // EM_REDO (a RichEdit; an EDIT ignores it)
        else if (UXIcon.same(role, (u8*)"selectAll")) { msg = (u32)$00B1; lp = (pointer)(i64)-1; } // EM_SETSEL 0, -1
        if (msg == (u32)0)
            {
            return (i32)0;
            }
        SendMessageA(f, msg, wp, lp);
        return (i32)1;
        }
    // Whether the focused native text control would take an Edit role: any, while one has the focus.
    i32 editRoleNativeValid(u8* role)
        {
        return self.editFocus() != (pointer)0 ? (i32)1 : (i32)0;
        }
    i32 handleOf(pointer hwnd)
        {
        for (i32 i = (i32)1; i < gW32NextHandle; i = i + (i32)1)
            {
            if (gW32Hwnds[i] == hwnd)
                {
                return i;
                }
            }
        return (i32)0;
        }
    void nextEvent(i32 timeoutMs, UXEvent* ev)
        {
        ev.init(); // every field fresh: the run loop hands the same event back each turn
        MSG msg;
        // With a frame clock the wait must END on its own: wait for input OR the deadline, and
        // return an empty turn when the deadline beats it.  GetMessageA (below) blocks until there
        // IS a message, which would keep the app's turn from ever arriving.  A zero timeout keeps
        // the old block-until-there-is-one behaviour, so nothing changes for a client without a
        // clock.
        if (timeoutMs > (i32)0)
            {
            if (MsgWaitForMultipleObjects((u32)0, (pointer)0, (i32)0, (u32)timeoutMs, (u32)QS_ALLINPUT) == (u32)WAIT_TIMEOUT)
                {
                return; // empty turn: the clock fired, no input
                }
            if (PeekMessageA((pointer)&msg, (pointer)0, (u32)0, (u32)0, (u32)PM_REMOVE) == (i32)0)
                {
                return; // a message was consumed by another thread's pump; turn is empty
                }
            }
        else
            {
            if (GetMessageA((pointer)&msg, (pointer)0, (u32)0, (u32)0) <= (i32)0)
                {
                ev.kind = (u8)UXEventClose;
                return; // WM_QUIT -> stop the loop
                }
            }
        // A menu shortcut, before anything else sees the key (a native field included, as Windows'
        // own menus do): the accelerator table sends the item's WM_COMMAND, which the proc queues.
        if (gW32Accel != (pointer)0 && !gW32MenuSuspended && (msg.message == (u32)WM_KEYDOWN || msg.message == (u32)$0104)) // WM_SYSKEYDOWN
            {
            pointer root = GetAncestor(msg.hwnd, (u32)2);
            gW32AccelCmd = (i32)0;
            // a screensaver cover window takes every key itself (UXScreenSaver): no shortcut is translated
            i32 rootH = root != (pointer)0 ? self.handleOf(root) : (i32)0;
            if (root != (pointer)0 && rootH != (i32)0 && (rootH <= (i32)0 || rootH >= (i32)64 || !gW32Cover[rootH]) &&
                TranslateAcceleratorA(root, gW32Accel, (pointer)&msg) != (i32)0)
                {
                i32 idx = gW32AccelCmd - (i32)1;
                gW32AccelCmd = (i32)0;
                if (idx >= (i32)0)
                    {
                    ev.kind = (u8)UXEventMenuSelect;
                    ev.a = (idx / (i32)256) + (i32)2; // as a queued menu pick (below)
                    ev.b = idx % (i32)256;
                    }
                return;
                }
            }
        // A click or keystroke aimed at a native CHILD control belongs to the OS: it must be
        // dispatched so the button fires (-> WM_COMMAND) and the EDIT focuses + edits.  ONLY the
        // window's own canvas (custom-drawn views: the backdrop, the table) is neutral hit-tested.
        i32 onWindow = self.isUXWindow(msg.hwnd);
        // A shortcut being recorded (menuSuspendShortcuts): every chord is the toolkit's key, as it is
        // pressed, Control-Alt with a letter (which types no character) and the function keys included,
        // and nothing is translated into characters after it.  A modifier key alone is not a chord.
        if (gW32MenuSuspended && onWindow != (i32)0 && (msg.message == (u32)WM_KEYDOWN || msg.message == (u32)$0104) &&
            !w32ModifierKey((u32)msg.wParam))
            {
            ev.kind = (u8)UXEventKeyDown;
            ev.key = w32ChordKey((u32)msg.wParam);
            ev.handle = self.handleOf(msg.hwnd);
            gUXModifiers = w32Mods();
            ev.modifiers = gUXModifiers;
            return;
            }
        if (msg.message == (u32)WM_LBUTTONDOWN && onWindow != (i32)0)
            {
            u32 lpw = (u32)msg.lParam;
            // lParam is CLIENT coords — window-local, so they can't identify which window was clicked.
            // Tag the event with the clicked window's handle so dispatch routes to the right tree.
            ev.kind = (u8)UXEventMouseDown;
            ev.x = (i16)lpw;
            ev.y = (i16)(lpw >> (u32)16);
            ev.handle = self.handleOf(msg.hwnd);
            ev.buttons = (u16)UX_BUTTON_LEFT;
            gUXModifiers = w32Mods();
            ev.modifiers = gUXModifiers;
            return;
            }
        // the middle button
        if (msg.message == (u32)$0207 && onWindow != (i32)0) // WM_MBUTTONDOWN
            {
            u32 lpw = (u32)msg.lParam;
            ev.kind = (u8)UXEventOtherMouseDown;
            ev.x = (i16)lpw;
            ev.y = (i16)(lpw >> (u32)16);
            ev.handle = self.handleOf(msg.hwnd);
            ev.buttons = (u16)UX_BUTTON_MIDDLE;
            gUXModifiers = w32Mods();
            ev.modifiers = gUXModifiers;
            return;
            }
        // the keys that type no character (the arrows, Home, End, the page keys, Delete), which
        // never become WM_CHAR, and every key's release
        // Control-Tab, which types no character: the toolkit's Tab with Control held (a document's way
        // out of a part); plain and Shift-Tab come as WM_CHAR
        if (msg.message == (u32)WM_KEYDOWN && onWindow != (i32)0 && (u32)msg.wParam == (u32)$09 && (i32)GetKeyState((i32)$11) < (i32)0)
            {
            ev.kind = (u8)UXEventKeyDown;
            ev.key = (u16)UX_KEY_TAB;
            gUXModifiers = w32Mods();
            ev.modifiers = gUXModifiers;
            return;
            }
        if (msg.message == (u32)WM_KEYDOWN && onWindow != (i32)0 && w32NamedKey((u32)msg.wParam))
            {
            ev.kind = (u8)UXEventKeyDown;
            ev.key = w32Key((u32)msg.wParam);
            gUXModifiers = w32Mods();
            ev.modifiers = gUXModifiers;
            return;
            }
        if (msg.message == (u32)$0101 && onWindow != (i32)0) // WM_KEYUP
            {
            ev.kind = (u8)UXEventKeyUp;
            ev.key = w32Key((u32)msg.wParam);
            gUXModifiers = w32Mods();
            ev.modifiers = gUXModifiers;
            return;
            }
        // Pointer movement and the secondary button: client coords in lParam, tagged like the click.
        if (msg.message == (u32)WM_MOUSEMOVE && onWindow != (i32)0)
            {
            u32 lpw = (u32)msg.lParam;
            ev.kind = (u8)UXEventMouseMoved;
            ev.x = (i16)lpw;
            ev.y = (i16)(lpw >> (u32)16);
            ev.handle = self.handleOf(msg.hwnd);
            gUXModifiers = w32Mods();
            ev.modifiers = gUXModifiers;
            return;
            }
        if (msg.message == (u32)WM_RBUTTONDOWN && onWindow != (i32)0)
            {
            u32 lpw = (u32)msg.lParam;
            ev.kind = (u8)UXEventRightMouseDown;
            ev.x = (i16)lpw;
            ev.y = (i16)(lpw >> (u32)16);
            ev.handle = self.handleOf(msg.hwnd);
            ev.buttons = (u16)UX_BUTTON_RIGHT;
            gUXModifiers = w32Mods();
            ev.modifiers = gUXModifiers;
            return;
            }
        if (msg.message == (u32)WM_MOUSEWHEEL && onWindow != (i32)0)
            {
            // The wheel's delta is the signed HIWORD of wParam in WHEEL_DELTA (120) units, and its
            // point is in SCREEN coords, so convert it to this window's client coords first.
            i32 delta = (i32)((i16)((u32)msg.wParam >> (u32)16));
            POINT pt;
            pt.x = (i32)(i16)((u32)msg.lParam & (u32)$FFFF);
            pt.y = (i32)(i16)((u32)msg.lParam >> (u32)16);
            ScreenToClient(msg.hwnd, (pointer)&pt);
            ev.kind = (u8)UXEventWheel;
            ev.x = (i32)pt.x;
            ev.y = (i32)pt.y;
            ev.a = delta / (i32)WHEEL_DELTA;                       // notches, positive up
            ev.b = (i32)0 - (delta * (i32)100) / (i32)WHEEL_DELTA; // the DOM's deltaY: 100 a click, down +
            ev.dx = (i32)0;
            ev.handle = self.handleOf(msg.hwnd);
            gUXModifiers = w32Mods();
            ev.modifiers = gUXModifiers;
            return;
            }
        // The sideways wheel: a tilt wheel, or a touchpad's sideways swipe.  Positive is right, as the
        // DOM's deltaX counts it; the point is in screen coords, as the vertical wheel's is.
        if (msg.message == (u32)$020E && onWindow != (i32)0) // WM_MOUSEHWHEEL
            {
            i32 delta = (i32)((i16)((u32)msg.wParam >> (u32)16));
            POINT pt;
            pt.x = (i32)(i16)((u32)msg.lParam & (u32)$FFFF);
            pt.y = (i32)(i16)((u32)msg.lParam >> (u32)16);
            ScreenToClient(msg.hwnd, (pointer)&pt);
            ev.kind = (u8)UXEventWheel;
            ev.x = (i32)pt.x;
            ev.y = (i32)pt.y;
            ev.dx = (delta * (i32)100) / (i32)WHEEL_DELTA;
            ev.a = (i32)0; // no vertical part
            ev.b = (i32)0;
            ev.handle = self.handleOf(msg.hwnd);
            gUXModifiers = w32Mods();
            ev.modifiers = gUXModifiers;
            return;
            }
        if (msg.message == (u32)WM_CHAR && onWindow != (i32)0)
            {
            ev.kind = (u8)UXEventKeyDown;
            ev.key = (u16)((u32)msg.wParam & (u32)$FF); // ASCII byte
            if (ev.key == (u16)$08) // Backspace and Escape with GEM's scan codes, as every backend has them
                {
                ev.key = (u16)UX_KEY_BACKSPACE;
                }
            if (ev.key == (u16)$1B)
                {
                ev.key = (u16)UX_KEY_ESCAPE;
                }
            // Control, Shift and Alt, as GEM's kstate has them, so a menu shortcut can be matched
            gUXModifiers = w32Mods();
            ev.modifiers = gUXModifiers;
            return;
            }
        // A native table or tree with the keyboard: the key is the toolkit's first (tableKey, keyDown)
        if (onWindow == (i32)0 && (msg.message == (u32)WM_KEYDOWN || msg.message == (u32)WM_CHAR) &&
            w32TableKey(msg.hwnd, msg.message, (u32)msg.wParam))
            {
            if (gApp != (UXApplication*)0)
                {
                gApp.displayIfNeeded();
                }
            return; // consumed: not the control's (and no WM_CHAR made of it)
            }
        // A text view's RichEdit: Control-Z, Shift-Control-Z and Control-Y are the view's undo (the
        // RichEdit's own is off), and a click, a drag or a moving key is the user moving the selection
        // (a move that typing makes is not, so a run of typing stays one undo step).
        if (onWindow == (i32)0 && (msg.message == (u32)WM_KEYDOWN || msg.message == (u32)WM_LBUTTONDOWN ||
                                   msg.message == (u32)WM_MOUSEMOVE))
            {
            W32TextView* ktv = W32TextView.of(msg.hwnd);
            if (ktv != (W32TextView*)0)
                {
                // the caret trying to leave the text, with no modifier: the toolkit's if it takes it (a
                // document moving to the block beside it), and then not the RichEdit's
                u32 vk = (u32)msg.wParam;
                if (msg.message == (u32)WM_KEYDOWN && ktv.tv != (UXTextView*)0 && (i32)GetKeyState((i32)$10) >= (i32)0 &&
                    (i32)GetKeyState((i32)$11) >= (i32)0 && (i32)GetKeyState((i32)$12) >= (i32)0 &&
                    (vk == (u32)$08 || vk == (u32)$2E || (vk >= (u32)$25 && vk <= (u32)$28)))
                    {
                    i32 edge = ktv.edgeOf(vk);
                    if (edge != (i32)0 && ktv.tv.nativeEdge(edge))
                        {
                        if (gApp != (UXApplication*)0)
                            {
                            gApp.displayIfNeeded();
                            }
                        return; // consumed: not the RichEdit's (and no WM_CHAR made of it)
                        }
                    }
                // Tab and Shift-Tab: typed by the RichEdit, or the keyboard moved on, as the text view
                // says (UXTextView.acceptsTab); taken here, no WM_CHAR is made of it
                if (msg.message == (u32)WM_KEYDOWN && ktv.tv != (UXTextView*)0 && vk == (u32)$09 &&
                    (i32)GetKeyState((i32)$11) >= (i32)0 && (i32)GetKeyState((i32)$12) >= (i32)0 &&
                    ktv.tv.nativeEdge((i32)GetKeyState((i32)$10) < (i32)0 ? (i32)UX_TV_EDGE_BACKTAB : (i32)UX_TV_EDGE_TAB))
                    {
                    if (gApp != (UXApplication*)0)
                        {
                        gApp.displayIfNeeded();
                        }
                    return;
                    }
                // Control-Tab (Shift-Control-Tab): out of the text to a document's next (previous)
                // part, if the toolkit takes it, wherever the caret is; else the RichEdit's
                if (msg.message == (u32)WM_KEYDOWN && ktv.tv != (UXTextView*)0 && vk == (u32)$09 &&
                    (i32)GetKeyState((i32)$11) < (i32)0 && (i32)GetKeyState((i32)$12) >= (i32)0 &&
                    ktv.tv.nativeEdge((i32)GetKeyState((i32)$10) < (i32)0 ? (i32)16 : (i32)15))
                    {
                    if (gApp != (UXApplication*)0)
                        {
                        gApp.displayIfNeeded();
                        }
                    return;
                    }
                // Control-B, -I, -U: the toolkit toggles the style over the selection
                if (msg.message == (u32)WM_KEYDOWN && ktv.tv != (UXTextView*)0 && (vk == (u32)$42 || vk == (u32)$49 || vk == (u32)$55) &&
                    (i32)GetKeyState((i32)$11) < (i32)0 && (i32)GetKeyState((i32)$10) >= (i32)0 && (i32)GetKeyState((i32)$12) >= (i32)0 &&
                    ktv.tv.nativeEdge(vk == (u32)$42 ? (i32)17 : (vk == (u32)$49 ? (i32)18 : (i32)19)))
                    {
                    if (gApp != (UXApplication*)0)
                        {
                        gApp.displayIfNeeded();
                        }
                    return;
                    }
                // Shift with an arrow at the edge: the selection goes on into the next block
                if (msg.message == (u32)WM_KEYDOWN && ktv.tv != (UXTextView*)0 && (i32)GetKeyState((i32)$10) < (i32)0 &&
                    (i32)GetKeyState((i32)$11) >= (i32)0 && (i32)GetKeyState((i32)$12) >= (i32)0 && vk >= (u32)$25 && vk <= (u32)$28)
                    {
                    i32 xe = ktv.extendOf(vk);
                    if (xe != (i32)0 && ktv.tv.nativeEdge(xe))
                        {
                        if (gApp != (UXApplication*)0)
                            {
                            gApp.displayIfNeeded();
                            }
                        return; // consumed: the RichEdit does not extend its own
                        }
                    }
                if (msg.message == (u32)WM_KEYDOWN && (i32)GetKeyState((i32)$11) < (i32)0 &&
                    ((u32)msg.wParam == (u32)$5A || (u32)msg.wParam == (u32)$59))
                    {
                    bool redo = (u32)msg.wParam == (u32)$59 || (i32)GetKeyState((i32)$10) < (i32)0;
                    ktv.undoKey(redo);
                    return; // consumed: not the RichEdit's
                    }
                if (msg.message == (u32)WM_LBUTTONDOWN || (msg.message == (u32)WM_MOUSEMOVE && ((u32)msg.wParam & (u32)1) != (u32)0) ||
                    (msg.message == (u32)WM_KEYDOWN && (u32)msg.wParam >= (u32)$21 && (u32)msg.wParam <= (u32)$28))
                    {
                    ktv.userMoved = true; // PageUp..Down, End, Home, the arrows
                    }
                }
            }
        // Up, Down, Escape and Backspace at the start in a native EDIT child: the field's owner first
        // (UXTextField.setOnKey), so a search field moves through its suggestions or removes a token
        if (msg.message == (u32)WM_KEYDOWN && onWindow == (i32)0 && self.isEditClass(msg.hwnd) != (i32)0 &&
            ((u32)msg.wParam == (u32)$26 || (u32)msg.wParam == (u32)$28 || (u32)msg.wParam == (u32)$1B || (u32)msg.wParam == (u32)$08 ||
             (u32)msg.wParam == (u32)$09))
            {
            W32Field* kf = (W32Field*)GetWindowLongPtrA(msg.hwnd, (i32)GWLP_USERDATA);
            if (kf != (W32Field*)0 && kf.field != (pointer)0 && ((UXTextField*)kf.field).wantsKeys())
                {
                u32 vk2 = (u32)msg.wParam;
                gUXModifiers = w32Mods(); // the owner may read them (Shift with a key, say)
                i32 fk = vk2 == (u32)$26 ? (i32)1 : vk2 == (u32)$28 ? (i32)2 : vk2 == (u32)$1B ? (i32)3 : (i32)0;
                if (vk2 == (u32)$09)
                    {
                    fk = (i32)GetKeyState((i32)$10) < (i32)0 ? (i32)6 : (i32)5; // Shift-Tab, Tab
                    }
                if (vk2 == (u32)$08)
                    {
                    i32 sel = (i32)(i64)SendMessageA(msg.hwnd, (u32)$00B0, (pointer)0, (pointer)0); // EM_GETSEL: start | end << 16
                    fk = sel == (i32)0 ? (i32)4 : (i32)0;
                    }
                if (fk != (i32)0 && ((UXTextField*)kf.field).fieldKey(fk))
                    {
                    if (gApp != (UXApplication*)0)
                        {
                        gApp.displayIfNeeded();
                        }
                    return; // consumed: the owner took it
                    }
                }
            }
        // Tab and Shift-Tab in a field's EDIT, not taken by its owner: the focus moves on, as Tab does on
        // the other backends (a single-line EDIT outside a dialog does nothing with it)
        if (msg.message == (u32)WM_KEYDOWN && onWindow == (i32)0 && (u32)msg.wParam == (u32)$09 && self.isEditClass(msg.hwnd) != (i32)0 &&
            (i32)GetKeyState((i32)$11) >= (i32)0 && (i32)GetKeyState((i32)$12) >= (i32)0)
            {
            W32Field* tf2 = (W32Field*)GetWindowLongPtrA(msg.hwnd, (i32)GWLP_USERDATA);
            if (tf2 != (W32Field*)0 && tf2.field != (pointer)0 && w32SearchToolbar(msg.hwnd) == (UXToolbar*)0)
                {
                ((UXTextField*)tf2.field).fieldTabDeclined((i32)GetKeyState((i32)$10) >= (i32)0);
                if (gApp != (UXApplication*)0)
                    {
                    gApp.displayIfNeeded();
                    }
                return;
                }
            }
        // Return aimed at a native EDIT child: a single-line EDIT DISCARDS the key (and beeps),
        // so the field's onSubmit would never fire from a real keystroke -- only from the
        // synthetic WM_CHAR path above.  The class name is checked before the userdata is read as a
        // W32Field, because a BUTTON's userdata is an UXControl and reading the wrong one is how
        // the EN_CHANGE comment below says this crashes.
        if (msg.message == (u32)WM_KEYDOWN && onWindow == (i32)0 && (u32)msg.wParam == (u32)VK_RETURN
            && self.isEditClass(msg.hwnd) != (i32)0)
            {
            W32Field* wf = (W32Field*)GetWindowLongPtrA(msg.hwnd, (i32)GWLP_USERDATA);
            if (wf != (W32Field*)0 && wf.field != (pointer)0)
                {
                gUXModifiers = w32Mods(); // the owner may read them: Shift-Return (a find bar's previous match)
                ((UXTextField*)wf.field).fieldReturnPressed();
                if (gApp != (UXApplication*)0)
                    {
                    gApp.displayIfNeeded(); // a submit may change what the app draws
                    }
                return; // consumed: the field owns its Return
                }
            }
        if (msg.message == (u32)WM_CLOSE && onWindow != (i32)0)
            {
            // The close box: hand the app a tagged close for THIS window (don't DispatchMessage, so
            // DefWindowProc doesn't DestroyWindow behind our back) — closeWindow destroys it and quits
            // only if it was the last.
            ev.kind = (u8)UXEventClose;
            ev.handle = self.handleOf(msg.hwnd);
            return;
            }
        if (msg.message == (u32)WM_SIZE && onWindow != (i32)0)
            {
            // Let the toolkit reflow (springs & struts): it re-lays the tree into the new work area
            // and realizeTree repositions the native controls.  CS_H/VREDRAW already forces the repaint.
            i32 handle = self.handleOf(msg.hwnd);
            gW32WinW[handle] = (i32)((u32)msg.lParam & (u32)$FFFF);
            gW32WinH[handle] = (i32)(((u32)msg.lParam >> (u32)16) & (u32)$FFFF);
            ev.kind = (u8)UXEventResize;
            ev.handle = handle;
            return;
            }
        if (msg.message == (u32)WM_COMMAND && msg.lParam == (pointer)0)
            {
            i32 id = (i32)((u32)msg.wParam & (u32)$FFFF); // LOWORD(wParam) = menu-item id
            // (A control's WM_COMMAND is SENT to the proc, not queued here — see UXWin32Proc.)
            // a menu-item id
            if (id != (i32)0)
                {
                i32 idx = id - (i32)1;
                ev.kind = (u8)UXEventMenuSelect;
                ev.a = (idx / (i32)256) + (i32)2; // handleSelection subtracts 2 for the title
                ev.b = idx % (i32)256;            // the item ordinal
                return;
                }
            }
        TranslateMessage((pointer)&msg);
        DispatchMessageA((pointer)&msg); // WM_PAINT etc.
        }
    void pumpMessages(i32 timeoutMs, UXEvent* ev)
        {
        ev.kind = (u8)UXEventNone;
        MSG msg;
        if (PeekMessageA((pointer)&msg, (pointer)0, (u32)0, (u32)0, (u32)PM_REMOVE) != (i32)0)
            {
            TranslateMessage((pointer)&msg);
            DispatchMessageA((pointer)&msg);
            }
        }

    // A modal alert via MessageBox.  It shows OK/Cancel/Yes/No (not the neutral labels — Win32
    // has no arbitrary-button box), but the RESULT maps back to the neutral 1-based index, which
    // is what the app reads.  A '|' in the lines becomes a newline for the body text.
    i32 alertRun(i32 icon, u8* lines, u8* buttons, i32 defaultBtn)
        {
        // count neutral buttons (pipe-separated); build the newline-joined body in a scratch buf
        i32 nb = (i32)1;
            {
            i32 i = (i32)0;
            while (buttons[i] != (u8)0)
                {
                if (buttons[i] == (u8)124)
                    {
                    nb = nb + (i32)1;
                    }
                i = i + (i32)1;
                }
            }
        u8 body[512];
        i32 bn = (i32)0;
            {
            i32 i = (i32)0;
            while (lines[i] != (u8)0 && bn < (i32)510)
                {
                body[bn] = lines[i] == (u8)124 ? (u8)10 : lines[i];
                bn = bn + (i32)1;
                i = i + (i32)1;
                }
            }
        body[bn] = (u8)0;

        u32 type = nb >= (i32)3 ? (u32)MB_YESNOCANCEL : (nb == (i32)2 ? (u32)MB_OKCANCEL : (u32)MB_OK);
        type = type | (icon >= (i32)3 ? (u32)MB_ICONSTOP : (u32)MB_ICONINFO);
        u16 mb[512];
        i32 mn = (i32)0;
        u16* mw = w32Wide((u8*)&body[0], (i32)-1, &mb[0], (i32)512, &mn);
        u16 cap[8];
        i32 capn = (i32)0;
        w32Wide((u8*)"Alert", (i32)-1, &cap[0], (i32)8, &capn);
        i32 r = MessageBoxW((pointer)0, (pointer)mw, (pointer)&cap[0], type);
        w32WideDone(mw, &mb[0]);

        if (nb >= (i32)3)
            {
            return r == (i32)IDYES ? (i32)1 : (r == (i32)IDNO ? (i32)2 : (i32)3);
            }
        if (nb == (i32)2)
            {
            return r == (i32)IDOK ? (i32)1 : (i32)2;
            }
        return (i32)1;
        }

    i32 liveNativeCount(void)
        {
        return gW32Native;
        }
    // ---- GL ------------------------------------------------------------------
    // The surface is described above UXGl32Proc; these are the protocol's half of it.
    // glKind is a property of the BACKEND and not of a context, so it answers before
    // anything is made: this backend can offer a GL 3.3 core context, and a machine whose
    // driver refuses one gets a compatibility context instead, which compiles the same
    // GLSL ES 3.00 source.  If even that fails, makeGLContext returns 0 and the view
    // falls back to drawRect, which is the software path the gates run.
    i32 glKind(void)
        {
        return (i32)UX_GL_GL33;
        }
    // No GL plane: the frame is rendered offscreen and blitted in the window's own paint, ordered with
    // the 2-D views by tree order.  (A GL with no framebuffer objects falls back to a visible child.)
    bool compositesWithGL(void)
        {
        return false;
        }

    pointer glProc(u8* name)
        {
        w32_gl_load();
        if (gW32GlLib == (pointer)0)
            {
            return (pointer)0;
            }
        if (gW32WglGetProc != (pointer)0)
            {
            WglGetProcFn* g = (WglGetProcFn*)gW32WglGetProc;
            pointer p = g(name);
            if (p != (pointer)0)
                {
                return p;
                }
            }
        return GetProcAddress(gW32GlLib, name);
        }

    pointer makeGLContext(pointer view)
        {
        i32 i = w32_gl_find(view);
        if (i < (i32)0)
            {
            return (pointer)0; // no surface (unrealized, or the library would not open)
            }
        if (gW32GlCtx[i] == (pointer)0)
            {
            // Ask for a core profile first.  wglCreateContextAttribsARB is an EXTENSION, so
            // it is reached through wglGetProcAddress and may not be there at all.
            if (gW32WglCreateAttribs != (pointer)0)
                {
                i32 attribs[7];
                attribs[0] = (i32)WGL_CONTEXT_MAJOR_VERSION_ARB;
                attribs[1] = (i32)3;
                attribs[2] = (i32)WGL_CONTEXT_MINOR_VERSION_ARB;
                attribs[3] = (i32)3;
                attribs[4] = (i32)WGL_CONTEXT_PROFILE_MASK_ARB;
                attribs[5] = (i32)WGL_CONTEXT_CORE_PROFILE_BIT_ARB;
                attribs[6] = (i32)0;
                WglCreateAttribsFn* f = (WglCreateAttribsFn*)gW32WglCreateAttribs;
                gW32GlCtx[i] = f(gW32GlDc[i], (pointer)0, &attribs[0]);
                }
            if (gW32GlCtx[i] == (pointer)0 && gW32WglCreate != (pointer)0)
                {
                WglCreateFn* f = (WglCreateFn*)gW32WglCreate;
                gW32GlCtx[i] = f(gW32GlDc[i]);
                }
            if (gW32GlCtx[i] == (pointer)0)
                {
                return (pointer)0;
                }
            }
        if (gW32WglMakeCur == (pointer)0)
            {
            return (pointer)0;
            }
        WglMakeCurFn* mc = (WglMakeCurFn*)gW32WglMakeCur;
        if (mc(gW32GlDc[i], gW32GlCtx[i]) == (pointer)0)
            {
            return (pointer)0;
            }
        // The context is current on the calling thread, exactly as the seam promises, and
        // the pacing and the viewport are set in this same turn.
        if (gW32WglSwapInterval != (pointer)0)
            {
            WglSwapIntervalFn* si = (WglSwapIntervalFn*)gW32WglSwapInterval;
            si(gW32GlSwap > (i32)0 ? (i32)1 : (i32)0);
            }
        w32_gl_viewport(view);
        if (gW32GlOff[i] == (i32)0 && w32_gl_offscreen(i) != (i32)0)
            {
            gW32GlOff[i] = (i32)1;
            ShowWindow(gW32GlHwnd[i], (i32)0); // the paint blits the frame; the child must not clip it
            }
        return (pointer)(i + (i32)1); // the opaque token, never the context
        }

    void destroyGLContext(pointer view)
        {
        i32 i = w32_gl_find(view);
        if (i < (i32)0 || gW32GlCtx[i] == (pointer)0)
            {
            return;
            }
        if (gW32WglMakeCur != (pointer)0)
            {
            WglMakeCurFn* mc = (WglMakeCurFn*)gW32WglMakeCur;
            mc((pointer)0, (pointer)0); // unbind first: a context deleted while current leaks
            }
        if (gW32WglDeleteCtx != (pointer)0)
            {
            WglDeleteCtxFn* d = (WglDeleteCtxFn*)gW32WglDeleteCtx;
            d(gW32GlCtx[i]);
            }
        gW32GlCtx[i] = (pointer)0;
        w32_gl_free_offscreen(i);
        gW32GlOff[i] = (i32)0;
        }

    void resizeGL(pointer view, i32 w, i32 h)
        {
        // The child window is moved by the tree (structSetFrame), which is the same turn;
        // what is left for the driver is the drawable's pixel size.
        w32_gl_viewport(view);
        }

    // The frame is finished.  Offscreen: read it back into the DIB and invalidate the window, so the
    // next paint blits it in tree order -- and remake the framebuffer if the view changed size, for
    // the NEXT frame.  On the visible plane (no framebuffer objects): the swap.
    void presentGL(pointer view)
        {
        i32 i = w32_gl_find(view);
        if (i < (i32)0 || gW32GlCtx[i] == (pointer)0)
            {
            return;
            }
        if (gW32GlOff[i] == (i32)0)
            {
            SwapBuffers(gW32GlDc[i]);
            return;
            }
        WglMakeCurFn* mc = (WglMakeCurFn*)gW32WglMakeCur;
        mc(gW32GlDc[i], gW32GlCtx[i]);
        W32GlBindFn* bind = (W32GlBindFn*)gW32BindFb;
        bind((u32)$8D40, gW32GlFbo[i]);
        W32GlReadPixelsFn* rp = (W32GlReadPixelsFn*)gW32ReadPx;
        rp((i32)0, (i32)0, gW32GlPW[i], gW32GlPH[i], (u32)$80E1, (u32)$1401, gW32GlPx[i]); // GL_BGRA, UNSIGNED_BYTE
        pointer parent = GetParent(gW32GlHwnd[i]);
        if (parent != (pointer)0)
            {
            InvalidateRect(parent, (pointer)0, (i32)0);
            }
        w32_gl_offscreen(i); // the next frame at the view's current size
        w32_gl_viewport(view);
        }

    void glSetSwapInterval(i32 interval)
        {
        gW32GlSwap = interval;
        if (gW32WglSwapInterval == (pointer)0 || gW32WglMakeCur == (pointer)0)
            {
            return;
            }
        WglSwapIntervalFn* si = (WglSwapIntervalFn*)gW32WglSwapInterval;
        WglMakeCurFn* mc = (WglMakeCurFn*)gW32WglMakeCur;
        for (i32 i = (i32)0; i < gW32GlCount; i = i + (i32)1)
            {
            if (gW32GlCtx[i] != (pointer)0 && mc(gW32GlDc[i], gW32GlCtx[i]) != (pointer)0)
                {
                si(interval > (i32)0 ? (i32)1 : (i32)0);
                }
            }
        }
    // a GL view's drawable and its last frame: the frame each present reads back (gW32GlPx, BGRA,
    // bottom-up) for the paint pass
    i32 w32GlFind(pointer view)
        {
        for (i32 k = (i32)0; k < gW32GlCount; k = k + (i32)1)
            {
            if (gW32GlPeer[k] == view)
                {
                return k;
                }
            }
        return (i32)-1;
        }
    i32 glDrawableSize(pointer view, i32* pw, i32* ph)
        {
        i32 k = self.w32GlFind(view);
        if (k < (i32)0 || gW32GlPW[k] <= (i32)0 || gW32GlPH[k] <= (i32)0)
            {
            return (i32)0;
            }
        pw[0] = gW32GlPW[k];
        ph[0] = gW32GlPH[k];
        return (i32)1;
        }
    i32 glReadFrame(pointer view, u32* out, i32 pw, i32 ph)
        {
        i32 k = self.w32GlFind(view);
        if (k < (i32)0 || gW32GlPx[k] == (pointer)0 || gW32GlPW[k] != pw || gW32GlPH[k] != ph)
            {
            return (i32)0;
            }
        u8* src = (u8*)gW32GlPx[k];
        for (i32 y = (i32)0; y < ph; y = y + (i32)1)
            {
            u8* r = src + (ph - (i32)1 - y) * pw * (i32)4; // bottom-up -> top-down
            for (i32 x = (i32)0; x < pw; x = x + (i32)1)
                {
                u8* q = r + x * (i32)4; // B G R A
                out[y * pw + x] = ((u32)q[3] << (u32)24) | ((u32)q[2] << (u32)16) | ((u32)q[1] << (u32)8) | (u32)q[0];
                }
            }
        return (i32)1;
        }

    // The frame clock: the neutral loop calls fn, and its wait is honoured by nextEvent (a
    // timed wait on the message queue).  The driver does not own the loop, so it answers
    // false and lets UXApplication pace itself.
    bool setTurnHook(turnHook_t* fn, i32 ms)
        {
        return false;
        }
    // Posted work: a wake is one message to the posted-work window (UXPosted32Proc above).
    void setPostedHook(turnHook_t* fn)
        {
        gW32PostedFn = fn;
        }
    void wakeForPosted(void)
        {
        if (gW32PostedWin == (pointer)0 || gW32PostedQueued != (i32)0)
            {
            return;
            }
        gW32PostedQueued = (i32)1;
        if (PostMessageA(gW32PostedWin, (u32)UX_W32_WM_POSTED, (pointer)0, (pointer)0) == (i32)0)
            {
            gW32PostedQueued = (i32)0;
            }
        }
    // busy: power throttling off (w32SetBusy above)
    void setBusy(bool busy, u8* reason)
        {
        w32SetBusy(busy);
        }

    i32 formFactorClass(void)
        {
        return (i32)UX_FORM_DESKTOP;
        }
    // the desktop has no orientation axis
    i32 orientation(void)
        {
        return (i32)UX_ORIENT_NONE;
        }
    bool driverOwnsRunLoop(void)
        {
        return false;
        }

    // the application's lifecycle (UXViewDriver): nothing to wire, stop or hide here
    void appAttached(pointer app)
        {
        }
    // The app's stop(): wake a loop blocked in GetMessageA, which then sees the app not running.  A
    // harmless message, not WM_QUIT, which would stay queued and end the next run at once.
    // UXApplication.replyToQuit after a UX_QUIT_LATER: the session's block is lifted, and a yes ends the app.
    void quitReply(bool ok)
        {
        if (gW32QuitBlock != (pointer)0)
            {
            ShutdownBlockReasonDestroy(gW32QuitBlock);
            gW32QuitBlock = (pointer)0;
            }
        if (ok && gApp != (UXApplication*)0)
            {
            gApp.stop();
            }
        }
    // For tests: the session ending, as Windows asks the app's first window (1: it may end).
    i32 testQueryEndSession(void)
        {
        for (i32 i = (i32)1; i < (i32)64; i = i + (i32)1)
            {
            if (gW32Hwnds[i] != (pointer)0)
                {
                return (i32)(i64)SendMessageA(gW32Hwnds[i], (u32)WM_QUERYENDSESSION, (pointer)0, (pointer)0);
                }
            }
        return (i32)-1;
        }
    bool testQuitBlocked(void)
        {
        return gW32QuitBlock != (pointer)0;
        }
    void requestStop(void)
        {
        if (gW32PostedWin != (pointer)0)
            {
            PostMessageA(gW32PostedWin, (u32)0, (pointer)0, (pointer)0); // WM_NULL
            }
        }
    void setHeadless(bool on)
        {
        }
    bool stopAfterMs(i32 ms)
        {
        return false;
        }
    void runLoop(void)
        {
        }

    // ---- Win32-specific support (not part of UXViewDriver) --------------------
    // The native HWND behind a handle.  Lets a Win32 program (or a test simulating the OS)
    // reach the window to PostMessage into the real event queue — the neutral run loop then
    // pumps it through nextEvent like any other input.
    pointer windowNative(i32 handle)
        {
        return gW32Hwnds[handle];
        }
    // UXWindow.setPrivate: left out of screenshots and shared or recorded screens (WDA_EXCLUDEFROMCAPTURE,
    // Windows 10 version 2004 on), else shown black in them (WDA_MONITOR, which older Windows has).
    i32 windowSetPrivate(i32 handle, i32 on)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32Hwnds[handle] == (pointer)0)
            {
            return (i32)0;
            }
        pointer h = gW32Hwnds[handle];
        if (on == (i32)0)
            {
            // WDA_NONE; a Windows without display affinity (or Wine, which does not have it) is there already
            return SetWindowDisplayAffinity(h, (u32)0) != (i32)0 || self.windowTestPrivate(handle) == (i32)0 ? (i32)1 : (i32)0;
            }
        if (SetWindowDisplayAffinity(h, (u32)$11) != (i32)0) // WDA_EXCLUDEFROMCAPTURE
            {
            return (i32)1;
            }
        return SetWindowDisplayAffinity(h, (u32)1) != (i32)0 ? (i32)1 : (i32)0; // WDA_MONITOR
        }
    // For tests: the window's display affinity (0 none, 1 monitor, $11 excluded), -1 no window.
    i32 windowTestPrivate(i32 handle)
        {
        if (handle <= (i32)0 || handle >= (i32)64 || gW32Hwnds[handle] == (pointer)0)
            {
            return (i32)-1;
            }
        u32 a = (u32)0;
        if (GetWindowDisplayAffinity(gW32Hwnds[handle], &a) == (i32)0)
            {
            return (i32)-1;
            }
        return (i32)a;
        }
    }
