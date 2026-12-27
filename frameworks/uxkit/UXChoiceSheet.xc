// UXChoiceSheet.xc — a few choices offered at a control: the phone's own sheet from below (an action
// sheet on iOS, a list at the foot of the screen on Android), a menu at the control on the desktops and
// the web, an alert on GEM.
//
//     UXChoiceSheet* s = UXChoiceSheet.with((u8*)"Delete this message?", (u8*)"It is gone on every device.");
//     s.addChoice((u8*)"Delete", true);    // destructive: shown as such where the platform has a way
//     s.addChoice((u8*)"Archive", false);
//     s.showFrom(button, block void(i32 chosen) { ... });   // 0-based choice, -1 Cancel or dismissed
//
// Not modal: showFrom returns at once on the phones and the web, and the block runs later, on the UI
// thread, exactly once, whatever happens: from the press (a choice, Cancel, a tap outside, Escape or
// back), or from within dismiss(), a second showFrom or the anchor's window's close.  The sheet is closed
// before the block runs, so the block may show it again.  (A desktop's menu answers before showFrom
// returns.)  A press
// in the first third of a second after the sheet opens is not taken (a double tap that opened it must
// not choose); where the platform has closed its sheet on such a press, the sheet is shown again.
// Titles are shown as text: one line for a choice, at most two for the title and the text, cut with an
// ellipsis; nothing in them is markup or a shortcut mark.
#import "UXView.xc"
#import "UXWindow.xc"
#import "UXMenu.xc"
#import "UXAlert.xc"
#import "UXString.xc"
#import "UXViewDriver.xc"
#import "NotificationCenter.xc"
#import "MonotonicClock.xc"

#define UX_SHEET_GUARD_MS 330   // presses this soon after the sheet opens are not taken
#define UX_SHEET_LINE 64        // characters a line keeps before it is cut with "..."
#define UX_SHEET_TEXT 240       // the same for the text under the title: a warning keeps its words

// What a choice is: its title and whether it destroys something (UX_SHEET_DESTRUCTIVE in the flags the
// driver gets; UX_SHEET_SELECTED marks the one shown ticked).
#define UX_SHEET_DESTRUCTIVE 1
#define UX_SHEET_SELECTED 2

class UXChoiceSheet : Object
    {
    u8* title;
    u8* text;
    u8* cancelTitle;
    Array<String>* choices;
    Array<Number>* destructive;
    i32 selected;              // the choice shown ticked, -1 none
    block chosenBlock void(i32 chosen);
    bool hasBlock;
    bool open;
    bool nativeShown;          // a driver's own sheet is up (choiceSheetShow)
    bool menuClosed;           // a menu closed with this press (a menu goes with every press)
    i64 openedNs;              // when it opened, on the monotonic clock
    weak : UXView* anchor;
    bool observing;
    i32 guardMs;               // presses this soon after opening are not taken (UX_SHEET_GUARD_MS)
    Array<UXChoiceItem>* menuItems; // the menu's way back to its choices, held while it is shown

    void init(void)
        {
        title = (u8*)"";
        text = (u8*)"";
        cancelTitle = (u8*)"Cancel";
        choices = new Array();
        destructive = new Array();
        selected = (i32)-1;
        hasBlock = false;
        open = false;
        nativeShown = false;
        menuClosed = false;
        openedNs = (i64)0;
        observing = false;
        guardMs = (i32)UX_SHEET_GUARD_MS;
        }

    static UXChoiceSheet* with(u8* title, u8* text)
        {
        UXChoiceSheet* s = new UXChoiceSheet();
        s.title = UXChoiceSheet.cut(title, (i32)2);
        s.text = UXChoiceSheet.cutAt(text, (i32)2, (i32)UX_SHEET_TEXT);
        return s;
        }
    void addChoice(u8* t, bool isDestructive)
        {
        choices.add(String.withCString(UXChoiceSheet.cut(t, (i32)1)));
        destructive.add(Number.withI32(isDestructive ? (i32)1 : (i32)0));
        }
    void setCancel(u8* t)
        {
        cancelTitle = UXChoiceSheet.cut(t != (u8*)0 && t[0] != (u8)0 ? t : (u8*)"Cancel", (i32)1);
        }
    // One choice shown ticked (choices among settings); -1 none.
    void setSelected(i32 i)
        {
        selected = i;
        }
    // How long after opening a press is not taken, in ms (a third of a second; 0 for a test that answers a
    // menu the moment it opens).
    void setPressGuard(i32 ms)
        {
        guardMs = ms > (i32)0 ? ms : (i32)0;
        }
    i32 choiceCount(void)
        {
        return (i32)choices.count();
        }
    // A choice's title as shown (cut, one line).
    u8* choiceTitle(i32 i)
        {
        if (i < (i32)0 || i >= (i32)choices.count())
            {
            return (u8*)0;
            }
        return ((String*)choices.get((u32)i)).cString();
        }
    bool isDestructive(i32 i)
        {
        return i >= (i32)0 && i < (i32)destructive.count() && ((Number*)destructive.get((u32)i)).asI32() != (i32)0;
        }
    bool isOpen(void)
        {
        return open;
        }

    // Show it at `anchor` (a control the sheet belongs to: its popover on an iPad, its menu's place on the
    // desktops).  A sheet already open is answered -1 first.
    void showFrom(UXView* a, block b void(i32 chosen))
        {
        if (open)
            {
            self.finish((i32)-1);
            }
        // another sheet is up: the platform shows one, so that one is taken back and answered first
        UXChoiceSheet* other = gUXChoiceShown;
        if (other != (UXChoiceSheet*)0 && other != self)
            {
            other.dismiss();
            }
        anchor = a;
        chosenBlock = b;
        hasBlock = true;
        open = true;
        openedNs = MonotonicClock.monotonicNanos();
        if (!observing)
            {
            observing = true;
            NotificationCenter.shared().addObserver((Object*)self, &self.windowClosing,
                                                    String.withCString(UXWindowWillCloseNotification), (Object*)0);
            }
        self.present();
        }

    // The program takes the question back: answered -1, the sheet closed.
    void dismiss(void)
        {
        if (open)
            {
            self.finish((i32)-1);
            }
        }

    // A choice pressed as a person would press it, for a program without a screen and for tests: the same
    // path a press on the platform's sheet takes (the first third of a second is not taken).  -1 = Cancel.
    void pressChoice(i32 i)
        {
        self.pressed(i, true);
        }

    // A press, from the platform's sheet (uxChoiceSheetPressed), a menu, an alert or pressChoice.
    void pressed(i32 i, bool byPerson)
        {
        if (!open)
            {
            return; // answered already: once only
            }
        if (i < (i32)-1 || i >= (i32)choices.count())
            {
            i = (i32)-1;
            }
        i64 sinceMs = (MonotonicClock.monotonicNanos() - openedNs) / (i64)1000000;
        if (byPerson && sinceMs < (i64)guardMs)
            {
            // too soon to be meant: the sheet stays (shown again where the platform closed its own)
            if ((nativeShown && !self.nativeStillUp()) || menuClosed)
                {
                menuClosed = false;
                self.present();
                }
            return;
            }
        self.finish(i);
        }

    // ---- inside ---------------------------------------------------------------------------------------
    void windowClosing(Notification* note)
        {
        UXWindow* w = (UXWindow* ?)note.object;
        if (open && w != (UXWindow*)0 && anchor != (UXView*)0 && anchor.owner != (UXViewTree*)0 && w.tree == anchor.owner)
            {
            self.finish((i32)-1);
            }
        }
    void finish(i32 i)
        {
        open = false;
        self.closeNative();
        if (observing)
            {
            observing = false;
            NotificationCenter.shared().removeObserver((Object*)self, String.withCString(UXWindowWillCloseNotification), (Object*)0);
            }
        if (!hasBlock)
            {
            return;
            }
        hasBlock = false;
        block b void(i32 chosen) = chosenBlock;
        b(i); // the sheet is closed and forgotten first: the block may show it again
        }
    void closeNative(void)
        {
        if (gUXChoiceShown == self)
            {
            gUXChoiceShown = (UXChoiceSheet*)0;
            }
        if (nativeShown)
            {
            nativeShown = false;
            callback d void(void) = &gDriver.choiceSheetDismiss;
            if (d)
                {
                d();
                }
            }
        }
    bool nativeStillUp(void)
        {
        callback f i32(void) = &gDriver.choiceSheetIsUp;
        return f ? f() != (i32)0 : false;
        }

    // The window and rectangle of the anchor, in window coordinates.
    i32 anchorWindow(void)
        {
        return anchor != (UXView*)0 && anchor.owner != (UXViewTree*)0 ? anchor.owner.winHandle : (i32)0;
        }
    void present(void)
        {
        if (gDriver == (UXViewDriver*)0)
            {
            return; // no screen: it waits for pressChoice or dismiss
            }
        i32 win = self.anchorWindow();
        UXRect r = anchor != (UXView*)0 ? anchor.absoluteFrame() : UXGeom.zero();
        i32 n = (i32)choices.count();
        pointer tbuf = malloc(((u32)n + (u32)1) * (u32)sizeof(pointer));
        u8** titles = (u8**)tbuf;
        i32* flags = new i32[(u32)n + (u32)1];
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            titles[i] = self.choiceTitle(i);
            flags[i] = (self.isDestructive(i) ? (i32)UX_SHEET_DESTRUCTIVE : (i32)0) | (i == selected ? (i32)UX_SHEET_SELECTED : (i32)0);
            }
        // the platform's own sheet (the phones)
        callback show i32(i32 handle, i32 x, i32 y, i32 w, i32 h, u8 * t, u8 * x2, pointer ts, pointer fs, i32 cnt, u8 * cancel) =
            &gDriver.choiceSheetShow;
        if (show)
            {
            gUXChoiceShown = self;
            nativeShown = true;
            if (show(win, (i32)r.x, (i32)r.y, (i32)r.w, (i32)r.h, title, text, tbuf, (pointer)flags, n, cancelTitle) != (i32)0)
                {
                free(tbuf);
                return;
                }
            nativeShown = false;
            gUXChoiceShown = (UXChoiceSheet*)0;
            }
        free(tbuf);
        // a menu at the anchor (the desktops, the web)
        callback pop i32(i32 handle, pointer ts, pointer fs, i32 cnt, i32 x, i32 y) = &gDriver.menuPopUp;
        callback later void(i32 handle, pointer ts, pointer fs, i32 cnt, i32 x, i32 y) = &gDriver.menuPopUpAsync;
        if (win != (i32)0 && (pop || later))
            {
            self.presentMenu(win, r);
            return;
            }
        // an alert (GEM): the choices as its buttons, Cancel last
        self.presentAlert();
        }
    void presentMenu(i32 win, UXRect r)
        {
        UXMenu* m = new UXMenu();
        Array<UXChoiceItem>* items = new Array();
        i32 header = (i32)0;
        if (title[0] != (u8)0)
            {
            m.addItem(title, (callback void(UXMenuItem * sender))0).enabled = false;
            header = header + (i32)1;
            }
        if (text[0] != (u8)0)
            {
            m.addItem(text, (callback void(UXMenuItem * sender))0).enabled = false;
            header = header + (i32)1;
            }
        if (header > (i32)0)
            {
            m.addSeparator();
            }
        for (i32 i = (i32)0; i < (i32)choices.count(); i = i + (i32)1)
            {
            UXChoiceItem* it = new UXChoiceItem();
            it.sheet = self;
            it.index = i;
            UXMenuItem* mi = m.addItem(self.choiceTitle(i), &it.fire);
            mi.checked = i == selected;
            items.add(it);
            }
        menuItems = items;
        m.dismissed = &self.menuDismissed;
        gUXChoiceShown = self;
        bool picked = m.popUp(win, (i32)r.x, (i32)r.y + (i32)r.h);
        callback pop i32(i32 handle, pointer ts, pointer fs, i32 cnt, i32 x, i32 y) = &gDriver.menuPopUp;
        if (pop && !picked && open)
            {
            self.menuAnswered((i32)-1); // closed with nothing picked (Escape, a click outside)
            }
        }
    void menuDismissed(UXMenu* m)
        {
        self.menuAnswered((i32)-1);
        }
    // The menu is gone with this press: one that isn't taken (too soon) has to show it again.
    void menuAnswered(i32 i)
        {
        menuClosed = true;
        self.pressed(i, true);
        menuClosed = false;
        }
    void presentAlert(void)
        {
        UXAlert* a = new UXAlert();
        a.icon = (i32)0;
        if (title[0] != (u8)0)
            {
            a.addLine(UXChoiceSheet.forAlert(title));
            }
        if (text[0] != (u8)0)
            {
            a.addLine(UXChoiceSheet.forAlert(text));
            }
        i32 n = (i32)choices.count();
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            a.addButton(UXChoiceSheet.forAlert(self.choiceTitle(i)));
            }
        a.addButton(UXChoiceSheet.forAlert(cancelTitle));
        a.defaultButton = n + (i32)1;
        i32 b = a.runModal();
        while (open)
            {
            self.pressed(b >= (i32)1 && b <= n ? b - (i32)1 : (i32)-1, true);
            if (open)
                {
                b = a.runModal(); // too soon: asked again
                }
            }
        }

    // A title kept to `lines` lines of at most UX_SHEET_LINE characters (cut with "..."), control
    // characters dropped, a choice's newlines made spaces.  A new string.
    static u8* cut(u8* s, i32 lines)
        {
        return UXChoiceSheet.cutAt(s, lines, (i32)UX_SHEET_LINE);
        }
    static u8* cutAt(u8* s, i32 lines, i32 most)
        {
        Data* out = Data.withCapacity((u32)most * (u32)2 + (u32)8);
        if (s == (u8*)0)
            {
            out.appendByte((u8)0);
            return UXStr.cstr(out);
            }
        i32 line = (i32)1;
        i32 col = (i32)0;
        bool cutHere = false;
        i32 i = (i32)0;
        while (s[i] != (u8)0)
            {
            u8 c = s[i];
            if (c == (u8)10 || c == (u8)13)
                {
                if (lines == (i32)1)
                    {
                    c = (u8)32;
                    }
                else
                    {
                    line = line + (i32)1;
                    if (line > lines)
                        {
                        cutHere = true;
                        break;
                        }
                    col = (i32)0;
                    out.appendByte((u8)10);
                    i = i + (i32)1;
                    continue;
                    }
                }
            if (c < (u8)32)
                {
                i = i + (i32)1;
                continue;
                }
            if ((c & (u8)$C0) != (u8)$80)
                {
                if (col == most)
                    {
                    cutHere = true;
                    break;
                    }
                col = col + (i32)1;
                }
            out.appendByte(c);
            i = i + (i32)1;
            }
        if (cutHere)
            {
            out.appendByte((u8)$E2); // U+2026, the ellipsis, in UTF-8
            out.appendByte((u8)$80);
            out.appendByte((u8)$A6);
            }
        out.appendByte((u8)0);
        return UXStr.cstr(out);
        }
    // GEM's alert string reserves '|', '[' and ']'.
    static u8* forAlert(u8* s)
        {
        u8* o = UXStr.dup(s);
        for (i32 i = (i32)0; o[i] != (u8)0; i = i + (i32)1)
            {
            if (o[i] == (u8)'|')
                {
                o[i] = (u8)'/';
                }
            else if (o[i] == (u8)'[')
                {
                o[i] = (u8)'(';
                }
            else if (o[i] == (u8)']')
                {
                o[i] = (u8)')';
                }
            else if (o[i] == (u8)10)
                {
                o[i] = (u8)32;
                }
            }
        return o;
        }
    }

// A menu item's way back to its sheet (the desktops' menu): which choice it is.
class UXChoiceItem : Object
    {
    weak : UXChoiceSheet* sheet;
    i32 index;
    void fire(UXMenuItem* sender)
        {
        if (sheet != (UXChoiceSheet*)0)
            {
            sheet.menuAnswered(index);
            }
        }
    }

// The sheet the platform is showing now, and the drivers' way back to it (uxChoiceSheetPressed).
UXChoiceSheet* gUXChoiceShown;

// A driver's sheet was answered by the person: the choice's index, or -1 (Cancel, a tap outside, back).
void uxChoiceSheetPressed(i32 chosen)
    {
    UXChoiceSheet* s = gUXChoiceShown;
    if (s != (UXChoiceSheet*)0)
        {
        s.pressed(chosen, true);
        }
    }
