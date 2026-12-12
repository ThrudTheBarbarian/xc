// test_durationfield_views.xc — UXDurationField: the count field and the unit popup laid out, the
// popup's names following the count ("1 day", "2 days"), the units offered, the range per unit, a
// count typed (in range at once, out of range held when editing ends), a unit chosen, the action
// firing on each change and not on setValue, what the value means (seconds, days, after() by the
// calendar), what it reads as, and a duration field in a JSON form.
//
// Views need a driver to live in a view tree: the AppKit driver in capture mode (no window shown) on
// macOS, the Win32 driver under Wine on win64.
#import <Stdio.xc>
#if OS_windows
#import "UXWin32Driver.xc"
#else
#import "UXAppKitDriver.xc"
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXDurationField.xc"
#import "UXRsc.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"
#if !OS_windows
void ux_ak_set_capture(i32 on);
#endif

i32 gFails;
void check(u8* what, bool ok)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool same(u8* a, u8* b)
    {
    return a != (u8*)0 && b != (u8*)0 && String.withCString(a).equals(String.withCString(b));
    }
i32 gFired;
void changed(UXControl* c)
    {
    gFired = gFired + (i32)1;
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

void main(void)
    {
    gFails = (i32)0;
#if OS_windows
    UXWin32Driver* drv = new UXWin32Driver();
#else
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* drv = new UXAppKitDriver();
#endif
    gDriver = drv;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    drv.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)drv);
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Duration", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)300), content);
    app.addWindow(win);

    Stdio.printf("-- the field and the popup\n");
    UXDurationField* d = new UXDurationField();
    d.setUnits(UX_DUR_UNIT_BIT(UX_DUR_DAYS) | UX_DUR_UNIT_BIT(UX_DUR_WEEKS) | UX_DUR_UNIT_BIT(UX_DUR_MONTHS));
    d.setValue((i32)6, (i32)UX_DUR_MONTHS);
    gFired = (i32)0;
    d.setAction(&changed);
    content.addSubview(d, UXGeom.make((i16)20, (i16)20, (i16)200, (i16)28));
    UXRect ff = d.field.frame();
    UXRect pf = d.popup.frame();
    check("the count field, 56 wide at the start", (i32)ff.x == (i32)0 && (i32)ff.w == (i32)56 && (i32)ff.h == (i32)28);
    check("the popup after it, the rest of the width", (i32)pf.x == (i32)62 && (i32)pf.w == (i32)138);
    check("the field shows the count", same(d.field.text(), (u8*)"6"));
    check("the popup offers the three units, plural for 6", d.popup.count() == (i32)3 && same(d.popup.titleAt((i32)0), (u8*)"days")
          && same(d.popup.titleAt((i32)2), (u8*)"months"));
    check("...with months selected", d.popup.selectedTag() == (i32)UX_DUR_MONTHS);
    check("it reads as \"6 months\"", same(d.description(), (u8*)"6 months") && same(d.accValue, (u8*)"6 months"));
    check("setValue does not fire the action", gFired == (i32)0);

    Stdio.printf("-- the names follow the count\n");
    d.setValue((i32)1, (i32)UX_DUR_MONTHS);
    check("1: singular names", same(d.popup.titleAt((i32)0), (u8*)"day") && same(d.popup.titleAt((i32)2), (u8*)"month")
          && same(d.description(), (u8*)"1 month"));

    Stdio.printf("-- a count typed\n");
    d.field.setText((u8*)"30");
    d.countTyped(d.field);
    check("in range: it takes effect at once and fires", d.countValue() == (i32)30 && gFired == (i32)1 && same(d.popup.titleAt((i32)0), (u8*)"days"));
    d.setRange((i32)UX_DUR_MONTHS, (i32)1, (i32)24);
    check("a narrower range for months holds the count to it", d.countValue() == (i32)24);
    d.field.setText((u8*)"240");
    d.countTyped(d.field);
    check("out of range while typing: nothing yet", d.countValue() == (i32)24 && gFired == (i32)1);
    d.countDone(d.field);
    check("...at the end of editing it is held to 24, the field showing it", d.countValue() == (i32)24 && same(d.field.text(), (u8*)"24"));
    d.field.setText((u8*)"");
    d.countDone(d.field);
    check("an empty field puts the count back", d.countValue() == (i32)24 && same(d.field.text(), (u8*)"24"));

    Stdio.printf("-- a unit chosen\n");
    gFired = (i32)0;
    d.popup.selectByTag((i32)UX_DUR_DAYS);
    d.unitChosen((UXControl*)d.popup);
    check("days: the unit changes and the action fires", d.unitValue() == (i32)UX_DUR_DAYS && d.countValue() == (i32)24 && gFired == (i32)1);
    check("reads as \"24 days\"", same(d.description(), (u8*)"24 days"));

    Stdio.printf("-- the units offered\n");
    d.setUnits(UX_DUR_UNIT_BIT(UX_DUR_HOURS) | UX_DUR_UNIT_BIT(UX_DUR_WEEKS));
    check("days no longer offered: the first offered unit, hours", d.unitValue() == (i32)UX_DUR_HOURS && d.popup.count() == (i32)2);
    check("a units list from names", UXDurationField.unitsFromList((u8*)"Days|months|nonsense") == (UX_DUR_UNIT_BIT(UX_DUR_DAYS) | UX_DUR_UNIT_BIT(UX_DUR_MONTHS)));

    Stdio.printf("-- what it means\n");
    d.setValue((i32)2, (i32)UX_DUR_WEEKS);
    check("2 weeks: 1209600 seconds, 14 days, not a calendar unit", d.seconds() == (i64)1209600 && d.days() == (i64)14 && !d.isCalendar());
    d.setValue((i32)6, (i32)UX_DUR_MONTHS);
    check("6 months: a calendar unit, 180 days as a length", d.isCalendar() && d.days() == (i64)180);
    d.setValue((i32)1, (i32)UX_DUR_MONTHS);
    UXDate* jan31 = UXDate.makeTime((i32)2027, (i32)1, (i32)31, (i32)9, (i32)0, (i32)0);
    UXDate* feb = d.after(jan31);
    check("1 month after 31 January 2027 is 28 February, by the calendar", feb.year == (i32)2027 && feb.month == (i32)2 && feb.day == (i32)28 && feb.hour == (i32)9);
    d.setValue((i32)30, (i32)UX_DUR_DAYS);
    UXDate* later = d.after(jan31);
    check("30 days after it is 2 March", later.month == (i32)3 && later.day == (i32)2);

    Stdio.printf("-- in a JSON form\n");
    UXRscJson* c = new UXRscJson();
    check("the form compiles", c.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Legacy\", \"owner\": \"Owner\", \"width\": 400, \"height\": 200, \"views\": [\n"
        "  { \"id\": \"wait\", \"class\": \"UXDurationField\", \"units\": \"days|months\", \"value\": 6, \"unit\": \"months\", \"min\": 1, \"max\": 36, \"top\": 20, \"left\": 20, \"width\": 200, \"height\": 28 } ] } ] }"),
                 String.withCString("legacy.rsc.json")));
    Data* b = UXRscWriter.write(c.doc);
    UXView* content2 = new UXView();
    UXWindow* win2 = new UXWindow();
    win2.open((u8*)"Legacy", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)200), content2);
    app.addWindow(win2);
    UXRscInstance* ni = UXRsc.loadDocAs(UXRscReader.read(b.bytes(), (i32)b.length()), (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE,
                                        (UXDesignable*)new Owner(), content2);
    UXDurationField* fd = (UXDurationField* ?)(Object*)named(ni, (u8*)"wait");
    check("the form's field is a UXDurationField", fd != (UXDurationField*)0);
    if (fd != (UXDurationField*)0)
        {
        check("6 months, of days and months", fd.countValue() == (i32)6 && fd.unitValue() == (i32)UX_DUR_MONTHS
              && fd.offeredUnits() == (UX_DUR_UNIT_BIT(UX_DUR_DAYS) | UX_DUR_UNIT_BIT(UX_DUR_MONTHS)));
        check("its range, 1 to 36", fd.minimumFor((i32)UX_DUR_DAYS) == (i32)1 && fd.maximumFor((i32)UX_DUR_MONTHS) == (i32)36);
        check("its popup shows the two units", fd.popup.count() == (i32)2 && fd.popup.selectedTag() == (i32)UX_DUR_MONTHS);
        }

    Stdio.printf(gFails == (i32)0 ? "PASS: UXDurationField\n" : "FAIL: %d check(s)\n", gFails);
    }
