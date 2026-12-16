// setters_redraw_body.xc — the checks run_setters_redraw.sh runs on each backend: a control's setter that
// changes what it shows marks the control for display.  Nothing reaches the screen otherwise: a window
// repaints, and syncs its native controls (an NSPopUpButton's items), only when a view marked itself
// (UXWindow.display), so a popup filled after it was first drawn stayed blank until the user picked
// from it.
//
// The table: each entry of SetterTable.run is one setter on one control, applied to controls already
// shown.  Before each, the window is drawn and its tree made clean; after it, the tree must be dirty.
// A new setter that changes what a control shows gets an entry here.
#import <Stdio.xc>
#import "Progress.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXPopUpButton.xc"
#import "UXComboBox.xc"
#import "UXSegmentedControl.xc"
#import "UXSlider.xc"
#import "UXStepper.xc"
#import "UXProgressBar.xc"
#import "UXDatePicker.xc"
#import "UXDate.xc"
#import "UXGroupBox.xc"
#import "UXBreadcrumb.xc"
#import "UXTabView.xc"
#import "UXGeometry.xc"

i32 gSetterFails = 0;
void setterCk(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gSetterFails = gSetterFails + (i32)1;
        }
    }

class SetterTable : Object
    {
    UXPopUpButton* pop;
    UXComboBox* combo;
    UXSegmentedControl* seg;
    UXSlider* slider;
    UXStepper* stepper;
    UXProgressBar* bar;
    UXDatePicker* date;
    UXTextField* field;
    UXLabel* label;
    UXButton* button;
    UXCheckbox* check;
    UXGroupBox* group;
    UXBreadcrumb* crumbs;
    UXTabView* tabs;
    UXView* tabA;
    UXView* tabB;

    // every control, shown in c
    void build(UXView* c)
        {
        pop = new UXPopUpButton();
        c.addSubview(pop, UXGeom.make((i16)10, (i16)10, (i16)140, (i16)24));
        combo = new UXComboBox();
        c.addSubview(combo, UXGeom.make((i16)160, (i16)10, (i16)140, (i16)24));
        seg = new UXSegmentedControl();
        c.addSubview(seg, UXGeom.make((i16)10, (i16)40, (i16)180, (i16)24));
        slider = new UXSlider();
        c.addSubview(slider, UXGeom.make((i16)200, (i16)40, (i16)100, (i16)24));
        stepper = new UXStepper();
        c.addSubview(stepper, UXGeom.make((i16)310, (i16)40, (i16)20, (i16)24));
        bar = new UXProgressBar();
        c.addSubview(bar, UXGeom.make((i16)10, (i16)70, (i16)180, (i16)12));
        date = new UXDatePicker();
        date.setDate(UXDate.make((i32)2026, (i32)12, (i32)16));
        c.addSubview(date, UXGeom.make((i16)200, (i16)70, (i16)130, (i16)24));
        field = new UXTextField();
        c.addSubview(field, UXGeom.make((i16)10, (i16)100, (i16)180, (i16)24));
        label = new UXLabel();
        c.addSubview(label, UXGeom.make((i16)200, (i16)100, (i16)130, (i16)20));
        button = new UXButton();
        c.addSubview(button, UXGeom.make((i16)10, (i16)130, (i16)100, (i16)24));
        check = new UXCheckbox();
        c.addSubview(check, UXGeom.make((i16)120, (i16)130, (i16)100, (i16)24));
        group = new UXGroupBox();
        c.addSubview(group, UXGeom.make((i16)10, (i16)160, (i16)160, (i16)50));
        crumbs = new UXBreadcrumb();
        c.addSubview(crumbs, UXGeom.make((i16)180, (i16)160, (i16)160, (i16)20));
        tabs = new UXTabView();
        tabA = new UXView();
        tabB = new UXView();
        tabs.addTab((u8*)"One", tabA);
        tabs.addTab((u8*)"Two", tabB);
        c.addSubview(tabs, UXGeom.make((i16)10, (i16)220, (i16)300, (i16)80));
        }

    // Apply setter k and say what it was; 0 past the last.
    u8* run(i32 k)
        {
        if (k == (i32)0)  { pop.addItem((u8*)"General", (i32)1); return (u8*)"UXPopUpButton.addItem"; }
        if (k == (i32)1)  { pop.addItem((u8*)"Accounts", (i32)2); pop.selectItem((i32)0); return (u8*)"UXPopUpButton.selectItem"; }
        if (k == (i32)2)  { pop.selectByTag((i32)2); return (u8*)"UXPopUpButton.selectByTag"; }
        if (k == (i32)3)  { pop.selectByTitle((u8*)"General"); return (u8*)"UXPopUpButton.selectByTitle"; }
        if (k == (i32)4)  { pop.removeAllItems(); return (u8*)"UXPopUpButton.removeAllItems"; }
        if (k == (i32)5)  { combo.addItem((u8*)"Inbox"); return (u8*)"UXComboBox.addItem"; }
        if (k == (i32)6)  { combo.selectItem((i32)0); return (u8*)"UXComboBox.selectItem"; }
        if (k == (i32)7)  { combo.setText((u8*)"Sent"); return (u8*)"UXComboBox.setText"; }
        if (k == (i32)8)  { combo.removeAllItems(); return (u8*)"UXComboBox.removeAllItems"; }
        if (k == (i32)9)  { seg.addSegment((u8*)"Day", (i32)1); return (u8*)"UXSegmentedControl.addSegment"; }
        if (k == (i32)10) { seg.addSegment((u8*)"Week", (i32)2); seg.selectSegment((i32)1); return (u8*)"UXSegmentedControl.selectSegment"; }
        if (k == (i32)11) { seg.setMultiSelect(true); return (u8*)"UXSegmentedControl.setMultiSelect"; }
        if (k == (i32)12) { slider.setRange((i32)0, (i32)200); return (u8*)"UXSlider.setRange"; }
        if (k == (i32)13) { slider.setValue((i32)150); return (u8*)"UXSlider.setValue"; }
        if (k == (i32)14) { slider.setKnobWidth((i16)12); return (u8*)"UXSlider.setKnobWidth"; }
        if (k == (i32)15) { stepper.setRange((i32)1, (i32)9); return (u8*)"UXStepper.setRange"; }
        if (k == (i32)16) { stepper.setValue((i32)5); return (u8*)"UXStepper.setValue"; }
        if (k == (i32)17) { Progress* p = new Progress(); p.setTotalUnitCount((i64)10); p.setCompletedUnitCount((i64)4); bar.setProgress(p); return (u8*)"UXProgressBar.setProgress"; }
        if (k == (i32)18) { date.setDate(UXDate.make((i32)2027, (i32)1, (i32)2)); return (u8*)"UXDatePicker.setDate"; }
        if (k == (i32)19) { field.setPlaceholder((u8*)"Search"); return (u8*)"UXTextField.setPlaceholder"; }
        if (k == (i32)20) { field.setText((u8*)"hello"); return (u8*)"UXTextField.setText"; }
        if (k == (i32)21) { field.setSecure(true); return (u8*)"UXTextField.setSecure"; }
        if (k == (i32)22) { label.setText((u8*)"Ready"); return (u8*)"UXLabel.setText"; }
        if (k == (i32)23) { button.setTitle((u8*)"Send"); return (u8*)"UXButton.setTitle"; }
        if (k == (i32)24) { check.setChecked(true); return (u8*)"UXCheckbox.setChecked"; }
        if (k == (i32)25) { group.setTitle((u8*)"Options"); return (u8*)"UXGroupBox.setTitle"; }
        if (k == (i32)26) { crumbs.addSegment((u8*)"Mail", (i32)1); return (u8*)"UXBreadcrumb.addSegment"; }
        if (k == (i32)27) { crumbs.setSeparator((u8*)">"); return (u8*)"UXBreadcrumb.setSeparator"; }
        if (k == (i32)28) { crumbs.clear(); return (u8*)"UXBreadcrumb.clear"; }
        if (k == (i32)29) { tabs.selectTab((i32)1); return (u8*)"UXTabView.selectTab"; }
        if (k == (i32)30) { pop.setEnabled(false); return (u8*)"UXView.setEnabled"; }
        return (u8*)0;
        }
    }

// Each setter in turn on controls already shown: the window drawn and clean before, dirty after.
void runSetterChecks(UXWindow* w, UXView* c)
    {
    SetterTable* t = new SetterTable();
    t.build(c);
    for (i32 k = (i32)0; ; k = k + (i32)1)
        {
        w.displayAll();
        w.tree.takeDirty();
        gNeedsDisplay = false;
        u8* what = t.run(k);
        if (what == (u8*)0)
            {
            break;
            }
        setterCk(w.tree.isDirty() && gNeedsDisplay, what);
        }
    // an app's tab choice shows at once: the strip follows it and only that tab's content shows
    setterCk(t.tabs.selectedIndex() == (i32)1 && t.tabA.isHidden() && !t.tabB.isHidden(), "UXTabView.selectTab shows the chosen tab's content");
    }
