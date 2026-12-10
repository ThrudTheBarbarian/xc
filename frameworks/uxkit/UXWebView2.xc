// UXWebView2.xc — UXHTMLView's sandboxed web view on Windows: WebView2, started without Microsoft's
// loader DLL.  The Evergreen runtime records where it is installed (EdgeUpdate's ClientState key,
// value EBWebView); its EmbeddedBrowserWebView.dll exports CreateWebViewEnvironmentWithOptionsInternal,
// which is what the loader calls.  Everything after that is the documented COM API, called by vtable
// slot (the slot numbers are WebView2.h's), with the completion handlers and event handlers as small
// COM objects made here.
//
// Locked down besides the page's own Content-Security-Policy: page script off, default context menus
// off (they offer save-as and open-in-new-window), dev tools, host objects, web messages, script
// dialogs and the status bar off; every resource request answered here (all but data: and about: get
// an empty 403); every navigation but the page's own cancelled, a user's link click handed to the app;
// new windows refused (a target=_blank click is handed to the app the same way).  The browser has no
// cid:, so the page's cid: parts go in as data: addresses before it loads (UXHTMLView.withDataParts),
// and a meta refresh, which WebView2 reports as user-initiated, is taken out first (withoutRefresh).
#import "UXWin32.h.xc"
#import "UXLibc.xc"
#import "UXHTMLView.xc"

i32 CoInitializeEx(pointer reserved, u32 flags);
void CoTaskMemFree(pointer p);
pointer SetTimer(pointer hwnd, pointer id, u32 ms, pointer fn);
i32 KillTimer(pointer hwnd, pointer id);
i32 RegGetValueA(pointer key, u8* sub, u8* value, u32 flags, pointer type, pointer data, pointer cb);

typedef i32 W2CreateEnvFn(i32 checkRunning, i32 runtimeType, pointer userDataDir, pointer options, pointer handler);
typedef i32 W2Fn0(pointer obj);
typedef i32 W2FnP(pointer obj, pointer a);
typedef i32 W2FnPP(pointer obj, pointer a, pointer b);
typedef i32 W2FnI(pointer obj, i32 a);
typedef i32 W2FnPIPPP(pointer obj, pointer a, i32 b, pointer c, pointer d, pointer e);
typedef i32 W2FnPI(pointer obj, pointer a, i32 b);
typedef i32 W2FnPPP(pointer obj, pointer a, pointer b, pointer c);

#define W2_MAXV 32
#define W2_WS_CLIPCHILDREN $02000000
#define W2_E_NOINTERFACE (i32)0x80004002

// The handler kinds; each is a COM object of four slots (QueryInterface, AddRef, Release, Invoke).
#define W2_ENV_DONE 0
#define W2_CTL_DONE 1
#define W2_RESOURCE 2
#define W2_NAV_START 3
#define W2_NAV_DONE 4
#define W2_NEW_WINDOW 5
#define W2_SCRIPT_DONE 6
#define W2_PDF_DONE 7   // PrintToPdf completed
#define W2_PRINT_DONE 8 // Print completed
#define W2_KINDS 9

// IIDs, as their 16 bytes: IUnknown, then each handler's (WebView2.h).
u8 gW2IidUnknown[16] = {0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46};
u8 gW2Iids[144] = {
    0x89, 0x33, 0x8a, 0x4e, 0xd8, 0xc9, 0xd2, 0x4b, 0xb6, 0xb5, 0x12, 0x4f, 0xee, 0x6c, 0xc1, 0x4d, // env completed
    0xf3, 0x19, 0x48, 0x6c, 0xb7, 0xc9, 0x60, 0x42, 0x81, 0x27, 0xc9, 0xf5, 0xbd, 0xe7, 0xf6, 0x8c, // controller completed
    0x4c, 0xb7, 0x00, 0xab, 0x8b, 0x15, 0x46, 0x46, 0x80, 0xe7, 0xe7, 0x63, 0x41, 0xd2, 0x5d, 0x71, // web resource requested
    0x29, 0xe4, 0xdb, 0x9a, 0x6b, 0xf3, 0x2b, 0x43, 0x9d, 0xdc, 0xf8, 0x88, 0x1b, 0xd7, 0x6e, 0xe3, // navigation starting
    0xbf, 0x35, 0xa3, 0xd3, 0x3d, 0x1c, 0x98, 0x4f, 0x93, 0xab, 0x00, 0x6e, 0x05, 0x33, 0xfe, 0x1c, // navigation completed
    0xfe, 0x85, 0xc1, 0xd4, 0x1e, 0xc8, 0x89, 0x49, 0x97, 0xbd, 0x2d, 0x7f, 0xa7, 0xab, 0x56, 0x51, // new window requested
    0x72, 0x11, 0x51, 0x49, 0xb4, 0xcc, 0xca, 0x4b, 0x99, 0x23, 0x13, 0x71, 0x12, 0xf4, 0xc4, 0xcc, // execute script completed
    0x04, 0xef, 0xf1, 0xcc, 0x8e, 0xfd, 0x5f, 0x4d, 0xb2, 0xde, 0x09, 0x83, 0xe4, 0x1b, 0x8c, 0x36, // print to PDF completed
    0x75, 0x00, 0xd8, 0x8f, 0x08, 0xed, 0xdb, 0x42, 0x85, 0x70, 0xf5, 0xd1, 0x49, 0x77, 0x46, 0x1e  // print completed
};
// The interfaces printing asks the view, the environment and the settings for (WebView2.h).
u8 gW2IidView7[16] = {0x83, 0x4d, 0xc2, 0x79, 0xa3, 0x09, 0xae, 0x45, 0x94, 0x18, 0x48, 0x7f, 0x32, 0xa5, 0x87, 0x40};
u8 gW2IidView16[16] = {0xc9, 0x4d, 0xb3, 0x0e, 0x91, 0x9f, 0xe1, 0x41, 0x86, 0x39, 0x95, 0xcd, 0x59, 0x43, 0x90, 0x6b};
u8 gW2IidEnv6[16] = {0x62, 0xe3, 0x9e, 0xe5, 0xbd, 0xac, 0x57, 0x48, 0x9a, 0x8e, 0xd3, 0x64, 0x4d, 0x94, 0x59, 0xa9};
u8 gW2IidSettings2[16] = {0x1f, 0x0e, 0x7f, 0xca, 0x84, 0x34, 0xd1, 0x41, 0x8c, 0x1a, 0x65, 0xcd, 0x44, 0xa6, 0x3f, 0x8d};

// The per-view state, by slot: the view's id (handle * 4096 + node, or -1), its controller and
// CoreWebView2, the page waiting for the controller, whether the page has loaded, whether the next
// navigation is the toolkit's own, and its size.
i32 gW2Id[W2_MAXV];
pointer gW2Ctl[W2_MAXV];
pointer gW2View[W2_MAXV];
u8* gW2Pending[W2_MAXV];
i32 gW2Loaded[W2_MAXV];
i32 gW2Live[W2_MAXV]; // the controller has settled and takes pages
i32 gW2Expect[W2_MAXV];
i64 gW2NavId[W2_MAXV]; // the page's own navigation, which "loaded" waits for
i32 gW2W[W2_MAXV];
i32 gW2H[W2_MAXV];
pointer gW2Host[W2_MAXV];
pointer gW2Env;
i32 gW2EnvState; // 0 not started, 1 starting, 2 ready, -1 failed
i32 gW2Inited;
pointer gW2Vtbl[36]; // a vtable of four slots per handler kind
pointer gW2LinkHook; // void (i32 handle, i32 node, u8* url)
// the last script result, for the tests
u8* gW2ScriptOut;
i32 gW2ScriptDone;

typedef void W2LinkFn(i32 handle, i32 node, u8* url);
void w2StartPrint(i32 slot);
i32 w2PdfDone(pointer self_, i32 hr, i32 ok);
i32 w2PrintDone(pointer self_, i32 hr, i32 status);

// ---- strings ------------------------------------------------------------------------------------
u16* w2Wide(u8* s)
    {
    i32 n = MultiByteToWideChar((u32)65001, (u32)0, (pointer)s, (i32)-1, (pointer)0, (i32)0);
    u16* w = (u16*)malloc((u32)(n + (i32)1) * (u32)2);
    MultiByteToWideChar((u32)65001, (u32)0, (pointer)s, (i32)-1, (pointer)w, n);
    w[n] = (u16)0;
    return w;
    }
u8* w2Utf8(u16* w)
    {
    if (w == (u16*)0)
        {
        u8* e = (u8*)malloc((u32)1);
        e[0] = (u8)0;
        return e;
        }
    i32 n = WideCharToMultiByte((u32)65001, (u32)0, (pointer)w, (i32)-1, (pointer)0, (i32)0, (pointer)0, (pointer)0);
    u8* out = (u8*)malloc((u32)(n + (i32)1));
    WideCharToMultiByte((u32)65001, (u32)0, (pointer)w, (i32)-1, (pointer)out, n, (pointer)0, (pointer)0);
    out[n] = (u8)0;
    return out;
    }
bool w2Starts(u8* s, u8* p)
    {
    i32 i = (i32)0;
    while (p[i] != (u8)0)
        {
        if (s[i] != p[i])
            {
            return false;
            }
        i = i + (i32)1;
        }
    return true;
    }

// ---- calling COM by slot ------------------------------------------------------------------------
pointer w2Slot(pointer obj, i32 i)
    {
    pointer* vt = *((pointer**)obj);
    return vt[i];
    }
i32 w2Call0(pointer obj, i32 i)
    {
    W2Fn0* f = (W2Fn0*)w2Slot(obj, i);
    return f(obj);
    }
i32 w2CallP(pointer obj, i32 i, pointer a)
    {
    W2FnP* f = (W2FnP*)w2Slot(obj, i);
    return f(obj, a);
    }
i32 w2CallPP(pointer obj, i32 i, pointer a, pointer b)
    {
    W2FnPP* f = (W2FnPP*)w2Slot(obj, i);
    return f(obj, a, b);
    }
i32 w2CallI(pointer obj, i32 i, i32 a)
    {
    W2FnI* f = (W2FnI*)w2Slot(obj, i);
    return f(obj, a);
    }
void w2Release(pointer obj)
    {
    if (obj != (pointer)0)
        {
        w2Call0(obj, (i32)2);
        }
    }

// ---- the handler objects ------------------------------------------------------------------------
// A handler is four i64 words: its vtable, its reference count, its kind and the view slot it serves.
pointer w2Handler(i32 kind, i32 slot)
    {
    i64* h = (i64*)malloc((u32)32);
    pointer* hp = (pointer*)h;
    hp[0] = (pointer)&gW2Vtbl[kind * (i32)4];
    h[1] = (i64)1;
    h[2] = (i64)kind;
    h[3] = (i64)slot;
    return (pointer)h;
    }
i32 w2KindOf(pointer self_)
    {
    i64* h = (i64*)self_;
    return (i32)h[2];
    }
i32 w2SlotOf(pointer self_)
    {
    i64* h = (i64*)self_;
    return (i32)h[3];
    }
bool w2SameIid(u8* a, u8* b)
    {
    for (i32 i = (i32)0; i < (i32)16; i = i + (i32)1)
        {
        if (a[i] != b[i])
            {
            return false;
            }
        }
    return true;
    }
i32 w2QI(pointer self_, pointer riid, pointer* out)
    {
    u8* want = (u8*)riid;
    if (w2SameIid(want, &gW2IidUnknown[0]) || w2SameIid(want, &gW2Iids[w2KindOf(self_) * (i32)16]))
        {
        out[0] = self_;
        i64* h = (i64*)self_;
        h[1] = h[1] + (i64)1;
        return (i32)0;
        }
    out[0] = (pointer)0;
    return W2_E_NOINTERFACE;
    }
u32 w2AddRef(pointer self_)
    {
    i64* h = (i64*)self_;
    h[1] = h[1] + (i64)1;
    return (u32)h[1];
    }
u32 w2ReleaseH(pointer self_)
    {
    i64* h = (i64*)self_;
    h[1] = h[1] - (i64)1;
    u32 left = (u32)h[1];
    if (h[1] <= (i64)0)
        {
        free(self_);
        }
    return left;
    }

i32 w2SlotFor(i32 id)
    {
    for (i32 i = (i32)0; i < (i32)W2_MAXV; i = i + (i32)1)
        {
        if (gW2Id[i] == id)
            {
            return i;
            }
        }
    return (i32)-1;
    }
void w2Link(i32 slot, u8* url)
    {
    if (gW2LinkHook != (pointer)0 && slot >= (i32)0)
        {
        W2LinkFn* f = (W2LinkFn*)gW2LinkHook;
        f(gW2Id[slot] / (i32)4096, gW2Id[slot] % (i32)4096, url);
        }
    }

void w2Navigate(i32 slot)
    {
    if (gW2View[slot] == (pointer)0 || gW2Live[slot] == (i32)0 || gW2Pending[slot] == (u8*)0)
        {
        return;
        }
    u16* w = w2Wide(gW2Pending[slot]);
    free((pointer)gW2Pending[slot]);
    gW2Pending[slot] = (u8*)0;
    gW2Loaded[slot] = (i32)0;
    gW2Expect[slot] = (i32)1;
    w2CallP(gW2View[slot], (i32)6, (pointer)w); // NavigateToString
    free((pointer)w);
    }
void w2Bounds(i32 slot)
    {
    if (gW2Ctl[slot] == (pointer)0)
        {
        return;
        }
    i32 rc[4];
    rc[0] = (i32)0;
    rc[1] = (i32)0;
    rc[2] = gW2W[slot];
    rc[3] = gW2H[slot];
    w2CallP(gW2Ctl[slot], (i32)6, (pointer)&rc[0]); // put_Bounds (a RECT goes by reference on x64)
    }

// Invoke for the environment: make a controller for every view waiting for it.
i32 w2EnvDone(pointer self_, i32 hr, pointer env)
    {
    if (hr < (i32)0 || env == (pointer)0)
        {
        gW2EnvState = (i32)-1;
        return (i32)0;
        }
    w2Call0(env, (i32)1); // AddRef: kept
    gW2Env = env;
    gW2EnvState = (i32)2;
    for (i32 i = (i32)0; i < (i32)W2_MAXV; i = i + (i32)1)
        {
        if (gW2Id[i] >= (i32)0 && gW2Ctl[i] == (pointer)0 && gW2Host[i] != (pointer)0)
            {
            pointer h = w2Handler((i32)W2_CTL_DONE, i);
            w2CallPP(env, (i32)3, gW2Host[i], h); // CreateCoreWebView2Controller
            w2ReleaseH(h);
            }
        }
    return (i32)0;
    }
// A page asked for inside the controller-completed handler is overwritten by the controller's own
// first about:blank, so the first page goes from a timer, once the handler has returned.
void w2Settled(pointer hwnd, u32 msg, pointer idEvent, u32 time)
    {
    KillTimer((pointer)0, idEvent);
    for (i32 i = (i32)0; i < (i32)W2_MAXV; i = i + (i32)1)
        {
        if (gW2Id[i] >= (i32)0 && gW2View[i] != (pointer)0 && gW2Live[i] == (i32)0)
            {
            gW2Live[i] = (i32)1;
            w2Navigate(i);
            }
        }
    }
// Invoke for a controller: lock its view down, hook its events and size it; the page follows.
i32 w2CtlDone(pointer self_, i32 hr, pointer ctl)
    {
    i32 slot = w2SlotOf(self_);
    if (hr < (i32)0 || ctl == (pointer)0 || gW2Id[slot] < (i32)0)
        {
        return (i32)0;
        }
    w2Call0(ctl, (i32)1);
    gW2Ctl[slot] = ctl;
    pointer view = (pointer)0;
    w2CallP(ctl, (i32)25, (pointer)&view); // get_CoreWebView2
    gW2View[slot] = view;
    if (view == (pointer)0)
        {
        return (i32)0;
        }
    pointer st = (pointer)0;
    w2CallP(view, (i32)3, (pointer)&st); // get_Settings
    if (st != (pointer)0)
        {
        w2CallI(st, (i32)4, (i32)0);  // put_IsScriptEnabled
        w2CallI(st, (i32)6, (i32)0);  // put_IsWebMessageEnabled
        w2CallI(st, (i32)8, (i32)0);  // put_AreDefaultScriptDialogsEnabled
        w2CallI(st, (i32)10, (i32)0); // put_IsStatusBarEnabled
        w2CallI(st, (i32)12, (i32)0); // put_AreDevToolsEnabled
        w2CallI(st, (i32)14, (i32)0); // put_AreDefaultContextMenusEnabled
        w2CallI(st, (i32)16, (i32)0); // put_AreHostObjectsAllowed
        w2CallI(st, (i32)20, (i32)0); // put_IsBuiltInErrorPageEnabled
        w2Release(st);
        }
    i64 token = (i64)0;
    u16* all = w2Wide((u8*)"*");
    W2FnPI* filter = (W2FnPI*)w2Slot(view, (i32)57);
    filter(view, (pointer)all, (i32)0); // AddWebResourceRequestedFilter("*", ALL)
    free((pointer)all);
    pointer h = w2Handler((i32)W2_RESOURCE, slot);
    w2CallPP(view, (i32)55, h, (pointer)&token); // add_WebResourceRequested
    w2ReleaseH(h);
    h = w2Handler((i32)W2_NAV_START, slot);
    w2CallPP(view, (i32)7, h, (pointer)&token); // add_NavigationStarting
    w2ReleaseH(h);
    h = w2Handler((i32)W2_NAV_DONE, slot);
    w2CallPP(view, (i32)15, h, (pointer)&token); // add_NavigationCompleted
    w2ReleaseH(h);
    h = w2Handler((i32)W2_NEW_WINDOW, slot);
    w2CallPP(view, (i32)44, h, (pointer)&token); // add_NewWindowRequested
    w2ReleaseH(h);
    w2Bounds(slot);
    w2CallI(ctl, (i32)4, (i32)1); // put_IsVisible
    SetTimer((pointer)0, (pointer)0, (u32)0, (pointer)&w2Settled);
    return (i32)0;
    }
// Invoke for a resource request: data: and about: load; everything else gets an empty 403.
i32 w2Resource(pointer self_, pointer sender, pointer args)
    {
    pointer req = (pointer)0;
    w2CallP(args, (i32)3, (pointer)&req); // get_Request
    if (req == (pointer)0)
        {
        return (i32)0;
        }
    u16* wu = (u16*)0;
    w2CallP(req, (i32)3, (pointer)&wu); // get_Uri
    u8* uri = w2Utf8(wu);
    CoTaskMemFree((pointer)wu);
    w2Release(req);
    if (!w2Starts(uri, (u8*)"data:") && !w2Starts(uri, (u8*)"about:") && gW2Env != (pointer)0)
        {
        pointer resp = (pointer)0;
        u16* reason = w2Wide((u8*)"Blocked");
        u16* headers = w2Wide((u8*)"");
        W2FnPIPPP* make = (W2FnPIPPP*)w2Slot(gW2Env, (i32)4); // CreateWebResourceResponse
        make(gW2Env, (pointer)0, (i32)403, (pointer)reason, (pointer)headers, (pointer)&resp);
        free((pointer)reason);
        free((pointer)headers);
        if (resp != (pointer)0)
            {
            w2CallP(args, (i32)5, resp); // put_Response
            w2Release(resp);
            }
        }
    free((pointer)uri);
    return (i32)0;
    }
// Invoke for a navigation: only the page the toolkit loads; a user's click goes to the app.
i32 w2NavStart(pointer self_, pointer sender, pointer args)
    {
    i32 slot = w2SlotOf(self_);
    if (gW2Expect[slot] != (i32)0)
        {
        gW2Expect[slot] = (i32)0;
        i64 nid = (i64)0;
        w2CallP(args, (i32)9, (pointer)&nid); // get_NavigationId
        gW2NavId[slot] = nid;
        return (i32)0;
        }
    u16* wu = (u16*)0;
    w2CallP(args, (i32)3, (pointer)&wu); // get_Uri
    u8* uri = w2Utf8(wu);
    CoTaskMemFree((pointer)wu);
    i32 user = (i32)0;
    w2CallP(args, (i32)4, (pointer)&user); // get_IsUserInitiated
    w2CallI(args, (i32)8, (i32)1);         // put_Cancel
    if (user != (i32)0)
        {
        w2Link(slot, uri);
        }
    free((pointer)uri);
    return (i32)0;
    }
// Only the page's own navigation completing counts (the controller's first about:blank, or a
// navigation that was cancelled, can complete after the page was asked for).
i32 w2NavDone(pointer self_, pointer sender, pointer args)
    {
    i32 slot = w2SlotOf(self_);
    i64 nid = (i64)0;
    w2CallP(args, (i32)5, (pointer)&nid); // get_NavigationId
    if (gW2Expect[slot] == (i32)0 && nid == gW2NavId[slot])
        {
        gW2Loaded[slot] = (i32)1;
        if (gW2PrintJob[slot] != (i32)0)
            {
            w2StartPrint(slot);
            }
        }
    return (i32)0;
    }
// Invoke for a new window: refused; a user's target=_blank click goes to the app.
i32 w2NewWindow(pointer self_, pointer sender, pointer args)
    {
    i32 slot = w2SlotOf(self_);
    u16* wu = (u16*)0;
    w2CallP(args, (i32)3, (pointer)&wu); // get_Uri
    u8* uri = w2Utf8(wu);
    CoTaskMemFree((pointer)wu);
    i32 user = (i32)0;
    w2CallP(args, (i32)8, (pointer)&user); // get_IsUserInitiated
    w2CallI(args, (i32)6, (i32)1);         // put_Handled: no window
    if (user != (i32)0)
        {
        w2Link(slot, uri);
        }
    free((pointer)uri);
    return (i32)0;
    }
i32 w2ScriptDone(pointer self_, i32 hr, pointer json)
    {
    if (gW2ScriptOut != (u8*)0)
        {
        free((pointer)gW2ScriptOut);
        }
    gW2ScriptOut = w2Utf8((u16*)json);
    gW2ScriptDone = hr < (i32)0 ? (i32)-1 : (i32)1;
    return (i32)0;
    }

void w2Remove(i32 id);
void w2Make(i32 id, pointer host, i32 w, i32 h);
void w2Load(i32 id, u8* html);
i32 w2Available(void);
// ---- printing a page --------------------------------------------------------------------------
// A page printed (UXPrint.html) loads in a view of its own over a hidden window, under the same lock
// as any other; once it has loaded it goes to a PDF file (ICoreWebView2_7's PrintToPdf) or to the
// printer the print dialog chose (ICoreWebView2_16's Print, with the dialog's copies).  The job's end
// goes to the driver's hook, and the view and its window go once the completion handler has returned.
i32 gW2PrintJob[W2_MAXV];       // the UXPrint job a print view serves (0: not a print view)
u16* gW2PrintPdf[W2_MAXV];      // the PDF's path, or 0 for the printer
u16* gW2PrintName[W2_MAXV];     // the printer's name
i32 gW2PrintCopies[W2_MAXV];
i32 gW2PrintGone[W2_MAXV];      // finished: tear down from the timer
pointer gW2PrintHook;           // void (i32 job, i32 result)
typedef void W2PrintFn(i32 job, i32 result);
pointer w2QueryI(pointer obj, u8* iid)
    {
    pointer out = (pointer)0;
    if (obj == (pointer)0 || w2CallPP(obj, (i32)0, (pointer)iid, (pointer)&out) < (i32)0)
        {
        return (pointer)0;
        }
    return out;
    }
void w2PrintTeardown(pointer hwnd, u32 msg, pointer idEvent, u32 time)
    {
    KillTimer((pointer)0, idEvent);
    for (i32 i = (i32)0; i < (i32)W2_MAXV; i = i + (i32)1)
        {
        if (gW2PrintGone[i] != (i32)0)
            {
            gW2PrintGone[i] = (i32)0;
            pointer host = gW2Host[i];
            w2Remove(gW2Id[i]);
            if (host != (pointer)0)
                {
                DestroyWindow(host);
                }
            }
        }
    }
void w2PrintFinish(i32 slot, i32 result)
    {
    i32 job = gW2PrintJob[slot];
    if (job == (i32)0)
        {
        return;
        }
    gW2PrintJob[slot] = (i32)0;
    if (gW2PrintPdf[slot] != (u16*)0)
        {
        free((pointer)gW2PrintPdf[slot]);
        gW2PrintPdf[slot] = (u16*)0;
        }
    if (gW2PrintName[slot] != (u16*)0)
        {
        free((pointer)gW2PrintName[slot]);
        gW2PrintName[slot] = (u16*)0;
        }
    gW2PrintGone[slot] = (i32)1;
    SetTimer((pointer)0, (pointer)0, (u32)0, (pointer)&w2PrintTeardown);
    if (gW2PrintHook != (pointer)0)
        {
        W2PrintFn* f = (W2PrintFn*)gW2PrintHook;
        f(job, result);
        }
    }
void w2StartPrint(i32 slot)
    {
    i32 hr = (i32)-1;
    if (gW2PrintPdf[slot] != (u16*)0)
        {
        pointer v7 = w2QueryI(gW2View[slot], &gW2IidView7[0]);
        if (v7 != (pointer)0)
            {
            pointer hd = w2Handler((i32)W2_PDF_DONE, slot);
            W2FnPPP* f = (W2FnPPP*)w2Slot(v7, (i32)80); // PrintToPdf(path, settings, handler)
            hr = f(v7, (pointer)gW2PrintPdf[slot], (pointer)0, hd);
            w2ReleaseH(hd);
            w2Release(v7);
            }
        }
    else
        {
        pointer v16 = w2QueryI(gW2View[slot], &gW2IidView16[0]);
        pointer env6 = w2QueryI(gW2Env, &gW2IidEnv6[0]);
        pointer settings = (pointer)0;
        if (v16 != (pointer)0 && env6 != (pointer)0 && w2CallP(env6, (i32)14, (pointer)&settings) >= (i32)0) // CreatePrintSettings
            {
            pointer s2 = w2QueryI(settings, &gW2IidSettings2[0]);
            if (s2 != (pointer)0)
                {
                if (gW2PrintName[slot] != (u16*)0)
                    {
                    w2CallP(s2, (i32)44, (pointer)gW2PrintName[slot]); // put_PrinterName
                    }
                w2CallI(s2, (i32)34, gW2PrintCopies[slot] > (i32)0 ? gW2PrintCopies[slot] : (i32)1); // put_Copies
                pointer hd = w2Handler((i32)W2_PRINT_DONE, slot);
                hr = w2CallPP(v16, (i32)113, settings, hd); // Print(settings, handler)
                w2ReleaseH(hd);
                w2Release(s2);
                }
            w2Release(settings);
            }
        w2Release(env6);
        w2Release(v16);
        }
    if (hr < (i32)0)
        {
        w2PrintFinish(slot, (i32)-1);
        }
    }
i32 w2PdfDone(pointer self_, i32 hr, i32 ok)
    {
    w2PrintFinish(w2SlotOf(self_), hr >= (i32)0 && ok != (i32)0 ? (i32)1 : (i32)-1);
    return (i32)0;
    }
// status: 0 succeeded, 1 the printer is not available, 2 another error
i32 w2PrintDone(pointer self_, i32 hr, i32 status)
    {
    w2PrintFinish(w2SlotOf(self_), hr >= (i32)0 && status == (i32)0 ? (i32)1 : (i32)-1);
    return (i32)0;
    }

void w2Init(void)
    {
    if (gW2Inited != (i32)0)
        {
        return;
        }
    gW2Inited = (i32)1;
    for (i32 i = (i32)0; i < (i32)W2_MAXV; i = i + (i32)1)
        {
        gW2Id[i] = (i32)-1;
        }
    for (i32 k = (i32)0; k < (i32)W2_KINDS; k = k + (i32)1)
        {
        gW2Vtbl[k * (i32)4] = (pointer)&w2QI;
        gW2Vtbl[k * (i32)4 + (i32)1] = (pointer)&w2AddRef;
        gW2Vtbl[k * (i32)4 + (i32)2] = (pointer)&w2ReleaseH;
        }
    gW2Vtbl[(i32)W2_ENV_DONE * (i32)4 + (i32)3] = (pointer)&w2EnvDone;
    gW2Vtbl[(i32)W2_CTL_DONE * (i32)4 + (i32)3] = (pointer)&w2CtlDone;
    gW2Vtbl[(i32)W2_RESOURCE * (i32)4 + (i32)3] = (pointer)&w2Resource;
    gW2Vtbl[(i32)W2_NAV_START * (i32)4 + (i32)3] = (pointer)&w2NavStart;
    gW2Vtbl[(i32)W2_NAV_DONE * (i32)4 + (i32)3] = (pointer)&w2NavDone;
    gW2Vtbl[(i32)W2_NEW_WINDOW * (i32)4 + (i32)3] = (pointer)&w2NewWindow;
    gW2Vtbl[(i32)W2_SCRIPT_DONE * (i32)4 + (i32)3] = (pointer)&w2ScriptDone;
    gW2Vtbl[(i32)W2_PDF_DONE * (i32)4 + (i32)3] = (pointer)&w2PdfDone;
    gW2Vtbl[(i32)W2_PRINT_DONE * (i32)4 + (i32)3] = (pointer)&w2PrintDone;
    }

// ---- the loader ---------------------------------------------------------------------------------
// The runtime's folder, from EdgeUpdate's ClientState key: machine-wide (32-bit view, then native),
// then per-user.  0 when there is none.
i32 w2RuntimeDir(u8* out, u32 cap)
    {
    u8* key = (u8*)"Microsoft\\EdgeUpdate\\ClientState\\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}";
    u8* roots[3];
    roots[0] = (u8*)"SOFTWARE\\WOW6432Node\\";
    roots[1] = (u8*)"SOFTWARE\\";
    roots[2] = (u8*)"Software\\";
    for (i32 r = (i32)0; r < (i32)3; r = r + (i32)1)
        {
        u8* sub = UXStr.append(roots[r], key);
        u32 cb = cap;
        pointer hive = r < (i32)2 ? (pointer)0x80000002 : (pointer)0x80000001; // HKLM, HKCU
        if (RegGetValueA(hive, sub, (u8*)"EBWebView", (u32)2, (pointer)0, (pointer)out, (pointer)&cb) == (i32)0)
            {
            return (i32)1;
            }
        }
    return (i32)0;
    }
// Start the environment once (it arrives through w2EnvDone on this thread's message loop).
void w2StartEnvironment(void)
    {
    if (gW2EnvState != (i32)0)
        {
        return;
        }
    gW2EnvState = (i32)-1;
    CoInitializeEx((pointer)0, (u32)2); // COINIT_APARTMENTTHREADED
    u8 dir[1024];
    if (w2RuntimeDir(&dir[0], (u32)1024) == (i32)0)
        {
        return;
        }
    u8* dll = UXStr.append(&dir[0], (u8*)"\\EBWebView\\x64\\EmbeddedBrowserWebView.dll");
    pointer mod = LoadLibraryA(dll);
    if (mod == (pointer)0)
        {
        return;
        }
    W2CreateEnvFn* make = (W2CreateEnvFn*)GetProcAddress(mod, (u8*)"CreateWebViewEnvironmentWithOptionsInternal");
    if (make == (W2CreateEnvFn*)0)
        {
        return;
        }
    // the profile folder WebView2 requires: under LOCALAPPDATA (nothing is kept in it, as nothing
    // the page could store is allowed)
    u8 base[512];
    u32 n = GetEnvironmentVariableA((pointer) "LOCALAPPDATA", (pointer)&base[0], (u32)400);
    u8* data = n > (u32)0 ? UXStr.append(&base[0], (u8*)"\\UXKit") : UXStr.dup((u8*)".\\UXKit");
    CreateDirectoryA((pointer)data, (pointer)0);
    data = UXStr.append(data, (u8*)"\\WebView2");
    CreateDirectoryA((pointer)data, (pointer)0);
    u16* wdata = w2Wide(data);
    gW2EnvState = (i32)1;
    pointer h = w2Handler((i32)W2_ENV_DONE, (i32)-1);
    if (make((i32)1, (i32)0, (pointer)wdata, (pointer)0, h) < (i32)0)
        {
        gW2EnvState = (i32)-1;
        }
    w2ReleaseH(h);
    }

// ---- what the driver calls ----------------------------------------------------------------------
i32 w2Available(void)
    {
    u8 dir[1024];
    return w2RuntimeDir(&dir[0], (u32)1024);
    }
void w2SetLinkHook(pointer fn)
    {
    gW2LinkHook = fn;
    }
// A view for node id over host (a child window of its size).
void w2Make(i32 id, pointer host, i32 w, i32 h)
    {
    w2Init();
    i32 slot = w2SlotFor(id);
    if (slot < (i32)0)
        {
        slot = w2SlotFor((i32)-1);
        }
    if (slot < (i32)0)
        {
        return;
        }
    gW2Id[slot] = id;
    gW2Host[slot] = host;
    gW2W[slot] = w;
    gW2H[slot] = h;
    w2StartEnvironment();
    if (gW2EnvState == (i32)2)
        {
        pointer hd = w2Handler((i32)W2_CTL_DONE, slot);
        w2CallPP(gW2Env, (i32)3, host, hd);
        w2ReleaseH(hd);
        }
    }
void w2Resize(i32 id, i32 w, i32 h)
    {
    i32 slot = w2SlotFor(id);
    if (slot >= (i32)0)
        {
        gW2W[slot] = w;
        gW2H[slot] = h;
        w2Bounds(slot);
        }
    }
// Load html (already with its parts as data: addresses): now, or once the controller is ready.
void w2Load(i32 id, u8* html)
    {
    i32 slot = w2SlotFor(id);
    if (slot < (i32)0)
        {
        return;
        }
    if (gW2Pending[slot] != (u8*)0)
        {
        free((pointer)gW2Pending[slot]);
        }
    gW2Pending[slot] = UXStr.dup(html);
    w2Navigate(slot);
    }
void w2Remove(i32 id)
    {
    i32 slot = w2SlotFor(id);
    if (slot < (i32)0)
        {
        return;
        }
    if (gW2Ctl[slot] != (pointer)0)
        {
        w2Call0(gW2Ctl[slot], (i32)24); // Close
        w2Release(gW2View[slot]);
        w2Release(gW2Ctl[slot]);
        }
    gW2Ctl[slot] = (pointer)0;
    gW2View[slot] = (pointer)0;
    gW2Live[slot] = (i32)0;
    gW2Id[slot] = (i32)-1;
    gW2Host[slot] = (pointer)0;
    }

// Print html (already with its parts as data: addresses) as job: to the PDF at pdfPath, or (pdfPath 0)
// to the printer named, copies times.  false when no view slot or runtime is free; else the end goes to
// the print hook.
bool w2Print(i32 job, u8* html, u8* pdfPath, u8* printer, i32 copies, pointer hook)
    {
    if (w2Available() == (i32)0)
        {
        return false;
        }
    w2Init();
    i32 id = (i32)$40000000 + job; // above any view's handle * 4096 + node
    if (w2SlotFor((i32)-1) < (i32)0)
        {
        return false;
        }
    // a hidden window to hold it: a page the size of a printed one, never shown
    pointer host = CreateWindowExA((u32)0, (pointer)"STATIC", (pointer)"", (u32)$80000000, (i32)0, (i32)0, (i32)794, (i32)1123,
                                   (pointer)0, (pointer)0, GetModuleHandleA((pointer)0), (pointer)0); // WS_POPUP
    if (host == (pointer)0)
        {
        return false;
        }
    gW2PrintHook = hook;
    w2Make(id, host, (i32)794, (i32)1123);
    i32 slot = w2SlotFor(id);
    if (slot < (i32)0)
        {
        DestroyWindow(host);
        return false;
        }
    gW2PrintJob[slot] = job;
    gW2PrintPdf[slot] = pdfPath != (u8*)0 ? w2Wide(pdfPath) : (u16*)0;
    gW2PrintName[slot] = printer != (u8*)0 ? w2Wide(printer) : (u16*)0;
    gW2PrintCopies[slot] = copies;
    w2Load(id, html);
    return true;
    }

// ---- for the tests --------------------------------------------------------------------------------
void w2Pump(i32 ms)
    {
    MSG m;
    for (i32 t = (i32)0; t < ms; t = t + (i32)5)
        {
        while (PeekMessageA((pointer)&m, (pointer)0, (u32)0, (u32)0, (u32)1) != (i32)0)
            {
            TranslateMessage((pointer)&m);
            DispatchMessageA((pointer)&m);
            }
        Sleep((u32)5);
        }
    }
i32 w2Ready(i32 id)
    {
    i32 slot = w2SlotFor(id);
    return slot >= (i32)0 && gW2Live[slot] != (i32)0 ? (i32)1 : (i32)0;
    }
i32 w2Loaded(i32 id)
    {
    i32 slot = w2SlotFor(id);
    return slot >= (i32)0 ? gW2Loaded[slot] : (i32)0;
    }
// Give the web view the keyboard focus (the controller's MoveFocus, programmatic).
void w2Focus(i32 id)
    {
    i32 slot = w2SlotFor(id);
    if (slot >= (i32)0 && gW2Ctl[slot] != (pointer)0)
        {
        w2CallI(gW2Ctl[slot], (i32)12, (i32)0);
        }
    }
// Wait for the page, then run expr through the embedder (page script is off; ExecuteScript is the
// host's, which the page cannot reach).  The result is JSON (a string comes back quoted); 1, or 0.
i32 w2Eval(i32 id, u8* expr, u8* out, i32 cap)
    {
    out[0] = (u8)0;
    i32 slot = w2SlotFor(id);
    for (i32 t = (i32)0; t < (i32)200 && (slot < (i32)0 || gW2Loaded[slot] == (i32)0); t = t + (i32)1)
        {
        w2Pump((i32)50);
        slot = w2SlotFor(id);
        }
    if (slot < (i32)0 || gW2View[slot] == (pointer)0)
        {
        return (i32)0;
        }
    gW2ScriptDone = (i32)0;
    u16* w = w2Wide(expr);
    pointer h = w2Handler((i32)W2_SCRIPT_DONE, slot);
    w2CallPP(gW2View[slot], (i32)29, (pointer)w, h); // ExecuteScript
    w2ReleaseH(h);
    free((pointer)w);
    for (i32 t = (i32)0; t < (i32)200 && gW2ScriptDone == (i32)0; t = t + (i32)1)
        {
        w2Pump((i32)25);
        }
    if (gW2ScriptDone != (i32)1 || gW2ScriptOut == (u8*)0)
        {
        return (i32)0;
        }
    i32 i = (i32)0;
    while (gW2ScriptOut[i] != (u8)0 && i < cap - (i32)1)
        {
        out[i] = gW2ScriptOut[i];
        i = i + (i32)1;
        }
    out[i] = (u8)0;
    return (i32)1;
    }
