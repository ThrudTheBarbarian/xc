// test_web_spelling.xc — the web on-device spell checker (#1523) in a real browser's worker run loop.
// The page serves a small word list; the app waits for it, checks a sentence in the worker, ignores a
// word, and the page checks the misspelled range is highlighted and that the browser's own checker
// stayed off.
#import <Stdio.xc>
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
void tick(void)
    {
    if (gStep != (i32)0 || !UXSpelling.webDictionaryReady())
        {
        return;
        }
    gStep = (i32)1;
    ck(UXSpelling.isAvailable(), "dictionary loaded: the on-device checker is available");
    ck(UXStr.len(UXSpelling.unavailableReason()) == (u16)0, "...with no reason to show");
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
    ck(UXSpelling.webDictionaryReady(), "the dictionary stays loaded");
    Stdio.printf(gFails == (i32)0 ? "PASS: on-device spelling on the web\n" : "FAIL: %d check(s)\n", (i16)gFails);
    gTheApp.stop();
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
    win.open((u8*)"Spelling", UXGeom.make((i16)0, (i16)0, (i16)320, (i16)180), new UXView());
    app.addWindow(win);
    gTv = new UXTextView();
    win.contentView.addSubview(gTv, UXGeom.make((i16)10, (i16)10, (i16)300, (i16)120));
    win.tree.finalise();
    win.displayAll();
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
