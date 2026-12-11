// UXWin32Acc.xc — UXView's accessibility on Windows, through Active Accessibility (MSAA), which
// Narrator and every other screen reader read, directly or through UI Automation's MSAA proxy.
//
// - A native control takes its item's label, hint, value and role as Dynamic Annotation
//   (IAccPropServices on its window): the control's own accessibility object answers with them, and a
//   control hidden from accessibility is annotated invisible.
// - The window's drawn views and their parts become elements of the window's client object: the
//   window answers WM_GETOBJECT for OBJID_CLIENT with an IAccessible of its own, whose children are
//   the standard client object's (the native controls' windows) followed by one simple element per
//   item, each with its name, value, description, role, state and screen location, and hit-testing
//   and navigation among them.  A custom role (and a heading, which MSAA has no number for) is a role
//   string, which UI Automation reads as the element's localized control type.
// - For UI Automation (Narrator), the window answers WM_GETOBJECT for UIA's root id with a fragment
//   root of its own whose fragments are the same elements, each with a real control type, a localized
//   type for a custom role or a heading (and a heading level), help text, item status for its value,
//   and an assertive live setting for an alert.  UIA's MSAA proxy keeps role strings to itself, so the
//   MSAA object alone would leave a heading without its role.  A native control hidden from
//   accessibility is also annotated as neither control nor content in UIA's terms.
// - UXAccessibility.announce goes through UI Automation's notification event (Windows 10 1709 on),
//   raised from the window's provider.
//
// Everything is loaded by name (oleacc, oleaut32, ole32, uiautomationcore), and COM is called by
// vtable slot, the slot numbers being oleacc.h's and UIAutomationCore.h's.
#import "UXWin32.h.xc"
#import "UXLibc.xc"

i32 CoInitializeEx(pointer reserved, u32 flags);
pointer GetForegroundWindow();

typedef i32 WAFn0(pointer obj);
typedef i32 WAFnP(pointer obj, pointer a);
typedef i32 WAFnPP(pointer obj, pointer a, pointer b);
typedef i32 WAFnIP(pointer obj, i32 a, pointer b);
typedef i32 WAFnIPP(pointer obj, i32 a, pointer b, pointer c);
typedef i32 WAFnPPPPP(pointer obj, pointer a, pointer b, pointer c, pointer d, pointer e);
typedef i32 WAFnIIP(pointer obj, i32 a, i32 b, pointer c);
typedef i32 WAHwndPropStrFn(pointer obj, pointer hwnd, u32 idObject, u32 idChild, pointer prop, pointer str);
typedef i32 WAHwndPropFn(pointer obj, pointer hwnd, u32 idObject, u32 idChild, pointer prop, pointer variant);
typedef i32 WAClearPropsFn(pointer obj, pointer hwnd, u32 idObject, u32 idChild, pointer props, i32 n);
typedef pointer WASysAllocFn(pointer wide);
typedef void WASysFreeFn(pointer bstr);
typedef i32 WAStdObjFn(pointer hwnd, i32 idObject, pointer riid, pointer* out);
typedef pointer WALresultFn(pointer riid, pointer wp, pointer obj);
typedef void WANotifyFn(u32 event, pointer hwnd, i32 idObject, i32 idChild);
typedef i32 WACoCreateFn(pointer clsid, pointer outer, u32 ctx, pointer riid, pointer* out);
typedef i32 WAHostFn(pointer hwnd, pointer* out);
typedef i32 WARaiseNoteFn(pointer provider, i32 kind, i32 processing, pointer text, pointer activity);
typedef void WAOriginFn(i32 handle, i32* dx, i32* dy);
typedef pointer WAReturnProvFn(pointer hwnd, pointer wp, pointer lp, pointer provider);
typedef pointer WASafeVecFn(u16 vt, i32 lbound, u32 n);
typedef i32 WASafeDataFn(pointer sa, pointer* data);
typedef i32 WASafeUnFn(pointer sa);

#define WA_E_NOINTERFACE (i32)$80004002
#define WA_E_NOTIMPL (i32)$80004001
#define WA_E_INVALIDARG (i32)$80070057
#define WA_DISP_E_MEMBERNOTFOUND (i32)$80020003
#define WA_S_FALSE (i32)1
#define WA_VT_EMPTY 0
#define WA_VT_I4 3
#define WA_VT_BSTR 8
#define WA_VT_DISPATCH 9
#define WA_OBJID_CLIENT (i32)-4

// GUIDs as their 16 bytes (oleacc.h, UIAutomationCore.h)
u8 gWAIidUnknown[16] = {0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46};
u8 gWAIidDispatch[16] = {0x00, 0x04, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46};
u8 gWAIidAccessible[16] = {0xe0, 0x36, 0x87, 0x61, 0x3d, 0x3c, 0xcf, 0x11, 0x81, 0x0c, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71};
u8 gWAClsidPropSvc[16] = {0x0b, 0x35, 0xf8, 0xb5, 0x48, 0x05, 0xb1, 0x48, 0xa6, 0xee, 0x88, 0xbd, 0x00, 0xb4, 0xa5, 0xe7};
u8 gWAIidPropSvc[16] = {0x76, 0xe7, 0x26, 0x6e, 0xf0, 0x04, 0x5d, 0x49, 0x80, 0xe4, 0x33, 0x30, 0x35, 0x2e, 0x31, 0x69};
u8 gWAIidProvSimple[16] = {0xd1, 0x68, 0xdd, 0xd6, 0xfd, 0x86, 0x32, 0x43, 0x86, 0x66, 0x9a, 0xbe, 0xde, 0xa2, 0xd2, 0x4c};
u8 gWAIidFragment[16] = {0xa8, 0x3d, 0x06, 0xf7, 0x59, 0x83, 0x9c, 0x43, 0x92, 0x97, 0xbb, 0xc5, 0x29, 0x9a, 0x7d, 0x87};
u8 gWAIidFragRoot[16] = {0xa5, 0xe2, 0x0c, 0x62, 0x8f, 0xab, 0xa9, 0x40, 0x86, 0xcb, 0xde, 0x3c, 0x75, 0x59, 0x9b, 0x58};
// UIA's IsControlElement and IsContentElement, as annotation property ids
u8 gWAUiaHide[32] = {
    0x85, 0x50, 0xf3, 0x95, 0xcc, 0xab, 0xfd, 0x4a, 0xa5, 0xf4, 0xdb, 0xb4, 0x6c, 0x23, 0x0f, 0xdb,
    0xa8, 0x64, 0xda, 0x4b, 0xd8, 0xf5, 0x0b, 0x48, 0x81, 0x55, 0xef, 0x2e, 0x89, 0xad, 0xb6, 0x72
};
// PROPID_ACC_NAME, _VALUE, _DESCRIPTION, _ROLE, _STATE: five GUIDs, one after the other
u8 gWAProps[80] = {
    0xf8, 0x3d, 0x8d, 0x60, 0x28, 0x81, 0xa7, 0x4a, 0xa4, 0x28, 0xf5, 0x5e, 0x49, 0x26, 0x72, 0x91, // name
    0x43, 0xe4, 0x3f, 0x12, 0x1a, 0x21, 0x15, 0x46, 0x95, 0x27, 0xc4, 0x5a, 0x7e, 0x93, 0x71, 0x7a, // value
    0xe4, 0xdf, 0x48, 0x4d, 0x3f, 0xbd, 0x1f, 0x49, 0xa6, 0x48, 0x49, 0x2d, 0x6f, 0x20, 0xc5, 0x88, // description
    0xf2, 0x5f, 0x90, 0xcb, 0xd1, 0x7b, 0x05, 0x4c, 0xb3, 0xc8, 0xe6, 0xc2, 0x41, 0x36, 0x4d, 0x70, // role
    0xb0, 0xd5, 0xd4, 0xa8, 0x21, 0x0a, 0xd0, 0x42, 0xa5, 0xc0, 0x51, 0x4e, 0x98, 0x4f, 0x45, 0x7b  // state
};

// ---- the calls, by name ------------------------------------------------------------------------
bool gWALoaded;
WASysAllocFn* gWASysAlloc;
WASysFreeFn* gWASysFree;
WAStdObjFn* gWAStdObj;
WALresultFn* gWALresult;
WANotifyFn* gWANotify;
WACoCreateFn* gWACoCreate;
WAHostFn* gWAHost;
WARaiseNoteFn* gWARaiseNote;
WAReturnProvFn* gWAReturnProv;
WASafeVecFn* gWASafeVec;
WASafeDataFn* gWASafeData;
WASafeUnFn* gWASafeUn;
pointer gWAUSimpleVtbl[7]; // a fragment's three interfaces, each its own vtable after IUnknown's three:
pointer gWAUFragVtbl[9];   // IRawElementProviderSimple, IRawElementProviderFragment and (the root's)
pointer gWAURootVtbl[5];   // IRawElementProviderFragmentRoot
pointer gWAPropSvc;         // the IAccPropServices, made once
WAOriginFn* gWAOrigin;      // the driver: where a window's content is scrolled to
pointer gWAVtbl[28];        // the client object's vtable (IUnknown, IDispatch, IAccessible)
pointer gWAProvVtbl[7];     // the announcer's (IUnknown, IRawElementProviderSimple)
bool wa_load()
    {
    if (!gWALoaded)
        {
        gWALoaded = true;
        pointer acc = LoadLibraryA("oleacc.dll");
        pointer aut = LoadLibraryA("oleaut32.dll");
        pointer ole = LoadLibraryA("ole32.dll");
        pointer usr = LoadLibraryA("user32.dll");
        pointer uia = LoadLibraryA("uiautomationcore.dll");
        if (acc != (pointer)0)
            {
            gWAStdObj = (WAStdObjFn*)GetProcAddress(acc, (u8*)"CreateStdAccessibleObject");
            gWALresult = (WALresultFn*)GetProcAddress(acc, (u8*)"LresultFromObject");
            }
        if (aut != (pointer)0)
            {
            gWASysAlloc = (WASysAllocFn*)GetProcAddress(aut, (u8*)"SysAllocString");
            gWASysFree = (WASysFreeFn*)GetProcAddress(aut, (u8*)"SysFreeString");
            gWASafeVec = (WASafeVecFn*)GetProcAddress(aut, (u8*)"SafeArrayCreateVector");
            gWASafeData = (WASafeDataFn*)GetProcAddress(aut, (u8*)"SafeArrayAccessData");
            gWASafeUn = (WASafeUnFn*)GetProcAddress(aut, (u8*)"SafeArrayUnaccessData");
            }
        if (ole != (pointer)0)
            {
            gWACoCreate = (WACoCreateFn*)GetProcAddress(ole, (u8*)"CoCreateInstance");
            }
        if (usr != (pointer)0)
            {
            gWANotify = (WANotifyFn*)GetProcAddress(usr, (u8*)"NotifyWinEvent");
            }
        if (uia != (pointer)0)
            {
            gWAHost = (WAHostFn*)GetProcAddress(uia, (u8*)"UiaHostProviderFromHwnd");
            gWARaiseNote = (WARaiseNoteFn*)GetProcAddress(uia, (u8*)"UiaRaiseNotificationEvent");
            gWAReturnProv = (WAReturnProvFn*)GetProcAddress(uia, (u8*)"UiaReturnRawElementProvider");
            }
        CoInitializeEx((pointer)0, (u32)2); // COINIT_APARTMENTTHREADED (S_FALSE when it already is)
        if (gWACoCreate != (WACoCreateFn*)0)
            {
            gWACoCreate((pointer)&gWAClsidPropSvc[0], (pointer)0, (u32)1, (pointer)&gWAIidPropSvc[0], &gWAPropSvc);
            }
        wa_vtables();
        }
    return gWAStdObj != (WAStdObjFn*)0 && gWALresult != (WALresultFn*)0 && gWASysAlloc != (WASysAllocFn*)0;
    }

// ---- strings -------------------------------------------------------------------------------------
// UTF-8 to a malloc'd UTF-16 string (0 for 0)
u16* wa_wide(u8* s)
    {
    if (s == (u8*)0)
        {
        return (u16*)0;
        }
    i32 n = (i32)0;
    while (s[n] != (u8)0)
        {
        n = n + (i32)1;
        }
    u16* w = (u16*)malloc((u32)((n + (i32)1) * (i32)2));
    i32 i = (i32)0;
    i32 k = (i32)0;
    while (i < n)
        {
        u32 b = (u32)s[i];
        u32 cp = b;
        i32 more = (i32)0;
        if (b >= (u32)$F0)
            {
            cp = b & (u32)7;
            more = (i32)3;
            }
        else if (b >= (u32)$E0)
            {
            cp = b & (u32)15;
            more = (i32)2;
            }
        else if (b >= (u32)$C0)
            {
            cp = b & (u32)31;
            more = (i32)1;
            }
        i = i + (i32)1;
        while (more > (i32)0 && i < n && ((u32)s[i] & (u32)$C0) == (u32)$80)
            {
            cp = (cp << (u32)6) | ((u32)s[i] & (u32)63);
            i = i + (i32)1;
            more = more - (i32)1;
            }
        if (cp >= (u32)$10000)
            {
            cp = cp - (u32)$10000;
            w[k] = (u16)((u32)$D800 + (cp >> (u32)10));
            w[k + (i32)1] = (u16)((u32)$DC00 + (cp & (u32)$3FF));
            k = k + (i32)2;
            }
        else
            {
            w[k] = (u16)cp;
            k = k + (i32)1;
            }
        }
    w[k] = (u16)0;
    return w;
    }
bool wa_same(u8* a, u8* b)
    {
    if (a == (u8*)0 || b == (u8*)0)
        {
        return a == b;
        }
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
u8* wa_dup(u8* s)
    {
    if (s == (u8*)0)
        {
        return (u8*)0;
        }
    i32 n = (i32)0;
    while (s[n] != (u8)0)
        {
        n = n + (i32)1;
        }
    u8* d = (u8*)malloc((u32)(n + (i32)1));
    for (i32 i = (i32)0; i <= n; i = i + (i32)1)
        {
        d[i] = s[i];
        }
    return d;
    }

// ---- COM by slot -------------------------------------------------------------------------------
pointer wa_slot(pointer obj, i32 i)
    {
    pointer* vt = *((pointer**)obj);
    return vt[i];
    }
void wa_release(pointer obj)
    {
    if (obj != (pointer)0)
        {
        WAFn0* f = (WAFn0*)wa_slot(obj, (i32)2);
        f(obj);
        }
    }
bool wa_sameIid(u8* a, u8* b)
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
// a VARIANT: its type in the first two bytes, its value at 8
i32 wa_vt(pointer v)
    {
    return (i32)*(u16*)v;
    }
i32 wa_childOf(pointer v)
    {
    if (v == (pointer)0 || wa_vt(v) != (i32)WA_VT_I4)
        {
        return (i32)0;
        }
    return *(i32*)((u8*)v + (i32)8);
    }
void wa_setI4(pointer v, i32 n)
    {
    u8* b = (u8*)v;
    for (i32 i = (i32)0; i < (i32)16; i = i + (i32)1)
        {
        b[i] = (u8)0;
        }
    *(u16*)v = (u16)WA_VT_I4;
    *(i32*)(b + (i32)8) = n;
    }
void wa_setEmpty(pointer v)
    {
    u8* b = (u8*)v;
    for (i32 i = (i32)0; i < (i32)16; i = i + (i32)1)
        {
        b[i] = (u8)0;
        }
    }
void wa_setPtr(pointer v, i32 vt, pointer p)
    {
    wa_setEmpty(v);
    *(u16*)v = (u16)vt;
    *(pointer*)((u8*)v + (i32)8) = p;
    }
pointer wa_bstr(u8* s)
    {
    u16* w = wa_wide(s);
    pointer b = gWASysAlloc((pointer)w);
    free((pointer)w);
    return b;
    }

// ---- a window's elements -------------------------------------------------------------------------
// One drawn view or part, as the client object answers for it: its words (UTF-8), its MSAA role (or a
// role string) and its frame in the window's content.
class W32AccEl : Object
    {
    u8* name;
    u8* value;
    u8* desc;
    u8* roleWords; // a custom role's words, or "heading"; 0 for a numbered role
    i32 role;      // ROLE_SYSTEM_*
    i32 x;
    i32 y;
    i32 w;
    i32 h;
    void dealloc(void)
        {
        free((pointer)name);
        free((pointer)value);
        free((pointer)desc);
        free((pointer)roleWords);
        }
    }
Array* gWAEls[64];      // per window handle, the elements the last sync made
Array* gWANext[64];     // the elements of the sync in progress
pointer gWAHwnd[64];    // the window each handle draws in
i32 gWASaid;            // for the tests: announcements made, and the last one's words and answer
u8* gWASaidText;
i32 gWASaidHr;

// The client object: four words -- its vtable, its reference count, its window handle, and the
// standard client object it hands everything that is not one of its elements.
i32 wa_handleOf(pointer self_)
    {
    return (i32)((i64*)self_)[2];
    }
pointer wa_stdOf(pointer self_)
    {
    return (pointer)((i64*)self_)[3];
    }
i32 wa_stdCount(pointer self_)
    {
    i32 n = (i32)0;
    pointer std = wa_stdOf(self_);
    WAFnP* f = (WAFnP*)wa_slot(std, (i32)8); // get_accChildCount
    if (f(std, (pointer)&n) < (i32)0)
        {
        return (i32)0;
        }
    return n;
    }
Array* wa_elsOf(pointer self_)
    {
    i32 h = wa_handleOf(self_);
    return h > (i32)0 && h < (i32)64 ? gWAEls[h] : (Array*)0;
    }
i32 wa_elCount(pointer self_)
    {
    Array* a = wa_elsOf(self_);
    return a != (Array*)0 ? (i32)a.count() : (i32)0;
    }
// the element a child id names (0 when it names the object itself or a native control's window)
W32AccEl* wa_el(pointer self_, i32 id)
    {
    i32 k = id - wa_stdCount(self_) - (i32)1;
    Array* a = wa_elsOf(self_);
    if (id <= (i32)0 || a == (Array*)0 || k < (i32)0 || k >= (i32)a.count())
        {
        return (W32AccEl*)0;
        }
    return (W32AccEl*)a.get((u32)k);
    }

i32 wa_QI(pointer self_, pointer riid, pointer* out)
    {
    u8* want = (u8*)riid;
    if (wa_sameIid(want, &gWAIidUnknown[0]) || wa_sameIid(want, &gWAIidDispatch[0]) || wa_sameIid(want, &gWAIidAccessible[0]))
        {
        out[0] = self_;
        ((i64*)self_)[1] = ((i64*)self_)[1] + (i64)1;
        return (i32)0;
        }
    out[0] = (pointer)0;
    return WA_E_NOINTERFACE;
    }
u32 wa_AddRef(pointer self_)
    {
    i64* h = (i64*)self_;
    h[1] = h[1] + (i64)1;
    return (u32)h[1];
    }
u32 wa_Release(pointer self_)
    {
    i64* h = (i64*)self_;
    h[1] = h[1] - (i64)1;
    u32 left = (u32)h[1];
    if (h[1] <= (i64)0)
        {
        wa_release((pointer)h[3]);
        free(self_);
        }
    return left;
    }
i32 wa_TypeInfoCount(pointer self_, u32* n)
    {
    n[0] = (u32)0;
    return (i32)0;
    }
i32 wa_NotImpl4(pointer self_, pointer a, pointer b, pointer c)
    {
    return WA_E_NOTIMPL;
    }
i32 wa_NotImpl8(pointer self_, pointer a, pointer b, pointer c, pointer d, pointer e, pointer f, pointer g, pointer h)
    {
    return WA_E_NOTIMPL;
    }
i32 wa_Parent(pointer self_, pointer* out)
    {
    pointer std = wa_stdOf(self_);
    WAFnP* f = (WAFnP*)wa_slot(std, (i32)7);
    return f(std, (pointer)out);
    }
i32 wa_ChildCount(pointer self_, i32* out)
    {
    out[0] = wa_stdCount(self_) + wa_elCount(self_);
    return (i32)0;
    }
i32 wa_Child(pointer self_, pointer v, pointer* out)
    {
    i32 id = wa_childOf(v);
    out[0] = (pointer)0;
    if (id >= (i32)1 && id <= wa_stdCount(self_))
        {
        pointer std = wa_stdOf(self_);
        WAFnPP* f = (WAFnPP*)wa_slot(std, (i32)9);
        return f(std, v, (pointer)out);
        }
    return wa_el(self_, id) != (W32AccEl*)0 ? WA_S_FALSE : WA_E_INVALIDARG; // a simple element: no object
    }
// a BSTR property: an element's words (S_FALSE with none), anything else the standard object's
i32 wa_text(pointer self_, i32 slot, i32 which, pointer v, pointer* out)
    {
    W32AccEl* e = wa_el(self_, wa_childOf(v));
    if (e == (W32AccEl*)0)
        {
        pointer std = wa_stdOf(self_);
        WAFnPP* f = (WAFnPP*)wa_slot(std, slot);
        return f(std, v, (pointer)out);
        }
    u8* s = which == (i32)0 ? e.name : which == (i32)1 ? e.value : which == (i32)2 ? e.desc : (u8*)0;
    out[0] = s != (u8*)0 ? wa_bstr(s) : (pointer)0;
    return s != (u8*)0 ? (i32)0 : WA_S_FALSE;
    }
i32 wa_Name(pointer self_, pointer v, pointer* out)
    {
    return wa_text(self_, (i32)10, (i32)0, v, out);
    }
i32 wa_Value(pointer self_, pointer v, pointer* out)
    {
    return wa_text(self_, (i32)11, (i32)1, v, out);
    }
i32 wa_Description(pointer self_, pointer v, pointer* out)
    {
    return wa_text(self_, (i32)12, (i32)2, v, out);
    }
i32 wa_Help(pointer self_, pointer v, pointer* out)
    {
    return wa_text(self_, (i32)15, (i32)9, v, out);
    }
i32 wa_Shortcut(pointer self_, pointer v, pointer* out)
    {
    return wa_text(self_, (i32)17, (i32)9, v, out);
    }
i32 wa_DefaultAction(pointer self_, pointer v, pointer* out)
    {
    return wa_text(self_, (i32)20, (i32)9, v, out);
    }
i32 wa_Role(pointer self_, pointer v, pointer out)
    {
    W32AccEl* e = wa_el(self_, wa_childOf(v));
    if (e == (W32AccEl*)0)
        {
        pointer std = wa_stdOf(self_);
        WAFnPP* f = (WAFnPP*)wa_slot(std, (i32)13);
        return f(std, v, out);
        }
    if (e.roleWords != (u8*)0)
        {
        wa_setPtr(out, (i32)WA_VT_BSTR, wa_bstr(e.roleWords));
        }
    else
        {
        wa_setI4(out, e.role);
        }
    return (i32)0;
    }
i32 wa_State(pointer self_, pointer v, pointer out)
    {
    W32AccEl* e = wa_el(self_, wa_childOf(v));
    if (e == (W32AccEl*)0)
        {
        pointer std = wa_stdOf(self_);
        WAFnPP* f = (WAFnPP*)wa_slot(std, (i32)13 + (i32)1);
        return f(std, v, out);
        }
    wa_setI4(out, e.role == (i32)$29 ? (i32)$40 : (i32)0); // static text is read-only
    return (i32)0;
    }
i32 wa_HelpTopic(pointer self_, pointer file, pointer v, pointer topic)
    {
    if (wa_el(self_, wa_childOf(v)) != (W32AccEl*)0)
        {
        return WA_S_FALSE;
        }
    pointer std = wa_stdOf(self_);
    WAFnPPPPP* f = (WAFnPPPPP*)wa_slot(std, (i32)16);
    return f(std, file, v, topic, (pointer)0, (pointer)0);
    }
i32 wa_Focus(pointer self_, pointer out)
    {
    pointer std = wa_stdOf(self_);
    WAFnP* f = (WAFnP*)wa_slot(std, (i32)18);
    return f(std, out);
    }
i32 wa_Selection(pointer self_, pointer out)
    {
    pointer std = wa_stdOf(self_);
    WAFnP* f = (WAFnP*)wa_slot(std, (i32)19);
    return f(std, out);
    }
i32 wa_Select(pointer self_, i32 flags, pointer v)
    {
    if (wa_el(self_, wa_childOf(v)) != (W32AccEl*)0)
        {
        return WA_DISP_E_MEMBERNOTFOUND;
        }
    pointer std = wa_stdOf(self_);
    WAFnIP* f = (WAFnIP*)wa_slot(std, (i32)21);
    return f(std, flags, v);
    }
// an element's frame on the screen
void wa_screenRect(pointer self_, W32AccEl* e, i32* x, i32* y)
    {
    i32 h = wa_handleOf(self_);
    i32 dx = (i32)0;
    i32 dy = (i32)0;
    if (gWAOrigin != (WAOriginFn*)0)
        {
        gWAOrigin(h, &dx, &dy);
        }
    POINT p;
    p.x = e.x - dx;
    p.y = e.y - dy;
    ClientToScreen(gWAHwnd[h], (pointer)&p);
    x[0] = p.x;
    y[0] = p.y;
    }
i32 wa_Location(pointer self_, i32* l, i32* t, i32* w, i32* hh, pointer v)
    {
    W32AccEl* e = wa_el(self_, wa_childOf(v));
    if (e == (W32AccEl*)0)
        {
        pointer std = wa_stdOf(self_);
        WAFnPPPPP* f = (WAFnPPPPP*)wa_slot(std, (i32)22);
        return f(std, (pointer)l, (pointer)t, (pointer)w, (pointer)hh, v);
        }
    wa_screenRect(self_, e, l, t);
    w[0] = e.w;
    hh[0] = e.h;
    return (i32)0;
    }
// Navigation: the native controls' windows first (the standard object knows them), then the elements.
i32 wa_Navigate(pointer self_, i32 dir, pointer v, pointer out)
    {
    i32 id = wa_childOf(v);
    i32 ns = wa_stdCount(self_);
    i32 ne = wa_elCount(self_);
    wa_setEmpty(out);
    pointer std = wa_stdOf(self_);
    WAFnIPP* f = (WAFnIPP*)wa_slot(std, (i32)23);
    if (id == (i32)0)
        {
        if (dir == (i32)7 && ns == (i32)0 && ne > (i32)0) // NAVDIR_FIRSTCHILD with only elements
            {
            wa_setI4(out, (i32)1);
            return (i32)0;
            }
        if (dir == (i32)8 && ne > (i32)0) // NAVDIR_LASTCHILD
            {
            wa_setI4(out, ns + ne);
            return (i32)0;
            }
        return f(std, dir, v, out);
        }
    if (id <= ns)
        {
        if (dir == (i32)5 && id == ns && ne > (i32)0) // NAVDIR_NEXT from the last window: the first element
            {
            wa_setI4(out, ns + (i32)1);
            return (i32)0;
            }
        return f(std, dir, v, out);
        }
    if (dir == (i32)5 && id < ns + ne)
        {
        wa_setI4(out, id + (i32)1);
        return (i32)0;
        }
    if (dir == (i32)6 && id > ns + (i32)1) // NAVDIR_PREVIOUS
        {
        wa_setI4(out, id - (i32)1);
        return (i32)0;
        }
    if (dir == (i32)6 && id == ns + (i32)1 && ns > (i32)0)
        {
        pointer last = (pointer)0;
        u8 lv[24];
        wa_setI4((pointer)&lv[0], ns);
        WAFnPP* gc = (WAFnPP*)wa_slot(std, (i32)9);
        if (gc(std, (pointer)&lv[0], (pointer)&last) == (i32)0 && last != (pointer)0)
            {
            wa_setPtr(out, (i32)WA_VT_DISPATCH, last);
            }
        else
            {
            wa_setI4(out, ns);
            }
        return (i32)0;
        }
    return WA_S_FALSE;
    }
// A point: a native control's window if the standard object finds one there, else the topmost element.
i32 wa_HitTest(pointer self_, i32 x, i32 y, pointer out)
    {
    pointer std = wa_stdOf(self_);
    WAFnIIP* f = (WAFnIIP*)wa_slot(std, (i32)24);
    i32 hr = f(std, x, y, out);
    if (hr != (i32)0 || wa_vt(out) != (i32)WA_VT_I4 || wa_childOf(out) != (i32)0)
        {
        return hr;
        }
    Array* a = wa_elsOf(self_);
    i32 ns = wa_stdCount(self_);
    for (i32 k = a != (Array*)0 ? (i32)a.count() - (i32)1 : (i32)-1; k >= (i32)0; k = k - (i32)1)
        {
        W32AccEl* e = (W32AccEl*)a.get((u32)k);
        i32 ex = (i32)0;
        i32 ey = (i32)0;
        wa_screenRect(self_, e, &ex, &ey);
        if (x >= ex && x < ex + e.w && y >= ey && y < ey + e.h)
            {
            wa_setI4(out, ns + k + (i32)1);
            return (i32)0;
            }
        }
    return (i32)0;
    }
i32 wa_DoDefault(pointer self_, pointer v)
    {
    if (wa_el(self_, wa_childOf(v)) != (W32AccEl*)0)
        {
        return WA_DISP_E_MEMBERNOTFOUND;
        }
    pointer std = wa_stdOf(self_);
    WAFnP* f = (WAFnP*)wa_slot(std, (i32)25);
    return f(std, v);
    }
i32 wa_Put(pointer self_, pointer v, pointer s)
    {
    return WA_E_NOTIMPL;
    }

// ---- the announcer: a minimal UI Automation provider for a window ---------------------------------
i32 wa_pQI(pointer self_, pointer riid, pointer* out)
    {
    u8* want = (u8*)riid;
    if (wa_sameIid(want, &gWAIidUnknown[0]) || wa_sameIid(want, &gWAIidProvSimple[0]))
        {
        out[0] = self_;
        ((i64*)self_)[1] = ((i64*)self_)[1] + (i64)1;
        return (i32)0;
        }
    out[0] = (pointer)0;
    return WA_E_NOINTERFACE;
    }
u32 wa_pRelease(pointer self_)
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
i32 wa_pOptions(pointer self_, i32* out)
    {
    out[0] = (i32)2; // ProviderOptions_ServerSideProvider
    return (i32)0;
    }
i32 wa_pPattern(pointer self_, i32 id, pointer* out)
    {
    out[0] = (pointer)0;
    return (i32)0;
    }
i32 wa_pProperty(pointer self_, i32 id, pointer out)
    {
    wa_setEmpty(out);
    return (i32)0;
    }
i32 wa_pHost(pointer self_, pointer* out)
    {
    out[0] = (pointer)0;
    i32 h = (i32)((i64*)self_)[2];
    if (gWAHost == (WAHostFn*)0 || h <= (i32)0 || h >= (i32)64 || gWAHwnd[h] == (pointer)0)
        {
        return (i32)0;
        }
    return gWAHost(gWAHwnd[h], out);
    }

// ---- UI Automation: the window's fragment root and its elements' fragments ------------------------
// A fragment is six words: its three interface pointers (IRawElementProviderSimple, ...Fragment and
// ...FragmentRoot, each its own vtable, as each derives from IUnknown alone), its reference count, its
// window handle, and its element's index (-1: the root, which stands for the window's content).  A
// method reached through the second or third interface pointer steps back to the object first.
#define WA_UIA_E_ELEMENTNOTAVAILABLE (i32)$80040201
pointer wa_fragment(i32 handle, i32 index)
    {
    i64* f = (i64*)malloc((u32)48);
    ((pointer*)f)[0] = (pointer)&gWAUSimpleVtbl[0];
    ((pointer*)f)[1] = (pointer)&gWAUFragVtbl[0];
    ((pointer*)f)[2] = (pointer)&gWAURootVtbl[0];
    f[3] = (i64)1;
    f[4] = (i64)handle;
    f[5] = (i64)index;
    return (pointer)f;
    }
pointer wa_fBase(pointer p, i32 iface)
    {
    return (pointer)((u8*)p - iface * (i32)8);
    }
i32 wa_fHandle(pointer o)
    {
    return (i32)((i64*)o)[4];
    }
i32 wa_fIndex(pointer o)
    {
    return (i32)((i64*)o)[5];
    }
pointer wa_fIface(pointer o, i32 iface)
    {
    return (pointer)((u8*)o + iface * (i32)8);
    }
i32 wa_fCount(pointer o)
    {
    i32 h = wa_fHandle(o);
    return h > (i32)0 && h < (i32)64 && gWAEls[h] != (Array*)0 ? (i32)gWAEls[h].count() : (i32)0;
    }
W32AccEl* wa_fEl(pointer o)
    {
    i32 h = wa_fHandle(o);
    i32 k = wa_fIndex(o);
    if (h <= (i32)0 || h >= (i32)64 || gWAEls[h] == (Array*)0 || k < (i32)0 || k >= (i32)gWAEls[h].count())
        {
        return (W32AccEl*)0;
        }
    return (W32AccEl*)gWAEls[h].get((u32)k);
    }
// an element's frame on the screen (as wa_screenRect, for a fragment)
void wa_fScreen(pointer o, W32AccEl* e, i32* x, i32* y)
    {
    i32 h = wa_fHandle(o);
    i32 dx = (i32)0;
    i32 dy = (i32)0;
    if (gWAOrigin != (WAOriginFn*)0)
        {
        gWAOrigin(h, &dx, &dy);
        }
    POINT p;
    p.x = e.x - dx;
    p.y = e.y - dy;
    ClientToScreen(gWAHwnd[h], (pointer)&p);
    x[0] = p.x;
    y[0] = p.y;
    }
// IUnknown, for the object reached through interface iface
i32 wa_uQI(pointer o, pointer riid, pointer* out)
    {
    u8* want = (u8*)riid;
    i32 iface = (i32)-1;
    if (wa_sameIid(want, &gWAIidUnknown[0]) || wa_sameIid(want, &gWAIidProvSimple[0]))
        {
        iface = (i32)0;
        }
    else if (wa_sameIid(want, &gWAIidFragment[0]))
        {
        iface = (i32)1;
        }
    else if (wa_sameIid(want, &gWAIidFragRoot[0]) && wa_fIndex(o) < (i32)0)
        {
        iface = (i32)2;
        }
    if (iface < (i32)0)
        {
        out[0] = (pointer)0;
        return WA_E_NOINTERFACE;
        }
    ((i64*)o)[3] = ((i64*)o)[3] + (i64)1;
    out[0] = wa_fIface(o, iface);
    return (i32)0;
    }
u32 wa_uAddRef(pointer o)
    {
    i64* f = (i64*)o;
    f[3] = f[3] + (i64)1;
    return (u32)f[3];
    }
u32 wa_uRelease(pointer o)
    {
    i64* f = (i64*)o;
    f[3] = f[3] - (i64)1;
    u32 left = (u32)f[3];
    if (f[3] <= (i64)0)
        {
        free(o);
        }
    return left;
    }
i32 wa_s0QI(pointer p, pointer riid, pointer* out)
    {
    return wa_uQI(wa_fBase(p, (i32)0), riid, out);
    }
i32 wa_s1QI(pointer p, pointer riid, pointer* out)
    {
    return wa_uQI(wa_fBase(p, (i32)1), riid, out);
    }
i32 wa_s2QI(pointer p, pointer riid, pointer* out)
    {
    return wa_uQI(wa_fBase(p, (i32)2), riid, out);
    }
u32 wa_s0AddRef(pointer p)
    {
    return wa_uAddRef(wa_fBase(p, (i32)0));
    }
u32 wa_s1AddRef(pointer p)
    {
    return wa_uAddRef(wa_fBase(p, (i32)1));
    }
u32 wa_s2AddRef(pointer p)
    {
    return wa_uAddRef(wa_fBase(p, (i32)2));
    }
u32 wa_s0Release(pointer p)
    {
    return wa_uRelease(wa_fBase(p, (i32)0));
    }
u32 wa_s1Release(pointer p)
    {
    return wa_uRelease(wa_fBase(p, (i32)1));
    }
u32 wa_s2Release(pointer p)
    {
    return wa_uRelease(wa_fBase(p, (i32)2));
    }
// ---- IRawElementProviderSimple (interface 0)
i32 wa_fOptions(pointer p, i32* out)
    {
    out[0] = (i32)2; // ProviderOptions_ServerSideProvider
    return (i32)0;
    }
i32 wa_fPattern(pointer p, i32 id, pointer* out)
    {
    out[0] = (pointer)0;
    return (i32)0;
    }
void wa_setBool(pointer v, bool b)
    {
    wa_setEmpty(v);
    *(u16*)v = (u16)11; // VT_BOOL
    *(i16*)((u8*)v + (i32)8) = b ? (i16)-1 : (i16)0;
    }
// UIA's control type for an element's MSAA role
i32 wa_uiaType(W32AccEl* e)
    {
    if (e.roleWords != (u8*)0)
        {
        return wa_same(e.roleWords, (u8*)"heading") ? (i32)50020 : (i32)50025; // Text (a heading), Custom
        }
    if (e.role == (i32)$2B)
        {
        return (i32)50000; // Button
        }
    if (e.role == (i32)$28)
        {
        return (i32)50006; // Image
        }
    if (e.role == (i32)$14)
        {
        return (i32)50026; // Group
        }
    return (i32)50020; // Text (an alert too: its live setting says what it is)
    }
i32 wa_fProperty(pointer p, i32 id, pointer out)
    {
    pointer o = wa_fBase(p, (i32)0);
    wa_setEmpty(out);
    W32AccEl* e = wa_fEl(o);
    if (e == (W32AccEl*)0)
        {
        return wa_fIndex(o) < (i32)0 ? (i32)0 : WA_UIA_E_ELEMENTNOTAVAILABLE;
        }
    if (id == (i32)30005 && e.name != (u8*)0) // Name
        {
        wa_setPtr(out, (i32)WA_VT_BSTR, wa_bstr(e.name));
        }
    else if (id == (i32)30003) // ControlType
        {
        wa_setI4(out, wa_uiaType(e));
        }
    else if (id == (i32)30004 && e.roleWords != (u8*)0) // LocalizedControlType
        {
        wa_setPtr(out, (i32)WA_VT_BSTR, wa_bstr(e.roleWords));
        }
    else if (id == (i32)30173 && wa_same(e.roleWords, (u8*)"heading")) // HeadingLevel
        {
        wa_setI4(out, (i32)80051);
        }
    else if (id == (i32)30013 && e.desc != (u8*)0) // HelpText
        {
        wa_setPtr(out, (i32)WA_VT_BSTR, wa_bstr(e.desc));
        }
    else if (id == (i32)30026 && e.value != (u8*)0) // ItemStatus: the element's value
        {
        wa_setPtr(out, (i32)WA_VT_BSTR, wa_bstr(e.value));
        }
    else if (id == (i32)30135 && e.role == (i32)$08) // LiveSetting: an alert is assertive
        {
        wa_setI4(out, (i32)2);
        }
    else if (id == (i32)30016 || id == (i32)30017) // IsControlElement, IsContentElement
        {
        wa_setBool(out, true);
        }
    return (i32)0;
    }
i32 wa_fHost(pointer p, pointer* out)
    {
    pointer o = wa_fBase(p, (i32)0);
    out[0] = (pointer)0;
    i32 h = wa_fHandle(o);
    if (wa_fIndex(o) >= (i32)0 || gWAHost == (WAHostFn*)0 || h <= (i32)0 || h >= (i32)64 || gWAHwnd[h] == (pointer)0)
        {
        return (i32)0;
        }
    return gWAHost(gWAHwnd[h], out);
    }
// ---- IRawElementProviderFragment (interface 1)
// NavigateDirection: 0 parent, 1 next sibling, 2 previous sibling, 3 first child, 4 last child
i32 wa_fNavigate(pointer p, i32 dir, pointer* out)
    {
    pointer o = wa_fBase(p, (i32)1);
    out[0] = (pointer)0;
    i32 h = wa_fHandle(o);
    i32 k = wa_fIndex(o);
    i32 n = wa_fCount(o);
    i32 to = (i32)-2;
    if (k < (i32)0)
        {
        to = dir == (i32)3 && n > (i32)0 ? (i32)0 : dir == (i32)4 && n > (i32)0 ? n - (i32)1 : (i32)-2;
        }
    else if (dir == (i32)0)
        {
        to = (i32)-1;
        }
    else if (dir == (i32)1 && k + (i32)1 < n)
        {
        to = k + (i32)1;
        }
    else if (dir == (i32)2 && k > (i32)0)
        {
        to = k - (i32)1;
        }
    if (to >= (i32)-1)
        {
        out[0] = wa_fIface(wa_fragment(h, to), (i32)1);
        }
    return (i32)0;
    }
i32 wa_fRuntimeId(pointer p, pointer* out)
    {
    pointer o = wa_fBase(p, (i32)1);
    out[0] = (pointer)0;
    i32 k = wa_fIndex(o);
    if (k < (i32)0 || gWASafeVec == (WASafeVecFn*)0)
        {
        return (i32)0; // the root: its host gives it one
        }
    pointer sa = gWASafeVec((u16)WA_VT_I4, (i32)0, (u32)2);
    pointer data = (pointer)0;
    if (sa != (pointer)0 && gWASafeData(sa, &data) == (i32)0)
        {
        i32* ids = (i32*)data;
        ids[0] = (i32)3; // UiaAppendRuntimeId
        ids[1] = k + (i32)1;
        gWASafeUn(sa);
        }
    out[0] = sa;
    return (i32)0;
    }
i32 wa_fBounds(pointer p, f64* out)
    {
    pointer o = wa_fBase(p, (i32)1);
    out[0] = (f64)0;
    out[1] = (f64)0;
    out[2] = (f64)0;
    out[3] = (f64)0;
    W32AccEl* e = wa_fEl(o);
    if (e == (W32AccEl*)0)
        {
        return (i32)0;
        }
    i32 x = (i32)0;
    i32 y = (i32)0;
    wa_fScreen(o, e, &x, &y);
    out[0] = (f64)x;
    out[1] = (f64)y;
    out[2] = (f64)e.w;
    out[3] = (f64)e.h;
    return (i32)0;
    }
i32 wa_fEmbedded(pointer p, pointer* out)
    {
    out[0] = (pointer)0;
    return (i32)0;
    }
i32 wa_fSetFocus(pointer p)
    {
    return (i32)0;
    }
i32 wa_fRoot(pointer p, pointer* out)
    {
    out[0] = wa_fIface(wa_fragment(wa_fHandle(wa_fBase(p, (i32)1)), (i32)-1), (i32)2);
    return (i32)0;
    }
// ---- IRawElementProviderFragmentRoot (interface 2)
// the topmost element at a screen point, or none (the root stands for the rest)
i32 wa_fFromPoint(pointer p, f64 x, f64 y, pointer* out)
    {
    pointer o = wa_fBase(p, (i32)2);
    out[0] = (pointer)0;
    i32 h = wa_fHandle(o);
    i32 n = wa_fCount(o);
    for (i32 k = n - (i32)1; k >= (i32)0; k = k - (i32)1)
        {
        W32AccEl* e = (W32AccEl*)gWAEls[h].get((u32)k);
        i32 ex = (i32)0;
        i32 ey = (i32)0;
        wa_fScreen(o, e, &ex, &ey);
        if (x >= (f64)ex && x < (f64)(ex + e.w) && y >= (f64)ey && y < (f64)(ey + e.h))
            {
            out[0] = wa_fIface(wa_fragment(h, k), (i32)1);
            return (i32)0;
            }
        }
    return (i32)0;
    }
i32 wa_fFocus(pointer p, pointer* out)
    {
    out[0] = (pointer)0;
    return (i32)0;
    }

void wa_vtables()
    {
    gWAVtbl[0] = (pointer)&wa_QI;
    gWAVtbl[1] = (pointer)&wa_AddRef;
    gWAVtbl[2] = (pointer)&wa_Release;
    gWAVtbl[3] = (pointer)&wa_TypeInfoCount;
    gWAVtbl[4] = (pointer)&wa_NotImpl4;  // GetTypeInfo
    gWAVtbl[5] = (pointer)&wa_NotImpl8;  // GetIDsOfNames
    gWAVtbl[6] = (pointer)&wa_NotImpl8;  // Invoke
    gWAVtbl[7] = (pointer)&wa_Parent;
    gWAVtbl[8] = (pointer)&wa_ChildCount;
    gWAVtbl[9] = (pointer)&wa_Child;
    gWAVtbl[10] = (pointer)&wa_Name;
    gWAVtbl[11] = (pointer)&wa_Value;
    gWAVtbl[12] = (pointer)&wa_Description;
    gWAVtbl[13] = (pointer)&wa_Role;
    gWAVtbl[14] = (pointer)&wa_State;
    gWAVtbl[15] = (pointer)&wa_Help;
    gWAVtbl[16] = (pointer)&wa_HelpTopic;
    gWAVtbl[17] = (pointer)&wa_Shortcut;
    gWAVtbl[18] = (pointer)&wa_Focus;
    gWAVtbl[19] = (pointer)&wa_Selection;
    gWAVtbl[20] = (pointer)&wa_DefaultAction;
    gWAVtbl[21] = (pointer)&wa_Select;
    gWAVtbl[22] = (pointer)&wa_Location;
    gWAVtbl[23] = (pointer)&wa_Navigate;
    gWAVtbl[24] = (pointer)&wa_HitTest;
    gWAVtbl[25] = (pointer)&wa_DoDefault;
    gWAVtbl[26] = (pointer)&wa_Put;
    gWAVtbl[27] = (pointer)&wa_Put;
    gWAProvVtbl[0] = (pointer)&wa_pQI;
    gWAProvVtbl[1] = (pointer)&wa_AddRef;
    gWAProvVtbl[2] = (pointer)&wa_pRelease;
    gWAProvVtbl[3] = (pointer)&wa_pOptions;
    gWAProvVtbl[4] = (pointer)&wa_pPattern;
    gWAProvVtbl[5] = (pointer)&wa_pProperty;
    gWAProvVtbl[6] = (pointer)&wa_pHost;
    gWAUSimpleVtbl[0] = (pointer)&wa_s0QI;
    gWAUSimpleVtbl[1] = (pointer)&wa_s0AddRef;
    gWAUSimpleVtbl[2] = (pointer)&wa_s0Release;
    gWAUSimpleVtbl[3] = (pointer)&wa_fOptions;
    gWAUSimpleVtbl[4] = (pointer)&wa_fPattern;
    gWAUSimpleVtbl[5] = (pointer)&wa_fProperty;
    gWAUSimpleVtbl[6] = (pointer)&wa_fHost;
    gWAUFragVtbl[0] = (pointer)&wa_s1QI;
    gWAUFragVtbl[1] = (pointer)&wa_s1AddRef;
    gWAUFragVtbl[2] = (pointer)&wa_s1Release;
    gWAUFragVtbl[3] = (pointer)&wa_fNavigate;
    gWAUFragVtbl[4] = (pointer)&wa_fRuntimeId;
    gWAUFragVtbl[5] = (pointer)&wa_fBounds;
    gWAUFragVtbl[6] = (pointer)&wa_fEmbedded;
    gWAUFragVtbl[7] = (pointer)&wa_fSetFocus;
    gWAUFragVtbl[8] = (pointer)&wa_fRoot;
    gWAURootVtbl[0] = (pointer)&wa_s2QI;
    gWAURootVtbl[1] = (pointer)&wa_s2AddRef;
    gWAURootVtbl[2] = (pointer)&wa_s2Release;
    gWAURootVtbl[3] = (pointer)&wa_fFromPoint;
    gWAURootVtbl[4] = (pointer)&wa_fFocus;
    }

// ---- what the driver calls -----------------------------------------------------------------------
// MSAA's role for a UXKit role (UX_ROLE_*) and a view's kind; a heading or a custom role has a role
// string instead (roleWords).
i32 wa_msaaRole(i32 role)
    {
    if (role == (i32)1)
        {
        return (i32)$2B; // ROLE_SYSTEM_PUSHBUTTON
        }
    if (role == (i32)3)
        {
        return (i32)$28; // ROLE_SYSTEM_GRAPHIC
        }
    if (role == (i32)5)
        {
        return (i32)$08; // ROLE_SYSTEM_ALERT
        }
    if (role == (i32)6)
        {
        return (i32)$14; // ROLE_SYSTEM_GROUPING
        }
    return (i32)$29; // ROLE_SYSTEM_STATICTEXT: text, and anything drawn that says nothing else
    }
void wa_setOrigin(pointer fn)
    {
    gWAOrigin = (WAOriginFn*)fn;
    }
// a sync begins: the window's elements are made again from its items
void wa_begin(i32 handle, pointer hwnd)
    {
    if (handle <= (i32)0 || handle >= (i32)64)
        {
        return;
        }
    gWAHwnd[handle] = hwnd;
    gWANext[handle] = new Array();
    }
void wa_element(i32 handle, i32 x, i32 y, i32 w, i32 h, i32 role, u8* name, u8* hint, u8* value, u8* roleDescription)
    {
    if (handle <= (i32)0 || handle >= (i32)64 || gWANext[handle] == (Array*)0)
        {
        return;
        }
    W32AccEl* e = new W32AccEl();
    e.x = x;
    e.y = y;
    e.w = w;
    e.h = h;
    e.role = wa_msaaRole(role);
    e.roleWords = role == (i32)7 && roleDescription != (u8*)0 ? wa_dup(roleDescription) : role == (i32)4 ? wa_dup((u8*)"heading") : (u8*)0;
    e.name = wa_dup(name);
    e.desc = wa_dup(hint);
    e.value = wa_dup(value);
    gWANext[handle].add(e);
    }
bool wa_elSame(W32AccEl* a, W32AccEl* b)
    {
    return a.x == b.x && a.y == b.y && a.w == b.w && a.h == b.h && a.role == b.role && wa_same(a.name, b.name) && wa_same(a.value, b.value)
           && wa_same(a.desc, b.desc) && wa_same(a.roleWords, b.roleWords);
    }
// the sync ends: the new elements replace the old, and a screen reader is told when they changed
void wa_end(i32 handle)
    {
    if (handle <= (i32)0 || handle >= (i32)64 || gWANext[handle] == (Array*)0)
        {
        return;
        }
    Array* was = gWAEls[handle];
    Array* now = gWANext[handle];
    bool same = was != (Array*)0 && was.count() == now.count();
    for (u32 i = (u32)0; same && i < now.count(); i = i + (u32)1)
        {
        same = wa_elSame((W32AccEl*)was.get(i), (W32AccEl*)now.get(i));
        }
    gWAEls[handle] = now;
    gWANext[handle] = (Array*)0;
    if (!same && wa_load() && gWANotify != (WANotifyFn*)0)
        {
        gWANotify((u32)$8004, gWAHwnd[handle], WA_OBJID_CLIENT, (i32)0); // EVENT_OBJECT_REORDER
        }
    }
// WM_GETOBJECT for the window's client object: an IAccessible of the window's own, once it has had a
// sync; 0 to let the window answer as it would (the standard object).
pointer wa_getObject(i32 handle, pointer hwnd, pointer wp, pointer lp)
    {
    if ((i32)(i64)lp == (i32)-25 && handle > (i32)0 && handle < (i32)64 && gWAEls[handle] != (Array*)0 && wa_load()
        && gWAReturnProv != (WAReturnProvFn*)0) // UiaRootObjectId: UI Automation's root, the window's fragment root
        {
        gWAHwnd[handle] = hwnd;
        pointer root = wa_fragment(handle, (i32)-1); // as IRawElementProviderSimple (interface 0)
        pointer ur = gWAReturnProv(hwnd, wp, lp, root);
        wa_uRelease(root);
        return ur;
        }
    if ((i32)(i64)lp != WA_OBJID_CLIENT || handle <= (i32)0 || handle >= (i32)64 || gWAEls[handle] == (Array*)0 || !wa_load())
        {
        return (pointer)0;
        }
    pointer std = (pointer)0;
    if (gWAStdObj(hwnd, WA_OBJID_CLIENT, (pointer)&gWAIidAccessible[0], &std) < (i32)0 || std == (pointer)0)
        {
        return (pointer)0;
        }
    i64* o = (i64*)malloc((u32)32);
    ((pointer*)o)[0] = (pointer)&gWAVtbl[0];
    o[1] = (i64)1;
    o[2] = (i64)handle;
    o[3] = (i64)std;
    pointer r = gWALresult((pointer)&gWAIidAccessible[0], wp, (pointer)o);
    wa_Release((pointer)o); // LresultFromObject holds its own reference
    return r;
    }
// A native control's window takes an item's words and role as annotations; hidden, it is annotated
// invisible.  The old annotations go first, so words taken away are gone.
void wa_control(pointer hwnd, bool hidden, i32 role, u8* label, u8* hint, u8* value, u8* roleDescription)
    {
    if (hwnd == (pointer)0 || !wa_load() || gWAPropSvc == (pointer)0)
        {
        return;
        }
    pointer ps = gWAPropSvc;
    WAClearPropsFn* clear = (WAClearPropsFn*)wa_slot(ps, (i32)9);
    clear(ps, hwnd, (u32)WA_OBJID_CLIENT, (u32)0, (pointer)&gWAProps[0], (i32)5);
    clear(ps, hwnd, (u32)WA_OBJID_CLIENT, (u32)0, (pointer)&gWAUiaHide[0], (i32)2);
    WAHwndPropStrFn* str = (WAHwndPropStrFn*)wa_slot(ps, (i32)7);
    WAHwndPropFn* prop = (WAHwndPropFn*)wa_slot(ps, (i32)6);
    if (hidden)
        {
        u8 v[24];
        wa_setI4((pointer)&v[0], (i32)$8000); // STATE_SYSTEM_INVISIBLE
        prop(ps, hwnd, (u32)WA_OBJID_CLIENT, (u32)0, (pointer)&gWAProps[64], (pointer)&v[0]);
        wa_setBool((pointer)&v[0], false); // and for UI Automation: neither a control nor content
        prop(ps, hwnd, (u32)WA_OBJID_CLIENT, (u32)0, (pointer)&gWAUiaHide[0], (pointer)&v[0]);
        prop(ps, hwnd, (u32)WA_OBJID_CLIENT, (u32)0, (pointer)&gWAUiaHide[16], (pointer)&v[0]);
        return;
        }
    u8* words[3];
    words[0] = label;
    words[1] = value;
    words[2] = hint;
    for (i32 k = (i32)0; k < (i32)3; k = k + (i32)1)
        {
        if (words[k] != (u8*)0)
            {
            u16* w = wa_wide(words[k]);
            str(ps, hwnd, (u32)WA_OBJID_CLIENT, (u32)0, (pointer)&gWAProps[k * (i32)16], (pointer)w);
            free((pointer)w);
            }
        }
    if (role != (i32)0)
        {
        u8 rv[24];
        pointer b = (pointer)0;
        if (role == (i32)7 && roleDescription != (u8*)0)
            {
            b = wa_bstr(roleDescription);
            wa_setPtr((pointer)&rv[0], (i32)WA_VT_BSTR, b);
            }
        else if (role == (i32)4)
            {
            b = wa_bstr((u8*)"heading");
            wa_setPtr((pointer)&rv[0], (i32)WA_VT_BSTR, b);
            }
        else
            {
            wa_setI4((pointer)&rv[0], wa_msaaRole(role));
            }
        prop(ps, hwnd, (u32)WA_OBJID_CLIENT, (u32)0, (pointer)&gWAProps[48], (pointer)&rv[0]);
        if (b != (pointer)0 && gWASysFree != (WASysFreeFn*)0)
            {
            gWASysFree(b);
            }
        }
    }
// Words read out now, through UI Automation's notification event.
void wa_announce(i32 handle, pointer hwnd, u8* text)
    {
    gWASaid = gWASaid + (i32)1;
    free((pointer)gWASaidText);
    gWASaidText = wa_dup(text);
    gWASaidHr = (i32)-1;
    if (text == (u8*)0 || hwnd == (pointer)0 || !wa_load() || gWARaiseNote == (WARaiseNoteFn*)0 || handle <= (i32)0 || handle >= (i32)64)
        {
        return;
        }
    gWAHwnd[handle] = hwnd;
    i64* p = (i64*)malloc((u32)24);
    ((pointer*)p)[0] = (pointer)&gWAProvVtbl[0];
    p[1] = (i64)1;
    p[2] = (i64)handle;
    pointer t = wa_bstr(text);
    pointer act = wa_bstr((u8*)"UXKit");
    gWASaidHr = gWARaiseNote((pointer)p, (i32)4, (i32)1, t, act); // NotificationKind_Other, ImportantMostRecent
    gWASysFree(t);
    gWASysFree(act);
    wa_pRelease((pointer)p);
    }
