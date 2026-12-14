// test_spelling.xc — spelling and grammar (UXTextView.setSpellChecking, UXDocView's text blocks, and
// UXSpelling's Edit menu items), headless: the settings, what is asked of the platform (none while
// read-only or sensitive), a document passing them to its blocks, the text and its HTML untouched,
// and the menu's toggles and check marks.  The backends' tests read the native settings back.
#import <Stdio.xc>
#import "UXTextView.xc"
#import "UXDocView.xc"
#import "UXSpelling.xc"
#import "UXMenu.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

void main(void)
    {
    // with no backend there is no checker known to stay on the device, so the default policy blocks
    // checking; the platform's checker is then accepted for the rest of the checks
    Stdio.printf("-- on the device only (the default)\n");
    UXTextView* pv = new UXTextView();
    ck(UXSpelling.isOnDeviceOnly(), "on the device only by default");
    ck(!UXSpelling.isAvailable() && pv.isSpellChecking() && pv.spellingFlags() == (i32)0,
       "no checker known to be on the device: nothing asked of the platform, the setting kept");
    pv.setSpellChecking(true);
    pv.setGrammarChecking(true);
    ck(pv.spellingFlags() == (i32)0, "...even when asked for spelling and grammar");
    UXMenu* m0 = new UXMenu();
    UXSpelling* s0 = UXSpelling.addSpellingItems(m0, (UXView*)pv);
    ck(!s0.typingItem.checked && !s0.grammarItem.checked && !s0.typingItem.enabled && !s0.grammarItem.enabled,
       "the menu's toggles unmarked and dimmed");
    s0.menuTyping(s0.typingItem);
    ck(pv.isSpellChecking(), "picking the dimmed toggle changes nothing");
    ck(UXStr.len(UXSpelling.unavailableReason()) > (u16)0, "...and there is a reason to show for it");
    UXSpelling.setOnDeviceOnly(false);
    ck(!UXSpelling.isOnDeviceOnly() && UXSpelling.isAvailable() && pv.spellingFlags() == (i32)(UX_SPELL_TYPING | UX_SPELL_GRAMMAR),
       "the platform's checker accepted (setOnDeviceOnly(false)): asked again");
    ck(UXStr.len(UXSpelling.unavailableReason()) == (u16)0, "...and no reason given once it is available");
    s0.refreshChecks();
    ck(s0.typingItem.checked && s0.typingItem.enabled, "...and the toggle marked and live");

    Stdio.printf("-- a text view\n");
    UXTextView* tv = new UXTextView();
    ck(tv.isSpellChecking() && !tv.isGrammarChecking(), "spelling on, grammar off by default");
    ck(tv.spellingFlags() == (i32)UX_SPELL_TYPING, "...so the platform is asked to mark misspellings as the user types");
    tv.setGrammarChecking(true);
    ck(tv.spellingFlags() == (i32)(UX_SPELL_TYPING | UX_SPELL_GRAMMAR), "grammar on: asked for both");
    tv.setEditable(false);
    ck(tv.spellingFlags() == (i32)0 && tv.isSpellChecking(), "read-only: nothing asked, the setting kept");
    tv.setEditable(true);
    tv.setSensitive(true);
    ck(tv.spellingFlags() == (i32)0, "sensitive: nothing asked");
    tv.setSensitive(false);
    tv.setSpellChecking(false);
    ck(tv.spellingFlags() == (i32)0 && tv.isGrammarChecking(), "spelling off: nothing asked, grammar's setting kept");
    tv.setSpellChecking(true);
    ck(tv.nativeSpelling() == (i32)-1 && tv.checkSpellingNow() == (i32)-1 && !tv.showSpellingPanel() && !tv.selectNextMisspelling(),
       "no native view: no native state, no check on request, no panel");

    Stdio.printf("-- a document's text blocks\n");
    u8* html = (u8*)"<p>Teh quikc brown fox</p><p>Second paragrahp here.</p>";
    UXDoc* doc = UXDoc.fromHTML(html, (UXHTMLViewDelegate*)0);
    String* before = doc.toHTML();
    UXDocView* dv = new UXDocView();
    dv.setDoc(doc, true);
    i32 blocks = (i32)0;
    i32 checking = (i32)0;
    for (u32 i = (u32)0; i < dv.doc().count(); i = i + (u32)1)
        {
        UXTextView* b = (UXTextView* ?)dv.viewOfBlock(i);
        if (b != (UXTextView*)0)
            {
            blocks = blocks + (i32)1;
            if (b.spellingFlags() == (i32)UX_SPELL_TYPING)
                {
                checking = checking + (i32)1;
                }
            }
        }
    ck(dv.isSpellChecking() && blocks > (i32)0 && checking == blocks, "every text block checks spelling by default");
    dv.setGrammarChecking(true);
    dv.setSpellChecking(false);
    i32 off = (i32)0;
    for (u32 i = (u32)0; i < dv.doc().count(); i = i + (u32)1)
        {
        UXTextView* b = (UXTextView* ?)dv.viewOfBlock(i);
        if (b != (UXTextView*)0 && b.spellingFlags() == (i32)0 && b.isGrammarChecking())
            {
            off = off + (i32)1;
            }
        }
    ck(off == blocks, "setSpellChecking(false) and setGrammarChecking reach every block");
    dv.setSpellChecking(true);
    ck(dv.doc().toHTML().equals(before), "the document's HTML is the same after checking (misspellings and all)");
    UXDocView* rv = new UXDocView();
    rv.setDoc(UXDoc.fromHTML(html, (UXHTMLViewDelegate*)0), false);
    UXTextView* rb = (UXTextView* ?)rv.viewOfBlock((u32)0);
    ck(rb != (UXTextView*)0 && rb.spellingFlags() == (i32)0, "a document being read checks nothing");

    Stdio.printf("-- the Edit menu's Spelling and Grammar\n");
    UXMenu* edit = new UXMenu();
    UXSpelling* sp = UXSpelling.addSpellingItems(edit, (UXView*)dv);
    UXMenuItem* subItem = (UXMenuItem* ?)edit.items.get(edit.items.count() - (u32)1);
    UXMenu* sub = subItem != (UXMenuItem*)0 ? subItem.submenu() : (UXMenu*)0;
    ck(sub != (UXMenu*)0 && sub.items.count() == (u32)5, "a submenu: panel, check now, a separator, the two toggles");
    UXMenuItem* panel = sub != (UXMenu*)0 ? (UXMenuItem* ?)sub.items.get((u32)0) : (UXMenuItem*)0;
    UXMenuItem* now = sub != (UXMenu*)0 ? (UXMenuItem* ?)sub.items.get((u32)1) : (UXMenuItem*)0;
    ck(panel != (UXMenuItem*)0 && panel.keyMods == (i32)UX_MOD_COMMAND && panel.key == (u8)':', "Show Spelling and Grammar: Command-colon");
    ck(now != (UXMenuItem*)0 && now.keyMods == (i32)UX_MOD_COMMAND && now.key == (u8)';', "Check Document Now: Command-semicolon");
    ck(sp.typingItem.checked && sp.grammarItem.checked, "the toggles' marks follow the document (spelling on, grammar on)");
    sp.menuTyping(sp.typingItem);
    ck(!dv.isSpellChecking() && !sp.typingItem.checked, "Check Spelling While Typing picked: off, unmarked");
    sp.menuTyping(sp.typingItem);
    sp.menuGrammar(sp.grammarItem);
    ck(dv.isSpellChecking() && sp.typingItem.checked && !dv.isGrammarChecking() && !sp.grammarItem.checked,
       "picked again: on; Check Grammar With Spelling picked: grammar off, unmarked");
    sp.menuCheckNow(now);
    sp.menuPanel(panel);
    ck(dv.doc().toHTML().equals(before), "Check Document Now and the panel item change no text");

    Stdio.printf(gFails == (i32)0 ? "PASS: spelling and grammar\n" : "FAIL: %d check(s)\n", gFails);
    }
