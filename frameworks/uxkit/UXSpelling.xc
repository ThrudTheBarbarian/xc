// UXSpelling.xc — an Edit menu's Spelling and Grammar submenu, driving a UXTextView or a UXDocView:
//
//     UXSpelling.addSpellingItems(editMenu, docView);   // or nil: whichever text view has the keyboard
//
// Show Spelling and Grammar (Command-colon; F7 elsewhere) opens the platform's spelling panel where it
// has one (AppKit), else selects the next misspelled word where the platform can find one; Check
// Document Now (Command-semicolon) marks every misspelling; Check Spelling While Typing and Check
// Grammar With Spelling turn the checking on and off, each with a check mark.  The checking itself is
// UXTextView.setSpellChecking and setGrammarChecking (a UXDocView passes them to its text blocks).
#import "UXView.xc"
#import "UXMenu.xc"
#import "UXTextView.xc"
#import "UXDocView.xc"
#import "UXApplication.xc"
#import "UXSpellCheck.xc"
#import "NotificationCenter.xc"

// The controllers addSpellingItems made: a menu item never owns its target (a stored callback holds it
// weakly), and a menu lives as long as the program, so its controller is kept here.
Array<UXSpelling>* gUXSpellingKept;

class UXSpelling : Object
    {
    weak : UXView* target;     // the text view or document view the items act on; nil: the one in use
    UXMenuItem* typingItem;    // Check Spelling While Typing
    UXMenuItem* grammarItem;   // Check Grammar With Spelling

    // ---- where the text may go -------------------------------------------------------------------
    // On the device only (true, the default): spell checking runs only where the platform's checker is
    // known to stay on the device (AppKit, Windows, iOS).  Android's checker is whichever service the
    // user picked, so Android is not spell checked unless the app calls setOnDeviceOnly(false) to accept
    // it.  The web is never spell checked, whatever the app asks: a browser's checker may send the text
    // to a server (Chrome's Enhanced spell check, Edge's Editor), and a page can neither see nor prevent
    // that.  Set it at launch, before any text view is made: views made earlier take it at their next
    // spelling change.
    static void setOnDeviceOnly(bool on)
        {
        UXTextView.setSpellingOpen(!on);
        }
    static bool isOnDeviceOnly(void)
        {
        return !UXTextView.spellingOpen();
        }
    // Whether spell checking can be switched on here: the checker is on the device, or the app accepted
    // the platform's (setOnDeviceOnly(false)).
    static bool isAvailable(void)
        {
        return UXTextView.spellingAllowed();
        }
    // The web's on-device checker (#1523): ask for a word list at url (UTF-8, one word per line or
    // whitespace separated; '#' comments).  Foundation's Bundle fetches and caches it (IndexedDB on
    // the web; version gives it its own cached copy).  Checking runs in the worker, and nothing
    // about the text leaves the device.  It becomes available once the dictionary is loaded.  Where
    // the backend has no such checker, nothing happens.
    static void setWebDictionary(u8* lang, u8* url, u8* version)
        {
        UXSpellCheck.setWebDictionary(lang, url, version);
        }
    static bool webDictionaryReady(void)
        {
        return UXSpellCheck.webStatus() == (i32)1;
        }
    // Words to leave alone (ignored for this session / learned): added to the local checker's own list.
    static void ignoreWord(u8* word)
        {
        UXSpellCheck.ignoreWord(word);
        }
    static void learnWord(u8* word)
        {
        UXSpellCheck.learnWord(word);
        }
    static Array<String>* suggestions(u8* word, i32 max)
        {
        return UXSpellCheck.suggestions(word, max);
        }
    // Why spell checking is off here, in words an app can show beside the dimmed menu items or in its
    // help ("" when it is available).
    static u8* unavailableReason(void)
        {
        if (UXTextView.spellingAllowed())
            {
            return (u8*)"";
            }
        if (UXTextView.spellCheckingRefused())
            {
            return (u8*)"Not available in the browser: browsers may send text to a server to check it, "
                        "and a page cannot see or prevent that.";
            }
        if (UXSpellCheck.webConfigured() && !UXTextView.spellCheckerIsLocal())
            {
            return UXSpellCheck.webStatus() < (i32)0 ? (u8*)"The spelling dictionary could not be loaded."
                                                      : (u8*)"Loading the spelling dictionary...";
            }
        if (gDriver == (UXViewDriver*)0)
            {
            return (u8*)"No spell checker here.";
            }
        callback f i32(void) = &gDriver.textViewSetSpelling;
        if (!f)
            {
            return (u8*)"This system has no spell checker.";
            }
        return (u8*)"Off: this system's spell checker may send text off the device.";
        }

    // A Spelling and Grammar submenu added to menu (an Edit menu), acting on target (a UXTextView or a
    // UXDocView), or, with nil, on whichever of those has the keyboard when an item is picked.  Returns
    // the controller (kept for the life of the program).
    static UXSpelling* addSpellingItems(UXMenu* menu, UXView* target)
        {
        UXSpelling* c = new UXSpelling();
        c.target = target;
        if (gUXSpellingKept == (Array<UXSpelling>*)0)
            {
            gUXSpellingKept = new Array();
            }
        gUXSpellingKept.add(c);
        UXMenu* sub = menu.addSubmenu((u8*)"Spelling and Grammar");
        sub.addItem((u8*)"Show Spelling and Grammar", &c.menuPanel)
            .setIdent((u8*)"edit.spelling.panel")
            .setShortcutMods((u16)':', (i32)UX_MOD_COMMAND)
            .setShortcutElsewhere((u16)UX_KEY_F7, (i32)0);
        sub.addItem((u8*)"Check Document Now", &c.menuCheckNow).setIdent((u8*)"edit.spelling.checkNow").setShortcutMods((u16)';', (i32)UX_MOD_COMMAND);
        sub.addSeparator();
        c.typingItem = sub.addItem((u8*)"Check Spelling While Typing", &c.menuTyping).setIdent((u8*)"edit.spelling.whileTyping");
        c.grammarItem = sub.addItem((u8*)"Check Grammar With Spelling", &c.menuGrammar).setIdent((u8*)"edit.spelling.grammar");
        c.refreshChecks();
        NotificationCenter.shared().addObserver((Object*)c, &c.spellAvailabilityChanged,
                                                 String.withCString((u8*)"UXSpellAvailabilityDidChange"), (Object*)0);
        return c;
        }
    void spellAvailabilityChanged(Notification* note)
        {
        self.refreshChecks();
        }

    // The view the items act on now: the target, or the text view (or the document view round it) that
    // has the keyboard in the key window.
    UXView* current(void)
        {
        if (target != (UXView*)0)
            {
            return target;
            }
        UXApplication* app = gApp;
        UXWindow* w = app != (UXApplication*)0 ? app.keyWindow : (UXWindow*)0;
        UXView* v = w != (UXWindow*)0 ? (UXView* ?)w.firstResponder : (UXView*)0;
        UXView* found = (UXView*)0;
        while (v != (UXView*)0)
            {
            if ((UXDocView* ?)v != (UXDocView*)0)
                {
                return v; // a document round the text block: it acts on all its blocks
                }
            if (found == (UXView*)0 && (UXTextView* ?)v != (UXTextView*)0)
                {
                found = v;
                }
            v = v.superview;
            }
        return found;
        }
    bool spellingOn(void)
        {
        UXView* v = self.current();
        UXDocView* d = (UXDocView* ?)v;
        if (d != (UXDocView*)0)
            {
            return d.isSpellChecking();
            }
        UXTextView* t = (UXTextView* ?)v;
        return t != (UXTextView*)0 && t.isSpellChecking();
        }
    bool grammarOn(void)
        {
        UXView* v = self.current();
        UXDocView* d = (UXDocView* ?)v;
        if (d != (UXDocView*)0)
            {
            return d.isGrammarChecking();
            }
        UXTextView* t = (UXTextView* ?)v;
        return t != (UXTextView*)0 && t.isGrammarChecking();
        }
    // The two toggles' check marks as the view in use has them; unchecked and dimmed where checking
    // cannot be switched on (isAvailable false), so no mark claims a check that is not happening.
    void refreshChecks(void)
        {
        bool can = UXSpelling.isAvailable();
        self.check(typingItem, can && self.spellingOn());
        self.check(grammarItem, can && self.grammarOn());
        self.enable(typingItem, can);
        self.enable(grammarItem, can);
        }
    void enable(UXMenuItem* it, bool on)
        {
        UXApplication* app = gApp;
        if (app != (UXApplication*)0 && app.menuBar != (UXMenuBar*)0)
            {
            app.menuBar.setItemEnabled(it, on);
            }
        else
            {
            it.enabled = on;
            }
        }
    void check(UXMenuItem* it, bool on)
        {
        UXApplication* app = gApp;
        if (app != (UXApplication*)0 && app.menuBar != (UXMenuBar*)0)
            {
            app.menuBar.setItemChecked(it, on);
            }
        else
            {
            it.checked = on;
            }
        }

    void menuTyping(UXMenuItem* mi)
        {
        if (!UXSpelling.isAvailable())
            {
            return;
            }
        bool on = !self.spellingOn();
        UXView* v = self.current();
        UXDocView* d = (UXDocView* ?)v;
        UXTextView* t = (UXTextView* ?)v;
        if (d != (UXDocView*)0)
            {
            d.setSpellChecking(on);
            }
        else if (t != (UXTextView*)0)
            {
            t.setSpellChecking(on);
            }
        self.refreshChecks();
        }
    void menuGrammar(UXMenuItem* mi)
        {
        if (!UXSpelling.isAvailable())
            {
            return;
            }
        bool on = !self.grammarOn();
        UXView* v = self.current();
        UXDocView* d = (UXDocView* ?)v;
        UXTextView* t = (UXTextView* ?)v;
        if (d != (UXDocView*)0)
            {
            d.setGrammarChecking(on);
            }
        else if (t != (UXTextView*)0)
            {
            t.setGrammarChecking(on);
            }
        self.refreshChecks();
        }
    void menuCheckNow(UXMenuItem* mi)
        {
        if (!UXSpelling.isAvailable())
            {
            return;
            }
        UXView* v = self.current();
        UXDocView* d = (UXDocView* ?)v;
        UXTextView* t = (UXTextView* ?)v;
        if (d != (UXDocView*)0)
            {
            d.checkSpellingNow();
            }
        else if (t != (UXTextView*)0)
            {
            t.checkSpellingNow();
            }
        }
    // The platform's panel where it has one; else the next misspelling selected.
    void menuPanel(UXMenuItem* mi)
        {
        if (!UXSpelling.isAvailable())
            {
            return;
            }
        UXView* v = self.current();
        UXDocView* d = (UXDocView* ?)v;
        UXTextView* t = (UXTextView* ?)v;
        if (d != (UXDocView*)0)
            {
            if (!d.showSpellingPanel())
                {
                d.selectNextMisspelling();
                }
            }
        else if (t != (UXTextView*)0)
            {
            if (!t.showSpellingPanel())
                {
                t.selectNextMisspelling();
                }
            }
        }
    }
