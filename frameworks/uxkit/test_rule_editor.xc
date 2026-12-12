// test_rule_editor.xc — UXRule and UXRuleEditor with two vocabularies that share nothing: a mail
// client's (e3mail's) and a cement works'.  Both go through the same API: the rule's JSON both ways as
// ids, what is valid, and the editor driven through its own controls as a user would (pick from a
// pop-up, type, press − and +): lines added and removed and the height following them, a field with an
// argument before its operator, a boolean with no operator, actions with no argument, a number with
// its unit, a duration for "in the last", the invalid mark, what each line reads as, a delegate giving
// one line's choices from another's and judging a value, the words replaced, and the rsc class.
//
// Views need a driver to live in a view tree: the AppKit driver in capture mode (no window shown) on
// macOS, the Win32 driver under Wine on win64, the GTK driver under Xvfb on Linux, the web driver
// under node on wasm32, and the iOS simulator's and Android emulator's own (run_rule_editor.sh).
#import <Stdio.xc>
#if OS_windows
#import "UXWin32Driver.xc"
#elif OS_android
#import "UXAndroidDriver.xc"
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
#elif OS_ios
#import "UXIosDriver.xc"
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
#elif ARCH_wasm32
#import "UXWebDriver.xc"
#elif OS_linux
#import "UXGtkDriver.xc"
#else
#import "UXAppKitDriver.xc"
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXRuleEditor.xc"
#import "UXRsc.xc"

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool same(u8* a, u8* b)
    {
    return UXStr.same(a, b);
    }
void pick(UXPopUpButton* p, u8* title)
    {
    p.selectByTitle(title);
    p.fire();
    }
void type(UXTextField* f, u8* text)
    {
    f.setText(text);
    f.fieldDidChange();
    }

// ---- two vocabularies ----------------------------------------------------------------------------

// A mail client's rules (e3mail's).
UXRuleVocabulary* mailVocabulary(void)
    {
    UXRuleVocabulary* v = new UXRuleVocabulary();
    u8* ops[5];
    ops[0] = (u8*)"contains"; ops[1] = (u8*)"is"; ops[2] = (u8*)"beginsWith"; ops[3] = (u8*)"endsWith"; ops[4] = (u8*)"matches";
    UXRuleField* f[4];
    f[0] = v.addField((u8*)"from", (u8*)"From", (i32)UX_RULE_TEXT);
    f[1] = v.addField((u8*)"tocc", (u8*)"To or Cc", (i32)UX_RULE_TEXT);
    f[2] = v.addField((u8*)"subject", (u8*)"Subject", (i32)UX_RULE_TEXT);
    f[3] = v.addField((u8*)"header", (u8*)"Any header", (i32)UX_RULE_TEXT).addArgument((u8*)"Header name");
    for (i32 k = (i32)0; k < (i32)4; k = k + (i32)1)
        {
        for (i32 i = (i32)0; i < (i32)5; i = i + (i32)1)
            {
            f[k].addOperator(ops[i]);
            }
        }
    v.addField((u8*)"mailbox", (u8*)"Mailbox", (i32)UX_RULE_CHOICE).addChoice((u8*)"inbox", (u8*)"Inbox").addChoice((u8*)"lists", (u8*)"Lists");
    v.addField((u8*)"encrypted", (u8*)"Encrypted", (i32)UX_RULE_BOOL);
    v.addField((u8*)"parts", (u8*)"Has parts of a kind", (i32)UX_RULE_CHOICE).addChoice((u8*)"sheet", (u8*)"Spreadsheet").addChoice((u8*)"mol", (u8*)"Molecule");
    v.addAction((u8*)"move", (u8*)"Move to").addArgument((i32)UX_RULE_CHOICE, (u8*)"Folder").addChoice((u8*)"archive", (u8*)"Archive")
        .addChoice((u8*)"junk", (u8*)"Junk");
    v.addAction((u8*)"read", (u8*)"Mark as read");
    v.addAction((u8*)"flag", (u8*)"Flag").addArgument((i32)UX_RULE_CHOICE, (u8*)"Colour").addChoice((u8*)"red", (u8*)"Red")
        .addChoice((u8*)"blue", (u8*)"Blue");
    v.addAction((u8*)"mute", (u8*)"Mute thread");
    v.addAction((u8*)"block", (u8*)"Block sender");
    v.addAction((u8*)"neverLegacy", (u8*)"Never show my legacy contacts");
    return v;
    }

// A cement works' rules.
UXRuleVocabulary* kilnVocabulary(void)
    {
    UXRuleVocabulary* v = new UXRuleVocabulary();
    v.addField((u8*)"kilnTemp", (u8*)"Kiln temperature", (i32)UX_RULE_NUMBER).setSuffix((u8*)"°C");
    v.addField((u8*)"siloLevel", (u8*)"Silo level", (i32)UX_RULE_NUMBER).setSuffix((u8*)"%");
    v.addField((u8*)"shift", (u8*)"Shift", (i32)UX_RULE_CHOICE).addChoice((u8*)"early", (u8*)"Early").addChoice((u8*)"late", (u8*)"Late")
        .addChoice((u8*)"night", (u8*)"Night");
    v.addField((u8*)"alarm", (u8*)"Alarm raised", (i32)UX_RULE_BOOL);
    v.addField((u8*)"since", (u8*)"Last service", (i32)UX_RULE_DATE);
    v.addAction((u8*)"openValve", (u8*)"Open valve").addArgument((i32)UX_RULE_CHOICE, (u8*)"Valve").addChoice((u8*)"v1", (u8*)"Bypass 1")
        .addChoice((u8*)"v2", (u8*)"Bypass 2");
    v.addAction((u8*)"feed", (u8*)"Reduce feed rate").addArgument((i32)UX_RULE_NUMBER, (u8*)"Rate").setSuffix((u8*)"t/h");
    v.addAction((u8*)"notify", (u8*)"Notify shift supervisor").addArgument((i32)UX_RULE_CHOICE, (u8*)"Supervisor")
        .addChoice((u8*)"s1", (u8*)"Ada").addChoice((u8*)"s2", (u8*)"Ben");
    v.addAction((u8*)"stopKiln", (u8*)"Stop kiln");
    return v;
    }

// ---- the rule as data ----------------------------------------------------------------------------
void testModel(UXRuleVocabulary* mail, UXRuleVocabulary* kiln)
    {
    Stdio.printf("-- the rule as data: ids both ways, in two vocabularies\n");
    UXRule* r = new UXRule();
    r.matchAll = false;
    r.addCondition((u8*)"header", (u8*)"is", (u8*)"yes").addArg((u8*)"X-Spam");
    r.addCondition((u8*)"encrypted", (u8*)0, (u8*)"false");
    r.addCondition((u8*)"mailbox", (u8*)"is", (u8*)"lists");
    r.addAction((u8*)"move").addArg((u8*)"junk");
    r.addAction((u8*)"neverLegacy");
    String* j = r.toJSON();
    Stdio.printf("  (%s)\n", j.cString());
    UXRule* b = UXRule.fromJSON(j);
    ck(b != (UXRule*)0 && !b.matchAll && b.conditionCount() == (i32)3 && b.actionCount() == (i32)2 && b.toJSON().equals(j),
       "mail: JSON and back, the same text (any; three conditions; two actions)");
    ck(b != (UXRule*)0 && same(b.conditionAt((i32)0).argAt((i32)0), (u8*)"X-Spam") && same(b.conditionAt((i32)2).value.cString(), (u8*)"lists")
       && same(b.actionAt((i32)0).argAt((i32)0), (u8*)"junk"),
       "...stored as ids: the header's name, the mailbox id, the folder id");
    ck(r.isValid(mail), "...valid");
    ck(same(r.conditionSentence(mail, (i32)0).cString(), (u8*)"Any header X-Spam is yes") && same(r.conditionSentence(mail, (i32)1).cString(), (u8*)"Encrypted no")
       && same(r.conditionSentence(mail, (i32)2).cString(), (u8*)"Mailbox is Lists") && same(r.actionSentence(mail, (i32)0).cString(), (u8*)"Move to Junk")
       && same(r.actionSentence(mail, (i32)1).cString(), (u8*)"Never show my legacy contacts"),
       "...read with the names: an argument, a boolean, a choice's name, an action with none");

    UXRule* k = new UXRule();
    k.addCondition((u8*)"kilnTemp", (u8*)"gt", (u8*)"1450");
    k.addCondition((u8*)"alarm", (u8*)0, (u8*)"true");
    k.addCondition((u8*)"since", (u8*)"inLast", (u8*)"6 month");
    k.addAction((u8*)"feed").addArg((u8*)"12.5");
    k.addAction((u8*)"stopKiln");
    String* kj = k.toJSON();
    Stdio.printf("  (%s)\n", kj.cString());
    UXRule* kb = UXRule.fromJSON(kj);
    ck(kb != (UXRule*)0 && kb.toJSON().equals(kj) && k.isValid(kiln), "kiln: JSON and back, the same text, valid");
    ck(same(k.conditionSentence(kiln, (i32)0).cString(), (u8*)"Kiln temperature > 1450 °C") && same(k.conditionSentence(kiln, (i32)2).cString(), (u8*)"Last service is in the last 6 months")
       && same(k.actionSentence(kiln, (i32)0).cString(), (u8*)"Reduce feed rate 12.5 t/h") && same(k.actionSentence(kiln, (i32)1).cString(), (u8*)"Stop kiln"),
       "...read: a number with its unit, a duration, an action's number with its unit, an action with none");

    ck(UXRule.fromJSON(String.withCString((u8*)"not json")) == (UXRule*)0 && UXRule.fromJSON(String.withCString((u8*)"{\"a\":1}")) == (UXRule*)0,
       "text that is not a rule gives nil");
    k.addCondition((u8*)"kilnTemp", (u8*)"gt", (u8*)"hot");
    ck(!k.conditionValid(kiln, (i32)3), "a number that is not one is not valid");
    k.addCondition((u8*)"kilnTemp", (u8*)"contains", (u8*)"1");
    ck(!k.conditionValid(kiln, (i32)4), "an operator the field does not offer is not valid");
    k.addCondition((u8*)"shift", (u8*)"is", (u8*)"weekend");
    ck(!k.conditionValid(kiln, (i32)5), "a choice the field does not have is not valid");
    r.conditionAt((i32)0).setArg((i32)0, (u8*)"");
    ck(!r.conditionValid(mail, (i32)0), "an empty argument is not valid");
    ck(UXRule.isDuration((u8*)"6 month") && !UXRule.isDuration((u8*)"6") && !UXRule.isDuration((u8*)"6 fortnight"), "durations: a number and a unit id");
    Array* d = UXRuleVocabulary.defaultOperators((i32)UX_RULE_NUMBER);
    ck(d.count() == (u32)6 && same(((String*)d.get((u32)0)).cString(), (u8*)"eq") && same(kiln.operatorName((u8*)"lt"), (u8*)"<"),
       "a number's default operators: eq ne lt gt le ge, shown as = ≠ < > ≤ ≥");
    }

// ---- the editor ----------------------------------------------------------------------------------
i32 gChanges;
i32 gHeight;
class Listener : Object
    {
    void changed(UXRuleEditor* e)
        {
        gChanges = gChanges + (i32)1;
        }
    void resized(UXRuleEditor* e, i32 h)
        {
        gHeight = h;
        }
    }

#if !OS_windows && !OS_android && !OS_ios && !ARCH_wasm32 && !OS_linux
extern i32 ux_ak_control_frame(i32 handle, i32 node, i32* x, i32* y, i32* w, i32* h);
extern i32 ux_ak_test_control_intrinsic_width(i32 handle, i32 node);
// AppKit: a line's − and + are native push buttons of one width, both inside the editor
void testNativeButtons(UXView* content, UXWindow* win, UXRuleVocabulary* v)
    {
    Stdio.printf("-- the native buttons (AppKit)\n");
    UXRuleEditor* ed = new UXRuleEditor();
    content.addSubview(ed, UXGeom.make((i16)10, (i16)10, (i16)620, (i16)10));
    ed.setVocabulary(v);
    win.tree.finalise();
    win.displayAll();
    UXRuleRow* c0 = ed.conditionRow((i32)0);
    i32 mx = (i32)0;
    i32 my = (i32)0;
    i32 mw = (i32)0;
    i32 mh = (i32)0;
    i32 px = (i32)0;
    i32 py = (i32)0;
    i32 pw = (i32)0;
    i32 ph = (i32)0;
    i32 hm = ux_ak_control_frame(win.handle, (i32)c0.minus.index, &mx, &my, &mw, &mh);
    i32 hp = ux_ak_control_frame(win.handle, (i32)c0.plus.index, &px, &py, &pw, &ph);
    UXRect pf = c0.plus.absoluteFrame();
    UXRect mf = c0.minus.absoluteFrame();
    Stdio.printf("  (minus: layout %d,%d %dx%d native %d,%d %dx%d; plus: layout %d,%d %dx%d native %d,%d %dx%d)\n",
                 (i32)mf.x, (i32)mf.y, (i32)mf.w, (i32)mf.h, mx, my, mw, mh, (i32)pf.x, (i32)pf.y, (i32)pf.w, (i32)pf.h, px, py, pw, ph);
    ck(hm != (i32)0 && hp != (i32)0 && pw == mw && pw == (i32)pf.w && px == (i32)pf.x,
       "a line's + is as wide as its −, where the layout put it");
    i32 iw = ux_ak_test_control_intrinsic_width(win.handle, (i32)c0.plus.index);
    Stdio.printf("  (a push button with + needs %d)\n", iw);
    ck(iw > (i32)0 && pw >= iw && mw >= ux_ak_test_control_intrinsic_width(win.handle, (i32)c0.minus.index),
       "...and wide enough for AppKit to draw each whole (its intrinsic width)");
    ed.removeFromSuperview();
    }
#endif
void testMailEditor(UXView* content, UXRuleVocabulary* v)
    {
    Stdio.printf("-- the editor, mail: a new rule\n");
    UXRuleEditor* ed = new UXRuleEditor();
    Listener* l = new Listener();
    ed.onChange = &l.changed;
    ed.onHeightChange = &l.resized;
    content.addSubview(ed, UXGeom.make((i16)10, (i16)10, (i16)620, (i16)10));
    ed.setVocabulary(v);
    UXRule* r = ed.rule();
    ck(r.conditionCount() == (i32)1 && r.actionCount() == (i32)1 && same(r.conditionAt((i32)0).field.cString(), (u8*)"from")
       && same(r.conditionAt((i32)0).op.cString(), (u8*)"contains") && same(r.actionAt((i32)0).argAt((i32)0), (u8*)"archive"),
       "a new rule: one condition on the first field and its first operator; one action with its first folder's id");
    i32 h4 = (i32)4 * (i32)UX_RULE_ROW_H + (i32)3 * (i32)UX_RULE_GAP;
    ck((i32)ed.frame().h == h4, "its height: four lines");
    UXRuleRow* c0 = ed.conditionRow((i32)0);
    ck(ed.rowInvalid(c0) && !ed.isValid(), "the empty condition is marked; the rule is not valid");
    i32 ch0 = gChanges;
    type(c0.value.field, (u8*)"bob");
    ck(same(r.conditionAt((i32)0).value.cString(), (u8*)"bob") && gChanges == ch0 + (i32)1 && !ed.rowInvalid(c0)
       && same(ed.rowSentence(c0), (u8*)"Condition 1: From contains bob") && ed.isValid(),
       "typed: kept, heard once, unmarked, read \"Condition 1: From contains bob\"; the rule valid");

    c0.plus.fire();
    i32 h5 = (i32)5 * (i32)UX_RULE_ROW_H + (i32)4 * (i32)UX_RULE_GAP;
    ck(r.conditionCount() == (i32)2 && (i32)ed.frame().h == h5 && gHeight == h5, "+ : two conditions, five lines tall, and told so");
    UXRuleRow* c1 = ed.conditionRow((i32)1);
    pick(c1.kindPop, (u8*)"Any header");
    c1 = ed.conditionRow((i32)1);
    ck(c1.args.count() == (u32)1 && c1.arg((i32)0).field != (UXTextField*)0 && c1.opPop.count() == (i32)5, "Any header: a field for the header's name, five operators");
    type(c1.arg((i32)0).field, (u8*)"X-Spam");
    pick(c1.opPop, (u8*)"is");
    type(c1.value.field, (u8*)"yes");
    UXRuleCondition* hc = r.conditionAt((i32)1);
    ck(same(hc.field.cString(), (u8*)"header") && same(hc.argAt((i32)0), (u8*)"X-Spam") && same(hc.op.cString(), (u8*)"is") && same(hc.value.cString(), (u8*)"yes")
       && same(ed.rowSentence(ed.conditionRow((i32)1)), (u8*)"Condition 2: Any header X-Spam is yes"),
       "...the rule has the field, the name, the operator id and the value; read in full");

    ed.conditionRow((i32)1).plus.fire();
    UXRuleRow* c2 = ed.conditionRow((i32)2);
    pick(c2.kindPop, (u8*)"Encrypted");
    c2 = ed.conditionRow((i32)2);
    ck(c2.opPop == (UXPopUpButton*)0 && c2.value.pop != (UXPopUpButton*)0 && c2.value.pop.count() == (i32)2 && same(r.conditionAt((i32)2).value.cString(), (u8*)"true"),
       "Encrypted: no operator, a yes/no pop-up, stored \"true\"");
    pick(c2.value.pop, (u8*)"no");
    ck(same(r.conditionAt((i32)2).value.cString(), (u8*)"false"), "...\"no\" is stored \"false\"");
    pick(c2.kindPop, (u8*)"Has parts of a kind");
    c2 = ed.conditionRow((i32)2);
    pick(c2.value.pop, (u8*)"Molecule");
    ck(same(r.conditionAt((i32)2).value.cString(), (u8*)"mol") && same(ed.rowSentence(ed.conditionRow((i32)2)), (u8*)"Condition 3: Has parts of a kind is Molecule"),
       "Has parts of a kind: Molecule shown, its id \"mol\" stored");

    UXRuleRow* a0 = ed.actionRow((i32)0);
    pick(a0.kindPop, (u8*)"Never show my legacy contacts");
    a0 = ed.actionRow((i32)0);
    UXRect pf = a0.plus.frame();
    ck(a0.args.count() == (u32)0 && r.actionAt((i32)0).args.count() == (u32)0 && r.actionValid(v, (i32)0) && !ed.rowInvalid(a0)
       && (i32)pf.x + (i32)pf.w == (i32)ed.frame().w && same(ed.rowSentence(a0), (u8*)"Action 1: Never show my legacy contacts"),
       "an action with no argument: no controls but − and + (at the right edge), valid, read");
    a0.plus.fire();
    UXRuleRow* a1 = ed.actionRow((i32)1);
    pick(a1.kindPop, (u8*)"Flag");
    a1 = ed.actionRow((i32)1);
    pick(a1.arg((i32)0).pop, (u8*)"Blue");
    ck(same(r.actionAt((i32)1).argAt((i32)0), (u8*)"blue") && same(ed.rowSentence(a1), (u8*)"Action 2: Flag Blue"), "Flag: a colour the app supplies, its id stored");
    pick(ed.matchButton(), (u8*)"any");
    ck(!r.matchAll && ed.isValid(), "any: kept; the whole rule valid");

    ed.conditionRow((i32)0).minus.fire();
    ed.conditionRow((i32)0).minus.fire();
    ed.conditionRow((i32)0).minus.fire();
    ck(r.conditionCount() == (i32)1 && same(r.conditionAt((i32)0).field.cString(), (u8*)"from") && r.conditionAt((i32)0).value.byteLength() == (u32)0,
       "− to the last condition: still one, cleared to the first field");
    ed.actionRow((i32)1).minus.fire();
    ed.actionRow((i32)0).minus.fire();
    ck(r.actionCount() == (i32)1 && same(r.actionAt((i32)0).action.cString(), (u8*)"move") && (i32)ed.frame().h == h4 && gHeight == h4,
       "− to the last action: still one, the first action; four lines again");
    UXRuleRow* rr = ed.conditionRow((i32)0);
    ck(same(rr.minus.accLabel, (u8*)"Remove condition 1") && same(rr.plus.accLabel, (u8*)"Add a condition after condition 1") && rr.box.accRole == (i32)UX_ROLE_GROUP
       && same(rr.kindPop.accLabel, (u8*)"Field") && same(rr.opPop.accLabel, (u8*)"Operator") && same(rr.value.field.accLabel, (u8*)"Value"),
       "a line is a group; − and + say what they do; Field, Operator, Value");
    ed.removeFromSuperview();
    }

void testKilnEditor(UXView* content, UXRuleVocabulary* v)
    {
    Stdio.printf("-- the editor, a cement works: the same API\n");
    UXRuleEditor* ed = new UXRuleEditor();
    content.addSubview(ed, UXGeom.make((i16)10, (i16)10, (i16)620, (i16)10));
    UXRule* saved = new UXRule();
    saved.addCondition((u8*)"kilnTemp", (u8*)"gt", (u8*)"1450");
    saved.addAction((u8*)"stopKiln");
    ed.setVocabulary(v);
    ed.setRule(UXRule.fromJSON(saved.toJSON()));
    UXRuleRow* c0 = ed.conditionRow((i32)0);
    ck(same(c0.kindPop.selectedTitle(), (u8*)"Kiln temperature") && same(c0.opPop.selectedTitle(), (u8*)">") && same(c0.value.field.text(), (u8*)"1450")
       && same(ed.rowSentence(c0), (u8*)"Condition 1: Kiln temperature > 1450 °C"),
       "a saved rule shown: Kiln temperature, >, 1450, read with its unit");
    pick(c0.opPop, (u8*)"≤");
    ck(same(ed.rule().conditionAt((i32)0).op.cString(), (u8*)"le"), "≤ chosen: stored \"le\"");
    type(c0.value.field, (u8*)"hot");
    ck(ed.rowInvalid(ed.conditionRow((i32)0)) && !ed.isValid(), "\"hot\" is not a number: marked, not valid");
    type(c0.value.field, (u8*)"1500");
    c0.plus.fire();
    UXRuleRow* c1 = ed.conditionRow((i32)1);
    pick(c1.kindPop, (u8*)"Last service");
    c1 = ed.conditionRow((i32)1);
    pick(c1.opPop, (u8*)"is in the last");
    c1 = ed.conditionRow((i32)1);
    ck(c1.value.unit != (UXPopUpButton*)0, "a date \"is in the last\": a number and a unit");
    type(c1.value.field, (u8*)"6");
    ck(same(ed.rule().conditionAt((i32)1).value.cString(), (u8*)"6 day"), "...6 is \"6 day\"");
    pick(c1.value.unit, (u8*)"months");
    ck(same(ed.rule().conditionAt((i32)1).value.cString(), (u8*)"6 month") && same(ed.rowSentence(ed.conditionRow((i32)1)), (u8*)"Condition 2: Last service is in the last 6 months"),
       "...months: \"6 month\", read \"6 months\"");
    UXRuleRow* a0 = ed.actionRow((i32)0);
    ck(a0.args.count() == (u32)0 && !ed.rowInvalid(a0), "Stop kiln: no argument");
    a0.plus.fire();
    UXRuleRow* a1 = ed.actionRow((i32)1);
    pick(a1.kindPop, (u8*)"Reduce feed rate");
    a1 = ed.actionRow((i32)1);
    type(a1.arg((i32)0).field, (u8*)"12.5");
    ck(same(ed.rule().actionAt((i32)1).argAt((i32)0), (u8*)"12.5") && same(ed.rowSentence(a1), (u8*)"Action 2: Reduce feed rate 12.5 t/h"),
       "Reduce feed rate: a number, read with its unit");
    ck(ed.isValid(), "the kiln rule valid");
    ed.removeFromSuperview();
    }

// A delegate: the valves on offer follow the shift (the night shift may only use Bypass 2), and a kiln
// temperature over 2000 is refused.
class Works : Object<UXRuleEditorDelegate>
    {
    UXRuleVocabulary* v;
    i32 heard;
    UXRuleVocabulary* ruleEditorVocabulary(UXRuleEditor* e)
        {
        return v;
        }
    Array* ruleEditorActionChoices(UXRuleEditor* e, i32 action, i32 arg)
        {
        UXRule* r = e.rule();
        UXRuleAction* a = r.actionAt(action);
        if (!same(a.action.cString(), (u8*)"openValve"))
            {
            return (Array*)0;
            }
        for (i32 i = (i32)0; i < r.conditionCount(); i = i + (i32)1)
            {
            UXRuleCondition* c = r.conditionAt(i);
            if (same(c.field.cString(), (u8*)"shift") && same(c.value.cString(), (u8*)"night"))
                {
                Array* only = new Array();
                only.add((Object*)UXRuleChoice.make((u8*)"v2", (u8*)"Bypass 2"));
                return only;
                }
            }
        return (Array*)0;
        }
    bool ruleEditorConditionIsValid(UXRuleEditor* e, i32 condition)
        {
        UXRuleCondition* c = e.rule().conditionAt(condition);
        return !same(c.field.cString(), (u8*)"kilnTemp") || UXStr.toInt(c.value.cString()) <= (i32)2000;
        }
    void ruleEditorDidChange(UXRuleEditor* e)
        {
        heard = heard + (i32)1;
        }
    }

void testDelegate(UXView* content, UXRuleVocabulary* v)
    {
    Stdio.printf("-- a delegate: the vocabulary, choices that follow another line, a value refused\n");
    UXRuleEditor* ed = new UXRuleEditor();
    content.addSubview(ed, UXGeom.make((i16)10, (i16)10, (i16)620, (i16)10));
    Works* w = new Works();
    w.v = v;
    ed.setDelegate((UXRuleEditorDelegate*)w);
    ck(ed.vocabulary() == v && ed.rule().conditionCount() == (i32)1, "the vocabulary from the delegate");
    UXRuleRow* a0 = ed.actionRow((i32)0);
    ck(a0.arg((i32)0).pop.count() == (i32)2, "Open valve: both valves while no shift is named");
    UXRuleRow* c0 = ed.conditionRow((i32)0);
    pick(c0.kindPop, (u8*)"Shift");
    pick(ed.conditionRow((i32)0).value.pop, (u8*)"Night");
    a0 = ed.actionRow((i32)0);
    ck(a0.arg((i32)0).pop.count() == (i32)1 && same(a0.arg((i32)0).pop.selectedTitle(), (u8*)"Bypass 2"), "...the night shift: only Bypass 2 offered");
    ck(!ed.isValid() && ed.rowInvalid(a0), "...the valve chosen before (Bypass 1) is no longer one of the choices: marked");
    pick(a0.arg((i32)0).pop, (u8*)"Bypass 2");
    ck(ed.isValid() && w.heard > (i32)0, "Bypass 2 chosen: valid; each change heard by the delegate");
    pick(ed.conditionRow((i32)0).kindPop, (u8*)"Kiln temperature");
    type(ed.conditionRow((i32)0).value.field, (u8*)"2500");
    ck(ed.rowInvalid(ed.conditionRow((i32)0)) && !ed.isValid(), "2500 °C: complete, but the delegate refuses it");
    type(ed.conditionRow((i32)0).value.field, (u8*)"1800");
    ck(!ed.rowInvalid(ed.conditionRow((i32)0)), "1800 °C: accepted");
    ed.removeFromSuperview();
    }

void testWords(UXView* content, UXRuleVocabulary* v)
    {
    Stdio.printf("-- the words replaced (an app's own language)\n");
    v.setName((u8*)"bool.true", (u8*)"ja");
    v.setName((u8*)"bool.false", (u8*)"nein");
    v.setName((u8*)"op.gt", (u8*)"über");
    v.setName((u8*)"unit.month", (u8*)"Monate");
    UXRuleEditorText* t = new UXRuleEditorText();
    t.ifWord = String.withCString((u8*)"Wenn");
    t.conditionLine = String.withCString((u8*)"Bedingung {n}");
    t.removeCondition = String.withCString((u8*)"Bedingung {n} entfernen");
    UXRuleEditor* ed = new UXRuleEditor();
    content.addSubview(ed, UXGeom.make((i16)10, (i16)10, (i16)620, (i16)10));
    ed.setText(t);
    ed.setVocabulary(v);
    UXRuleRow* c0 = ed.conditionRow((i32)0);
    pick(c0.kindPop, (u8*)"Alarm raised");
    c0 = ed.conditionRow((i32)0);
    ck(same(c0.value.pop.titleAt((i32)0), (u8*)"ja") && same(c0.value.pop.titleAt((i32)1), (u8*)"nein"), "yes/no shown as the app names them");
    pick(c0.kindPop, (u8*)"Kiln temperature");
    c0 = ed.conditionRow((i32)0);
    pick(c0.opPop, (u8*)"über");
    type(c0.value.field, (u8*)"900");
    ck(same(ed.rule().conditionAt((i32)0).op.cString(), (u8*)"gt") && same(ed.rowSentence(c0), (u8*)"Bedingung 1: Kiln temperature über 900 °C"),
       "an operator renamed, still stored \"gt\"; the line read in the app's words");
    ck(same(c0.minus.accLabel, (u8*)"Bedingung 1 entfernen"), "− says the app's words");
    ed.removeFromSuperview();
    }

// Everything, once the driver main made is up (on iOS and Android, from the shell's entry).
void body(void)
    {
    gFails = (i32)0;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver(gDriver);
    app.running = true;
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Rules", UXGeom.make((i16)0, (i16)0, (i16)660, (i16)520), content);
    app.addWindow(win);
    UXRuleVocabulary* mail = mailVocabulary();
    UXRuleVocabulary* kiln = kilnVocabulary();
    testModel(mail, kiln);
#if !OS_windows && !OS_android && !OS_ios && !ARCH_wasm32 && !OS_linux
    testNativeButtons(content, win, mail);
#endif
    testMailEditor(content, mail);
    testKilnEditor(content, kiln);
    testDelegate(content, kilnVocabulary());
    testWords(content, kilnVocabulary());
    Stdio.printf("-- the rsc class\n");
    ck((UXRuleEditor* ?)UXRsc.make((u8*)"UXRuleEditor") != (UXRuleEditor*)0, "a form can place one: UXRsc makes a UXRuleEditor");
    Stdio.printf(gFails == (i32)0 ? "PASS: rule editor\n" : "FAIL: %d check(s)\n", gFails);
#if OS_android
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
#elif OS_ios
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
#endif
    }
void main(void)
    {
#if OS_windows
    gDriver = new UXWin32Driver();
#elif OS_android
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&body);
    ux_and_shell_run();
    return;
#elif OS_ios
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&body);
    ux_ios_shell_run();
    return;
#elif ARCH_wasm32
    gDriver = new UXWebDriver();
#elif OS_linux
    gDriver = new UXGtkDriver();
#else
    ux_ak_set_capture((i32)1);
    gDriver = new UXAppKitDriver();
#endif
    body();
    }
