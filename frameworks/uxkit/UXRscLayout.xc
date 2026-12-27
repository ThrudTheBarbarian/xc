// UXRscLayout.xc — the placement rules of a JSON form (docs: UXRSC-JSON.md §3), resolved to frames.
// Shared by uxrsc (at reference metrics, for the classic trees) and the loader (at the platform's).
//
// Each item has its rules (the view's JSON object: left, right, below, gap, centreX, width, ...),
// its natural size (the caller's: the platform's control size), and its children.  layout() places a
// container's children inside it: by a stack's own arrangement for UXStack, else each by its rules
// against the parent and its siblings, in dependency order (a view after the siblings it names), so
// no solver; a reference to no sibling, or round in a circle, is an error.  Hidden views collapse:
// they take no space, and a rule naming one resolves through it.
#import "Foundation.xc"
#import "UXLibc.xc"
#import "UXStackArrange.xc"

class UXRscLayoutItem : Object
    {
    String* id;
    String* cls;
    Map* rules;      // the view's JSON object (only the placement keys are read here)
    bool hidden;
    i32 natW;        // the natural size: the platform's for this control (the caller's)
    i32 natH;
    callback heightForWidth i32(UXRscLayoutItem* it, i32 w); // wrapped text: its height at a width; 0 = natH
    String* text;    // its text, for heightForWidth (the loader sets both for a "wrap" view)
    i32 textStyle;   // a label's UX_TEXT_ style, for heightForWidth (0: body)
    Object* view;    // the view, when heightForWidth asks it (UXView.preferredHeightFor)
    i32 stackGap;    // a column stack's spacing and padding, kept by measure for its heightForWidth
    i32 stackPad;
    Array<UXRscLayoutItem>* children;
    // the result, relative to the parent
    i32 x;
    i32 y;
    i32 w;
    i32 h;
    bool placed;

    void init(void)
        {
        id = String.withCString("");
        cls = String.withCString("");
        rules = new Map();
        hidden = false;
        natW = (i32)0;
        natH = (i32)0;
        heightForWidth = (callback i32(UXRscLayoutItem * it, i32 w))0;
        text = (String*)0;
        children = new Array();
        x = (i32)0;
        y = (i32)0;
        w = (i32)0;
        h = (i32)0;
        placed = false;
        }
    }

// The platform's spacing scale (gap "small" / "standard" / "large", and a stack's default spacing).
class UXRscLayoutMetrics : Object
    {
    i32 small;
    i32 standard;
    i32 large;
    void init(void)
        {
        small = (i32)4;
        standard = (i32)8;
        large = (i32)20;
        }
    }

class UXRscLayout : Object
    {
    UXRscLayoutMetrics* metrics;
    Array<String>* errors; // "id: key: what", in the order found

    void init(void)
        {
        metrics = new UXRscLayoutMetrics();
        errors = new Array();
        }

    // ---- reading the rules ---------------------------------------------------------------------------
    static Object* rule(UXRscLayoutItem* it, u8* key)
        {
        return it.rules.get(String.withCString(key));
        }
    static bool isNum(Object* v)
        {
        Number* n = (Number* ?)v;
        return n != (Number*)0 && !n.isBool();
        }
    static i32 num(Object* v)
        {
        Number* n = (Number* ?)v;
        if (n == (Number*)0)
            {
            return (i32)0;
            }
        return n.isInt() ? (i32)n.asI64() : (i32)n.asDouble();
        }
    static f64 real(Object* v)
        {
        Number* n = (Number* ?)v;
        return n != (Number*)0 ? (f64)n.asDouble() : (f64)0;
        }
    static bool isTrue(Object* v)
        {
        Number* n = (Number* ?)v;
        return n != (Number*)0 && n.isBool() && n.asBool();
        }
    static String* str(Object* v)
        {
        return (String* ?)v;
        }
    void fail(UXRscLayoutItem* it, u8* key, u8* what, String* name)
        {
        String* e = it.id.copy();
        e.appendCString(": ");
        e.appendCString(key);
        e.appendCString(": ");
        e.appendCString(what);
        if (name != (String*)0)
            {
            e.appendCString(" '");
            e.append(name);
            e.appendCString("'");
            }
        errors.add(e);
        }
    // A gap: a number, or a name on the platform's scale; absent = standard.
    i32 gapOf(UXRscLayoutItem* it, Object* v)
        {
        if (v == (Object*)0)
            {
            return metrics.standard;
            }
        if (UXRscLayout.isNum(v))
            {
            return UXRscLayout.num(v);
            }
        String* s = UXRscLayout.str(v);
        if (s != (String*)0)
            {
            if (s.equals(String.withCString("small")))
                {
                return metrics.small;
                }
            if (s.equals(String.withCString("standard")))
                {
                return metrics.standard;
                }
            if (s.equals(String.withCString("large")))
                {
                return metrics.large;
                }
            }
        self.fail(it, (u8*)"gap", (u8*)"a number, or small, standard or large, not", s);
        return metrics.standard;
        }
    static UXRscLayoutItem* sibling(Array<UXRscLayoutItem>* sibs, String* name)
        {
        if (name == (String*)0)
            {
            return (UXRscLayoutItem*)0;
            }
        for (u32 i = (u32)0; i < sibs.count(); i = i + (u32)1)
            {
            UXRscLayoutItem* s = (UXRscLayoutItem* ?)sibs.get(i);
            if (s.id.equals(name))
                {
                return s;
                }
            }
        return (UXRscLayoutItem*)0;
        }

    // The siblings a view's rules name (for the order, and to say which is missing).
    static void addRef(Array<String>* out, Object* v)
        {
        String* s = UXRscLayout.str(v);
        if (s != (String*)0)
            {
            out.add(s);
            return;
            }
        Map* m = (Map* ?)v;
        if (m != (Map*)0)
            {
            u8* keys[6];
            keys[0] = (u8*)"rightOf";
            keys[1] = (u8*)"leftOf";
            keys[2] = (u8*)"below";
            keys[3] = (u8*)"above";
            keys[4] = (u8*)"same";
            keys[5] = (u8*)"alignWith";
            for (i32 k = (i32)0; k < (i32)6; k = k + (i32)1)
                {
                String* t = (String* ?)m.get(String.withCString(keys[k]));
                if (t != (String*)0)
                    {
                    out.add(t);
                    }
                }
            }
        }
    static Array<String>* refsOf(UXRscLayoutItem* it)
        {
        Array<String>* out = new Array();
        u8* keys[16];
        keys[0] = (u8*)"left"; keys[1] = (u8*)"right"; keys[2] = (u8*)"top"; keys[3] = (u8*)"bottom";
        keys[4] = (u8*)"below"; keys[5] = (u8*)"above"; keys[6] = (u8*)"rightOf"; keys[7] = (u8*)"leftOf";
        keys[8] = (u8*)"centreX"; keys[9] = (u8*)"centreY"; keys[10] = (u8*)"alignLeft"; keys[11] = (u8*)"alignRight";
        keys[12] = (u8*)"alignTop"; keys[13] = (u8*)"alignBottom"; keys[14] = (u8*)"width"; keys[15] = (u8*)"height";
        for (i32 k = (i32)0; k < (i32)16; k = k + (i32)1)
            {
            Object* v = UXRscLayout.rule(it, keys[k]);
            if (v == (Object*)0)
                {
                continue;
                }
            // a size's words (natural, fill) are not names: only its { "same": id } is
            if (k >= (i32)14 && UXRscLayout.str(v) != (String*)0)
                {
                continue;
                }
            UXRscLayout.addRef(out, v);
            }
        return out;
        }

    // ---- natural sizes of containers -------------------------------------------------------------------
    // A stack with no size of its own is as big as its children laid end to end (bottom-up, before
    // placing).
    void measure(UXRscLayoutItem* it)
        {
        for (u32 i = (u32)0; i < it.children.count(); i = i + (u32)1)
            {
            self.measure((UXRscLayoutItem* ?)it.children.get(i));
            }
        if (it.cls.equals(String.withCString("UXFormGrid")))
            {
            self.measureGrid(it);
            return;
            }
        if (it.cls.equals(String.withCString("UXGrid")))
            {
            self.measureCells(it);
            return;
            }
        if (!it.cls.equals(String.withCString("UXStack")))
            {
            return;
            }
        bool row = self.stackIsRow(it);
        i32 gap = self.stackSpacing(it);
        i32 pad = UXRscLayout.num(UXRscLayout.rule(it, (u8*)"padding"));
        i32 along = (i32)0;
        i32 across = (i32)0;
        i32 shown = (i32)0;
        for (u32 i = (u32)0; i < it.children.count(); i = i + (u32)1)
            {
            UXRscLayoutItem* c = (UXRscLayoutItem* ?)it.children.get(i);
            if (c.hidden)
                {
                continue;
                }
            i32 cw = self.fixedOr(c, (u8*)"width", c.natW);
            i32 ch = self.fixedOr(c, (u8*)"height", c.natH);
            along = along + (row ? cw : ch);
            i32 a = row ? ch : cw;
            across = a > across ? a : across;
            shown = shown + (i32)1;
            }
        if (shown > (i32)1)
            {
            along = along + gap * (shown - (i32)1);
            }
        it.natW = (row ? along : across) + (i32)2 * pad;
        it.natH = (row ? across : along) + (i32)2 * pad;
        // a column holding wrapped text is as tall as its children at the width it gets
        it.stackGap = gap;
        it.stackPad = pad;
        if (!row)
            {
            for (u32 i = (u32)0; i < it.children.count(); i = i + (u32)1)
                {
                UXRscLayoutItem* c = (UXRscLayoutItem* ?)it.children.get(i);
                if (!c.hidden && UXRscLayout.wrapsAtWidth(c))
                    {
                    it.heightForWidth = &uxRscStackHeight;
                    break;
                    }
                }
            }
        }
    // A child whose height depends on its width (wrapped text, or a column holding some).
    static bool wrapsAtWidth(UXRscLayoutItem* c)
        {
        callback hf i32(UXRscLayoutItem * it, i32 w) = c.heightForWidth;
        if (!hf) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return false;
            }
        return !UXRscLayout.isNum(UXRscLayout.rule(c, (u8*)"height"));
        }
    // A child's height at width w: its own heightForWidth when it wraps, else its fixed or natural one.
    static i32 heightAt(UXRscLayoutItem* c, i32 w)
        {
        if (UXRscLayout.wrapsAtWidth(c))
            {
            callback hf i32(UXRscLayoutItem * it, i32 w) = c.heightForWidth;
            if (hf)
                {
                i32 hh = hf(c, w);
                if (hh > (i32)0)
                    {
                    return hh;
                    }
                }
            }
        Object* v = UXRscLayout.rule(c, (u8*)"height");
        return UXRscLayout.isNum(v) ? UXRscLayout.num(v) : c.natH;
        }
    i32 fixedOr(UXRscLayoutItem* it, u8* key, i32 dflt)
        {
        Object* v = UXRscLayout.rule(it, key);
        return UXRscLayout.isNum(v) ? UXRscLayout.num(v) : dflt;
        }

    // ---- placing -----------------------------------------------------------------------------------
    // Lay out `parent`'s children inside its w x h (its own frame already set), and theirs, down the
    // tree.  Call measure() on the root first.
    void layout(UXRscLayoutItem* parent)
        {
        if (parent.cls.equals(String.withCString("UXStack")))
            {
            self.layoutStack(parent);
            }
        else if (parent.cls.equals(String.withCString("UXFormGrid")))
            {
            self.layoutGrid(parent);
            }
        else if (parent.cls.equals(String.withCString("UXGrid")))
            {
            self.layoutCells(parent);
            }
        else
            {
            self.layoutByRules(parent);
            }
        for (u32 i = (u32)0; i < parent.children.count(); i = i + (u32)1)
            {
            UXRscLayoutItem* c = (UXRscLayoutItem* ?)parent.children.get(i);
            if (c.children.count() > (u32)0)
                {
                self.layout(c);
                }
            }
        }
    void layoutByRules(UXRscLayoutItem* parent)
        {
        Array<UXRscLayoutItem>* sibs = parent.children;
        for (u32 i = (u32)0; i < sibs.count(); i = i + (u32)1)
            {
            ((UXRscLayoutItem* ?)sibs.get(i)).placed = false;
            }
        // every name a rule uses must be a sibling
        for (u32 i = (u32)0; i < sibs.count(); i = i + (u32)1)
            {
            UXRscLayoutItem* it = (UXRscLayoutItem* ?)sibs.get(i);
            Array<String>* refs = UXRscLayout.refsOf(it);
            for (u32 k = (u32)0; k < refs.count(); k = k + (u32)1)
                {
                String* r = (String* ?)refs.get(k);
                if (UXRscLayout.sibling(sibs, r) == (UXRscLayoutItem*)0)
                    {
                    self.fail(it, (u8*)"rules", (u8*)"no sibling view", r);
                    }
                else if (r.equals(it.id))
                    {
                    self.fail(it, (u8*)"rules", (u8*)"a view placed against itself:", r);
                    }
                }
            }
        // in dependency order: each pass places every view whose named siblings are placed
        u32 left = sibs.count();
        while (left > (u32)0)
            {
            u32 done = (u32)0;
            for (u32 i = (u32)0; i < sibs.count(); i = i + (u32)1)
                {
                UXRscLayoutItem* it = (UXRscLayoutItem* ?)sibs.get(i);
                if (it.placed)
                    {
                    continue;
                    }
                bool ready = true;
                Array<String>* refs = UXRscLayout.refsOf(it);
                for (u32 k = (u32)0; k < refs.count() && ready; k = k + (u32)1)
                    {
                    UXRscLayoutItem* s = UXRscLayout.sibling(sibs, (String* ?)refs.get(k));
                    ready = s == (UXRscLayoutItem*)0 || s == it || s.placed;
                    }
                if (!ready)
                    {
                    continue;
                    }
                self.place(it, sibs, parent.w, parent.h);
                it.placed = true;
                done = done + (u32)1;
                left = left - (u32)1;
                }
            if (done == (u32)0)
                {
                // the rest name each other round in a circle
                for (u32 i = (u32)0; i < sibs.count(); i = i + (u32)1)
                    {
                    UXRscLayoutItem* it = (UXRscLayoutItem* ?)sibs.get(i);
                    if (!it.placed)
                        {
                        self.fail(it, (u8*)"rules", (u8*)"placed against views that are placed against it (a circle)", (String*)0);
                        it.placed = true;
                        }
                    }
                return;
                }
            }
        }

    // An edge against a sibling: the sibling's edge (a hidden one's: where it would start, so the
    // view takes its place), plus or minus the gap.  `which`: 0 right of, 1 left of, 2 below, 3 above.
    i32 against(UXRscLayoutItem* it, UXRscLayoutItem* s, i32 which, i32 gap)
        {
        // (a hidden sibling has no size and sits where it would have started, its own gap undone in
        // place(), so this view keeps its gap from there: the space closes up)
        if (which == (i32)0)
            {
            return s.x + s.w + gap;
            }
        if (which == (i32)1)
            {
            return s.x - gap;
            }
        if (which == (i32)2)
            {
            return s.y + s.h + gap;
            }
        return s.y - gap;
        }

    // One axis: the near edge, the far edge and the centre each view may give, and its size.
    // horiz: left/right/centreX/width; else top/bottom/centreY/height.
    void place(UXRscLayoutItem* it, Array<UXRscLayoutItem>* sibs, i32 pw, i32 ph)
        {
        i32 nearGap = (i32)0; // the gap the near edge took from a sibling (undone when hidden)
        i32 xs[4];
        self.axis(it, sibs, true, pw, &xs[0]);
        it.x = xs[0];
        it.w = xs[1];
        nearGap = xs[2];
        if (it.hidden)
            {
            it.x = it.x - nearGap;
            it.w = (i32)0;
            }
        i32 ys[4];
        self.axis(it, sibs, false, ph, &ys[0]);
        it.y = ys[0];
        it.h = ys[1];
        if (it.hidden)
            {
            // held only at its foot: its room is under it, and so is the gap it kept there (as one held at
            // its top gives back the room and the gap above it)
            it.y = ys[3] >= (i32)0 ? it.y + it.h + ys[3] : it.y - ys[2];
            it.h = (i32)0;
            }
        }
    // out[0] position, out[1] size, out[2] the near edge's gap from a sibling, out[3] the far edge's gap
    // where only the far edge holds it (-1: something else does).
    void axis(UXRscLayoutItem* it, Array<UXRscLayoutItem>* sibs, bool horiz, i32 extent, i32* out)
        {
        u8* kNear = horiz ? (u8*)"left" : (u8*)"top";
        u8* kFar = horiz ? (u8*)"right" : (u8*)"bottom";
        u8* kAfter = horiz ? (u8*)"rightOf" : (u8*)"below";  // near edge after a sibling
        u8* kBefore = horiz ? (u8*)"leftOf" : (u8*)"above"; // far edge before a sibling
        u8* kCentre = horiz ? (u8*)"centreX" : (u8*)"centreY";
        u8* kAlignNear = horiz ? (u8*)"alignLeft" : (u8*)"alignTop";
        u8* kAlignFar = horiz ? (u8*)"alignRight" : (u8*)"alignBottom";
        u8* kSize = horiz ? (u8*)"width" : (u8*)"height";
        u8* kMin = horiz ? (u8*)"minWidth" : (u8*)"minHeight";
        u8* kMax = horiz ? (u8*)"maxWidth" : (u8*)"maxHeight";
        i32 afterWhich = horiz ? (i32)0 : (i32)2;
        i32 beforeWhich = horiz ? (i32)1 : (i32)3;
        bool hasN = false;
        bool hasF = false;
        bool hasC = false;
        i32 n = (i32)0;
        i32 f = (i32)0;
        i32 c = (i32)0;
        i32 nearGap = (i32)0;
        i32 farGap = (i32)0;
        Object* gapV = UXRscLayout.rule(it, (u8*)"gap");
        // the near edge
        Object* v = UXRscLayout.rule(it, kNear);
        if (UXRscLayout.isNum(v))
            {
            hasN = true;
            n = UXRscLayout.num(v);
            }
        else if (v != (Object*)0)
            {
            hasN = self.edgeObject(it, sibs, kNear, v, &n, &nearGap);
            }
        v = UXRscLayout.rule(it, kAfter);
        if (v != (Object*)0)
            {
            UXRscLayoutItem* s = UXRscLayout.sibling(sibs, UXRscLayout.str(v));
            if (s != (UXRscLayoutItem*)0)
                {
                if (hasN)
                    {
                    self.fail(it, kAfter, (u8*)"and", String.withCString(kNear));
                    }
                hasN = true;
                nearGap = self.gapOf(it, gapV);
                n = self.against(it, s, afterWhich, nearGap);
                }
            }
        v = UXRscLayout.rule(it, kAlignNear);
        if (v != (Object*)0)
            {
            UXRscLayoutItem* s = UXRscLayout.sibling(sibs, UXRscLayout.str(v));
            if (s != (UXRscLayoutItem*)0)
                {
                if (hasN)
                    {
                    self.fail(it, kAlignNear, (u8*)"and another near edge rule as well as", String.withCString(kNear));
                    }
                hasN = true;
                n = horiz ? s.x : s.y;
                }
            }
        // the far edge
        v = UXRscLayout.rule(it, kFar);
        if (UXRscLayout.isNum(v))
            {
            hasF = true;
            f = extent - UXRscLayout.num(v);
            }
        else if (v != (Object*)0)
            {
            hasF = self.edgeObject(it, sibs, kFar, v, &f, &farGap);
            }
        v = UXRscLayout.rule(it, kBefore);
        if (v != (Object*)0)
            {
            UXRscLayoutItem* s = UXRscLayout.sibling(sibs, UXRscLayout.str(v));
            if (s != (UXRscLayoutItem*)0)
                {
                if (hasF)
                    {
                    self.fail(it, kBefore, (u8*)"and", String.withCString(kFar));
                    }
                hasF = true;
                farGap = self.gapOf(it, gapV);
                f = self.against(it, s, beforeWhich, farGap);
                }
            }
        v = UXRscLayout.rule(it, kAlignFar);
        if (v != (Object*)0)
            {
            UXRscLayoutItem* s = UXRscLayout.sibling(sibs, UXRscLayout.str(v));
            if (s != (UXRscLayoutItem*)0)
                {
                hasF = true;
                f = horiz ? s.x + s.w : s.y + s.h;
                }
            }
        // the centre
        v = UXRscLayout.rule(it, kCentre);
        if (UXRscLayout.isTrue(v))
            {
            hasC = true;
            c = extent / (i32)2;
            }
        else if (UXRscLayout.str(v) != (String*)0)
            {
            UXRscLayoutItem* s = UXRscLayout.sibling(sibs, UXRscLayout.str(v));
            if (s != (UXRscLayoutItem*)0)
                {
                hasC = true;
                c = horiz ? s.x + s.w / (i32)2 : s.y + s.h / (i32)2;
                }
            }
        // the size
        i32 size = horiz ? it.natW : it.natH;
        bool explicit = false;
        bool fill = false;
        v = UXRscLayout.rule(it, kSize);
        if (UXRscLayout.isNum(v))
            {
            size = UXRscLayout.num(v);
            explicit = true;
            }
        else if (UXRscLayout.str(v) != (String*)0)
            {
            String* s = UXRscLayout.str(v);
            if (s.equals(String.withCString("fill")))
                {
                fill = true;
                }
            else if (!s.equals(String.withCString("natural")))
                {
                self.fail(it, kSize, (u8*)"a number, natural, fill, {same} or {fraction}, not", s);
                }
            }
        else if (v != (Object*)0)
            {
            Map* m = (Map* ?)v;
            Object* same = m != (Map*)0 ? m.get(String.withCString("same")) : (Object*)0;
            Object* frac = m != (Map*)0 ? m.get(String.withCString("fraction")) : (Object*)0;
            if (same != (Object*)0)
                {
                UXRscLayoutItem* s = UXRscLayout.sibling(sibs, UXRscLayout.str(same));
                if (s != (UXRscLayoutItem*)0)
                    {
                    size = horiz ? s.w : s.h;
                    explicit = true;
                    }
                }
            else if (frac != (Object*)0)
                {
                size = (i32)(UXRscLayout.real(frac) * (f64)extent);
                explicit = true;
                }
            }
        // too many on one axis
        i32 given = (hasN ? (i32)1 : (i32)0) + (hasF ? (i32)1 : (i32)0) + (hasC ? (i32)1 : (i32)0) + (explicit ? (i32)1 : (i32)0);
        if (given > (i32)2 || (hasC && (hasN || hasF)))
            {
            self.fail(it, horiz ? (u8*)"horizontal" : (u8*)"vertical", (u8*)"more rules than the axis takes (two of: near edge, far edge, centre, size)", (String*)0);
            }
        // resolve
        i32 pos = (i32)0;
        if (hasN && hasF)
            {
            pos = n;
            size = f - n;
            }
        else if (hasN)
            {
            pos = n;
            if (fill)
                {
                size = extent - n;
                }
            }
        else if (hasF)
            {
            if (fill)
                {
                size = f;
                pos = (i32)0;
                }
            else
                {
                size = self.clamp(it, kMin, kMax, size);
                pos = f - size;
                }
            }
        else if (hasC)
            {
            size = self.clamp(it, kMin, kMax, size);
            pos = c - size / (i32)2;
            }
        else
            {
            pos = (i32)0;
            if (fill)
                {
                size = extent;
                }
            }
        // wrapped text (or a column stack holding some): its height at the width it got
        bool grid = it.cls.equals(String.withCString("UXFormGrid")) && self.gridWraps(it);
        bool wrapped = UXRscLayout.isTrue(UXRscLayout.rule(it, (u8*)"wrap")) || it.view != (Object*)0 || grid ||
                       (it.cls.equals(String.withCString("UXStack")) && UXRscLayout.wrapsAtWidth(it));
        if (!horiz && !explicit && !(hasN && hasF) && wrapped)
            {
            callback hf i32(UXRscLayoutItem * it, i32 w) = it.heightForWidth;
            if (grid)
                {
                // a form grid with a field whose height follows the width: its rows at this width
                size = self.gridAt(it, it.w, false);
                }
            else if (hf)
                {
                i32 hh = hf(it, it.w);
                if (hh > (i32)0)
                    {
                    size = hh;
                    }
                }
            }
        size = self.clamp(it, kMin, kMax, size);
        // placed by its final size: one held at its far edge or centred, whose size the clamp or its text
        // changed, stood by the size it had before (a least height put it below its foot rule)
        if (hasF && !hasN && !fill)
            {
            pos = f - size;
            }
        else if (hasC)
            {
            pos = c - size / (i32)2;
            }
        if (size < (i32)0)
            {
            self.fail(it, kSize, (u8*)"its edges cross: the far edge is before the near one", (String*)0);
            size = (i32)0;
            }
        out[0] = pos;
        out[1] = size;
        out[2] = nearGap;
        out[3] = hasF && !hasN && !hasC ? farGap : (i32)-1;
        }
    i32 clamp(UXRscLayoutItem* it, u8* kMin, u8* kMax, i32 size)
        {
        Object* mn = UXRscLayout.rule(it, kMin);
        Object* mx = UXRscLayout.rule(it, kMax);
        if (UXRscLayout.isNum(mx) && size > UXRscLayout.num(mx))
            {
            size = UXRscLayout.num(mx);
            }
        if (UXRscLayout.isNum(mn) && size < UXRscLayout.num(mn))
            {
            size = UXRscLayout.num(mn);
            }
        return size;
        }
    // An edge given as an object: { "below": "x", "gap": n } and the like.
    bool edgeObject(UXRscLayoutItem* it, Array<UXRscLayoutItem>* sibs, u8* key, Object* v, i32* at, i32* usedGap)
        {
        Map* m = (Map* ?)v;
        if (m == (Map*)0)
            {
            self.fail(it, key, (u8*)"a number or an object like { \"below\": \"id\" }", (String*)0);
            return false;
            }
        u8* names[4];
        names[0] = (u8*)"rightOf";
        names[1] = (u8*)"leftOf";
        names[2] = (u8*)"below";
        names[3] = (u8*)"above";
        for (i32 k = (i32)0; k < (i32)4; k = k + (i32)1)
            {
            String* ref = (String* ?)m.get(String.withCString(names[k]));
            if (ref == (String*)0)
                {
                continue;
                }
            UXRscLayoutItem* s = UXRscLayout.sibling(sibs, ref);
            if (s == (UXRscLayoutItem*)0)
                {
                return false; // reported with the names
                }
            i32 g = self.gapOf(it, m.get(String.withCString("gap")));
            *at = self.against(it, s, k, g);
            *usedGap = g;
            return true;
            }
        self.fail(it, key, (u8*)"an edge object names rightOf, leftOf, below or above", (String*)0);
        return false;
        }

    // ---- stacks ----------------------------------------------------------------------------------
    bool stackIsRow(UXRscLayoutItem* it)
        {
        String* a = UXRscLayout.str(UXRscLayout.rule(it, (u8*)"axis"));
        return a != (String*)0 && a.equals(String.withCString("row"));
        }
    i32 stackSpacing(UXRscLayoutItem* it)
        {
        Object* v = UXRscLayout.rule(it, (u8*)"spacing");
        return v == (Object*)0 ? metrics.standard : self.gapOf(it, v);
        }
    // Children end to end along the axis (hidden ones take nothing), across by `align`, the slack
    // along by `distribute`: natural (left at the end), equal (every child the same), fill (the
    // children with "grow": true share it, or the last child takes it), spaced (equal gaps, the last
    // child at the end).  The arithmetic is UXStackArrange's, as a UXStack built in code uses.
    void layoutStack(UXRscLayoutItem* st)
        {
        bool row = self.stackIsRow(st);
        i32 gap = self.stackSpacing(st);
        i32 pad = UXRscLayout.num(UXRscLayout.rule(st, (u8*)"padding"));
        String* align = UXRscLayout.str(UXRscLayout.rule(st, (u8*)"align"));
        String* dist = UXRscLayout.str(UXRscLayout.rule(st, (u8*)"distribute"));
        i32 across = (row ? st.h : st.w) - (i32)2 * pad;
        Array<UXRscLayoutItem>* shown = new Array();
        for (u32 i = (u32)0; i < st.children.count(); i = i + (u32)1)
            {
            UXRscLayoutItem* c = (UXRscLayoutItem* ?)st.children.get(i);
            if (c.hidden)
                {
                c.w = (i32)0;
                c.h = (i32)0;
                continue;
                }
            shown.add(c);
            }
        i32 n = (i32)shown.count();
        if (n == (i32)0)
            {
            return;
            }
        if (n > (i32)256)
            {
            n = (i32)256;
            }
        i32 mainSz[256];
        i32 crossSz[256];
        i32 grows[256];
        i32 fx[256];
        i32 fy[256];
        i32 fw[256];
        i32 fh[256];
        bool fillAcross = align == (String*)0 || align.equals(String.withCString("fill"));
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXRscLayoutItem* c = (UXRscLayoutItem* ?)shown.get((u32)i);
            mainSz[i] = row ? self.fixedOr(c, (u8*)"width", c.natW) : self.fixedOr(c, (u8*)"height", c.natH);
            if (!row && UXRscLayout.wrapsAtWidth(c))
                {
                // wrapped text in a column: its height at the width the column gives it
                mainSz[i] = UXRscLayout.heightAt(c, fillAcross ? across : self.fixedOr(c, (u8*)"width", c.natW));
                }
            crossSz[i] = row ? self.fixedOr(c, (u8*)"height", c.natH) : self.fixedOr(c, (u8*)"width", c.natW);
            grows[i] = UXRscLayout.isTrue(UXRscLayout.rule(c, (u8*)"grow")) ? (i32)1 : (i32)0;
            }
        i32 al = (i32)UX_STACK_ALIGN_START;
        if (fillAcross)
            {
            al = (i32)UX_STACK_ALIGN_FILL;
            }
        else if (align.equals(String.withCString("centre")))
            {
            al = (i32)UX_STACK_ALIGN_CENTRE;
            }
        else if (align.equals(String.withCString("end")))
            {
            al = (i32)UX_STACK_ALIGN_END;
            }
        i32 di = (i32)UX_STACK_DIST_NATURAL;
        if (dist != (String*)0 && dist.equals(String.withCString("equal")))
            {
            di = (i32)UX_STACK_DIST_EQUAL;
            }
        else if (dist != (String*)0 && dist.equals(String.withCString("fill")))
            {
            di = (i32)UX_STACK_DIST_FILL;
            }
        else if (dist != (String*)0 && dist.equals(String.withCString("spaced")))
            {
            di = (i32)UX_STACK_DIST_SPACED;
            }
        UXStackArrange.arrange(row, gap, pad, pad, pad, pad, al, di, st.w, st.h, n,
                               &mainSz[0], &crossSz[0], &grows[0], &fx[0], &fy[0], &fw[0], &fh[0]);
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXRscLayoutItem* c = (UXRscLayoutItem* ?)shown.get((u32)i);
            c.x = fx[i];
            c.y = fy[i];
            c.w = fw[i];
            c.h = fh[i];
            }
        }
    
    // ---- the form grid ---------------------------------------------------------------------------
    // Children in label, field order; one with "span": true is a whole row.  The label column is as
    // wide as its widest label; labels are against the fields ("labelAlign": "end", the default) or at
    // the start; fields share one leading edge and fill the rest; a label sits centred on its field's
    // row.  "stack": true (a narrow theme) puts each label above its field.  A row whose label or
    // field is hidden goes, and the rest close up.  "spacing" between rows, "columnGap" between label
    // and field, "padding" round it all.
    void gridRows(UXRscLayoutItem* g, Array<UXRscLayoutItem>* labels, Array<UXRscLayoutItem>* fields)
        {
        u32 i = (u32)0;
        while (i < g.children.count())
            {
            UXRscLayoutItem* c = (UXRscLayoutItem* ?)g.children.get(i);
            if (UXRscLayout.isTrue(UXRscLayout.rule(c, (u8*)"span")) || i + (u32)1 >= g.children.count())
                {
                labels.add((UXRscLayoutItem*)0);
                fields.add(c);
                i = i + (u32)1;
                continue;
                }
            labels.add(c);
            fields.add((UXRscLayoutItem* ?)g.children.get(i + (u32)1));
            i = i + (u32)2;
            }
        }
    i32 gridLabelWidth(Array<UXRscLayoutItem>* labels, Array<UXRscLayoutItem>* fields)
        {
        i32 lw = (i32)0;
        for (u32 i = (u32)0; i < labels.count(); i = i + (u32)1)
            {
            UXRscLayoutItem* l = (UXRscLayoutItem* ?)labels.get(i);
            UXRscLayoutItem* f = (UXRscLayoutItem* ?)fields.get(i);
            if (l == (UXRscLayoutItem*)0 || l.hidden || f.hidden)
                {
                continue;
                }
            i32 w = self.fixedOr(l, (u8*)"width", l.natW);
            lw = w > lw ? w : lw;
            }
        return lw;
        }
    void measureGrid(UXRscLayoutItem* g)
        {
        Array<UXRscLayoutItem>* labels = new Array();
        Array<UXRscLayoutItem>* fields = new Array();
        self.gridRows(g, labels, fields);
        bool stack = UXRscLayout.isTrue(UXRscLayout.rule(g, (u8*)"stack"));
        i32 gap = self.stackSpacing(g);
        Object* cg = UXRscLayout.rule(g, (u8*)"columnGap");
        i32 colGap = cg == (Object*)0 ? metrics.standard : self.gapOf(g, cg);
        i32 pad = UXRscLayout.num(UXRscLayout.rule(g, (u8*)"padding"));
        i32 lw = self.gridLabelWidth(labels, fields);
        i32 w = (i32)0;
        i32 h = (i32)0;
        i32 rows = (i32)0;
        for (u32 i = (u32)0; i < fields.count(); i = i + (u32)1)
            {
            UXRscLayoutItem* l = (UXRscLayoutItem* ?)labels.get(i);
            UXRscLayoutItem* f = (UXRscLayoutItem* ?)fields.get(i);
            if (f.hidden || (l != (UXRscLayoutItem*)0 && l.hidden))
                {
                continue;
                }
            i32 fw = self.fixedOr(f, (u8*)"width", f.natW);
            i32 fh = self.fixedOr(f, (u8*)"height", f.natH);
            i32 lh = l != (UXRscLayoutItem*)0 ? self.fixedOr(l, (u8*)"height", l.natH) : (i32)0;
            i32 rowW = l == (UXRscLayoutItem*)0 ? fw : (stack ? (lw > fw ? lw : fw) : lw + colGap + fw);
            i32 rowH = l == (UXRscLayoutItem*)0 ? fh : (stack ? lh + metrics.small + fh : (lh > fh ? lh : fh));
            w = rowW > w ? rowW : w;
            h = h + rowH;
            rows = rows + (i32)1;
            }
        if (rows > (i32)1)
            {
            h = h + gap * (rows - (i32)1);
            }
        g.natW = w + (i32)2 * pad;
        g.natH = h + (i32)2 * pad;
        }
    void layoutGrid(UXRscLayoutItem* g)
        {
        self.gridAt(g, g.w, true);
        }
    // A field's height at width w: its own height for the width when it follows the width (a token
    // field's lines, wrapped text), else its fixed or natural one; within its minHeight and maxHeight.
    i32 fieldHeight(UXRscLayoutItem* f, i32 w)
        {
        i32 h = UXRscLayout.wrapsAtWidth(f) ? UXRscLayout.heightAt(f, w) : self.fixedOr(f, (u8*)"height", f.natH);
        Object* mn = UXRscLayout.rule(f, (u8*)"minHeight");
        Object* mx = UXRscLayout.rule(f, (u8*)"maxHeight");
        if (UXRscLayout.isNum(mn) && h < UXRscLayout.num(mn))
            {
            h = UXRscLayout.num(mn);
            }
        if (UXRscLayout.isNum(mx) && h > UXRscLayout.num(mx))
            {
            h = UXRscLayout.num(mx);
            }
        return h;
        }
    // Whether a grid holds a field whose height follows its width (then the grid's does too).
    bool gridWraps(UXRscLayoutItem* g)
        {
        for (u32 i = (u32)0; i < g.children.count(); i = i + (u32)1)
            {
            UXRscLayoutItem* c = (UXRscLayoutItem* ?)g.children.get(i);
            if (!c.hidden && UXRscLayout.wrapsAtWidth(c))
                {
                return true;
                }
            }
        return false;
        }
    // The grid's rows at `width`: placed when apply, and their height (with the padding) either way.
    i32 gridAt(UXRscLayoutItem* g, i32 width, bool apply)
        {
        Array<UXRscLayoutItem>* labels = new Array();
        Array<UXRscLayoutItem>* fields = new Array();
        self.gridRows(g, labels, fields);
        bool stack = UXRscLayout.isTrue(UXRscLayout.rule(g, (u8*)"stack"));
        String* la = UXRscLayout.str(UXRscLayout.rule(g, (u8*)"labelAlign"));
        bool alignStart = la != (String*)0 && la.equals(String.withCString("start"));
        i32 gap = self.stackSpacing(g);
        Object* cg = UXRscLayout.rule(g, (u8*)"columnGap");
        i32 colGap = cg == (Object*)0 ? metrics.standard : self.gapOf(g, cg);
        i32 pad = UXRscLayout.num(UXRscLayout.rule(g, (u8*)"padding"));
        i32 inner = width - (i32)2 * pad;
        i32 lw = self.gridLabelWidth(labels, fields);
        i32 y = pad;
        bool any = false;
        for (u32 i = (u32)0; i < fields.count(); i = i + (u32)1)
            {
            UXRscLayoutItem* l = (UXRscLayoutItem* ?)labels.get(i);
            UXRscLayoutItem* f = (UXRscLayoutItem* ?)fields.get(i);
            if (f.hidden || (l != (UXRscLayoutItem*)0 && l.hidden))
                {
                if (apply)
                    {
                    f.x = pad;
                    f.y = y;
                    f.w = (i32)0;
                    f.h = (i32)0;
                    if (l != (UXRscLayoutItem*)0)
                        {
                        l.x = pad;
                        l.y = y;
                        l.w = (i32)0;
                        l.h = (i32)0;
                        }
                    }
                continue;
                }
            any = true;
            if (l == (UXRscLayoutItem*)0)
                {
                i32 fh0 = self.fieldHeight(f, inner);
                if (apply)
                    {
                    f.x = pad;
                    f.w = inner;
                    f.y = y;
                    f.h = fh0;
                    }
                y = y + fh0 + gap;
                continue;
                }
            i32 lwn = self.fixedOr(l, (u8*)"width", l.natW);
            i32 lh = self.fixedOr(l, (u8*)"height", l.natH);
            if (stack)
                {
                i32 fhs = self.fieldHeight(f, inner);
                i32 fy = y + lh + metrics.small;
                if (apply)
                    {
                    l.x = pad;
                    l.w = inner;
                    l.y = y;
                    l.h = lh;
                    f.x = pad;
                    f.w = inner;
                    f.y = fy;
                    f.h = fhs;
                    }
                y = fy + fhs + gap;
                continue;
                }
            i32 fw = inner - lw - colGap;
            i32 fh = self.fieldHeight(f, fw);
            i32 rowH = lh > fh ? lh : fh;
            if (apply)
                {
                l.w = lwn;
                l.x = alignStart ? pad : pad + lw - lwn;
                l.h = lh;
                // "firstLine" on a field of several lines (a To field whose chips wrap): its label is centred
                // on the field's first line, that many points high, not on the whole row
                i32 first = UXRscLayout.num(UXRscLayout.rule(f, (u8*)"firstLine"));
                l.y = y + ((first >= lh && first < rowH ? first : rowH) - lh) / (i32)2;
                f.x = pad + lw + colGap;
                f.w = fw;
                f.h = fh;
                f.y = y + (rowH - fh) / (i32)2;
                }
            y = y + rowH + gap;
            }
        // the last row's gap is not the grid's
        return (any ? y - gap : y) + pad;
        }

    // ---- the cell grid ---------------------------------------------------------------------------
    // Cells in "columns" equal columns (a theme sets its own: 3 on a desktop, 2 on a phone), filled
    // row by row, or with "order": "column" down each column first (1-4 down the first of a 12-word
    // phrase in 3 columns, as people write one on paper).  Each row is as tall as its tallest cell;
    // hidden cells take no place.  "spacing" between rows, "columnGap" between columns, "padding".
    i32 cellColumns(UXRscLayoutItem* g)
        {
        i32 n = UXRscLayout.num(UXRscLayout.rule(g, (u8*)"columns"));
        return n < (i32)1 ? (i32)1 : n;
        }
    void shownCells(UXRscLayoutItem* g, Array<UXRscLayoutItem>* out)
        {
        for (u32 i = (u32)0; i < g.children.count(); i = i + (u32)1)
            {
            UXRscLayoutItem* c = (UXRscLayoutItem* ?)g.children.get(i);
            if (c.hidden)
                {
                c.w = (i32)0;
                c.h = (i32)0;
                continue;
                }
            out.add(c);
            }
        }
    // The row and column of the i-th shown cell of n.
    void cellAt(UXRscLayoutItem* g, i32 i, i32 n, i32* row, i32* col)
        {
        i32 cols = self.cellColumns(g);
        i32 rows = (n + cols - (i32)1) / cols;
        String* order = UXRscLayout.str(UXRscLayout.rule(g, (u8*)"order"));
        if (order != (String*)0 && order.equals(String.withCString("column")))
            {
            *col = i / rows;
            *row = i % rows;
            }
        else
            {
            *row = i / cols;
            *col = i % cols;
            }
        }
    void measureCells(UXRscLayoutItem* g)
        {
        Array<UXRscLayoutItem>* cells = new Array();
        self.shownCells(g, cells);
        i32 n = (i32)cells.count();
        i32 cols = self.cellColumns(g);
        i32 rows = (n + cols - (i32)1) / cols;
        i32 gap = self.stackSpacing(g);
        Object* cg = UXRscLayout.rule(g, (u8*)"columnGap");
        i32 colGap = cg == (Object*)0 ? metrics.standard : self.gapOf(g, cg);
        i32 pad = UXRscLayout.num(UXRscLayout.rule(g, (u8*)"padding"));
        i32 cellW = (i32)0;
        i32 rowH[256];
        for (i32 r = (i32)0; r < rows && r < (i32)256; r = r + (i32)1)
            {
            rowH[r] = (i32)0;
            }
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXRscLayoutItem* c = (UXRscLayoutItem* ?)cells.get((u32)i);
            i32 row = (i32)0;
            i32 col = (i32)0;
            self.cellAt(g, i, n, &row, &col);
            i32 cw = self.fixedOr(c, (u8*)"width", c.natW);
            i32 ch = self.fixedOr(c, (u8*)"height", c.natH);
            cellW = cw > cellW ? cw : cellW;
            if (row < (i32)256 && ch > rowH[row])
                {
                rowH[row] = ch;
                }
            }
        i32 h = (i32)0;
        for (i32 r = (i32)0; r < rows && r < (i32)256; r = r + (i32)1)
            {
            h = h + rowH[r];
            }
        if (rows > (i32)1)
            {
            h = h + gap * (rows - (i32)1);
            }
        g.natW = cellW * cols + colGap * (cols - (i32)1) + (i32)2 * pad;
        g.natH = h + (i32)2 * pad;
        }
    void layoutCells(UXRscLayoutItem* g)
        {
        Array<UXRscLayoutItem>* cells = new Array();
        self.shownCells(g, cells);
        i32 n = (i32)cells.count();
        if (n == (i32)0)
            {
            return;
            }
        i32 cols = self.cellColumns(g);
        i32 rows = (n + cols - (i32)1) / cols;
        i32 gap = self.stackSpacing(g);
        Object* cg = UXRscLayout.rule(g, (u8*)"columnGap");
        i32 colGap = cg == (Object*)0 ? metrics.standard : self.gapOf(g, cg);
        i32 pad = UXRscLayout.num(UXRscLayout.rule(g, (u8*)"padding"));
        i32 cellW = (g.w - (i32)2 * pad - colGap * (cols - (i32)1)) / cols;
        i32 rowH[256];
        i32 rowY[256];
        for (i32 r = (i32)0; r < rows && r < (i32)256; r = r + (i32)1)
            {
            rowH[r] = (i32)0;
            }
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXRscLayoutItem* c = (UXRscLayoutItem* ?)cells.get((u32)i);
            i32 row = (i32)0;
            i32 col = (i32)0;
            self.cellAt(g, i, n, &row, &col);
            i32 ch = self.fixedOr(c, (u8*)"height", c.natH);
            if (row < (i32)256 && ch > rowH[row])
                {
                rowH[row] = ch;
                }
            }
        i32 y = pad;
        for (i32 r = (i32)0; r < rows && r < (i32)256; r = r + (i32)1)
            {
            rowY[r] = y;
            y = y + rowH[r] + gap;
            }
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXRscLayoutItem* c = (UXRscLayoutItem* ?)cells.get((u32)i);
            i32 row = (i32)0;
            i32 col = (i32)0;
            self.cellAt(g, i, n, &row, &col);
            c.x = pad + col * (cellW + colGap);
            c.w = cellW;
            c.y = row < (i32)256 ? rowY[row] : pad;
            c.h = row < (i32)256 ? rowH[row] : c.natH;
            }
        }
    }

// A column stack's height at width w: its children's at the width each gets (wrapped text broken to
// it), with the spacing between them and the padding round them.
i32 uxRscStackHeight(UXRscLayoutItem* st, i32 w)
    {
    i32 inner = w - (i32)2 * st.stackPad;
    i32 total = (i32)0;
    i32 shown = (i32)0;
    for (u32 i = (u32)0; i < st.children.count(); i = i + (u32)1)
        {
        UXRscLayoutItem* c = (UXRscLayoutItem* ?)st.children.get(i);
        if (c.hidden)
            {
            continue;
            }
        total = total + UXRscLayout.heightAt(c, inner);
        shown = shown + (i32)1;
        }
    if (shown > (i32)1)
        {
        total = total + st.stackGap * (shown - (i32)1);
        }
    return total + (i32)2 * st.stackPad;
    }
