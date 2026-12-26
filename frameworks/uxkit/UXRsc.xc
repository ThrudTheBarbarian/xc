// UXRsc.xc — load a form from a .rsc document as UXKit views, on every backend.
//
// The document is the one Rocks edits (UXRscModel): classic GEM trees, one per layout theme of a
// form, and the rsc chunk after them (docs/UXNB-V2.md): logical ids, class overrides, top-level
// objects and the outlet/action connections, each scoped to the themes it binds in.  Loading a
// form picks the theme for this device (the driver's form factor and orientation, down the
// fallback chain), builds that tree as real UXKit controls, makes the top-level objects, binds
// the connections in scope through the logical ids, and sends awakeFromRsc.
//
// The type -> control mapping here is the designer's too: Rocks' canvas builds its forms through
// UXRsc.viewFor, so what the designer shows is what an app loads.
//
// (UXRscGem is the older GEM-only loader, binding views onto libGEM's own OBJECT array.)
#import "Array.xc"
#import "UXView.xc"
#import "UXViewTree.xc"
#import "UXControl.xc"
#import "UXGroupBox.xc"
#import "UXPopUpButton.xc"
#import "UXSlider.xc"
#import "UXStepper.xc"
#import "UXProgressBar.xc"
#import "UXStatusLine.xc"
#import "UXFormatBar.xc"
#import "UXDurationField.xc"
#import "UXSegmentedControl.xc"
#import "UXComboBox.xc"
#import "UXTextView.xc"
#import "UXDatePicker.xc"
#import "UXTimePicker.xc"
#import "UXRuleEditor.xc"
#import "UXDiagramView.xc"
#import "UXBreadcrumb.xc"
#import "UXTableView.xc"
#import "UXScrollView.xc"
#import "UXSplitView.xc"
#import "UXTabView.xc"
#import "UXNavigationView.xc"
#import "UXMenu.xc"
#import "UXOutlineView.xc"
#import "UXCollectionView.xc"
#import "UXGeometry.xc"
#import "UXDesignable.xc"
#import "UXViewDriver.xc"
#import "UXRscModel.xc"
#import "UXRscRead.xc"
#import "UXRscV2.xc"
#import "UXRscLayout.xc"
#import "UXLayoutViews.xc"
#import "UXQRView.xc"
#import "UXBanner.xc"
#import "UXTokenField.xc"
#import "UXSearchField.xc"
#import "UXDisclosure.xc"
#import "UXMetrics.xc"
#import "UXTextLayout.xc"
#import "JSON.xc"
#import "UXStrings.xc"

// An rsc file instantiates app objects BY CLASS NAME: custom view subclasses (for a named G_USERDEF) and
// non-view top-level objects (controllers, formatters).  Each MODULE that owns designable classes
// contributes a compiler-generated factory `xgRscNew(name) -> Object*` — a switch over ITS classes,
// returning null for a name it doesn't own — and REGISTERS it here.  The loader tries each registered
// factory in turn (per-module arm), so designable classes can live across the app + libraries without
// any module knowing another's classes.  A single-module app registers one.
//
// One factory returning Object* covers both kinds: the loader downcasts `(UXView* ?)` for a view and
// `(UXDesignable* ?)` for wiring.  (COMPILER-THREAD #9 — the Object* <-> protocol bridge — landed, so
// the earlier two-typed-factory workaround is gone, and a designable VIEW can now be an outlet owner
// or action target.)
typedef Object* UXRscFactory(u8* name); // a class name -> a fresh instance, or null if not ours
pointer gUXRscFn[8];
i32 gUXRscNFn;


// An object that wants to finish setting up once its outlets are connected.  The loader sends it
// to every object it made and to File's Owner, after all the wiring.
protocol UXRscAwaking
    {
    void awakeFromRsc(void);
    }

// One loaded form: its views, its top-level objects, and what happened to its connections.
UXControl* gUXRscDefault; // the default button the form being loaded named (UXRsc.loadDocAs)

class UXRscInstance : Object
    {
    UXView* root;    // the form's root box, sized to it
    UXViewTree* viewTree; // the tree the views live in when the form was not loaded into a container
    UXRscTree* tree; // the layout that loaded
    i32 formId;
    i32 klass;       // the theme that loaded: UX_FORM_*
    i32 orient;      // UX_ORIENT_*
    Array<UXRscObject>* objs;
    Array<UXView>* views;
    Array<Object>* tops;
    Array<UXRscTopObject>* topRecs;
    i32 bound;      // connections made
    i32 skipped;    // in scope, but an end is not in this layout (the layout dropped that control)
    i32 outOfScope; // scoped to other themes

    // A JSON form laid out again by its rules, from its views as they are now: after code shows or
    // hides one (a "Manual setup" row) or changes a label's text, call this and the rest close up or
    // make room.  The root keeps its frame.  A resize that changes the root's size (a form filling its
    // window) calls it itself.  Nothing happens for a form without rules.  The native
    // controls move on the window's next display: the run loop's, or win.displayAll() where none turns.
    void relayout(void)
        {
        if (doc != (UXRscDoc*)0)
            {
            UXRsc.applyRules(doc, self, themeBit);
            // the window's next display moves the native controls to the new frames (and shows the ones
            // shown since); an app with no run loop turning (an offscreen render) calls displayAll itself
            if (root != (UXView*)0)
                {
                root.setNeedsDisplay();
                }
            if (onLayout)
                {
                onLayout(self);
                }
            }
        }
    // Called each time the form has been laid out again (relayout, or a resize of its root): the frames
    // are the new ones, so a page that is as high as its form (a phone's scrolled page) can follow it.
    callback onLayout void(UXRscInstance* form);
    UXControl* defaultButton; // a JSON form's button with "default": true: the app gives it to its window
                              // (win.setDefaultButton(ni.defaultButton)), which presses it on Return
    UXRscDoc* doc;            // the document it came from, for relayout
    i32 themeBit;             // the theme it loaded, for relayout

    void init(void)
        {
        root = (UXView*)0;
        onLayout = (callback void(UXRscInstance * form))0;
        viewTree = (UXViewTree*)0;
        tree = (UXRscTree*)0;
        objs = new Array();
        views = new Array();
        tops = new Array();
        topRecs = new Array();
        }

    // The view built for an object of the loaded tree, or 0.
    UXView* viewFor(UXRscObject* o)
        {
        for (u32 i = (u32)0; i < objs.count(); i = i + (u32)1)
            {
            if ((UXRscObject* ?)objs.get(i) == o)
                { return (UXView* ?)views.get(i);
                }
            }
        return (UXView*)0;
        }
    // The view for a logical control, or 0 when this layout omits it.
    // The view a JSON form names by its "id" (any view in the form, inside stacks too), or nil when the
    // form has none: settings search pointing at the control a hit lives in, code reaching a row.
    UXView* viewNamed(u8* id)
        {
        if (id == (u8*)0)
            {
            return (UXView*)0;
            }
        String* want = String.withCString(id);
        for (u32 i = (u32)0; i < objs.count(); i = i + (u32)1)
            {
            UXRscObject* o = (UXRscObject* ?)objs.get(i);
            if (o != (UXRscObject*)0 && o.name != (u8*)0 && String.withCString(o.name).equals(want))
                {
                return (UXView* ?)views.get(i);
                }
            }
        return (UXView*)0;
        }
    UXView* viewForLogical(i32 logicalId)
        {
        if (logicalId == (i32)0)
            {
            return (UXView*)0;
            }
        for (u32 i = (u32)0; i < objs.count(); i = i + (u32)1)
            {
            if (((UXRscObject* ?)objs.get(i)).logicalId == logicalId)
                { return (UXView* ?)views.get(i);
                }
            }
        return (UXView*)0;
        }
    i32 topObjectCount(void)
        {
        return (i32)tops.count();
        }
    Object* topObjectAt(i32 i)
        { return (Object* ?)tops.get((u32)i);
        }
    // A top-level object by its id, or 0.
    Object* topObject(i32 id)
        {
        for (u32 i = (u32)0; i < topRecs.count(); i = i + (u32)1)
            {
            if (((UXRscTopObject* ?)topRecs.get(i)).id == id)
                { return (Object* ?)tops.get(i);
                }
            }
        return (Object*)0;
        }
    }

class UXRsc
    {
    // Each module registers its generated `xgRscNew` factory once (the compiler emits this call in an
    // .init_array entry; explicit registration is the fallback).  registerViewFactory is a deprecated
    // alias kept so older callers still link — there is one factory list now.
    static void registerObjectFactory(pointer fn)
        {
        if (gUXRscNFn < (i32)8)
            {
            gUXRscFn[gUXRscNFn] = fn;
            gUXRscNFn = gUXRscNFn + (i32)1;
            }
        }
    static void registerViewFactory(pointer fn)
        {
        UXRsc.registerObjectFactory(fn);
        }

    // Instantiate a designable class by name, trying each registered factory (Object* per #9),
    // then UXKit's own view classes.
    static Object* make(u8* cls)
        {
        for (i32 i = (i32)0; i < gUXRscNFn; i = i + (i32)1)
            {
            UXRscFactory* f = (UXRscFactory*)gUXRscFn[i];
            Object* o = f(cls);
            if (o != (Object*)0)
                {
                return o;
                }
            }
        return UXRsc.makeUXKit(cls);
        }
    // UXKit's controls that GEM has no type for, which a document holds as a G_USERDEF of that
    // class, with their settings in its attributes.
    static Object* makeUXKit(u8* cls)
        {
        if (UXRscDoc.seq(cls, (u8*)"UXSlider"))
            {
            return (Object*)new UXSlider();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXStepper"))
            {
            return (Object*)new UXStepper();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXProgressBar"))
            {
            return (Object*)new UXProgressBar();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXStatusLine"))
            {
            return (Object*)new UXStatusLine();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXFormatBar"))
            {
            return (Object*)new UXFormatBar();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXDurationField"))
            {
            return (Object*)new UXDurationField();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXSegmentedControl"))
            {
            return (Object*)new UXSegmentedControl();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXComboBox"))
            {
            return (Object*)new UXComboBox();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXTextView"))
            {
            return (Object*)new UXTextView();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXDatePicker"))
            {
            return (Object*)new UXDatePicker();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXTimePicker"))
            {
            return (Object*)new UXTimePicker();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXDiagramView"))
            {
            return (Object*)new UXDiagramView(); // the owner gives it its diagram in code
            }
        if (UXRscDoc.seq(cls, (u8*)"UXRuleEditor"))
            {
            return (Object*)new UXRuleEditor(); // the owner gives it its vocabulary in code
            }
        if (UXRscDoc.seq(cls, (u8*)"UXBreadcrumb"))
            {
            return (Object*)new UXBreadcrumb();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXTableView"))
            {
            return (Object*)new UXTableView();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXOutlineView"))
            {
            return (Object*)new UXOutlineView();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXCollectionView"))
            {
            return (Object*)new UXCollectionView();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXScrollView"))
            {
            return (Object*)new UXScrollView();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXSplitView"))
            {
            return (Object*)new UXSplitView();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXTabView"))
            {
            return (Object*)new UXTabView();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXNavigationView"))
            {
            return (Object*)new UXNavigationView();
            }
        // UXKit's own views a JSON form names
        if (UXRscDoc.seq(cls, (u8*)"UXQRView"))
            {
            return (Object*)new UXQRView();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXBanner"))
            {
            return (Object*)new UXBanner();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXSearchField"))
            {
            return (Object*)new UXSearchField(); // scopes from the form ("scopes"), or the owner's code
            }
        if (UXRscDoc.seq(cls, (u8*)"UXTokenField"))
            {
            return (Object*)new UXTokenField();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXDisclosure"))
            {
            return (Object*)new UXDisclosure();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXHTMLView"))
            {
            return (Object*)new UXHTMLView();
            }
        // a JSON form's layout containers
        if (UXRscDoc.seq(cls, (u8*)"UXStack"))
            {
            return (Object*)new UXStack();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXFormGrid"))
            {
            return (Object*)new UXFormGrid();
            }
        if (UXRscDoc.seq(cls, (u8*)"UXGrid"))
            {
            return (Object*)new UXGrid();
            }
        return (Object*)0;
        }

    // ---- attributes: the settings a control has no OBJECT field for -----------------------------
    // Apply a control's attributes to the view made for it: the theme's own values where it varies
    // them, else the shared ones.  Lists are written "One|Two|Three".
    // A stack's arrangement, in the words a JSON form's stack uses: axis (row, column), spacing,
    // padding (every side) or insets ("top,left,bottom,right"), align (fill, start, centre, end) and
    // distribute (natural, equal, fill, spaced).  Its children are arranged in the document's order
    // as they load; a child with the attribute grow takes the room left over (distribute fill).
    static void applyStack(UXStack* sk, UXRscDoc* doc, i32 formId, i32 logicalId, i32 theme)
        {
        u8* axis = doc.attrIn(formId, logicalId, theme, (u8*)"axis");
        sk.axis = axis != (u8*)0 && UXRscDoc.seq(axis, (u8*)"row") ? (i32)UX_STACK_ROW : (i32)UX_STACK_COLUMN;
        sk.spacing = UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"spacing", (i32)8);
        i32 pad = UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"padding", (i32)0);
        i32 ins[4];
        for (i32 i = (i32)0; i < (i32)4; i = i + (i32)1)
            {
            ins[i] = pad;
            }
        u8* insets = doc.attrIn(formId, logicalId, theme, (u8*)"insets");
        if (insets != (u8*)0)
            {
            // four numbers, comma-separated: top, left, bottom, right
            i32 k = (i32)0;
            i32 at = (i32)0;
            while (k < (i32)4 && insets[at] != (u8)0)
                {
                i32 v = (i32)0;
                bool neg = insets[at] == (u8)45; // '-'
                if (neg)
                    {
                    at = at + (i32)1;
                    }
                while (insets[at] >= (u8)48 && insets[at] <= (u8)57)
                    {
                    v = v * (i32)10 + (i32)(insets[at] - (u8)48);
                    at = at + (i32)1;
                    }
                ins[k] = neg ? -v : v;
                k = k + (i32)1;
                while (insets[at] != (u8)0 && (insets[at] < (u8)48 || insets[at] > (u8)57) && insets[at] != (u8)45)
                    {
                    at = at + (i32)1;
                    }
                }
            }
        sk.insetTop = ins[0];
        sk.insetLeft = ins[1];
        sk.insetBottom = ins[2];
        sk.insetRight = ins[3];
        u8* al = doc.attrIn(formId, logicalId, theme, (u8*)"align");
        sk.alignment = (i32)UX_STACK_ALIGN_FILL;
        if (al != (u8*)0 && UXRscDoc.seq(al, (u8*)"start"))
            {
            sk.alignment = (i32)UX_STACK_ALIGN_START;
            }
        else if (al != (u8*)0 && UXRscDoc.seq(al, (u8*)"centre"))
            {
            sk.alignment = (i32)UX_STACK_ALIGN_CENTRE;
            }
        else if (al != (u8*)0 && UXRscDoc.seq(al, (u8*)"end"))
            {
            sk.alignment = (i32)UX_STACK_ALIGN_END;
            }
        u8* di = doc.attrIn(formId, logicalId, theme, (u8*)"distribute");
        sk.distribution = (i32)UX_STACK_DIST_NATURAL;
        if (di != (u8*)0 && UXRscDoc.seq(di, (u8*)"equal"))
            {
            sk.distribution = (i32)UX_STACK_DIST_EQUAL;
            }
        else if (di != (u8*)0 && UXRscDoc.seq(di, (u8*)"fill"))
            {
            sk.distribution = (i32)UX_STACK_DIST_FILL;
            }
        else if (di != (u8*)0 && UXRscDoc.seq(di, (u8*)"spaced"))
            {
            sk.distribution = (i32)UX_STACK_DIST_SPACED;
            }
        sk.relayout();
        }
    static void applyAttrs(UXView* v, UXRscDoc* doc, i32 formId, i32 logicalId, i32 theme)
        {
        if (v == (UXView*)0 || doc == (UXRscDoc*)0 || logicalId == (i32)0 || doc.attrs.count() == (u32)0)
            {
            return;
            }
        UXRsc.applyFormProperties(v, doc, formId, logicalId, theme);
        UXStack* sk = (UXStack* ?)(Object*)v;
        if (sk != (UXStack*)0)
            {
            UXRsc.applyStack(sk, doc, formId, logicalId, theme);
            return;
            }
        UXSlider* sl = (UXSlider* ?)(Object*)v;
        if (sl != (UXSlider*)0)
            {
            sl.setRange(UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"min", (i32)0), UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"max", (i32)100));
            sl.setValue(UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"value", (i32)0));
            return;
            }
        UXStepper* st = (UXStepper* ?)(Object*)v;
        if (st != (UXStepper*)0)
            {
            st.setRange(UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"min", (i32)0), UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"max", (i32)100));
            st.setStep(UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"step", (i32)1));
            st.setValue(UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"value", (i32)0));
            return;
            }
        UXProgressBar* pb = (UXProgressBar* ?)(Object*)v;
        if (pb != (UXProgressBar*)0)
            {
            Progress* pr = new Progress();
            pr.setTotalUnitCount((i64)UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"total", (i32)100));
            pr.setCompletedUnitCount((i64)UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"completed", (i32)0));
            pb.setProgress(pr);
            return;
            }
        // a format bar: the buttons the document names ("bold italic link", "all" by default)
        UXFormatBar* fbar = (UXFormatBar* ?)(Object*)v;
        if (fbar != (UXFormatBar*)0)
            {
            u8* names = doc.attrIn(formId, logicalId, theme, (u8*)"buttons");
            if (names != (u8*)0)
                {
                fbar.setButtons(UXFormatBar.buttonsNamed(names));
                }
            return;
            }
        // a status line: its message, and a bar when the document gives it a total (0: indeterminate)
        UXStatusLine* sl2 = (UXStatusLine* ?)(Object*)v;
        if (sl2 != (UXStatusLine*)0)
            {
            u8* msg = doc.attrIn(formId, logicalId, theme, (u8*)"text");
            if (msg != (u8*)0)
                {
                sl2.setText(msg);
                }
            sl2.setBarWidth(UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"barWidth", (i32)160));
            i32 total = UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"total", (i32)-1);
            if (total >= (i32)0)
                {
                sl2.setProgress((i64)UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"completed", (i32)0), (i64)total);
                }
            return;
            }
        // a duration: the units offered ("days|months"), the range of the count, and the value
        UXDurationField* df = (UXDurationField* ?)(Object*)v;
        if (df != (UXDurationField*)0)
            {
            u32 offered = UXDurationField.unitsFromList(doc.attrIn(formId, logicalId, theme, (u8*)"units"));
            if (offered != (u32)0)
                {
                df.setUnits(offered);
                }
            df.setRange((i32)0, UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"min", (i32)1), UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"max", (i32)999));
            i32 u = UXDurationField.unitNamed(doc.attrIn(formId, logicalId, theme, (u8*)"unit"));
            df.setValue(UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"value", df.countValue()), u != (i32)0 ? u : df.unitValue());
            return;
            }
        UXSegmentedControl* sg = (UXSegmentedControl* ?)(Object*)v;
        if (sg != (UXSegmentedControl*)0)
            {
            u8* segs = doc.attrIn(formId, logicalId, theme, (u8*)"segments");
            i32 n = UXRsc.eachPart(segs, (pointer)sg, (i32)0);
            if (n > (i32)0)
                {
                sg.applyNativeSelection(UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"selected", (i32)0));
                }
            return;
            }
        // A pop-up's choices as "A|B|C" (tags 0, 1, 2) and the one it shows: they replace the label
        // the classic tree gave it.  With none, the app fills it, and finds it empty.
        UXPopUpButton* pp = (UXPopUpButton* ?)(Object*)v;
        if (pp != (UXPopUpButton*)0)
            {
            u8* items = doc.attrIn(formId, logicalId, theme, (u8*)"items");
            if (items != (u8*)0)
                {
                pp.removeAllItems();
                if (UXRsc.eachPart(items, (pointer)pp, (i32)5) > (i32)0)
                    {
                    pp.selectItem(UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"selected", (i32)0));
                    }
                }
            return;
            }
        UXComboBox* cb = (UXComboBox* ?)(Object*)v;
        if (cb != (UXComboBox*)0)
            {
            UXRsc.eachPart(doc.attrIn(formId, logicalId, theme, (u8*)"items"), (pointer)cb, (i32)1);
            u8* t = doc.attrIn(formId, logicalId, theme, (u8*)"text");
            if (t != (u8*)0)
                {
                cb.setText(t);
                }
            return;
            }
        UXTextView* tv = (UXTextView* ?)(Object*)v;
        if (tv != (UXTextView*)0)
            {
            i32 fs = UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"fontSize", (i32)0);
            if (fs > (i32)0)
                {
                tv.setDefaultFontSize(fs);
                }
            tv.setMonospace(UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"monospace", (i32)0) != (i32)0);
            u8* t = doc.attrIn(formId, logicalId, theme, (u8*)"text");
            if (t != (u8*)0)
                {
                tv.setText(String.withCString(t));
                }
            return;
            }
        UXDatePicker* dp = (UXDatePicker* ?)(Object*)v;
        if (dp != (UXDatePicker*)0)
            {
            UXDate* dd = UXRsc.dateFrom(doc.attrIn(formId, logicalId, theme, (u8*)"date"));
            if (dd != (UXDate*)0)
                {
                dp.setDate(dd);
                }
            return;
            }
        UXTimePicker* tp = (UXTimePicker* ?)(Object*)v;
        if (tp != (UXTimePicker*)0)
            {
            i32 tf[4];
            if (UXRsc.timeFrom(doc.attrIn(formId, logicalId, theme, (u8*)"time"), &tf[0]))
                {
                tp.setTime(tf[0], tf[1]);
                if (tf[3] != (i32)0)
                    {
                    tp.setSeconds(tf[2]);
                    tp.setShowsSeconds(true);
                    }
                }
            return;
            }
        UXBreadcrumb* bc = (UXBreadcrumb* ?)(Object*)v;
        if (bc != (UXBreadcrumb*)0)
            {
            u8* sep = doc.attrIn(formId, logicalId, theme, (u8*)"separator");
            if (sep != (u8*)0 && sep[0] != (u8)0)
                {
                bc.setSeparator(sep);
                }
            UXRsc.eachPart(doc.attrIn(formId, logicalId, theme, (u8*)"segments"), (pointer)bc, (i32)2);
            return;
            }
        UXTableView* tbl = (UXTableView* ?)(Object*)v; // an outline is one, so its columns come too
        if (tbl != (UXTableView*)0)
            {
            UXRsc.eachColumn(doc.attrIn(formId, logicalId, theme, (u8*)"columns"), tbl);
            return;
            }
        UXCollectionView* cv = (UXCollectionView* ?)(Object*)v;
        if (cv != (UXCollectionView*)0)
            {
            i32 isz = UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"itemSize", (i32)0);
            if (isz > (i32)0)
                {
                cv.setItemSize((i16)isz, (i16)isz);
                }
            i32 gap = UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"spacing", (i32)-1);
            if (gap >= (i32)0)
                {
                cv.setSpacing((i16)gap, (i16)gap);
                }
            UXRsc.eachPart(doc.attrIn(formId, logicalId, theme, (u8*)"items"), (pointer)cv, (i32)3);
            return;
            }
        UXScrollView* sc = (UXScrollView* ?)(Object*)v;
        if (sc != (UXScrollView*)0)
            {
            i32 lh = UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"lineHeight", (i32)0);
            if (lh > (i32)0)
                {
                sc.setLineHeight((i16)lh);
                }
            return;
            }
        UXSplitView* sp = (UXSplitView* ?)(Object*)v;
        if (sp != (UXSplitView*)0)
            {
            sp.setVertical(UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"vertical", (i32)0) != (i32)0);
            i32 dp = UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"divider", (i32)0);
            if (dp > (i32)0)
                {
                sp.setDividerPos((i16)dp);
                }
            return;
            }
        UXTabView* tb = (UXTabView* ?)(Object*)v;
        if (tb != (UXTabView*)0)
            {
            UXRsc.eachPart(doc.attrIn(formId, logicalId, theme, (u8*)"tabs"), (pointer)tb, (i32)4);
            tb.selectTab(UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"selected", (i32)0));
            }
        UXNavigationView* nv = (UXNavigationView* ?)(Object*)v;
        if (nv != (UXNavigationView*)0)
            {
            nv.setPaneCount(UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"panes", (i32)2));
            }
        }
    // ---- autoresizing: how a view follows its container when that is resized ---------------------
    // The layout's own mask (UXRscDoc.maskFrom has the format).
    static i32 autoresizeOf(UXRscDoc* doc, i32 formId, i32 logicalId, i32 theme)
        {
        if (doc == (UXRscDoc*)0 || logicalId == (i32)0)
            {
            return (i32)0;
            }
        return UXRscDoc.maskFrom(doc.attrIn(formId, logicalId, theme, (u8*)"autoresize"));
        }

    static i32 attrInt(UXRscDoc* doc, i32 formId, i32 logicalId, i32 theme, u8* key, i32 dflt)
        {
        u8* v = doc.attrIn(formId, logicalId, theme, key);
        if (v == (u8*)0 || v[0] == (u8)0)
            {
            return dflt;
            }
        i32 n = (i32)0;
        i32 i = (i32)0;
        bool neg = v[0] == (u8)'-';
        if (neg)
            {
            i = (i32)1;
            }
        while (v[i] >= (u8)'0' && v[i] <= (u8)'9')
            {
            n = n * (i32)10 + (i32)(v[i] - (u8)'0');
            i = i + (i32)1;
            }
        return neg ? (i32)0 - n : n;
        }
    // A leading run of digits, or dflt when there is none (a column width, say).
    static i32 intFrom(u8* s, i32 dflt)
        {
        if (s == (u8*)0)
            {
            return dflt;
            }
        i32 n = (i32)0;
        i32 i = (i32)0;
        while (s[i] >= (u8)'0' && s[i] <= (u8)'9')
            {
            n = n * (i32)10 + (i32)(s[i] - (u8)'0');
            i = i + (i32)1;
            }
        return i > (i32)0 ? n : dflt;
        }
    // Add each part of "A|B|C" to a segmented control (to = 0) or a combo box (to = 1); how many.
    // A date written YYYY-MM-DD, or 0 (none, or not a date: the picker keeps today).
    static UXDate* dateFrom(u8* s)
        {
        if (s == (u8*)0)
            {
            return (UXDate*)0;
            }
        i32 f[3];
        i32 k = (i32)0;
        i32 i = (i32)0;
        f[0] = (i32)0;
        f[1] = (i32)0;
        f[2] = (i32)0;
        bool any = false;
        while (s[i] != (u8)0 && k < (i32)3)
            {
            if (s[i] >= (u8)'0' && s[i] <= (u8)'9')
                {
                f[k] = f[k] * (i32)10 + (i32)(s[i] - (u8)'0');
                any = true;
                }
            else if (s[i] == (u8)'-')
                {
                k = k + (i32)1;
                }
            else
                {
                return (UXDate*)0;
                }
            i = i + (i32)1;
            }
        if (!any || k != (i32)2 || f[1] < (i32)1 || f[1] > (i32)12 || f[2] < (i32)1 || f[2] > (i32)31)
            {
            return (UXDate*)0;
            }
        return UXDate.make(f[0], f[1], f[2]);
        }
    // A time written HH:MM or HH:MM:SS into f[0..3] (hour, minute, second, seconds shown);
    // false when it is not a time (the picker keeps 00:00).
    static bool timeFrom(u8* s, i32* f)
        {
        if (s == (u8*)0)
            {
            return false;
            }
        for (i32 j = (i32)0; j < (i32)4; j = j + (i32)1)
            {
            f[j] = (i32)0;
            }
        i32 k = (i32)0;
        i32 digits = (i32)0;
        i32 i = (i32)0;
        while (s[i] != (u8)0)
            {
            u8 c = s[i];
            if (c >= (u8)'0' && c <= (u8)'9')
                {
                if (digits >= (i32)2 || k > (i32)2)
                    {
                    return false;
                    }
                f[k] = f[k] * (i32)10 + (i32)(c - (u8)'0');
                digits = digits + (i32)1;
                }
            else if (c == (u8)':' && digits > (i32)0 && k < (i32)2)
                {
                k = k + (i32)1;
                digits = (i32)0;
                }
            else
                {
                return false;
                }
            i = i + (i32)1;
            }
        if (digits == (i32)0 || k == (i32)0)
            {
            return false;
            }
        if (f[0] > (i32)23 || f[1] > (i32)59 || (k == (i32)2 && f[2] > (i32)59))
            {
            return false;
            }
        f[3] = k == (i32)2 ? (i32)1 : (i32)0;
        return true;
        }
    // Add each part of "A|B|C" to a list control: 0 a segmented control's segments, 1 a combo box's
    // items, 2 a breadcrumb's segments, 3 a collection view's items, 4 a tab view's tabs (each a new
    // content view).  The count.
    static i32 eachPart(u8* list, pointer target, i32 to)
        {
        if (list == (u8*)0)
            {
            return (i32)0;
            }
        i32 n = (i32)0;
        i32 start = (i32)0;
        i32 i = (i32)0;
        while (true)
            {
            if (list[i] == (u8)'|' || list[i] == (u8)0)
                {
                u8* part = new u8[(u32)(i - start + (i32)1)];
                for (i32 k = start; k < i; k = k + (i32)1)
                    {
                    part[k - start] = list[k];
                    }
                part[i - start] = (u8)0;
                if (to == (i32)0)
                    { ((UXSegmentedControl*)(Object*)target).addSegment(part, n);
                    }
                else if (to == (i32)1)
                    { ((UXComboBox*)(Object*)target).addItem(part);
                    }
                else if (to == (i32)2)
                    { ((UXBreadcrumb*)(Object*)target).addSegment(part, n);
                    }
                else if (to == (i32)3)
                    { ((UXCollectionView*)(Object*)target).addItem((Object*)0, part);
                    }
                else if (to == (i32)5)
                    { ((UXPopUpButton*)(Object*)target).addItem(part, n); // its tag is its place
                    }
                else
                    { ((UXTabView*)(Object*)target).addTab(part, new UXView()); }
                n = n + (i32)1;
                if (list[i] == (u8)0)
                    {
                    break;
                    }
                start = i + (i32)1;
                }
            i = i + (i32)1;
            }
        return n;
        }
    // Add each column of "Title:Width|Title:Width" to a table (an outline is one, so its columns
    // come too).  A part with no ":width" gets the default.  The count.
    static i32 eachColumn(u8* list, UXTableView* t)
        {
        if (list == (u8*)0 || t == (UXTableView*)0)
            {
            return (i32)0;
            }
        i32 n = (i32)0;
        i32 start = (i32)0;
        i32 i = (i32)0;
        while (true)
            {
            if (list[i] == (u8)'|' || list[i] == (u8)0)
                {
                u8* part = new u8[(u32)(i - start + (i32)1)];
                i32 colon = (i32)-1;
                for (i32 k = start; k < i; k = k + (i32)1)
                    {
                    part[k - start] = list[k];
                    if (list[k] == (u8)':' && colon < (i32)0)
                        {
                        colon = k - start;
                        }
                    }
                part[i - start] = (u8)0;
                i16 w = (i16)80;
                if (colon >= (i32)0)
                    {
                    part[colon] = (u8)0;
                    w = (i16)UXRsc.intFrom(part + colon + (i32)1, (i32)80);
                    }
                t.addColumn(part, w);
                n = n + (i32)1;
                if (list[i] == (u8)0)
                    {
                    break;
                    }
                start = i + (i32)1;
                }
            i = i + (i32)1;
            }
        return n;
        }

    // ---- loading -------------------------------------------------------------------------------
    // From .rsc bytes, for this device's theme, into `into` (a window's content view, say): the
    // form's root becomes a subview at the container's origin.  With no container the form gets a
    // view tree of its own (ni.viewTree).  0 if the bytes are not a resource or there is no such
    // form.
    // A form by its name (its "form" in JSON): the formId of a file's second form is not 1 when the
    // first has themes, so name it.  0 when no form has the name.
    static UXRscInstance* loadNamed(u8* bytes, i32 n, u8* name, UXDesignable* owner, UXView* into)
        {
        UXRscDoc* doc = UXRscReader.read(bytes, n);
        return doc != (UXRscDoc*)0 ? UXRsc.loadDocNamed(doc, name, owner, into) : (UXRscInstance*)0;
        }
    static UXRscInstance* loadDocNamed(UXRscDoc* doc, u8* name, UXDesignable* owner, UXView* into)
        {
        i32 id = UXRsc.formIdNamed(doc, name);
        return id >= (i32)0 ? UXRsc.loadDoc(doc, id, owner, into) : (UXRscInstance*)0;
        }
    static i32 formIdNamed(UXRscDoc* doc, u8* name)
        {
        for (i32 i = (i32)0; i < doc.formCount(); i = i + (i32)1)
            {
            UXRscForm* f = doc.formAt(i);
            if (f.name != (u8*)0 && UXRscDoc.seq(f.name, name))
                {
                return f.formId;
                }
            }
        // a single-layout tree that is no form's: by its tree name
        for (i32 i = (i32)0; i < doc.treeCount(); i = i + (i32)1)
            {
            UXRscTree* t = doc.treeAt(i);
            if (doc.formOf(t) == (UXRscForm*)0 && t.name != (u8*)0 && UXRscDoc.seq(t.name, name))
                {
                return i;
                }
            }
        return (i32)-1;
        }
    static UXRscInstance* load(u8* bytes, i32 n, i32 formId, UXDesignable* owner, UXView* into)
        {
        UXRscDoc* doc = UXRscReader.read(bytes, n);
        return doc != (UXRscDoc*)0 ? UXRsc.loadDoc(doc, formId, owner, into) : (UXRscInstance*)0;
        }
    static UXRscInstance* loadDoc(UXRscDoc* doc, i32 formId, UXDesignable* owner, UXView* into)
        {
        i32 klass = (i32)UX_FORM_DESKTOP;
        i32 orient = (i32)UX_ORIENT_NONE;
        if (gDriver != (UXViewDriver*)0)
            {
            klass = gDriver.formFactorClass();
            orient = gDriver.orientation();
            }
        return UXRsc.loadDocAs(doc, formId, klass, orient, owner, into);
        }

    // ---- menus ----------------------------------------------------------------------------------
    // A menu is a tree in the classic GEM shape: a root box holding a bar box of G_TITLEs (one per
    // menu) and an active box of drop-down boxes (one per menu, same index), each holding its
    // G_STRING items; an item holding items of its own is a submenu of them.  loadMenuBar turns that tree into a UXMenuBar the app can install
    // (UXApplication.setMenuBar); item i of menu n carries the action its object was named for
    // (`itemNamed`), which the app's controller wires -- a menu item is not a control, so the wiring
    // is the controller's own (a generated wireAction for menu items is a compiler matter).
    static UXMenuBar* loadMenuBar(UXRscDoc* doc, i32 treeIndex)
        {
        if (doc == (UXRscDoc*)0 || treeIndex < (i32)0 || treeIndex >= doc.treeCount())
            {
            return (UXMenuBar*)0;
            }
        UXRscTree* t = doc.treeAt(treeIndex);
        if (!t.isMenu() || t.root == (UXRscObject*)0 || t.root.childCount() < (i32)2)
            {
            return (UXMenuBar*)0;
            }
        UXRscObject* bar = t.root.childAt((i32)0);
        UXRscObject* active = t.root.childAt((i32)1);
        UXMenuBar* mb = new UXMenuBar();
        for (i32 i = (i32)0; i < bar.childCount(); i = i + (i32)1)
            {
            UXRscObject* ti = bar.childAt(i);
            UXMenu* m = mb.addMenu(ti.text != (u8*)0 && ti.text[0] != (u8)0 ? ti.text : (u8*)"Menu");
            if (i >= active.childCount())
                {
                continue;
                }
            UXRsc.loadMenuItems(m, active.childAt(i));
            }
        return mb;
        }
    // The items of drop-down box `dd` into menu m: "-" a separator, an item with children of its own a
    // submenu holding them (to any depth), any other an item carrying the action its object is named for.
    static void loadMenuItems(UXMenu* m, UXRscObject* dd)
        {
        for (i32 k = (i32)0; k < dd.childCount(); k = k + (i32)1)
            {
            UXRscObject* io = dd.childAt(k);
            u8* tx = io.text != (u8*)0 ? io.text : (u8*)"";
            if (tx[0] == (u8)'-' && tx[1] == (u8)0)
                {
                m.addSeparator();
                continue;
                }
            if (io.childCount() > (i32)0)
                {
                UXRsc.loadMenuItems(m.addSubmenu(tx), io);
                continue;
                }
            UXMenuItem* it = m.addItem(tx, (callback void(UXMenuItem * sender))0);
            if (io.name != (u8*)0 && io.name[0] != (u8)0)
                {
                it.setName(io.name);
                }
            }
        }
    // The document's MAIN menu, built (the tree its 'MENU' section names).  0 when it has none.
    static UXMenuBar* loadMainMenu(UXRscDoc* doc)
        {
        UXRscTree* t = doc != (UXRscDoc*)0 ? doc.mainMenuTree() : (UXRscTree*)0;
        return t != (UXRscTree*)0 ? UXRsc.loadMenuBar(doc, doc.indexOfTree(t)) : (UXMenuBar*)0;
        }
    // For a given theme: what a test, or the designer's preview, asks for.
    static UXRscInstance* loadDocAs(UXRscDoc* doc, i32 formId, i32 klass, i32 orient, UXDesignable* owner,
                                    UXView* into)
        {
        i32 gotClass = (i32)0;
        i32 gotOrient = (i32)0;
        UXRscTree* t = UXRsc.selectTree(doc, formId, klass, orient, &gotClass, &gotOrient);
        if (t == (UXRscTree*)0 || t.root == (UXRscObject*)0)
            {
            return (UXRscInstance*)0;
            }
        UXRscInstance* ni = new UXRscInstance();
        gUXRscDefault = (UXControl*)0;
        ni.tree = t;
        ni.formId = formId;
        ni.klass = gotClass;
        ni.orient = gotOrient;
        i32 treeIndex = doc.indexOfTree(t);

        // views: the root box is the form's own view; its children are built into it
        // (a plain view unless its class is overridden: the window draws the form's background)
        u8* rootCls = UXRsc.classFor(doc, formId, treeIndex, t.root, (i32)0);
        UXView* rv = (UXView*)0;
        if (rootCls != (u8*)0)
            { rv = (UXView* ?)UXRsc.make(rootCls);
            }
        if (rv == (UXView*)0)
            {
            rv = new UXView();
            }
        UXRect rf = UXGeom.make((i16)0, (i16)0, (i16)t.root.w, (i16)t.root.h);
        if (into != (UXView*)0)
            {
            into.addSubview(rv, rf);
            }
        else
            {
            ni.viewTree = new UXViewTree();
            rv.attachTo(ni.viewTree, rf);
            }
        rv.setAutoresizeMask(UXRsc.autoresizeOf(doc, formId, t.root.logicalId, (i32)UXRscConnection.themeBit(gotClass, gotOrient)));
        ni.root = rv;
        ni.objs.add(t.root);
        ni.views.add(rv);
        Array<UXRscObject>* order = t.allObjects(); // pre-order: the index a space-0 Ref names
        for (i32 i = (i32)0; i < t.root.childCount(); i = i + (i32)1)
            {
            UXRsc.build(doc, ni, order, treeIndex, t.root.childAt(i), rv, (i32)0, (i32)0);
            }

        ni.defaultButton = gUXRscDefault;
        gUXRscDefault = (UXControl*)0;
        ni.doc = doc;
        ni.themeBit = (i32)UXRscConnection.themeBit(gotClass, gotOrient);
        rv.onResized = &ni.relayout; // a resize that changes the root's size lays the form out again
        UXRsc.applyHiddenRules(doc, ni, ni.themeBit); // the form's own hidden views, before laying out
        UXRsc.applyLabelFor(doc, ni, ni.themeBit);    // labels naming their fields, now that all are made
        UXRsc.applyDisclosures(doc, ni, ni.themeBit); // disclosures and the views they show, before laying out
        // a form written in JSON (uxrsc) carries its placement rules: lay it out again by them, with
        // this platform's control sizes and spacing rather than the reference ones it was compiled at.
        // Loaded into a view that has a size (a phone's window), it fills that view rather than keeping
        // the size it was drawn at, and follows it when that is resized (the window's content view: the
        // window), laid out again by its rules each time; unless the form gives its own "autoresize".  A
        // classic form keeps its own size (its views are placed absolutely).
        if (into != (UXView*)0 && UXRsc.hasRules(doc, ni, ni.themeBit))
            {
            UXRect ib = into.frame();
            if ((i32)ib.w > (i32)0 && (i32)ib.h > (i32)0)
                {
                rv.setFrame(UXGeom.make((i16)0, (i16)0, ib.w, ib.h));
                if (doc.attrIn(formId, t.root.logicalId, ni.themeBit, (u8*)"autoresize") == (u8*)0)
                    {
                    rv.setAutoresizeMask((i32)(UX_ANCHOR_LEFT | UX_ANCHOR_RIGHT | UX_ANCHOR_TOP | UX_ANCHOR_BOTTOM | UX_FLEX_WIDTH |
                                               UX_FLEX_HEIGHT));
                    }
                }
            }
        UXRsc.applyRules(doc, ni, (i32)UXRscConnection.themeBit(gotClass, gotOrient));

        // top-level objects: the document's, made on every load
        for (u32 i = (u32)0; i < doc.topObjects.count(); i = i + (u32)1)
            {
            UXRscTopObject* rec = (UXRscTopObject* ?)doc.topObjects.get(i);
            Object* o = UXRsc.make(rec.cls);
            if (o != (Object*)0)
                {
                ni.tops.add(o);
                ni.topRecs.add(rec);
                }
            }

        // connections in scope whose ends are in this layout
        for (u32 i = (u32)0; i < doc.connections.count(); i = i + (u32)1)
            {
            UXRscConnection* c = (UXRscConnection* ?)doc.connections.get(i);
            if (!UXRsc.concerns(doc, c, formId))
                {
                continue;
                }
            if (!c.inScope(gotClass, gotOrient))
                {
                ni.outOfScope = ni.outOfScope + (i32)1;
                continue;
                }
            Object* src = UXRsc.resolve(ni, order, treeIndex, c.src, owner);
            Object* dst = UXRsc.resolve(ni, order, treeIndex, c.dst, owner);
            if (src == (Object*)0 || dst == (Object*)0)
                {
                ni.skipped = ni.skipped + (i32)1;
                continue;
                }
            bool ok = false;
            if (c.kind == (i32)UXR_CONN_OUTLET)
                {
                UXDesignable* ud = (UXDesignable* ?)src;
                if (ud != (UXDesignable*)0)
                    {
                    ok = ud.setOutlet(c.member, dst);
                    }
                }
            else
                {
                UXDesignable* ud = (UXDesignable* ?)dst;
                UXControl* ctl = (UXControl* ?)src;
                if (ud != (UXDesignable*)0 && ctl != (UXControl*)0)
                    {
                    ok = ud.wireAction(c.member, ctl);
                    }
                }
            if (ok)
                {
                ni.bound = ni.bound + (i32)1;
                }
            else
                {
                ni.skipped = ni.skipped + (i32)1;
                }
            }

        // awakeFromRsc: the objects made here, then File's Owner
        for (u32 i = (u32)0; i < ni.tops.count(); i = i + (u32)1)
            {
            UXRsc.awake((Object* ?)ni.tops.get(i));
            }
        for (u32 i = (u32)0; i < ni.views.count(); i = i + (u32)1)
            {
            UXRsc.awake((Object* ?)ni.views.get(i));
            }
        UXRsc.awake((Object*)owner);
        return ni;
        }

    static void awake(Object* o)
        {
        UXRscAwaking* a = (UXRscAwaking* ?)o;
        if (a != (UXRscAwaking*)0)
            {
            a.awakeFromRsc();
            }
        }

    static void build(UXRscDoc* doc, UXRscInstance* ni, Array<UXRscObject>* order, i32 treeIndex,
                      UXRscObject* o, UXView* parent, i32 dx, i32 dy)
        {
        UXView* v = UXRsc.viewFor(o, UXRsc.classFor(doc, ni.formId, treeIndex, o, UXRsc.indexIn(order, o)));
        parent.addSubview(v, UXGeom.make((i16)(o.x - dx), (i16)(o.y - dy), (i16)o.w, (i16)o.h));
        i32 bit = (i32)UXRscConnection.themeBit(ni.klass, ni.orient);
        UXRsc.applyState(v, o);
        UXRsc.applyAttrs(v, doc, ni.formId, o.logicalId, bit);
        v.setAutoresizeMask(UXRsc.autoresizeOf(doc, ni.formId, o.logicalId, bit));
        ni.objs.add(o);
        ni.views.add(v);
        i32 extent = (i32)0;
        for (i32 i = (i32)0; i < o.childCount(); i = i + (i32)1)
            {
            UXRscObject* c = o.childAt(i);
            i32 cdx = (i32)0;
            i32 cdy = (i32)0;
            UXView* inner = UXRsc.childParent(v, doc, ni.formId, bit, c, &cdx, &cdy);
            u32 made = ni.views.count();
            UXRsc.build(doc, ni, order, treeIndex, c, inner, cdx, cdy);
            if (made < ni.views.count())
                {
                UXRsc.arrangeChild(v, (UXView* ?)ni.views.get(made), doc, ni.formId, c.logicalId, bit);
                }
            i32 bottom = (i32)c.y + (i32)c.h;
            if (bottom > extent)
                {
                extent = bottom;
                }
            }
        UXRsc.containerFilled(v, extent);
        }

    // Where a container's designed children go.  A scroll view keeps them all in its document; a
    // split view sends each to the pane its `slot` attribute names; a tab view to its tab; a
    // navigation view to its (horizontal) pane; every other view holds them itself.
    // A child's frame is relative to the container, so when it goes into a sub-view whose origin is not
    // the container's, (dx, dy) is that origin, to subtract.
    // A stack arranges its children in the document's order, each at its designed size; a child with
    // the attribute grow takes the room left over.  The loader and an editor's canvas both call this
    // with each child's view just made.  False when v is not a stack.
    static bool arrangeChild(UXView* v, UXView* cv, UXRscDoc* doc, i32 formId, i32 logicalId, i32 theme)
        {
        UXStack* sk = (UXStack* ?)(Object*)v;
        if (sk == (UXStack*)0 || cv == (UXView*)0)
            {
            return false;
            }
        sk.adoptArrangedSubview(cv);
        if (doc != (UXRscDoc*)0 && UXRsc.attrInt(doc, formId, logicalId, theme, (u8*)"grow", (i32)0) != (i32)0)
            {
            sk.setGrows(cv, true);
            }
        return true;
        }
    static UXView* childParent(UXView* v, UXRscDoc* doc, i32 formId, i32 theme, UXRscObject* child,
                               i32* dx, i32* dy)
        {
        dx[0] = (i32)0;
        dy[0] = (i32)0;
        UXScrollView* sv = (UXScrollView* ?)(Object*)v;
        if (sv != (UXScrollView*)0)
            {
            UXView* d = sv.document();
            if (d != (UXView*)0)
                {
                return d;
                }
            }
        UXSplitView* sp = (UXSplitView* ?)(Object*)v;
        if (sp != (UXSplitView*)0)
            {
            i32 slot = (i32)0;
            if (doc != (UXRscDoc*)0)
                {
                slot = UXRsc.attrInt(doc, formId, child.logicalId, theme, (u8*)"slot", (i32)0);
                }
            UXView* p = slot == (i32)1 ? sp.secondPane() : sp.firstPane();
            if (p != (UXView*)0)
                {
                dx[0] = slot == (i32)1 ? (i32)sp.dividerPosition() : (i32)0;
                return p;
                }
            }
        UXTabView* tb = (UXTabView* ?)(Object*)v;
        if (tb != (UXTabView*)0)
            {
            i32 slot = (i32)0;
            if (doc != (UXRscDoc*)0)
                {
                slot = UXRsc.attrInt(doc, formId, child.logicalId, theme, (u8*)"slot", (i32)0);
                }
            UXView* c = tb.contentAt(slot);
            if (c != (UXView*)0)
                {
                UXRect cf = c.frame();
                dx[0] = (i32)cf.x;
                dy[0] = (i32)cf.y;
                return c;
                }
            }
        UXNavigationView* nv = (UXNavigationView* ?)(Object*)v;
        if (nv != (UXNavigationView*)0)
            {
            i32 slot = (i32)0;
            if (doc != (UXRscDoc*)0)
                {
                slot = UXRsc.attrInt(doc, formId, child.logicalId, theme, (u8*)"slot", (i32)0);
                }
            UXView* c = nv.paneAt(slot);
            if (c != (UXView*)0)
                {
                UXRect cf = c.frame();
                dx[0] = (i32)cf.x;
                dy[0] = (i32)cf.y;
                return c;
                }
            }
        return v;
        }
    // After a container's children are in, tell it how much content it has; a scroll view sizes its
    // bar from the extent.
    static void containerFilled(UXView* v, i32 extent)
        {
        UXScrollView* sv = (UXScrollView* ?)(Object*)v;
        if (sv != (UXScrollView*)0)
            {
            sv.setDocumentHeight(extent);
            }
        }

    static i32 indexIn(Array<UXRscObject>* order, UXRscObject* o)
        {
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            {
            if ((UXRscObject* ?)order.get(i) == o)
                {
                return (i32)i;
                }
            }
        return (i32)-1;
        }

    // The form a tree belongs to is looked up by formId: a multi-variant form's id, or, for a tree
    // in no form, the tree's own index (a single `any` layout).
    static UXRscTree* selectTree(UXRscDoc* doc, i32 formId, i32 klass, i32 orient, i32* gotClass, i32* gotOrient)
        {
        gotClass[0] = (i32)-1;
        gotOrient[0] = (i32)UX_ORIENT_NONE;
        UXRscForm* f = doc.formById(formId);
        if (f == (UXRscForm*)0)
            {
            if (formId < (i32)0 || formId >= doc.treeCount() || doc.formOf(doc.treeAt(formId)) != (UXRscForm*)0)
                {
                return (UXRscTree*)0;
                }
            gotClass[0] = (i32)UX_FORM_ANY;
            return doc.treeAt(formId);
            }
        i32 other = orient == (i32)UX_ORIENT_PORTRAIT ? (i32)UX_ORIENT_LANDSCAPE
                  : (orient == (i32)UX_ORIENT_LANDSCAPE ? (i32)UX_ORIENT_PORTRAIT : (i32)-1);
        for (i32 step = (i32)0; step < (i32)4; step = step + (i32)1)
            {
            i32 want = UXRscV2.chain(klass, step);
            // pass 0: this orientation; 1: none; 2: the other one (or, for NONE, anything)
            for (i32 pass = (i32)0; pass < (i32)3; pass = pass + (i32)1)
                {
                for (i32 v = (i32)0; v < f.variantCount(); v = v + (i32)1)
                    {
                    UXRscVariant* va = f.variantAt(v);
                    if (va.klass != want)
                        {
                        continue;
                        }
                    bool take = pass == (i32)0 ? (va.orient == orient)
                              : (pass == (i32)1 ? (va.orient == (i32)UX_ORIENT_NONE) : (other < (i32)0 || va.orient == other));
                    if (take)
                        {
                        gotClass[0] = want;
                        gotOrient[0] = va.orient;
                        return va.tree;
                        }
                    }
                }
            }
        return (UXRscTree*)0;
        }

    // Whether a connection belongs to this form: a view end must be one of its controls.  One with
    // no view end (owner to a top object) belongs to every form.
    static bool concerns(UXRscDoc* doc, UXRscConnection* c, i32 formId)
        {
        return UXRsc.refConcerns(doc, c.src, formId) && UXRsc.refConcerns(doc, c.dst, formId);
        }
    static bool refConcerns(UXRscDoc* doc, UXRscRef* r, i32 formId)
        {
        if (r.space == (i32)UXR_REF_LOGICAL)
            {
            return r.a == formId;
            }
        if (r.space == (i32)UXR_REF_VIEW)
            {
            if (r.a < (i32)0 || r.a >= doc.treeCount())
                {
                return false;
                }
            UXRscForm* f = doc.formOf(doc.treeAt(r.a));
            return f != (UXRscForm*)0 ? f.formId == formId : r.a == formId;
            }
        return true;
        }

    static Object* resolve(UXRscInstance* ni, Array<UXRscObject>* order, i32 treeIndex, UXRscRef* r, UXDesignable* owner)
        {
        if (r.space == (i32)UXR_REF_LOGICAL)
            {
            return (Object* ?)ni.viewForLogical(r.b);
            }
        if (r.space == (i32)UXR_REF_VIEW)
            {
            if (r.a != treeIndex || r.b < (i32)0 || r.b >= (i32)order.count())
                {
                return (Object*)0;
                }
            return (Object* ?)ni.viewFor((UXRscObject* ?)order.get((u32)r.b));
            }
        if (r.space == (i32)UXR_REF_TOP)
            {
            return ni.topObject(r.a);
            }
        if (r.space == (i32)UXR_REF_OWNER)
            {
            return (Object*)owner;
            }
        return (Object*)0; // First Responder: not bound at load
        }

    // The class a control is overridden to, or 0: by logical id, or (single-variant) by position.
    static u8* classFor(UXRscDoc* doc, i32 formId, i32 treeIndex, UXRscObject* o, i32 objIndex)
        {
        for (u32 i = (u32)0; i < doc.classOverrides.count(); i = i + (u32)1)
            {
            UXRscClassOverride* co = (UXRscClassOverride* ?)doc.classOverrides.get(i);
            UXRscRef* r = co.view;
            if (r.space == (i32)UXR_REF_LOGICAL && r.a == formId && o.logicalId != (i32)0 && r.b == o.logicalId)
                {
                return co.cls;
                }
            if (r.space == (i32)UXR_REF_VIEW && r.a == treeIndex && r.b == objIndex)
                {
                return co.cls;
                }
            }
        return (u8*)0;
        }

    // ---- one object -> one UXKit view ------------------------------------------------------------
    // A class override wins when a factory makes it; otherwise the GEM type decides.  Where the
    // toolkit has no equivalent the object becomes a VISIBLE placeholder titled with its class or
    // type: an invisible stand-in is a silent hole in the form.
    static UXView* viewFor(UXRscObject* o, u8* cls)
        {
        if (cls != (u8*)0 && cls[0] != (u8)0)
            {
            UXView* cv = (UXView* ?)UXRsc.make(cls);
            if (cv != (UXView*)0)
                {
                return cv;
                }
            }
        i32 t = o.type;
        if (t == (i32)UXR_T_BUTTON)
            {
            UXButton* b = new UXButton();
            b.setTitle(UXRsc.textOf(o));
            return (UXView*)b;
            }
        if (t == (i32)UXR_T_CHECKBOX)
            {
            UXCheckbox* c = new UXCheckbox();
            c.setTitle(UXRsc.textOf(o));
            c.setChecked((o.state & (i32)UXR_S_CHECKED) != (i32)0);
            return (UXView*)c;
            }
        if (t == (i32)UXR_T_RADIO)
            {
            UXRadioButton* r = new UXRadioButton();
            r.setTitle(UXRsc.textOf(o));
            r.setSelected((o.state & (i32)UXR_S_SELECTED) != (i32)0);
            return (UXView*)r;
            }
        if (t == (i32)UXR_T_STRING || t == (i32)UXR_T_TEXT || t == (i32)UXR_T_TITLE)
            {
            UXLabel* l = new UXLabel();
            l.setTitle(UXRsc.textOf(o));
            return (UXView*)l;
            }
        if (t == (i32)UXR_T_FIELD || t == (i32)UXR_T_FTEXT ||
            t == (i32)UXR_T_BOXTEXT || t == (i32)UXR_T_FBOXTEXT)
            {
            UXTextField* f = new UXTextField();
            if (o.ted != (UXRscTedinfo*)0)
                {
                f.setText(o.ted.text);
                }
            return (UXView*)f;
            }
        if (t == (i32)UXR_T_POPUP)
            {
            // A GEM popup's spec is its label; the menu behind it lives in a linked tree.  Showing
            // the control with its current value beats a hole in the form.
            // A form drawn without a label (its choices the app's to give) starts empty: an empty
            // item would be the one a later selectByTag(0) found, and the pop-up would show nothing.
            UXPopUpButton* p = new UXPopUpButton();
            u8* label = UXRsc.textOf(o);
            if (label[0] != (u8)0)
                {
                p.addItem(label, (i32)0);
                p.selectItem((i32)0);
                }
            return (UXView*)p;
            }
        if (t == (i32)UXR_T_BOX || t == (i32)UXR_T_BOXCHAR)
            {
            // A visible box with children reads as a group; an empty one is just a panel.
            UXGroupBox* g = new UXGroupBox();
            g.setTitle((u8*)"");
            return (UXView*)g;
            }
        // IBOX is an INVISIBLE box: a grouping rectangle with no chrome.
        if (t == (i32)UXR_T_IBOX)
            {
            return new UXView();
            }
        UXGroupBox* unknown = new UXGroupBox();
        unknown.setTitle(cls != (u8*)0 && cls[0] != (u8)0 ? cls : UXRsc.typeName(o.type));
        return (UXView*)unknown;
        }

    // The UXKit class viewFor makes for a GEM type: what a control is when nothing overrides it.
    static u8* defaultClassFor(i32 t)
        {
        if (t == (i32)UXR_T_BUTTON)
            {
            return (u8*)"UXButton";
            }
        if (t == (i32)UXR_T_CHECKBOX)
            {
            return (u8*)"UXCheckbox";
            }
        if (t == (i32)UXR_T_RADIO)
            {
            return (u8*)"UXRadioButton";
            }
        if (t == (i32)UXR_T_STRING || t == (i32)UXR_T_TEXT || t == (i32)UXR_T_TITLE)
            {
            return (u8*)"UXLabel";
            }
        if (t == (i32)UXR_T_FIELD || t == (i32)UXR_T_FTEXT || t == (i32)UXR_T_BOXTEXT || t == (i32)UXR_T_FBOXTEXT)
            {
            return (u8*)"UXTextField";
            }
        if (t == (i32)UXR_T_POPUP)
            {
            return (u8*)"UXPopUpButton";
            }
        if (t == (i32)UXR_T_BOX || t == (i32)UXR_T_BOXCHAR)
            {
            return (u8*)"UXGroupBox";
            }
        return (u8*)"UXView";
        }

    // A short name for a type, for placeholders and the designer's outline.
    static u8* typeName(i32 t)
        {
        if (t == (i32)UXR_T_BOX)
            {
            return (u8*)"box";
            }
        if (t == (i32)UXR_T_TEXT)
            {
            return (u8*)"text";
            }
        if (t == (i32)UXR_T_BOXTEXT)
            {
            return (u8*)"boxtext";
            }
        if (t == (i32)UXR_T_IMAGE)
            {
            return (u8*)"image";
            }
        if (t == (i32)UXR_T_USERDEF)
            {
            return (u8*)"userdef";
            }
        if (t == (i32)UXR_T_IBOX)
            {
            return (u8*)"ibox";
            }
        if (t == (i32)UXR_T_BUTTON)
            {
            return (u8*)"button";
            }
        if (t == (i32)UXR_T_BOXCHAR)
            {
            return (u8*)"boxchar";
            }
        if (t == (i32)UXR_T_STRING)
            {
            return (u8*)"string";
            }
        if (t == (i32)UXR_T_FTEXT)
            {
            return (u8*)"ftext";
            }
        if (t == (i32)UXR_T_FBOXTEXT)
            {
            return (u8*)"fboxtext";
            }
        if (t == (i32)UXR_T_ICON)
            {
            return (u8*)"icon";
            }
        if (t == (i32)UXR_T_TITLE)
            {
            return (u8*)"title";
            }
        if (t == (i32)UXR_T_CICONBLK)
            {
            return (u8*)"ciconblk";
            }
        if (t == (i32)UXR_T_CHECKBOX)
            {
            return (u8*)"checkbox";
            }
        if (t == (i32)UXR_T_RADIO)
            {
            return (u8*)"radio";
            }
        if (t == (i32)UXR_T_POPUP)
            {
            return (u8*)"popup";
            }
        if (t == (i32)UXR_T_FIELD)
            {
            return (u8*)"field";
            }
        if (t == (i32)UXR_T_CICON)
            {
            return (u8*)"cicon";
            }
        return (u8*)"?";
        }

    // Push an object's STATE into the widget realized for it.
    //
    // ONE place, called both when a form is first realized and after every
    // edit.  It used to be three -- widgetFor set the toggles at creation,
    // realizeInto did enabled/hidden, and the controller's edit path did its
    // own subset -- and each time a property was added the three drifted a
    // little further.  That is how "Hidden" reached the model and never the
    // screen, and then how "Selected" on a radio did the same: the code that
    // built a form knew about it and the code that edited one did not.
    //
    // Adding a property now means adding it HERE, and both paths get it.
    static void applyState(UXView* w, UXRscObject* o)
        {
        if (w == (UXView*)0 || o == (UXRscObject*)0)
            {
            return;
            }
        w.setEnabled((o.state & (i32)UXR_S_DISABLED) == (i32)0);
        w.setHidden((o.flags & (i32)UXR_F_HIDETREE) != (i32)0);
        // Text alignment, straight through: UX_ALIGN_* is numbered to match
        // GEM's te_just, so there is nothing to convert.  It used to need a
        // three-way map, which is one more thing that can be got backwards --
        // and getting it backwards swaps RIGHT and CENTRE, which looks nearly
        // correct and would write the wrong value into every .rsc Rocks saved.
        if (o.ted != (UXRscTedinfo*)0)
            { ((UXControl* ?)w).setAlignment(o.ted.just);
            }
        i32 k = (i32)w.kind();
        if (k == (i32)UXKindCheckbox)
            {
            ((UXCheckbox* ?)w).setChecked((o.state & (i32)UXR_S_CHECKED) != (i32)0);
            }
        else if (k == (i32)UXKindRadio)
            {
            ((UXRadioButton* ?)w).setSelected((o.state & (i32)UXR_S_SELECTED) != (i32)0);
            }
        }

    // Push an object's text into the widget already realized for it.  The
    // alternative — rebuild the widget — would destroy the control the
    // designer is typing into, along with the keyboard focus.
    static void applyText(UXView* w, UXRscObject* o)
        {
        u8* t = UXRsc.textOf(o);
        i32 k = (i32)w.kind();
        if (k == (i32)UXKindField)
            { ((UXTextField* ?)w).setText(t);
            return;
            }
        if (k == (i32)UXKindButton || k == (i32)UXKindLabel ||
            k == (i32)UXKindCheckbox || k == (i32)UXKindRadio)
            {
            ((UXControl* ?)w).setTitle(t);
            }
        }

    static u8* textOf(UXRscObject* o)
        {
        if (o.text != (u8*)0)
            {
            return o.text;
            }
        if (o.ted != (UXRscTedinfo*)0 && o.ted.text != (u8*)0)
            {
            return o.ted.text;
            }
        return (u8*)"";
        }
    
    // ---- JSON forms: the placement rules at load --------------------------------------------------
    // Each view with a "layout" attribute (its rules, as JSON: UXRSC-JSON.md §3) is placed by them,
    // against this platform's natural sizes (UXMetrics' standard heights and minimum widths, the
    // text's real width) and spacing scale, and given the autoresize mask its rules imply so a resize
    // keeps it in place.  A form with no rules (drawn in Rocks) keeps its frames.
    static void applyRules(UXRscDoc* doc, UXRscInstance* ni, i32 themeBit)
        {
        if (ni.tree == (UXRscTree*)0 || ni.root == (UXView*)0)
            {
            return;
            }
        UXRscLayoutItem* root = new UXRscLayoutItem();
        UXRect rf = ni.root.frame();
        root.w = (i32)rf.w;
        root.h = (i32)rf.h;
        Array<UXView>* placed = new Array(); // parallel to the items made, for the frames after
        Array<UXRscLayoutItem>* made = new Array();
        bool any = UXRsc.ruleItems(doc, ni, themeBit, ni.tree.root, root, placed, made);
        if (!any)
            {
            return;
            }
        UXRscLayout* l = new UXRscLayout();
        i32 ff = gDriver.formFactorClass();
        l.metrics.standard = UXMetrics.rowSpacingFor(ff);
        l.metrics.small = l.metrics.standard / (i32)2;
        l.metrics.large = UXMetrics.gutterFor(ff) + l.metrics.standard;
        l.measure(root);
        l.layout(root);
        for (u32 i = (u32)0; i < made.count(); i = i + (u32)1)
            {
            UXRscLayoutItem* it = (UXRscLayoutItem* ?)made.get(i);
            UXView* v = (UXView* ?)placed.get(i);
            v.setFrame(UXGeom.make((i16)it.x, (i16)it.y, (i16)it.w, (i16)it.h));
            v.setAutoresizeMask(UXRsc.maskFromRules(it.rules));
            }
        }
    // A JSON form's views with "hidden": true are hidden as it loads, so the layout (now and on each
    // relayout) reads hidden from the views.
    // "accessibilityRole": button, text, image, heading, alert, group, or other words (a custom role
    // described by them, "security badge").
    static void applyRole(UXView* v, u8* name)
        {
        String* n = String.withCString(name);
        if (n.equals(String.withCString("button"))) { v.setAccessibilityRole((i32)UX_ROLE_BUTTON); return; }
        if (n.equals(String.withCString("text"))) { v.setAccessibilityRole((i32)UX_ROLE_TEXT); return; }
        if (n.equals(String.withCString("image"))) { v.setAccessibilityRole((i32)UX_ROLE_IMAGE); return; }
        if (n.equals(String.withCString("heading"))) { v.setAccessibilityRole((i32)UX_ROLE_HEADING); return; }
        if (n.equals(String.withCString("alert"))) { v.setAccessibilityRole((i32)UX_ROLE_ALERT); return; }
        if (n.equals(String.withCString("group"))) { v.setAccessibilityRole((i32)UX_ROLE_GROUP); return; }
        v.setAccessibilityRoleDescription(name);
        }
    // A disclosure's "reveals": the view it shows and hides, or several, by id, separated by commas (a
    // JSON list of ids works too); "expanded": true starts it open.  ("target" is an action's receiver.)  Its targets start shown or hidden to
    // match, and a toggle lays the form out again.
    static void applyDisclosures(UXRscDoc* doc, UXRscInstance* ni, i32 themeBit)
        {
        for (u32 i = (u32)0; i < ni.objs.count(); i = i + (u32)1)
            {
            UXRscObject* o = (UXRscObject* ?)ni.objs.get(i);
            UXDisclosure* d = (UXDisclosure* ?)(Object*)ni.views.get(i);
            if (d == (UXDisclosure*)0)
                {
                continue;
                }
            u8* ex = doc.attrIn(ni.formId, o.logicalId, themeBit, (u8*)"expanded");
            d.expanded = ex != (u8*)0 && (UXRscDoc.seq(ex, (u8*)"true") || UXRscDoc.seq(ex, (u8*)"1"));
            d.setAccessibilityValue(d.expanded ? (u8*)"expanded" : (u8*)"collapsed");
            u8* tg = doc.attrIn(ni.formId, o.logicalId, themeBit, (u8*)"reveals");
            if (tg != (u8*)0)
                {
                // the ids: anything but letters, digits, '_', '-' and '.' separates them
                u8 id[128];
                i32 n = (i32)0;
                for (i32 k = (i32)0; ; k = k + (i32)1)
                    {
                    u8 c = tg[k];
                    bool part = (c >= (u8)97 && c <= (u8)122) || (c >= (u8)65 && c <= (u8)90) || (c >= (u8)48 && c <= (u8)57) ||
                                c == (u8)95 || c == (u8)45 || c == (u8)46;
                    if (part && n < (i32)127)
                        {
                        id[n] = c;
                        n = n + (i32)1;
                        }
                    else if (n > (i32)0)
                        {
                        id[n] = (u8)0;
                        for (u32 j = (u32)0; j < ni.objs.count(); j = j + (u32)1)
                            {
                            UXRscObject* t = (UXRscObject* ?)ni.objs.get(j);
                            if (t.name != (u8*)0 && UXRscDoc.seq(t.name, &id[(i32)0]))
                                {
                                d.addTarget((UXView* ?)ni.views.get(j));
                                break;
                                }
                            }
                        n = (i32)0;
                        }
                    if (c == (u8)0)
                        {
                        break;
                        }
                    }
                }
            d.onLayout = &ni.relayout;
            }
        }
    // "labelFor": "id" on a label: the view it names reads with the label's words, and the label is not
    // read on its own (UXControl.labelFor).  An id the form does not have is left alone.
    static void applyLabelFor(UXRscDoc* doc, UXRscInstance* ni, i32 themeBit)
        {
        for (u32 i = (u32)0; i < ni.objs.count(); i = i + (u32)1)
            {
            UXRscObject* o = (UXRscObject* ?)ni.objs.get(i);
            UXControl* lab = (UXControl* ?)(Object*)ni.views.get(i);
            u8* target = lab != (UXControl*)0 ? doc.attrIn(ni.formId, o.logicalId, themeBit, (u8*)"labelFor") : (u8*)0;
            if (target == (u8*)0)
                {
                continue;
                }
            for (u32 j = (u32)0; j < ni.objs.count(); j = j + (u32)1)
                {
                UXRscObject* t = (UXRscObject* ?)ni.objs.get(j);
                if (t.name != (u8*)0 && String.withCString(t.name).equals(String.withCString(target)))
                    {
                    lab.labelFor((UXView* ?)ni.views.get(j));
                    break;
                    }
                }
            }
        }
    // whether the form carries placement rules (a JSON form)
    static bool hasRules(UXRscDoc* doc, UXRscInstance* ni, i32 themeBit)
        {
        for (u32 i = (u32)0; i < ni.objs.count(); i = i + (u32)1)
            {
            UXRscObject* o = (UXRscObject* ?)ni.objs.get(i);
            if (doc.attrIn(ni.formId, o.logicalId, themeBit, (u8*)"layout") != (u8*)0)
                {
                return true;
                }
            }
        return false;
        }
    static void applyHiddenRules(UXRscDoc* doc, UXRscInstance* ni, i32 themeBit)
        {
        for (u32 i = (u32)0; i < ni.objs.count(); i = i + (u32)1)
            {
            UXRscObject* o = (UXRscObject* ?)ni.objs.get(i);
            UXView* v = (UXView* ?)ni.views.get(i);
            u8* lay = doc.attrIn(ni.formId, o.logicalId, themeBit, (u8*)"layout");
            if (v == (UXView*)0 || lay == (u8*)0)
                {
                continue;
                }
            Map* rules = (Map*)0;
            try
                {
                rules = (Map* ?)JSON.parse(String.withCString(lay));
                }
            catch (JSONError e)
                {
                rules = (Map*)0;
                }
            Number* hid = rules != (Map*)0 ? (Number* ?)rules.get(String.withCString("hidden")) : (Number*)0;
            if (hid != (Number*)0 && hid.asBool())
                {
                v.setHidden(true);
                }
            }
        }
    static i32 viewIndex(UXRscInstance* ni, UXRscObject* o)
        {
        for (u32 i = (u32)0; i < ni.objs.count(); i = i + (u32)1)
            {
            if ((UXRscObject* ?)ni.objs.get(i) == o)
                {
                return (i32)i;
                }
            }
        return (i32)-1;
        }
    // The layout items for `parent`'s children (and theirs): true when any had rules.
    static bool ruleItems(UXRscDoc* doc, UXRscInstance* ni, i32 themeBit, UXRscObject* parent, UXRscLayoutItem* into,
                          Array<UXView>* placed, Array<UXRscLayoutItem>* made)
        {
        bool any = false;
        for (i32 i = (i32)0; i < parent.childCount(); i = i + (i32)1)
            {
            UXRscObject* o = parent.childAt(i);
            i32 vi = UXRsc.viewIndex(ni, o);
            UXView* v = vi >= (i32)0 ? (UXView* ?)ni.views.get((u32)vi) : (UXView*)0;
            u8* lay = doc.attrIn(ni.formId, o.logicalId, themeBit, (u8*)"layout");
            if (v == (UXView*)0 || lay == (u8*)0)
                {
                continue;
                }
            Map* rules = (Map*)0;
            try
                {
                rules = (Map* ?)JSON.parse(String.withCString(lay));
                }
            catch (JSONError e)
                {
                rules = (Map*)0;
                }
            if (rules == (Map*)0)
                {
                continue;
                }
            any = true;
            UXRscLayoutItem* it = new UXRscLayoutItem();
            it.id = String.withCString(o.name != (u8*)0 ? o.name : (u8*)"");
            it.cls = String.withCString(v.className().cString());
            it.rules = rules;
            it.hidden = v.isHidden(); // as the view is now (the form's own set at load; code's since)
            u8* shown = doc.attrIn(ni.formId, o.logicalId, themeBit, (u8*)"text");
            if (shown == (u8*)0)
                {
                shown = doc.attrIn(ni.formId, o.logicalId, themeBit, (u8*)"title");
                }
            u8* txt = shown != (u8*)0 ? UXRsc.shownText(shown).cString() : UXRsc.textOf(o);
            // a button's or label's title as it is now: code may have changed it since the load, and
            // relayout() measures what shows
            UXControl* tc = (UXControl* ?)(Object*)v;
            i32 tk = (i32)v.kind();
            if (tc != (UXControl*)0 && tc.title != (u8*)0 &&
                (tk == (i32)UXKindButton || tk == (i32)UXKindLabel || tk == (i32)UXKindCheckbox || tk == (i32)UXKindRadio))
                {
                txt = tc.title;
                }
            UXRsc.naturalSize(v, o, txt, &it.natW, &it.natH);
            Number* wrap = (Number* ?)rules.get(String.withCString("wrap"));
            if (wrap != (Number*)0 && wrap.asBool())
                {
                it.text = String.withCString(txt != (u8*)0 ? txt : (u8*)"");
                it.heightForWidth = &uxRscWrapHeight;
                UXLabel* wl = (UXLabel* ?)(Object*)v;
                if (wl != (UXLabel*)0)
                    {
                    wl.setWraps(true);
                    it.textStyle = wl.textStyle;
                    }
                }
            else if (v.preferredHeightFor((i32)it.natW) > (i32)0)
                {
                // a view whose height follows its width (a token field's lines of chips, a banner):
                // laid out at the height it wants at the width it gets
                it.view = (Object*)v;
                it.heightForWidth = &uxRscViewHeight;
                }
            into.children.add(it);
            placed.add(v);
            made.add(it);
            UXRsc.ruleItems(doc, ni, themeBit, o, it, placed, made);
            }
        return any;
        }
    // "title", "headline", "caption" or "body" (anything else) as a UX_TEXT_ style.
    static i32 textStyleNamed(u8* raw)
        {
        String* n = String.withCString(raw);
        if (n.equals(String.withCString("title")))
            {
            return (i32)UX_TEXT_TITLE;
            }
        if (n.equals(String.withCString("headline")))
            {
            return (i32)UX_TEXT_HEADLINE;
            }
        if (n.equals(String.withCString("caption")))
            {
            return (i32)UX_TEXT_CAPTION;
            }
        return (i32)UX_TEXT_BODY;
        }
    // The point size a label's style draws at here (desktop sizes, or a tablet's and phone's).
    static i32 labelTextSize(i32 style)
        {
        i32 f = gDriver.formFactorClass();
        return UXLabel.textSize(style, f == (i32)UX_FORM_TABLET || f == (i32)UX_FORM_PHONE);
        }
    // A control's natural size on this platform: its kind's standard height, and the wider of its
    // minimum width and its text (with the control's padding).  A view of no standard kind keeps the
    // size it was compiled at.
    static void naturalSize(UXView* v, UXRscObject* o, u8* text, i32* w, i32* h)
        {
        i32 kind = (i32)v.kind();
        *w = o.w > (i32)0 ? o.w : (i32)100;
        *h = o.h > (i32)0 ? o.h : (i32)28;
        // a disclosure is drawn: its triangle (18) and its label, measured here at the size it draws
        if ((UXDisclosure* ?)(Object*)v != (UXDisclosure*)0)
            {
            *w = (text != (u8*)0 && text[0] != (u8)0 ? gDriver.textWidth(text, (i32)13) : (i32)0) + (i32)22;
            *h = *h > (i32)20 ? *h : (i32)20;
            return;
            }
        if (kind == (i32)UXKindView || kind == (i32)UXKindBox)
            {
            return;
            }
        i32 tw = text != (u8*)0 && text[0] != (u8)0 ? gDriver.textWidth(text, (i32)13) : (i32)0;
        i32 pad = (i32)0;
        if (kind == (i32)UXKindButton || kind == (i32)UXKindPopup)
            {
            pad = (i32)32;
            }
        else if (kind == (i32)UXKindCheckbox || kind == (i32)UXKindRadio)
            {
            pad = (i32)24;
            }
        else if (kind == (i32)UXKindLabel)
            {
            pad = (i32)6; // a native label's insets: without them its text is cut to "..."
            }
        i32 minW = kind == (i32)UXKindLabel ? (i32)0 : UXMetrics.minWidth(kind);
        *w = tw + pad > minW ? tw + pad : minW;
        // the platform's own width for a native control, where it draws it in its own font (iOS's
        // buttons are 17 pt with their own insets: measured at 13 pt they wrapped mid-word)
        callback nw i32(i32 kind, u8* text) = &gDriver.controlNaturalWidth;
        if (nw) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            if (text != (u8*)0 && text[0] != (u8)0 && kind == (i32)UXKindButton)
                {
                i32 pw = nw(kind, text);
                UXButton* qb = (UXButton* ?)(Object*)v;
                callback qw i32(u8* text) = &gDriver.quietButtonNaturalWidth;
                if (qb != (UXButton*)0 && qb.quiet && qw)
                    {
                    pw = qw(text);
                    }
                if (pw > (i32)0)
                    {
                    *w = pw > minW ? pw : minW;
                    }
                }
            }
        *h = UXMetrics.stdHeight(kind);
        // a label in a style other than body: its text measured at the style's size, a line of it high
        UXLabel* lab = (UXLabel* ?)(Object*)v;
        if (lab != (UXLabel*)0 && lab.textStyle != (i32)UX_TEXT_BODY)
            {
            i32 sz = UXRsc.labelTextSize(lab.textStyle);
            *w = (text != (u8*)0 && text[0] != (u8)0 ? gDriver.textWidth(text, sz) : (i32)0) + pad;
            i32 lh = UXLabel.lineHeight(sz);
            *h = lh > *h ? lh : *h;
            }
        }
    // The autoresize mask a view's rules imply: an edge given is an edge kept.
    static i32 maskFromRules(Map* r)
        {
        i32 m = (i32)0;
        bool l = r.get(String.withCString("left")) != (Object*)0 || r.get(String.withCString("rightOf")) != (Object*)0 ||
                 r.get(String.withCString("alignLeft")) != (Object*)0;
        bool rt = r.get(String.withCString("right")) != (Object*)0 || r.get(String.withCString("leftOf")) != (Object*)0 ||
                  r.get(String.withCString("alignRight")) != (Object*)0;
        bool t = r.get(String.withCString("top")) != (Object*)0 || r.get(String.withCString("below")) != (Object*)0 ||
                 r.get(String.withCString("alignTop")) != (Object*)0;
        bool b = r.get(String.withCString("bottom")) != (Object*)0 || r.get(String.withCString("above")) != (Object*)0 ||
                 r.get(String.withCString("alignBottom")) != (Object*)0;
        String* wv = (String* ?)r.get(String.withCString("width"));
        String* hv = (String* ?)r.get(String.withCString("height"));
        if (l || (!rt && r.get(String.withCString("centreX")) == (Object*)0))
            {
            m = m | (i32)UX_ANCHOR_LEFT;
            }
        if (rt)
            {
            m = m | (i32)UX_ANCHOR_RIGHT;
            }
        if (t || (!b && r.get(String.withCString("centreY")) == (Object*)0))
            {
            m = m | (i32)UX_ANCHOR_TOP;
            }
        if (b)
            {
            m = m | (i32)UX_ANCHOR_BOTTOM;
            }
        if (wv != (String*)0 && wv.equals(String.withCString("fill")))
            {
            m = m | (i32)UX_FLEX_WIDTH;
            }
        if (hv != (String*)0 && hv.equals(String.withCString("fill")))
            {
            m = m | (i32)UX_FLEX_HEIGHT;
            }
        return m;
        }
    
    // ---- JSON forms: properties ----------------------------------------------------------------
    // A form's properties (attributes a JSON form wrote): text-like ones, a literal or a string key
    // ({ "key": "pairing.title" }, looked up in UXStrings), to the control's own setter; enabled; and
    // every other one to the view's setFormProperty when it takes them (UXFormProperties).  The
    // attributes Rocks writes (a slider's range and the like) are applyAttrs' own.
    static bool ownAttr(String* k)
        {
        u8* keys[10];
        keys[0] = (u8*)"layout"; keys[1] = (u8*)"min"; keys[2] = (u8*)"max"; keys[3] = (u8*)"value"; keys[4] = (u8*)"step";
        keys[5] = (u8*)"total"; keys[6] = (u8*)"completed"; keys[7] = (u8*)"segments"; keys[8] = (u8*)"selected";
        keys[9] = (u8*)"autoresize";
        for (i32 i = (i32)0; i < (i32)10; i = i + (i32)1)
            {
            if (k.equals(String.withCString(keys[i])))
                {
                return true;
                }
            }
        return false;
        }
    // An attribute's text as the string it shows: a { "key": ... } looked up, else the text itself.
    // "id=Name|id=Name": a search field's scopes, in order (a part without "=" is its own name)
    static void searchScopes(UXSearchField* f, u8* raw)
        {
        String* all = String.withCString(raw);
        u8* s = all.cString();
        i32 i = (i32)0;
        while (s[i] != (u8)0)
            {
            i32 a = i;
            while (s[i] != (u8)0 && s[i] != (u8)124)
                {
                i = i + (i32)1;
                }
            String* part = UXSearchField.trimmedSlice(s, a, i);
            u8* p = part.cString();
            i32 eq = (i32)0;
            while (p[eq] != (u8)0 && p[eq] != (u8)61)
                {
                eq = eq + (i32)1;
                }
            if (p[0] != (u8)0)
                {
                if (p[eq] == (u8)61)
                    {
                    f.addScope(UXSearchField.trimmedSlice(p, (i32)0, eq).cString(),
                               UXSearchField.trimmedSlice(p, eq + (i32)1, UXSearchField.len(p)).cString());
                    }
                else
                    {
                    f.addScope(p, p);
                    }
                }
            if (s[i] == (u8)124)
                {
                i = i + (i32)1;
                }
            }
        }
    static String* shownText(u8* raw)
        {
        if (raw != (u8*)0 && raw[0] == (u8)123)
            {
            Map* m = (Map*)0;
            try
                {
                m = (Map* ?)JSON.parse(String.withCString(raw));
                }
            catch (JSONError e)
                {
                m = (Map*)0;
                }
            String* key = m != (Map*)0 ? (String* ?)m.get(String.withCString("key")) : (String*)0;
            if (key != (String*)0)
                {
                return UXStrings.text(key.cString());
                }
            }
        return String.withCString(raw != (u8*)0 ? raw : (u8*)"");
        }
    static void applyFormProperties(UXView* v, UXRscDoc* doc, i32 formId, i32 logicalId, i32 theme)
        {
        Array<String>* keys = new Array();
        for (u32 i = (u32)0; i < doc.attrs.count(); i = i + (u32)1)
            {
            UXRscAttr* a = (UXRscAttr* ?)doc.attrs.get(i);
            if (a.formId != formId || a.logicalId != logicalId)
                {
                continue;
                }
            String* k = String.withCString(a.key);
            bool seen = false;
            for (u32 j = (u32)0; j < keys.count(); j = j + (u32)1)
                {
                seen = seen || ((String* ?)keys.get(j)).equals(k);
                }
            if (!seen && !UXRsc.ownAttr(k))
                {
                keys.add(k);
                }
            }
        UXControl* ctl = (UXControl* ?)(Object*)v;
        UXTextField* tf = (UXTextField* ?)(Object*)v;
        UXFormProperties* fp = (UXFormProperties* ?)(Object*)v;
        for (u32 j = (u32)0; j < keys.count(); j = j + (u32)1)
            {
            String* k = (String* ?)keys.get(j);
            u8* raw = doc.attrIn(formId, logicalId, theme, k.cString());
            if (raw == (u8*)0)
                {
                continue;
                }
            bool isText = k.equals(String.withCString("text")) || k.equals(String.withCString("title"));
            if (isText && tf != (UXTextField*)0)
                {
                tf.setText(UXRsc.shownText(raw).cString());
                continue;
                }
            if (isText && ctl != (UXControl*)0)
                {
                ctl.setTitle(UXRsc.shownText(raw).cString());
                continue;
                }
            if (k.equals(String.withCString("placeholder")) && tf != (UXTextField*)0)
                {
                tf.setPlaceholder(UXRsc.shownText(raw).cString());
                continue;
                }
            // a search field: its placeholder, and its scopes as "id=Name|id=Name" (the owner may add them in code)
            UXSearchField* sfd = (UXSearchField* ?)v;
            if (sfd != (UXSearchField*)0 && k.equals(String.withCString("placeholder")))
                {
                sfd.setPlaceholder(UXRsc.shownText(raw).cString());
                continue;
                }
            if (sfd != (UXSearchField*)0 && k.equals(String.withCString("scopes")))
                {
                UXRsc.searchScopes(sfd, raw);
                continue;
                }
            if (k.equals(String.withCString("enabled")))
                {
                v.setEnabled(!String.withCString(raw).equals(String.withCString("false")));
                continue;
                }
            if ((k.equals(String.withCString("align")) || k.equals(String.withCString("textAlign"))) && ctl != (UXControl*)0)
                {
                String* a = String.withCString(raw);
                ctl.setAlignment(a.equals(String.withCString("centre")) || a.equals(String.withCString("center")) ? (i32)UX_ALIGN_CENTER
                                 : (a.equals(String.withCString("right")) ? (i32)UX_ALIGN_RIGHT : (i32)UX_ALIGN_LEFT));
                continue;
                }
            UXLabel* lab = (UXLabel* ?)(Object*)v;
            if (k.equals(String.withCString("style")) && lab != (UXLabel*)0)
                {
                lab.setTextStyle(UXRsc.textStyleNamed(raw));
                continue;
                }
            if (k.equals(String.withCString("secure")) && tf != (UXTextField*)0)
                {
                tf.setSecure(String.withCString(raw).equals(String.withCString("true")));
                continue;
                }
            UXButton* qbtn = (UXButton* ?)(Object*)v;
            if (k.equals(String.withCString("quiet")) && qbtn != (UXButton*)0)
                {
                qbtn.setQuiet(String.withCString(raw).equals(String.withCString("true")));
                continue;
                }
            if (k.equals(String.withCString("default")) && ctl != (UXControl*)0 && String.withCString(raw).equals(String.withCString("true")))
                {
                gUXRscDefault = ctl; // the load hands it back as ni.defaultButton
                continue;
                }
            // accessibility (UXView): words a screen reader says, a role, left out, read out when shown
            if (k.equals(String.withCString("accessibilityLabel")))
                {
                v.setAccessibilityLabel(UXRsc.shownText(raw).cString());
                continue;
                }
            if (k.equals(String.withCString("accessibilityHint")))
                {
                v.setAccessibilityHint(UXRsc.shownText(raw).cString());
                continue;
                }
            if (k.equals(String.withCString("accessibilityRole")))
                {
                UXRsc.applyRole(v, UXRsc.shownText(raw).cString());
                continue;
                }
            if (k.equals(String.withCString("accessibilityHidden")))
                {
                v.setAccessibilityHidden(String.withCString(raw).equals(String.withCString("true")));
                continue;
                }
            // true, "onAppear" or "onChange": a live view is read out on both
            if (k.equals(String.withCString("announce")))
                {
                String* an = String.withCString(raw);
                v.setAccessibilityLive(an.equals(String.withCString("true")) || an.equals(String.withCString("onAppear")) ||
                                       an.equals(String.withCString("onChange")));
                continue;
                }
            // a table's or an outline's stripes: "alternatingRows": false for none
            if (k.equals(String.withCString("alternatingRows")))
                {
                UXTableView* atv = (UXTableView* ?)(Object*)v;
                if (atv != (UXTableView*)0)
                    {
                    atv.setAlternatingRows(!String.withCString(raw).equals(String.withCString("false")));
                    }
                continue;
                }
            // text the platform must not learn from (a recovery phrase): UXTextField / UXTextView
            if (k.equals(String.withCString("sensitive")))
                {
                bool on = String.withCString(raw).equals(String.withCString("true"));
                UXTextView* stv = (UXTextView* ?)(Object*)v;
                if (tf != (UXTextField*)0)
                    {
                    tf.setSensitive(on);
                    }
                else if (stv != (UXTextView*)0)
                    {
                    stv.setSensitive(on);
                    }
                continue;
                }
            if (k.equals(String.withCString("labelFor")))
                {
                continue; // after every view is made: UXRsc.applyLabelFor
                }
            if (fp != (UXFormProperties*)0)
                {
                // a string key reaches the view as its text
                bool keyed = raw[0] == (u8)123 && String.withCString(raw).contains(String.withCString("\"key\""));
                fp.setFormProperty(k.cString(), keyed ? UXRsc.shownText(raw).cString() : raw);
                }
            }
        }
    }

// A view's own height at a width (UXView.preferredHeightFor).
i32 uxRscViewHeight(UXRscLayoutItem* it, i32 w)
    {
    UXView* v = (UXView* ?)it.view;
    return v != (UXView*)0 ? v.preferredHeightFor(w) : (i32)0;
    }

// A wrapped view's height at a width: its text broken to the width (as UXTextLayout breaks it, with the
// driver's glyph metrics), a label's standard line height a line.
i32 uxRscWrapHeight(UXRscLayoutItem* it, i32 w)
    {
    if (it.text == (String*)0 || it.text.byteLength() == (u32)0 || w <= (i32)8)
        {
        return (i32)0;
        }
    if (it.textStyle != (i32)UX_TEXT_BODY)
        {
        // a styled label: broken and spaced at its style's size, as the backends draw it
        i32 sz = UXRsc.labelTextSize(it.textStyle);
        Array<Range>* sl = UXLabel.linesOfWeight(it.text.cString(), w - (i32)6, sz, UXLabel.textWeight(it.textStyle), true);
        i32 sn = (i32)sl.count() > (i32)0 ? (i32)sl.count() : (i32)1;
        return sn * UXLabel.lineHeight(sz) + (i32)4;
        }
    Array<Range>* lines = UXTextLayout.wrapFont(it.text.cString(), (i16)(w - (i32)6), (i32)13);
    i32 n = (i32)lines.count() > (i32)0 ? (i32)lines.count() : (i32)1;
    i32 lh = UXMetrics.stdHeightFor((i32)UXKindLabel, gDriver.formFactorClass()) + (i32)1;
    return n * lh;
    }

