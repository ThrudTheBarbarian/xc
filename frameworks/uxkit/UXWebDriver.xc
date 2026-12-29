// UXWebDriver.xc — the web realization of UXViewDriver (doc/UXKit-WEB-BACKEND.md).
//
// The fourth backend.  Where GEM had the AES's OBJECT[] and Win32 kept a shadow
// tree beside real HWNDs, this driver keeps the SAME shadow tree — a flat node
// array in linear memory, ported from UXWin32Driver — and draws everything onto
// a per-window canvas through the UXWeb.h.xc host imports.  Zero JS crossings
// for the entire structural half (§0); the host surface is the window group,
// the eight drawing primitives, and the ring.
//
// The run loop is the design's §3: the module runs in a Worker and the three
// blocking methods block on the loader's SAB ring (_xt_ring_wait).  Nothing
// here touches shared memory beyond that ring — one worker running the whole
// toolkit is single-threaded xtc (§3.1), and the atomic-ARC question stays
// unasked.
//
// Deliberately NOT here yet, each with its milestone in §5: menus (web-menu),
// alertRun across the ring (web-alert — returns the default for now, which the
// protocol permits), the <input> field overlay (web-field — editText's engine
// below covers ASCII), native panels (hasNative* answer false and the toolkit
// panels take over), and drag tracking (web-scroll).
#import <Stdio.xc>
#import "UXViewDriver.xc"
#import "UXFileIO.xc"    // openFile reads the file to hand the browser its bytes
#import "UXMenu.xc"        // uxMenuWillOpen / uxMenuPicked: the menu hooks this driver calls
#import "UXNotifier.xc" // ux_notify_permission / ux_notify_opened: the page answers through them
#import "UXCamera.xc"   // ux_camera_event: the page's frames and refusals
#import "UXStrings.xc"  // gUXSystemLanguages: read at boot
#import "UXWeb.h.xc"
#import "RunLoop.xc"    // the worker never returns to the host, so its timers run from nextEvent
#import "UXCanvasGraphics.xc"
#import "UXGeometry.xc"
#import "UXEvent.xc"
#import "UXLibc.xc"
#import "UXPopUpButton.xc" // runPopupMenu reads the peer's items and applies the page's pick
#import "UXTextView.xc"    // a contenteditable on the page edits it
#import "UXHTMLView.xc"    // a sandboxed <iframe> on the page shows it
#import "UXPrint.xc"       // printing, through a frame of the same kind
#import "UXSpellCheck.xc"  // the on-device web spell checker (#1523)
#import "Bundle.xc"       // the spelling dictionary fetched and cached by Foundation (#1769)
#import "Data.xc"
#import "NotificationCenter.xc"
#import "Array.xc"

// The draw-seam callbacks (call_indirect through a declared signature — the
// funcref-table rule in §4: these signatures ARE the ABI, and nothing casts
// an fn to a data pointer).
typedef void UXWebContentFn(i32 handle, i32 wx, i32 wy, i32 ww, i32 wh, pointer ud);
typedef i32 UXWebUserDrawFn(pointer tree, i32 obj, pointer ud);

// ── the shadow tree ─────────────────────────────────────────────────────────
// One node per view; identical shape to W32Node minus the native-control HWND
// (the web overlays come later, through structSetPeer, per §2).
struct WebNode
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
    pointer peer;
    } struct WebTree
    {
    WebNode* nodes;
    i32 count;
    i32 cap;
    i32 win; // the window it is realized into (realizeTree), for page overlays
    }

    // A field editor: the app's buffer, capacity, optional validation — the same
    // record the Win32 driver keeps, driven by the same edit engine below.
    struct WebField
    {
    u8* buf;
    i32 cap;
    u8* valid;
    u8* place;
    i32 secure;
    i32 sensitive;
    }

// ── driver state ────────────────────────────────────────────────────────────
#define UXWEB_MAXW 64
    i32 gWebNative;        // §10 native-object counter (live windows)
i32 gWebLive[UXWEB_MAXW];  // handle -> live flag (JS mints handles 1..)
i32 gWebDirty[UXWEB_MAXW]; // handle -> needs-repaint flag
i32 gWebLineOn[UXWEB_MAXW];     // handle -> a connection's line is up (UXWindow.showLine)
i32 gWebLineV[UXWEB_MAXW * 8];  // handle * 8: x0 y0 x1 y1, then the framed rect
i16 gWebDirtyR[256];       // handle -> accumulated dirty rect (x,y,w,h per handle)
i32 gWebCw[UXWEB_MAXW];    // handle -> reported content size (scroll range)
i32 gWebCh[UXWEB_MAXW];
i32 gWebSx[UXWEB_MAXW]; // handle -> scroll offset (the toolkit owns it: §5 web-scroll)
i32 gWebSy[UXWEB_MAXW];
i32 gWebWinW[UXWEB_MAXW];    // handle -> the width it opened at (a sheet centres on it)
i32 gWebSheetOf[UXWEB_MAXW]; // a sheet's parent handle (UXWindow.openSheet), or 0
i32 ux_web_notify(i32 op, i32 n, u8* title, u8* body); // UXNotifier: 0 perm, 1 post, 2 remove, 3 badge
i32 ux_web_notify_ask(void);
i32 ux_web_camera_open(i32 facing); // UXCamera: getUserMedia on the page; ring type 27 says what follows
i32 ux_web_camera_frame(u8* buf, i32 cap, i32* w, i32* h);
i32 ux_web_languages(u8* buf, i32 cap); // navigator.languages, comma-separated; its length
i32 ux_web_clip_items(u8* text, u8* html, u8* png, i32 npng); // a copy of several kinds, written by the page
i32 ux_web_clip_set(u8* s);              // the page's navigator.clipboard.writeText (UXPasteboard.general)
i32 ux_web_clip_private(i32 on);        // the page's inputs cut, copy and paste through a store of its own
i32 ux_web_dark(void);                  // prefers-color-scheme: dark (1), as the page has it
i32 ux_web_reduced_motion(void);        // prefers-reduced-motion: reduce (1), as the page has it
void ux_web_camera_close(void);
Array<String>* gWebNotifyIds; // the notifications posted, by the number the page knows them by
i32 gWebWinX[UXWEB_MAXW]; // handle -> its origin on the canvas.  Drawing offsets by it, so a
i32 gWebWinY[UXWEB_MAXW]; // pointer point (canvas coords) has it subtracted before it reaches a view.
pointer gWebContentFn[UXWEB_MAXW];
pointer gWebContentUd[UXWEB_MAXW];
bool gWebPressed;     // the primary button is down: a move is a drag, not a hover
bool gWebKeys;        // the page script sends keys (ring 21), so the loader's raw keyCodes (4, 5) are not used
bool gWebDragEnded; // a release read while gathering a drag step's moves: the next step ends the drag
bool gWebDragging;    // a modal drag is running (trackDragStep): paint invalidations at once, since
                      // the run loop is parked and no tick will arrive to present them
i32 gWebFront;      // topmost window (single canvas z-order, JS composites)
pointer gWebUserFn; // the per-view draw callback
pointer gWebUserUd;
UXCanvasGraphics* gWebGfx; // the one context, bound per paint
UXCanvasGraphics* gWebGfxOff; // UXView.renderAt's, bound per view into the offscreen canvas
i32 gWebDrawOX;            // draw-origin offset for a scrolled subtree paint
i32 gWebDrawOY;
i32 gWebBooted;
Array* gWebTextViews; // the UXTextViews with an editor on the page
Array* gWebHtmlViews; // the UXHTMLViews with a frame on the page

bool gWebDarkKnown; // the page has reported the appearance (ring type 29): gWebDark is it
i32 gWebDark;
bool gWebMotionKnown; // the page has reported prefers-reduced-motion (ring type 41): gWebMotion is it
i32 gWebMotion;
i32 gWebSpellConfigured; // UXSpelling.setWebDictionary asked for a dictionary
i32 gWebSpellState;      // 0 loading, 1 ready, -1 failed
Data* gWebSpellData;     // the dictionary bytes once loaded (owned until the next request)
i32 gWebSpellSeq;        // ignores a superseded request's answer
String* gWebSpellLang;   // the dictionary's language: its ignored and learned words are kept under it
i32 gWebSpellExtraId;    // the saved-words request in flight (ring type 47's id), 0 none
i32 gWebSpellDictOk;     // the dictionary request's answer: 0 loading, 1 loaded, -1 failed

class UXWebDriver : Object<UXViewDriver>
    {

    void init(void)
        {
        }

    // a copy reaches other apps through the page's clipboard; the browser has no synchronous read, so
    // there is no clipboardText here and a paste reads the app's own pasteboard
    bool clipboardSetText(u8* s)
        {
        return ux_web_clip_set(s) != (i32)0;
        }
    // a copy of several kinds (text, HTML, a PNG) reaches other apps as one ClipboardItem; nothing is read
    Data* clipOutText;
    Data* clipOutHtml;
    Data* clipOutPng;
    bool clipboardWriteBegin(void)
        {
        clipOutText = (Data*)0;
        clipOutHtml = (Data*)0;
        clipOutPng = (Data*)0;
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
    bool clipboardWriteEnd(void)
        {
        u8* t = clipOutText != (Data*)0 ? UXStr.cstr(clipOutText) : (u8*)0;
        u8* h = clipOutHtml != (Data*)0 ? UXStr.cstr(clipOutHtml) : (u8*)0;
        bool ok = ux_web_clip_items(t, h, clipOutPng != (Data*)0 ? clipOutPng.bytes() : (u8*)0,
                                    clipOutPng != (Data*)0 ? (i32)clipOutPng.length() : (i32)0) != (i32)0;
        if (t != (u8*)0)
            {
            delete t;
            }
        if (h != (u8*)0)
            {
            delete h;
            }
        clipOutText = (Data*)0;
        clipOutHtml = (Data*)0;
        clipOutPng = (Data*)0;
        return ok;
        }
    // A clipboard of the app's own (UXPasteboard.setGeneral): the page's text inputs and text views cut,
    // copy and paste through a store of the page's while it is on.  What they copy comes back here (ring
    // types 43 and 44) into gWebClipText; what the app writes goes to the page (ux_web_clip_set).
    bool clipboardSetPrivate(bool on)
        {
        gWebClipPriv = on;
        self.clipKeep((u8*)0, (i32)0);
        return ux_web_clip_private(on ? (i32)1 : (i32)0) != (i32)0;
        }
    void clipboardPrivateSetText(u8* s)
        {
        u8* t = s != (u8*)0 ? s : (u8*)"";
        i32 n = (i32)0;
        while (t[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        self.clipKeep(t, n);
        ux_web_clip_set(t);
        }
    u8* clipboardPrivateText(void)
        {
        return gWebClipText;
        }
    i32 clipboardPrivateChangeCount(void)
        {
        return gWebClipCount;
        }
    void clipKeep(u8* t, i32 n)
        {
        if (gWebClipText != (u8*)0)
            {
            free((pointer)gWebClipText);
            gWebClipText = (u8*)0;
            }
        if (t != (u8*)0)
            {
            gWebClipText = (u8*)malloc((u32)(n + (i32)1));
            for (i32 k = (i32)0; k < n; k = k + (i32)1)
                {
                gWebClipText[k] = t[k];
                }
            gWebClipText[n] = (u8)0;
            }
        gWebClipCount = gWebClipCount + (i32)1;
        }
    // The page's input copied (ring type 43: the UTF-8 length; 44: an offset and twenty bytes)
    void clipTextBegin(i32 len)
        {
        if (gWebClipIn != (u8*)0)
            {
            free((pointer)gWebClipIn);
            }
        gWebClipIn = (u8*)malloc((u32)((len < (i32)0 ? (i32)0 : len) + (i32)1));
        gWebClipInLen = len < (i32)0 ? (i32)0 : len;
        gWebClipInGot = (i32)0;
        if (gWebClipInLen == (i32)0)
            {
            self.clipKeep(gWebClipIn, (i32)0);
            }
        }
    void clipTextPiece(i32* r)
        {
        if (gWebClipIn == (u8*)0)
            {
            return;
            }
        i32 off = r[1];
        for (i32 k = (i32)0; k < (i32)20; k = k + (i32)1)
            {
            i32 at = off + k;
            if (at >= gWebClipInLen)
                {
                break;
                }
            gWebClipIn[at] = (u8)((r[(i32)2 + k / (i32)4] >> ((k % (i32)4) * (i32)8)) & (i32)$FF);
            gWebClipInGot = gWebClipInGot + (i32)1;
            }
        if (gWebClipInGot >= gWebClipInLen)
            {
            self.clipKeep(gWebClipIn, gWebClipInLen);
            free((pointer)gWebClipIn);
            gWebClipIn = (u8*)0;
            }
        }
    bool appearanceIsDark(void)
        {
        return (gWebDarkKnown ? gWebDark : ux_web_dark()) != (i32)0;
        }
    // the browser's prefers-reduced-motion (the system's Reduce Motion, as the browser passes it on)
    bool reducedMotion(void)
        {
        return (gWebMotionKnown ? gWebMotion : ux_web_reduced_motion()) != (i32)0;
        }
    // ---- boot / windows ------------------------------------------------------
    bool boot(i32* screenW, i32* screenH)
        {
        if (gWebBooted == (i32)0)
            {
            gWebGfx = new UXCanvasGraphics();
            gWebNative = (i32)0;
            gWebFront = (i32)0;
            gWebDragging = false;
            gWebBooted = (i32)1;
            }
        bool ok = ux_boot(screenW, screenH) != (i32)0;
        // the system's preferred languages (navigator.languages), for UXStrings.preferredLanguages
        u8* langs = new u8[(u32)256];
        if (ux_web_languages(langs, (i32)256) > (i32)0)
            {
            gUXSystemLanguages = String.withCString(langs);
            }
        delete langs;
        return ok;
        }

    i32 windowCreate(i32 x, i32 y, i32 w, i32 h)
        {
        i32 hh = ux_win_create(x, y, w, h);
        if (hh <= (i32)0 || hh >= (i32)UXWEB_MAXW)
            {
            return (i32)0;
            }
        gWebLive[hh] = (i32)1;
        gWebDirty[hh] = (i32)0;
        gWebCw[hh] = (i32)0;
        gWebCh[hh] = (i32)0;
        gWebSx[hh] = (i32)0;
        gWebSy[hh] = (i32)0;
        gWebWinX[hh] = x;
        gWebWinY[hh] = y;
        gWebContentFn[hh] = (pointer)0;
        gWebContentUd[hh] = (pointer)0;
        // a handle is reused once its window closes: nothing of the last one's may carry over
        gWebWinW[hh] = w;
        gWebSheetOf[hh] = (i32)0;
        gWebLineOn[hh] = (i32)0;
        for (i32 k = (i32)0; k < (i32)8; k = k + (i32)1)
            {
            gWebLineV[hh * (i32)8 + k] = (i32)0;
            }
        gWebNative = gWebNative + (i32)1;
        return hh;
        }
    void windowSetContent(i32 handle, pointer fn, pointer ud)
        {
        gWebContentFn[handle] = fn;
        gWebContentUd[handle] = ud;
        }
    // A sheet: in front of its parent, centred on it and at its top, as a sheet comes out of a title
    // bar; input goes to the front window only, so the parent takes none until the sheet closes.
    void windowMakeSheet(i32 handle, i32 parent, i32 style)
        {
        if (handle > (i32)0 && handle < (i32)UXWEB_MAXW && parent > (i32)0 && parent < (i32)UXWEB_MAXW && gWebLive[parent] != (i32)0)
            {
            gWebSheetOf[handle] = parent;
            }
        }
    void windowOpen(i32 handle, i32 x, i32 y, i32 w, i32 h)
        {
        i32 ox = x;
        i32 oy = y;
        i32 sp = gWebSheetOf[handle];
        if (sp > (i32)0 && gWebLive[sp] != (i32)0)
            {
            ox = gWebWinX[sp] + (gWebWinW[sp] - w) / (i32)2;
            ox = ox > (i32)0 ? ox : (i32)0;
            oy = gWebWinY[sp];
            gWebWinX[handle] = ox;
            gWebWinY[handle] = oy;
            }
        gWebWinW[handle] = w;
        ux_win_open(handle, ox, oy, w, h);
        gWebFront = handle;
        self.windowInvalidate(handle);
        }
    void windowDestroy(i32 handle)
        {
        if (gWebLive[handle] == (i32)0)
            {
            return;
            }
        self.textViewsGone(handle);
        self.htmlViewsGone(handle);
        ux_win_destroy(handle);
        gWebLive[handle] = (i32)0;
        gWebDirty[handle] = (i32)0;
        gWebContentFn[handle] = (pointer)0;
        if (gWebFront == handle)
            {
            gWebFront = (i32)0;
            }
        gWebNative = gWebNative - (i32)1;
        // a sheet hands the front back to its parent
        i32 sp = gWebSheetOf[handle];
        gWebSheetOf[handle] = (i32)0;
        if (sp > (i32)0 && gWebLive[sp] != (i32)0)
            {
            gWebFront = sp;
            self.windowInvalidate(sp);
            }
        }

    void windowSetTitle(i32 handle, u8* s)
        {
        ux_win_set_title(handle, s);
        }
    // ---- notifications (UXNotifier): the page's Notification and the app badge ----------------
    i32 notifyNumber(u8* ident)
        {
        if (gWebNotifyIds == (Array<String>*)0)
            {
            gWebNotifyIds = new Array();
            }
        for (u32 k = (u32)0; k < gWebNotifyIds.count(); k = k + (u32)1)
            {
            if (((String* ?)gWebNotifyIds.get(k)).equals(String.withCString(ident)))
                {
                return (i32)k;
                }
            }
        gWebNotifyIds.add(String.withCString(ident));
        return (i32)gWebNotifyIds.count() - (i32)1;
        }
    i32 notifyPermission(void)
        {
        return ux_web_notify((i32)0, (i32)0, (u8*)0, (u8*)0);
        }
    i32 notifyRequest(void)
        {
        return ux_web_notify_ask();
        }
    i32 notifyPost(u8* ident, u8* title, u8* body)
        {
        return ux_web_notify((i32)1, self.notifyNumber(ident), title, body);
        }
    void notifyRemove(u8* ident)
        {
        ux_web_notify((i32)2, self.notifyNumber(ident), (u8*)0, (u8*)0);
        }
    i32 notifyBadge(i32 n)
        {
        return ux_web_notify((i32)3, n, (u8*)0, (u8*)0);
        }
    // UXWorkspace.openFile: a page has no apps of its own, so the browser downloads the file (under
    // its own name, as the MIME type), and the user opens it from there.
    i32 openFile(u8* path, u8* mime)
        {
        Data* d = UXFileIO.read(path);
        if (d == (Data*)0)
            {
            return (i32)0;
            }
        u8* name = path;
        i32 k = (i32)0;
        while (path[k] != (u8)0)
            {
            if (path[k] == (u8)'/')
                {
                name = path + k + (i32)1;
                }
            k = k + (i32)1;
            }
        ux_web_download(name, mime, d.bytes(), (i32)d.length());
        return (i32)1;
        }
    // UXWorkspace.openURL: the page opens a new window with no opener.
    i32 openURL(u8* url)
        {
        return ux_web_open_url(url);
        }
    // UXKit's own file store on the web (UXFileIO): ux_web_browser.js's store of files by path.
    i32 storeOpen(u8* path, u8* mode)
        {
        return ux_web_file_open(path, mode);
        }
    i32 storeRead(i32 handle, u8* buf, u32 n)
        {
        return ux_web_file_read(handle, buf, n);
        }
    i32 storeWrite(i32 handle, u8* buf, u32 n)
        {
        return ux_web_file_write(handle, buf, n);
        }
    void storeClose(i32 handle)
        {
        ux_web_file_close(handle);
        }
    i32 storeSize(u8* path)
        {
        return ux_web_file_size(path);
        }
    // The camera: the page's getUserMedia, sampled into a canvas; ring type 27 for each frame or refusal.
    i32 cameraOpen(i32 facing)
        {
        return ux_web_camera_open(facing);
        }
    i32 cameraFrame(u8* buf, i32 cap, i32* w, i32* h)
        {
        return ux_web_camera_frame(buf, cap, w, h);
        }
    void cameraClose(void)
        {
        ux_web_camera_close();
        }
    // no chrome equivalent (as Win32)
    void windowSetSubtitle(i32 handle, u8* s)
        {
        }
    void windowSetInfo(i32 handle, u8* s)
        {
        }
    // An AudioBuffer per sound; the browser mixes them.
    bool audioPlay(i16* pcm, i32 frames, i32 rate)
        {
        return ux_audio_play(pcm, frames, rate) != (i32)0;
        }
    // The page's favicon.
    bool appSetIcon(u8* data, i32 w, i32 h, i32 format)
        {
        return ux_app_set_icon(data, w, h, format) != (i32)0;
        }
    void windowSetIcon(i32 handle, u8* slice)
        {
        }
    void windowSetModified(i32 handle, bool m)
        {
        }
    void windowOrderFront(i32 handle)
        {
        ux_win_order_front(handle);
        gWebFront = handle;
        }

    void windowContentSize(i32 handle, i32 w, i32 h)
        {
        gWebCw[handle] = w;
        gWebCh[handle] = h;
        }
    i32 windowScrollX(i32 handle)
        {
        return gWebSx[handle];
        }
    i32 windowScrollY(i32 handle)
        {
        return gWebSy[handle];
        }
    void windowSetScroll(i32 handle, i32 x, i32 y)
        {
        gWebSx[handle] = x;
        gWebSy[handle] = y;
        self.windowInvalidate(handle);
        }
    void windowContentGeometry(i32 handle, i32* w, i32* h)
        {
        ux_win_geometry(handle, w, h);
        }
    // the window's region of the canvas composed as the page shows it, GL views under the 2-D layer;
    // a repaint still pending for the window is made first, as the next frame would show it
    // ---- accessibility: an ARIA layer over the canvas (ux_web_page.js), a live region for announcements
    bool accWantsAll(void)
        {
        return true; // nothing is native here: a plain button is read only if it is listed
        }
    void accSync(i32 handle, pointer items)
        {
        Array* a = (Array*)items;
        u8* j = UXStr.dup((u8*)"[");
        bool first = true;
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            {
            UXAccItem* it = (UXAccItem*)a.get(i);
            if (it.hidden)
                {
                continue; // nothing is native here: left out is just not listed
                }
            u8* role = UXWebDriver.ariaRole(it);
            u8* words = it.label != (u8*)0 ? it.label : it.text;
            u8* e = UXStr.dup(first ? (u8*)"{" : (u8*)",{");
            first = false;
            e = UXWebDriver.jnum(e, (u8*)"\"x\":", it.x);
            e = UXWebDriver.jnum(e, (u8*)",\"y\":", it.y);
            e = UXWebDriver.jnum(e, (u8*)",\"w\":", it.w);
            e = UXWebDriver.jnum(e, (u8*)",\"h\":", it.h);
            e = UXWebDriver.jstr(e, (u8*)",\"role\":", role);
            e = UXWebDriver.jstr(e, (u8*)",\"label\":", words);
            e = UXWebDriver.jstr(e, (u8*)",\"desc\":", it.hint);
            e = UXWebDriver.jstr(e, (u8*)",\"value\":", it.value);
            e = UXWebDriver.jstr(e, (u8*)",\"roledesc\":", it.role == (i32)UX_ROLE_ALERT && it.roleDescription == (u8*)0 ? (u8*)0 : it.roleDescription);
            u8* closed = UXStr.append(e, (u8*)"}");
            free((pointer)e);
            u8* nj = UXStr.append(j, closed);
            free((pointer)j);
            free((pointer)closed);
            j = nj;
            }
        u8* done = UXStr.append(j, (u8*)"]");
        free((pointer)j);
        ux_web_acc(handle, gWebWinX[handle], gWebWinY[handle], done);
        free((pointer)done);
        }
    // Tooltips: everything here is drawn on the canvas, so every region goes to the page, which shows
    // the words under the pointer as the canvas's title (the browser's own tooltip, after its delay).
    void toolTipsSync(i32 handle, pointer regions)
        {
        Array* a = (Array*)regions;
        u8* j = UXStr.dup((u8*)"[");
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            {
            UXToolTipRegion* r = (UXToolTipRegion*)a.get(i);
            u8* e = UXStr.dup(i == (u32)0 ? (u8*)"{" : (u8*)",{");
            e = UXWebDriver.jnum(e, (u8*)"\"x\":", r.x);
            e = UXWebDriver.jnum(e, (u8*)",\"y\":", r.y);
            e = UXWebDriver.jnum(e, (u8*)",\"w\":", r.w);
            e = UXWebDriver.jnum(e, (u8*)",\"h\":", r.h);
            e = UXWebDriver.jstr(e, (u8*)",\"t\":", r.text);
            u8* closed = UXStr.append(e, (u8*)"}");
            free((pointer)e);
            u8* nj = UXStr.append(j, closed);
            free((pointer)j);
            free((pointer)closed);
            j = nj;
            }
        u8* done = UXStr.append(j, (u8*)"]");
        free((pointer)j);
        ux_web_tips(handle, gWebWinX[handle], gWebWinY[handle], done);
        free((pointer)done);
        }
    void accAnnounce(i32 handle, u8* text)
        {
        ux_web_announce(text);
        }
    // The ARIA role for an item: its UX_ROLE_, else what its kind is.
    static u8* ariaRole(UXAccItem* it)
        {
        i32 r = it.role;
        if (r == (i32)UX_ROLE_BUTTON) { return (u8*)"button"; }
        if (r == (i32)UX_ROLE_TEXT) { return (u8*)"text"; }
        if (r == (i32)UX_ROLE_IMAGE) { return (u8*)"img"; }
        if (r == (i32)UX_ROLE_HEADING) { return (u8*)"heading"; }
        if (r == (i32)UX_ROLE_ALERT) { return (u8*)"alert"; }
        if (r == (i32)UX_ROLE_GROUP || r == (i32)UX_ROLE_CUSTOM) { return (u8*)"group"; }
        i32 k = it.kind;
        if (k == (i32)UXKindButton) { return (u8*)"button"; }
        if (k == (i32)UXKindCheckbox) { return (u8*)"checkbox"; }
        if (k == (i32)UXKindRadio) { return (u8*)"radio"; }
        if (k == (i32)UXKindField) { return (u8*)"textbox"; }
        if (k == (i32)UXKindPopup) { return (u8*)"combobox"; }
        return (u8*)"text";
        }
    // e + key + the number (e is freed)
    static u8* jnum(u8* e, u8* key, i32 v)
        {
        u8* n = UXStr.fromInt(v);
        u8* a = UXStr.append(e, key);
        u8* b = UXStr.append(a, n);
        free((pointer)e);
        free((pointer)a);
        free((pointer)n);
        return b;
        }
    // e + key + the string as JSON (null for none; quotes, backslashes and controls escaped; e is freed)
    static u8* jstr(u8* e, u8* key, u8* s)
        {
        u8* a = UXStr.append(e, key);
        free((pointer)e);
        if (s == (u8*)0)
            {
            u8* b = UXStr.append(a, (u8*)"null");
            free((pointer)a);
            return b;
            }
        i32 n = (i32)0;
        while (s[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        u8* q = (u8*)malloc((u32)(n * 6 + 3));
        i32 o = (i32)0;
        q[o] = (u8)34;
        o = o + (i32)1;
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            u8 c = s[i];
            if (c == (u8)34 || c == (u8)92)
                {
                q[o] = (u8)92;
                q[o + (i32)1] = c;
                o = o + (i32)2;
                }
            else if (c < (u8)32)
                {
                q[o] = (u8)32; // a control character reads as a space
                o = o + (i32)1;
                }
            else
                {
                q[o] = c;
                o = o + (i32)1;
                }
            }
        q[o] = (u8)34;
        q[o + (i32)1] = (u8)0;
        u8* b = UXStr.append(a, q);
        free((pointer)a);
        free((pointer)q);
        return b;
        }
    i32 windowSnapshot(i32 handle, i32 x, i32 y, i32 w, i32 h, u32* out)
        {
        self.webPresent(handle);
        return ux_web_snapshot(handle, x, y, w, h, out);
        }

    // ---- invalidation: accumulate, consolidate on present (§3.2) -------------
    // No canvas calls here — a dirty box and a flag.  The paint happens in
    // webPresent, once, under the consolidated clip: on the page that is the
    // requestAnimationFrame tick arriving through the ring; a headless test
    // calls webPresent itself, which is the same discipline the Win32 tests
    // apply through UpdateWindow.
    void windowInvalidateRect(i32 handle, i32 x, i32 y, i32 w, i32 h)
        {
        if (gWebLive[handle] == (i32)0)
            {
            return;
            }
        i32 s = handle * (i32)4;
        if (gWebDirty[handle] == (i32)0)
            {
            gWebDirtyR[s] = (i32)x;
            gWebDirtyR[s + (i32)1] = (i32)y;
            gWebDirtyR[s + (i32)2] = (i32)w;
            gWebDirtyR[s + (i32)3] = (i32)h;
            gWebDirty[handle] = (i32)1;
            }
        else
            {
            i32 x0 = (i32)gWebDirtyR[s];
            i32 y0 = (i32)gWebDirtyR[s + (i32)1];
            i32 x1 = x0 + (i32)gWebDirtyR[s + (i32)2];
            i32 y1 = y0 + (i32)gWebDirtyR[s + (i32)3];
            if (x < x0)
                {
                x0 = x;
                }
            if (y < y0)
                {
                y0 = y;
                }
            if (x + w > x1)
                {
                x1 = x + w;
                }
            if (y + h > y1)
                {
                y1 = y + h;
                }
            gWebDirtyR[s] = (i32)x0;
            gWebDirtyR[s + (i32)1] = (i32)y0;
            gWebDirtyR[s + (i32)2] = (i32)(x1 - x0);
            gWebDirtyR[s + (i32)3] = (i32)(y1 - y0);
            }
        // A modal drag parks the run loop, so no tick will come to present this damage: paint it now,
        // or a rubber band would not appear until the release.
        if (gWebDragging)
            {
            self.webPresent(handle);
            }
        }
    void windowInvalidate(i32 handle)
        {
        i32 w = (i32)0;
        i32 h = (i32)0;
        if (gWebLive[handle] == (i32)0)
            {
            return;
            }
        ux_win_geometry(handle, &w, &h);
        gWebDirty[handle] = (i32)0; // full window supersedes any box
        self.windowInvalidateRect(handle, (i32)0, (i32)0, w, h);
        }
    // One consolidated repaint of one window: target, clip, content callback,
    // present.  The content callback is the neutral ux_window_draw, which walks
    // the view tree and comes back through treeDraw/beginViewDraw below.
    void webPresent(i32 handle)
        {
        if (gWebLive[handle] == (i32)0 || gWebDirty[handle] == (i32)0)
            {
            return;
            }
        if (gWebContentFn[handle] == (pointer)0)
            {
            gWebDirty[handle] = (i32)0;
            return;
            }
        i32 s = handle * (i32)4;
        // the backdrop goes down under the damage alone: the rest of the window keeps what it shows
        ux_gfx_target(handle);
        ux_clip((i32)gWebDirtyR[s], (i32)gWebDirtyR[s + (i32)1],
                (i32)gWebDirtyR[s + (i32)2], (i32)gWebDirtyR[s + (i32)3]);
        ux_backdrop((i32)gWebDirtyR[s], (i32)gWebDirtyR[s + (i32)1],
                    (i32)gWebDirtyR[s + (i32)2], (i32)gWebDirtyR[s + (i32)3]);
        UXWebContentFn* f = (UXWebContentFn*)gWebContentFn[handle];
        i32 w = (i32)0;
        i32 h = (i32)0;
        ux_win_geometry(handle, &w, &h);
        f(handle, (i32)0, (i32)0, w, h, gWebContentUd[handle]);
        ux_clip_end();
        if (gWebLineOn[handle] != (i32)0)
            {
            self.drawLine(handle); // above everything the window drew
            }
        ux_present(handle);
        gWebDirty[handle] = (i32)0;
        }
    // A connection's line, over the whole window: the S-curve, a frame round the target, a dot at
    // the pointer.  showLine marks the window dirty, so the old line is painted out with it.
    void windowLine(i32 handle, i32 on, i32 x0, i32 y0, i32 x1, i32 y1, i32 hx, i32 hy, i32 hw, i32 hh)
        {
        if (handle <= (i32)0 || handle >= (i32)UXWEB_MAXW)
            {
            return;
            }
        i32 b = handle * (i32)8;
        gWebLineV[b] = x0;
        gWebLineV[b + (i32)1] = y0;
        gWebLineV[b + (i32)2] = x1;
        gWebLineV[b + (i32)3] = y1;
        gWebLineV[b + (i32)4] = hx;
        gWebLineV[b + (i32)5] = hy;
        gWebLineV[b + (i32)6] = hw;
        gWebLineV[b + (i32)7] = hh;
        gWebLineOn[handle] = on;
        self.windowInvalidate(handle);
        }
    void drawLine(i32 handle)
        {
        i32* L = &gWebLineV[handle * (i32)8];
        i32 ops[24];
        i32 n = (i32)0;
        if (L[6] > (i32)0 && L[7] > (i32)0)
            {
            i32 rx = L[4] - (i32)1;
            i32 ry = L[5] - (i32)1;
            i32 rw = L[6] + (i32)2;
            i32 rh = L[7] + (i32)2;
            ops[0] = (i32)UXSTROKE_MOVE; ops[1] = rx; ops[2] = ry;
            ops[3] = (i32)UXSTROKE_LINE; ops[4] = rx + rw; ops[5] = ry;
            ops[6] = (i32)UXSTROKE_LINE; ops[7] = rx + rw; ops[8] = ry + rh;
            ops[9] = (i32)UXSTROKE_LINE; ops[10] = rx; ops[11] = ry + rh;
            ops[12] = (i32)UXSTROKE_CLOSE;
            ux_stroke_ops(&ops[0], (i32)13, (double)2.0, (i32)0, (i32)0, (i32*)0, (i32)0, (i32)0, (i32)38, (i32)115, (i32)242, (i32)255);
            }
        i32 dx = L[2] - L[0];
        i32 ad = dx < (i32)0 ? (i32)0 - dx : dx;
        i32 k = ad / (i32)2 > (i32)30 ? ad / (i32)2 : (i32)30;
        i32 dir = dx < (i32)0 ? (i32)-1 : (i32)1;
        ops[0] = (i32)UXSTROKE_MOVE; ops[1] = L[0]; ops[2] = L[1];
        ops[3] = (i32)UXSTROKE_CURVE; ops[4] = L[0] + dir * k; ops[5] = L[1];
        ops[6] = L[2] - dir * k; ops[7] = L[3]; ops[8] = L[2]; ops[9] = L[3];
        n = (i32)10;
        ux_stroke_ops(&ops[0], n, (double)2.0, (i32)1, (i32)1, (i32*)0, (i32)0, (i32)0, (i32)38, (i32)115, (i32)242, (i32)255);
        ux_fill_circle(L[2], L[3], (i32)3, (i32)38, (i32)115, (i32)242);
        }
    void webPresentAll(void)
        {
        for (i32 i = (i32)1; i < (i32)UXWEB_MAXW; i = i + (i32)1)
            {
            if (gWebLive[i] != (i32)0)
                {
                self.webPresent(i);
                }
            }
        }

    // ---- native panels: none yet — the toolkit-drawn fallbacks take over -----
    // The page's open dialog and the browser's file picker, where there is a page to show them
    // (the worker run loop); elsewhere UXOpenPanel draws its own.
    bool hasNativeFileOpen(void)
        {
        return ux_web_has_page() != (i32)0;
        }
    // no native save dialog here: UXSavePanel draws UXKit's own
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
    // Saving on the web IS the browser's download: there is no place to choose, so the save
    // "dialog" names the file and the write (UXFileIO) hands it to the browser, which may ask
    // where itself.  Where there is no page, UXSavePanel draws its own.
    bool hasNativeFileSave(void)
        {
        return ux_web_has_page() != (i32)0;
        }
    i32 fileSave(u8* prompt, u8* startDir, u8* defaultName, u8* out, i32 outCap)
        {
        u8* name = defaultName != (u8*)0 && defaultName[0] != (u8)0 ? defaultName : (u8*)"untitled";
        i32 n = (i32)0;
        while (name[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        if (n + (i32)2 > outCap)
            {
            return (i32)0;
            }
        out[0] = (u8)47; // "/" + the name: a path in the shim's store
        for (i32 i = (i32)0; i <= n; i = i + (i32)1)
            {
            out[i + (i32)1] = name[i];
            }
        return (i32)1;
        }
    // The page shows its dialog; the picked file's token comes back through the ring as type 15
    // (0: cancelled), and input meanwhile is discarded, as a modal does.  The shim then pulls the
    // file into its store and gives its path.
    i32 fileOpen(u8* prompt, u8* startDir, u8* out, i32 outCap)
        {
        if (ux_web_file_open_show(prompt != (u8*)0 ? prompt : (u8*)"Open a file") == (i32)0)
            {
            return (i32)0;
            }
        i32 r[8];
        i32 token = (i32)-1;
        while (token < (i32)0)
            {
            _xt_ring_wait((i32)-1);
            while (token < (i32)0 && _xt_ring_read(&r[0]) >= (i32)0)
                {
                if (r[0] == (i32)15)
                    {
                    token = r[1];
                    }
                }
            }
        if (token == (i32)0)
            {
            return (i32)0;
            }
        return ux_web_file_take(token, out, outCap);
        }
    // The page's colour dialog, which holds the browser's own <input type=color>, where there is a
    // page (the worker run loop); the answer comes back through the ring as type 16 (a = 1 chosen,
    // 0 cancelled; then r, g, b), and input meanwhile is discarded, as a modal does.
    bool hasNativeColorPicker(void)
        {
        return ux_web_has_page() != (i32)0;
        }
    i32 pickColor(i32 r, i32 g, i32 b, i32* outR, i32* outG, i32* outB)
        {
        if (ux_web_color_show(r, g, b) == (i32)0)
            {
            return (i32)0;
            }
        i32 e[8];
        bool done = false;
        while (!done)
            {
            _xt_ring_wait((i32)-1);
            while (!done && _xt_ring_read(&e[0]) >= (i32)0)
                {
                done = e[0] == (i32)16;
                }
            }
        if (e[1] == (i32)0)
            {
            return (i32)0;
            }
        outR[0] = e[2];
        outG[0] = e[3];
        outB[0] = e[4];
        return (i32)1;
        }
    bool hasNativeFontPicker(void)
        {
        return false;
        }
    i32 pickFont(u8* inFamily, i32 inSize, i32 inBold, i32 inItalic,
                 u8* outFamily, i32 outCap, i32* outSize, i32* outBold, i32* outItalic)
        {
        return (i32)0;
        }
    i32 listDir(u8* path, u8* out, i32 outCap)
        {
        return (i32)-1;
        }
    i32 fileDelete(u8* path)
        {
        return (i32)0;
        }
    i32 fileRename(u8* src, u8* dst)
        {
        return (i32)0;
        }
    i32 fileCopy(u8* src, u8* dst)
        {
        return (i32)0;
        }

    // ---- time / zone ---------------------------------------------------------
    i32 nowMs(void)
        {
        return time_ms();
        }
    // The fine clock is the coarse one in microseconds: this backend's clock has no more
    // resolution than a millisecond, and inventing bits that are not there would make a
    // frame-time measurement look precise on a backend where it is not.
    i32 nowUs(void)
        {
        return time_ms() * (i32)1000;
        }
    void nowUTC(i32* out7)
        {
        ux_now_utc(out7);
        }
    i32 localOffsetMinutes(void)
        {
        return ux_tz_offmin();
        }

    // ---- settings (localStorage) ---------------------------------------------
    bool settingGet(u8* domain, u8* key, u8* out, i32 cap)
        {
        return ux_setting_get(domain, key, out, cap) != (i32)0;
        }
    bool settingSet(u8* domain, u8* key, u8* value)
        {
        return ux_setting_set(domain, key, value) != (i32)0;
        }
    bool settingRemove(u8* domain, u8* key)
        {
        return ux_setting_remove(domain, key) != (i32)0;
        }

    // ---- text measurement ----------------------------------------------------
    i32 textWidth(u8* s, i32 size)
        {
        return ux_text_width(s, (u8*)"", size, (i32)0, (i32)0);
        }
    i32 textWidthStyled(u8* s, u8* family, i32 size, bool bold, bool italic)
        {
        return self.textWidthWeight(s, family, size,
                                    bold ? (i32)UXWEIGHT_SEMIBOLD : (i32)UXWEIGHT_NORMAL, italic);
        }
    i32 textWidthWeight(u8* s, u8* family, i32 size, i32 weight, bool italic)
        {
        return ux_text_width_weight(s, family, size, weight, italic ? (i32)1 : (i32)0);
        }
    i32 textAscent(u8* family, i32 size, i32 weight, bool italic)
        {
        return ux_text_ascent(family, size, weight, italic ? (i32)1 : (i32)0);
        }

    // ---- popup / fonts -------------------------------------------------------
    // The popup's list on the page (ux_web_page.js shows it at the button): the items, the current
    // choice and where, as JSON.  The answer is asynchronous, as AppKit's and Win32's are: this returns
    // -1 now, and the pick comes back through the ring as type 10 (a = the token, b = the item), which
    // applies it to this popup and fires it.  One popup is open at a time; a token from an earlier
    // one is ignored.
    UXPopUpButton* gWebPopup;
    i32 gWebPopupToken;
    // The text field the page is editing in a real <input> (the worker run loop): its token, and
    // the UTF-8 text arriving through the ring (types 12, 13) before it is applied.
    UXTextField* gWebField;
    i32 gWebFieldToken;
    u8* gWebFieldIn;
    i32 gWebFieldInLen;
    i32 gWebFieldInGot;
    u8* gWebFieldShown; // the text the page's <input> has, as far as this side knows
    // A clipboard of the app's own (clipboardSetPrivate): on, its text (what the page's inputs copied
    // last, or the app wrote), its change count, and a copy arriving through the ring (types 43, 44).
    pointer gWebFieldEd; // the editor (WebField) of the field the page's <input> is over
    bool gWebClipPriv;
    u8* gWebClipText;
    i32 gWebClipCount;
    u8* gWebClipIn;
    i32 gWebClipInLen;
    i32 gWebClipInGot;
    // A field gains the keyboard: ask the page to put a real <input> over it, for IME, selection and
    // a mobile keyboard, which a canvas cannot give.  It loses it: take the input away.
    void fieldOverlay(WebTree* t, i32 obj, WebField* f, bool begin)
        {
        UXTextField* tf = (UXTextField* ?)(Object*)t.nodes[obj].peer;
        if (!begin)
            {
            if (gWebField != (UXTextField*)0 && gWebField == tf)
                {
                ux_field_overlay_hide(gWebFieldToken);
                gWebField = (UXTextField*)0;
                gWebFieldEd = (pointer)0;
                }
            return;
            }
        if (tf == (UXTextField*)0 || t.win == (i32)0)
            {
            return;
            }
        i32 ax = (i32)0;
        i32 ay = (i32)0;
        i32 aw = (i32)0;
        i32 ah = (i32)0;
        self.structAbsFrame((pointer)t, obj, &ax, &ay, &aw, &ah);
        gWebFieldToken = gWebFieldToken + (i32)1;
        // secure: 1 masked, 2 sensitive (the page's input then takes no spellcheck, correction or completion),
        // 4 its owner hears Up, Down, Escape and Backspace at the start (UXTextField.setOnKey),
        // 8 a number: a numeric on-screen keyboard and no correction (UXTextField.setDigits)
        if (ux_field_overlay_show(t.win, gWebFieldToken, ax, ay, aw, ah, f.buf,
                                  f.secure | (f.sensitive != (i32)0 ? (i32)2 : (i32)0) | (tf.wantsKeys() ? (i32)4 : (i32)0) |
                                      (tf.digits ? (i32)8 : (i32)0), f.cap) != (i32)0)
            {
            gWebField = tf;
            gWebFieldEd = (pointer)f;
            self.noteFieldShown(f.buf);
            // its placeholder too, shown by the input while it is empty, as the drawn field shows it
            ux_field_set_placeholder(gWebFieldToken, f.place != (u8*)0 ? f.place : (u8*)"");
            }
        }
    // The selection of the field the page's <input> is over (code points); 0 for any other field
    bool webFieldIs(i32 handle, i32 node)
        {
        if (gWebField == (UXTextField*)0 || gWebField.owner == (UXViewTree*)0)
            {
            return false;
            }
        return gWebField.owner.winHandle == handle && (i32)gWebField.index == node;
        }
    i32 fieldGetSelection(pointer ed, i32 handle, i32 node, i32* start, i32* length)
        {
        return self.webFieldIs(handle, node) ? ux_field_selection(gWebFieldToken, start, length) : (i32)0;
        }
    // The field's text set from code while the page's <input> is up: there now, not at the next frame,
    // so a selection set after it is set in the new text.  1 when the input's text changed, 2 when it
    // had it already, 0 when the field has no input here (it is drawn: the frame shows it).
    i32 fieldSetText(pointer ed, i32 handle, i32 node, u8* text)
        {
        if (!self.webFieldIs(handle, node) || text == (u8*)0)
            {
            return (i32)0;
            }
        if (gWebFieldShown != (u8*)0 && UXStr.same(gWebFieldShown, text))
            {
            return (i32)2;
            }
        self.noteFieldShown(text);
        ux_field_set_text(gWebFieldToken, text);
        return (i32)1;
        }
    // The field made the first responder from code: the page's <input> over it (put there, focused, as
    // its editing began) has the keyboard, not the canvas.
    void fieldFocus(pointer ed, i32 handle, i32 node)
        {
        if (self.webFieldIs(handle, node))
            {
            ux_field_focus(gWebFieldToken);
            }
        }
    i32 fieldSetSelection(pointer ed, i32 handle, i32 node, i32 start, i32 length)
        {
        return self.webFieldIs(handle, node) ? ux_field_set_selection(gWebFieldToken, start, length) : (i32)0;
        }
    i32 fieldReplaceSelection(pointer ed, i32 handle, i32 node, u8* text)
        {
        if (!self.webFieldIs(handle, node) || ux_field_replace_selection(gWebFieldToken, text) == (i32)0)
            {
            return (i32)0;
            }
        // the page did it; its change comes back through the ring later, so take the text now, as the
        // other platforms have it at once (the ring's copy is then the same and changes nothing)
        i32 cap = (i32)gWebField.cap;
        u8* b = (u8*)malloc((u32)(cap + (i32)1));
        i32 n = ux_field_text(gWebFieldToken, b, cap);
        if (n >= (i32)0)
            {
            b[n < cap ? n : cap - (i32)1] = (u8)0;
            self.applyFieldText(b);
            }
        free((pointer)b);
        return (i32)1;
        }
    void noteFieldShown(u8* s)
        {
        if (gWebFieldShown != (u8*)0)
            {
            free((pointer)gWebFieldShown);
            }
        gWebFieldShown = UXStr.dup(s != (u8*)0 ? s : (u8*)"");
        }
    // The page's text for the field: a change only when it differs from what the field has.
    void applyFieldText(u8* s)
        {
        if (gWebField == (UXTextField*)0)
            {
            return;
            }
        self.noteFieldShown(s);
        if (UXStr.same(gWebField.text(), s))
            {
            return;
            }
        gWebField.setText(s);
        gWebField.fieldDidChange();
        }
    // The field's text set from code while the page's <input> is up: show it there too.
    void syncFieldShown(UXTextField* tf, u8* buf)
        {
        if (tf == (UXTextField*)0 || tf != gWebField || buf == (u8*)0)
            {
            return;
            }
        if (gWebFieldShown != (u8*)0 && UXStr.same(gWebFieldShown, buf))
            {
            return;
            }
        self.noteFieldShown(buf);
        ux_field_set_text(gWebFieldToken, buf);
        }
    // The page's <input> changed: its whole text, as UTF-8 in 20-byte pieces (four bytes to an int).
    void fieldTextBegin(i32 token, i32 len)
        {
        if (token != gWebFieldToken || len < (i32)0)
            {
            return;
            }
        if (gWebFieldIn != (u8*)0)
            {
            free((pointer)gWebFieldIn);
            }
        gWebFieldIn = (u8*)malloc((u32)(len + (i32)1));
        gWebFieldInLen = len;
        gWebFieldInGot = (i32)0;
        if (len == (i32)0)
            {
            self.fieldTextApply();
            }
        }
    void fieldTextPiece(i32* r)
        {
        if (r[1] != gWebFieldToken || gWebFieldIn == (u8*)0)
            {
            return;
            }
        i32 off = r[2];
        for (i32 k = (i32)0; k < (i32)20; k = k + (i32)1)
            {
            i32 at = off + k;
            if (at >= gWebFieldInLen)
                {
                break;
                }
            gWebFieldIn[at] = (u8)((r[(i32)3 + k / (i32)4] >> ((k % (i32)4) * (i32)8)) & (i32)$FF);
            gWebFieldInGot = gWebFieldInGot + (i32)1;
            }
        if (gWebFieldInGot >= gWebFieldInLen)
            {
            self.fieldTextApply();
            }
        }
    void fieldTextApply(void)
        {
        if (gWebField == (UXTextField*)0 || gWebFieldIn == (u8*)0)
            {
            return;
            }
        gWebFieldIn[gWebFieldInLen] = (u8)0;
        self.applyFieldText(gWebFieldIn);
        free((pointer)gWebFieldIn);
        gWebFieldIn = (u8*)0;
        }
    i32 runPopupMenu(pointer peer, i32 x, i32 y)
        {
        UXPopUpButton* p = (UXPopUpButton* ?)(Object*)peer; // through Object*, so the cast is checked
        if (p == (UXPopUpButton*)0 || p.nativeItemCount() <= (i32)0)
            {
            return (i32)-1;
            }
        gWebPopup = p;
        gWebPopupToken = gWebPopupToken + (i32)1;
        UXRect f = p.absoluteFrame();
        gWebMenuLen = (i32)0;
        self.menuPutRaw((u8*)"{\"token\":");
        self.menuPutRaw(UXStr.fromInt(gWebPopupToken));
        self.menuPutRaw((u8*)",\"x\":");
        self.menuPutRaw(UXStr.fromInt(x));
        self.menuPutRaw((u8*)",\"y\":");
        self.menuPutRaw(UXStr.fromInt(y));
        self.menuPutRaw((u8*)",\"w\":");
        self.menuPutRaw(UXStr.fromInt((i32)f.w));
        self.menuPutRaw((u8*)",\"selected\":");
        self.menuPutRaw(UXStr.fromInt(p.nativeSelected()));
        self.menuPutRaw((u8*)",\"items\":[");
        for (i32 i = (i32)0; i < p.nativeItemCount(); i = i + (i32)1)
            {
            if (i > (i32)0)
                {
                self.menuPutRaw((u8*)",");
                }
            self.menuPutStr(p.nativeItemTitle(i));
            }
        self.menuPutRaw((u8*)"]}");
        ux_popup_open(gWebMenuBuf, gWebMenuLen);
        return (i32)-1;
        }
    // A context menu (UXMenu.popUp) on the page's list at (x, y): as the popup's, with separators and
    // disabled items; the pick comes back as ring type 10 with this menu's token, to uxMenuPicked.
    i32 gWebCtxToken;
    void menuPopUpAsync(i32 handle, pointer titles, pointer flags, i32 n, i32 x, i32 y)
        {
        u8** tt = (u8**)titles;
        i32* ff = (i32*)flags;
        gWebPopupToken = gWebPopupToken + (i32)1;
        gWebCtxToken = gWebPopupToken;
        gWebPopup = (UXPopUpButton*)0;
        gWebMenuLen = (i32)0;
        self.menuPutRaw((u8*)"{\"token\":");
        self.menuPutRaw(UXStr.fromInt(gWebCtxToken));
        self.menuPutRaw((u8*)",\"x\":");
        self.menuPutRaw(UXStr.fromInt(x));
        self.menuPutRaw((u8*)",\"y\":");
        self.menuPutRaw(UXStr.fromInt(y));
        self.menuPutRaw((u8*)",\"w\":160,\"selected\":-1,\"menu\":true,\"flags\":[");
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            if (i > (i32)0)
                {
                self.menuPutRaw((u8*)",");
                }
            self.menuPutRaw(UXStr.fromInt(ff[i]));
            }
        self.menuPutRaw((u8*)"],\"items\":[");
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            if (i > (i32)0)
                {
                self.menuPutRaw((u8*)",");
                }
            self.menuPutStr((ff[i] & (i32)1) != (i32)0 || tt[i] == (u8*)0 ? (u8*)"" : tt[i]);
            }
        self.menuPutRaw((u8*)"]}");
        ux_popup_open(gWebMenuBuf, gWebMenuLen);
        }
    // The curated web-safe set (§2): what drawTextFont is later handed verbatim.
    i32 fontFamilyCount(void)
        {
        return (i32)4;
        }
    i32 fontFamilyName(i32 idx, u8* out, i32 cap)
        {
        u8* name = (u8*)0;
        if (idx == (i32)0)
            {
            name = (u8*)"system-ui";
            }
        else if (idx == (i32)1)
            {
            name = (u8*)"Georgia";
            }
        else if (idx == (i32)2)
            {
            name = (u8*)"Courier New";
            }
        else if (idx == (i32)3)
            {
            name = (u8*)"Arial";
            }
        else
            {
            return (i32)-1;
            }
        i32 i = (i32)0;
        while (name[i] != (u8)0 && i < cap - (i32)1)
            {
            out[i] = name[i];
            i = i + (i32)1;
            }
        out[i] = (u8)0;
        return i;
        }

    // ---- the shadow tree (ported from UXWin32Driver) -------------------------
    pointer structNew(void)
        {
        WebTree* t = (WebTree*)malloc((u32)sizeof(WebTree));
        t.cap = (i32)16;
        t.count = (i32)0;
        t.win = (i32)0;
        t.nodes = (WebNode*)calloc((u32)t.cap, (u32)sizeof(WebNode));
        return (pointer)t;
        }
    void structFree(pointer h)
        {
        if (h == (pointer)0)
            {
            return;
            }
        WebTree* t = (WebTree*)h;
        if (t.nodes != (WebNode*)0)
            {
            free((pointer)t.nodes);
            }
        free(h);
        }
    // no .rsc on the web
    void structAdopt(pointer h, pointer t, i32 n)
        {
        }
    pointer structObjects(pointer h)
        {
        return h;
        }
    i32 structLength(pointer h)
        {
        return ((WebTree*)h).count;
        }

    void structGrow(pointer h, i32 want)
        {
        WebTree* t = (WebTree*)h;
        if (want <= t.cap)
            {
            return;
            }
        i32 cap = t.cap;
        while (cap < want)
            {
            cap = cap * (i32)2;
            }
        t.nodes = (WebNode*)realloc((pointer)t.nodes, (u32)cap * (u32)sizeof(WebNode));
        t.cap = cap;
        }
    i32 structAppend(pointer h, i32 kind, i32 x, i32 y, i32 w, i32 ht)
        {
        WebTree* t = (WebTree*)h;
        self.structGrow(h, t.count + (i32)1);
        i32 i = t.count;
        WebNode* n = &t.nodes[i];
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
        n.peer = (pointer)0;
        t.count = i + (i32)1;
        return i;
        }
    void structAddChild(pointer h, i32 parent, i32 child)
        {
        WebNode* t = ((WebTree*)h).nodes;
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
        WebNode* t = ((WebTree*)h).nodes;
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
        }
    void structFinalise(pointer h)
        {
        }

    void structSetFrame(pointer h, i32 i, i32 x, i32 y, i32 w, i32 ht)
        {
        WebNode* n = &((WebTree*)h).nodes[i];
        n.x = (i32)x;
        n.y = (i32)y;
        n.w = (i32)w;
        n.h = (i32)ht;
        }
    void structFrame(pointer h, i32 i, i32* x, i32* y, i32* w, i32* ht)
        {
        WebNode* n = &((WebTree*)h).nodes[i];
        x[0] = (i32)n.x;
        y[0] = (i32)n.y;
        w[0] = (i32)n.w;
        ht[0] = (i32)n.h;
        }
    void structSetHidden(pointer h, i32 i, i32 on)
        {
        ((WebTree*)h).nodes[i].hidden = (i32)on;
        }
    i32 structIsHidden(pointer h, i32 i)
        {
        return (i32)((WebTree*)h).nodes[i].hidden;
        }
    void structSetEnabled(pointer h, i32 i, i32 on)
        {
        ((WebTree*)h).nodes[i].enabled = (i32)on;
        }
    i32 structIsEnabled(pointer h, i32 i)
        {
        return (i32)((WebTree*)h).nodes[i].enabled;
        }
    void structSetSelected(pointer h, i32 i, i32 on)
        {
        ((WebTree*)h).nodes[i].selected = (i32)on;
        }
    i32 structIsSelected(pointer h, i32 i)
        {
        return (i32)((WebTree*)h).nodes[i].selected;
        }
    void structSetClips(pointer h, i32 i, i32 on)
        {
        ((WebTree*)h).nodes[i].clips = (i32)on;
        }
    void structSetClipShape(pointer h, i32 i, i32 radius, i32 inset)
        {
        ((WebTree*)h).nodes[i].clipR = (i32)radius;
        ((WebTree*)h).nodes[i].clipIn = (i32)inset;
        }
    void structSetSpec(pointer h, i32 i, pointer spec)
        {
        ((WebTree*)h).nodes[i].spec = spec;
        }
    void structSetPeer(pointer h, i32 i, pointer peer)
        {
        ((WebTree*)h).nodes[i].peer = peer;
        }
    // A peer's view taken out of the window for good: its editor or frame on the page goes, and the
    // lists that kept the view let it go.  A GL view stays (its surface is keyed on the node and made
    // with the tree), so its view is kept.
    i32 structNodeGone(pointer h, i32 i)
        {
        WebTree* t = (WebTree*)h;
        if (i < (i32)0 || i >= t.count || t.nodes[i].kind == (i32)UXKindGLView)
            {
            return (i32)0;
            }
        Object* peer = (Object*)t.nodes[i].peer;
        UXTextView* tv = (UXTextView* ?)peer;
        if (tv != (UXTextView*)0 && tv.isNative())
            {
            ux_tv_remove(tv.nativeWin, tv.nativeNode);
            if (gWebTextViews != (Array*)0)
                {
                for (u32 k = gWebTextViews.count(); k > (u32)0; k = k - (u32)1)
                    {
                    if ((UXTextView* ?)gWebTextViews.get(k - (u32)1) == tv)
                        {
                        gWebTextViews.removeAt(k - (u32)1);
                        }
                    }
                }
            tv.nativeGone();
            }
        UXHTMLView* hv = (UXHTMLView* ?)peer;
        if (hv != (UXHTMLView*)0 && hv.isNative())
            {
            ux_html_remove(hv.nativeWin, hv.nativeNode);
            if (gWebHtmlViews != (Array*)0)
                {
                for (u32 k = gWebHtmlViews.count(); k > (u32)0; k = k - (u32)1)
                    {
                    if ((UXHTMLView* ?)gWebHtmlViews.get(k - (u32)1) == hv)
                        {
                        gWebHtmlViews.removeAt(k - (u32)1);
                        }
                    }
                }
            hv.nativeGone();
            }
        if (gWebField != (UXTextField*)0 && (Object*)gWebField == peer)
            {
            ux_field_overlay_hide(gWebFieldToken);
            gWebField = (UXTextField*)0;
            gWebFieldEd = (pointer)0;
            }
        t.nodes[i].peer = (pointer)0;
        return (i32)1;
        }
    // Node i used again for a new view (UXViewTree.recycle gave it back once its view was freed): any
    // native widget left there is taken down as structNodeGone does, and the node starts again as
    // structAppend makes it.  The tree has already taken it out of its parent and its children out of
    // it; a node still linked, or one structNodeGone keeps (a GL view's surface), is not used again.
    i32 structReuse(pointer h, i32 i, i32 kind, i32 x, i32 y, i32 w, i32 ht)
        {
        WebTree* t = (WebTree*)h;
        if (i < (i32)0 || i >= t.count || t.nodes[i].parent != (i32)-1 || t.nodes[i].head != (i32)-1)
            {
            return (i32)0;
            }
        if (self.structNodeGone(h, i) != (i32)1)
            {
            return (i32)0;
            }
        i32 count = t.count;
        t.count = i; // structAppend makes the node at t.count
        self.structAppend(h, kind, x, y, w, ht);
        t.count = count;
        return (i32)1;
        }
    // the neutral layer lays the web out
    void structSetAutoresize(pointer h, i32 i, i32 mask)
        {
        }
    bool driverAutoresizes(void)
        {
        return false;
        }
    void structSetSelectable(pointer h, i32 i, i32 on)
        {
        ((WebTree*)h).nodes[i].selectable = (i32)on;
        }
    void structSetEditable(pointer h, i32 i, i32 on)
        {
        ((WebTree*)h).nodes[i].editable = (i32)on;
        }

    void treeOffset(pointer tree, i32 obj, i32* ax, i32* ay)
        {
        ax[0] = (i32)0;
        ay[0] = (i32)0;
        }
    void structAbsFrame(pointer h, i32 i, i32* x, i32* y, i32* w, i32* ht)
        {
        WebNode* t = ((WebTree*)h).nodes;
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

    // Deepest visible node whose absolute rect contains (px,py), or -1.
    i32 hitOne(WebNode* t, i32 i, i32 ox, i32 oy, i32 px, i32 py)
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
        i32 best = inside != (i32)0 ? i : (i32)-1;
        i32 c = t[i].head;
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
        return self.hitOne(((WebTree*)tree).nodes, start, (i32)0, (i32)0, x, y);
        }

    // ---- painting ------------------------------------------------------------
    void treeSetUserDraw(pointer fn, pointer ud)
        {
        gWebUserFn = fn;
        gWebUserUd = ud;
        }
    // UXKindShield is NOT realized here: this backend puts native widgets on
    // screen, so a press on one is consumed before the toolkit sees it, and a
    // design surface (an editor canvas whose clicks select rather than operate)
    // would not yet work.  Nothing in-tree needs it on this backend today.  To
    // close it, mirror the AppKit driver: a bare native view above the controls
    // that forwards its press to the toolkit in content coordinates, then check
    // it the way appkit-shield does -- with a REAL injected press, because the
    // only question is what the platform does with it.
    // DOM overlays come later (§2)
    // ---- the text view (UXTextView): a contenteditable on the page ---------------------------------
    // Each UXKindTextView node gets an editor over its rect once there is a page to put it on, and
    // the editor follows the node's frame and visibility on every pass.  Without a page (the Node
    // rig) the view stays the toolkit's own, drawn on the canvas.
    // whether node i is still in the tree: its parents reach the root (a removed view's node is unlinked)
    bool attached(WebTree* t, i32 i)
        {
        i32 p = i;
        for (i32 guard = (i32)0; p >= (i32)0 && guard < t.count; guard = guard + (i32)1)
            {
            if (p == (i32)0)
                {
                return true;
                }
            p = (i32)t.nodes[p].parent;
            }
        return false;
        }
    void realizeTextViews(i32 handle, WebTree* t)
        {
        if (ux_tv_available() == (i32)0)
            {
            return;
            }
        // an editor whose view has left the tree (a document's text block removed) goes from the page
        if (gWebTextViews != (Array*)0)
            {
            Array* keep = new Array();
            for (u32 k = (u32)0; k < gWebTextViews.count(); k = k + (u32)1)
                {
                UXTextView* old = (UXTextView* ?)gWebTextViews.get(k);
                if (old == (UXTextView*)0)
                    {
                    continue;
                    }
                bool here = old.nativeWin != handle
                            || (old.nativeNode >= (i32)0 && old.nativeNode < t.count && (Object*)t.nodes[old.nativeNode].peer == (Object*)old
                                && self.attached(t, old.nativeNode));
                if (here)
                    {
                    keep.add(old);
                    }
                else
                    {
                    ux_tv_remove(handle, old.nativeNode);
                    }
                }
            gWebTextViews = keep;
            }
        for (i32 i = (i32)0; i < t.count; i = i + (i32)1)
            {
            if (t.nodes[i].kind != (i32)UXKindTextView || !self.attached(t, i))
                {
                continue;
                }
            UXTextView* tv = (UXTextView* ?)(Object*)t.nodes[i].peer;
            if (tv == (UXTextView*)0)
                {
                continue;
                }
            i32 ax = (i32)0;
            i32 ay = (i32)0;
            i32 w = (i32)0;
            i32 hh = (i32)0;
            self.structAbsFrame((pointer)t, i, &ax, &ay, &w, &hh);
            i32 hidden = (i32)0;
            for (i32 p = i; p >= (i32)0; p = (i32)t.nodes[p].parent)
                {
                if (t.nodes[p].hidden != (i32)0)
                    {
                    hidden = (i32)1;
                    }
                }
            // not native yet, or re-attached at another node (a document's undo putting a text block
            // back): its old editor went with its old node, so it gets one here
            if (!tv.isNative() || tv.nativeWin != handle || tv.nativeNode != i)
                {
                ux_tv_make(handle, i, ax, ay, w, hh, hidden);
                if (gWebTextViews == (Array*)0)
                    {
                    gWebTextViews = new Array();
                    }
                bool listed = false;
                for (u32 k = (u32)0; k < gWebTextViews.count(); k = k + (u32)1)
                    {
                    listed = listed || (UXTextView* ?)gWebTextViews.get(k) == tv;
                    }
                if (!listed)
                    {
                    gWebTextViews.add(tv); // once: a re-attached view is already listed
                    }
                tv.nativeAttach(handle, i);
                // its caret's edges reported when its delegate takes them (a document's text block)
                bool edges = false;
                if (tv.delegate != (UXTextViewDelegate*)0)
                    {
                    callback ef bool(UXTextView * v, i32 e) = &tv.delegate.textViewEdge;
                    if (ef)
                        {
                        edges = true;
                        }
                    }
                ux_tv_set_edges(handle, i, edges ? (i32)1 : (i32)0);
                }
            else
                {
                ux_tv_frame(handle, i, ax, ay, w, hh, hidden);
                }
            }
        }
    UXTextView* textViewWithId(i32 id)
        {
        if (gWebTextViews == (Array*)0)
            {
            return (UXTextView*)0;
            }
        for (u32 k = (u32)0; k < gWebTextViews.count(); k = k + (u32)1)
            {
            UXTextView* tv = (UXTextView* ?)gWebTextViews.get(k);
            if (tv != (UXTextView*)0 && tv.nativeWin * (i32)4096 + tv.nativeNode == id)
                {
                return tv;
                }
            }
        return (UXTextView*)0;
        }
    // ---- the HTML view (UXHTMLView): a sandboxed <iframe> on the page ----------------------------
    // Like the text view: each UXKindHTMLView node gets a frame over its rect once there is a page,
    // and the frame follows the node.  Without a page the view draws the page's text.
    void realizeHtmlViews(i32 handle, WebTree* t)
        {
        if (ux_tv_available() == (i32)0)
            {
            return;
            }
        for (i32 i = (i32)0; i < t.count; i = i + (i32)1)
            {
            if (t.nodes[i].kind != (i32)UXKindHTMLView)
                {
                continue;
                }
            UXHTMLView* hv = (UXHTMLView* ?)(Object*)t.nodes[i].peer;
            if (hv == (UXHTMLView*)0)
                {
                continue;
                }
            i32 ax = (i32)0;
            i32 ay = (i32)0;
            i32 w = (i32)0;
            i32 hh = (i32)0;
            self.structAbsFrame((pointer)t, i, &ax, &ay, &w, &hh);
            i32 hidden = (i32)0;
            for (i32 p = i; p >= (i32)0; p = (i32)t.nodes[p].parent)
                {
                if (t.nodes[p].hidden != (i32)0)
                    {
                    hidden = (i32)1;
                    }
                }
            if (!hv.isNative())
                {
                ux_html_make(handle, i, ax, ay, w, hh, hidden);
                if (gWebHtmlViews == (Array*)0)
                    {
                    gWebHtmlViews = new Array();
                    }
                gWebHtmlViews.add(hv);
                hv.nativeAttach(handle, i);
                }
            else
                {
                ux_html_frame(handle, i, ax, ay, w, hh, hidden);
                }
            }
        }
    UXHTMLView* htmlViewWithId(i32 id)
        {
        if (gWebHtmlViews == (Array*)0)
            {
            return (UXHTMLView*)0;
            }
        for (u32 k = (u32)0; k < gWebHtmlViews.count(); k = k + (u32)1)
            {
            UXHTMLView* hv = (UXHTMLView* ?)gWebHtmlViews.get(k);
            if (hv != (UXHTMLView*)0 && hv.nativeWin * (i32)4096 + hv.nativeNode == id)
                {
                return hv;
                }
            }
        return (UXHTMLView*)0;
        }
    void htmlViewsGone(i32 handle)
        {
        if (gWebHtmlViews == (Array*)0)
            {
            return;
            }
        Array* keep = new Array();
        for (u32 k = (u32)0; k < gWebHtmlViews.count(); k = k + (u32)1)
            {
            UXHTMLView* hv = (UXHTMLView* ?)gWebHtmlViews.get(k);
            if (hv != (UXHTMLView*)0 && hv.nativeWin == handle)
                {
                ux_html_remove(handle, hv.nativeNode);
                }
            else if (hv != (UXHTMLView*)0)
                {
                keep.add(hv);
                }
            }
        gWebHtmlViews = keep;
        }
    // The page, with each cid: part it names that the view's delegate has staged beside it: the page
    // script puts them in as data: addresses, since a browser has no cid: of its own.
    // Printing: the page in a frame of its own, off the visible page, printed with the browser's dialog
    // once loaded.  No PDF path here (the browser's own dialog saves PDFs); the end comes as ring 28.
    bool printHTML(i32 job, u8* doc, i32 n, u8* title, u8* pdfPath)
        {
        UXPrintJob* j = UXPrint.jobOf(job);
        if (pdfPath != (u8*)0 || j == (UXPrintJob*)0 || ux_html_print_make(job) == (i32)0)
            {
            return false;
            }
        Array* parts = j.page.nativeParts(doc);
        for (u32 k = (u32)0; k < parts.count(); k = k + (u32)1)
            {
            UXHTMLResource* r = (UXHTMLResource* ?)parts.get(k);
            if (r != (UXHTMLResource*)0)
                {
                ux_html_part((i32)0, job, r.url.cString(), r.bytes.bytes(), (i32)r.bytes.length(), r.mimeOrDefault());
                }
            }
        ux_html_load((i32)0, job, doc, n);
        return ux_html_print((i32)0, job, title) != (i32)0;
        }
    void htmlViewLoad(i32 handle, i32 node, u8* html, i32 nbytes)
        {
        UXHTMLView* hv = self.htmlViewWithId(handle * (i32)4096 + node);
        if (hv != (UXHTMLView*)0)
            {
            Array* parts = hv.nativeParts(html);
            for (u32 k = (u32)0; k < parts.count(); k = k + (u32)1)
                {
                UXHTMLResource* r = (UXHTMLResource* ?)parts.get(k);
                if (r != (UXHTMLResource*)0)
                    {
                    ux_html_part(handle, node, r.url.cString(), r.bytes.bytes(), (i32)r.bytes.length(), r.mimeOrDefault());
                    }
                }
            }
        ux_html_load(handle, node, html, nbytes);
        }
    // A window closing takes its editors off the page.
    void textViewsGone(i32 handle)
        {
        if (gWebTextViews == (Array*)0)
            {
            return;
            }
        Array* keep = new Array();
        for (u32 k = (u32)0; k < gWebTextViews.count(); k = k + (u32)1)
            {
            UXTextView* tv = (UXTextView* ?)gWebTextViews.get(k);
            if (tv != (UXTextView*)0 && tv.nativeWin == handle)
                {
                ux_tv_remove(handle, tv.nativeNode);
                }
            else if (tv != (UXTextView*)0)
                {
                keep.add(tv);
                }
            }
        gWebTextViews = keep;
        }
    // A view the toolkit draws took the keyboard (UXWindow.makeFirstResponder; a document's part
    // selected): the focus leaves the editors for the canvas, so the keys come to the toolkit.
    void viewTookFocus(i32 handle, i32 node)
        {
        if (ux_tv_available() != (i32)0)
            {
            ux_tv_focus_drawn(handle);
            }
        }
    void textViewSetAll(i32 handle, i32 node, u8* text, i32 nbytes, i32* runs, i32 nruns)
        {
        ux_tv_set_all(handle, node, text, nbytes, runs, nruns);
        }
    void textViewReplace(i32 handle, i32 node, i32 start, i32 len, u8* text, i32 nbytes, i32* runs, i32 nruns,
                         i32 attrsOnly)
        {
        ux_tv_replace(handle, node, start, len, text, nbytes, runs, nruns, attrsOnly);
        }
    void textViewSize(i32 handle, i32 node, i32* nbytes, i32* nruns)
        {
        ux_tv_size(handle, node, nbytes, nruns);
        }
    i32 textViewRead(i32 handle, i32 node, u8* buf, i32 cap, i32* runs, i32 maxRuns)
        {
        return ux_tv_read(handle, node, buf, cap, runs, maxRuns);
        }
    void textViewSelection(i32 handle, i32 node, i32* start, i32* len)
        {
        ux_tv_selection(handle, node, start, len);
        }
    void textViewSetSelection(i32 handle, i32 node, i32 start, i32 len)
        {
        ux_tv_set_selection(handle, node, start, len);
        }
    i32 textViewIndexAt(i32 handle, i32 node, i32 x, i32 y)
        {
        return ux_tv_index_at(handle, node, x, y);
        }
    i32 textViewCaretRect(i32 handle, i32 node, i32 index, i32* x, i32* y, i32* h)
        {
        i32 xyh[3];
        if (ux_tv_caret_rect(handle, node, index, &xyh[0]) != (i32)1)
            {
            return (i32)0;
            }
        x[0] = xyh[0];
        y[0] = xyh[1];
        h[0] = xyh[2];
        return (i32)1;
        }
    void textViewSetFindMarks(i32 handle, i32 node, i32* ranges, i32 n, i32 current)
        {
        ux_tv_set_find_marks(handle, node, ranges, n, current);
        }
    void textViewSetTyping(i32 handle, i32 node, i32 flags, i32 colour, i32 size)
        {
        ux_tv_set_typing(handle, node, flags, colour, size);
        }
    void textViewFocus(i32 handle, i32 node)
        {
        ux_tv_focus(handle, node);
        }
    i32 textViewHasFocus(i32 handle, i32 node)
        {
        return ux_tv_available() != (i32)0 ? ux_tv_has_focus(handle, node) : (i32)-1;
        }
    void textFontName(i32 index, u8* name)
        {
        if (ux_tv_available() != (i32)0)
            {
            ux_tv_font(index, name);
            }
        }
    void textViewSetEditable(i32 handle, i32 node, i32 on)
        {
        ux_tv_set_editable(handle, node, on);
        }
    void textViewSetAcceptsTab(i32 handle, i32 node, i32 on)
        {
        ux_tv_set_tabs(handle, node, on);
        }
    void textViewSetEmbedded(i32 handle, i32 node, i32 on)
        {
        ux_tv_set_embedded(handle, node, on);
        }
    void textViewSetSpelling(i32 handle, i32 node, i32 flags)
        {
        ux_tv_set_spelling(handle, node, flags);
        }
    i32 textViewSpelling(i32 handle, i32 node)
        {
        return ux_tv_spelling(handle, node);
        }
    // a shortcut being recorded: the page's menus let the keys go on to the toolkit
    void menuSuspendShortcuts(i32 on)
        {
        ux_menu_suspend(on);
        }
    // The browser's checker may send the text to a server, and a page can neither see nor prevent that,
    // so the web never spell checks (the page writes spellcheck false on every editor and field).
    i32 spellCheckingRefused(void)
        {
        // the browser's checker is always refused; once a local dictionary is configured the page's
        // own checker is off and the worker's word list takes over (#1523)
        return gWebSpellConfigured != (i32)0 ? (i32)0 : (i32)1;
        }
    // On-device web spelling (#1523): Foundation's Bundle fetches and caches the dictionary (the
    // browser's IndexedDB on wasm32); the worker checks it.  The version is carried as a URL fragment
    // so a new dictionary has its own cache entry while the request path is unchanged.
    void spellWebStart(u8* lang, u8* url, u8* version)
        {
        gWebSpellConfigured = (i32)1;
        gWebSpellState = (i32)0;
        gWebSpellDictOk = (i32)0;
        gWebSpellData = (Data*)0;
        UXSpellCheck.webStateChanged();
        gWebSpellSeq = gWebSpellSeq + (i32)1;
        i32 seq = gWebSpellSeq;
        gWebSpellLang = String.withCString(lang);
        gWebSpellExtraId = gWebSpellExtraId + (i32)1;
        if (ux_web_spell_load(gWebSpellExtraId, gWebSpellLang.cString(), (i32)gWebSpellLang.byteLength()) == (i32)0)
            {
            gWebSpellExtraId = (i32)0; // no page to ask: nothing was kept
            }
        String* name = String.withCString(lang);
        String* ext = String.withCString("txt");
        String* src = String.withCString(url);
        if (version != (u8*)0 && version[0] != (u8)0)
            {
            src = src.appending(String.withCString("#")).appending(String.withCString(version));
            }
        Bundle.main().dataForResourceWithSourceUrl(name, ext, src, block void(u32 status, Data* data) {
            if (seq != gWebSpellSeq)
                {
                return;
                }
            if (status == (u32)200 && data != (Data*)0)
                {
                gWebSpellData = data;
                gWebSpellDictOk = (i32)1;
                }
            else
                {
                gWebSpellData = (Data*)0;
                gWebSpellDictOk = (i32)-1;
                }
            UXWebDriver.webSpellMaybeReady(seq);
            });
        }
    // Ready once the dictionary has arrived and so have the saved ignored and learned words (so
    // the first check already honors them); the state is 1 or -1 from then.
    static void webSpellMaybeReady(i32 seq)
        {
        if (seq != gWebSpellSeq || gWebSpellDictOk == (i32)0 || gWebSpellExtraId != (i32)0)
            {
            return;
            }
        gWebSpellState = gWebSpellDictOk;
        UXSpellCheck.webStateChanged();
        NotificationCenter.shared().post(String.withCString((u8*)"UXSpellAvailabilityDidChange"), (Object*)0);
        }
    // An ignored or learned word changed: keep the whole list for this language in the page.
    void spellWebExtraSave(u8* bytes, i32 n)
        {
        if (gWebSpellLang == (String*)0 || bytes == (u8*)0 || n <= (i32)0)
            {
            return;
            }
        ux_web_spell_save(gWebSpellLang.cString(), (i32)gWebSpellLang.byteLength(), bytes, n);
        }
    i32 spellWebConfigured(void)
        {
        return gWebSpellConfigured;
        }
    i32 spellWebStatus(void)
        {
        return gWebSpellState;
        }
    i32 spellWebSize(void)
        {
        return gWebSpellData == (Data*)0 ? (i32)0 : (i32)gWebSpellData.length();
        }
    i32 spellWebRead(u8* out, i32 cap)
        {
        if (gWebSpellData == (Data*)0 || out == (u8*)0 || cap <= (i32)0)
            {
            return (i32)-1;
            }
        u8* b = gWebSpellData.bytes();
        i32 n = (i32)gWebSpellData.length();
        if (n > cap)
            {
            n = cap;
            }
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            out[i] = b[i];
            }
        return n;
        }
    i32 textViewSetSpellMarks(i32 handle, i32 node, i32* ranges, i32 n)
        {
        return ux_tv_set_spell_marks(handle, node, ranges, n);
        }
    i32 spellCheckerIsLocal(void)
        {
        return gWebSpellState == (i32)1 ? (i32)1 : (i32)0;
        }
    void textViewSetPlaceholder(i32 handle, i32 node, u8* text)
        {
        ux_tv_set_placeholder(handle, node, text);
        }
    i32 textViewContentHeight(i32 handle, i32 node, i32 width)
        {
        return ux_tv_content_height(handle, node, width);
        }
    void textViewSetLook(i32 handle, i32 node, i32 background, i32 ink, i32 caret, i32 selection, i32 size,
                         i32 monospace)
        {
        ux_tv_set_look(handle, node, background, ink, caret, selection, size, monospace);
        }

    void realizeTree(i32 handle, pointer tree)
        {
        WebTree* t = (WebTree*)tree;
        t.win = handle;
        self.realizeTextViews(handle, t);
        self.realizeHtmlViews(handle, t);
        for (i32 i = (i32)0; i < t.count; i = i + (i32)1)
            {
            if (t.nodes[i].kind != (i32)UXKindGLView)
                {
                continue;
                }
            // The SURFACE, made with the tree and not before.  The host draws the
            // map first and the toolkit's 2D over it, which is the client's two
            // layers.  The context is the host's and is made only when the app
            // asks (makeGLContext), so a view that never asks costs nothing.
            i32 ax = (i32)0;
            i32 ay = (i32)0;
            i32 w = (i32)0;
            i32 hh = (i32)0;
            self.structAbsFrame(tree, i, &ax, &ay, &w, &hh);
            ux_gl_create(handle, i, ax, ay, w, hh);
            self.glBindPeer(t.nodes[i].peer, handle, i);
            }
        }

    // Walk the shadow tree; a custom view calls back into drawRect, the stock
    // kinds paint canvas fallbacks — the same fallbacks the Win32 driver draws
    // when a node has no native control, which on the web is every node.
    void drawOne(WebTree* t, i32 i)
        {
        if (i < (i32)0 || t.nodes[i].hidden != (i32)0)
            {
            return;
            }
        i32 k = t.nodes[i].kind;
        i32 ax = (i32)0;
        i32 ay = (i32)0;
        i32 w = (i32)0;
        i32 hh = (i32)0;
        // The GEM rule, kept exactly: everything that is not one of the four
        // natively-fallback kinds below is APP-DRAWN through the userdraw seam
        // (View, and every custom-drawn control: checkbox, radio, slider,
        // stepper, popup, progress, segmented, ...).  Restricting this to
        // UXKindView left every custom control BLANK on the web — found by
        // the capture pipeline's first slider portrait.
        bool fallback = k == (i32)UXKindButton || k == (i32)UXKindField || k == (i32)UXKindTable || k == (i32)UXKindLabel;
        if (!fallback && gWebUserFn != (pointer)0)
            {
            // A view's drawing stays INSIDE ITS FRAME, as an NSView's does.
            i32 vx = (i32)0;
            i32 vy = (i32)0;
            i32 vw = (i32)0;
            i32 vh = (i32)0;
            self.structAbsFrame((pointer)t, i, &vx, &vy, &vw, &vh);
            ux_clip(vx, vy, vw, vh);
            UXWebUserDrawFn* f = (UXWebUserDrawFn*)gWebUserFn;
            f((pointer)t.nodes, i, gWebUserUd);
            ux_clip_end();
            }
        else if (k == (i32)UXKindButton)
            {
            self.structAbsFrame((pointer)t, i, &ax, &ay, &w, &hh);
            // The Aristo art, exactly as the design doc planned drawTheme:
            // a 9-slice from the theme atlas; the shim's stand-in is a flat
            // face when no theme is loaded.  Title centred by measurement.
            u8* slice = t.nodes[i].enabled != (i32)0
                            ? (t.nodes[i].selected != (i32)0 ? (u8*)"button.selected" : (u8*)"button")
                            : (u8*)"button.disabled";
            ux_draw_theme(slice, ax, ay, w, hh);
            if (t.nodes[i].spec != (pointer)0)
                {
                u8* title = (u8*)t.nodes[i].spec;
                i32 tw = ux_text_width(title, (u8*)"", (i32)0, (i32)0, (i32)0);
                i32 grey = t.nodes[i].enabled != (i32)0 ? (i32)40 : (i32)128;
                ux_draw_text(title, ax + (w - tw) / (i32)2, ay + (hh - (i32)16) / (i32)2,
                             (u8*)"", (i32)0, (i32)0, (i32)0, grey, grey, grey, (i32)255);
                }
            }
        else if (k == (i32)UXKindField)
            {
            self.structAbsFrame((pointer)t, i, &ax, &ay, &w, &hh);
            ux_draw_theme((u8*)"textfield", ax, ay, w, hh);
            WebField* f = (WebField*)t.nodes[i].spec;
            if (f != (WebField*)0)
                {
                self.syncFieldShown((UXTextField* ?)(Object*)t.nodes[i].peer, f.buf);
                }
            if (f != (WebField*)0 && f.buf[0] != (u8)0)
                {
                // a secure field masks every glyph — the state-pair portrait
                // caught this drawing "secret" in the clear
                u8 shown[128];
                u8* src = &f.buf[0];
                if (f.secure != (i32)0)
                    {
                    i32 n = (i32)0;
                    while (src[n] != (u8)0 && n < (i32)127)
                        {
                        shown[n] = (u8)42;
                        n = n + (i32)1;
                        }
                    shown[n] = (u8)0;
                    src = &shown[(i32)0];
                    }
                ux_draw_text(src, ax + (i32)4, ay + (i32)3,
                             (u8*)"", (i32)0, (i32)0, (i32)0, (i32)0, (i32)0, (i32)0, (i32)255);
                }
            else if (f != (WebField*)0 && f.place != (u8*)0 && f.place[0] != (u8)0)
                {
                // empty: its placeholder, dimmed, where its text would be
                ux_draw_text(f.place, ax + (i32)4, ay + (i32)3,
                             (u8*)"", (i32)0, (i32)0, (i32)0, (i32)150, (i32)150, (i32)150, (i32)255);
                }
            }
        else if (k == (i32)UXKindTable)
            {
            self.structAbsFrame((pointer)t, i, &ax, &ay, &w, &hh);
            ux_fill_rect(ax, ay, w, hh, (i32)255, (i32)255, (i32)255, (i32)255);
            ux_stroke_rect_edges(ax, ay, w, hh);
            }
        else if (k == (i32)UXKindLabel && t.nodes[i].spec != (pointer)0)
            {
            self.structAbsFrame((pointer)t, i, &ax, &ay, &w, &hh);
            // the style's size and weight, wrapped to the width when the label wraps (UXLabel)
            UXLabel* dl = (UXLabel* ?)(Object*)t.nodes[i].peer;
            i32 st = dl != (UXLabel*)0 ? dl.textStyle : (i32)UX_TEXT_BODY;
            bool device = self.formFactorClass() == (i32)UX_FORM_TABLET || self.formFactorClass() == (i32)UX_FORM_PHONE;
            i32 sz = st == (i32)UX_TEXT_BODY ? (i32)0 : UXLabel.textSize(st, device); // 0: the page's own body size
            i32 bold = UXLabel.textWeight(st) >= (i32)UXWEIGHT_SEMIBOLD ? (i32)1 : (i32)0;
            u8* txt = (u8*)t.nodes[i].spec;
            i32 lsz = sz > (i32)0 ? sz : UXLabel.textSize((i32)UX_TEXT_BODY, device);
            Array<Range>* lines = UXLabel.linesOfWeight(txt, w - (i32)4, lsz, UXLabel.textWeight(st), dl != (UXLabel*)0 && dl.wraps);
            i32 ly = ay + (i32)2;
            for (u32 li = (u32)0; li < lines.count(); li = li + (u32)1)
                {
                Range* rg = (Range* ?)lines.get(li);
                // a line too long for the label ends in "..." (a wrapped line already fits)
                u8* piece = UXLabel.fitted(&txt[rg.loc], rg.len, w - (i32)4, lsz);
                ux_draw_text(piece, ax + (i32)2, ly, (u8*)"", sz, bold, (i32)0, (i32)0, (i32)0, (i32)0, (i32)255);
                free((pointer)piece);
                ly = ly + UXLabel.lineHeight(lsz);
                }
            }
        // A clipping node (a scroll view's viewport) confines its SUBTREE — the
        // document is taller than the clip and draws at fixed coordinates, so
        // without this it bleeds over the neighbours (the sheet-2 outline cell
        // wore the scroll view's stripes).
        bool clips = t.nodes[i].clips != (i32)0;
        if (clips)
            {
            self.structAbsFrame((pointer)t, i, &ax, &ay, &w, &hh);
            i32 ci = (i32)t.nodes[i].clipIn;
            ux_clip_round(ax + ci, ay + ci, w - ci * (i32)2, hh - ci * (i32)2, (i32)t.nodes[i].clipR);
            }
        i32 c = t.nodes[i].head;
        while (c >= (i32)0)
            {
            self.drawOne(t, (i32)c);
            c = t.nodes[c].next;
            }
        if (clips)
            {
            ux_clip_end();
            }
        }
    void treeDraw(pointer tree, i32 start, i32 clx, i32 cly, i32 clw, i32 clh)
        {
        self.drawOne((WebTree*)tree, start);
        }
    // the view is clipped to its frame by this driver's own tree walk
    void endViewDraw(void)
        {
        }
    // ---- offscreen drawing: UXView.renderAt ----
    bool offscreenBegin(i32 w, i32 h)
        {
        if (gWebGfxOff == (UXCanvasGraphics*)0)
            {
            gWebGfxOff = new UXCanvasGraphics();
            }
        return ux_offscreen_begin(w, h) != (i32)0;
        }
    UXGraphics* offscreenBind(i32 x, i32 y, i32 w, i32 h, i32 cx, i32 cy, i32 cw, i32 ch)
        {
        ux_offscreen_clip(cx, cy, cw, ch);
        gWebGfxOff.bind(UXGeom.make((i32)x, (i32)y, (i32)w, (i32)h));
        return gWebGfxOff;
        }
    bool offscreenEnd(u32* out)
        {
        return ux_offscreen_end(out) != (i32)0;
        }
    UXGraphics* beginViewDraw(i32 ax, i32 ay, i32 aw, i32 ah)
        {
        gWebGfx.bind(UXGeom.make((i32)(ax - gWebDrawOX), (i32)(ay - gWebDrawOY), (i32)aw, (i32)ah));
        return gWebGfx;
        }
    void setDrawOffset(i32 x, i32 y)
        {
        gWebDrawOX = x;
        gWebDrawOY = y;
        }
    // the canvas owns nothing: the toolkit's offset is the truth
    bool scrollsNatively(void)
        {
        return false;
        }
    void nativeScrollTo(pointer h, i32 node, i32 px)
        {
        }
    i32 nativeScrollPx(pointer h, i32 node)
        {
        return (i32)0;
        }

    // ---- text editing (the Win32 edit engine, verbatim) ----------------------
    pointer fieldEditorNew(u8* buf, i32 cap)
        {
        WebField* f = (WebField*)malloc((u32)sizeof(WebField));
        f.buf = buf;
        f.cap = cap;
        f.valid = (u8*)0;
        f.place = (u8*)0;
        f.secure = (i32)0;
        f.sensitive = (i32)0;
        return (pointer)f;
        }
    void fieldEditorSetValid(pointer ed, u8* valid)
        {
        ((WebField*)ed).valid = valid;
        }
    void fieldEditorSetPlaceholder(pointer ed, u8* s)
        {
        ((WebField*)ed).place = s;
        // the field being edited: its <input> shows the new one now
        if (gWebField != (UXTextField*)0 && gWebFieldEd == ed)
            {
            ux_field_set_placeholder(gWebFieldToken, s != (u8*)0 ? s : (u8*)"");
            }
        }
    void fieldEditorSetSecure(pointer ed, i32 on)
        {
        ((WebField*)ed).secure = on;
        }
    void fieldEditorSetSensitive(pointer ed, i32 on)
        {
        ((WebField*)ed).sensitive = on;
        }
    void textViewSetSensitive(i32 handle, i32 node, i32 on)
        {
        ux_tv_set_sensitive(handle, node, on);
        }
    void fieldEditorFree(pointer ed)
        {
        if (ed != (pointer)0)
            {
            free(ed);
            }
        }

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
        WebField* f = (WebField*)((WebTree*)tree).nodes[obj].spec;
        if (f == (WebField*)0)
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
            self.fieldOverlay((WebTree*)tree, obj, f, mode == (i32)UXEditBegin);
            return (i32)1;
            }
        i32 ch = key & (i32)$FF;
        // Backspace
        if (ch == (i32)8)
            {
            if (c <= (i32)0)
                {
                return (i32)0;
                }
            for (i32 i = c - (i32)1; i < len; i = i + (i32)1)
                {
                b[i] = b[i + (i32)1];
                }
            caret[0] = c - (i32)1;
            return (i32)1;
            }
        // not printable
        if (ch < (i32)32 || ch > (i32)126)
            {
            return (i32)0;
            }
        // full
        if (len + (i32)1 >= f.cap)
            {
            return (i32)0;
            }
        if (f.valid != (u8*)0)
            {
            i32 vlen = (i32)0;
            while (f.valid[vlen] != (u8)0)
                {
                vlen = vlen + (i32)1;
                }
            u8 code = c < vlen ? f.valid[c] : (u8)88; // past the mask: 'X'
            if (!self.validOk(code, ch))
                {
                return (i32)0;
                }
            }
        for (i32 i = len; i >= c; i = i - (i32)1)
            {
            b[i + (i32)1] = b[i];
            }
        b[c] = (u8)ch;
        caret[0] = c + (i32)1;
        return (i32)1;
        }

    // ---- menus / alerts: their milestones come later (§5) --------------------
    // ---- menus: a DOM menu bar on the page -------------------------------------------------------
    // The canvas is the widget layer, but a menu is a native service (XG-WEB-BACKEND.md section 5:
    // web-menu is "a DOM menu").  menuBuild hands the page the whole bar as JSON -- titles, items,
    // separators, ticks, greying -- and the page builds it; a pick comes back through the ring as
    // type 9 (a = title, b = item), which decodeRing turns into a menu-select.  Item ids ARE
    // ordinals, as on AppKit and GTK.
    u8* gWebMenuBuf;
    i32 gWebMenuLen;
    i32 gWebMenuCap;
    void menuPut(u8 c)
        {
        if (gWebMenuLen + (i32)1 >= gWebMenuCap)
            {
            i32 n = gWebMenuCap < (i32)256 ? (i32)256 : gWebMenuCap * (i32)2;
            u8* b = new u8[(u32)n];
            for (i32 i = (i32)0; i < gWebMenuLen; i = i + (i32)1)
                {
                b[i] = gWebMenuBuf[i];
                }
            gWebMenuBuf = b;
            gWebMenuCap = n;
            }
        gWebMenuBuf[gWebMenuLen] = c;
        gWebMenuLen = gWebMenuLen + (i32)1;
        gWebMenuBuf[gWebMenuLen] = (u8)0;
        }
    void menuPutNum(i32 n)
        {
        if (n >= (i32)100)
            {
            self.menuPut((u8)((i32)'0' + n / (i32)100));
            }
        if (n >= (i32)10)
            {
            self.menuPut((u8)((i32)'0' + (n / (i32)10) % (i32)10));
            }
        self.menuPut((u8)((i32)'0' + n % (i32)10));
        }
    void menuPutRaw(u8* s)
        {
        for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
            {
            self.menuPut(s[i]);
            }
        }
    // a JSON string: quotes, backslashes and control bytes escaped; UTF-8 passes through
    void menuPutStr(u8* s)
        {
        self.menuPut((u8)34);
        for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
            {
            u8 c = s[i];
            if (c == (u8)34 || c == (u8)92)
                {
                self.menuPut((u8)92);
                self.menuPut(c);
                }
            else if (c < (u8)32)
                {
                self.menuPutRaw((u8*)" ");
                }
            else
                {
                self.menuPut(c);
                }
            }
        self.menuPut((u8)34);
        }
    pointer menuBuild(pointer defs, i32 n, i32 screenW)
        {
        UXMenuDef* d = (UXMenuDef*)defs;
        gWebMenuLen = (i32)0;
        self.menuPutRaw((u8*)"[");
        for (i32 t = (i32)0; t < n; t = t + (i32)1)
            {
            if (t > (i32)0)
                {
                self.menuPutRaw((u8*)",");
                }
            self.menuPutRaw((u8*)"{\"title\":");
            self.menuPutStr(d[t].title);
            self.menuPutRaw((u8*)",\"items\":[");
            u8** items = d[t].items;
            for (i32 j = (i32)0; j < d[t].nitems; j = j + (i32)1)
                {
                if (j > (i32)0)
                    {
                    self.menuPutRaw((u8*)",");
                    }
                u8* it = items[j];
                if (it[0] == (u8)45 && it[1] == (u8)0) // "-": a separator
                    {
                    self.menuPutRaw((u8*)"{\"sep\":1}");
                    continue;
                    }
                if (it[0] == (u8)4) // a submenu ends
                    {
                    self.menuPutRaw((u8*)"{\"end\":1}");
                    continue;
                    }
                // a submenu's item: its entries follow, up to its end
                bool opens = it[0] == (u8)3;
                if (opens)
                    {
                    it = &it[1];
                    }
                i32 checked = it[0] == (u8)1 ? (i32)1 : (i32)0;
                i32 disabled = it[0] == (u8)2 ? (i32)1 : (i32)0;
                u8* body = checked + disabled > (i32)0 ? &it[1] : it;
                self.menuPutRaw(opens ? (u8*)"{\"sub\":1,\"text\":" : (u8*)"{\"text\":");
                self.menuPutStr(UXMenuKey.title(body));
                // a shortcut: the page shows it and handles the key.  Both readings go, as the page
                // alone knows whether it runs on a Mac: mk/mm there (Command is the command key), ok/om
                // elsewhere (UXMenuKey: the key byte, and the UX_MOD_* modifiers an event carries)
                u8 mk = UXMenuKey.keyFor(body, true);
                u8 ok = UXMenuKey.keyFor(body, false);
                if (mk != (u8)0 || ok != (u8)0)
                    {
                    self.menuPutRaw((u8*)",\"mk\":");
                    self.menuPutNum((i32)mk);
                    self.menuPutRaw((u8*)",\"mm\":");
                    self.menuPutNum(UXMenuKey.modsFor(body, true));
                    self.menuPutRaw((u8*)",\"ok\":");
                    self.menuPutNum((i32)ok);
                    self.menuPutRaw((u8*)",\"om\":");
                    self.menuPutNum(UXMenuKey.modsFor(body, false));
                    }
                self.menuPutRaw(checked != (i32)0 ? (u8*)",\"checked\":1" : (u8*)"");
                self.menuPutRaw(disabled != (i32)0 ? (u8*)",\"disabled\":1" : (u8*)"");
                self.menuPutRaw((u8*)"}");
                }
            self.menuPutRaw((u8*)"]}");
            }
        self.menuPutRaw((u8*)"]");
        return (pointer)gWebMenuBuf;
        }
    void menuShow(pointer menu, i32 show)
        {
        if (show != (i32)0 && menu != (pointer)0)
            {
            ux_menu_set((u8*)menu, gWebMenuLen);
            }
        }
    // the page's menus nest (a submenu opens beside its item)
    bool menuSubmenus(void)
        {
        return true;
        }
    i32 menuItemOrd(pointer menu, i32 titleOrd, i32 itemObj)
        {
        return itemObj;
        }
    void menuCheck(pointer menu, i32 titleOrd, i32 itemOrd, i32 on)
        {
        ux_menu_state(titleOrd, itemOrd, (i32)0, on);
        }
    void menuEnable(pointer menu, i32 titleOrd, i32 itemOrd, i32 on)
        {
        ux_menu_state(titleOrd, itemOrd, (i32)1, on);
        }
    void menuSetTitle(pointer menu, i32 titleOrd, i32 itemOrd, u8* title)
        {
        ux_menu_title(titleOrd, itemOrd, title);
        }
    // UXWindow.setFullScreen: the page's full screen.  The page alone knows whether the browser granted
    // it, so the state reported is the one asked for (a browser that refuses, or the user's Escape, can
    // leave the two apart).
    bool webFullScreen;
    void windowSetFullScreen(i32 handle, i32 on)
        {
        webFullScreen = on != (i32)0;
        ux_win_fullscreen(on);
        }
    i32 windowFullScreen(i32 handle)
        {
        return webFullScreen ? (i32)1 : (i32)0;
        }
    // Modal, §3's second blocking primitive: post the request (the worker-side
    // shim reads the strings out of module memory — nothing raw crosses), then
    // block until the answer comes back through the ring as a type-7 event.
    // Outside a worker (the plain recording rig) the shim answers the default
    // synchronously, so headless tests keep their old behaviour.
    // In a real browser the worker hands the alert's strings to the page (ux_web_page.js shows a
    // DOM dialog) and blocks on the ring until the answer arrives as type 7; input that arrives
    // meanwhile is discarded, as a modal does.  Elsewhere (the node rig) the whole request goes up
    // as one blocking round trip, which the rig decodes and answers.
    i32 alertRun(i32 icon, u8* lines, u8* buttons, i32 defaultBtn)
        {
        if (ux_web_alert_show(icon, lines, buttons, defaultBtn) != (i32)0)
            {
            i32 r[8];
            i32 answer = (i32)-1;
            while (answer < (i32)0)
                {
                _xt_ring_wait((i32)-1);
                while (answer < (i32)0 && _xt_ring_read(&r[0]) >= (i32)0)
                    {
                    if (r[0] == (i32)7)
                        {
                        answer = r[1];
                        }
                    }
                }
            return answer;
            }
        return _xt_req_block((i32)1, (i32)lines, (i32)buttons, (icon << (i32)8) | defaultBtn);
        }

    // ---- events (§3: the ring) -----------------------------------------------
    // The loader's event slots are [type, a, b, ...]: 1/2/3 mouse down/up/move
    // (a=x, b=y, c=button: 0 primary, 2 secondary), 4/5 key down/up (a=keyCode), 6 an animation
    // tick the page pushes for the §3.2 consolidation, 8 the wheel (a=x, b=y, c=deltaY in pixels,
    // the DOM's own; 7 is a modal's answer), 9 a pick from the page's menu bar (a=title, b=item),
    // 10 a pick from the page's popup list (a=token, b=item).  window coordinates ARE canvas coordinates until
    // multi-window compositing lands.
    //
    // A move is a DRAG only while the primary button is down, and a HOVER otherwise: the loader
    // does not say which, so the driver remembers the press.  The secondary button is the context
    // menu (UXEventRightMouseDown), never a press that starts a drag.
    void decodeRing(i32* r, UXEvent* ev)
        {
        i32 t = r[0];
        if (t == (i32)1 && r[3] == (i32)2)
            {
            ev.kind = (u8)UXEventRightMouseDown;
            ev.x = (i32)r[1];
            ev.y = (i32)r[2];
            ev.buttons = (u16)UX_BUTTON_RIGHT;
            }
        else if (t == (i32)1 && r[3] == (i32)1)
            {
            // the middle button (the DOM's button 1)
            ev.kind = (u8)UXEventOtherMouseDown;
            ev.x = (i32)r[1];
            ev.y = (i32)r[2];
            ev.buttons = (u16)UX_BUTTON_MIDDLE;
            }
        else if (t == (i32)20)
            {
            // the page script (ux_web_page.js): the modifier keys held from here on (a = UX_MOD_*), and
            // whether the browser runs on Apple's platforms (b = 1), where Command is the command key
            gUXModifiers = (u16)r[1];
            if (r[2] == (i32)1)
                {
                gUXCommandModifier = (u16)UX_MOD_CMD;
                }
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)21)
            {
            // the page script: a key, as the toolkit has it (a = UX_KEY_* / ASCII), b = 1 pressed, 0 released
            gWebKeys = true;
            ev.kind = r[1] == (i32)0 ? (u8)UXEventNone : (r[2] == (i32)1 ? (u8)UXEventKeyDown : (u8)UXEventKeyUp);
            ev.key = (u16)r[1];
            }
        else if ((t == (i32)4 || t == (i32)5) && gWebKeys)
            {
            ev.kind = (u8)UXEventNone; // the same key, already sent normalised as ring 21
            }
        else if (t == (i32)5)
            {
            ev.kind = (u8)UXEventKeyUp;
            ev.key = (u16)r[1];
            }
        else if (t == (i32)1)
            {
            ev.kind = (u8)UXEventMouseDown;
            ev.x = (i32)r[1];
            ev.y = (i32)r[2];
            ev.buttons = (u16)UX_BUTTON_LEFT;
            gWebPressed = true;
            }
        else if (t == (i32)2)
            {
            ev.kind = (u8)UXEventMouseUp;
            ev.x = (i32)r[1];
            ev.y = (i32)r[2];
            ev.buttons = (u16)0;
            if (r[3] == (i32)0) // the primary's release ends the drag; another button's does not
                {
                gWebPressed = false;
                }
            }
        else if (t == (i32)3)
            {
            ev.kind = gWebPressed ? (u8)UXEventMouseDragged : (u8)UXEventMouseMoved;
            ev.x = (i32)r[1];
            ev.y = (i32)r[2];
            }
        else if (t == (i32)22)
            {
            // the page script's wheel: a = x, b = y, c = the DOM's deltaY, d = its deltaX (pixels)
            ev.kind = (u8)UXEventWheel;
            ev.x = (i32)r[1];
            ev.y = (i32)r[2];
            ev.b = r[3];
            ev.a = (i32)0 - r[3] / (i32)100;
            ev.dx = r[4];
            }
        else if (t == (i32)23)
            {
            // the page script's pinch (a Control-wheel, as the browsers send one): a = x, b = y,
            // c = the change in scale in thousandths
            ev.kind = (u8)UXEventMagnify;
            ev.x = (i32)r[1];
            ev.y = (i32)r[2];
            ev.a = r[3];
            }
        else if (t == (i32)8)
            {
            ev.kind = (u8)UXEventWheel;
            ev.x = (i32)r[1];
            ev.y = (i32)r[2];
            ev.b = r[3];                     // the DOM's deltaY, as the page reports it
            ev.a = (i32)0 - r[3] / (i32)100; // notches, positive UP
            }
        else if (t == (i32)4)
            {
            ev.kind = (u8)UXEventKeyDown;
            ev.key = (u16)r[1];
            }
        else if (t == (i32)9)
            {
            // a pick from the page's menu bar: a = title ordinal, b = item ordinal
            ev.kind = (u8)UXEventMenuSelect;
            ev.a = r[1] + (i32)2; // the title's GEM object number, as handleSelection expects
            ev.b = r[2];
            }
        else if (t == (i32)10)
            {
            // a pick from the page's popup list: a = its token, b = the item
            if (r[1] == gWebCtxToken && gWebCtxToken != (i32)0)
                {
                gWebCtxToken = (i32)0;
                uxMenuPicked(r[2]); // a context menu's (UXMenu.popUp)
                }
            else if (r[1] == gWebPopupToken && gWebPopup != (UXPopUpButton*)0 && r[2] >= (i32)0)
                {
                UXPopUpButton* p = gWebPopup;
                gWebPopup = (UXPopUpButton*)0;
                p.applyNativeSelection(r[2]);
                p.setNeedsDisplay();
                p.fire();
                }
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)6)
            {
            self.webPresentAll();
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)43)
            {
            // the page's input copied into the app's own clipboard: the UTF-8 length that follows
            self.clipTextBegin(r[1]);
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)44)
            {
            // ...and a piece of it: an offset, then 20 bytes, four to an int
            self.clipTextPiece(r);
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)12)
            {
            // the page's <input> edited: a = token, b = the UTF-8 length that follows
            self.fieldTextBegin(r[1], r[2]);
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)13)
            {
            // ...and a piece of it: a = token, b = offset, c..g = 20 bytes, four to an int
            self.fieldTextPiece(r);
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)17 || t == (i32)18 || t == (i32)19)
            {
            // a text view's editor on the page: 17 the user changed the text, 18 moved the
            // selection, 19 pressed an undo (b = 0) or redo (b = 1) key.  a = window * 4096 + node.
            UXTextView* tv = self.textViewWithId(r[1]);
            if (tv != (UXTextView*)0)
                {
                if (t == (i32)17)
                    {
                    tv.nativeDidChange();
                    }
                else if (t == (i32)18)
                    {
                    tv.nativeDidSelect();
                    }
                else if (r[2] == (i32)1)
                    {
                    tv.redo();
                    }
                else
                    {
                    tv.undo();
                    }
                }
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)25 || t == (i32)26)
            {
            // notifications: 25 the user answered the prompt (a = UX_NOTIFY_*), 26 opened the one
            // numbered a
            if (t == (i32)25)
                {
                ux_notify_permission(r[1]);
                }
            else if (gWebNotifyIds != (Array<String>*)0 && r[1] >= (i32)0 && r[1] < (i32)gWebNotifyIds.count())
                {
                ux_notify_opened(((String* ?)gWebNotifyIds.get((u32)r[1])).cString());
                }
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)31)
            {
            // a click in a read-only text view's editor: a = window * 4096 + node, b = the byte under it
            UXTextView* ctv = self.textViewWithId(r[1]);
            if (ctv != (UXTextView*)0)
                {
                ctv.nativeClicked(r[2]);
                }
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)30)
            {
            // a text view's caret tried to leave its text: a = window * 4096 + node, b = UX_TV_EDGE_*
            UXTextView* etv = self.textViewWithId(r[1]);
            if (etv != (UXTextView*)0)
                {
                etv.nativeEdge(r[2]);
                }
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)28)
            {
            // a print job's frame printed (or could not): a = the job (window 0), b = the result
            UXPrint.finished(r[1] % (i32)4096, r[2]);
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)29)
            {
            // the appearance changed (prefers-color-scheme): a = 1 dark
            gWebDark = r[1];
            gWebDarkKnown = true;
            uxAppearanceChanged();
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)42)
            {
            // a menu of the page's bar opened (a = its title): its items are validated now, and the
            // states that change repaint it (UXMenuBar.setValidator)
            uxMenuWillOpen(r[1]);
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)46)
            {
            // Foundation Bundle's worker answer: id, kind (0 cache, 1 fetch), token, status/found,
            // size.  Pull the bytes from the page and hand them to the waiting Bundle completion.
            i32 id = r[1];
            i32 kind = r[2];
            u32 tok = (u32)r[3];
            u32 status = (u32)r[4];
            i32 size = r[5];
            u8* buf = (u8*)0;
            if (size > (i32)0 && size <= (i32)64000000)
                {
                buf = new u8[(u32)size];
                if (ux_web_bundle_take(id, &buf[0], size) != size)
                    {
                    delete buf;
                    buf = (u8*)0;
                    size = (i32)0;
                    }
                }
            if (kind == (i32)0)
                {
                _xt_bundle_cache_done(tok, status != (u32)0 ? (u32)1 : (u32)0, buf, (u32)size);
                }
            else
                {
                _xt_browser_dispatch(tok, status, buf, (u32)size);
                }
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)47)
            {
            // the page's saved ignore/learn words for the spelling dictionary: id, found, size.
            // Pull them and hand them to the checker (none when nothing was saved).
            i32 sid = r[1];
            i32 found = r[2];
            i32 size = r[3];
            u8* sbuf = (u8*)0;
            i32 sgot = (i32)0;
            if (found != (i32)0 && size > (i32)0 && size <= (i32)64000000)
                {
                sbuf = new u8[(u32)size];
                if (ux_web_spell_take(sid, &sbuf[0], size) == size)
                    {
                    sgot = size;
                    }
                else
                    {
                    delete sbuf;
                    sbuf = (u8*)0;
                    }
                }
            if (sid == gWebSpellExtraId)
                {
                gWebSpellExtraId = (i32)0;
                UXSpellCheck.webExtraLoaded(sbuf, sgot);
                UXWebDriver.webSpellMaybeReady(gWebSpellSeq);
                }
            if (sbuf != (u8*)0)
                {
                delete sbuf;
                }
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)41)
            {
            // prefers-reduced-motion changed: a = 1 reduced
            gWebMotion = r[1];
            gWebMotionKnown = true;
            uxReducedMotionChanged();
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)27)
            {
            // the camera: a = UX_CAMERA_FRAME (a frame is ready), _DENIED or _UNAVAILABLE
            ux_camera_event(r[1]);
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)48)
            {
            // a right-click on a marked word in a text view's editor: a = window * 4096 + node,
            // b = the byte under the pointer, c, d = the pointer in window coordinates.  The
            // spelling menu (suggestions, Ignore, Learn) opens there.
            UXTextView* stv = self.textViewWithId(r[1]);
            if (stv != (UXTextView*)0)
                {
                stv.showSpellingMenu(r[2], r[3], r[4]);
                }
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)24)
            {
            // a link clicked in an HTML view's frame: a = window * 4096 + node; the address is asked for
            UXHTMLView* hv = self.htmlViewWithId(r[1]);
            if (hv != (UXHTMLView*)0)
                {
                u8 url[2048];
                if (ux_html_link(r[1] / (i32)4096, r[1] % (i32)4096, &url[0], (i32)2048) > (i32)0)
                    {
                    hv.nativeLinkActivated(&url[0]);
                    }
                }
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)40)
            {
            // Up, Down, Escape or Backspace at the start in the page's <input>: a = token, b = UX_FIELD_KEY_*
            if (r[1] == gWebFieldToken && gWebField != (UXTextField*)0)
                {
                // Tab and Shift-Tab were kept from the page: the owner did not take one, so the focus moves
                if (!gWebField.fieldKey(r[2]) && (r[2] == (i32)UX_FIELD_KEY_TAB || r[2] == (i32)UX_FIELD_KEY_BACKTAB))
                    {
                    gWebField.fieldTabDeclined(r[2] == (i32)UX_FIELD_KEY_TAB);
                    }
                }
            ev.kind = (u8)UXEventNone;
            }
        else if (t == (i32)14)
            {
            // Return in the page's <input>: a = token
            if (r[1] == gWebFieldToken && gWebField != (UXTextField*)0)
                {
                gWebField.fieldReturnPressed();
                }
            ev.kind = (u8)UXEventNone;
            }
        else
            {
            ev.kind = (u8)UXEventNone;
            }
        // A pointer point arrives in CANVAS coordinates, but a view's tree is window-local (drawing
        // adds the window origin, ox()/oy()).  Subtract it once here, so a window not at the canvas
        // corner hit-tests where it draws.
        if (ev.kind == (u8)UXEventMouseDown || ev.kind == (u8)UXEventRightMouseDown ||
            ev.kind == (u8)UXEventOtherMouseDown ||
            ev.kind == (u8)UXEventMouseUp || ev.kind == (u8)UXEventMouseDragged ||
            ev.kind == (u8)UXEventMouseMoved || ev.kind == (u8)UXEventWheel || ev.kind == (u8)UXEventMagnify)
            {
            ev.x = (i32)((i32)ev.x - gWebWinX[gWebFront]);
            ev.y = (i32)((i32)ev.y - gWebWinY[gWebFront]);
            }
        // the modifier keys held, as the page script last reported them (ring 20)
        if (ev.kind != (u8)UXEventNone)
            {
            ev.modifiers = gUXModifiers;
            }
        ev.handle = gWebFront;
        }
    void nextEvent(i32 timeoutMs, UXEvent* ev)
        {
        i32 r[8];
        ev.init();
        // Everything the last events changed is drawn now, before the wait: going idle is the
        // natural end of a frame, and in a real browser nothing else would ever present it (the
        // page sends no ticks of its own).  Clean windows cost a test each.
        self.webPresentAll();
        // A deadline waits for the deadline; anything else BLOCKS until an event arrives.  The
        // ring primitive reads 0 as "no wait at all", so a plain 0 here would spin the worker at
        // 100% instead of parking it — which is the one thing the worker exists to avoid.  -1 is
        // the ring's "block indefinitely"; the neutral loop passes 0 when no frame clock is set.
        // The worker never goes back to the host's event loop, so the host's timers would never fire:
        // RunLoop.main()'s timers and posted blocks wait here instead (once), run when due, and the wait
        // is no longer than the next one.  What they draw is drawn by the caller's next pass.
        RunLoop* rl = RunLoop.main();
        rl.runTimersHere();
        if (rl.msUntilDue() == (i32)0)
            {
            rl.runPending();
            return; // UXEventNone: the caller repaints, then asks again
            }
        i32 due = rl.msUntilDue();
        i32 wait = timeoutMs > (i32)0 ? timeoutMs : (i32)-1;
        if (due > (i32)0 && (wait < (i32)0 || due < wait))
            {
            wait = due;
            }
        // timed out: UXEventNone (the timers then due run at the next call)
        if (_xt_ring_wait(wait) == (i32)0)
            {
            return;
            }
        if (_xt_ring_read(&r[0]) < (i32)0)
            {
            return;
            }
        self.decodeRing(&r[0], ev);
        }
    void pumpMessages(i32 timeoutMs, UXEvent* ev)
        {
        // Drain ticks without consuming input: present accumulated damage, and
        // leave anything that is real input in the ring for nextEvent.
        ev.init();
        self.webPresentAll();
        }
    i32 windowAtPoint(i32 x, i32 y)
        {
        return gWebFront;
        }
    // A toolkit-drawn drag (slider knob, scrollbar thumb, split divider):
    // block on the ring once per step — §3's third blocking primitive.  A
    // move returns 1 with the point (window coords ARE canvas coords), the
    // release ends the drag with 0.  Ticks present accumulated damage so the
    // drag paints live; a quiet ring ends the drag rather than wedging the
    // worker.  (§5 web-scroll's seam: the scrollbar drag rides this.)
    // a view may loop on trackDragStep inside its mouseDown
    bool dragTrackingIsModal(void)
        {
        return true;
        }
    i32 trackDragStep(i32* x, i32* y)
        {
        return self.webDragStep(x, y, (i32)0);
        }
    i32 trackDragStepWithin(i32* x, i32* y, i32 ms)
        {
        return self.webDragStep(x, y, ms > (i32)0 ? ms : (i32)1);
        }
    // One drag step; within > 0: give up after that many ms of nothing (2), the press still held.
    i32 webDragStep(i32* x, i32* y, i32 within)
        {
        i32 scripted = uxScriptedDragStep(x, y, within);
        if (scripted >= (i32)0)
            {
            return scripted; // a path a test scripted (UXWindow.scriptDragTo): not the platform's pointer
            }
        if (gInputReplay)
            {
            return (i32)0;
            }
        // the release that came in behind the last step's moves
        if (gWebDragEnded)
            {
            gWebDragEnded = false;
            gWebDragging = false;
            return (i32)0;
            }
        gWebDragging = true;
        i32 deadline = self.nowMs() + within;
        i32 r[8];
        for (;;)
            {
            // A pointer held still sends nothing: wait as long as it takes.  The page script sends the
            // release wherever it happens, and one when the page loses the focus, so the wait ends.
            // against a deadline: the frame ticks that arrive meanwhile must not restart the wait
            i32 wait = (i32)4000;
            if (within > (i32)0)
                {
                wait = deadline - self.nowMs();
                if (wait <= (i32)0)
                    {
                    return (i32)2; // nothing within the time: still held, still where it was
                    }
                }
            if (_xt_ring_wait(wait) == (i32)0)
                {
                if (within > (i32)0)
                    {
                    return (i32)2;
                    }
                continue;
                }
            if (_xt_ring_read(&r[0]) < (i32)0)
                {
                gWebDragging = false;
                return (i32)0;
                }
            if (r[0] == (i32)20)
                {
                gUXModifiers = (u16)r[1]; // a modifier pressed or released mid-drag
                }
            if (r[0] == (i32)3)
                {
                x[0] = r[1] - gWebWinX[gWebFront];
                y[0] = r[2] - gWebWinY[gWebFront];
                // The moves queued behind this one: the newest is where the pointer is, and a view
                // that takes longer to draw than the moves come in would otherwise fall further and
                // further behind.  A release among them ends the drag at the next step.
                while (_xt_ring_wait((i32)0) != (i32)0 && _xt_ring_read(&r[0]) >= (i32)0)
                    {
                    if (r[0] == (i32)3)
                        {
                        x[0] = r[1] - gWebWinX[gWebFront];
                        y[0] = r[2] - gWebWinY[gWebFront];
                        }
                    else if (r[0] == (i32)20)
                        {
                        gUXModifiers = (u16)r[1];
                        }
                    else if (r[0] == (i32)2)
                        {
                        gWebDragEnded = true;
                        break;
                        }
                    }
                return (i32)1;
                }
            if (r[0] == (i32)2)
                {
                gWebDragging = false;
                return (i32)0;
                }
            if (r[0] == (i32)6)
                {
                self.webPresentAll();
                }
            }
        }

    i32 liveNativeCount(void)
        {
        return gWebNative;
        }
    // ---- GL ------------------------------------------------------------------
    // WebGL2, and the SURFACE is the host's: a canvas made at realization, a
    // context the host makes on request, a viewport the host sets from the
    // canvas and its devicePixelRatio, and a present the browser does itself (so
    // ux_gl_present is a bookkeeping call, not a swap, which is why the seam
    // calls the web's present a no-op).  Where the host has no GL, ux_gl_* are
    // no-ops and makeGLContext returns 0, and the view paints drawRect.
    pointer gWebGlPeer[16];
    i32 gWebGlHandle[16];
    i32 gWebGlNode[16];
    i32 gWebGlCount;

    void glBindPeer(pointer peer, i32 handle, i32 node)
        {
        if (peer == (pointer)0)
            {
            return; // the peer exists only from makeGL on: retried every realize
            }
        for (i32 k = (i32)0; k < self.gWebGlCount; k = k + (i32)1)
            {
            if (self.gWebGlPeer[k] == peer)
                {
                return;
                }
            }
        if (self.gWebGlCount >= (i32)16)
            {
            return;
            }
        self.gWebGlPeer[self.gWebGlCount] = peer;
        self.gWebGlHandle[self.gWebGlCount] = handle;
        self.gWebGlNode[self.gWebGlCount] = node;
        self.gWebGlCount = self.gWebGlCount + (i32)1;
        }
    i32 glSlot(pointer view)
        {
        for (i32 k = (i32)0; k < self.gWebGlCount; k = k + (i32)1)
            {
            if (self.gWebGlPeer[k] == view)
                {
                return k;
                }
            }
        return (i32)-1;
        }

    i32 glKind(void)
        {
        return (i32)UX_GL_WEBGL2;
        }
    // The GL canvas is a sibling of the 2-D canvas, composited by the browser in one step.
    bool compositesWithGL(void)
        {
        return true;
        }
    pointer glProc(u8* name)
        {
        // The web's entry points are HOST IMPORTS the renderer declares, exactly as
        // on Apple: the link is the loader.  This is not a choice -- taking the
        // address of an import compiles but produces a funcref that traps when
        // called ("null function or function signature mismatch"), so a pointer
        // answer here could never be called.  A renderer on this backend declares
        // glFoo directly and never asks.
        return (pointer)0;
        }
    pointer makeGLContext(pointer view)
        {
        i32 k = self.glSlot(view);
        if (k < (i32)0)
            {
            return (pointer)0; // no surface (the span was never realized)
            }
        if (ux_gl_make_current(self.gWebGlHandle[k], self.gWebGlNode[k]) == (i32)0)
            {
            return (pointer)0; // no GL: the view keeps its drawRect fallback
            }
        ux_gl_viewport(self.gWebGlHandle[k], self.gWebGlNode[k]);
        return (pointer)(k + (i32)1); // the opaque token, never the host's context
        }
    void destroyGLContext(pointer view)
        {
        // The host owns the context and frees it with the window; there is nothing
        // to delete here, and releasing the token is the whole of it.
        }
    void resizeGL(pointer view, i32 w, i32 h)
        {
        i32 k = self.glSlot(view);
        if (k >= (i32)0)
            {
            ux_gl_viewport(self.gWebGlHandle[k], self.gWebGlNode[k]);
            }
        }
    void presentGL(pointer view)
        {
        i32 k = self.glSlot(view);
        if (k >= (i32)0)
            {
            ux_gl_present(self.gWebGlHandle[k], self.gWebGlNode[k]);
            }
        }
    void glSetSwapInterval(i32 interval)
        {
        // The browser paces the frame against the display and gives no interval
        // seam; there is nothing here to set.
        }
    // a GL view's drawable and its last frame: the view's WebGL canvas, which keeps its frame
    i32 glDrawableSize(pointer view, i32* pw, i32* ph)
        {
        i32 k = self.glSlot(view);
        return k >= (i32)0 ? ux_gl_drawable(self.gWebGlHandle[k], self.gWebGlNode[k], pw, ph) : (i32)0;
        }
    i32 glReadFrame(pointer view, u32* out, i32 pw, i32 ph)
        {
        i32 k = self.glSlot(view);
        return k >= (i32)0 ? ux_gl_read(self.gWebGlHandle[k], self.gWebGlNode[k], out, pw, ph) : (i32)0;
        }

    // The frame clock: the neutral loop calls fn (its nextEvent takes the wait, so a turn
    // comes round with no input).  This driver has no turn of its own to offer -- it does
    // not own the loop -- so the answer is false and UXApplication paces itself.
    bool setTurnHook(turnHook_t* fn, i32 ms)
        {
        return false;
        }
    // posted work: the web build has no RunLoop, so nothing is ever posted from another one
    void setPostedHook(turnHook_t* fn)
        {
        }
    void wakeForPosted(void)
        {
        }
    // busy: a page cannot opt out of the browser's background throttling
    void setBusy(bool busy, u8* reason)
        {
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
    void requestStop(void)
        {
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
    }
