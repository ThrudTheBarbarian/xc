// test_win32_accessibility.xc — UXView's accessibility on Windows, read back the way a screen reader
// reads it, through Active Accessibility (run_win32_accessibility.sh): a native button's own object
// answers with its label and hint; the window's client object has the drawn heading (a "heading" role
// string), a custom-role badge and a token field's chips as elements at their frames, and hit-tests to
// them; a decorative view and a hidden native control are left out; a field named by a label reads with
// the label's words; an alert is announced when it appears and when its words change (once), and
// UXAccessibility.announce reads words out (through UI Automation's notification event).  Under Wine,
// whose controls do not read Dynamic Annotation, the native controls' annotations are skipped.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXTokenField.xc"
#import "UXBanner.xc"
typedef i32 AOFWFn(pointer hwnd, i32 idObject, pointer riid, pointer* out);
i32 ScreenToClient(pointer hwnd, pointer pt);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool has(u8* s, u8* sub)
    {
    for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
        {
        i32 j = (i32)0;
        while (sub[j] != (u8)0 && s[i + j] == sub[j])
            {
            j = j + (i32)1;
            }
        if (sub[j] == (u8)0)
            {
            return true;
            }
        }
    return false;
    }
class States : Object<UXTokenFieldDelegate>
    {
    i32 styleForToken(UXTokenField* f, u8* value)
        {
        return has(value, (u8*)"dave") ? (i32)UX_TOKEN_OPEN_LOCK | (i32)UX_TOKEN_PROVISIONAL : (i32)UX_TOKEN_SECURE;
        }
    }
States* gStates = (States*)0; // the field's delegate is weak: kept alive here
class Plain : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)240, (i32)240, (i32)240);
        }
    }
// ---- reading back, as a screen reader does -----------------------------------------------------
AOFWFn* gAOFW;
pointer objectOf(pointer hwnd)
    {
    if (gAOFW == (AOFWFn*)0)
        {
        gAOFW = (AOFWFn*)GetProcAddress(LoadLibraryA("oleacc.dll"), (u8*)"AccessibleObjectFromWindow");
        }
    pointer acc = (pointer)0;
    gAOFW(hwnd, (i32)-4, (pointer)&gWAIidAccessible[0], &acc); // OBJID_CLIENT
    return acc;
    }
// a BSTR (ASCII words, in the tests) appended to out
void bstrInto(pointer b, u8* out, i32* k)
    {
    u16* w = (u16*)b;
    for (i32 i = (i32)0; w != (u16*)0 && w[i] != (u16)0 && i < (i32)200; i = i + (i32)1)
        {
        out[k[0]] = w[i] < (u16)128 ? (u8)w[i] : (u8)63;
        k[0] = k[0] + (i32)1;
        }
    out[k[0]] = (u8)0;
    if (b != (pointer)0)
        {
        gWASysFree(b);
        }
    }
void textInto(u8* s, u8* out, i32* k)
    {
    for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
        {
        out[k[0]] = s[i];
        k[0] = k[0] + (i32)1;
        }
    out[k[0]] = (u8)0;
    }
void numInto(i32 n, u8* out, i32* k)
    {
    u8 buf[16];
    i32 m = (i32)0;
    bool neg = n < (i32)0;
    if (neg)
        {
        n = (i32)0 - n;
        }
    buf[0] = (u8)48;
    if (n == (i32)0)
        {
        m = (i32)1;
        }
    while (n > (i32)0)
        {
        buf[m] = (u8)((i32)48 + n % (i32)10);
        n = n / (i32)10;
        m = m + (i32)1;
        }
    if (neg)
        {
        textInto((u8*)"-", out, k);
        }
    while (m > (i32)0)
        {
        m = m - (i32)1;
        out[k[0]] = buf[m];
        k[0] = k[0] + (i32)1;
        }
    out[k[0]] = (u8)0;
    }
// "role|name|description|x,y,w,h" for child id of acc (0: the object itself), x and y in the window's
// client coordinates
void describe(pointer acc, pointer hwnd, i32 id, u8* out)
    {
    i32 k = (i32)0;
    out[0] = (u8)0;
    u8 v[24];
    wa_setI4((pointer)&v[0], id);
    u8 r[24];
    wa_setEmpty((pointer)&r[0]);
    WAFnPP* role = (WAFnPP*)wa_slot(acc, (i32)13);
    role(acc, (pointer)&v[0], (pointer)&r[0]);
    if (wa_vt((pointer)&r[0]) == (i32)WA_VT_BSTR)
        {
        bstrInto(*(pointer*)&r[8], out, &k);
        }
    else
        {
        numInto(wa_childOf((pointer)&r[0]), out, &k);
        }
    textInto((u8*)"|", out, &k);
    pointer b = (pointer)0;
    WAFnPP* name = (WAFnPP*)wa_slot(acc, (i32)10);
    name(acc, (pointer)&v[0], (pointer)&b);
    bstrInto(b, out, &k);
    textInto((u8*)"|", out, &k);
    b = (pointer)0;
    WAFnPP* desc = (WAFnPP*)wa_slot(acc, (i32)12);
    desc(acc, (pointer)&v[0], (pointer)&b);
    bstrInto(b, out, &k);
    textInto((u8*)"|", out, &k);
    i32 x = (i32)0;
    i32 y = (i32)0;
    i32 w = (i32)0;
    i32 h = (i32)0;
    WAFnPPPPP* loc = (WAFnPPPPP*)wa_slot(acc, (i32)22);
    loc(acc, (pointer)&x, (pointer)&y, (pointer)&w, (pointer)&h, (pointer)&v[0]);
    POINT p;
    p.x = x;
    p.y = y;
    ScreenToClient(hwnd, (pointer)&p);
    numInto(p.x, out, &k);
    textInto((u8*)",", out, &k);
    numInto(p.y, out, &k);
    textInto((u8*)",", out, &k);
    numInto(w, out, &k);
    textInto((u8*)",", out, &k);
    numInto(h, out, &k);
    }
i32 childCount(pointer acc)
    {
    i32 n = (i32)0;
    WAFnP* f = (WAFnP*)wa_slot(acc, (i32)8);
    f(acc, (pointer)&n);
    return n;
    }
// the child id of the window's client object whose description contains words, or -1
i32 element(pointer hwnd, u8* words, u8* out)
    {
    pointer acc = objectOf(hwnd);
    i32 n = childCount(acc);
    for (i32 id = (i32)1; id <= n; id = id + (i32)1)
        {
        describe(acc, hwnd, id, out);
        if (has(out, words))
            {
            wa_release(acc);
            return id;
            }
        }
    wa_release(acc);
    out[0] = (u8)0;
    return (i32)-1;
    }
// ---- and through UI Automation, as Narrator reads it (its MSAA proxy over the client object) ------
u8 gClsidUia[16] = {0xa4, 0xdb, 0x48, 0xff, 0xef, 0x60, 0x01, 0x42, 0xaa, 0x87, 0x54, 0x10, 0x3e, 0xef, 0x59, 0x4e};
u8 gIidUia[16] = {0x7d, 0xe5, 0xcb, 0x30, 0xd0, 0xd9, 0x2a, 0x45, 0xab, 0x13, 0x7a, 0xc5, 0xac, 0x48, 0x25, 0xee};
// every descendant of the window in UI Automation's tree, as "type|name" lines appended to out (cap)
void uiaTree(pointer hwnd, u8* out, i32 cap)
    {
    i32 k = (i32)0;
    out[0] = (u8)0;
    pointer uia = (pointer)0;
    if (!wa_load() || gWACoCreate((pointer)&gClsidUia[0], (pointer)0, (u32)1, (pointer)&gIidUia[0], &uia) < (i32)0 || uia == (pointer)0)
        {
        return;
        }
    pointer el = (pointer)0;
    pointer cond = (pointer)0;
    pointer arr = (pointer)0;
    WAFnPP* fromHandle = (WAFnPP*)wa_slot(uia, (i32)6);
    WAFnP* trueCond = (WAFnP*)wa_slot(uia, (i32)21);
    if (fromHandle(uia, hwnd, (pointer)&el) == (i32)0 && el != (pointer)0 && trueCond(uia, (pointer)&cond) == (i32)0)
        {
        WAFnIPP* findAll = (WAFnIPP*)wa_slot(el, (i32)6);
        if (findAll(el, (i32)4, cond, (pointer)&arr) == (i32)0 && arr != (pointer)0) // TreeScope_Descendants
            {
            i32 n = (i32)0;
            WAFnP* len = (WAFnP*)wa_slot(arr, (i32)3);
            len(arr, (pointer)&n);
            WAFnIP* get = (WAFnIP*)wa_slot(arr, (i32)4);
            for (i32 i = (i32)0; i < n && k < cap - (i32)300; i = i + (i32)1)
                {
                pointer e = (pointer)0;
                if (get(arr, i, (pointer)&e) != (i32)0 || e == (pointer)0)
                    {
                    continue;
                    }
                pointer b = (pointer)0;
                WAFnP* ltype = (WAFnP*)wa_slot(e, (i32)22);
                ltype(e, (pointer)&b);
                bstrInto(b, out, &k);
                textInto((u8*)"|", out, &k);
                b = (pointer)0;
                WAFnP* nm = (WAFnP*)wa_slot(e, (i32)23);
                nm(e, (pointer)&b);
                bstrInto(b, out, &k);
                textInto((u8*)"\n", out, &k);
                wa_release(e);
                }
            wa_release(arr);
            }
        }
    wa_release(cond);
    wa_release(el);
    wa_release(uia);
    }
// UI Automation's clients run outside the window's thread (Narrator is another process; a client on
// the UI thread itself is not supported): the walk runs on a thread of its own while this one pumps the
// messages UI Automation sends the window.
typedef pointer CreateThreadFn(pointer attrs, u64 stack, pointer fn, pointer arg, u32 flags, pointer id);
u8 gTree[4096];
pointer gTreeHwnd;
i32 gTreeDone;
u32 treeThread(pointer arg)
    {
    CoInitializeEx((pointer)0, (u32)0); // COINIT_MULTITHREADED
    uiaTree(gTreeHwnd, &gTree[0], (i32)4096);
    gTreeDone = (i32)1;
    return (u32)0;
    }
void uiaTreeOffThread(pointer hwnd)
    {
    gTreeHwnd = hwnd;
    gTreeDone = (i32)0;
    gTree[0] = (u8)0;
    CreateThreadFn* ct = (CreateThreadFn*)GetProcAddress(LoadLibraryA("kernel32.dll"), (u8*)"CreateThread");
    ct((pointer)0, (u64)0, (pointer)&treeThread, (pointer)0, (u32)0, (pointer)0);
    MSG m;
    for (i32 t = (i32)0; t < (i32)4000 && gTreeDone == (i32)0; t = t + (i32)1)
        {
        while (PeekMessageA((pointer)&m, (pointer)0, (u32)0, (u32)0, (u32)1) != (i32)0)
            {
            TranslateMessage((pointer)&m);
            DispatchMessageA((pointer)&m);
            }
        Sleep((u32)5);
        }
    }
pointer ctrlOf(i32 handle, i32 node)
    {
    W32Tree* t = (W32Tree*)gW32TreeOf[handle];
    return t != (W32Tree*)0 && node >= (i32)0 && node < t.count ? t.nodes[node].ctrl : (pointer)0;
    }
i32 stateOf(pointer hwnd)
    {
    pointer acc = objectOf(hwnd);
    u8 v[24];
    wa_setI4((pointer)&v[0], (i32)0);
    u8 r[24];
    wa_setEmpty((pointer)&r[0]);
    WAFnPP* f = (WAFnPP*)wa_slot(acc, (i32)14);
    f(acc, (pointer)&v[0], (pointer)&r[0]);
    wa_release(acc);
    return wa_childOf((pointer)&r[0]);
    }

void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Compose", UXGeom.make((i16)40, (i16)40, (i16)600, (i16)300), content);
    app.addWindow(win);
    Plain* heading = new Plain();
    content.addSubview(heading, UXGeom.make((i16)10, (i16)10, (i16)300, (i16)24));
    heading.setAccessibilityRole((i32)UX_ROLE_HEADING);
    heading.setAccessibilityLabel((u8*)"New message");
    UXBanner* warn = new UXBanner();
    warn.setText((u8*)"Dave will receive this unencrypted.");
    content.addSubview(warn, UXGeom.make((i16)10, (i16)40, (i16)580, (i16)40));
    warn.setHidden(true);
    UXTokenField* to = new UXTokenField();
    content.addSubview(to, UXGeom.make((i16)10, (i16)90, (i16)580, (i16)30));
    gStates = new States();
    to.setDelegate(gStates);
    Plain* rule = new Plain();
    content.addSubview(rule, UXGeom.make((i16)10, (i16)130, (i16)580, (i16)2));
    rule.setAccessibilityLabel((u8*)"a decorative rule");
    rule.setAccessibilityHidden(true);
    UXLabel* subjLabel = new UXLabel();
    subjLabel.setTitle((u8*)"Subject");
    content.addSubview(subjLabel, UXGeom.make((i16)10, (i16)140, (i16)60, (i16)22));
    UXTextField* subject = new UXTextField();
    content.addSubview(subject, UXGeom.make((i16)80, (i16)140, (i16)300, (i16)22));
    subjLabel.labelFor(subject);
    Plain* badge = new Plain();
    content.addSubview(badge, UXGeom.make((i16)10, (i16)180, (i16)120, (i16)24));
    badge.setAccessibilityRole((i32)UX_ROLE_CUSTOM);
    badge.setAccessibilityRoleDescription((u8*)"security badge");
    badge.setAccessibilityLabel((u8*)"Signed by Alice");
    UXButton* hiddenButton = new UXButton();
    hiddenButton.setTitle((u8*)"Debug");
    content.addSubview(hiddenButton, UXGeom.make((i16)300, (i16)260, (i16)90, (i16)28));
    hiddenButton.setAccessibilityHidden(true);
    UXButton* send = new UXButton();
    send.setTitle((u8*)"Send");
    content.addSubview(send, UXGeom.make((i16)500, (i16)260, (i16)90, (i16)28));
    send.setAccessibilityLabel((u8*)"Send message");
    send.setAccessibilityHint((u8*)"Sends it to everyone on the To line");
    win.tree.finalise();
    to.addToken((u8*)"bob@example.net");
    to.addToken((u8*)"dave@example.com");
    to.setAccessibilityLabel((u8*)"To");
    win.displayAll();
    i32 h = win.handle;
    pointer hwnd = gW32Hwnds[h];
    u8 out[256];
    i32 said0 = gWASaid;
    // Dynamic Annotation (a native control's words): Wine makes an AccPropServices but its controls'
    // objects do not read the annotations, so those checks are Windows'
    pointer ntw = GetModuleHandleA((pointer)"ntdll.dll");
    bool annotates = !(ntw != (pointer)0 && GetProcAddress(ntw, (u8*)"wine_get_version") != (pointer)0);
    if (!annotates)
        {
        Stdio.printf("  skip a native control's annotations (Wine does not read them)\n");
        }

    pointer sendHwnd = ctrlOf(h, (i32)send.index);
    pointer sacc = sendHwnd != (pointer)0 ? objectOf(sendHwnd) : (pointer)0;
    if (sacc != (pointer)0)
        {
        describe(sacc, sendHwnd, (i32)0, &out[0]);
        wa_release(sacc);
        }
    Stdio.printf("  (send: %s)\n", &out[0]);
    ck(!annotates || sacc != (pointer)0 && has(&out[0], (u8*)"|Send message|Sends it to everyone"), "a native button's own object answers with its label and hint");
    pointer hb = ctrlOf(h, (i32)hiddenButton.index);
    Stdio.printf("  (hidden button state %x)\n", hb != (pointer)0 ? stateOf(hb) : (i32)-1);
    ck(!annotates || hb != (pointer)0 && (stateOf(hb) & (i32)$8000) != (i32)0, "a native control hidden from accessibility is invisible to it");
    pointer ca = objectOf(hwnd);
    i32 n = childCount(ca);
    Stdio.printf("  (the client object has %d children)\n", n);
    for (i32 id = (i32)1; id <= n; id = id + (i32)1)
        {
        describe(ca, hwnd, id, &out[0]);
        Stdio.printf("    %d: %s\n", id, &out[0]);
        }
    wa_release(ca);
    i32 hi = element(hwnd, (u8*)"New message", &out[0]);
    ck(hi >= (i32)0 && has(&out[0], (u8*)"heading|New message|") && has(&out[0], (u8*)"|10,10,300,24"), "a drawn heading is an element, a heading, at its frame");
    ck(element(hwnd, (u8*)"Signed by Alice", &out[0]) >= (i32)0 && has(&out[0], (u8*)"security badge|"), "a custom role reads as its own words");
    i32 di = element(hwnd, (u8*)"dave", &out[0]);
    ck(di >= (i32)0 && has(&out[0], (u8*)"will receive this unencrypted"), "a token is an element read with its security state");
    ck(element(hwnd, (u8*)"decorative", &out[0]) < (i32)0, "a view hidden from accessibility is left out");
    pointer subjHwnd = ctrlOf(h, (i32)subject.index);
    if (subjHwnd != (pointer)0)
        {
        pointer fa = objectOf(subjHwnd);
        describe(fa, subjHwnd, (i32)0, &out[0]);
        wa_release(fa);
        }
    Stdio.printf("  (subject: %s)\n", &out[0]);
    ck(!annotates || subjHwnd != (pointer)0 && has(&out[0], (u8*)"|Subject|"), "a field named by a label reads with the label's words");
    // a point on the heading hits it
    pointer ha = objectOf(hwnd);
    POINT hp;
    hp.x = (i32)20;
    hp.y = (i32)20;
    ClientToScreen(hwnd, (pointer)&hp);
    u8 hv[24];
    wa_setEmpty((pointer)&hv[0]);
    WAFnIIP* hit = (WAFnIIP*)wa_slot(ha, (i32)24);
    hit(ha, hp.x, hp.y, (pointer)&hv[0]);
    wa_release(ha);
    ck(wa_vt((pointer)&hv[0]) == (i32)WA_VT_I4 && wa_childOf((pointer)&hv[0]) == hi, "a point on the heading hit-tests to it");
    ck(element(hwnd, (u8*)"Dave will receive", &out[0]) < (i32)0, "a hidden alert is not there");
    if (annotates) // UI Automation's tree (Windows; Wine's proxy does not walk a client object's elements)
        {
        uiaTreeOffThread(hwnd);
        u8* tree = &gTree[0];
        Stdio.printf("  (UI Automation's tree%s:\n%s  )\n", gTreeDone != (i32)0 ? (u8*)"" : (u8*)" (timed out)", tree);
        ck(has(tree, (u8*)"heading|New message"), "UI Automation reads the drawn heading as a heading");
        ck(has(tree, (u8*)"security badge|Signed by Alice"), "...the badge as its custom role");
        ck(has(tree, (u8*)"|dave@example.com, will receive this unencrypted"), "...the token with its security state");
        ck(has(tree, (u8*)"|Send message"), "...and the native button by its label");
        ck(!has(tree, (u8*)"|Debug"), "...and leaves out the native control hidden from accessibility");
        }

    warn.setHidden(false);
    win.displayAll();
    ck(element(hwnd, (u8*)"Dave will receive", &out[0]) >= (i32)0, "the shown alert is an element");
    i32 said1 = gWASaid;
    Stdio.printf("  (said %d: %s, answered %x)\n", said1 - said0, gWASaidText != (u8*)0 ? gWASaidText : (u8*)"-", gWASaidHr);
    ck(said1 == said0 + (i32)1 && gWASaidText != (u8*)0 && has(gWASaidText, (u8*)"Dave will receive this unencrypted"), "the alert is read out when it appears");
    win.displayAll();
    ck(gWASaid == said1, "...once, not on every pass");
    warn.setText((u8*)"Dave and Erin will receive this unencrypted.");
    win.displayAll();
    ck(gWASaid == said1 + (i32)1 && has(gWASaidText, (u8*)"Dave and Erin"), "...and again when its words change");
    UXAccessibility.announce((u8*)"Message sent");
    ck(gWASaid == said1 + (i32)2 && has(gWASaidText, (u8*)"Message sent"), "UXAccessibility.announce reads words out");
    pointer nt = GetModuleHandleA((pointer)"ntdll.dll");
    bool wine = nt != (pointer)0 && GetProcAddress(nt, (u8*)"wine_get_version") != (pointer)0;
    if (!wine)
        {
        ck(gWASaidHr == (i32)0, "...through UI Automation's notification event, which takes it");
        }
    Stdio.printf(gFails == (i32)0 ? "PASS: accessibility (Win32)\n" : "FAIL: %d check(s)\n", gFails);
    }
