// UXRuleEditor.xc — a rules sheet: "If [any|all] of the following conditions are met:", condition rows
// (field, its arguments, operator, value, − and +), "Perform the following actions:", action rows
// (action, its arguments, − and +).  It edits a UXRule (UXRule.xc) in the app's vocabulary, which it
// takes from a UXRuleVocabulary the app builds, or from its delegate, which can also give the operators
// and choices for one line from what the others say (the choices for a field after another one),
// judge a line, and hear each change.  Nothing about any one domain is built in: every word shown is
// the app's, or a generic one it can replace (UXRuleEditorText, UXRuleVocabulary.setName).
//
//     UXRuleEditor* ed = new UXRuleEditor();
//     content.addSubview(ed, UXGeom.make((i16)20, (i16)20, (i16)560, (i16)0)); // its height follows its rows
//     ed.setVocabulary(vocab);                     // or ed.setDelegate(self), answering ruleEditorVocabulary
//     ed.setRule(UXRule.fromJSON(saved));          // nil: a new rule, one condition and one action
//     ed.onChange = &self.ruleChanged;             // every edit; ed.rule() is the rule as edited
//     ed.onHeightChange = &self.ruleResized;       // a line added or removed: lay the window out again
//     ... ed.isValid() before saving ...
//
// It is built from the platform's own controls (pop-up buttons, text fields, buttons), so it looks
// native on every backend.  There is always at least one condition and one action: − on the last one
// clears it.  A line that is not complete has a red bar at its left edge.  Each line reads as its
// words ("Condition 2: From contains bob"), and Tab goes through its controls in order.
#import "UXView.xc"
#import "UXControl.xc"
#import "UXPopUpButton.xc"
#import "UXRule.xc"

#define UX_RULE_ROW_H 28   // one line
#define UX_RULE_GAP 6      // between lines
#define UX_RULE_MARK 8     // the left margin the invalid mark is drawn in
#define UX_RULE_BTN 32     // a − or + button's width: AppKit's push button needs 29 for either, or its bezel is cut
#define UX_RULE_VALUE_MIN 80 // the narrowest a value field (or the last pop-up) is still usable at
#define UX_RULE_LINE_GAP 4 // between a narrow line's two rows
#define UX_RULE_UNIT_MIN 56 // a duration's unit pop-up, at its narrowest

// What the editor asks of, and tells, its delegate.  Every method is optional.
protocol UXRuleEditorDelegate
    {
    // The vocabulary, when the app gives it this way rather than with setVocabulary.
    optional UXRuleVocabulary* ruleEditorVocabulary(UXRuleEditor* e);
    // The operator ids for condition i's field now (nil: the field's own).
    optional Array* ruleEditorOperators(UXRuleEditor* e, i32 condition, UXRuleField* f);
    // The choices (UXRuleChoice) for condition i's argument arg, or its value when arg is -1 (nil:
    // the vocabulary's).  The rule as it stands is e.rule(), so a choice can follow another line.
    optional Array* ruleEditorChoices(UXRuleEditor* e, i32 condition, i32 arg);
    // The same for action i's argument arg.
    optional Array* ruleEditorActionChoices(UXRuleEditor* e, i32 action, i32 arg);
    // Whether a complete line is acceptable (a temperature in range, a pattern that compiles).  False
    // marks the line and makes the rule invalid.
    optional bool ruleEditorConditionIsValid(UXRuleEditor* e, i32 condition);
    optional bool ruleEditorActionIsValid(UXRuleEditor* e, i32 action);
    // Each edit, after the rule has it.
    optional void ruleEditorDidChange(UXRuleEditor* e);
    }

// The words the editor itself says, for an app to put in its own language.  {n} is a line's number.
class UXRuleEditorText : Object
    {
    String* ifWord;               // "If"
    String* any;                  // "any"
    String* all;                  // "all"
    String* conditionsTail;       // "of the following conditions are met:"
    String* actionsHeading;       // "Perform the following actions:"
    String* conditionLine;        // "Condition {n}"
    String* actionLine;           // "Action {n}"
    String* removeCondition;      // "Remove condition {n}"
    String* addCondition;         // "Add a condition after condition {n}"
    String* removeAction;         // "Remove action {n}"
    String* addAction;            // "Add an action after action {n}"
    String* fieldWord;            // "Field"
    String* operatorWord;         // "Operator"
    String* valueWord;            // "Value"
    String* actionWord;           // "Action"
    String* unitWord;             // "Unit"
    String* matchWord;            // "Match"
    void init(void)
        {
        ifWord = String.withCString((u8*)"If");
        any = String.withCString((u8*)"any");
        all = String.withCString((u8*)"all");
        conditionsTail = String.withCString((u8*)"of the following conditions are met:");
        actionsHeading = String.withCString((u8*)"Perform the following actions:");
        conditionLine = String.withCString((u8*)"Condition {n}");
        actionLine = String.withCString((u8*)"Action {n}");
        removeCondition = String.withCString((u8*)"Remove condition {n}");
        addCondition = String.withCString((u8*)"Add a condition after condition {n}");
        removeAction = String.withCString((u8*)"Remove action {n}");
        addAction = String.withCString((u8*)"Add an action after action {n}");
        fieldWord = String.withCString((u8*)"Field");
        operatorWord = String.withCString((u8*)"Operator");
        valueWord = String.withCString((u8*)"Value");
        actionWord = String.withCString((u8*)"Action");
        unitWord = String.withCString((u8*)"Unit");
        matchWord = String.withCString((u8*)"Match");
        }
    // s with {n} replaced by n.
    static String* numbered(String* s, i32 n)
        {
        String* out = String.withCString((u8*)"");
        u8* p = s.cString();
        i32 start = (i32)0;
        i32 i = (i32)0;
        while (p[i] != (u8)0)
            {
            if (p[i] == (u8)'{' && p[i + (i32)1] == (u8)'n' && p[i + (i32)2] == (u8)'}')
                {
                out.append(s.substringBytes((u32)start, (u32)(i - start)));
                out.append(String.withCString(UXStr.fromInt(n)));
                i = i + (i32)3;
                start = i;
                }
            else
                {
                i = i + (i32)1;
                }
            }
        out.append(s.substringBytes((u32)start, (u32)(i - start)));
        return out;
        }
    }

// One line's box: groups its controls for a screen reader, and draws the invalid mark.
class UXRuleRowView : UXView
    {
    bool invalid;
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        if (invalid)
            {
            UXRect b = self.bounds();
            g.fillRectRGB(UXGeom.make((i16)0, (i16)4, (i16)3, (i16)((i32)b.h - (i32)8)), (i32)220, (i32)40, (i32)40);
            }
        }
    }

// The control (or controls) entering one value of a given kind: a text field (text, a number, a date),
// a pop-up (a choice, a boolean), or a number field and a unit pop-up (a duration).
class UXRuleSlot : Object
    {
    weak : UXRuleRow* row;
    i32 kind;
    Array* choices;           // what the pop-up offers (CHOICE)
    UXTextField* field;
    UXPopUpButton* pop;
    UXPopUpButton* unit;
    void typed(UXTextField* f)
        {
        row.edited(false);
        }
    void picked(UXControl* c)
        {
        row.edited(false);
        }
    // The value as stored: the text, a choice's id, "true"/"false", "6 month".
    u8* value(void)
        {
        if (pop != (UXPopUpButton*)0)
            {
            i32 i = pop.selectedIndex();
            if (i < (i32)0)
                {
                return (u8*)"";
                }
            if (kind == (i32)UX_RULE_BOOL)
                {
                return i == (i32)0 ? (u8*)"true" : (u8*)"false";
                }
            return ((UXRuleChoice*)choices.get((u32)i)).id.cString();
            }
        u8* t = field != (UXTextField*)0 ? field.text() : (u8*)0;
        if (t == (u8*)0)
            {
            return (u8*)"";
            }
        if (unit != (UXPopUpButton*)0)
            {
            if (t[0] == (u8)0)
                {
                return (u8*)"";
                }
            return UXStr.append(UXStr.append(t, (u8*)" "), UXRuleVocabulary.unitAt(unit.selectedIndex()));
            }
        return t;
        }
    }

// One condition or action line: its controls, and what each one does to the rule.
class UXRuleRow : Object
    {
    weak : UXRuleEditor* editor;
    bool isAction;
    i32 i;                    // its index among the conditions (actions)
    UXRuleRowView* box;
    UXPopUpButton* kindPop;   // the field, or the action
    Array* args;              // UXRuleSlot: the field's (action's) arguments
    UXPopUpButton* opPop;     // the operator (none for a boolean field)
    UXRuleSlot* value;        // the condition's value
    UXButton* minus;
    UXButton* plus;
    UXRuleSlot* arg(i32 n)
        {
        return (UXRuleSlot* ?)args.get((u32)n);
        }
    void kindChanged(UXControl* c)
        {
        editor.rowKindChanged(self);
        }
    void opChanged(UXControl* c)
        {
        self.edited(true);
        }
    void edited(bool op)
        {
        editor.rowEdited(self, op);
        }
    void minusPressed(UXControl* c)
        {
        editor.rowRemove(self);
        }
    void plusPressed(UXControl* c)
        {
        editor.rowAdd(self);
        }
    }

class UXRuleEditor : UXView
    {
    UXRuleVocabulary* vocab;
    UXRuleEditorDelegate* delegate;
    UXRuleEditorText* text;
    UXRule* current;
    callback onChange void(UXRuleEditor* e);
    callback onHeightChange void(UXRuleEditor* e, i32 height);
    Array* rows;              // UXRuleRow: the conditions', then the actions'
    Array* retired;           // the lines before the last build, kept until the next: a line's own
                              // control may be running its action when a build replaces it
    UXPopUpButton* matchPop;  // any / all
    bool building;
    bool narrowRows;          // the last build stacked each line in two rows (too narrow for one)

    void init(void)
        {
        super.init();
        rows = new Array();
        text = new UXRuleEditorText();
        }

    // ---- the app's side ---------------------------------------------------------------------------
    void setVocabulary(UXRuleVocabulary* v)
        {
        vocab = v;
        self.ready();
        }
    void setDelegate(UXRuleEditorDelegate* d)
        {
        delegate = d;
        self.ready();
        }
    // Edit r (kept, not copied: the editor changes it as the user edits).  Nil: a new rule.
    void setRule(UXRule* r)
        {
        current = r != (UXRule*)0 ? r : new UXRule();
        self.ready();
        }
    // The words the editor says; change a UXRuleEditorText's fields, then give it here.
    void setText(UXRuleEditorText* t)
        {
        text = t != (UXRuleEditorText*)0 ? t : new UXRuleEditorText();
        self.build();
        }
    UXRule* rule(void)
        {
        return current;
        }
    // The vocabulary in use: setVocabulary's, else the delegate's.
    UXRuleVocabulary* vocabulary(void)
        {
        if (vocab != (UXRuleVocabulary*)0)
            {
            return vocab;
            }
        if (delegate != (UXRuleEditorDelegate*)0)
            {
            callback f UXRuleVocabulary*(UXRuleEditor* e) = &delegate.ruleEditorVocabulary;
            if (f)
                {
                return f(self);
                }
            }
        return (UXRuleVocabulary*)0;
        }
    // Every line complete (and accepted by the delegate), and at least one of each.
    bool isValid(void)
        {
        UXRuleVocabulary* v = self.vocabulary();
        if (v == (UXRuleVocabulary*)0 || current == (UXRule*)0 || current.conditionCount() == (i32)0 || current.actionCount() == (i32)0)
            {
            return false;
            }
        for (i32 i = (i32)0; i < current.conditionCount(); i = i + (i32)1)
            {
            if (!self.lineValid(false, i))
                {
                return false;
                }
            }
        for (i32 j = (i32)0; j < current.actionCount(); j = j + (i32)1)
            {
            if (!self.lineValid(true, j))
                {
                return false;
                }
            }
        return true;
        }
    // The height its lines need at its width: the header, the conditions, the actions' heading, the
    // actions.
    i32 preferredHeight(void)
        {
        return self.heightForWidth((i32)self.frame().w);
        }
    // The same at width w: where a line does not fit in one row, each line takes two (narrowAt).
    i32 heightForWidth(i32 w)
        {
        i32 n = (i32)0;
        if (current != (UXRule*)0)
            {
            n = current.conditionCount() + current.actionCount();
            }
        i32 rh = self.rowHeight(self.narrowAt(w));
        return self.headerHeight(w) + (n + (i32)1) * (i32)UX_RULE_GAP + n * rh + (i32)UX_RULE_ROW_H;
        }
    // Whether its lines are each stacked in two rows at width w: the field and operator (the action)
    // above, the value (the action's arguments) and − + below.  They are when any line of the rule
    // cannot keep every control at its natural width and its value at a usable one in a single row
    // (a phone's width), as Mail's narrow rules sheet does.
    bool narrowAt(i32 w)
        {
        UXRuleVocabulary* v = self.vocabulary();
        if (v == (UXRuleVocabulary*)0 || current == (UXRule*)0)
            {
            return false;
            }
        for (i32 i = (i32)0; i < current.conditionCount(); i = i + (i32)1)
            {
            if (self.conditionWidth(v, i) > w)
                {
                return true;
                }
            }
        for (i32 j = (i32)0; j < current.actionCount(); j = j + (i32)1)
            {
            if (self.actionWidth(v, j) > w)
                {
                return true;
                }
            }
        return false;
        }
    // Whether the editor's lines are stacked in two rows now.
    bool isNarrow(void)
        {
        return narrowRows;
        }
    i32 rowHeight(bool narrow)
        {
        return narrow ? (i32)2 * (i32)UX_RULE_ROW_H + (i32)UX_RULE_LINE_GAP : (i32)UX_RULE_ROW_H;
        }
    // The width one row needs for a value of kind k that is the last in its row (it takes the rest):
    // a usable field, a field and its unit, or a field and its suffix.
    static i32 lastSlotWidth(i32 k, String* suffix)
        {
        if (k == (i32)UX_RULE_DURATION)
            {
            return (i32)176;
            }
        return (i32)UX_RULE_VALUE_MIN + (suffix != (String*)0 && k != (i32)UX_RULE_CHOICE && k != (i32)UX_RULE_BOOL ? (i32)40 : (i32)0);
        }
    // The width condition i needs in one row (what buildCondition lays out, with its value at its
    // narrowest usable width).
    i32 conditionWidth(UXRuleVocabulary* v, i32 i)
        {
        UXRuleCondition* c = current.conditionAt(i);
        UXRuleField* f = v.field(c.field.cString());
        i32 need = (i32)UX_RULE_MARK + (i32)156 + (i32)2 * (i32)UX_RULE_BTN + (i32)10;
        if (f == (UXRuleField*)0)
            {
            return need;
            }
        for (i32 a = (i32)0; a < f.argCount(); a = a + (i32)1)
            {
            need = need + (f.argAt(a).kind == (i32)UX_RULE_DURATION ? (i32)182 : (i32)116);
            }
        if (f.kind != (i32)UX_RULE_BOOL)
            {
            need = need + (i32)136;
            }
        i32 vk = UXRuleVocabulary.valueKind(f, c.op.cString());
        return need + UXRuleEditor.lastSlotWidth(vk, vk == f.kind ? f.suffix : (String*)0);
        }
    // The width action i needs in one row.
    i32 actionWidth(UXRuleVocabulary* v, i32 i)
        {
        UXRuleActionKind* k = v.action(current.actionAt(i).action.cString());
        i32 need = (i32)UX_RULE_MARK + (i32)236 + (i32)2 * (i32)UX_RULE_BTN + (i32)10;
        for (i32 g = (i32)0; k != (UXRuleActionKind*)0 && g < k.argCount(); g = g + (i32)1)
            {
            UXRuleArg* ag = k.argAt(g);
            if (g == k.argCount() - (i32)1)
                {
                need = need + UXRuleEditor.lastSlotWidth(ag.kind, ag.suffix);
                }
            else
                {
                need = need + (ag.kind == (i32)UX_RULE_DURATION ? (i32)182 : (i32)146);
                }
            }
        return need;
        }
    // The header ("If [any] of the following conditions are met:"): one row, or two where its words
    // after the pop-up do not fit beside it.
    bool tailBelow(i32 w)
        {
        if (gDriver == (UXViewDriver*)0 || text == (UXRuleEditorText*)0)
            {
            return false;
            }
        return (i32)UX_RULE_MARK + (i32)120 + gDriver.textWidth(text.conditionsTail.cString(), (i32)0) > w;
        }
    i32 headerHeight(i32 w)
        {
        return self.tailBelow(w) ? (i32)UX_RULE_ROW_H + (i32)22 : (i32)UX_RULE_ROW_H;
        }
    // The line for condition (action) i, for an app or a test to reach its controls.
    UXRuleRow* conditionRow(i32 i)
        {
        return (UXRuleRow* ?)rows.get((u32)i);
        }
    UXRuleRow* actionRow(i32 i)
        {
        return (UXRuleRow* ?)rows.get((u32)(current.conditionCount() + i));
        }
    UXPopUpButton* matchButton(void)
        {
        return matchPop;
        }
    // What a line reads as ("Condition 2: From contains bob"), and whether it is marked.
    u8* rowSentence(UXRuleRow* r)
        {
        return r.box.accLabel;
        }
    bool rowInvalid(UXRuleRow* r)
        {
        return r.box.invalid;
        }

    // ---- in a view tree --------------------------------------------------------------------------
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        self.build();
        }
    void adoptObject(UXViewTree* t, u16 i)
        {
        super.adoptObject(t, i);
        self.build();
        }
    void setFrame(UXRect f)
        {
        UXRect was = self.frame();
        super.setFrame(f);
        if (!building && (i32)f.w != (i32)was.w)
            {
            self.build(); // the lines take the new width
            }
        }

    // ---- asking the delegate ----------------------------------------------------------------------
    Array* operatorsFor(i32 condition, UXRuleField* f)
        {
        if (delegate != (UXRuleEditorDelegate*)0)
            {
            callback d Array*(UXRuleEditor* e, i32 c, UXRuleField* f) = &delegate.ruleEditorOperators;
            if (d)
                {
                Array* a = d(self, condition, f);
                if (a != (Array*)0)
                    {
                    return a;
                    }
                }
            }
        return self.vocabulary().operatorsFor(f);
        }
    Array* choicesFor(bool isAction, i32 line, i32 arg, Array* own)
        {
        if (delegate != (UXRuleEditorDelegate*)0)
            {
            Array* a = (Array*)0;
            if (isAction)
                {
                callback ca Array*(UXRuleEditor* e, i32 l, i32 g) = &delegate.ruleEditorActionChoices;
                if (ca)
                    {
                    a = ca(self, line, arg);
                    }
                }
            else
                {
                callback cc Array*(UXRuleEditor* e, i32 l, i32 g) = &delegate.ruleEditorChoices;
                if (cc)
                    {
                    a = cc(self, line, arg);
                    }
                }
            if (a != (Array*)0)
                {
                return a;
                }
            }
        return own;
        }
    // A line is valid when it is complete and the delegate does not object.
    bool lineValid(bool isAction, i32 i)
        {
        UXRuleVocabulary* v = self.vocabulary();
        bool done = isAction ? self.actionComplete(v, i) : self.conditionComplete(v, i);
        if (!done)
            {
            return false;
            }
        if (delegate != (UXRuleEditorDelegate*)0)
            {
            if (isAction)
                {
                callback da bool(UXRuleEditor* e, i32 l) = &delegate.ruleEditorActionIsValid;
                if (da)
                    {
                    return da(self, i);
                    }
                }
            else
                {
                callback dc bool(UXRuleEditor* e, i32 l) = &delegate.ruleEditorConditionIsValid;
                if (dc)
                    {
                    return dc(self, i);
                    }
                }
            }
        return true;
        }
    static bool hasOp(Array* ops, u8* op)
        {
        for (u32 k = (u32)0; k < ops.count(); k = k + (u32)1)
            {
            if (UXStr.same(((String*)ops.get(k)).cString(), op))
                {
                return true;
                }
            }
        return false;
        }
    // Complete as the rule sees it, with the operators and choices the delegate gives in place of the
    // vocabulary's.
    bool conditionComplete(UXRuleVocabulary* v, i32 i)
        {
        UXRuleCondition* c = current.conditionAt(i);
        UXRuleField* f = v.field(c.field.cString());
        if (f == (UXRuleField*)0)
            {
            return false;
            }
        for (i32 a = (i32)0; a < f.argCount(); a = a + (i32)1)
            {
            UXRuleArg* g = f.argAt(a);
            if (!UXRule.complete(g.kind, self.choicesFor(false, i, a, g.choices), c.argAt(a)))
                {
                return false;
                }
            }
        if (f.kind != (i32)UX_RULE_BOOL && !UXRuleEditor.hasOp(self.operatorsFor(i, f), c.op.cString()))
            {
            return false;
            }
        return UXRule.complete(UXRuleVocabulary.valueKind(f, c.op.cString()), self.choicesFor(false, i, (i32)-1, f.choices), c.value.cString());
        }
    bool actionComplete(UXRuleVocabulary* v, i32 i)
        {
        UXRuleAction* a = current.actionAt(i);
        UXRuleActionKind* k = v.action(a.action.cString());
        if (k == (UXRuleActionKind*)0)
            {
            return false;
            }
        for (i32 n = (i32)0; n < k.argCount(); n = n + (i32)1)
            {
            UXRuleArg* g = k.argAt(n);
            if (!UXRule.complete(g.kind, self.choicesFor(true, i, n, g.choices), a.argAt(n)))
                {
                return false;
                }
            }
        return true;
        }

    // ---- the rule kept whole ------------------------------------------------------------------------
    // Ready when there is a vocabulary: at least one condition and one action, then the lines.
    void ready(void)
        {
        UXRuleVocabulary* v = self.vocabulary();
        if (v == (UXRuleVocabulary*)0)
            {
            return;
            }
        if (current == (UXRule*)0)
            {
            current = new UXRule();
            }
        if (current.conditionCount() == (i32)0 && v.fieldCount() > (i32)0)
            {
            current.conditions.add((Object*)UXRuleCondition.make((u8*)"", (u8*)"", (u8*)""));
            self.resetCondition((i32)0, v.fieldAt((i32)0));
            }
        if (current.actionCount() == (i32)0 && v.actionCount() > (i32)0)
            {
            current.actions.add((Object*)UXRuleAction.make((u8*)""));
            self.resetAction((i32)0, v.actionAt((i32)0));
            }
        self.build();
        }
    // A first value for kind k: true, or the first choice; else empty.
    u8* firstValue(i32 k, Array* choices)
        {
        if (k == (i32)UX_RULE_BOOL)
            {
            return (u8*)"true";
            }
        if (k == (i32)UX_RULE_CHOICE && choices != (Array*)0 && choices.count() > (u32)0)
            {
            return ((UXRuleChoice*)choices.get((u32)0)).id.cString();
            }
        return (u8*)"";
        }
    // Condition i starts again on field f: its first operator, first values.
    void resetCondition(i32 i, UXRuleField* f)
        {
        UXRuleCondition* c = current.conditionAt(i);
        c.field = String.withCString(f.id.cString());
        c.args = new Array();
        Array* ops = f.kind == (i32)UX_RULE_BOOL ? new Array() : self.operatorsFor(i, f);
        c.op = String.withCString(ops.count() > (u32)0 ? ((String*)ops.get((u32)0)).cString() : (u8*)"");
        for (i32 a = (i32)0; a < f.argCount(); a = a + (i32)1)
            {
            UXRuleArg* g = f.argAt(a);
            c.addArg(self.firstValue(g.kind, self.choicesFor(false, i, a, g.choices)));
            }
        i32 vk = UXRuleVocabulary.valueKind(f, c.op.cString());
        c.value = String.withCString(self.firstValue(vk, self.choicesFor(false, i, (i32)-1, f.choices)));
        }
    void resetAction(i32 i, UXRuleActionKind* k)
        {
        UXRuleAction* a = current.actionAt(i);
        a.action = String.withCString(k.id.cString());
        a.args = new Array();
        for (i32 n = (i32)0; n < k.argCount(); n = n + (i32)1)
            {
            UXRuleArg* g = k.argAt(n);
            a.addArg(self.firstValue(g.kind, self.choicesFor(true, i, n, g.choices)));
            }
        }

    // ---- building the lines ------------------------------------------------------------------------
    UXRect at(i32 x, i32 y, i32 w, i32 h)
        {
        return UXGeom.make((i16)x, (i16)y, (i16)(w > (i32)0 ? w : (i32)0), (i16)h);
        }
    void build(void)
        {
        UXRuleVocabulary* v = self.vocabulary();
        if (owner == (UXViewTree*)0 || v == (UXRuleVocabulary*)0 || current == (UXRule*)0 || building)
            {
            return;
            }
        building = true;
        retired = rows;
        self.removeAllSubviews();
        rows = new Array();
        i32 w = (i32)self.frame().w;
        i32 y = (i32)0;
        narrowRows = self.narrowAt(w);
        i32 rh = self.rowHeight(narrowRows);
        // the header: If [any|all] of the following conditions are met:
        UXLabel* ifl = new UXLabel();
        ifl.setText(text.ifWord.cString());
        self.addSubview(ifl, self.at((i32)UX_RULE_MARK, y + (i32)4, (i32)30, (i32)20));
        matchPop = new UXPopUpButton();
        matchPop.addItem(text.any.cString(), (i32)0);
        matchPop.addItem(text.all.cString(), (i32)1);
        matchPop.selectItem(current.matchAll ? (i32)1 : (i32)0);
        matchPop.setAccessibilityLabel(text.matchWord.cString());
        matchPop.setAction(&self.matchChanged);
        self.addSubview(matchPop, self.at((i32)UX_RULE_MARK + (i32)34, y, (i32)80, (i32)UX_RULE_ROW_H));
        UXLabel* tail = new UXLabel();
        tail.setText(text.conditionsTail.cString());
        if (self.tailBelow(w))
            {
            self.addSubview(tail, self.at((i32)UX_RULE_MARK, y + (i32)UX_RULE_ROW_H + (i32)2, w - (i32)UX_RULE_MARK, (i32)20));
            }
        else
            {
            self.addSubview(tail, self.at((i32)UX_RULE_MARK + (i32)120, y + (i32)4, w - (i32)UX_RULE_MARK - (i32)120, (i32)20));
            }
        y = y + self.headerHeight(w) + (i32)UX_RULE_GAP;
        for (i32 i = (i32)0; i < current.conditionCount(); i = i + (i32)1)
            {
            rows.add((Object*)self.buildCondition(v, i, y, w));
            y = y + rh + (i32)UX_RULE_GAP;
            }
        UXLabel* perform = new UXLabel();
        perform.setText(text.actionsHeading.cString());
        self.addSubview(perform, self.at((i32)UX_RULE_MARK, y + (i32)4, w - (i32)UX_RULE_MARK, (i32)20));
        y = y + (i32)UX_RULE_ROW_H + (i32)UX_RULE_GAP;
        for (i32 j = (i32)0; j < current.actionCount(); j = j + (i32)1)
            {
            rows.add((Object*)self.buildAction(v, j, y, w));
            y = y + rh + (i32)UX_RULE_GAP;
            }
        // the editor's own height follows its lines
        UXRect f = self.frame();
        i32 h = self.preferredHeight();
        bool grew = (i32)f.h != h;
        if (grew)
            {
            super.setFrame(UXGeom.make(f.x, f.y, f.w, (i16)h));
            }
        building = false;
        self.setNeedsDisplay();
        if (grew && onHeightChange)
            {
            onHeightChange(self, h);
            }
        }
    UXRuleRow* rowBox(bool isAction, i32 i, i32 y, i32 w)
        {
        UXRuleRow* r = new UXRuleRow();
        r.editor = self;
        r.isAction = isAction;
        r.i = i;
        r.args = new Array();
        r.box = new UXRuleRowView();
        r.box.setAccessibilityRole((i32)UX_ROLE_GROUP);
        self.addSubview(r.box, self.at((i32)0, y, w, self.rowHeight(narrowRows)));
        return r;
        }
    // − and + at the right of the line's (last) row.
    void addButtons(UXRuleRow* r, i32 w)
        {
        i32 n = r.i + (i32)1;
        i32 by = self.lowerRow();
        r.minus = new UXButton();
        r.minus.setTitle((u8*)"−"); // a minus sign
        r.minus.setAccessibilityLabel(UXRuleEditorText.numbered(r.isAction ? text.removeAction : text.removeCondition, n).cString());
        r.minus.setAction(&r.minusPressed);
        r.box.addSubview(r.minus, self.at(w - (i32)2 * (i32)UX_RULE_BTN - (i32)4, by, (i32)UX_RULE_BTN, (i32)UX_RULE_ROW_H));
        r.plus = new UXButton();
        r.plus.setTitle((u8*)"+");
        r.plus.setAccessibilityLabel(UXRuleEditorText.numbered(r.isAction ? text.addAction : text.addCondition, n).cString());
        r.plus.setAction(&r.plusPressed);
        r.box.addSubview(r.plus, self.at(w - (i32)UX_RULE_BTN, by, (i32)UX_RULE_BTN, (i32)UX_RULE_ROW_H));
        }
    // Where a line's lower row starts in its box: its only row, or the second of a narrow line's two.
    i32 lowerRow(void)
        {
        return narrowRows ? (i32)UX_RULE_ROW_H + (i32)UX_RULE_LINE_GAP : (i32)0;
        }
    // The width each of n values shares in a narrow line's lower row, from MARK to `right` (the last
    // takes what is left).
    i32 shareOf(i32 n, i32 right)
        {
        i32 avail = right - (i32)UX_RULE_MARK - (n - (i32)1) * (i32)6;
        return n > (i32)0 ? avail / n : avail;
        }
    // The editor for one value of kind k at x, `width` wide (0: to `right`), into `into`; returns where
    // the next control goes.
    i32 addSlot(UXRuleRow* r, Array* into, i32 k, Array* choices, String* name, String* suffix, u8* value, i32 x, i32 width, i32 right)
        {
        UXRuleSlot* s = new UXRuleSlot();
        s.row = r;
        s.kind = k;
        s.choices = choices;
        into.add((Object*)s);
        u8* label = name != (String*)0 && name.byteLength() > (u32)0 ? name.cString() : text.valueWord.cString();
        i32 w = width > (i32)0 ? width : right - x;
        i32 sy = self.lowerRow();
        UXRuleVocabulary* v = self.vocabulary();
        if (k == (i32)UX_RULE_CHOICE || k == (i32)UX_RULE_BOOL)
            {
            s.pop = new UXPopUpButton();
            i32 n = k == (i32)UX_RULE_BOOL ? (i32)2 : (choices != (Array*)0 ? (i32)choices.count() : (i32)0);
            for (i32 i = (i32)0; i < n; i = i + (i32)1)
                {
                u8* id = k == (i32)UX_RULE_BOOL ? (i == (i32)0 ? (u8*)"true" : (u8*)"false") : ((UXRuleChoice*)choices.get((u32)i)).id.cString();
                u8* shown = k == (i32)UX_RULE_BOOL ? v.boolName(i == (i32)0) : ((UXRuleChoice*)choices.get((u32)i)).name.cString();
                s.pop.addItem(shown, i);
                if (UXStr.same(id, value))
                    {
                    s.pop.selectItem(i);
                    }
                }
            s.pop.setAccessibilityLabel(label);
            s.pop.setAction(&s.picked);
            r.box.addSubview(s.pop, self.at(x, sy, w, (i32)UX_RULE_ROW_H));
            return x + w + (i32)6;
            }
        s.field = new UXTextField();
        s.field.setAccessibilityLabel(label);
        if (name != (String*)0 && name.byteLength() > (u32)0)
            {
            s.field.setPlaceholder(name.cString());
            }
        s.field.setOnChange(&s.typed);
        if (k == (i32)UX_RULE_DURATION)
            {
            // "6 month": the number in the field, the unit in a pop-up
            i32 sp = (i32)0;
            while (value[sp] != (u8)0 && value[sp] != (u8)' ')
                {
                sp = sp + (i32)1;
                }
            u8* num = UXStr.dup(value);
            num[sp] = (u8)0;
            s.field.setText(num);
            free((pointer)num);
            r.box.addSubview(s.field, self.at(x, sy + (i32)2, (i32)60, (i32)24));
            s.unit = new UXPopUpButton();
            i32 unit = (i32)2; // days, unless the value names another
            for (i32 u = (i32)0; u < UXRuleVocabulary.unitCount(); u = u + (i32)1)
                {
                s.unit.addItem(v.unitName(UXRuleVocabulary.unitAt(u)), u);
                if (value[sp] == (u8)' ' && UXStr.same(value + sp + (i32)1, UXRuleVocabulary.unitAt(u)))
                    {
                    unit = u;
                    }
                }
            s.unit.selectItem(unit);
            s.unit.setAccessibilityLabel(text.unitWord.cString());
            s.unit.setAction(&s.picked);
            // its unit at 110 where the line has room (one row), else what is left of its share
            i32 uw = narrowRows ? w - (i32)66 : (i32)110;
            uw = uw > (i32)110 ? (i32)110 : (uw < (i32)UX_RULE_UNIT_MIN ? (i32)UX_RULE_UNIT_MIN : uw);
            r.box.addSubview(s.unit, self.at(x + (i32)66, sy, uw, (i32)UX_RULE_ROW_H));
            return x + (i32)66 + uw + (i32)6;
            }
        s.field.setText(value);
        i32 fw = suffix != (String*)0 ? w - (i32)40 : w;
        r.box.addSubview(s.field, self.at(x, sy + (i32)2, fw, (i32)24));
        if (suffix != (String*)0)
            {
            UXLabel* u = new UXLabel();
            u.setText(suffix.cString());
            u.setAccessibilityHidden(true); // read as part of the line's words
            r.box.addSubview(u, self.at(x + fw + (i32)4, sy + (i32)4, (i32)36, (i32)20));
            }
        return x + w + (i32)6;
        }
    UXRuleRow* buildCondition(UXRuleVocabulary* v, i32 i, i32 y, i32 w)
        {
        UXRuleRow* r = self.rowBox(false, i, y, w);
        UXRuleCondition* c = current.conditionAt(i);
        UXRuleField* f = v.field(c.field.cString());
        i32 x = (i32)UX_RULE_MARK;
        i32 right = w - (i32)2 * (i32)UX_RULE_BTN - (i32)10; // where the value ends
        r.kindPop = new UXPopUpButton();
        for (i32 k = (i32)0; k < v.fieldCount(); k = k + (i32)1)
            {
            r.kindPop.addItem(v.fieldAt(k).name.cString(), k);
            if (f == v.fieldAt(k))
                {
                r.kindPop.selectItem(k);
                }
            }
        r.kindPop.setAccessibilityLabel(text.fieldWord.cString());
        r.kindPop.setAction(&r.kindChanged);
        bool hasOp = f != (UXRuleField*)0 && f.kind != (i32)UX_RULE_BOOL;
        // narrow: the field and the operator share the upper row; the arguments and the value the lower
        i32 half = (w - (i32)UX_RULE_MARK - (i32)6) / (i32)2;
        i32 kw = narrowRows ? (hasOp ? half : w - (i32)UX_RULE_MARK) : (i32)150;
        r.box.addSubview(r.kindPop, self.at(x, (i32)0, kw, (i32)UX_RULE_ROW_H));
        x = x + kw + (i32)6;
        i32 opX = x;
        i32 opW = narrowRows ? w - x : (i32)130;
        if (f != (UXRuleField*)0)
            {
            i32 share = self.shareOf(f.argCount() + (i32)1, right);
            if (narrowRows)
                {
                x = (i32)UX_RULE_MARK; // the lower row
                }
            for (i32 a = (i32)0; a < f.argCount(); a = a + (i32)1)
                {
                UXRuleArg* g = f.argAt(a);
                x = self.addSlot(r, r.args, g.kind, self.choicesFor(false, i, a, g.choices), g.name, g.suffix, c.argAt(a), x,
                                 narrowRows ? share : (i32)110, right);
                }
            if (f.kind != (i32)UX_RULE_BOOL)
                {
                Array* ops = self.operatorsFor(i, f);
                r.opPop = new UXPopUpButton();
                for (u32 o = (u32)0; o < ops.count(); o = o + (u32)1)
                    {
                    u8* op = ((String*)ops.get(o)).cString();
                    r.opPop.addItem(v.operatorName(op), (i32)o);
                    if (UXStr.same(op, c.op.cString()))
                        {
                        r.opPop.selectItem((i32)o);
                        }
                    }
                r.opPop.setAccessibilityLabel(text.operatorWord.cString());
                r.opPop.setAction(&r.opChanged);
                if (narrowRows)
                    {
                    r.box.addSubview(r.opPop, self.at(opX, (i32)0, opW, (i32)UX_RULE_ROW_H));
                    }
                else
                    {
                    r.box.addSubview(r.opPop, self.at(x, (i32)0, opW, (i32)UX_RULE_ROW_H));
                    x = x + (i32)136;
                    }
                }
            i32 vk = UXRuleVocabulary.valueKind(f, c.op.cString());
            Array* into = new Array();
            self.addSlot(r, into, vk, self.choicesFor(false, i, (i32)-1, f.choices), (String*)0, vk == f.kind ? f.suffix : (String*)0,
                         c.value.cString(), x, (i32)0, right);
            r.value = (UXRuleSlot* ?)into.get((u32)0);
            }
        self.addButtons(r, w);
        self.mark(r);
        return r;
        }
    UXRuleRow* buildAction(UXRuleVocabulary* v, i32 i, i32 y, i32 w)
        {
        UXRuleRow* r = self.rowBox(true, i, y, w);
        UXRuleAction* a = current.actionAt(i);
        UXRuleActionKind* k = v.action(a.action.cString());
        i32 x = (i32)UX_RULE_MARK;
        i32 right = w - (i32)2 * (i32)UX_RULE_BTN - (i32)10;
        r.kindPop = new UXPopUpButton();
        for (i32 n = (i32)0; n < v.actionCount(); n = n + (i32)1)
            {
            r.kindPop.addItem(v.actionAt(n).name.cString(), n);
            if (k == v.actionAt(n))
                {
                r.kindPop.selectItem(n);
                }
            }
        r.kindPop.setAccessibilityLabel(text.actionWord.cString());
        r.kindPop.setAction(&r.kindChanged);
        // narrow: the action alone in the upper row, its arguments in the lower
        i32 kw = narrowRows ? w - (i32)UX_RULE_MARK : (i32)230;
        r.box.addSubview(r.kindPop, self.at(x, (i32)0, kw, (i32)UX_RULE_ROW_H));
        x = narrowRows ? (i32)UX_RULE_MARK : x + (i32)236;
        i32 nargs = k != (UXRuleActionKind*)0 ? k.argCount() : (i32)0;
        i32 share = self.shareOf(nargs, right);
        for (i32 g = (i32)0; g < nargs; g = g + (i32)1)
            {
            UXRuleArg* ag = k.argAt(g);
            bool last = g == nargs - (i32)1;
            x = self.addSlot(r, r.args, ag.kind, self.choicesFor(true, i, g, ag.choices), ag.name, ag.suffix, a.argAt(g), x,
                             last ? (i32)0 : (narrowRows ? share : (i32)140), right);
            }
        self.addButtons(r, w);
        self.mark(r);
        return r;
        }

    // ---- reading and marking ------------------------------------------------------------------------
    void mark(UXRuleRow* r)
        {
        UXRuleVocabulary* v = self.vocabulary();
        String* s = r.isAction ? current.actionSentence(v, r.i) : current.conditionSentence(v, r.i);
        String* label = UXRuleEditorText.numbered(r.isAction ? text.actionLine : text.conditionLine, r.i + (i32)1);
        label.append(String.withCString((u8*)": "));
        label.append(s);
        r.box.setAccessibilityLabel(label.cString());
        bool bad = !self.lineValid(r.isAction, r.i);
        if (bad != r.box.invalid)
            {
            r.box.invalid = bad;
            r.box.setNeedsDisplay();
            }
        }

    // ---- edits ------------------------------------------------------------------------------------
    void changed(void)
        {
        if (onChange)
            {
            onChange(self);
            }
        if (delegate != (UXRuleEditorDelegate*)0)
            {
            callback d void(UXRuleEditor* e) = &delegate.ruleEditorDidChange;
            if (d)
                {
                d(self);
                }
            }
        }
    void matchChanged(UXControl* c)
        {
        current.matchAll = matchPop.selectedIndex() == (i32)1;
        self.changed();
        }
    // A new field (action) chosen: the line starts again for it.
    void rowKindChanged(UXRuleRow* r)
        {
        UXRuleVocabulary* v = self.vocabulary();
        i32 k = r.kindPop.selectedIndex();
        if (k < (i32)0)
            {
            return;
            }
        if (r.isAction)
            {
            self.resetAction(r.i, v.actionAt(k));
            }
        else
            {
            self.resetCondition(r.i, v.fieldAt(k));
            }
        self.build();
        self.changed();
        }
    // The delegate gives a line's operators or choices, so one line's edit can change another's.
    bool dependent(void)
        {
        if (delegate == (UXRuleEditorDelegate*)0)
            {
            return false;
            }
        callback c Array*(UXRuleEditor* e, i32 l, i32 g) = &delegate.ruleEditorChoices;
        if (c)
            {
            return true;
            }
        callback d Array*(UXRuleEditor* e, i32 l, i32 g) = &delegate.ruleEditorActionChoices;
        if (d)
            {
            return true;
            }
        callback o Array*(UXRuleEditor* e, i32 l, UXRuleField* f) = &delegate.ruleEditorOperators;
        if (o)
            {
            return true;
            }
        return false;
        }
    // An argument, the operator or the value changed.  An operator that changes what the value is (a
    // date's "in the last" takes a duration) builds the lines again, as does any edit when the
    // delegate gives choices or operators, since another line's may follow from this one; else the
    // line is only marked again (so a text field being typed in keeps the keyboard).
    void rowEdited(UXRuleRow* r, bool opChanged)
        {
        UXRuleVocabulary* v = self.vocabulary();
        bool rebuild = false;
        if (r.isAction)
            {
            UXRuleAction* a = current.actionAt(r.i);
            for (i32 n = (i32)0; n < (i32)r.args.count(); n = n + (i32)1)
                {
                a.setArg(n, r.arg(n).value());
                }
            }
        else
            {
            UXRuleCondition* c = current.conditionAt(r.i);
            UXRuleField* f = v.field(c.field.cString());
            for (i32 n = (i32)0; n < (i32)r.args.count(); n = n + (i32)1)
                {
                c.setArg(n, r.arg(n).value());
                }
            if (opChanged && r.opPop != (UXPopUpButton*)0 && f != (UXRuleField*)0)
                {
                i32 before = UXRuleVocabulary.valueKind(f, c.op.cString());
                Array* ops = self.operatorsFor(r.i, f);
                c.op = String.withCString(((String*)ops.get((u32)r.opPop.selectedIndex())).cString());
                i32 after = UXRuleVocabulary.valueKind(f, c.op.cString());
                if (after != before)
                    {
                    c.value = String.withCString(self.firstValue(after, self.choicesFor(false, r.i, (i32)-1, f.choices)));
                    rebuild = true;
                    }
                }
            if (!rebuild && r.value != (UXRuleSlot*)0)
                {
                c.value = String.withCString(r.value.value());
                }
            }
        bool typing = !opChanged && r.value != (UXRuleSlot*)0 && r.value.field != (UXTextField*)0 && r.value.unit == (UXPopUpButton*)0;
        if (rebuild || (self.dependent() && !typing))
            {
            self.build();
            }
        else
            {
            self.mark(r);
            }
        self.changed();
        }
    // − : remove the line, or clear it when it is the only one of its kind.
    void rowRemove(UXRuleRow* r)
        {
        UXRuleVocabulary* v = self.vocabulary();
        if (r.isAction)
            {
            if (current.actionCount() > (i32)1)
                {
                current.removeActionAt(r.i);
                }
            else
                {
                self.resetAction((i32)0, v.actionAt((i32)0));
                }
            }
        else
            {
            if (current.conditionCount() > (i32)1)
                {
                current.removeConditionAt(r.i);
                }
            else
                {
                self.resetCondition((i32)0, v.fieldAt((i32)0));
                }
            }
        self.build();
        self.changed();
        }
    // + : a new line after this one, on the first field (action).
    void rowAdd(UXRuleRow* r)
        {
        UXRuleVocabulary* v = self.vocabulary();
        if (r.isAction)
            {
            current.insertAction(r.i + (i32)1, UXRuleAction.make((u8*)""));
            self.resetAction(r.i + (i32)1, v.actionAt((i32)0));
            }
        else
            {
            current.insertCondition(r.i + (i32)1, UXRuleCondition.make((u8*)"", (u8*)"", (u8*)""));
            self.resetCondition(r.i + (i32)1, v.fieldAt((i32)0));
            }
        self.build();
        self.changed();
        }
    }
