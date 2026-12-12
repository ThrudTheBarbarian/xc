// UXRule.xc — a rule as data: "if any/all of these conditions hold, do these actions", and the
// vocabulary an app describes its rules with.  Nothing about any one domain is built in: the app names
// every field, operator, choice and action, each by an id of its own choosing and a display name it
// can localise; UXKit supplies only the generic value kinds, a default operator set for each, and the
// units of a duration.  UXRuleEditor (UXRuleEditor.xc) edits a rule; the app stores it as JSON and runs
// it itself, recognising its own ids when the rule comes back.
//
//     UXRuleVocabulary* v = new UXRuleVocabulary();
//     v.addField((u8*)"temp", (u8*)"Kiln temperature", UX_RULE_NUMBER).setSuffix((u8*)"°C");
//     v.addField((u8*)"shift", (u8*)"Shift", UX_RULE_CHOICE).addChoice((u8*)"a", (u8*)"Early").addChoice((u8*)"b", (u8*)"Late");
//     v.addAction((u8*)"feed", (u8*)"Reduce feed rate").addArgument(UX_RULE_NUMBER, (u8*)"Rate").setSuffix((u8*)"t/h");
//     v.addAction((u8*)"stop", (u8*)"Stop kiln");                      // an action with no argument
//
//     UXRule* r = UXRule.fromJSON(saved);      // nil if the text is not a rule
//     String* text = r.toJSON();
//
// The JSON form, all ids and values as strings:
//     {"match":"any"|"all",
//      "conditions":[{"field":id,"args":[...],"operator":id,"value":s}, ...],
//      "actions":[{"action":id,"args":[...]}, ...]}
// A value is text as typed, a number, a date (2026-12-01), a choice's id, "true"/"false", or a
// duration as a whole number and a unit id ("6 month").
#import "Array.xc"
#import "UXString.xc"
#if !ARCH_6502
#import "JSON.xc"
#endif

// The value kinds.
#define UX_RULE_TEXT 0
#define UX_RULE_NUMBER 1
#define UX_RULE_DATE 2      // a date as text (2026-12-01)
#define UX_RULE_CHOICE 3    // one of a list the app supplies
#define UX_RULE_BOOL 4      // true or false; a condition on a boolean field has no operator
#define UX_RULE_DURATION 5  // a whole number and a unit
#define UX_RULE_NONE 6      // no value

// One of a list: the id stored in the rule, and the name shown.
class UXRuleChoice : Object
    {
    String* id;
    String* name;
    static UXRuleChoice* make(u8* id, u8* name)
        {
        UXRuleChoice* c = new UXRuleChoice();
        c.id = String.withCString(id);
        c.name = String.withCString(name != (u8*)0 ? name : id);
        return c;
        }
    }

// The shape of one argument or value: its kind, its name (a text field's placeholder, the word a
// screen reader says), its choices (CHOICE), and a unit shown after it (°C, %).
class UXRuleArg : Object
    {
    i32 kind;
    String* name;
    Array* choices;   // UXRuleChoice
    String* suffix;
    UXRuleArg* addChoice(u8* id, u8* name)
        {
        if (choices == (Array*)0)
            {
            choices = new Array();
            }
        choices.add((Object*)UXRuleChoice.make(id, name));
        return self;
        }
    UXRuleArg* setSuffix(u8* s)
        {
        suffix = s != (u8*)0 ? String.withCString(s) : (String*)0;
        return self;
        }
    }

// A thing a condition can test: its id, its name, its value's kind, the arguments it takes before
// its operator (zero or more: a header's name), the operators it offers (nil: its kind's defaults),
// its choices, and its value's unit.
class UXRuleField : Object
    {
    String* id;
    String* name;
    i32 kind;
    Array* args;        // UXRuleArg
    Array* operators;   // String ids; nil: UXRuleVocabulary.defaultOperators(kind)
    Array* choices;     // UXRuleChoice
    String* suffix;
    UXRuleField* addChoice(u8* id, u8* name)
        {
        if (choices == (Array*)0)
            {
            choices = new Array();
            }
        choices.add((Object*)UXRuleChoice.make(id, name));
        return self;
        }
    // One more argument before the operator, of kind TEXT unless addArgumentOf says otherwise.
    UXRuleField* addArgument(u8* name)
        {
        self.addArgumentOf((i32)UX_RULE_TEXT, name);
        return self;
        }
    UXRuleArg* addArgumentOf(i32 kind, u8* name)
        {
        if (args == (Array*)0)
            {
            args = new Array();
            }
        UXRuleArg* a = new UXRuleArg();
        a.kind = kind;
        a.name = String.withCString(name != (u8*)0 ? name : (u8*)"");
        args.add((Object*)a);
        return a;
        }
    UXRuleField* addOperator(u8* id)
        {
        if (operators == (Array*)0)
            {
            operators = new Array();
            }
        operators.add((Object*)String.withCString(id));
        return self;
        }
    UXRuleField* setSuffix(u8* s)
        {
        suffix = s != (u8*)0 ? String.withCString(s) : (String*)0;
        return self;
        }
    i32 argCount(void)
        {
        return args != (Array*)0 ? (i32)args.count() : (i32)0;
        }
    UXRuleArg* argAt(i32 i)
        {
        return (UXRuleArg* ?)args.get((u32)i);
        }
    }

// A thing an action can do, and its arguments (zero or more).
class UXRuleActionKind : Object
    {
    String* id;
    String* name;
    Array* args;   // UXRuleArg
    // One more argument; returns it, for its choices and unit.
    UXRuleArg* addArgument(i32 kind, u8* name)
        {
        if (args == (Array*)0)
            {
            args = new Array();
            }
        UXRuleArg* a = new UXRuleArg();
        a.kind = kind;
        a.name = String.withCString(name != (u8*)0 ? name : (u8*)"");
        args.add((Object*)a);
        return a;
        }
    i32 argCount(void)
        {
        return args != (Array*)0 ? (i32)args.count() : (i32)0;
        }
    UXRuleArg* argAt(i32 i)
        {
        return (UXRuleArg* ?)args.get((u32)i);
        }
    }

// The fields and actions an app's rules are made of, in the order its menus show them, and the
// names of the generic words (operators, units, true and false), which the app may replace.
class UXRuleVocabulary : Object
    {
    Array* fields;
    Array* actions;
    Map* names;   // a generic id ("op.contains", "unit.month", "bool.true") to the name shown
    void init(void)
        {
        fields = new Array();
        actions = new Array();
        names = new Map();
        }
    UXRuleField* addField(u8* id, u8* name, i32 kind)
        {
        UXRuleField* f = new UXRuleField();
        f.id = String.withCString(id);
        f.name = String.withCString(name);
        f.kind = kind;
        fields.add((Object*)f);
        return f;
        }
    UXRuleActionKind* addAction(u8* id, u8* name)
        {
        UXRuleActionKind* a = new UXRuleActionKind();
        a.id = String.withCString(id);
        a.name = String.withCString(name);
        actions.add((Object*)a);
        return a;
        }
    i32 fieldCount(void)
        {
        return (i32)fields.count();
        }
    UXRuleField* fieldAt(i32 i)
        {
        return (UXRuleField* ?)fields.get((u32)i);
        }
    i32 actionCount(void)
        {
        return (i32)actions.count();
        }
    UXRuleActionKind* actionAt(i32 i)
        {
        return (UXRuleActionKind* ?)actions.get((u32)i);
        }
    UXRuleField* field(u8* id)
        {
        for (i32 i = (i32)0; id != (u8*)0 && i < (i32)fields.count(); i = i + (i32)1)
            {
            if (UXStr.same(self.fieldAt(i).id.cString(), id))
                {
                return self.fieldAt(i);
                }
            }
        return (UXRuleField*)0;
        }
    UXRuleActionKind* action(u8* id)
        {
        for (i32 i = (i32)0; id != (u8*)0 && i < (i32)actions.count(); i = i + (i32)1)
            {
            if (UXStr.same(self.actionAt(i).id.cString(), id))
                {
                return self.actionAt(i);
                }
            }
        return (UXRuleActionKind*)0;
        }

    // ---- operators --------------------------------------------------------------------------------
    // The operator ids a field offers: its own, else its kind's defaults.  A boolean field has none.
    Array* operatorsFor(UXRuleField* f)
        {
        if (f == (UXRuleField*)0 || f.kind == (i32)UX_RULE_BOOL)
            {
            return new Array();
            }
        return f.operators != (Array*)0 ? f.operators : UXRuleVocabulary.defaultOperators(f.kind);
        }
    // The default operator ids for a value kind, which an app may use, replace (addOperator) or ignore.
    //   text:     contains notContains beginsWith endsWith is isNot matches
    //   number:   eq ne lt gt le ge
    //   date:     before after inLast (whose value is a duration)
    //   duration: eq lt gt
    //   choice:   is isNot
    static Array* defaultOperators(i32 kind)
        {
        Array* a = new Array();
        u8* ids = (u8*)"";
        if (kind == (i32)UX_RULE_TEXT)
            {
            ids = (u8*)"contains notContains beginsWith endsWith is isNot matches";
            }
        else if (kind == (i32)UX_RULE_NUMBER)
            {
            ids = (u8*)"eq ne lt gt le ge";
            }
        else if (kind == (i32)UX_RULE_DATE)
            {
            ids = (u8*)"before after inLast";
            }
        else if (kind == (i32)UX_RULE_DURATION)
            {
            ids = (u8*)"eq lt gt";
            }
        else if (kind == (i32)UX_RULE_CHOICE)
            {
            ids = (u8*)"is isNot";
            }
        i32 s = (i32)0;
        i32 i = (i32)0;
        while (true)
            {
            if (ids[i] == (u8)' ' || ids[i] == (u8)0)
                {
                if (i > s)
                    {
                    u8* w = UXStr.dup(ids + s);
                    w[i - s] = (u8)0;
                    a.add((Object*)String.withCString(w));
                    free((pointer)w);
                    }
                if (ids[i] == (u8)0)
                    {
                    break;
                    }
                s = i + (i32)1;
                }
            i = i + (i32)1;
            }
        return a;
        }
    bool offers(UXRuleField* f, u8* op)
        {
        Array* ops = self.operatorsFor(f);
        for (u32 i = (u32)0; op != (u8*)0 && i < ops.count(); i = i + (u32)1)
            {
            if (UXStr.same(((String*)ops.get(i)).cString(), op))
                {
                return true;
                }
            }
        return false;
        }
    // What a condition's value is entered as: "in the last" takes a duration whatever the field.
    static i32 valueKind(UXRuleField* f, u8* op)
        {
        if (f == (UXRuleField*)0)
            {
            return (i32)UX_RULE_TEXT;
            }
        if (op != (u8*)0 && UXStr.same(op, (u8*)"inLast"))
            {
            return (i32)UX_RULE_DURATION;
            }
        return f.kind;
        }

    // ---- the generic words ------------------------------------------------------------------------
    // Replace the name shown for a generic id: an operator ("op.contains"), a unit ("unit.month"), or
    // true and false ("bool.true", "bool.false").  For an app's own language.
    void setName(u8* key, u8* name)
        {
        names.set((Hashable*)String.withCString(key), (Object*)String.withCString(name));
        }
    u8* nameOf(u8* key, u8* fallback)
        {
        String* s = (String* ?)names.get((Hashable*)String.withCString(key));
        return s != (String*)0 ? s.cString() : fallback;
        }
    u8* operatorName(u8* op)
        {
        u8* d = op != (u8*)0 ? op : (u8*)"";
        if (UXStr.same(d, (u8*)"contains")) { d = (u8*)"contains"; }
        else if (UXStr.same(d, (u8*)"notContains")) { d = (u8*)"does not contain"; }
        else if (UXStr.same(d, (u8*)"beginsWith")) { d = (u8*)"begins with"; }
        else if (UXStr.same(d, (u8*)"endsWith")) { d = (u8*)"ends with"; }
        else if (UXStr.same(d, (u8*)"isNot")) { d = (u8*)"is not"; }
        else if (UXStr.same(d, (u8*)"eq")) { d = (u8*)"="; }
        else if (UXStr.same(d, (u8*)"ne")) { d = (u8*)"≠"; }
        else if (UXStr.same(d, (u8*)"lt")) { d = (u8*)"<"; }
        else if (UXStr.same(d, (u8*)"gt")) { d = (u8*)">"; }
        else if (UXStr.same(d, (u8*)"le")) { d = (u8*)"≤"; }
        else if (UXStr.same(d, (u8*)"ge")) { d = (u8*)"≥"; }
        else if (UXStr.same(d, (u8*)"before")) { d = (u8*)"is before"; }
        else if (UXStr.same(d, (u8*)"after")) { d = (u8*)"is after"; }
        else if (UXStr.same(d, (u8*)"inLast")) { d = (u8*)"is in the last"; }
        return self.nameOf(UXStr.append((u8*)"op.", op != (u8*)0 ? op : (u8*)""), d);
        }
    static i32 unitCount(void)
        {
        return (i32)6;
        }
    // A duration's unit ids, shortest first.
    static u8* unitAt(i32 i)
        {
        u8* u[6];
        u[0] = (u8*)"minute"; u[1] = (u8*)"hour"; u[2] = (u8*)"day"; u[3] = (u8*)"week"; u[4] = (u8*)"month"; u[5] = (u8*)"year";
        return u[i];
        }
    u8* unitName(u8* unit)
        {
        u8* d = UXStr.append(unit, (u8*)"s"); // minutes, hours, ...
        return self.nameOf(UXStr.append((u8*)"unit.", unit), d);
        }
    u8* boolName(bool b)
        {
        return b ? self.nameOf((u8*)"bool.true", (u8*)"yes") : self.nameOf((u8*)"bool.false", (u8*)"no");
        }
    // A stored value as shown: a choice's name, yes/no, "6 months", else the value itself.
    String* display(i32 kind, Array* choices, u8* value)
        {
        if (kind == (i32)UX_RULE_CHOICE && choices != (Array*)0)
            {
            for (u32 i = (u32)0; i < choices.count(); i = i + (u32)1)
                {
                UXRuleChoice* c = (UXRuleChoice*)choices.get(i);
                if (UXStr.same(c.id.cString(), value))
                    {
                    return c.name;
                    }
                }
            }
        if (kind == (i32)UX_RULE_BOOL)
            {
            return String.withCString(self.boolName(UXStr.same(value, (u8*)"true")));
            }
        if (kind == (i32)UX_RULE_DURATION && UXRule.isDuration(value))
            {
            i32 sp = (i32)0;
            while (value[sp] != (u8)' ')
                {
                sp = sp + (i32)1;
                }
            String* s = String.withCString(value);
            String* n = s.substringBytes((u32)0, (u32)sp);
            n.append(String.withCString((u8*)" "));
            n.append(String.withCString(self.unitName(value + sp + (i32)1)));
            return n;
            }
        return String.withCString(value != (u8*)0 ? value : (u8*)"");
        }
    }

// One "field [args] operator value" line, as ids and values.
class UXRuleCondition : Object
    {
    String* field;
    Array* args;   // String
    String* op;
    String* value;
    void init(void)
        {
        field = String.withCString((u8*)"");
        args = new Array();
        op = String.withCString((u8*)"");
        value = String.withCString((u8*)"");
        }
    static UXRuleCondition* make(u8* field, u8* op, u8* value)
        {
        UXRuleCondition* c = new UXRuleCondition();
        c.field = String.withCString(field != (u8*)0 ? field : (u8*)"");
        c.op = String.withCString(op != (u8*)0 ? op : (u8*)"");
        c.value = String.withCString(value != (u8*)0 ? value : (u8*)"");
        return c;
        }
    UXRuleCondition* addArg(u8* s)
        {
        args.add((Object*)String.withCString(s != (u8*)0 ? s : (u8*)""));
        return self;
        }
    u8* argAt(i32 i)
        {
        return i < (i32)args.count() ? ((String*)args.get((u32)i)).cString() : (u8*)"";
        }
    void setArg(i32 i, u8* s)
        {
        while ((i32)args.count() <= i)
            {
            args.add((Object*)String.withCString((u8*)""));
            }
        args.set((u32)i, (Object*)String.withCString(s != (u8*)0 ? s : (u8*)""));
        }
    }

// One "action args" line.
class UXRuleAction : Object
    {
    String* action;
    Array* args;   // String
    void init(void)
        {
        action = String.withCString((u8*)"");
        args = new Array();
        }
    static UXRuleAction* make(u8* action)
        {
        UXRuleAction* a = new UXRuleAction();
        a.action = String.withCString(action != (u8*)0 ? action : (u8*)"");
        return a;
        }
    UXRuleAction* addArg(u8* s)
        {
        args.add((Object*)String.withCString(s != (u8*)0 ? s : (u8*)""));
        return self;
        }
    u8* argAt(i32 i)
        {
        return i < (i32)args.count() ? ((String*)args.get((u32)i)).cString() : (u8*)"";
        }
    void setArg(i32 i, u8* s)
        {
        while ((i32)args.count() <= i)
            {
            args.add((Object*)String.withCString((u8*)""));
            }
        args.set((u32)i, (Object*)String.withCString(s != (u8*)0 ? s : (u8*)""));
        }
    }

class UXRule : Object
    {
    bool matchAll;       // all conditions must hold (else any one)
    Array* conditions;   // UXRuleCondition
    Array* actions;      // UXRuleAction
    void init(void)
        {
        matchAll = true;
        conditions = new Array();
        actions = new Array();
        }

    i32 conditionCount(void)
        {
        return (i32)conditions.count();
        }
    UXRuleCondition* conditionAt(i32 i)
        {
        return (UXRuleCondition* ?)conditions.get((u32)i);
        }
    UXRuleCondition* addCondition(u8* field, u8* op, u8* value)
        {
        UXRuleCondition* c = UXRuleCondition.make(field, op, value);
        conditions.add((Object*)c);
        return c;
        }
    void insertCondition(i32 at, UXRuleCondition* c)
        {
        conditions.insert((u32)at, (Object*)c);
        }
    void removeConditionAt(i32 i)
        {
        conditions.removeAt((u32)i);
        }
    i32 actionCount(void)
        {
        return (i32)actions.count();
        }
    UXRuleAction* actionAt(i32 i)
        {
        return (UXRuleAction* ?)actions.get((u32)i);
        }
    UXRuleAction* addAction(u8* action)
        {
        UXRuleAction* a = UXRuleAction.make(action);
        actions.add((Object*)a);
        return a;
        }
    void insertAction(i32 at, UXRuleAction* a)
        {
        actions.insert((u32)at, (Object*)a);
        }
    void removeActionAt(i32 i)
        {
        actions.removeAt((u32)i);
        }

    // ---- validity -------------------------------------------------------------------------------
    // A value of kind k is complete: text, a date or a choice not empty; a number a number; a
    // boolean true or false; a duration "N unit"; NONE anything.
    static bool complete(i32 k, Array* choices, u8* v)
        {
        if (k == (i32)UX_RULE_NONE)
            {
            return true;
            }
        if (v == (u8*)0 || v[0] == (u8)0)
            {
            return false;
            }
        if (k == (i32)UX_RULE_NUMBER)
            {
            return UXRule.isNumber(v);
            }
        if (k == (i32)UX_RULE_BOOL)
            {
            return UXStr.same(v, (u8*)"true") || UXStr.same(v, (u8*)"false");
            }
        if (k == (i32)UX_RULE_DURATION)
            {
            return UXRule.isDuration(v);
            }
        if (k == (i32)UX_RULE_CHOICE && choices != (Array*)0)
            {
            for (u32 i = (u32)0; i < choices.count(); i = i + (u32)1)
                {
                if (UXStr.same(((UXRuleChoice*)choices.get(i)).id.cString(), v))
                    {
                    return true;
                    }
                }
            return false;
            }
        return true;
        }
    // A condition is valid when its field is known, each argument is complete, its operator is one the
    // field offers (a boolean needs none), and its value is complete.
    bool conditionValid(UXRuleVocabulary* v, i32 i)
        {
        UXRuleCondition* c = self.conditionAt(i);
        UXRuleField* f = v.field(c.field.cString());
        if (f == (UXRuleField*)0)
            {
            return false;
            }
        for (i32 a = (i32)0; a < f.argCount(); a = a + (i32)1)
            {
            UXRuleArg* g = f.argAt(a);
            if (!UXRule.complete(g.kind, g.choices, c.argAt(a)))
                {
                return false;
                }
            }
        if (f.kind != (i32)UX_RULE_BOOL && !v.offers(f, c.op.cString()))
            {
            return false;
            }
        return UXRule.complete(UXRuleVocabulary.valueKind(f, c.op.cString()), f.choices, c.value.cString());
        }
    bool actionValid(UXRuleVocabulary* v, i32 i)
        {
        UXRuleAction* a = self.actionAt(i);
        UXRuleActionKind* k = v.action(a.action.cString());
        if (k == (UXRuleActionKind*)0)
            {
            return false;
            }
        for (i32 n = (i32)0; n < k.argCount(); n = n + (i32)1)
            {
            UXRuleArg* g = k.argAt(n);
            if (!UXRule.complete(g.kind, g.choices, a.argAt(n)))
                {
                return false;
                }
            }
        return true;
        }
    // Every condition and every action valid, and at least one of each.
    bool isValid(UXRuleVocabulary* v)
        {
        if (self.conditionCount() == (i32)0 || self.actionCount() == (i32)0)
            {
            return false;
            }
        for (i32 i = (i32)0; i < self.conditionCount(); i = i + (i32)1)
            {
            if (!self.conditionValid(v, i))
                {
                return false;
                }
            }
        for (i32 j = (i32)0; j < self.actionCount(); j = j + (i32)1)
            {
            if (!self.actionValid(v, j))
                {
                return false;
                }
            }
        return true;
        }
    static bool isNumber(u8* s)
        {
        i32 i = (i32)0;
        if (s == (u8*)0 || s[0] == (u8)0)
            {
            return false;
            }
        if (s[0] == (u8)'-')
            {
            i = (i32)1;
            }
        bool digits = false;
        bool point = false;
        while (s[i] != (u8)0)
            {
            if (s[i] >= (u8)'0' && s[i] <= (u8)'9')
                {
                digits = true;
                }
            else if (s[i] == (u8)'.' && !point)
                {
                point = true;
                }
            else
                {
                return false;
                }
            i = i + (i32)1;
            }
        return digits;
        }
    // "6 month": a whole number, one space, one of the unit ids.
    static bool isDuration(u8* s)
        {
        if (s == (u8*)0)
            {
            return false;
            }
        i32 i = (i32)0;
        while (s[i] >= (u8)'0' && s[i] <= (u8)'9')
            {
            i = i + (i32)1;
            }
        if (i == (i32)0 || s[i] != (u8)' ')
            {
            return false;
            }
        for (i32 u = (i32)0; u < UXRuleVocabulary.unitCount(); u = u + (i32)1)
            {
            if (UXStr.same(s + i + (i32)1, UXRuleVocabulary.unitAt(u)))
                {
                return true;
                }
            }
        return false;
        }

    // ---- reading ---------------------------------------------------------------------------------
    static void word(String* s, String* w, String* suffix)
        {
        if (w == (String*)0 || w.byteLength() == (u32)0)
            {
            return;
            }
        if (s.byteLength() > (u32)0)
            {
            s.append(String.withCString((u8*)" "));
            }
        s.append(w);
        if (suffix != (String*)0)
            {
            s.append(String.withCString((u8*)" "));
            s.append(suffix);
            }
        }
    // A condition as the words shown: "From contains bob", "Kiln temperature > 1450 °C".
    String* conditionSentence(UXRuleVocabulary* v, i32 i)
        {
        UXRuleCondition* c = self.conditionAt(i);
        UXRuleField* f = v.field(c.field.cString());
        String* s = String.withCString(f != (UXRuleField*)0 ? f.name.cString() : c.field.cString());
        for (i32 a = (i32)0; f != (UXRuleField*)0 && a < f.argCount(); a = a + (i32)1)
            {
            UXRuleArg* g = f.argAt(a);
            UXRule.word(s, v.display(g.kind, g.choices, c.argAt(a)), g.suffix);
            }
        if (f != (UXRuleField*)0 && f.kind == (i32)UX_RULE_BOOL)
            {
            UXRule.word(s, v.display((i32)UX_RULE_BOOL, (Array*)0, c.value.cString()), (String*)0);
            return s;
            }
        UXRule.word(s, String.withCString(v.operatorName(c.op.cString())), (String*)0);
        i32 vk = UXRuleVocabulary.valueKind(f, c.op.cString());
        UXRule.word(s, v.display(vk, f != (UXRuleField*)0 ? f.choices : (Array*)0, c.value.cString()),
                    f != (UXRuleField*)0 && vk == f.kind ? f.suffix : (String*)0);
        return s;
        }
    // An action as the words shown: "Move to Archive", "Stop kiln", "Reduce feed rate 12 t/h".
    String* actionSentence(UXRuleVocabulary* v, i32 i)
        {
        UXRuleAction* a = self.actionAt(i);
        UXRuleActionKind* k = v.action(a.action.cString());
        String* s = String.withCString(k != (UXRuleActionKind*)0 ? k.name.cString() : a.action.cString());
        for (i32 n = (i32)0; k != (UXRuleActionKind*)0 && n < k.argCount(); n = n + (i32)1)
            {
            UXRuleArg* g = k.argAt(n);
            UXRule.word(s, v.display(g.kind, g.choices, a.argAt(n)), g.suffix);
            }
        return s;
        }

    // ---- storing ---------------------------------------------------------------------------------
    static Array* copyArgs(Array* a)
        {
        Array* out = new Array();
        for (u32 i = (u32)0; a != (Array*)0 && i < a.count(); i = i + (u32)1)
            {
            out.add(a.get(i));
            }
        return out;
        }
    Map* toMap(void)
        {
        Map* m = new Map();
        m.set((Hashable*)String.withCString((u8*)"match"), (Object*)String.withCString(matchAll ? (u8*)"all" : (u8*)"any"));
        Array* cs = new Array();
        for (i32 i = (i32)0; i < self.conditionCount(); i = i + (i32)1)
            {
            UXRuleCondition* c = self.conditionAt(i);
            Map* cm = new Map();
            cm.set((Hashable*)String.withCString((u8*)"field"), (Object*)c.field);
            if (c.args.count() > (u32)0)
                {
                cm.set((Hashable*)String.withCString((u8*)"args"), (Object*)UXRule.copyArgs(c.args));
                }
            if (c.op.byteLength() > (u32)0)
                {
                cm.set((Hashable*)String.withCString((u8*)"operator"), (Object*)c.op);
                }
            cm.set((Hashable*)String.withCString((u8*)"value"), (Object*)c.value);
            cs.add((Object*)cm);
            }
        m.set((Hashable*)String.withCString((u8*)"conditions"), (Object*)cs);
        Array* as = new Array();
        for (i32 j = (i32)0; j < self.actionCount(); j = j + (i32)1)
            {
            UXRuleAction* a = self.actionAt(j);
            Map* am = new Map();
            am.set((Hashable*)String.withCString((u8*)"action"), (Object*)a.action);
            if (a.args.count() > (u32)0)
                {
                am.set((Hashable*)String.withCString((u8*)"args"), (Object*)UXRule.copyArgs(a.args));
                }
            as.add((Object*)am);
            }
        m.set((Hashable*)String.withCString((u8*)"actions"), (Object*)as);
        return m;
        }
    static u8* str(Map* m, u8* key)
        {
        String* s = (String* ?)m.get((Hashable*)String.withCString(key));
        return s != (String*)0 ? s.cString() : (u8*)"";
        }
    static Array* strs(Map* m, u8* key)
        {
        Array* out = new Array();
        Array* a = (Array* ?)m.get((Hashable*)String.withCString(key));
        for (u32 i = (u32)0; a != (Array*)0 && i < a.count(); i = i + (u32)1)
            {
            String* s = (String* ?)a.get(i);
            out.add((Object*)(s != (String*)0 ? s : String.withCString((u8*)"")));
            }
        return out;
        }
    // A rule from toMap's form; nil if m is not one.
    static UXRule* fromMap(Map* m)
        {
        if (m == (Map*)0)
            {
            return (UXRule*)0;
            }
        Array* cs = (Array* ?)m.get((Hashable*)String.withCString((u8*)"conditions"));
        Array* as = (Array* ?)m.get((Hashable*)String.withCString((u8*)"actions"));
        if (cs == (Array*)0 || as == (Array*)0)
            {
            return (UXRule*)0;
            }
        UXRule* r = new UXRule();
        r.matchAll = !UXStr.same(UXRule.str(m, (u8*)"match"), (u8*)"any");
        for (u32 i = (u32)0; i < cs.count(); i = i + (u32)1)
            {
            Map* cm = (Map* ?)cs.get(i);
            if (cm != (Map*)0)
                {
                UXRuleCondition* c = r.addCondition(UXRule.str(cm, (u8*)"field"), UXRule.str(cm, (u8*)"operator"), UXRule.str(cm, (u8*)"value"));
                c.args = UXRule.strs(cm, (u8*)"args");
                }
            }
        for (u32 j = (u32)0; j < as.count(); j = j + (u32)1)
            {
            Map* am = (Map* ?)as.get(j);
            if (am != (Map*)0)
                {
                UXRuleAction* a = r.addAction(UXRule.str(am, (u8*)"action"));
                a.args = UXRule.strs(am, (u8*)"args");
                }
            }
        return r;
        }
#if !ARCH_6502
    String* toJSON(void)
        {
        String* s = (String*)0;
        try
            {
            s = JSON.stringify((Object*)self.toMap());
            }
        catch (JSONError e)
            {
            return (String*)0; // not reached: the map holds only strings, arrays and maps
            }
        return s;
        }
    // A rule from toJSON's text; nil if the text is not JSON or not a rule.
    static UXRule* fromJSON(String* text)
        {
        if (text == (String*)0)
            {
            return (UXRule*)0;
            }
        Object* o = (Object*)0;
        try
            {
            o = JSON.parse(text);
            }
        catch (JSONError e)
            {
            return (UXRule*)0;
            }
        return UXRule.fromMap((Map* ?)o);
        }
#endif
    }
