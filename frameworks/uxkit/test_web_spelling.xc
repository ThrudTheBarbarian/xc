// test_web_spelling.xc — the web on-device spell checker (#1523) in a real browser's worker run
// loop.  The page serves a small word list; the app waits for it, checks a sentence in the worker,
// ignores a word, and the page checks the misspelled range is highlighted and that the browser's
// own checker stayed off.  Then the page right-clicks the misspelled words in the editor (context
// menu): a suggestion replaces the word, Ignore Spelling and Learn Spelling stop marking a word.
// The page reloads with the same profile and the app checks the ignored and learned words were
// kept (UX_SPELL_AGAIN=1, read from the page's environment).
#import <Stdio.xc>
#import "PlatformCore.xc"
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXSpelling.xc"
#import "UXMenu.xc"
#import "UXGeometry.xc"

UXApplication* gTheApp;
UXTextView* gTv;
i32 gStep;
i32 gFails;
bool gAgain;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool contains(Array<String>* a, u8* w)
    {
    for (u32 i = (u32)0; i < a.count(); i = (u32)1)
        {
        if (((String*)a.get(i)).equals(String.withCString(w)))
            {
            return true;
            }
        }
    return false;
    }
bool isText(u8* want)
    {
    return gTv.text().equals(String.withCString(want));
    }
void finish(void)
    {
    Stdio.printf(gFails == (i32)0 ? "PASS: on-device spelling on the web\n" : "FAIL: %d check(s)\n", (i32)gFails);
    gTheApp.stop();
    }
void tick(void)
    {
    if (!UXSpelling.webDictionaryReady())
        {
        return;
        }
    if (gAgain)
        {
        // Reloaded with the same profile: the ignored and learned words came back from the page's
        // IndexedDB store.  "brwon" and "fxo" are still misspelled.
        gStep = (i32)1;
        ck(UXSpelling.isAvailable(), "dictionary loaded: the on-device checker is available");
        gTv.setText((u8*)"teh quikc brwon fxo dgo jmups brown");
        i32 n = gTv.checkSpellingNow();
        ck(n == (i32)2, "after a reload the ignored and learned words are still not marked");
        finish();
        return;
        }
    if (gStep == (i32)0)
        {
        gStep = (i32)1;
        ck(UXSpelling.isAvailable(), "dictionary loaded: the on-device checker is available");
        ck(UXStr.len(UXSpelling.unavailableReason()) == (u32)0, "...with no reason to show");
        UXMenu* m = new UXMenu();
        UXSpelling* sc = UXSpelling.addSpellingItems(m, (UXView*)gTv);
        ck(sc.typingItem.enabled && sc.grammarItem.enabled, "the Spelling menu items are enabled");
        ck(gTv.isSpellChecking() && gTv.spellingFlags() == (i32)UX_SPELL_TYPING,
           "the text view asks for spelling (and never the browser's checker)");
        gTv.setText((u8*)"teh quikc brown fox");
        i32 n = gTv.checkSpellingNow();
        ck(n == (i32)2, "check now marks two misspellings");
        ck(gTv.selectNextMisspelling(), "select the next misspelling");
        Range* r = gTv.selectedRange();
        ck(r.loc == (i32)0 && r.len == (i32)3, "...the first word (teh)");
        Array<String>* sug = UXSpelling.suggestions((u8*)"teh", (i32)5);
        ck(contains(sug, (u8*)"the"), "a suggestion for teh is the");
        UXSpelling.ignoreWord((u8*)"teh");
        i32 n2 = gTv.checkSpellingNow();
        ck(n2 == (i32)1, "an ignored word is no longer marked");
        UXSpelling.learnWord((u8*)"quikc");
        ck(gTv.checkSpellingNow() == (i32)0, "a learned word is no longer marked");
        ck(UXSpelling.webDictionaryReady(), "the dictionary stays loaded");
        // The page's spelling context menu: one misspelled word is marked for the page to
        // right-click; it picks the suggestion, Ignore Spelling, then Learn Spelling.
        gTv.setText((u8*)"teh quikc brown fxo");
        ck(gTv.checkSpellingNow() == (i32)1, "one misspelling marked for the context menu");
        gStep = (i32)2;
        return;
        }
    if (gStep == (i32)2)
        {
        // the page picked the suggestion "fox"
        if (!isText((u8*)"teh quikc brown fox"))
            {
            return;
            }
        ck(true, "the context menu's suggestion replaced the word");
        ck(gTv.checkSpellingNow() == (i32)0, "...and its mark is gone");
        gTv.setText((u8*)"dgo jumps over the lazy dog");
        ck(gTv.checkSpellingNow() == (i32)1, "one misspelling for Ignore Spelling");
        gStep = (i32)3;
        return;
        }
    if (gStep == (i32)3)
        {
        // the page picked Ignore Spelling
        if (gTv.checkSpellingNow() != (i32)0)
            {
            return;
            }
        ck(isText((u8*)"dgo jumps over the lazy dog"), "Ignore Spelling leaves the text alone");
        ck(true, "...and stops marking the word");
        gTv.setText((u8*)"jmups over the lazy dog");
        ck(gTv.checkSpellingNow() == (i32)1, "one misspelling for Learn Spelling");
        gStep = (i32)4;
        return;
        }
    if (gStep == (i32)4)
        {
        // the page picked Learn Spelling
        if (gTv.checkSpellingNow() != (i32)0)
            {
            return;
            }
        ck(isText((u8*)"jmups over the lazy dog"), "Learn Spelling leaves the text alone");
        ck(true, "...and stops marking the word");
        gStep = (i32)5;
        finish();
        return;
        }
    }
class Starter : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* a)
        {
        return (i32)0;
        }
    }
void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    gTheApp = app;
    UXWindow* win = new UXWindow();
    win.open((u8*)"Spelling", UXGeom.make((i32)0, (i32)0, (i32)320, (i32)180), new UXView());
    app.addWindow(win);
    gTv = new UXTextView();
    win.contentView.addSubview(gTv, UXGeom.make((i32)10, (i32)10, (i32)300, (i32)120));
    win.tree.finalise();
    win.displayAll();
    String* again = Platform.env(String.withCString((u8*)"UX_SPELL_AGAIN"));
    gAgain = again.byteLength() > (u32)0 && again.cString()[0] == (u8)'1';
    UXSpelling.setWebDictionary((u8*)"en", (u8*)"dict.txt", (u8*)"1");
    ck(!UXSpelling.isAvailable(), "before the dictionary loads the checker is not available");
    app.everyTurn(&tick, (i32)30);
    app.setDelegate(new Starter());
    app.run();
    if (gStep == (i32)0)
        {
        Stdio.printf("FAIL: the dictionary never became ready\n");
        }
    }
