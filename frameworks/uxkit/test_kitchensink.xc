// test_kitchensink.xc — the whole form on GEM (field + custom controls together).
//
// The GEM twin of test_win32_kitchensink: menu-less but composing an editable field with
// custom-drawn controls (checkbox, radio group) that once crashed libGEM's objc_edit on field
// focus (COMPILER-THREAD #7, now fixed — Xtg suppresses the AES's internal edit-redraw and paints
// through its own cycle).  Driven through the GEM responder chain.
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXGemDriver.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXBoot.xc"

class Form : Object<UXApplicationDelegate>
    {
    UXWindow* win;
    UXTextField* name;
    UXCheckbox* subscribe;
    UXRadioGroup* via;
    UXRadioButton* sms;
    i32 submitted;

    void onSubmit(UXControl* c)
        {
        submitted = submitted + (i32)1;
        u8* v = via.selected() == sms ? (u8*)"SMS" : (u8*)"?";
        Stdio.printf("submit: name=%s subscribe=%d via=%s\n",
                     name.text(), subscribe.isChecked() ? (i32)1 : (i32)0, v);
        }
    void click(UXView* vw)
        {
        UXRect r = vw.absoluteFrame();
        UXEvent* e = new UXEvent();
        e.kind = (u8)UXEventMouseDown;
        e.x = (i32)(r.x + r.w / (i32)2);
        e.y = (i32)(r.y + r.h / (i32)2);
        win.dispatchMouse(e);
        }
    void type(u16 k)
        {
        UXEvent* e = new UXEvent();
        e.kind = (u8)UXEventKeyDown;
        e.key = k;
        win.dispatchKey(e);
        }

    i32 applicationDidStart(UXApplication* a)
        {
        UXView* content = new UXView();
        UXLabel* label = new UXLabel();
        label.setText("Name:");
        name = new UXTextField();
        subscribe = new UXCheckbox();
        subscribe.setTitle("Subscribe");
        via = new UXRadioGroup();
        UXRadioButton* email = new UXRadioButton();
        email.setTitle("Email");
        sms = new UXRadioButton();
        sms.setTitle("SMS");
        UXButton* submit = new UXButton();
        submit.setTitle("Submit");
        submit.setAction(&self.onSubmit);

        win = new UXWindow();
        a.addWindow(win);
        win.open("Sign up", UXGeom.make((i32)4, (i32)4, (i32)260, (i32)220), content);
        content.addSubview(label, UXGeom.make((i32)10, (i32)12, (i32)44, (i32)16));
        content.addSubview(name, UXGeom.make((i32)56, (i32)10, (i32)150, (i32)20));
        content.addSubview(subscribe, UXGeom.make((i32)10, (i32)40, (i32)140, (i32)16));
        content.addSubview(email, UXGeom.make((i32)10, (i32)64, (i32)90, (i32)16));
        content.addSubview(sms, UXGeom.make((i32)10, (i32)84, (i32)90, (i32)16));
        content.addSubview(submit, UXGeom.make((i32)10, (i32)110, (i32)64, (i32)20));
        via.add(email);
        via.add(sms);
        win.tree.finalise();
        win.displayAll();

        self.click(name);
        self.type((u16)65);
        self.type((u16)108);   // focus, "Al"
        self.click(subscribe); // tick
        self.click(sms);       // pick SMS
        self.click(submit);    // submit

        u8* n = name.text();
        bool ok = submitted == (i32)1 && n[0] == (u8)65 && n[1] == (u8)108 && n[2] == (u8)0 && subscribe.isChecked() && via.selected() == sms;
        Stdio.printf(ok ? "PASS: a whole form composes and drives on GEM\n" : "FAIL\n");
        a.stop();
        return (i32)0;
        }
    } void main(void)
    {
    if (!UXBoot.ensureWindowServer())
        {
        Stdio.printf("no gemd\n");
        return;
        }
    gDriver = new UXGemDriver();
    UXApplication* app = new UXApplication();
    app.setDelegate(new Form());
    app.run();
    }
