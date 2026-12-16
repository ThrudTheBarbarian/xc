// test_appkit_native_state.xc — a native control's state reaches its AppKit peer however the order
// falls (run_appkit_native_state.sh, through ux_mac_run): a form from a resource file, loaded into a
// second window's content, with a pop-up the theme shows and the app fills after the load, a pop-up
// with its own items, and a search field whose placeholder is in the file; and a field given its
// placeholder after it was made.  Each is read back from AppKit.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPopUpButton.xc"
#import "UXSearchField.xc"
#import "UXRsc.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_popup_title(i32 handle, i32 node, u8* out, i32 cap);
i32 ux_ak_test_field_placeholder(i32 handle, i32 node, u8* out, i32 cap);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool same(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
class Owner : Object<UXDesignable>
    {
    bool setOutlet(u8* name, Object* value)
        {
        return false;
        }
    bool wireAction(u8* name, UXControl* control)
        {
        return false;
        }
    }
UXView* named(UXRscInstance* ni, u8* name)
    {
    for (u32 i = (u32)0; i < ni.objs.count(); i = i + (u32)1)
        {
        UXRscObject* o = (UXRscObject* ?)ni.objs.get(i);
        if (o.name != (u8*)0 && String.withCString(o.name).equals(String.withCString(name)))
            {
            return (UXView* ?)ni.views.get(i);
            }
        }
    return (UXView*)0;
    }
UXTextField* innerField(UXSearchField* sf)
    {
    UXTextField* r = (UXTextField*)0;
    for (u32 k = (u32)0; k < sf.subviews.count(); k = k + (u32)1)
        {
        UXTextField* tf = (UXTextField* ?)sf.subviews.get(k);
        if (tf != (UXTextField*)0)
            {
            r = tf;
            }
        }
    return r;
    }

void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    // a first window, so the form's goes in a second
    UXView* c1 = new UXView();
    UXWindow* w1 = new UXWindow();
    w1.open((u8*)"Main", UXGeom.make((i16)40, (i16)40, (i16)300, (i16)200), c1);
    app.addWindow(w1);
    UXTextField* later = new UXTextField();
    c1.addSubview(later, UXGeom.make((i16)20, (i16)20, (i16)220, (i16)24));
    w1.displayAll();
    app.displayIfNeeded();
    later.setPlaceholder((u8*)"Later");
    app.displayIfNeeded(); // one ordinary pass
    u8 buf[128];
    ux_ak_test_field_placeholder(w1.handle, (i32)later.index, &buf[(i32)0], (i32)128);
    Stdio.printf("  (field placeholder set after it was made: '%s')\n", &buf[(i32)0]);
    ck(same(&buf[(i32)0], (u8*)"Later"), "a field given its placeholder after it was made shows it");

    UXView* content = new UXView();
    UXWindow* w2 = new UXWindow();
    UXRscJson* c = new UXRscJson();
    ck(c.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"SettingsShell\", \"owner\": \"Owner\", \"width\": 400, \"height\": 300, \"views\": [\n"
                                    "  { \"id\": \"col\", \"class\": \"UXStack\", \"axis\": \"column\", \"top\": 20, \"left\": 16, \"views\": [\n"
                                    "    { \"id\": \"searchField\", \"class\": \"UXSearchField\", \"placeholder\": \"Search Settings\", \"width\": 240 },\n"
                                    "    { \"id\": \"panePicker\", \"class\": \"UXPopUpButton\", \"width\": 200, \"hidden\": true },\n"
                                    "    { \"id\": \"sortBy\", \"class\": \"UXPopUpButton\", \"width\": 200, \"items\": \"Date|Sender|Subject\", \"selected\": 1 } ] } ],\n"
                                    "  \"themes\": { \"phone\": { \"panePicker\": { \"hidden\": false } } } } ] }"),
                 String.withCString("settings.rsc.json")),
       "the settings form compiles");
    Data* b = UXRscWriter.write(c.doc);
    UXRscInstance* ni = UXRsc.loadDocAs(UXRscReader.read(b.bytes(), (i32)b.length()), (i32)0, (i32)UXR_V_PHONE, (i32)UXR_V_ORIENT_NONE,
                                        (UXDesignable*)new Owner(), content);
    UXPopUpButton* pick = (UXPopUpButton* ?)named(ni, (u8*)"panePicker");
    UXPopUpButton* sort = (UXPopUpButton* ?)named(ni, (u8*)"sortBy");
    UXSearchField* search = (UXSearchField* ?)named(ni, (u8*)"searchField");
    ck(pick != (UXPopUpButton*)0 && sort != (UXPopUpButton*)0 && search != (UXSearchField*)0, "the form has its pop-ups and search field");
    w2.open((u8*)"Settings", UXGeom.make((i16)380, (i16)40, (i16)400, (i16)300), content);
    app.addWindow(w2);
    w2.displayAll();
    pick.addItem((u8*)"General", (i32)0);
    pick.addItem((u8*)"Accounts", (i32)1);
    pick.addItem((u8*)"Rules", (i32)2);
    pick.selectByTag((i32)0);
    app.displayIfNeeded();
    ux_ak_test_popup_title(w2.handle, (i32)pick.index, &buf[(i32)0], (i32)128);
    Stdio.printf("  (pane picker: '%s', %d items)\n", &buf[(i32)0], pick.nativeItemCount());
    ck(same(&buf[(i32)0], (u8*)"General"), "a form's pop-up the app fills after the load shows its title");
    ck(pick.nativeItemCount() == (i32)3, "a form's pop-up drawn without choices starts empty");
    ux_ak_test_popup_title(w2.handle, (i32)sort.index, &buf[(i32)0], (i32)128);
    Stdio.printf("  (sort: '%s')\n", &buf[(i32)0]);
    ck(same(&buf[(i32)0], (u8*)"Sender"), "a form's pop-up with items and selected shows the selected one");
    UXTextField* inner = innerField(search);
    if (inner != (UXTextField*)0)
        {
        ux_ak_test_field_placeholder(w2.handle, (i32)inner.index, &buf[(i32)0], (i32)128);
        }
    Stdio.printf("  (search placeholder: '%s')\n", &buf[(i32)0]);
    ck(same(&buf[(i32)0], (u8*)"Search Settings"), "a form's search field shows the placeholder from the file");
    Stdio.printf(gFails == (i32)0 ? (u8*)"PASS native-state (AppKit)\n" : (u8*)"FAIL native-state (AppKit) (%d)\n", gFails);
    }
