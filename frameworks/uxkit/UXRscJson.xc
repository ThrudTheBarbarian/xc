// UXRscJson.xc — a JSON form document (docs: UXRSC-JSON.md) to an rsc document, for uxrsc and
// tests.  Each form becomes a tree of rsc objects, one tree per theme, bonded by logical ids; each
// view's class picks its GEM type (a class with none is an IBOX with a class override); its placement
// rules are resolved at reference metrics into the classic frames, and kept in the view's "layout"
// attribute (compact JSON) for the loader to resolve again on the real platform; its other
// properties become attributes (strings as written, other values as compact JSON); outlets and
// actions become connections to the File's Owner.
//
// Errors carry the file, the line (from the JSONSource), the view's id and what to do.
#import "Foundation.xc"
#import "JSON.xc"
#import "UXRscModel.xc"
#import "UXRscLayout.xc"
#import "UXStrings.xc"

class UXRscJson : Object
    {
    String* path;          // for messages
    JSONSource* src;
    UXRscDoc* doc;
    UXRscLayout* layout;
    Array<String>* errors; // "file:line: what"
    Array<String>* keep;   // strings the objects point into, kept alive with the doc
    Array<Map>* formMaps;  // each form's JSON, for check --widths

    void init(void)
        {
        path = String.withCString("form.json");
        src = (JSONSource*)0;
        doc = new UXRscDoc();
        layout = new UXRscLayout();
        errors = new Array();
        keep = new Array();
        formMaps = new Array();
        }

    // ---- messages --------------------------------------------------------------------------------
    void fail(u32 line, String* id, u8* what, String* name)
        {
        String* e = path.copy();
        e.appendCString(":");
        e.append(String.withU32(line));
        e.appendCString(": ");
        if (id != (String*)0 && id.byteLength() > (u32)0)
            {
            e.append(id);
            e.appendCString(": ");
            }
        e.appendCString(what);
        if (name != (String*)0)
            {
            e.appendCString(" '");
            e.append(name);
            e.appendCString("'");
            }
        errors.add(e);
        }
    static String* S(u8* s)
        {
        return String.withCString(s);
        }
    u8* cs(String* s)
        {
        keep.add(s);
        return s.cString();
        }

    // ---- which keys are what ------------------------------------------------------------------------
    static bool isPlacement(String* k)
        {
        u8* keys[36];
        keys[0] = (u8*)"left"; keys[1] = (u8*)"right"; keys[2] = (u8*)"top"; keys[3] = (u8*)"bottom";
        keys[4] = (u8*)"below"; keys[5] = (u8*)"above"; keys[6] = (u8*)"rightOf"; keys[7] = (u8*)"leftOf";
        keys[8] = (u8*)"gap"; keys[9] = (u8*)"centreX"; keys[10] = (u8*)"centreY"; keys[11] = (u8*)"alignLeft";
        keys[12] = (u8*)"alignRight"; keys[13] = (u8*)"alignTop"; keys[14] = (u8*)"alignBottom"; keys[15] = (u8*)"alignBaseline";
        keys[16] = (u8*)"width"; keys[17] = (u8*)"height"; keys[18] = (u8*)"minWidth"; keys[19] = (u8*)"maxWidth";
        keys[20] = (u8*)"minHeight"; keys[21] = (u8*)"maxHeight"; keys[22] = (u8*)"wrap"; keys[23] = (u8*)"grow";
        keys[24] = (u8*)"axis"; keys[25] = (u8*)"spacing"; keys[26] = (u8*)"align"; keys[27] = (u8*)"distribute";
        keys[28] = (u8*)"padding"; keys[29] = (u8*)"hidden"; keys[30] = (u8*)"span"; keys[31] = (u8*)"stack";
        keys[32] = (u8*)"labelAlign"; keys[33] = (u8*)"columnGap"; keys[34] = (u8*)"columns"; keys[35] = (u8*)"order";
        for (i32 i = (i32)0; i < (i32)36; i = i + (i32)1)
            {
            if (k.equals(String.withCString(keys[i])))
                {
                return true;
                }
            }
        return false;
        }
    static bool isStructural(String* k)
        {
        return k.equals(UXRscJson.S((u8*)"id")) || k.equals(UXRscJson.S((u8*)"class")) || k.equals(UXRscJson.S((u8*)"views")) ||
               k.equals(UXRscJson.S((u8*)"action")) || k.equals(UXRscJson.S((u8*)"target")) || k.equals(UXRscJson.S((u8*)"omit"));
        }
    // The GEM type a class is written as (0 = an IBOX carrying a class override).
    static i32 typeFor(String* cls)
        {
        if (cls.equals(UXRscJson.S((u8*)"UXButton")))
            {
            return (i32)UXR_T_BUTTON;
            }
        if (cls.equals(UXRscJson.S((u8*)"UXLabel")))
            {
            return (i32)UXR_T_STRING;
            }
        if (cls.equals(UXRscJson.S((u8*)"UXTextField")))
            {
            return (i32)UXR_T_FIELD;
            }
        if (cls.equals(UXRscJson.S((u8*)"UXCheckbox")))
            {
            return (i32)UXR_T_CHECKBOX;
            }
        if (cls.equals(UXRscJson.S((u8*)"UXRadioButton")))
            {
            return (i32)UXR_T_RADIO;
            }
        if (cls.equals(UXRscJson.S((u8*)"UXPopUpButton")))
            {
            return (i32)UXR_T_POPUP;
            }
        if (cls.equals(UXRscJson.S((u8*)"UXGroupBox")))
            {
            return (i32)UXR_T_BOX;
            }
        return (i32)UXR_T_IBOX;
        }
    // A natural size at reference metrics (the loader asks the real platform): text at 7 px a character.
    static i32 textLen(Map* v)
        {
        Object* t = v.get(UXRscJson.S((u8*)"text"));
        if (t == (Object*)0)
            {
            t = v.get(UXRscJson.S((u8*)"title"));
            }
        String* s = (String* ?)t;
        if (s != (String*)0)
            {
            return (i32)s.charCount();
            }
        Map* k = (Map* ?)t;
        if (k != (Map*)0)
            {
            // the key's text when a strings table is loaded (uxrsc --strings), else the key's own length
            String* key = (String* ?)k.get(UXRscJson.S((u8*)"key"));
            return key != (String*)0 ? (i32)UXStrings.text(key.cString()).charCount() : (i32)8;
            }
        return (i32)8;
        }
    static void naturalSize(String* cls, Map* v, i32* w, i32* h)
        {
        i32 tl = UXRscJson.textLen(v);
        *w = (i32)100;
        *h = (i32)28;
        if (cls.equals(UXRscJson.S((u8*)"UXButton")))
            {
            *w = tl * (i32)7 + (i32)32;
            }
        else if (cls.equals(UXRscJson.S((u8*)"UXLabel")))
            {
            *w = tl * (i32)7;
            *h = (i32)20;
            }
        else if (cls.equals(UXRscJson.S((u8*)"UXTextField")))
            {
            *w = (i32)160;
            }
        else if (cls.equals(UXRscJson.S((u8*)"UXCheckbox")) || cls.equals(UXRscJson.S((u8*)"UXRadioButton")))
            {
            *w = tl * (i32)7 + (i32)24;
            *h = (i32)20;
            }
        else if (cls.equals(UXRscJson.S((u8*)"UXDisclosure")))
            {
            *w = tl * (i32)7 + (i32)18;
            *h = (i32)20;
            }
        else if (cls.equals(UXRscJson.S((u8*)"UXPopUpButton")))
            {
            *w = (i32)120;
            }
        else if (cls.equals(UXRscJson.S((u8*)"UXQRScanner")))
            {
            *w = (i32)240;
            *h = (i32)240;
            }
        else if (cls.equals(UXRscJson.S((u8*)"UXQRView")))
            {
            *w = (i32)160;
            *h = (i32)160;
            }
        }
    // A value as attribute text: a string as it is, anything else as compact JSON.
    static String* attrText(Object* v)
        {
        String* s = (String* ?)v;
        if (s != (String*)0)
            {
            return s;
            }
        String* out = (String*)0;
        try
            {
            out = JSON.stringify(v);
            }
        catch (JSONError e)
            {
            out = String.withCString("");
            }
        return out;
        }

    // ---- the document ------------------------------------------------------------------------------
    // Compile `text` (the file at `p`, for messages).  The document is in `doc`; problems in `errors`.
    bool compile(String* text, String* p)
        {
        path = p;
        try
            {
            src = JSONSource.parse(text);
            }
        catch (JSONError e)
            {
            String* m = path.copy();
            m.appendCString(": ");
            m.append(e.message());
            errors.add(m);
            return false;
            }
        Map* top = (Map* ?)src.value();
        if (top == (Map*)0)
            {
            self.fail((u32)1, (String*)0, (u8*)"the document is a JSON object with \"uxrsc\" and \"forms\"", (String*)0);
            return false;
            }
        Number* ver = (Number* ?)top.get(UXRscJson.S((u8*)"uxrsc"));
        if (ver == (Number*)0 || ver.asI64() != (i64)1)
            {
            self.fail(src.line((Object*)top), (String*)0, (u8*)"\"uxrsc\": 1 is the format version this compiler reads", (String*)0);
            }
        Array* forms = (Array* ?)top.get(UXRscJson.S((u8*)"forms"));
        if (forms == (Array*)0)
            {
            self.fail(src.line((Object*)top), (String*)0, (u8*)"no \"forms\" array", (String*)0);
            return false;
            }
        for (u32 i = (u32)0; i < forms.count(); i = i + (u32)1)
            {
            Map* f = (Map* ?)forms.get(i);
            if (f == (Map*)0)
                {
                self.fail(src.lineOf((Object*)forms, i), (String*)0, (u8*)"a form is an object", (String*)0);
                continue;
                }
            formMaps.add(f);
            self.compileForm(f);
            }
        return errors.count() == (u32)0;
        }

    // One form: its base tree (theme "any"), then a tree per theme.
    void compileForm(Map* f)
        {
        String* name = (String* ?)f.get(UXRscJson.S((u8*)"form"));
        if (name == (String*)0)
            {
            self.fail(src.line((Object*)f), (String*)0, (u8*)"a form needs \"form\": its name", (String*)0);
            name = UXRscJson.S((u8*)"FORM");
            }
        String* owner = (String* ?)f.get(UXRscJson.S((u8*)"owner"));
        if (owner != (String*)0)
            {
            doc.ownerClass = self.cs(owner);
            }
        i32 fw = UXRscLayout.isNum(f.get(UXRscJson.S((u8*)"width"))) ? UXRscLayout.num(f.get(UXRscJson.S((u8*)"width"))) : (i32)480;
        i32 fh = UXRscLayout.isNum(f.get(UXRscJson.S((u8*)"height"))) ? UXRscLayout.num(f.get(UXRscJson.S((u8*)"height"))) : (i32)360;
        Array* views = (Array* ?)f.get(UXRscJson.S((u8*)"views"));
        if (views == (Array*)0)
            {
            self.fail(src.line((Object*)f), name, (u8*)"no \"views\" array", (String*)0);
            return;
            }
        // the base tree, and the form that holds its layouts
        UXRscTree* t = new UXRscTree();
        t.setNameJoined(self.cs(name), (u8*)"");
        t.root = UXRscObject.make((i32)UXR_T_IBOX, (i32)0, (i32)0, fw, fh);
        doc.addTree(t);
        UXRscForm* form = new UXRscForm();
        form.formId = doc.indexOfTree(t);
        form.name = t.name;
        UXRscVariant* base = new UXRscVariant();
        // The base layout is the desktop's, as a form drawn in Rocks has it, so the loader's chain
        // (desktop, tablet, phone, any: UXNB-V2 §1) finds it from every device that has no theme of its
        // own.  A form with a "desktop" theme keeps its base as the any layout under it.
        Map* th = (Map* ?)f.get(UXRscJson.S((u8*)"themes"));
        bool ownDesktop = th != (Map*)0 && th.get(UXRscJson.S((u8*)"desktop")) != (Object*)0;
        base.klass = ownDesktop ? (i32)UXR_V_ANY : (i32)UXR_V_DESKTOP;
        base.tree = t;
        form.variants.add(base);
        doc.forms.add(form);
        Map* ids = new Map(); // id -> the view's JSON object, to find a view's line
        i32 nextId = (i32)1;
        self.buildViews(t.root, views, form.formId, ids, &nextId);
        // where the classic tree puts them: the rules at reference metrics
        self.place(t.root, views, (Map*)0, fw, fh, name);
        // outlets and actions
        self.connections(f, form.formId, ids);
        // the themes
        Map* themes = (Map* ?)f.get(UXRscJson.S((u8*)"themes"));
        if (themes != (Map*)0)
            {
            for (u32 i = (u32)0; i < themes.count(); i = i + (u32)1)
                {
                String* key = (String* ?)themes.enumAt(i);
                self.compileTheme(form, t, views, ids, key, (Map* ?)themes.get(key), fw, fh, src.lineOfKey(themes, key));
                }
            }
        }

    // The views of a container, as rsc objects under `parent`.
    void buildViews(UXRscObject* parent, Array* views, i32 formId, Map* ids, i32* nextId)
        {
        for (u32 i = (u32)0; i < views.count(); i = i + (u32)1)
            {
            Map* v = (Map* ?)views.get(i);
            if (v == (Map*)0)
                {
                self.fail(src.lineOf((Object*)views, i), (String*)0, (u8*)"a view is an object", (String*)0);
                continue;
                }
            String* id = (String* ?)v.get(UXRscJson.S((u8*)"id"));
            if (id == (String*)0)
                {
                self.fail(src.line((Object*)v), (String*)0, (u8*)"a view needs an \"id\"", (String*)0);
                continue;
                }
            if (ids.get(id) != (Object*)0)
                {
                self.fail(src.lineOfKey(v, UXRscJson.S((u8*)"id")), id, (u8*)"a second view with the id", id);
                continue;
                }
            ids.set(id, (Object*)v);
            String* cls = (String* ?)v.get(UXRscJson.S((u8*)"class"));
            if (cls == (String*)0)
                {
                cls = UXRscJson.S((u8*)"UXView");
                }
            i32 type = UXRscJson.typeFor(cls);
            UXRscObject* o = UXRscObject.make(type, (i32)0, (i32)0, (i32)0, (i32)0);
            o.seedPayload();
            o.name = self.cs(id);
            o.logicalId = *nextId;
            *nextId = *nextId + (i32)1;
            parent.addChild(o);
            // the text a classic tree shows
            Object* tv = v.get(UXRscJson.S((u8*)"text"));
            if (tv == (Object*)0)
                {
                tv = v.get(UXRscJson.S((u8*)"title"));
                }
            String* text = (String* ?)tv;
            if (text != (String*)0)
                {
                if (o.ted != (UXRscTedinfo*)0)
                    {
                    o.ted.text = self.cs(text);
                    }
                else
                    {
                    o.text = self.cs(text);
                    }
                }
            // the attributes: every property but placement and structure, and the rules as one
            Map* rules = new Map();
            for (u32 k = (u32)0; k < v.count(); k = k + (u32)1)
                {
                String* key = (String* ?)v.enumAt(k);
                Object* val = v.get(key);
                if (UXRscJson.isStructural(key))
                    {
                    continue;
                    }
                // "align" is a stack's (across its axis); on anything else it is the text's alignment
                bool textAlign = key.equals(UXRscJson.S((u8*)"align")) && !cls.equals(UXRscJson.S((u8*)"UXStack"));
                if (UXRscJson.isPlacement(key) && !textAlign)
                    {
                    rules.set(key, val);
                    continue;
                    }
                doc.attrs.add(self.attr(formId, o.logicalId, (i32)UXR_ATTR_SHARED, key, val));
                }
            doc.attrs.add(self.attr(formId, o.logicalId, (i32)UXR_ATTR_SHARED, UXRscJson.S((u8*)"layout"), (Object*)rules));
            // the class, when the type does not say it
            if (!UXRscJson.defaultFor(type).equals(cls))
                {
                UXRscClassOverride* co = new UXRscClassOverride();
                co.view = UXRscRef.make((i32)UXR_REF_LOGICAL, formId, o.logicalId);
                co.cls = self.cs(cls);
                doc.classOverrides.add(co);
                }
            Array* kids = (Array* ?)v.get(UXRscJson.S((u8*)"views"));
            if (kids != (Array*)0)
                {
                o.holdsChildren = true;
                self.buildViews(o, kids, formId, ids, nextId);
                }
            }
        }
    static String* defaultFor(i32 type)
        {
        if (type == (i32)UXR_T_BUTTON)
            {
            return UXRscJson.S((u8*)"UXButton");
            }
        if (type == (i32)UXR_T_STRING)
            {
            return UXRscJson.S((u8*)"UXLabel");
            }
        if (type == (i32)UXR_T_FIELD)
            {
            return UXRscJson.S((u8*)"UXTextField");
            }
        if (type == (i32)UXR_T_CHECKBOX)
            {
            return UXRscJson.S((u8*)"UXCheckbox");
            }
        if (type == (i32)UXR_T_RADIO)
            {
            return UXRscJson.S((u8*)"UXRadioButton");
            }
        if (type == (i32)UXR_T_POPUP)
            {
            return UXRscJson.S((u8*)"UXPopUpButton");
            }
        if (type == (i32)UXR_T_BOX)
            {
            return UXRscJson.S((u8*)"UXGroupBox");
            }
        return UXRscJson.S((u8*)"UXView");
        }
    UXRscAttr* attr(i32 formId, i32 logicalId, i32 theme, String* key, Object* val)
        {
        UXRscAttr* a = new UXRscAttr();
        a.formId = formId;
        a.logicalId = logicalId;
        a.theme = theme;
        a.key = self.cs(key.copy());
        a.value = self.cs(UXRscJson.attrText(val).copy());
        return a;
        }

    // ---- placing -----------------------------------------------------------------------------------
    // The rsc objects under `parent` get the frames the rules give (with a theme's overrides merged,
    // when `over` is set), recursively.
    void place(UXRscObject* parent, Array* views, Map* over, i32 pw, i32 ph, String* formName)
        {
        UXRscLayoutItem* root = new UXRscLayoutItem();
        root.w = pw;
        root.h = ph;
        Map* byId = new Map(); // id -> the rsc object
        self.items(root, parent, views, over, byId);
        UXRscLayout* l = new UXRscLayout();
        l.measure(root);
        l.layout(root);
        self.copyFrames(root, byId);
        for (u32 i = (u32)0; i < l.errors.count(); i = i + (u32)1)
            {
            String* e = (String* ?)l.errors.get(i);
            // "id: key: what": find the view's line
            String* id = e;
            u32 colon = (u32)0;
            u8* b = e.cString();
            while (colon < e.byteLength() && b[colon] != (u8)58)
                {
                colon = colon + (u32)1;
                }
            id = e.substringBytes((u32)0, colon);
            u32 line = (u32)0;
            Map* vj = self.findView(views, id);
            if (vj != (Map*)0)
                {
                line = src.line((Object*)vj);
                }
            String* m = path.copy();
            m.appendCString(":");
            m.append(String.withU32(line));
            m.appendCString(": ");
            if (over != (Map*)0)
                {
                m.append(formName);
                m.appendCString(" (theme): ");
                }
            m.append(e);
            errors.add(m);
            }
        }
    Map* findView(Array* views, String* id)
        {
        for (u32 i = (u32)0; i < views.count(); i = i + (u32)1)
            {
            Map* v = (Map* ?)views.get(i);
            if (v == (Map*)0)
                {
                continue;
                }
            String* vid = (String* ?)v.get(UXRscJson.S((u8*)"id"));
            if (vid != (String*)0 && vid.equals(id))
                {
                return v;
                }
            Array* kids = (Array* ?)v.get(UXRscJson.S((u8*)"views"));
            if (kids != (Array*)0)
                {
                Map* k = self.findView(kids, id);
                if (k != (Map*)0)
                    {
                    return k;
                    }
                }
            }
        return (Map*)0;
        }
    // A view's rules with a theme's overrides merged in (a null removes a key).
    static Map* merged(Map* v, Map* o)
        {
        Map* m = new Map();
        for (u32 k = (u32)0; k < v.count(); k = k + (u32)1)
            {
            String* key = (String* ?)v.enumAt(k);
            m.set(key, v.get(key));
            }
        if (o == (Map*)0)
            {
            return m;
            }
        for (u32 k = (u32)0; k < o.count(); k = k + (u32)1)
            {
            String* key = (String* ?)o.enumAt(k);
            Object* val = o.get(key);
            if (Null.isNull(val))
                {
                m.remove(key);
                }
            else
                {
                m.set(key, val);
                }
            }
        return m;
        }
    void items(UXRscLayoutItem* into, UXRscObject* parent, Array* views, Map* over, Map* byId)
        {
        for (u32 i = (u32)0; i < views.count(); i = i + (u32)1)
            {
            Map* v = (Map* ?)views.get(i);
            if (v == (Map*)0)
                {
                continue;
                }
            String* id = (String* ?)v.get(UXRscJson.S((u8*)"id"));
            if (id == (String*)0)
                {
                continue;
                }
            Map* ov = over != (Map*)0 ? (Map* ?)over.get(id) : (Map*)0;
            Map* m = UXRscJson.merged(v, ov);
            Number* omit = (Number* ?)m.get(UXRscJson.S((u8*)"omit"));
            if (omit != (Number*)0 && omit.asBool())
                {
                continue;
                }
            UXRscObject* o = UXRscJson.childNamed(parent, id);
            if (o == (UXRscObject*)0)
                {
                continue;
                }
            UXRscLayoutItem* it = new UXRscLayoutItem();
            it.id = id;
            String* cls = (String* ?)m.get(UXRscJson.S((u8*)"class"));
            it.cls = cls != (String*)0 ? cls : UXRscJson.S((u8*)"UXView");
            it.rules = m;
            Number* hid = (Number* ?)m.get(UXRscJson.S((u8*)"hidden"));
            it.hidden = hid != (Number*)0 && hid.asBool();
            UXRscJson.naturalSize(it.cls, m, &it.natW, &it.natH);
            into.children.add(it);
            byId.set(id, (Object*)o);
            Array* kids = (Array* ?)v.get(UXRscJson.S((u8*)"views"));
            if (kids != (Array*)0)
                {
                self.items(it, o, kids, over, byId);
                }
            }
        }
    static UXRscObject* childNamed(UXRscObject* parent, String* id)
        {
        for (i32 i = (i32)0; i < parent.childCount(); i = i + (i32)1)
            {
            UXRscObject* c = parent.childAt(i);
            if (c.name != (u8*)0 && String.withCString(c.name).equals(id))
                {
                return c;
                }
            }
        return (UXRscObject*)0;
        }
    void copyFrames(UXRscLayoutItem* it, Map* byId)
        {
        for (u32 i = (u32)0; i < it.children.count(); i = i + (u32)1)
            {
            UXRscLayoutItem* c = (UXRscLayoutItem* ?)it.children.get(i);
            UXRscObject* o = (UXRscObject* ?)byId.get(c.id);
            if (o != (UXRscObject*)0)
                {
                o.x = c.x;
                o.y = c.y;
                o.w = c.w;
                o.h = c.h;
                }
            self.copyFrames(c, byId);
            }
        }

    // ---- connections -------------------------------------------------------------------------------
    void connections(Map* f, i32 formId, Map* ids)
        {
        Map* outlets = (Map* ?)f.get(UXRscJson.S((u8*)"outlets"));
        if (outlets != (Map*)0)
            {
            for (u32 i = (u32)0; i < outlets.count(); i = i + (u32)1)
                {
                String* field = (String* ?)outlets.enumAt(i);
                String* id = (String* ?)outlets.get(field);
                u32 line = src.lineOfKey(outlets, field);
                if (id == (String*)0)
                    {
                    self.fail(line, field, (u8*)"an outlet names a view id", (String*)0);
                    continue;
                    }
                i32 lid = self.logicalOf(id, ids);
                if (lid == (i32)0)
                    {
                    self.fail(line, field, (u8*)"outlet to no view", id);
                    continue;
                    }
                UXRscConnection* c = new UXRscConnection();
                c.kind = (i32)UXR_CONN_OUTLET;
                c.src = UXRscRef.make((i32)UXR_REF_OWNER, (i32)0, (i32)0);
                c.dst = UXRscRef.make((i32)UXR_REF_LOGICAL, formId, lid);
                c.member = self.cs(field.copy());
                // "view.member": the outlet is that view's (a format bar's "target"), not the owner's
                u8* fb = field.cString();
                i32 dot = (i32)-1;
                for (i32 q = (i32)0; fb[q] != (u8)0; q = q + (i32)1)
                    {
                    if (fb[q] == (u8)46)
                        {
                        dot = q;
                        break;
                        }
                    }
                if (dot > (i32)0)
                    {
                    String* viewId = field.substringToByte((u32)dot);
                    i32 slid = self.logicalOf(viewId, ids);
                    if (slid == (i32)0)
                        {
                        self.fail(line, field, (u8*)"outlet of no view", viewId);
                        continue;
                        }
                    c.src = UXRscRef.make((i32)UXR_REF_LOGICAL, formId, slid);
                    c.member = self.cs(field.substringFromByte((u32)(dot + (i32)1)));
                    }
                c.scope = (u32)0;
                doc.connections.add(c);
                }
            }
        // actions: each view's "action"
        for (u32 i = (u32)0; i < ids.count(); i = i + (u32)1)
            {
            String* id = (String* ?)ids.enumAt(i);
            Map* v = (Map* ?)ids.get(id);
            String* action = (String* ?)v.get(UXRscJson.S((u8*)"action"));
            if (action == (String*)0)
                {
                continue;
                }
            UXRscConnection* c = new UXRscConnection();
            c.kind = (i32)UXR_CONN_ACTION;
            c.src = UXRscRef.make((i32)UXR_REF_LOGICAL, formId, self.logicalOf(id, ids));
            c.dst = UXRscRef.make((i32)UXR_REF_OWNER, (i32)0, (i32)0);
            c.member = self.cs(action.copy());
            c.scope = (u32)0;
            doc.connections.add(c);
            }
        }
    // A view's logical id: its place in the order views were made (ids keeps that order).
    i32 logicalOf(String* id, Map* ids)
        {
        for (u32 i = (u32)0; i < ids.count(); i = i + (u32)1)
            {
            if (((String* ?)ids.enumAt(i)).equals(id))
                {
                return (i32)i + (i32)1;
                }
            }
        return (i32)0;
        }

    // ---- themes ------------------------------------------------------------------------------------
    static bool themeKey(String* key, i32* klass, i32* orient)
        {
        String* base = key;
        *orient = (i32)UXR_V_ORIENT_NONE;
        if (key.hasSuffix(UXRscJson.S((u8*)"-portrait")))
            {
            *orient = (i32)UXR_V_ORIENT_PORTRAIT;
            base = key.substringBytes((u32)0, key.byteLength() - (u32)9);
            }
        else if (key.hasSuffix(UXRscJson.S((u8*)"-landscape")))
            {
            *orient = (i32)UXR_V_ORIENT_LANDSCAPE;
            base = key.substringBytes((u32)0, key.byteLength() - (u32)10);
            }
        if (base.equals(UXRscJson.S((u8*)"desktop")))
            {
            *klass = (i32)UXR_V_DESKTOP;
            return *orient == (i32)UXR_V_ORIENT_NONE;
            }
        if (base.equals(UXRscJson.S((u8*)"tablet")))
            {
            *klass = (i32)UXR_V_TABLET;
            return true;
            }
        if (base.equals(UXRscJson.S((u8*)"phone")))
            {
            *klass = (i32)UXR_V_PHONE;
            return true;
            }
        return false;
        }
    void compileTheme(UXRscForm* form, UXRscTree* baseTree, Array* views, Map* ids, String* key, Map* over, i32 fw, i32 fh, u32 line)
        {
        i32 klass = (i32)0;
        i32 orient = (i32)0;
        if (!UXRscJson.themeKey(key, &klass, &orient))
            {
            self.fail(line, (String*)0, (u8*)"no theme (desktop, tablet, phone, each -portrait or -landscape but desktop)", key);
            return;
            }
        if (over == (Map*)0)
            {
            self.fail(line, key, (u8*)"a theme is an object of overrides by view id", (String*)0);
            return;
            }
        UXRscTree* t = doc.addVariant(baseTree, klass, orient);
        if (t == (UXRscTree*)0)
            {
            self.fail(line, key, (u8*)"this theme appears twice", (String*)0);
            return;
            }
        u32 bit = UXRscConnection.themeBit(klass, orient);
        // each override: names a view; its properties become theme attributes; omit drops the view
        for (u32 i = (u32)0; i < over.count(); i = i + (u32)1)
            {
            String* id = (String* ?)over.enumAt(i);
            u32 oline = src.lineOfKey(over, id);
            if (id.equals(UXRscJson.S((u8*)"add")))
                {
                self.fail(oline, key, (u8*)"\"add\" (views only a theme has) is not built yet", (String*)0);
                continue;
                }
            Map* ov = (Map* ?)over.get(id);
            Map* v = (Map* ?)ids.get(id);
            if (v == (Map*)0 || ov == (Map*)0)
                {
                self.fail(oline, key, v == (Map*)0 ? (u8*)"overrides no view" : (u8*)"an override is an object", id);
                continue;
                }
            i32 lid = self.logicalOf(id, ids);
            Number* omit = (Number* ?)ov.get(UXRscJson.S((u8*)"omit"));
            if (omit != (Number*)0 && omit.asBool())
                {
                UXRscJson.removeLogical(t.root, lid);
                continue;
                }
            if (ov.get(UXRscJson.S((u8*)"parent")) != (Object*)0 || ov.get(UXRscJson.S((u8*)"index")) != (Object*)0)
                {
                self.fail(src.lineOfKey(ov, UXRscJson.S((u8*)"parent")), id, (u8*)"moving a view per theme (parent, index) is not built yet", (String*)0);
                }
            Map* m = UXRscJson.merged(v, ov);
            Map* rules = new Map();
            bool rulesChanged = false;
            for (u32 k = (u32)0; k < m.count(); k = k + (u32)1)
                {
                String* mk = (String* ?)m.enumAt(k);
                if (UXRscJson.isPlacement(mk))
                    {
                    rules.set(mk, m.get(mk));
                    }
                }
            for (u32 k = (u32)0; k < ov.count(); k = k + (u32)1)
                {
                String* okey = (String* ?)ov.enumAt(k);
                if (UXRscJson.isPlacement(okey))
                    {
                    rulesChanged = true;
                    }
                else if (!UXRscJson.isStructural(okey))
                    {
                    Object* val = ov.get(okey);
                    doc.attrs.add(self.attr(form.formId, lid, (i32)bit, okey, Null.isNull(val) ? (Object*)String.withCString("") : val));
                    }
                }
            if (rulesChanged)
                {
                doc.attrs.add(self.attr(form.formId, lid, (i32)bit, UXRscJson.S((u8*)"layout"), (Object*)rules));
                }
            }
        self.place(t.root, views, over, fw, fh, key);
        }
    static bool removeLogical(UXRscObject* parent, i32 lid)
        {
        for (i32 i = (i32)0; i < parent.childCount(); i = i + (i32)1)
            {
            UXRscObject* c = parent.childAt(i);
            if (c.logicalId == lid)
                {
                parent.children.removeAt((u32)i);
                return true;
                }
            if (UXRscJson.removeLogical(c, lid))
                {
                return true;
                }
            }
        return false;
        }
    
    // ---- back: an rsc document to the JSON a form is written in ---------------------------------
    // What the document says, not how its JSON was written: no comments (they live in the JSON
    // source), keys in a set order (id, class, properties, rules, action, views).  Compiling what this
    // gives makes the same .rsc.
    static Map* decompile(UXRscDoc* d)
        {
        Map* top = new Map();
        top.set(UXRscJson.S((u8*)"uxrsc"), (Object*)Number.withI64((i64)1));
        Array* forms = new Array();
        for (i32 i = (i32)0; i < d.formCount(); i = i + (i32)1)
            {
            forms.add((Object*)UXRscJson.formBack(d, d.formAt(i)));
            }
        top.set(UXRscJson.S((u8*)"forms"), (Object*)forms);
        return top;
        }
    // An attribute's text back to a value: JSON where it reads as JSON, else the string.
    static Object* valueOf(u8* text)
        {
        String* t = String.withCString(text);
        u8 c = t.byteLength() > (u32)0 ? text[0] : (u8)0;
        bool jsonish = c == (u8)123 || c == (u8)91 || c == (u8)45 || (c >= (u8)48 && c <= (u8)57) || t.equals(UXRscJson.S((u8*)"true")) ||
                       t.equals(UXRscJson.S((u8*)"false")) || t.equals(UXRscJson.S((u8*)"null"));
        if (jsonish)
            {
            Object* v = (Object*)0;
            try
                {
                v = JSON.parse(t);
                }
            catch (JSONError e)
                {
                v = (Object*)0;
                }
            if (v != (Object*)0)
                {
                return v;
                }
            }
        return (Object*)t;
        }
    static String* themeName(i32 klass, i32 orient)
        {
        String* s = UXRscJson.S(klass == (i32)UXR_V_PHONE ? (u8*)"phone" : (klass == (i32)UXR_V_TABLET ? (u8*)"tablet" : (u8*)"desktop"));
        if (orient == (i32)UXR_V_ORIENT_PORTRAIT)
            {
            s.appendCString("-portrait");
            }
        else if (orient == (i32)UXR_V_ORIENT_LANDSCAPE)
            {
            s.appendCString("-landscape");
            }
        return s;
        }
    static String* idOfLogical(UXRscObject* o, i32 lid)
        {
        if (o.logicalId == lid && o.name != (u8*)0)
            {
            return String.withCString(o.name);
            }
        for (i32 i = (i32)0; i < o.childCount(); i = i + (i32)1)
            {
            String* s = UXRscJson.idOfLogical(o.childAt(i), lid);
            if (s != (String*)0)
                {
                return s;
                }
            }
        return (String*)0;
        }
    static Map* formBack(UXRscDoc* d, UXRscForm* f)
        {
        // the base: the first layout (the desktop's, or the any layout under a desktop theme)
        UXRscVariant* base = f.variantAt((i32)0);
        UXRscTree* t = base.tree;
        Map* m = new Map();
        m.set(UXRscJson.S((u8*)"form"), (Object*)String.withCString(t.name));
        if (d.ownerClass != (u8*)0 && d.ownerClass[0] != (u8)0)
            {
            m.set(UXRscJson.S((u8*)"owner"), (Object*)String.withCString(d.ownerClass));
            }
        m.set(UXRscJson.S((u8*)"width"), (Object*)Number.withI64((i64)t.root.w));
        m.set(UXRscJson.S((u8*)"height"), (Object*)Number.withI64((i64)t.root.h));
        m.set(UXRscJson.S((u8*)"views"), (Object*)UXRscJson.viewsBack(d, f, t, t.root));
        Map* outlets = new Map();
        for (u32 i = (u32)0; i < d.connections.count(); i = i + (u32)1)
            {
            UXRscConnection* c = (UXRscConnection* ?)d.connections.get(i);
            if (c.kind == (i32)UXR_CONN_OUTLET && c.dst.space == (i32)UXR_REF_LOGICAL && c.dst.a == f.formId)
                {
                String* id = UXRscJson.idOfLogical(t.root, c.dst.b);
                if (id != (String*)0)
                    {
                    outlets.set(String.withCString(c.member), (Object*)id);
                    }
                }
            }
        if (outlets.count() > (u32)0)
            {
            m.set(UXRscJson.S((u8*)"outlets"), (Object*)outlets);
            }
        Map* themes = new Map();
        for (i32 v = (i32)0; v < f.variantCount(); v = v + (i32)1)
            {
            UXRscVariant* var = f.variantAt(v);
            if (var == base)
                {
                continue;
                }
            themes.set(UXRscJson.themeName(var.klass, var.orient), (Object*)UXRscJson.themeBack(d, f, t, var));
            }
        if (themes.count() > (u32)0)
            {
            m.set(UXRscJson.S((u8*)"themes"), (Object*)themes);
            }
        return m;
        }
    static Array* viewsBack(UXRscDoc* d, UXRscForm* f, UXRscTree* t, UXRscObject* parent)
        {
        Array* out = new Array();
        for (i32 i = (i32)0; i < parent.childCount(); i = i + (i32)1)
            {
            UXRscObject* o = parent.childAt(i);
            Map* v = new Map();
            v.set(UXRscJson.S((u8*)"id"), (Object*)String.withCString(o.name != (u8*)0 ? o.name : (u8*)""));
            u8* cls = d.classOf(t, o);
            v.set(UXRscJson.S((u8*)"class"), (Object*)String.withCString(cls != (u8*)0 && cls[0] != (u8)0 ? cls : UXRscJson.defaultFor(o.type).cString()));
            // the properties, then the rules
            Map* rules = (Map*)0;
            for (u32 k = (u32)0; k < d.attrs.count(); k = k + (u32)1)
                {
                UXRscAttr* a = (UXRscAttr* ?)d.attrs.get(k);
                if (a.formId != f.formId || a.logicalId != o.logicalId || a.theme != (i32)UXR_ATTR_SHARED)
                    {
                    continue;
                    }
                if (String.withCString(a.key).equals(UXRscJson.S((u8*)"layout")))
                    {
                    rules = (Map* ?)UXRscJson.valueOf(a.value);
                    continue;
                    }
                v.set(String.withCString(a.key), UXRscJson.valueOf(a.value));
                }
            if (rules != (Map*)0)
                {
                for (u32 k = (u32)0; k < rules.count(); k = k + (u32)1)
                    {
                    String* rk = (String* ?)rules.enumAt(k);
                    v.set(rk, rules.get(rk));
                    }
                }
            for (u32 k = (u32)0; k < d.connections.count(); k = k + (u32)1)
                {
                UXRscConnection* c = (UXRscConnection* ?)d.connections.get(k);
                if (c.kind == (i32)UXR_CONN_ACTION && c.src.space == (i32)UXR_REF_LOGICAL && c.src.a == f.formId && c.src.b == o.logicalId)
                    {
                    v.set(UXRscJson.S((u8*)"action"), (Object*)String.withCString(c.member));
                    }
                }
            if (o.childCount() > (i32)0)
                {
                v.set(UXRscJson.S((u8*)"views"), (Object*)UXRscJson.viewsBack(d, f, t, o));
                }
            out.add((Object*)v);
            }
        return out;
        }
    // A theme's overrides: views it drops, its own properties, and its rules as the keys that differ
    // from the base's (a key the base has and the theme does not: null).
    static Map* themeBack(UXRscDoc* d, UXRscForm* f, UXRscTree* baseTree, UXRscVariant* var)
        {
        Map* over = new Map();
        u32 bit = UXRscConnection.themeBit(var.klass, var.orient);
        Array<UXRscObject>* all = baseTree.allObjects();
        for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
            {
            UXRscObject* o = (UXRscObject* ?)all.get(i);
            if (o == baseTree.root || o.name == (u8*)0)
                {
                continue;
                }
            Map* ov = new Map();
            if (UXRscJson.idOfLogical(var.tree.root, o.logicalId) == (String*)0)
                {
                ov.set(UXRscJson.S((u8*)"omit"), (Object*)Number.withBool(true));
                }
            Map* baseRules = (Map*)0;
            Map* themeRules = (Map*)0;
            for (u32 k = (u32)0; k < d.attrs.count(); k = k + (u32)1)
                {
                UXRscAttr* a = (UXRscAttr* ?)d.attrs.get(k);
                if (a.formId != f.formId || a.logicalId != o.logicalId)
                    {
                    continue;
                    }
                bool isLayout = String.withCString(a.key).equals(UXRscJson.S((u8*)"layout"));
                if (a.theme == (i32)UXR_ATTR_SHARED && isLayout)
                    {
                    baseRules = (Map* ?)UXRscJson.valueOf(a.value);
                    }
                else if (a.theme == (i32)bit && isLayout)
                    {
                    themeRules = (Map* ?)UXRscJson.valueOf(a.value);
                    }
                else if (a.theme == (i32)bit)
                    {
                    ov.set(String.withCString(a.key), UXRscJson.valueOf(a.value));
                    }
                }
            if (themeRules != (Map*)0)
                {
                for (u32 k = (u32)0; k < themeRules.count(); k = k + (u32)1)
                    {
                    String* rk = (String* ?)themeRules.enumAt(k);
                    Object* tv = themeRules.get(rk);
                    Object* bv = baseRules != (Map*)0 ? baseRules.get(rk) : (Object*)0;
                    if (bv == (Object*)0 || !UXRscJson.sameValue(bv, tv))
                        {
                        ov.set(rk, tv);
                        }
                    }
                if (baseRules != (Map*)0)
                    {
                    for (u32 k = (u32)0; k < baseRules.count(); k = k + (u32)1)
                        {
                        String* rk = (String* ?)baseRules.enumAt(k);
                        if (themeRules.get(rk) == (Object*)0)
                            {
                            ov.set(rk, (Object*)Null.null());
                            }
                        }
                    }
                }
            if (ov.count() > (u32)0)
                {
                over.set(String.withCString(o.name), (Object*)ov);
                }
            }
        return over;
        }
    // Two JSON values the same (a Map's keys in any order).
    static bool sameValue(Object* a, Object* b)
        {
        if (a == (Object*)0 || b == (Object*)0)
            {
            return a == b;
            }
        Map* ma = (Map* ?)a;
        Map* mb = (Map* ?)b;
        if (ma != (Map*)0 || mb != (Map*)0)
            {
            if (ma == (Map*)0 || mb == (Map*)0 || ma.count() != mb.count())
                {
                return false;
                }
            for (u32 i = (u32)0; i < ma.count(); i = i + (u32)1)
                {
                String* k = (String* ?)ma.enumAt(i);
                if (!UXRscJson.sameValue(ma.get(k), mb.get(k)))
                    {
                    return false;
                    }
                }
            return true;
            }
        Array* aa = (Array* ?)a;
        Array* ab = (Array* ?)b;
        if (aa != (Array*)0 || ab != (Array*)0)
            {
            if (aa == (Array*)0 || ab == (Array*)0 || aa.count() != ab.count())
                {
                return false;
                }
            for (u32 i = (u32)0; i < aa.count(); i = i + (u32)1)
                {
                if (!UXRscJson.sameValue(aa.get(i), ab.get(i)))
                    {
                    return false;
                    }
                }
            return true;
            }
        String* sa = (String* ?)a;
        String* sb = (String* ?)b;
        if (sa != (String*)0 || sb != (String*)0)
            {
            return sa != (String*)0 && sb != (String*)0 && sa.equals(sb);
            }
        if (Null.isNull(a) || Null.isNull(b))
            {
            return Null.isNull(a) && Null.isNull(b);
            }
        String* ja = (String*)0;
        String* jb = (String*)0;
        try
            {
            ja = JSON.stringify(a);
            jb = JSON.stringify(b);
            }
        catch (JSONError e)
            {
            return false;
            }
        return ja.equals(jb);
        }
    
    // ---- check --widths: the forms at other widths ------------------------------------------------
    // Each form, in its base layout and each theme, resolved at each width (its own height kept):
    // sibling views that overlap, a view outside its parent, a view squeezed below its minimum.
    // Messages go to `errors` ("file:line: at width W, theme: what").  Call after compile().
    void checkWidths(Array<Number>* widths)
        {
        for (u32 f = (u32)0; f < formMaps.count() && f < (u32)doc.formCount(); f = f + (u32)1)
            {
            Map* fm = (Map* ?)formMaps.get(f);
            UXRscForm* form = doc.formAt((i32)f);
            Array* views = (Array* ?)fm.get(UXRscJson.S((u8*)"views"));
            Map* themes = (Map* ?)fm.get(UXRscJson.S((u8*)"themes"));
            i32 fh = UXRscLayout.isNum(fm.get(UXRscJson.S((u8*)"height"))) ? UXRscLayout.num(fm.get(UXRscJson.S((u8*)"height"))) : (i32)360;
            if (views == (Array*)0)
                {
                continue;
                }
            for (i32 v = (i32)0; v < form.variantCount(); v = v + (i32)1)
                {
                UXRscVariant* var = form.variantAt(v);
                Map* over = (Map*)0;
                String* tname = UXRscJson.S((u8*)"base");
                if (v > (i32)0 && themes != (Map*)0)
                    {
                    tname = UXRscJson.themeName(var.klass, var.orient);
                    over = (Map* ?)themes.get(tname);
                    }
                i32 fw = var.tree.root.w;
                for (u32 k = (u32)0; k < widths.count(); k = k + (u32)1)
                    {
                    i32 w = (i32)((Number* ?)widths.get(k)).asI64();
                    u32 before = errors.count();
                    var.tree.root.w = w;
                    self.place(var.tree.root, views, over, w, fh, tname);
                    // the resolver's own errors were reported by compile(); keep only what this finds
                    while (errors.count() > before)
                        {
                        errors.removeLast();
                        }
                    self.inspect(var.tree.root, views, over, w, tname);
                    }
                // back to the form's own width, so what is written is what compile made
                var.tree.root.w = fw;
                u32 keepErr = errors.count();
                self.place(var.tree.root, views, over, fw, fh, tname);
                while (errors.count() > keepErr)
                    {
                    errors.removeLast();
                    }
                }
            }
        }
    void inspect(UXRscObject* parent, Array* views, Map* over, i32 width, String* theme)
        {
        i32 n = parent.childCount();
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXRscObject* a = parent.childAt(i);
            Map* va = self.findView(views, String.withCString(a.name != (u8*)0 ? a.name : (u8*)""));
            Map* ma = va != (Map*)0 ? UXRscJson.merged(va, over != (Map*)0 ? (Map* ?)over.get(String.withCString(a.name)) : (Map*)0) : (Map*)0;
            bool hidden = ma != (Map*)0 && UXRscLayout.isTrue(ma.get(UXRscJson.S((u8*)"hidden")));
            if (hidden)
                {
                continue;
                }
            u32 line = va != (Map*)0 ? src.line((Object*)va) : (u32)0;
            if (a.x < (i32)0 || a.y < (i32)0 || a.x + a.w > parent.w || a.y + a.h > parent.h)
                {
                self.widthFail(line, width, theme, a, (u8*)"falls outside its parent", (UXRscObject*)0, (i32)0);
                }
            if (ma != (Map*)0)
                {
                Object* mw = ma.get(UXRscJson.S((u8*)"minWidth"));
                Object* mh = ma.get(UXRscJson.S((u8*)"minHeight"));
                if ((UXRscLayout.isNum(mw) && a.w < UXRscLayout.num(mw)) || (UXRscLayout.isNum(mh) && a.h < UXRscLayout.num(mh)))
                    {
                    self.widthFail(line, width, theme, a, (u8*)"is squeezed below its minimum", (UXRscObject*)0, (i32)0);
                    }
                }
            if (a.w <= (i32)0 || a.h <= (i32)0)
                {
                self.widthFail(line, width, theme, a, (u8*)"has no room (zero or negative size)", (UXRscObject*)0, (i32)0);
                }
            for (i32 j = i + (i32)1; j < n; j = j + (i32)1)
                {
                UXRscObject* b = parent.childAt(j);
                Map* vb = self.findView(views, String.withCString(b.name != (u8*)0 ? b.name : (u8*)""));
                Map* mb = vb != (Map*)0 ? UXRscJson.merged(vb, over != (Map*)0 ? (Map* ?)over.get(String.withCString(b.name)) : (Map*)0) : (Map*)0;
                if (mb != (Map*)0 && UXRscLayout.isTrue(mb.get(UXRscJson.S((u8*)"hidden"))))
                    {
                    continue;
                    }
                i32 ox = (a.x + a.w < b.x + b.w ? a.x + a.w : b.x + b.w) - (a.x > b.x ? a.x : b.x);
                i32 oy = (a.y + a.h < b.y + b.h ? a.y + a.h : b.y + b.h) - (a.y > b.y ? a.y : b.y);
                if (ox > (i32)0 && oy > (i32)0)
                    {
                    self.widthFail(line, width, theme, a, (u8*)"overlaps", b, ox * (i32)65536 + oy);
                    }
                }
            if (a.childCount() > (i32)0)
                {
                self.inspect(a, views, over, width, theme);
                }
            }
        }
    void widthFail(u32 line, i32 width, String* theme, UXRscObject* a, u8* what, UXRscObject* b, i32 by)
        {
        String* e = path.copy();
        e.appendCString(":");
        e.append(String.withU32(line));
        e.appendCString(": at width ");
        e.append(String.withI64((i64)width));
        e.appendCString(", ");
        e.append(theme);
        e.appendCString(": ");
        e.appendCString(a.name != (u8*)0 ? a.name : (u8*)"?");
        e.appendCString(" ");
        e.appendCString(what);
        if (b != (UXRscObject*)0)
            {
            e.appendCString(" ");
            e.appendCString(b.name != (u8*)0 ? b.name : (u8*)"?");
            e.appendCString(" by ");
            e.append(String.withI64((i64)(by / (i32)65536)));
            e.appendCString(" x ");
            e.append(String.withI64((i64)(by % (i32)65536)));
            e.appendCString(" px");
            }
        errors.add(e);
        }
    }

