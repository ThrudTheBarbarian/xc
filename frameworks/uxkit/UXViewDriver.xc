// UXViewDriver.xc — the seam between the neutral toolkit and a native backend.
//
// doc/XTG-MULTIPLATFORM.md §6/§7: the generic layer owns lifetime (strong refs); a
// stateless, per-platform driver owns the native ops, structure, and the reverse map.
// UXWindow/UXView talk to the driver instead of calling wind_*/objc_* directly, so a
// second backend (Win32/AppKit/GTK) is a second implementation of THIS interface — the
// neutral layer above it does not change.
//
// It is "stateless" in the per-view sense: the native handle IS the per-object state, so
// the driver takes a handle and acts on it rather than holding view state.  The one piece
// of bookkeeping it does own is the §10 native-object counter (live natives of this
// backend), which the per-backend memory gate reads back.
//
// The neutral KIND of a view, independent of any backend.  structAppend takes one of these
// and the driver realizes it natively — GEM maps them to G_BOX/G_USERDEF/G_BUTTON/G_FTEXT/
// G_STRING; a Win32 driver would make a child window of the matching class.
//   Box    — a container the backend paints (a window/table background)
//   View   — a custom-drawn view: the app's drawRect paints it
//   Button — a native push button (label + click)
//   Field  — a native editable text field
//   Label  — native static text (a table cell)
#import "UXGraphics.xc" // beginViewDraw hands back the neutral drawing context
#import "UXEvent.xc"    // nextEvent fills a neutral UXEvent

//   Table  — a native list/table (AppKit: NSTableView); GEM/Win32 render it as a box + row subtree
//   Checkbox / Radio — a native toggle (Win32: BUTTON with BS_CHECKBOX/BS_RADIOBUTTON); GEM/AppKit
//     have no native art for these, so they fall through to the app-drawn (UXKindView) seam.
enum UXKind = {UXKindBox = 0, UXKindView = 1, UXKindButton = 2, UXKindField = 3, UXKindLabel = 4, UXKindTable = 5, UXKindCheckbox = 6, UXKindRadio = 7, UXKindScroll = 8,
    // native controls with a per-backend realization (self-drawn drawRect is the GEM/fallback):
    UXKindSlider = 9, UXKindPopup = 10, UXKindStepper = 11, UXKindProgress = 12, UXKindSegmented = 13,
    UXKindToolbar = 14, // realized as a native NSToolbar (window chrome), not a subview
    // An INPUT SHIELD: a bare native surface that covers a region and hands every press
    // to the toolkit instead of to the native controls beneath it.
    //
    // Needed because on most backends a UXView is DRAWN, not realized -- there is one
    // native view per window and the controls are flat children of it -- so a plain view
    // placed "on top" in the toolkit's own tree cannot intercept anything: the platform
    // routes a click to the NSButton/HWND/GtkWidget under the pointer and the toolkit
    // never hears about it.  A design surface (an interface builder's canvas) needs the
    // opposite: real widgets, drawn by the real backend, that a click SELECTS rather than
    // operates.  The shield is the one place that inversion lives.
    UXKindShield = 15,
    // A view rendered by GL rather than by drawRect.  It is a kind, and not a flag on
    // UXKindView, because the DRAWER decides what to call: the neutral ux_userdraw enters
    // app code only for a node whose backing view draws itself, so a GL node is skipped by
    // construction on every backend rather than by a test each driver has to remember.
    //
    // It is also the node the backend realizes its surface on, which is why it exists at
    // all: the surface belongs to the window (an NSOpenGLView is a subview of the content
    // view, a GtkGLArea a child of the box), and realizeTree is where the driver already
    // reconciles native objects with the tree.  The CONTEXT is made on request, bound to
    // the view; the SURFACE is made here.
    UXKindGLView = 16,
    // A view that PAINTS IN ITS OWN SURFACE: its subtree is drawn as a layer of its own, which
    // starts empty (so a clearRect in it erases only its own ink) and lands OVER a GL map.
    // AppKit paints the GL frame into the window's one 2-D pass, so this is a transparency layer
    // in that pass, drawn in tree order.  A backend with no such layer DECLINES and draws the view
    // inline exactly like a UXKindView, so one tree is correct on every backend.
    UXKindSurface = 17,
    // An editable rich-text view (UXTextView) the backend makes natively: NSTextView, GtkTextView,
    // RichEdit, UITextView, an EditText, a contenteditable.  Only a backend with the textView*
    // methods below sees this kind; on the rest a UXTextView is a UXKindView and draws itself.
    UXKindTextView = 18,
    // A sandboxed HTML view (UXHTMLView) the backend makes natively: WKWebView, WebView2, an
    // Android WebView, WebKitGTK, a sandboxed iframe.  No script runs, nothing is fetched from the
    // network, nothing navigates: the content and every resource it names (cid:) come from the app,
    // and a link the user activates is handed to the app.  Only a backend with htmlViewLoad below
    // sees this kind; on the rest a UXHTMLView is a UXKindView and draws the text alone.
    UXKindHTMLView = 19};

// Autoresize mask (springs & struts): how a view follows its window on resize.  A backend that
// resizes natively (AppKit) applies it so the control tracks the frame LIVE during a drag, with no
// toolkit code in the resize loop; GEM/Win32 ignore it.  Default 0 = pinned top-left, fixed size.
// Combine the edges a view stays glued to with the dimensions it may stretch.
// Spelling in a native text view (textViewSetSpelling, textViewSpellCommand).
// The system clipboard's kinds (clipboardKinds, clipboardRead, clipboardWriteAdd), as bits.
#define UX_CLIP_TEXT 1  // plain text, UTF-8
#define UX_CLIP_HTML 2  // HTML, UTF-8
#define UX_CLIP_PNG 4   // a picture, as PNG
#define UX_SPELL_TYPING 1     // misspelled words marked as the user types
#define UX_SPELL_GRAMMAR 2    // ...and grammar, where the platform checks it
#define UX_SPELL_CHECK_NOW 1  // command: mark every misspelling now
#define UX_SPELL_PANEL 2      // command: the platform's spelling panel
#define UX_SPELL_NEXT 3       // command: select the next misspelling
#define UX_ANCHOR_LEFT 1
#define UX_ANCHOR_RIGHT 2
#define UX_ANCHOR_TOP 4
#define UX_ANCHOR_BOTTOM 8
#define UX_FLEX_WIDTH 16
#define UX_FLEX_HEIGHT 32

// A menu, described neutrally: a title, its item strings (each marker-encoded — "-" a
// separator, \x01/\x02 a check/disable prefix, \x03 a submenu's item (its own encoding follows)
// opening the entries up to the matching "\x04"), and how many.  A submenu's entries are in line,
// so an item's ordinal is its place in this flat list; only a backend that answers menuSubmenus
// gets the \x03/\x04 markers.  menuBuild takes an array of
// these.  Layout matches GEM's menu_def (const char*, const char**, int) so the GEM driver
// reads the same bytes; a Win32/AppKit driver walks the same array to build its native menu.
// A menu item's shortcut, as UXMenuItem.encoded writes it after the title: a tab, then the shortcut as
// the Mac names it -- markers, then the key as one byte ("Undo\tZ", "Redo\t+Z", "Raw Source\t~U").  The
// markers: "!" no command key (Command is implied otherwise), "^" Control, "~" Option, "+" Shift.  An
// item can also give the shortcut it has off Apple's platforms: a \x1F, then "^" Control, "~" Alt and
// "+" Shift as there, then the key, or nothing after the \x1F for none there.  The key is always the
// byte before the end (or before the \x1F), so any key, a marker's own character included, can be one.
// A letter is upper case; the keys without a character are the UX_MK_* bytes below.  Each driver
// reads it with keyFor and modsFor, which give the key and the modifier keys (UX_MOD_*, as an event
// carries them) for its platform, shows it its own way, and strips it from the title (title).
#define UX_MK_BACKSPACE $08
#define UX_MK_TAB $09
#define UX_MK_RETURN $0D
#define UX_MK_ESCAPE $1B
#define UX_MK_SPACE $20
#define UX_MK_DELETE $7F // forward delete
#define UX_MK_UP $80
#define UX_MK_DOWN $81
#define UX_MK_LEFT $82
#define UX_MK_RIGHT $83
#define UX_MK_HOME $84
#define UX_MK_END $85
#define UX_MK_PAGEUP $86
#define UX_MK_PAGEDOWN $87
#define UX_MK_F1 $90 // F1-F12 are $90-$9B
#define UX_MK_OTHER $1F // starts the shortcut off Apple's platforms
class UXMenuKey
    {
    // where the shortcut starts (the tab), or -1
    static i32 tabAt(u8* s)
        {
        for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
            {
            if (s[i] == (u8)9)
                {
                return i;
                }
            }
        return (i32)-1;
        }
    // where the Mac shortcut ends: the \x1F, or the end
    static i32 macEnd(u8* s, i32 t)
        {
        i32 i = t + (i32)1;
        while (s[i] != (u8)0 && s[i] != (u8)UX_MK_OTHER)
            {
            i = i + (i32)1;
            }
        return i;
        }
    static i32 strEnd(u8* s, i32 from)
        {
        i32 i = from;
        while (s[i] != (u8)0)
            {
            i = i + (i32)1;
            }
        return i;
        }
    // the modifiers the markers in s[from, to - 1) name (the last byte is the key); mac: Command
    // implied unless "!"
    static i32 markers(u8* s, i32 from, i32 to, bool mac)
        {
        i32 m = mac ? (i32)UX_MOD_CMD : (i32)0;
        for (i32 i = from; i < to - (i32)1; i = i + (i32)1)
            {
            if (s[i] == (u8)'!')
                {
                m = m & ~(i32)UX_MOD_CMD;
                }
            else if (s[i] == (u8)'^')
                {
                m = m | (i32)UX_MOD_CTRL;
                }
            else if (s[i] == (u8)'~')
                {
                m = m | (i32)UX_MOD_ALT;
                }
            else if (s[i] == (u8)'+')
                {
                m = m | (i32)UX_MOD_SHIFT;
                }
            }
        return m;
        }
    // The key a shortcut has on a platform: `apple` (Command is the command key) or elsewhere (Control
    // is).  From the Mac shortcut (macKey, macMods: UX_MOD_COMMAND, _CONTROL, _OPTION, _SHIFT) unless
    // the item gave its own for elsewhere (other, otherKey, otherMods; otherKey 0: none there).
    // Elsewhere Command is Control, Option is Alt and Shift is Shift; the Mac's Control, which has no
    // key of its own there once Command has taken Control, becomes Shift if the shortcut has none, else
    // Alt if it has none, else the item has no shortcut there (Control+Alt is AltGr on many keyboards,
    // so it is never chosen for it).  0 when it has none on that platform.
    static u8 resolveKey(u8 macKey, i32 macMods, bool other, u8 otherKey, i32 otherMods, bool apple)
        {
        if (apple)
            {
            return macKey;
            }
        if (other)
            {
            return otherKey;
            }
        if ((macMods & (i32)UX_MOD_CTRL) != (i32)0 && (macMods & (i32)UX_MOD_CMD) != (i32)0 &&
            (macMods & (i32)UX_MOD_SHIFT) != (i32)0 && (macMods & (i32)UX_MOD_ALT) != (i32)0)
            {
            return (u8)0;
            }
        return macKey;
        }
    // ...and the modifier keys, as an event carries them (UX_MOD_SHIFT, _CTRL, _ALT, _CMD).
    static i32 resolveMods(u8 macKey, i32 macMods, bool other, u8 otherKey, i32 otherMods, bool apple)
        {
        bool shift = (macMods & (i32)UX_MOD_SHIFT) != (i32)0;
        bool alt = (macMods & (i32)UX_MOD_ALT) != (i32)0;
        bool ctrl = (macMods & (i32)UX_MOD_CTRL) != (i32)0;
        bool cmd = (macMods & (i32)UX_MOD_CMD) != (i32)0;
        if (apple)
            {
            return (shift ? (i32)UX_MOD_SHIFT : (i32)0) | (alt ? (i32)UX_MOD_ALT : (i32)0) | (ctrl ? (i32)UX_MOD_CTRL : (i32)0) |
                   (cmd ? (i32)UX_MOD_CMD : (i32)0);
            }
        if (other)
            {
            bool oc = (otherMods & ((i32)UX_MOD_CTRL | (i32)UX_MOD_CMD)) != (i32)0;
            return ((otherMods & (i32)UX_MOD_SHIFT) != (i32)0 ? (i32)UX_MOD_SHIFT : (i32)0) |
                   ((otherMods & (i32)UX_MOD_ALT) != (i32)0 ? (i32)UX_MOD_ALT : (i32)0) | (oc ? (i32)UX_MOD_CTRL : (i32)0);
            }
        bool outCtrl = cmd;
        if (ctrl)
            {
            if (!cmd)
                {
                outCtrl = true; // Control alone: there it is Control
                }
            else if (!shift)
                {
                shift = true;
                }
            else if (!alt)
                {
                alt = true;
                }
            }
        return (shift ? (i32)UX_MOD_SHIFT : (i32)0) | (alt ? (i32)UX_MOD_ALT : (i32)0) | (outCtrl ? (i32)UX_MOD_CTRL : (i32)0);
        }
    // An item's encoded text, read for a platform: its key (0 when none there) and modifiers.
    static u8 keyFor(u8* s, bool apple)
        {
        i32 t = UXMenuKey.tabAt(s);
        if (t < (i32)0)
            {
            return (u8)0;
            }
        i32 me = UXMenuKey.macEnd(s, t);
        u8 mk = me > t + (i32)1 ? s[me - (i32)1] : (u8)0;
        i32 mm = UXMenuKey.markers(s, t + (i32)1, me, true);
        bool other = s[me] == (u8)UX_MK_OTHER;
        i32 oe = other ? UXMenuKey.strEnd(s, me + (i32)1) : me;
        u8 ok = other && oe > me + (i32)1 ? s[oe - (i32)1] : (u8)0;
        i32 om = other ? UXMenuKey.markers(s, me + (i32)1, oe, false) : (i32)0;
        return UXMenuKey.resolveKey(mk, mm, other, ok, om, apple);
        }
    static i32 modsFor(u8* s, bool apple)
        {
        i32 t = UXMenuKey.tabAt(s);
        if (t < (i32)0)
            {
            return (i32)0;
            }
        i32 me = UXMenuKey.macEnd(s, t);
        u8 mk = me > t + (i32)1 ? s[me - (i32)1] : (u8)0;
        i32 mm = UXMenuKey.markers(s, t + (i32)1, me, true);
        bool other = s[me] == (u8)UX_MK_OTHER;
        i32 oe = other ? UXMenuKey.strEnd(s, me + (i32)1) : me;
        u8 ok = other && oe > me + (i32)1 ? s[oe - (i32)1] : (u8)0;
        i32 om = other ? UXMenuKey.markers(s, me + (i32)1, oe, false) : (i32)0;
        return UXMenuKey.resolveMods(mk, mm, other, ok, om, apple);
        }
    // The Mac shortcut's key and whether it has Shift (the reading before keyFor/modsFor).
    static u8 key(u8* s)
        {
        return UXMenuKey.keyFor(s, true);
        }
    static bool shift(u8* s)
        {
        return (UXMenuKey.modsFor(s, true) & (i32)UX_MOD_SHIFT) != (i32)0;
        }
    // The key byte for a key code: a character (a letter upper case) or a UX_KEY_* code.  0 for none.
    static u8 fromKeyCode(u16 k)
        {
        if (k == (u16)UX_KEY_BACKSPACE)
            {
            return (u8)UX_MK_BACKSPACE;
            }
        if (k == (u16)UX_KEY_DELETE)
            {
            return (u8)UX_MK_DELETE;
            }
        if (k == (u16)UX_KEY_ESCAPE)
            {
            return (u8)UX_MK_ESCAPE;
            }
        i32 sc = (i32)k >> (i32)8;
        if ((k & (u16)UX_KEY_ASCII) == (u16)0)
            {
            return UXMenuKey.fromScan(sc);
            }
        u8 c = (u8)(k & (u16)UX_KEY_ASCII);
        return c >= (u8)'a' && c <= (u8)'z' ? (u8)(c - (u8)32) : c;
        }
    // a key without a character, by its scan code
    static u8 fromScan(i32 sc)
        {
        if (sc == (i32)$48)
            {
            return (u8)UX_MK_UP;
            }
        if (sc == (i32)$50)
            {
            return (u8)UX_MK_DOWN;
            }
        if (sc == (i32)$4B)
            {
            return (u8)UX_MK_LEFT;
            }
        if (sc == (i32)$4D)
            {
            return (u8)UX_MK_RIGHT;
            }
        if (sc == (i32)$47)
            {
            return (u8)UX_MK_HOME;
            }
        if (sc == (i32)$4F)
            {
            return (u8)UX_MK_END;
            }
        if (sc == (i32)$49)
            {
            return (u8)UX_MK_PAGEUP;
            }
        if (sc == (i32)$51)
            {
            return (u8)UX_MK_PAGEDOWN;
            }
        if (sc >= (i32)$3B && sc <= (i32)$44)
            {
            return (u8)((i32)UX_MK_F1 + sc - (i32)$3B);
            }
        if (sc == (i32)$85 || sc == (i32)$86)
            {
            return (u8)((i32)UX_MK_F1 + (i32)10 + sc - (i32)$85);
            }
        return (u8)0;
        }
    // The key byte a key press is, for matching a shortcut: Control-letters arrive as control codes
    // (Control-Z is $1A) and Control-[ ] \ as $1B-$1D, told from Escape, Backspace, Tab and Return by
    // their scan codes.
    static u8 fromEvent(u16 k)
        {
        if (k == (u16)UX_KEY_ESCAPE || k == (u16)UX_KEY_BACKSPACE || k == (u16)UX_KEY_DELETE)
            {
            return UXMenuKey.fromKeyCode(k);
            }
        i32 lo = (i32)k & (i32)$FF;
        i32 sc = (i32)k >> (i32)8;
        if (lo == (i32)0)
            {
            return UXMenuKey.fromScan(sc);
            }
        if (lo == (i32)$0D && (sc == (i32)0 || sc == (i32)$1C))
            {
            return (u8)UX_MK_RETURN;
            }
        if (lo == (i32)$09 && (sc == (i32)0 || sc == (i32)$0F))
            {
            return (u8)UX_MK_TAB;
            }
        if (lo >= (i32)1 && lo <= (i32)26)
            {
            return (u8)(lo + (i32)64);
            }
        if (lo >= (i32)27 && lo <= (i32)29)
            {
            return lo == (i32)27 ? (u8)'[' : lo == (i32)28 ? (u8)'\\' : (u8)']';
            }
        if (lo >= (i32)'a' && lo <= (i32)'z')
            {
            return (u8)(lo - (i32)32);
            }
        return (u8)lo;
        }
    // the text without its shortcut: `s` itself when it has none, otherwise a copy
    static u8* title(u8* s)
        {
        i32 t = UXMenuKey.tabAt(s);
        if (t < (i32)0)
            {
            return s;
            }
        u8* b = new u8[(u32)t + (u32)1];
        for (i32 i = (i32)0; i < t; i = i + (i32)1)
            {
            b[i] = s[i];
            }
        b[t] = (u8)0;
        return b;
        }
    // A shortcut as the platform spells it for people (a tooltip's "Bold (⌘B)"): where `apple`, the
    // modifier glyphs in Apple's order (⌃ Control, ⌥ Option, ⇧ Shift, ⌘ Command) then the key; elsewhere
    // "Ctrl+", "Alt+" and "Shift+" then the key, as labelledMods writes a menu's.  `mods` are UX_MOD_*.
    static u8* shortcutText(u8 k, i32 mods, bool apple)
        {
        if (k == (u8)0)
            {
            return (u8*)0;
            }
        u8* name = UXMenuKey.keyName(k >= (u8)'a' && k <= (u8)'z' ? (u8)(k - (u8)32) : k); // a letter as on the key
        u8* b = new u8[(u32)64];
        i32 at = (i32)0;
        if (apple)
            {
            if ((mods & (i32)UX_MOD_CTRL) != (i32)0) { at = UXMenuKey.append(b, at, (u8*)"⌃"); }
            if ((mods & (i32)UX_MOD_ALT) != (i32)0) { at = UXMenuKey.append(b, at, (u8*)"⌥"); }
            if ((mods & (i32)UX_MOD_SHIFT) != (i32)0) { at = UXMenuKey.append(b, at, (u8*)"⇧"); }
            if ((mods & (i32)UX_MOD_CMD) != (i32)0) { at = UXMenuKey.append(b, at, (u8*)"⌘"); }
            }
        else
            {
            if ((mods & ((i32)UX_MOD_CTRL | (i32)UX_MOD_CMD)) != (i32)0) { at = UXMenuKey.append(b, at, (u8*)"Ctrl+"); }
            if ((mods & (i32)UX_MOD_ALT) != (i32)0) { at = UXMenuKey.append(b, at, (u8*)"Alt+"); }
            if ((mods & (i32)UX_MOD_SHIFT) != (i32)0) { at = UXMenuKey.append(b, at, (u8*)"Shift+"); }
            }
        at = UXMenuKey.append(b, at, name);
        b[at] = (u8)0;
        return b;
        }
    // A key's name off Apple's platforms ("Backspace", "F5", "[", "U").
    static u8* keyName(u8 k)
        {
        if (k == (u8)UX_MK_BACKSPACE)
            {
            return (u8*)"Backspace";
            }
        if (k == (u8)UX_MK_TAB)
            {
            return (u8*)"Tab";
            }
        if (k == (u8)UX_MK_RETURN)
            {
            return (u8*)"Enter";
            }
        if (k == (u8)UX_MK_ESCAPE)
            {
            return (u8*)"Esc";
            }
        if (k == (u8)UX_MK_SPACE)
            {
            return (u8*)"Space";
            }
        if (k == (u8)UX_MK_DELETE)
            {
            return (u8*)"Del";
            }
        if (k == (u8)UX_MK_UP)
            {
            return (u8*)"Up";
            }
        if (k == (u8)UX_MK_DOWN)
            {
            return (u8*)"Down";
            }
        if (k == (u8)UX_MK_LEFT)
            {
            return (u8*)"Left";
            }
        if (k == (u8)UX_MK_RIGHT)
            {
            return (u8*)"Right";
            }
        if (k == (u8)UX_MK_HOME)
            {
            return (u8*)"Home";
            }
        if (k == (u8)UX_MK_END)
            {
            return (u8*)"End";
            }
        if (k == (u8)UX_MK_PAGEUP)
            {
            return (u8*)"PgUp";
            }
        if (k == (u8)UX_MK_PAGEDOWN)
            {
            return (u8*)"PgDn";
            }
        if (k >= (u8)UX_MK_F1 && k < (u8)((i32)UX_MK_F1 + (i32)12))
            {
            i32 n = (i32)k - (i32)UX_MK_F1 + (i32)1;
            u8* f = new u8[(u32)4];
            f[0] = (u8)'F';
            if (n >= (i32)10)
                {
                f[1] = (u8)'1';
                f[2] = (u8)((i32)'0' + n - (i32)10);
                f[3] = (u8)0;
                }
            else
                {
                f[1] = (u8)((i32)'0' + n);
                f[2] = (u8)0;
                }
            return f;
            }
        u8* one = new u8[(u32)2];
        one[0] = k;
        one[1] = (u8)0;
        return one;
        }
    // The text with the shortcut spelled out after `sep`, as it is off Apple's platforms: "Undo\tCtrl+Z",
    // "Raw Source\tCtrl+Alt+U" for Win32 (whose menus right-align what follows a tab), "Undo  ^Z" for
    // GEM.  `ctrl`, `alt` and `shiftWord` are the spellings ("Ctrl+", "Alt+", "Shift+").  `s` itself when
    // there is no shortcut there.
    static u8* labelledMods(u8* s, u8* sep, u8* ctrl, u8* alt, u8* shiftWord)
        {
        i32 t = UXMenuKey.tabAt(s);
        u8 k = UXMenuKey.keyFor(s, false);
        if (t < (i32)0 || k == (u8)0)
            {
            return t < (i32)0 ? s : UXMenuKey.title(s);
            }
        i32 m = UXMenuKey.modsFor(s, false);
        u8* name = UXMenuKey.keyName(k);
        u8* b = new u8[(u32)t + (u32)64];
        i32 at = (i32)0;
        for (i32 i = (i32)0; i < t; i = i + (i32)1)
            {
            b[at] = s[i];
            at = at + (i32)1;
            }
        at = UXMenuKey.append(b, at, sep);
        if ((m & (i32)UX_MOD_CTRL) != (i32)0)
            {
            at = UXMenuKey.append(b, at, ctrl);
            }
        if ((m & (i32)UX_MOD_ALT) != (i32)0)
            {
            at = UXMenuKey.append(b, at, alt);
            }
        if ((m & (i32)UX_MOD_SHIFT) != (i32)0)
            {
            at = UXMenuKey.append(b, at, shiftWord);
            }
        at = UXMenuKey.append(b, at, name);
        b[at] = (u8)0;
        return b;
        }
    static u8* labelled(u8* s, u8* sep, u8* ctrl, u8* shiftWord)
        {
        return UXMenuKey.labelledMods(s, sep, ctrl, (u8*)"Alt+", shiftWord);
        }
    static i32 append(u8* b, i32 at, u8* w)
        {
        for (i32 i = (i32)0; w[i] != (u8)0 && i < (i32)12; i = i + (i32)1)
            {
            b[at] = w[i];
            at = at + (i32)1;
            }
        return at;
        }
    }

struct UXMenuDef
    {
    u8* title;
    u8** items;
    i32 nitems;
    }

    // A field-editing step, neutral: focus the field, process one key, drop focus.  The driver
    // maps these to its edit engine (GEM: ED_INIT / ED_CHAR / ED_END).
    enum UXEdit = {UXEditBegin = 0, UXEditKey = 1, UXEditEnd = 2};

// The app's turn callback (setTurnHook).  A bare "an argument-less function" type rather than a
// class method, because the backends that call it are C/Objective-C and can hold a plain function
// pointer and nothing else; the neutral loop calls it the same way.
typedef void turnHook_t(void);

protocol UXViewDriver
    {
    // Native window lifecycle.  windowCreate mints a native window and counts it;
    // windowDestroy releases it (out of the z-order, surface freed, handle slot freed)
    // and un-counts it.  windowDestroy is only ever called with a live handle — UXWindow
    // owns the "is it still open?" question and zeroes its handle after destroy.
    i32 windowCreate(i32 x, i32 y, i32 w, i32 h);              // -> native handle (standard chrome)
    void windowSetContent(i32 handle, pointer fn, pointer ud); // draw callback + its ctx
    void windowOpen(i32 handle, i32 x, i32 y, i32 w, i32 h);
    void windowDestroy(i32 handle);

    // The displays the app can cover or place a window on (UXApplication.displays).  Each entry written
    // to out is five i32s — x, y, w, h, primary (1 for the display that holds the origin) — in
    // UXWindow's screen coordinates: x to the right, y DOWN from the primary display's top edge, across
    // the whole desktop.  Writes at most cap entries and answers the number of displays the platform
    // has (0: it does not say).  Optional: without it the app answers one display of the screen size
    // it booted with.
    optional i32 displayList(i32* out, i32 cap);
    // A window that covers one display as a screensaver does (UXScreenSaver, UXWindow.openCover):
    // borderless, above the menu bar, Dock or taskbar, able to take the keyboard and the pointer.
    // `display` is an index into displayList; x, y, w, h is that display's frame in the same
    // coordinates.  Answers the handle it took, or 0.  It is opened with windowOpenCover (never
    // windowOpen) and destroyed with windowDestroy, which also puts back anything the cover changed
    // (the hidden pointer).  Optional: a backend that cannot cover the screen leaves it out and
    // UXScreenSaver.show() answers false.
    optional i32 windowCreateCover(i32 x, i32 y, i32 w, i32 h, i32 display);
    // Show a cover window made by windowCreateCover: on its display, in front of everything, key and
    // active.
    optional void windowOpenCover(i32 handle);
    // The system's idle time — seconds since the last keyboard, pointer or touch input on this
    // session — or -1 where the platform does not know (a headless or service session, a desktop that
    // reports none).  UXScreenSaver polls it to open itself after a period with no input.
    optional i64 idleSeconds(void);

    // ---- native screensaver hosts (UXScreenSaverHost) ----
    // A window embedded as a CHILD of a window another process owns (the Windows .scr /p preview): a
    // child of `parent` at (x, y) w x h, shown with windowOpen and destroyed with windowDestroy.
    // Answers the handle, or 0.  Optional: only a backend with embedded child windows has it, and
    // elsewhere UXWindow.openEmbedded answers false.
    optional i32 windowCreateEmbedded(pointer parent, i32 x, i32 y, i32 w, i32 h);
    // Re-fit an embedded window to its parent's client area; answers 1 while the parent is there and
    // 0 once it is gone (or the window is).
    optional i32 windowEmbeddedSync(i32 handle);
    // Make the window owned by a foreign window handle (Windows .scr /c:<hwnd> configure): it stays
    // above the owner, which takes no input until this window closes.
    optional void windowSetOwner(i32 handle, pointer owner);

    // A foreign X11 window the host draws into (the xscreensaver hack, $XSCREENSAVER_WINDOW): the
    // raw steps UXScreenSaverHost's X11 loop calls, the Xlib side in libUXX11.c.  x11Open watches
    // the window named by its id and gives its size, answering a handle (0 when it cannot be
    // opened); x11Put puts the whole picture (u32 0xAARRGGBB) and answers 0 when the window has
    // gone; x11Next waits up to timeoutMs for an event: 0 none, 1 Expose, 2 ConfigureNotify,
    // 3 destroyed or unmapped, 4 a key or button press.  Optional: only a backend with an X11
    // connection has them (the GTK driver).
    optional pointer x11Open(pointer win, i32 * w, i32 * h);
    optional void x11Size(pointer hd, i32 * w, i32 * h);
    optional i32 x11Put(pointer hd, u32 * px, i32 w, i32 h);
    optional i32 x11Next(pointer hd, i32 timeoutMs);
    optional void x11Close(pointer hd);

    // Window chrome the native frame renders — neutral here, GEM's WF_*/hi-lo pack lives
    // in the driver (§11: "the toolkit is where types go; the [native layer] is where
    // compatibility goes").
    void windowSetTitle(i32 handle, u8 * s);
    void windowSetSubtitle(i32 handle, u8 * s);
    void windowSetInfo(i32 handle, u8 * s);
    void windowSetIcon(i32 handle, u8 * slice);
    // The APPLICATION's icon while it runs, from a bitmap (formats as UXGraphics.drawPixels: UXPIX_RGBA
    // or UXPIX_ARGB32; straight alpha, top-down; copied).  true where the platform shows a runtime app
    // icon (the macOS Dock, the Windows taskbar and title bars, the web page's favicon); false where only
    // the PACKAGE can give an app its icon (iOS, Android, GTK, GEM) -- see xcc's packaging.
    bool appSetIcon(u8 * data, i32 w, i32 h, i32 format);
    // Play a sound: `frames` signed 16-bit mono samples at `rate` (UXSound renders them), copied,
    // fire-and-forget.  Sounds overlap -- each is its own stream and the platform mixes them -- so
    // nothing of the toolkit runs on an audio thread.  false where this backend has no audio.
    bool audioPlay(i16 * pcm, i32 frames, i32 rate);
    void windowSetModified(i32 handle, bool m);

    // Scrolling: the native frame owns the bar (draw, thumb, wheel, clamp); the toolkit
    // only reports content size and reads/sets the resulting offset.
    void windowContentSize(i32 handle, i32 w, i32 h);
    i32 windowScrollX(i32 handle);
    i32 windowScrollY(i32 handle);
    void windowSetScroll(i32 handle, i32 x, i32 y);

    // The window's CURRENT content-area size (its work area) — what the toolkit reflows into after a
    // resize.  GEM reads WF_WORKXYWH, AppKit the content view bounds, Win32 the client rect.
    void windowContentGeometry(i32 handle, i32 * w, i32 * h);

    // The window's content as it is on screen: every view, native control and GL frame, composited.
    // The region (x, y, w, h), in content coordinates and already clipped to the content, goes into
    // out as w * h pixels of 0xAARRGGBB, opaque, top row first.  1 if it was read, 0 if not.
    i32 windowSnapshot(i32 handle, i32 x, i32 y, i32 w, i32 h, u32 * out);

    // Repaint requests (§6 redraw): whole window, or one accumulated dirty rect.
    void windowInvalidate(i32 handle);
    void windowInvalidateRect(i32 handle, i32 x, i32 y, i32 w, i32 h);

    // Raise a window to the front of the z-order and give it focus (a Windows-menu pick, or
    // re-selecting an already-open window).  Each backend has its own primitive.
    void windowOrderFront(i32 handle);
    // The smallest a window's content may be made by its user (0 x 0: no limit).  Optional: a
    // backend whose windows are not resized by hand (GEM's, a device's) leaves it out.
    optional void windowSetMinSize(i32 handle, i32 w, i32 h);
    // Take a window off the screen, keeping it and all it holds, or put it back (UXWindow.hide/show).
    // Optional: a backend whose window is the app's whole screen (iOS, Android, GEM) leaves it out.
    optional void windowSetVisible(i32 handle, bool on);
    // Minimise, zoom (maximise) or restore a window: state 0 normal, 1 minimised, 2 zoomed; and read the
    // state back.  Optional: a backend whose window is the app's whole screen (the web page, iOS, Android,
    // GEM) leaves them out, and UXWindow then keeps the state it was asked for.
    optional void windowSetState(i32 handle, i32 state);
    optional i32 windowState(i32 handle);
    // Full screen (UXWindow.setFullScreen): on 1 enters, 0 leaves; and whether the window is full screen
    // now.  AppKit's own full-screen space, a borderless monitor-sized window on Win32, GTK's fullscreen,
    // the page's on the web.  Optional: a backend without them has no full screen, and the "fullscreen"
    // menu role is dimmed there.
    optional void windowSetFullScreen(i32 handle, i32 on);
    optional i32 windowFullScreen(i32 handle);
    // Show (1) or hide (0) a toolbar the platform keeps in the window's chrome (AppKit's NSToolbar), and
    // whether it shows: 1 shown, 0 hidden, -1 the window has no such toolbar (the toolbar is then a view
    // in the content, which UXWindow hides itself).  Set returns 1 when it acted on a chrome toolbar.
    optional i32 windowSetToolbarVisible(i32 handle, i32 on);
    optional i32 windowToolbarVisible(i32 handle);
    // Keep a window out of pictures of the screen (1) or let it be in them again (0): UXWindow.setPrivate.
    // Answers 1 where the platform did it.  Optional: GTK and the web have nothing for it.  A backend that
    // keeps a state for the whole app (Android's FLAG_SECURE, iOS's cover) drops a window's part in it
    // when the window closes.
    optional i32 windowSetPrivate(i32 handle, i32 on);
    // ---- offscreen drawing (UXView.renderAt) ----
    // Begin drawing into a bitmap of w x h pixels, transparent where the surface has an alpha, standing
    // in for the window's surface; false where the backend cannot (then nothing else is called).
    optional bool offscreenBegin(i32 w, i32 h);
    // The graphics for one view drawn into that bitmap: its origin at (x, y), clipped to the rect
    // (cx, cy, cw, ch), all in the bitmap's pixels.  Each call replaces the previous view's clip.
    optional UXGraphics* offscreenBind(i32 x, i32 y, i32 w, i32 h, i32 cx, i32 cy, i32 cw, i32 ch);
    // End: the bitmap into out (w*h pixels, 0xAARRGGBB, alpha straight), the window's surface back.
    optional bool offscreenEnd(u32 * out);
    // Whether the system shows apps in its dark appearance.  Optional: a backend with no dark
    // appearance (GEM) leaves it out and is light.  The driver calls uxAppearanceChanged when it changes.
    optional bool appearanceIsDark(void);
    // The app's own appearance (UXApplication.setAppearance): 0 the system's, 1 light, 2 dark, so the
    // native controls and the windows' frames follow it.  Optional: a backend without it still has
    // the app's drawn views follow (uxIsDarkAppearance answers the app's choice).
    optional void appearanceSet(i32 mode);
    // Whether the system asks apps to keep motion to a minimum (the reduce-motion accessibility setting:
    // AppKit's accessibilityDisplayShouldReduceMotion, iOS's isReduceMotionEnabled, Windows' client-area
    // animation off, GTK's gtk-enable-animations off, the web's prefers-reduced-motion, Android's
    // animator duration scale 0).  Optional: a backend without such a setting leaves it out (motion
    // allowed).  The driver calls uxReducedMotionChanged when it changes.
    optional bool reducedMotion(void);
    // Makes a built menu bar's item (itemOrd; -1: the menu itself) the platform's own of a kind
    // (UXMenuItem.setRole, UXMenu.setRole).  Optional: only a backend with such items has it.
    optional void menuRole(pointer menu, i32 titleOrd, i32 itemOrd, u8 * role);
    // A built menu bar's item (titleOrd, itemOrd) takes the shortcut in `encoded`, the item's text as
    // UXMenuItem.encoded writes it (read it with UXMenuKey.keyFor/modsFor; key 0: none), in place, its
    // title, check and enabled state left as they are.  Called when a shortcut changes (UXShortcuts).
    // Optional: without it the bar is built again.
    optional void menuSetShortcut(pointer menu, i32 titleOrd, i32 itemOrd, u8 * encoded);
    // A built bar's item takes a new title in place (UXMenuItem.setTitle, from a validator as the menu
    // opens: Mute / Unmute, Hide / Show Toolbar).  Optional: without it a backend shows the title the
    // bar was built with until the bar is built again.
    optional void menuSetTitle(pointer menu, i32 titleOrd, i32 itemOrd, u8 * title);
    // While `on` is 1, the platform's menus take no key press as a shortcut: it goes on to the view with
    // the keyboard instead (a shortcut being recorded, UXShortcuts.setRecording).  0 puts them back.
    // Optional: without it a backend's native menus may take a chord before the editor sees it.
    optional void menuSuspendShortcuts(i32 on);
    // An Edit role ("copy", "paste"...) carried out by the native control that has the focus (a text
    // field's own copy), for a menu item nothing in the toolkit took: 1 if one did.
    optional i32 editRoleNative(u8 * role);
    // Whether the native control with the focus would take an Edit role (a text field: copy, paste...).
    optional i32 editRoleNativeValid(u8 * role);
    // The width a native control of `kind` wants for `text`, as the platform draws it (its own font and
    // insets: iOS's filled button), or 0 to measure it the toolkit's way.
    optional i32 controlNaturalWidth(i32 kind, u8 * text);
    // The same for a quiet button (UXButton.setQuiet), where the platform draws it narrower (iOS's plain
    // button has no fill to pad).  Optional: controlNaturalWidth is asked instead.
    optional i32 quietButtonNaturalWidth(u8 * text);
    // Printing (UXPrint): an HTML document (its policy first; cid: parts through UXPrint.resource) or a
    // picture (w x h RGBA), with the platform's print dialog, or saved to pdfPath (non-0) with none.  The
    // backend reports the end through UXPrint.finished.  false where it cannot print.
    optional bool printHTML(i32 job, u8 * doc, i32 n, u8 * title, u8 * pdfPath);
    optional bool printImage(i32 job, u8 * rgba, i32 w, i32 h, u8 * title, u8 * pdfPath);
    // Accessibility: the window's readable items (an Array of UXAccItem, in tree order) after each
    // display pass -- a native control's node takes its item's label, hint, value and role, and a
    // drawn view or a part of one becomes an element of the platform's tree.  accAnnounce reads words
    // out now (handle 0: whichever window is in front).
    optional void accSync(i32 handle, pointer items);
    optional void accAnnounce(i32 handle, u8 * text);
    // true where nothing is native (the web's canvas): every control is an item, not only those with
    // accessibility set, so a plain button is still read as one.
    optional bool accWantsAll(void);
    // Tooltips: the window's tooltip regions (an Array of UXToolTipRegion, in window coordinates and
    // clipped to what is visible) whenever they change after a display pass; an empty Array clears
    // them.  A region whose node has a native control gives that control its own tooltip; the rest are
    // regions of the window's drawing surface, shown after the platform's own delay.
    optional void toolTipsSync(i32 handle, pointer regions);
    // Move and resize an open window: (x, y) its top-left on the screen, w x h its CONTENT, as
    // windowCreate takes them.  false where the platform does not let a program place a window.
    optional bool windowSetFrame(i32 handle, i32 x, i32 y, i32 w, i32 h);
    // A view the toolkit draws took the keyboard (UXWindow.makeFirstResponder): a backend whose native
    // Tab loop it joins (AppKit) moves the native focus to it, so Tab goes on from there.
    optional void viewTookFocus(i32 handle, i32 node);
    // A native text field made the toolkit's first responder from code (makeFirstResponder): give the
    // platform's own field the keyboard too, unless it has it already (a click into it got there first).
    optional void fieldFocus(pointer ed, i32 handle, i32 node);
    // The system clipboard's plain text (UXPasteboard.general): put text on it, read it (the driver's own
    // copy, valid until the next call; 0 for none), and its change count, which another app's copy also
    // moves.  Optional: without them the general pasteboard is the app's own.
    optional bool clipboardSetText(u8 * s);
    optional u8* clipboardText(void);
    optional i32 clipboardChangeCount(void);
    // A clipboard of the app's own in the system's place (UXPasteboard.setGeneral with a private board):
    // on, the platform's native text controls (fields, text views) cut, copy and paste through a store
    // of the driver's, which clipboardPrivateSetText, clipboardPrivateText and
    // clipboardPrivateChangeCount reach, and the system clipboard is left alone; off, they use the
    // system's again and the store is emptied.  false where the backend cannot: its native controls go
    // on using the system clipboard.
    optional bool clipboardSetPrivate(bool on);
    optional void clipboardPrivateSetText(u8 * s);
    optional u8* clipboardPrivateText(void);
    optional i32 clipboardPrivateChangeCount(void);
    // The system clipboard's other kinds (UXPasteboard.types, dataForType, setData): UX_CLIP_TEXT,
    // UX_CLIP_HTML and UX_CLIP_PNG.  clipboardKinds: the kinds it holds now, as bits.  clipboardRead: one
    // kind's bytes into out (at most cap of them), answering how many it has (more than cap: ask again
    // with room) or -1 for none; HTML is UTF-8 and a picture PNG, whatever the platform keeps.  A write
    // of several kinds at once (one copy offering each): clipboardWriteBegin, clipboardWriteAdd per kind,
    // then clipboardWriteEnd, which replaces what the clipboard held.  A backend without these has only
    // plain text (clipboardSetText, clipboardText).
    optional i32 clipboardKinds(void);
    optional i32 clipboardRead(i32 kind, u8 * out, i32 cap);
    optional bool clipboardWriteBegin(void);
    optional void clipboardWriteAdd(i32 kind, u8 * bytes, i32 n);
    optional bool clipboardWriteEnd(void);
    // The same, the window sliding to it where the platform animates a resize (AppKit).  Optional: without
    // it UXWindow.setFrameAnimated is setFrame.
    optional bool windowSetFrameAnimated(i32 handle, i32 x, i32 y, i32 w, i32 h);
    // Where an open window is, as windowSetFrame takes it: (x, y) its top-left on the screen, w x h its
    // content.  false where the platform does not say (a device's one window, GTK under Wayland).
    optional bool windowGetFrame(i32 handle, i32* x, i32* y, i32* w, i32* h);
    // Whether a UXToolbar is drawn in the window's own chrome (AppKit's title bar) rather than in
    // the content, where an app leaves room for it.  Optional: no answer means in the content.
    optional bool toolbarInChrome(void);
    // The clip of the tree walk in progress, in the tree's absolute coordinates: what a view being
    // drawn now is told is dirty, so a view that draws many items itself (a collection) can skip the
    // ones off screen.  Optional: no answer, or false, means the whole view.
    optional bool drawClip(i32 * x, i32 * y, i32 * w, i32 * h);
    // Show a menu at window point (x, y) and wait for a pick: n items, titles[i] each with flags[i]
    // (1 a separator, 2 disabled; with menuSubmenus also 4, the item of a submenu that holds the
    // entries up to the matching 8, its end).  Returns the index picked, or -1 if the menu was dismissed.
    // The item of the native outline at `node` under window point (x, y), or 0.
    // A line from (x0, y0) to (x1, y1) of the window's content, drawn above everything in it, native
    // controls too, with the rect (hx, hy, hw, hh) framed if it is not empty; on = 0 takes it down.
    optional void windowLine(i32 handle, i32 on, i32 x0, i32 y0, i32 x1, i32 y1, i32 hx, i32 hy, i32 hw, i32 hh);
    optional pointer outlineItemAt(i32 handle, i32 node, i32 x, i32 y);
    optional i32 menuPopUp(i32 handle, pointer titles, pointer flags, i32 n, i32 x, i32 y);
    // True if the backend's menus nest: menuBuild's \x03/\x04 markers and the pop-ups' 4/8 flags.
    // Without it a submenu is listed in line, under its title as a disabled header.
    optional bool menuSubmenus(void);
    // The same menu where the platform cannot wait for the pick (iOS, Android, the web): shown, and the
    // pick told later through uxMenuPicked(index, or -1 if dismissed).  The driver copies the titles.
    optional void menuPopUpAsync(i32 handle, pointer titles, pointer flags, i32 n, i32 x, i32 y);

    // A native editable rich-text view for the UXKindTextView node (UXTextView).  The text is UTF-8;
    // offsets are UTF-8 bytes and each backend converts to its own units.  Style runs are five i32s
    // each: byte start, byte length, flags (1 bold, 2 italic, 4 underline, 8 monospace, the
    // paragraph's UX_ALIGN_* in bits 4-5), colour (0, or 0x01RRGGBB) and size (0 = default).
    // textViewSetAll replaces the content without an undo step; textViewReplace is an edit, undoable
    // in the native view, and with attrsOnly = 1 changes only the style of the bytes it covers.
    // textViewUndo: what 0 undoes, 1 redoes, 2 and 3 ask whether either can be done.  The backend
    // tells the view of the user's edits and selection moves through nativeDidChange and
    // nativeDidSelect.  A backend without these gets the drawn view.
    optional void textViewSetAll(i32 handle, i32 node, u8 * text, i32 nbytes, i32 * runs, i32 nruns);
    optional void textViewReplace(i32 handle, i32 node, i32 start, i32 len, u8 * text, i32 nbytes, i32 * runs,
                                  i32 nruns, i32 attrsOnly);
    optional void textViewSize(i32 handle, i32 node, i32 * nbytes, i32 * nruns);
    optional i32 textViewRead(i32 handle, i32 node, u8 * buf, i32 cap, i32 * runs, i32 maxRuns);
    optional void textViewSelection(i32 handle, i32 node, i32 * start, i32 * len);
    optional void textViewSetSelection(i32 handle, i32 node, i32 start, i32 len);
    optional i32 textViewUndo(i32 handle, i32 node, i32 what);
    optional void textViewSetTyping(i32 handle, i32 node, i32 flags, i32 colour, i32 size);
    // The font family a run's font index (bits 17-22 of its flags) stands for, told once per index
    // before any run uses it; index 0 is always the view's own font.
    optional void textFontName(i32 index, u8 * name);
    // The font families the platform offers, separated by newlines, into buf (cap bytes, NUL ended);
    // the count, 0 if it cannot list them (UXFormatBar then offers its standard faces only).
    optional i32 textFontFamilies(u8 * buf, i32 cap);
    optional void textViewFocus(i32 handle, i32 node);
    // Whether the native text view has the platform's keyboard focus: 1, 0, or -1 where it cannot say.
    optional i32 textViewHasFocus(i32 handle, i32 node);
    // A find's matches in the native text view (UXTextView.find): n byte ranges (start, length pairs)
    // highlighted, the one at index current (-1: none) more strongly.  n 0 takes the highlights away.
    // They are shown, not part of the text: never in its runs, its undo or what is read back.
    optional void textViewSetFindMarks(i32 handle, i32 node, i32 * ranges, i32 n, i32 current);
    // The byte offset in the native text view nearest point (x, y) of the view, in its own coordinates
    // (top-left origin, as the toolkit frames it): where a caret would go if the user clicked there.
    // -1 where the platform cannot say.  textViewCaretRect gives back where a caret at byte offset
    // index is drawn, in the same coordinates: its top-left in x, y and its height in h; 1 if filled.
    optional i32 textViewIndexAt(i32 handle, i32 node, i32 x, i32 y);
    optional i32 textViewCaretRect(i32 handle, i32 node, i32 index, i32 * x, i32 * y, i32 * h);
    // Whether the user may edit the native text view (it still selects and copies when not), and the
    // height its laid-out text takes at a width (the view's own: the toolkit may not have pushed it to
    // the platform yet), insets included (UXTextView.setEditable, contentHeight).
    optional void textViewSetEditable(i32 handle, i32 node, i32 on);
    // What Tab does in the native text view (UXTextView.setAcceptsTab), for a backend whose page decides
    // at once (elsewhere the native view asks, UX_TV_EDGE_TAB): 1 types a tab, 0 reports Tab and Shift-
    // Tab (UX_TV_EDGE_TAB, UX_TV_EDGE_BACKTAB) for the toolkit to move the keyboard on, 2 leaves them to
    // the native view (a document's block).
    optional void textViewSetAcceptsTab(i32 handle, i32 node, i32 on);
    // A text view embedded in a larger view (a document): no border, no scroller, no background of its own.
    optional void textViewSetEmbedded(i32 handle, i32 node, i32 on);
    // Spelling (UX_SPELL_TYPING: misspelled words marked as the user types, with the platform's
    // suggestions) and grammar (UX_SPELL_GRAMMAR) in the native text view; 0 turns both off.  The marks
    // are shown, never part of the text.  textViewSpelling reads what the view checks now (-1: cannot
    // say); textViewSpellCommand does UX_SPELL_CHECK_NOW (the count marked), UX_SPELL_PANEL (1 if the
    // platform's spelling panel opened) or UX_SPELL_NEXT (1 if a next misspelling was selected), -1
    // where the platform cannot.
    optional void textViewSetSpelling(i32 handle, i32 node, i32 flags);
    optional i32 textViewSpelling(i32 handle, i32 node);
    optional i32 textViewSpellCommand(i32 handle, i32 node, i32 cmd);
    // The web's on-device spell checker (#1523): the page fetches and caches the dictionary, the
    // worker checks.  spellWebStart asks for lang's dictionary at url (version replaces the cache);
    // spellWebConfigured says one was asked for; spellWebStatus is 1 ready, 0 loading, -1 failed;
    // spellWebSize/spellWebRead hand its bytes to the worker when ready.  textViewSetSpellMarks marks
    // the misspelled byte ranges (start, length pairs) in a native text view, n 0 clearing them (the
    // marks are shown, never part of the text); returns how many marks were set.
    optional void spellWebStart(u8 * lang, u8 * url, u8 * version);
    optional i32 spellWebConfigured(void);
    optional i32 spellWebStatus(void);
    optional i32 spellWebSize(void);
    optional i32 spellWebRead(u8 * out, i32 cap);
    // The ignored and learned words kept for the dictionary's language (the page's IndexedDB): loaded
    // when spellWebStart asks for a dictionary, and saved (the whole list, UTF-8, one word per line)
    // after each change.  The loaded words arrive through UXSpellCheck.webExtraLoaded.
    optional void spellWebExtraSave(u8 * bytes, i32 n);
    optional i32 textViewSetSpellMarks(i32 handle, i32 node, i32 * ranges, i32 n);
    // 1 where the platform's spell checker is known to run on the device (AppKit, Windows, iOS); a
    // backend without this, or one that answers 0, may send the text elsewhere (a browser's cloud
    // checker, a user-chosen Android service), so UXKit leaves its checking off there while
    // UXSpelling.setOnDeviceOnly(true) (the default) holds.
    optional i32 spellCheckerIsLocal(void);
    // 1 where spell checking is never switched on, whatever the app asks (the web: a browser's checker
    // may send the text to a server, and a page can neither see nor prevent that).
    optional i32 spellCheckingRefused(void);
    // The spelling policy, for what the toolkit does not push view by view (the web page's own text
    // fields): 1 when the app accepts the platform's checker wherever it is (setOnDeviceOnly(false)), 0
    // (the default) when only an on-device checker may run.
    optional void setSpellingOpen(i32 open);
    // A text view's placeholder ("" for none): shown, dimmed, while its text is empty.  The backend
    // keeps its own copy.
    optional void textViewSetPlaceholder(i32 handle, i32 node, u8* text);
    // The native view's own undo on (1) or off (0): off, its undo keys and menu (and the menu's
    // enabling) go to the toolkit as the edge report's UX_TV_EDGE_UNDO .. UX_TV_EDGE_CAN_REDO.
    optional void textViewSetNativeUndo(i32 handle, i32 node, i32 on);
    optional i32 textViewContentHeight(i32 handle, i32 node, i32 width);
    // The view's look: background, ink (the colour of text with no colour of its own), caret and
    // selection, each 0x01RRGGBB or 0 for the platform's; the default size (0: the platform's) and
    // whether the default face is monospace.  Text with no size or colour of its own is drawn in
    // these, and reads back as having none.
    optional void textViewSetLook(i32 handle, i32 node, i32 background, i32 ink, i32 caret, i32 selection, i32 size,
                                  i32 monospace);

    // Called once in a process when the toolkit is about to make its first UXHTMLView, before any
    // window lays it out: a backend whose web view sets up expensive state does it here.  AppKit makes
    // WebKit's non-persistent data store here, whose first creation asks LaunchServices on the main
    // thread and can stall in the sandbox check (#1571).  Optional; nothing happens without it.
    optional void htmlViewWarm(void);
    // A native sandboxed HTML view for the UXKindHTMLView node (UXHTMLView).  htmlViewLoad replaces
    // the content (UTF-8; the view has already put its Content-Security-Policy at the top).  The
    // backend asks the view for each resource the page names (UXHTMLView.nativeResource) and hands
    // it each link the user activates (nativeLinkActivated); it follows neither itself.
    optional void htmlViewLoad(i32 handle, i32 node, u8 * html, i32 nbytes);
    // Whether the web view can be made on this system (GTK's WebKitGTK is opened at run time); a
    // backend without this has it whenever it has htmlViewLoad.
    optional i32 htmlViewAvailable(void);
    // Evaluate expr in the view's page through the embedder (page script stays off) once it has loaded,
    // its result as text into out (cap bytes): 1, or 0 on a timeout or an error (UXHTMLView.evaluate).
    optional i32 htmlViewEvaluate(i32 handle, i32 node, u8 * expr, u8 * out, i32 cap);
    // End the app with an exit code (UXApplication.quit), where the platform owns the process's end (iOS,
    // Android: the driver's loop never returns).  Without it quit stops the loop and run() returns rc.
    optional void appQuit(i32 rc);
    // The answer to the platform's question whether the app may end, given later (UXApplication.replyToQuit
    // after a UX_QUIT_LATER): AppKit's replyToApplicationShouldTerminate:, Win32's end of its session block.
    optional void quitReply(bool ok);

    // A native search field in a native toolbar (UXToolbar.addSearchField): the driver makes it from
    // the item (nativeItemType UXTB_SEARCH, its placeholder and width), tells the toolbar where it
    // lives (nativeAttachSearch) and reports edits (nativeSearchChanged / nativeSearchSubmitted).  This
    // sets its text from the app.  A backend without it gets a UXTextField hosted in the toolbar.
    optional void toolbarSearchSetText(i32 handle, i32 node, i32 tag, u8 * text);
    // Give the native toolbar search control with this tag the keyboard, its text selected (so typing
    // replaces it), its window brought to the front: 1 if there is one.  Whether it has the keyboard now.
    optional i32 toolbarSearchFocus(i32 handle, i32 node, i32 tag);
    optional i32 toolbarSearchHasFocus(i32 handle, i32 node, i32 tag);
    // Open the platform's own toolbar customisation (AppKit's "Customize Toolbar..." palette) for the
    // native toolbar at this node; 1 when it opened.  Absent or 0: UXToolbar opens its drawn sheet.
    optional i32 toolbarRunCustomization(i32 handle, i32 node);
    // Grey out (on 0) or enable (on 1) the native toolbar item with this tag (UXToolbar.setItemEnabled):
    // NSToolbarItem.enabled, TB_ENABLEBUTTON, UIBarButtonItem.enabled, MenuItem.setEnabled.  A backend
    // also asks nativeItemEnabled when it builds the toolbar.  Absent: a drawn bar dims it itself.
    optional void toolbarSetItemEnabled(i32 handle, i32 node, i32 tag, i32 on);
    // Whether this backend makes the toolbar's search fields itself (1), as it does when its toolbar is
    // native; absent or 0: the toolbar hosts a UXTextField.
    optional i32 nativeToolbarSearch(void);

    // Pull to refresh on a native table (UXTableView.setOnRefresh): whether this backend's table does
    // the gesture itself (1: iOS's UIRefreshControl, Android's), and starting or stopping its spinner.
    // The driver tells the table it has a table to refresh (nativeAttachRefresh) and that the user
    // pulled (nativeRefreshStarted).  A backend without them gets the toolkit's pull on a drawn table.
    optional i32 tableRefreshNative(void);
    // 1 where tables are native controls (a table's scrollRowToVisible is then pushed by the sync pass);
    // without it, tables are drawn and scroll themselves.
    optional i32 tablesNative(void);
    optional void tableSetRefreshing(i32 handle, i32 node, i32 on);

    // A sheet (UXWindow.openSheet): called between windowCreate and windowOpen, so the window opens
    // as a sheet on parent -- attached to it on macOS, presented over it on iOS (style 1: half height
    // first, a grabber to pull it up), an owned modal window elsewhere.  The user dismissing a sheet
    // (iOS's swipe down) is a UXEventClose for its handle.  Without it a sheet opens as a window.
    optional void windowMakeSheet(i32 handle, i32 parent, i32 style);
    // A popover (UXWindow.openPopover): called between windowCreate and windowOpen, so the window opens as
    // a small bubble pointing at (x, y, w, h) in parent's content, on the side `edge` asks (UX_EDGE_*) where
    // it fits.  It closes on a click outside it or Esc, which is a UXEventClose for its handle.  Without it
    // a popover opens as a sheet (windowMakeSheet, half height), else as a window.
    optional void windowMakePopover(i32 handle, i32 parent, i32 x, i32 y, i32 w, i32 h, i32 edge);
    // A utility window (UXWindow.openUtility, a floating panel such as the font and colour panels):
    // called between windowCreate and windowOpen, so it opens owned by owner (0: none), above the
    // document windows, with a small title bar where the platform has one, and not modal.  Without it a
    // utility window opens as an ordinary window.
    optional void windowMakeUtility(i32 handle, i32 owner);

    // Modeless font and colour panels the platform has as one shared floating panel that follows the
    // selection (macOS's NSFontPanel and NSColorPanel).  fontPanelShow opens it on a font (family empty
    // for the system font) and returns 1, or 0 where the platform has none (UXKit then draws its own);
    // fontPanelSet shows another font in it while it is open, as the selection moves.  The driver calls
    // chose(family, size, bold, italic, underline) each time the user changes the panel, live.  The
    // colour panel the same with 0xRRGGBB.  fontPanelVisible / colorPanelVisible: 1 while the panel is
    // on screen.  testFontPanelPick / testColorPanelPick change the open panel as a user would, for tests.
    optional i32 fontPanelShow(u8* family, i32 size, i32 bold, i32 italic, pointer chose);
    optional void fontPanelSet(u8* family, i32 size, i32 bold, i32 italic);
    optional i32 fontPanelVisible(void);
    optional void testFontPanelPick(u8* family, i32 size, i32 bold, i32 italic);
    optional i32 colorPanelShow(i32 rgb, pointer chose);
    optional void colorPanelSet(i32 rgb);
    optional i32 colorPanelVisible(void);
    optional void testColorPanelPick(i32 rgb);

    // Sign-in through the system browser (UXAuthSession): start one over window handle (url, the
    // callback scheme, no shared cookies when ephemeral), 1 when it started; the driver calls
    // ux_auth_finished(sess, url, status) when it ends.  authCancel gives up on one.
    optional i32 authStart(i32 handle, u8* url, u8* scheme, i32 ephemeral, pointer sess);
    optional void authCancel(pointer sess);

    // Open a local file with the system's app for its type (UXWorkspace.openFile): 1 when an app was
    // started or offered, 0 when nothing handles it.  mime is never null (UXWorkspace infers it).
    optional i32 openFile(u8* path, u8* mime);
    // Open an http/https URL in the system's browser (UXWorkspace.openURL): 1 when it was handed over,
    // 0 when nothing opened it.  UXWorkspace has already checked the scheme.
    optional i32 openURL(u8* url);
    // UXKit's own file store (UXFileIO on wasm32): the web driver keeps files in the page's store
    // instead of a disk -- a write is the browser's download when the handle is closed, and a file
    // the user picks is put there.  A driver without these uses real files (stdio, or the host file
    // layer on wasm32: real files under node, the Origin Private File System in a browser).
    optional i32 storeOpen(u8* path, u8* mode);
    optional i32 storeRead(i32 handle, u8* buf, u32 n);
    optional i32 storeWrite(i32 handle, u8* buf, u32 n);
    optional void storeClose(i32 handle);
    optional i32 storeSize(u8* path);

    // Notifications and the icon badge (UXNotifier): whether the app may notify (UX_NOTIFY_*); ask
    // (1 when asked: the driver calls ux_notify_permission with the answer); show one now; take one
    // away; the badge (1 when shown).  The user opening one is ux_notify_opened(ident).
    optional i32 notifyPermission(void);
    optional i32 notifyRequest(void);
    optional i32 notifyPost(u8* ident, u8* title, u8* body);
    optional void notifyRemove(u8* ident);
    optional i32 notifyBadge(i32 n);
    // Buttons on notifications: whether they show here (1); register a category (its actions as
    // UXNotifyCategory.spec writes them); post naming one.  The user picking a button is
    // ux_notify_action(ident, action, text).
    optional i32 notifySupportsActions(void);
    optional i32 notifyCategory(u8* ident, u8* spec);
    optional i32 notifyPostCategory(u8* ident, u8* title, u8* body, u8* category);

    // A status item (UXStatusItem): a menu-bar extra on macOS, a tray icon on Windows, a
    // StatusNotifierItem on the Linux desktop.  Create one (an id above 0, or 0 where there are none);
    // its picture (w*h 0xAARRGGBB pixels; template: drawn in the menu bar's own colour, as a macOS
    // template image); the words beside it (a count); its tooltip; its accessibility label; shown or
    // hidden; removed.  A click on it is ux_status_clicked(id, button), 0 for the primary button and 1
    // for the secondary.  statusItemMenu shows a menu at the item and returns the pick, or -1.  Where
    // the platform's tray draws the menu itself (Linux: DBusMenu), statusItemMenuTree gives it the
    // menu as a flat pre-order list: n items, parents[i] the index of the item's parent in the list
    // (-1 for a top-level item), titles[i] its title, flags[i] 1 separator, 2 disabled, 4 checkable,
    // 8 checked, 16 submenu; uxStatusMenuAsk asks the item for the list again (the host is about to
    // show it or reads its layout), and a pick comes back as uxStatusMenuPicked(id, index).
    optional i32 statusItemCreate(void);
    optional void statusItemImage(i32 id, u32* px, i32 w, i32 h, i32 template);
    optional void statusItemTitle(i32 id, u8* title);
    optional void statusItemToolTip(i32 id, u8* tip);
    optional void statusItemAccessibilityLabel(i32 id, u8* label);
    optional void statusItemVisible(i32 id, i32 on);
    optional void statusItemRemove(i32 id);
    optional i32 statusItemMenu(i32 id, pointer titles, pointer flags, i32 n);
    optional void statusItemMenuTree(i32 id, pointer parents, pointer titles, pointer flags, i32 n);

    // Opening at login (UXLoginItem), under the app's identifier: 1 on, 0 off, -1 where this platform
    // or this build cannot (an unbundled macOS program); set it (1 when done).  A login launch carries
    // the argument --login.
    optional i32 loginItemState(u8* ident);
    optional i32 loginItemSet(u8* ident, i32 on);

    // The camera (UXCamera): open one (facing UX_CAMERA_BACK or _FRONT; 1 when it is starting: the
    // platform may ask the user first); the driver calls ux_camera_event(UX_CAMERA_FRAME) each time a
    // new frame is ready, or ux_camera_event(UX_CAMERA_DENIED / _UNAVAILABLE).  cameraFrame copies the
    // newest frame into buf as RGBA (at most cap bytes; a few hundred pixels a side is plenty), sets
    // its size, and gives its byte count, 0 for none new.  cameraClose ends it.
    optional i32 cameraOpen(i32 facing);
    optional i32 cameraFrame(u8* buf, i32 cap, i32* w, i32* h);
    optional void cameraClose(void);

    // Background refresh (UXBackgroundRefresh): start runs about every secs under id (1 when the
    // system took it; the driver calls ux_bg_run(peer) when it runs); done ends one run; stop ends them.
    optional i32 bgStart(u8* id, i32 secs, pointer peer);
    optional void bgDone(pointer peer, i32 ok);
    optional void bgStop(u8* id);

    // A native file-open dialog.  hasNativeFileOpen() is true where the OS has one (AppKit NSOpenPanel,
    // GTK, Win32 GetOpenFileName, the phones' document pickers); UXOpenPanel falls back to a
    // toolkit-drawn panel where it is false (GEM).
    // fileOpen writes the chosen path into out (capacity outCap) and returns 1, or returns 0 if cancelled.
    bool hasNativeFileOpen(void);
    i32 fileOpen(u8 * prompt, u8 * startDir, u8 * out, i32 outCap);
    // A native file-SAVE dialog, the same way round: hasNativeFileSave() where the OS has one (AppKit's
    // NSSavePanel, GTK, Win32 GetSaveFileName, the phones' export and create-document pickers);
    // fileSave writes the chosen path into out and returns 1, or 0 if cancelled.  It asks about
    // replacing an existing file itself.  On the phones the path is a staging file in the app's own
    // space, and the driver's UXFileSink copies each write of it on to the chosen document.
    // Elsewhere UXSavePanel runs UXFilePanel in save mode.
    // Native NAVIGATION (UXNB-V2 section 5).  Where the platform has its own navigation stack (iOS's
    // UINavigationController), UXNavigationController hands it each push and pop, and the platform
    // shows the real bar, the real Back button and the real edge-swipe.  navAttach is given the
    // controller's rect in its window and an id; a pop the USER makes there (Back, swipe) comes back
    // as uxNavNativePopped(id), never as an app event.  Elsewhere hasNativeNavigation is false and
    // the controller draws its own bar.
    bool hasNativeNavigation(void);
    pointer navAttach(i32 win, i32 navId, i32 x, i32 y, i32 w, i32 h);
    void navPush(pointer nav, u8 * title, i32 animated);
    void navPop(pointer nav, i32 animated);
    bool hasNativeFileSave(void);
    i32 fileSave(u8 * prompt, u8 * startDir, u8 * defaultName, u8 * out, i32 outCap);
    // A native colour picker (AppKit NSColorPanel, GTK GtkColorDialog, Win32 ChooseColor, iOS
    // UIColorPickerViewController, the web's <input type=color> in the worker run loop).
    // hasNativeColorPicker() is true where the OS has one; the demo falls back to a toolkit-drawn
    // wheel/sliders where it is false.
    // pickColor seeds it with r/g/b (0..255), writes the chosen colour into out*, returns 1 or 0 on cancel.
    bool hasNativeColorPicker(void);
    i32 pickColor(i32 r, i32 g, i32 b, i32 * outR, i32 * outG, i32 * outB);
    // A native font picker (AppKit NSFontPanel, GTK GtkFontDialog, Win32 ChooseFont).
    // hasNativeFontPicker() is true where the OS has one; the demo falls back to a toolkit-drawn
    // chooser where it is false.  pickFont seeds it with
    // family/size/bold/italic, writes the chosen font out*, and returns 1 or 0 on cancel.
    bool hasNativeFontPicker(void);
    i32 pickFont(u8 * inFamily, i32 inSize, i32 inBold, i32 inItalic,
                 u8 * outFamily, i32 outCap, i32 * outSize, i32 * outBold, i32 * outItalic);
    // How wide `s` renders, in pixels, in the UI font at `size` (0 = the UI default).  Line breaking
    // is arithmetic until somebody can answer this: UXTextLayout assumed a uniform character width,
    // which is wrong for every font all three backends actually draw with.  GEM asks the VDI
    // (vqt_extent), Win32 GDI (GetTextExtentPoint32A), Cocoa NSString sizeWithAttributes.
    // Milliseconds since some fixed point — differences are all anyone may read from it.  The event
    // recorder stamps each captured event with it; an animation or a double-click test would too.
    i32 nowMs(void);
    // The same clock, in microseconds, for the things a millisecond cannot see: a frame, a
    // redraw, a hit-test.  A frame-time measurement has to ask in microseconds because the
    // answer is often under a millisecond and always under two, so a millisecond clock reports
    // 0, 1, 1, 0 and the percentiles are quantisation rather than the map.  Same fixed point as
    // nowMs — differences only, and the two must never be mixed in one subtraction.
    i32 nowUs(void);
    // The WALL CLOCK in UTC civil components, written into out7 as
    //     [0]=year [1]=month(1..12) [2]=day [3]=hour [4]=minute [5]=second [6]=microsecond
    // Components, not an epoch count, because every backend HAS them natively (Win32 SYSTEMTIME,
    // POSIX gmtime) and epoch milliseconds do not fit an i32 anyway — nowMs() is a difference clock
    // and nothing more.  One pointer rather than seven out-params: xtc's arm64 backend mis-passes
    // arguments past the eighth.  UXDate.currentDate reads it.
    void nowUTC(i32 * out7);
    // The host's current UTC offset in MINUTES (+60 = one hour east).  DST already applied, because
    // the system owns the rules — this is the only zone answer a toolkit can give honestly without
    // shipping a tz database.  0 where the platform has no notion of local time.
    i32 localOffsetMinutes(void);

    // PERSISTENT SETTINGS: a (domain, key) -> string store that outlives the process.  Everything
    // above this line is pixels and events; this is the one seam that writes to the machine, and it
    // exists because UXKeyValueStore was a lie — an app could "save" a preference and find it gone
    // next launch.  Each backend uses what its system already keeps preferences in rather than
    // inventing a file format: XTOS the SQLite registry the desktop shares (a `settings` table),
    // macOS NSUserDefaults, Win32 the profile (.ini) API.
    //
    // `domain` namespaces a key to one application — two apps may each keep a "fontSize" — and 0 or
    // "" is the SHARED domain that applies to everybody.  These are EXACT lookups: the domain ->
    // shared fallback is UXKeyValueStore's job, so the rule is identical on every backend rather
    // than three implementations of it.  settingGet writes at most cap bytes (NUL included) and
    // returns false when there is no value; a backend with nowhere to persist returns false from
    // all three and the toolkit stays in memory.
    bool settingGet(u8 * domain, u8 * key, u8 * out, i32 cap);
    bool settingSet(u8 * domain, u8 * key, u8 * value);
    bool settingRemove(u8 * domain, u8 * key);

    i32 textWidth(u8 * s, i32 size);
    // The same, for STYLED text: bold is wider than regular, so attributed text cannot be wrapped
    // with the plain measure without overflowing its column.  The measuring counterpart of
    // drawTextFont, and it must agree with it or the wrap will not match the drawing.
    i32 textWidthStyled(u8 * s, u8 * family, i32 size, bool bold, bool italic);
    // The same measure at a NUMERIC weight, because drawTextFontRGBA draws at one (UXWEIGHT_*): the
    // seam could draw at a weight it could not measure, so a centred label was centred by the width of
    // a face it was not drawn in (the same string measures 27 bold and 25 at 600).  textWidthStyled is
    // this call at UXWEIGHT_SEMIBOLD or UXWEIGHT_NORMAL, and a backend must answer both with the same
    // face the drawing call would use, or wrapping and drawing disagree.
    i32 textWidthWeight(u8 * s, u8 * family, i32 size, i32 weight, bool italic);
    // The FACE's ascent at that size and weight: how far BELOW the line's top — the y drawText lays
    // text at — the BASELINE sits.  A caller holding a baseline (a canvas, a stylesheet, another
    // toolkit) cannot convert it into this seam's y without this number, and it is not cosmetic: on
    // the map, moving a label so its baseline lands where the canvas put it is a 3.7x change in the
    // distance to the browser's own raster (0.00917 -> 0.00246), and the minimum is sharp.
    //
    // It is a property of the FACE, not of the string: an ascent that followed the string's own ink
    // (a canvas's actualBoundingBoxAscent) would move a line every time its text changed.
    i32 textAscent(u8 * family, i32 size, i32 weight, bool italic);

    // Run a popup button's menu, for a backend whose popup is NOT a native control.  `peer` is the
    // UXPopUpButton (it answers nativeItemCount/nativeItemTitle); x,y are window-local, the button's
    // bottom-left.  Returns the chosen item index, or -1 for cancelled — and -1 is also what a backend
    // returns when the OS control pops itself (AppKit/Win32), which report through applyNativeSelection.
    i32 runPopupMenu(pointer peer, i32 x, i32 y);
    // The families the toolkit chooser lists (where there is no native panel): GEM enumerates its loaded
    // faces, Win32/Cocoa return a curated set.  fontFamilyName writes name idx into out, returns its length
    // (or -1).  The name that comes back is what drawTextFont is later handed to select the face.
    i32 fontFamilyCount(void);
    i32 fontFamilyName(i32 idx, u8 * out, i32 cap);
    // List a directory into out as "t name\n" lines (t='d'/'f'); returns the count or -1.  Only the
    // toolkit-drawn panel (GEM) needs it; the native-panel backends stub it (they read the FS themselves).
    i32 listDir(u8 * path, u8 * out, i32 outCap);
    // File operations for the toolkit panel's Delete / Rename / Move / Copy (1 = ok, 0 = fail).
    i32 fileDelete(u8 * path);
    i32 fileRename(u8 * src, u8 * dst);
    i32 fileCopy(u8 * src, u8 * dst);

    // Structural queries on the native tree (§6: the driver owns structure + the reverse
    // map, so hit-test and absolute-coords are driver ops — the neutral layer never walks
    // a realization tree).  `tree` is the backend's structure handle (GEM: the OBJECT[]).
    void treeOffset(pointer tree, i32 obj, i32 * ax, i32 * ay);                 // absolute coords of obj
    i32 treeHitTest(pointer tree, i32 start, i32 x, i32 y);                     // deepest hit, or -1
    void structAbsFrame(pointer h, i32 i, i32 * x, i32 * y, i32 * w, i32 * ht); // absolute frame

    // The realization tree itself is the driver's (§6).  The generic layer holds it as an
    // opaque handle and calls these to build/mutate it — never naming the backend structure.
    pointer structNew(void); // -> opaque tree handle
    void structFree(pointer h);
    void structAdopt(pointer h, pointer t, i32 n); // adopt an external tree (.rsc)
    pointer structObjects(pointer h);              // the raw structure, for the draw seam
    i32 structLength(pointer h);
    i32 structAppend(pointer h, i32 kind, i32 x, i32 y, i32 w, i32 ht); // -> new index
    void structAddChild(pointer h, i32 parent, i32 child);
    void structRemoveChild(pointer h, i32 parent, i32 child);
    void structFinalise(pointer h);

    // Per-object geometry + state — neutral view properties (frame, hidden, enabled,
    // selected, clips-children); the backend stores them however it likes.
    void structSetFrame(pointer h, i32 i, i32 x, i32 y, i32 w, i32 ht);
    void structFrame(pointer h, i32 i, i32 * x, i32 * y, i32 * w, i32 * ht);
    void structSetHidden(pointer h, i32 i, i32 on);
    i32 structIsHidden(pointer h, i32 i);
    void structSetEnabled(pointer h, i32 i, i32 on);
    i32 structIsEnabled(pointer h, i32 i);
    void structSetSelected(pointer h, i32 i, i32 on);
    i32 structIsSelected(pointer h, i32 i);
    void structSetClips(pointer h, i32 i, i32 on);
    // The SHAPE of a clipping node's subtree clip: its frame inset by `inset` on every side, with
    // corners of `radius` (0 = square).  A rounded panel -- border-radius with overflow: auto.  A
    // backend that cannot clip round (GEM's AES clip) keeps the rectangle; one whose scroll view is a
    // native container (Win32) rounds that instead.
    void structSetClipShape(pointer h, i32 i, i32 radius, i32 inset);

    // Control realization: an object's content descriptor + its selectable/editable kind.
    void structSetSpec(pointer h, i32 i, pointer spec);
    void structSetSelectable(pointer h, i32 i, i32 on);
    void structSetEditable(pointer h, i32 i, i32 on);

    // Attach a neutral peer object (the owning UXView) to a node, for backends that overlay a
    // native widget driven by that object — an AppKit NSTableView reads its rows/columns straight
    // from the UXTableView.  GEM/Win32 render from the object subtree and ignore this (no-op).
    void structSetPeer(pointer h, i32 i, pointer peer);

    // Springs & struts for a node (UX_ANCHOR_* | UX_FLEX_*).  A native-resize backend applies it so
    // the control tracks the window live; GEM/Win32 render fixed layouts and ignore it (no-op).
    void structSetAutoresize(pointer h, i32 i, i32 mask);

    // True if the backend repositions masked views itself on resize (AppKit's NSView autoresizing).
    // When false, the neutral layer runs the springs & struts solve (UXView.resizeSubviews) on resize.
    bool driverAutoresizes(void);

    // Painting the tree: register the per-custom-view draw callback (fn carries its own ctx),
    // then walk the tree, which invokes fn for each custom view within the clip.  graphicsHandle
    // is the backend drawing context the callback binds a graphics object to.
    void treeSetUserDraw(pointer fn, pointer ud);
    void treeDraw(pointer tree, i32 start, i32 clx, i32 cly, i32 clw, i32 clh);
    UXGraphics* beginViewDraw(i32 ax, i32 ay, i32 aw, i32 ah);
    // The view's drawRect has returned.  A backend that clips each view to its frame inside
    // beginViewDraw (GEM, whose traversal is the AES's objc_draw) undoes that clip here; one that
    // clips in its own tree walk does nothing.
    void endViewDraw(void);
    // Subtracted from every beginViewDraw origin: lets a subtree be drawn into a native sub-surface
    // (a scroll view's document view) at that surface's own 0,0.  0,0 for the normal window draw.
    void setDrawOffset(i32 x, i32 y);
    // True when a scroll view maps to a native scroll container that OWNS the offset (AppKit/win32),
    // so UXScrollView leaves its document at 0 instead of moving it itself (GEM: false, moves it).
    bool scrollsNatively(void);
    // Drive that native container: move it `px` from the top, and read back where it sits.  Without
    // these, scrollsNatively() meant the toolkit could not scroll a view AT ALL on Win32/AppKit —
    // UXScrollView.scrollTo returned early because the native container owns the offset, and nothing
    // could then tell that container to move.  Programmatic scrolling (reveal a row, restore a
    // position, replay a recorded scroll) was silently a no-op on two of three backends.
    // The node is the UXScrollView's own index in `h`.  A backend that does not scroll natively
    // implements these as a no-op / 0 — there the toolkit's own offset is the truth.
    void nativeScrollTo(pointer h, i32 node, i32 px);
    i32 nativeScrollPx(pointer h, i32 node);

    // ---- GL ------------------------------------------------------------------
    // A view may own a GL context instead of being painted by drawRect.  The split is the
    // one the X server learned the hard way: the driver owns the SURFACE (the native render
    // target, its order and its swap) and the app owns the RENDERER, which loads its own
    // entry points.  Routing GL through the 2D seam instead is indirect GLX — every call a
    // round trip — and it is refused.
    //
    // WHICH GL, not whether.  The answer picks the call set and how the renderer loads it,
    // and a boolean cannot; UX_GL_NONE means there is no GL.  The app then draws its
    // fallback through drawRect like any other view, which is the software path the headless
    // gates run and the reason a GL client is still testable on a build box.
    i32 glKind(void);
    // An entry point by NAME, or 0.  A renderer owns its calls but not the way it FINDS them:
    // on Apple they resolve at link time against the framework, on Linux and Windows through a
    // loader, on the web through host imports.  A renderer that knew which of those it was on
    // would be a renderer that tests the platform, which is the whole thing this seam exists to
    // stop.  So the backend answers this one question -- where is this name -- and what is
    // loaded, when, and in what order stays the app's business.  A backend with no GL answers 0.
    pointer glProc(u8* name);
    // Bind a context to a view and return an OPAQUE handle.  The renderer hands it back and
    // never dereferences it, so it never owns the drawable, the resize or the swap — owning
    // the swap is owning the clock.  The view is a pointer so this header need not name
    // UXView (it imports UXGraphics and UXEvent only).  The driver skips drawRect for a view
    // that owns a context: the two are alternative renderers, never both.
    //
    // The driver owns the VIEWPORT too: it is the drawable's size in PIXELS, which only the
    // driver knows, the view's bounds being in points and the two differing by the backing
    // scale.  It is set here and reset by resizeGL, in the same turn as the drawable, so a
    // renderer neither sets it nor asks what it is -- a renderer that sets one is guessing at
    // a number the driver is holding.
    pointer makeGLContext(pointer view);
    // The context dies with the view, and it is current on the calling thread when this is
    // called.  This is where GL clients leak and crash on window close, so it is a contract
    // rather than a cleanup detail.
    void destroyGLContext(pointer view);
    // The surface and the view bounds are two systems that must agree, and this is where
    // stale sizes and flicker live.  The driver resizes both and sets the viewport, once, in
    // the same turn as the resize and BEFORE that turn's draw — otherwise the map and the
    // numbers over it are a frame apart.
    void resizeGL(pointer view, i32 w, i32 h);
    // The frame is finished.  Where the GL is its own plane this is the swap; on AppKit the GL
    // renders offscreen and this resolves the frame and marks the window dirty, so the toolkit
    // paints it in its next 2-D pass with the 2-D views over it in tree order.  Either way it is
    // enough on its own: a GL view is the BOTTOM of the stack and nothing draws between two GL
    // frames.  At most once per loop
    // turn, after damage is consolidated (§6 redraw).  A GL view may be permanently dirty —
    // the map asks for the next frame from inside this turn — and the driver's present is
    // what paces it.  The driver owns the frame clock; a GL view never runs one of its own.
    void presentGL(pointer view);
    // How hard the swap blocks, in frames: 1 waits for the display, 0 does not.  This is on the
    // seam and not in a benchmark because it IS the pacing the driver owns — a map app swaps at
    // 1, and anything that wants to measure what a frame COSTS rather than how often the display
    // comes round sets 0, because with a blocking swap the number is the refresh rate and says
    // nothing about the map.  Applies to the next present.
    void glSetSwapInterval(i32 interval);
    // The GL view's drawable in PIXELS: what its renderer draws into (the bounds times the backing
    // scale, or the driver's clamped framebuffer where the GPU cannot take the full size).  1 when
    // the view has a surface, 0 before it has one or where the backend has no GL.
    i32 glDrawableSize(pointer view, i32* pw, i32* ph);
    // The GL view's last frame alone (no 2-D views over it), top row first, as 0xAARRGGBB words,
    // into out: pw*ph words, the size glDrawableSize gave.  1 when read, 0 where it cannot be.
    i32 glReadFrame(pointer view, u32* out, i32 pw, i32 ph);
    // Whether the platform composites the 2-D layer and the GL present in ONE step, or leaves the
    // driver two producers to order and pace itself.  It is a question about ORDERING and PACING,
    // not occlusion: a view drawn over a GL surface composites on every backend, because the
    // display server composites.  What differs is who owns that step, and the app picks its
    // overlay AND redraw strategy from the answer.
    //
    //   true   the surface is a distinct plane the platform's compositor merges with the rest of
    //          the window -- a GTK GtkGLArea, a web canvas stacked under the 2-D one.  The app may damage the 2-D layer and present GL and rely on the
    //          compositor to put them together.
    //   false  there is no such plane: no GL at all (GEM), or GL that shares the 2-D surface and
    //          is ordered and paced by the driver (AppKit, Win32, Android, iOS: the frame is
    //          rendered offscreen and painted into the window's own 2-D pass).
    //
    // A view that owns no context never cares.
    bool compositesWithGL(void);

    // ---- the frame clock ----------------------------------------------------------------------
    // A live client hangs its frame clock HERE rather than making up its own pacing.  fn() is
    // called once per TURN -- one pass of whatever loop is running -- at most every `ms`
    // milliseconds (0 = as often as the loop turns).  Passing (0, 0) stops it.
    //
    // THE RETURN VALUE SAYS WHO WILL CALL IT, and that is why this is one method rather than a
    // query beside a method:
    //
    //   true   the DRIVER armed its own source and will call fn.  This is the backends that OWN
    //          the loop -- AppKit interactive, whose nextEvent blocks inside [NSApp run], and
    //          iOS/Android, whose runLoop never returns -- where nothing else knows when a turn
    //          is.  A driver that returns true must call fn until it is told to stop.
    //   false  the driver has no turn of its own to offer, and the NEUTRAL loop calls fn
    //          instead: it uses `ms` as the wait it hands nextEvent -- so a turn comes round
    //          even when no input does -- and fires fn after that turn's draws.  That is every
    //          backend whose nextEvent takes a timeout, which is all of them: a backend that
    //          ignored the wait would have no turns to offer at all and says so by returning
    //          true with a source of its own, or by returning false only where it can keep the
    //          promise.
    //
    // fn takes no arguments and runs on the loop's thread, OUTSIDE any draw and serialised with
    // every other callback -- so it may draw, present GL and stop the app without a lock, which
    // is exactly what a client drawing GL and presenting from its own clock does.
    bool setTurnHook(turnHook_t* fn, i32 ms);

    // ---- work posted from other threads -------------------------------------------------------
    // RunLoop.main().post(block) and OperationQueue.main().addBlock(block) may be called from any
    // thread; the blocks run on the UI thread.  setPostedHook gives the driver the function that
    // runs them (UXApplication's, which also repaints).  wakeForPosted is called on the POSTING
    // thread, so it only nudges the platform's loop: the driver then calls fn on the UI thread,
    // soon, outside any draw, even when the loop is idle.  A spare call costs one empty fn().
    // GEM and the web have no RunLoop (no threads), and keep both as no-ops.
    void setPostedHook(turnHook_t* fn);
    void wakeForPosted(void);

    // UXApplication.beginBusy / endBusy, on the first begin and the last end: while busy, the
    // platform must not throttle the app for being out of sight (App Nap, power throttling).  A
    // platform with no such throttling keeps it a no-op.
    void setBusy(bool busy, u8* reason);

    // The rule the seam rests on: the driver owns the ORDER of the two surfaces and the PACING
    // of the frame.  The app keeps its surfaces in step by damaging both in one present turn.
    // GL never interleaves, and GL never owns the clock.  compositesWithGL above says whether
    // that order and pace are the platform compositor's step or the driver's own.

    // Reconcile any NATIVE control widgets with the tree (§ native-overlay).  GEM/Win32 draw their
    // controls, so this is a no-op there; an AppKit driver creates/positions real NSButton/
    // NSTextField subviews here (called from UXWindow.displayAll, outside the draw).
    void realizeTree(i32 handle, pointer tree);

    // A field editor bound to the app's text buffer (GEM: a TEDINFO), set as the field's
    // content; setValid installs a per-character validation string; free releases it.
    pointer fieldEditorNew(u8 * buf, i32 cap);
    void fieldEditorSetValid(pointer ed, u8 * valid);
    // A grey prompt shown while the field is empty (NSTextField placeholderString / EM_SETCUEBANNER).
    // The GEM AES G_FTEXT has no cue-banner concept, so its driver implements this as a no-op.
    void fieldEditorSetPlaceholder(pointer ed, u8 * s);
    // Mask input as a password (NSSecureTextField / ES_PASSWORD).  GEM's AES field editor has no
    // password mode, so its driver implements this as a no-op (the field shows plain text).
    void fieldEditorSetSecure(pointer ed, i32 on);
    // Sensitive text (UXTextField/UXTextView.setSensitive): shown, but the platform does not spellcheck,
    // correct, complete, predict, learn from or offer writing tools for it, and keeps no undo of it.
    optional void fieldEditorSetSensitive(pointer ed, i32 on);
    // How much room a window's keyboard bar (UXWindow.setKeyboardBar) takes above the on-screen keyboard,
    // so the room the backend makes for the keyboard in a scroll view covers the bar too.
    optional void setKeyboardBarHeight(i32 height);
    // A native field's selection (UXTextField.selectionStart and selectionLength), in code points of its
    // UTF-8 text: 1 with start and length filled in while the platform's field holds one, else 0 (UXKit
    // then keeps it).  Set: 1 when the platform's field took it.  Replace: type text over the selection
    // natively (undoable where the platform allows), its change notice firing once; 0 when it cannot.
    optional i32 fieldGetSelection(pointer ed, i32 handle, i32 node, i32* start, i32* length);
    optional i32 fieldSetSelection(pointer ed, i32 handle, i32 node, i32 start, i32 length);
    optional i32 fieldReplaceSelection(pointer ed, i32 handle, i32 node, u8* text);
    // The app's text (UXTextField.setText) into the platform's field now, in its editor if it is being
    // edited, with no change notice: 0 when there is no native field yet, 1 when what it shows changed,
    // 2 when it already showed that text.  The field then places the caret (fieldSetSelection).
    optional i32 fieldSetText(pointer ed, i32 handle, i32 node, u8* text);
    optional void textViewSetSensitive(i32 handle, i32 node, i32 on);
    void fieldEditorFree(pointer ed);

    // Native text editing (§5): the backend's edit engine operates the field in place —
    // insert, delete, caret, per-character validation.  mode is ED_INIT / ED_CHAR / ED_END;
    // caret is carried in and out; returns nonzero if the key was consumed.
    i32 editText(pointer tree, i32 obj, i32 key, i32 * caret, i32 mode);

    // Menus (§5): a separate subsystem — a neutral model realized by a small vocabulary.
    // menuBuild turns the packed menu defs into the backend's menu object; the rest operate
    // it (show the bar, map an item object to its ordinal, check/enable an item).
    pointer menuBuild(pointer defs, i32 n, i32 screenW);
    void menuShow(pointer menu, i32 show);
    i32 menuItemOrd(pointer menu, i32 titleOrd, i32 itemObj);
    void menuCheck(pointer menu, i32 titleOrd, i32 itemOrd, i32 on);
    void menuEnable(pointer menu, i32 titleOrd, i32 itemOrd, i32 on);

    // A modal alert: icon (0 none / 1 note / 2 wait / 3 stop), pipe-joined lines and buttons
    // ("Yes|No"), and the 1-based default button.  Blocks, returns the 1-based button pressed.
    // GEM builds form_alert's string and runs its modal loop; a host backend pops a native
    // dialog (Win32 MessageBox, AppKit NSAlert) and maps the answer back to the neutral index.
    i32 alertRun(i32 icon, u8 * lines, u8 * buttons, i32 defaultBtn);

    // Event source (§5 run loop): block up to timeoutMs and fill ev with the next event,
    // decoded to a neutral UXEvent (mouse / key / menu-select / close / resize / move / none).
    // pumpMessages drains pending window messages without consuming input.  A host backend
    // pumps its own native queue here.
    void nextEvent(i32 timeoutMs, UXEvent * ev);
    void pumpMessages(i32 timeoutMs, UXEvent * ev);
    // Which native window is at a screen point (0 = none) — for routing a click.
    i32 windowAtPoint(i32 x, i32 y);

    // One step of a modal drag-track: block until the pointer moves or the button releases.  Fills
    // window-local x,y; returns 1 while dragging, 0 once released.  A table calls this in a loop after a
    // press to drag-select rows.  Backends whose native controls own drag (win32/AppKit tables) return 0.
    i32 trackDragStep(i32 * x, i32 * y);
    // trackDragStep that gives up after ms with the button still held and the pointer where it was:
    // returns 2 then (x,y unchanged), else as trackDragStep.  A press held still is timed with it (a
    // long press: UXView.holdDelay).
    i32 trackDragStepWithin(i32 * x, i32 * y, i32 ms);
    // Whether a view may track a drag modally, by looping on trackDragStep inside its mouseDown.
    // True where the toolkit owns the loop (the desktops, GEM, the web's worker); false on the touch
    // backends, where the platform owns the loop and a drag arrives as mouseDragged / mouseUp events
    // (UXTouch.xc) -- a view that drags continues from those there.
    bool dragTrackingIsModal(void);
    // The app's window the pointer is over now, during a drag the toolkit follows: its handle, with
    // *x, *y set to the point in that window's content.  0 when the pointer is over none of the app's
    // windows, or the backend cannot tell (the drag then stays with the window it began in).  A drag
    // from one window dropped on another (a palette window into a document) is delivered there.
    optional i32 pointerWindow(i32 * x, i32 * y);
    // For tests: put the pointer at (x, y) in window handle's content (SetCursorPos, a cursor warp).
    // 1 if it moved.  Backends without a way to move the pointer leave it out.
    optional i32 testWarpPointer(i32 handle, i32 x, i32 y);

    // Bring the backend up (GEM: framebuffer + VDI + theme + AES); fills the screen size.
    // themePointer is the backend theme the draw seam binds against.
    bool boot(i32 * screenW, i32 * screenH);

    // The §10 gate reads this: live native objects of this backend.  A create/destroy
    // loop must return it to its baseline.
    i32 liveNativeCount(void);

    // True where the PLATFORM owns the main thread's run loop (iOS): run() then
    // calls runLoop() — which never returns — instead of the blocking
    // nextEvent shape, and the delegate's start moment fires from the driver's
    // native callback.  The one sanctioned loop inversion (the spiked B+A
    // decision); the desktop and web backends all answer false and runLoop()
    // is a no-op there.
    bool driverOwnsRunLoop(void);
    // The application this driver serves, from UXApplication.setDriver: a driver whose platform
    // loop calls back into the app (AppKit's [NSApp run]) wires those callbacks here, and shows
    // windows unless setHeadless asks otherwise.  The others need nothing.
    void appAttached(pointer app);
    // UXApplication.stop: end the platform's own loop too, where it has one (AppKit); a driver
    // under the neutral loop needs nothing, since the loop sees `running` go false.
    void requestStop(void);
    // UXApplication.setHeadless, before run: realize and paint without showing windows where the
    // platform has such a mode (AppKit; GL contexts included).  Elsewhere windows show as usual,
    // which is headless enough under Xvfb or an emulator.
    void setHeadless(bool on);
    // UX_AUTOQUIT: stop the app after ms where the platform owns the wait (AppKit); false when the
    // neutral loop should do it.
    bool stopAfterMs(i32 ms);
    void runLoop(void);

    // Which form-factor class this backend presents (UXNB-V2.md §1) — the input to
    // rsc variant selection.  An open registry, not a trio: desktop for all four
    // current backends (the web driver may later answer from viewport/pointer
    // heuristics; a constant is correct today), phone/tablet with the mobile
    // backends.  Selection walks the §1 fallback chain, so an rsc file with only a
    // desktop layout still runs everywhere.
    i32 formFactorClass(void);
    // The platform's own sheet of choices (UXChoiceSheet), where it has one (the phones): shown at the
    // anchor rect (x, y, w, h) of window `handle`, with a title and a text (either ""), `n` choices
    // (titles, flags: UX_SHEET_DESTRUCTIVE | UX_SHEET_SELECTED) and a cancel title.  Answers nonzero if it
    // is shown; the person's answer comes back through uxChoiceSheetPressed (the choice, -1 Cancel).
    // choiceSheetDismiss closes it without an answer; choiceSheetIsUp says whether it is still shown.
    optional i32 choiceSheetShow(i32 handle, i32 x, i32 y, i32 w, i32 h, u8 * title, u8 * text, pointer titles, pointer flags,
                                 i32 n, u8 * cancel);
    optional void choiceSheetDismiss(void);
    optional i32 choiceSheetIsUp(void);
    // The point size the platform's native label draws a text style in (UX_TEXT_*), so a wrapped label is
    // measured at the size it is drawn (UXLabel.textSize asks here first).  0, or not answered: the
    // toolkit's own sizes.
    optional i32 labelTextSize(i32 style);
    // The largest coordinate the backend's own view records hold, where that is less than a UXRect's
    // (GEM's OBJECT is 16 bits: 32767).  0, or not answered: UX_COORD_MAX.  A document view ends below it.
    optional i32 coordinateLimit(void);
    // The device's orientation now: UX_ORIENT_PORTRAIT / _LANDSCAPE on a device form, UX_ORIENT_NONE
    // on the desktop (no orientation axis there).  Selects between a form's portrait and landscape
    // variants (UXRscV2.selectTreeOriented).
    i32 orientation(void);
    // A node's view was taken out of its window for good (UXViewTree.unbind) while it was the node's
    // peer: the backend takes down the node's native widget, forgets the peer in every table and
    // callback that holds it, and does not realize the node again until a view is its peer once more
    // (structSetPeer).  1 when that is done, so the tree may let the view go; 0, or not answered, keeps
    // the view alive (a native widget may still call it through its address).
    optional i32 structNodeGone(pointer h, i32 i);
    // Use node i again, as a fresh node of `kind` at the given frame, as structAppend would make it: its
    // view was freed (UXViewTree.recycle), and the tree has already taken it out of its parent and its
    // children out of it.  The backend takes down whatever native widget it still has there (as
    // structNodeGone does) and starts every field of the node again.  1 when done; 0, or not answered,
    // and the tree appends a new node instead (a GL view's surface, kept on every backend, says 0).
    optional i32 structReuse(pointer h, i32 i, i32 kind, i32 x, i32 y, i32 w, i32 ht);
    }

// The form-factor registry (UXNB-V2.md §1).  Values are the on-disk variant-class
// words, so they are ABI: allocate here, never renumber.
#define UX_FORM_ANY 0
#define UX_FORM_DESKTOP 1
#define UX_FORM_TABLET 2
#define UX_FORM_PHONE 3
// Orientation, the second variant axis (UXNB-V2 section 10): device forms only; desktop has none.
#define UX_ORIENT_NONE 0
#define UX_ORIENT_PORTRAIT 1
#define UX_ORIENT_LANDSCAPE 2

// Which GL a backend offers, the answer to glKind().  Allocated here so the values are ABI.
// The members are the CALL SETS, not the vendors: GLES3 and GL 3.3 core take the same GLSL
// ES 3.00 source, with the desktop profile needing a version preamble; WebGL2 is that same
// language through a different loader.  A renderer picks which entry points to load from
// this, and a backend that cannot do mipmaps is the one thing a map of textured hexes
// cannot work around.
//
// HOW the entry points are reached is the backend's business and is NOT in the answer: on
// Apple they resolve at link time against the framework and a renderer needs no loader at
// all, on Linux and Windows they come from a loader the renderer opens, and on the web they
// are host imports.  A renderer that tests for one of those is testing the platform, which
// is the thing this whole seam exists to stop.
#define UX_GL_NONE 0
#define UX_GL_GLES3 1     // a GLES3 call set
#define UX_GL_GL33 2      // GL 3.3 / 4.1 core: GLES3 source plus a version preamble
#define UX_GL_WEBGL2 3    // WebGL2, reached through host imports

// The one driver for this process, chosen at boot (UXApplication.boot).  A global, like
// gGraphics/gTheme — the neutral layer reaches it without threading it through every call.
// GEM is the only backend today, so there is exactly one; a host build sets its own here.
UXViewDriver* gDriver;
// The system's appearance (light or dark) changed: a driver calls uxAppearanceChanged from its
// platform's own signal, and the application (UXApplication.appearanceChanged, which sets the hook)
// asks the driver again and tells the app.
callback gUXAppearanceHook void(void);
// The on-screen keyboard (a phone's, a tablet's): how much of the app's windows it covers, from their
// foot, in the toolkit's units; 0 while there is none.  A driver calls uxKeyboardChanged when it comes,
// goes or changes its height, and the application (UXApplication.keyboardChanged, which sets the hook)
// tells the windows (UXWindow.keyboardHeight, setKeyboardBar) and posts UXKeyboardDidChangeNotification.
i32 gUXKeyboardHeight;
callback gUXKeyboardHook void(i32 height);
void uxKeyboardChanged(i32 height)
    {
    i32 h = height > (i32)0 ? height : (i32)0;
    if (h == gUXKeyboardHeight)
        {
        return;
        }
    gUXKeyboardHeight = h;
    if (gUXKeyboardHook)
        {
        gUXKeyboardHook(h);
        }
    }
void uxAppearanceChanged(void)
    {
    if (gUXAppearanceHook)
        {
        gUXAppearanceHook();
        }
    }
// May the app quit?  The answers and reasons of UXApplicationDelegate.applicationShouldQuit.
#define UX_QUIT_NOW 0
#define UX_QUIT_CANCEL 1
#define UX_QUIT_LATER 2
#define UX_QUIT_REASON_USER 1        // the Dock, the app menu's Quit, Command-Q
#define UX_QUIT_REASON_SESSION 2     // log out, restart, shut down
#define UX_QUIT_REASON_LAST_WINDOW 3 // the user closed the last window, and that ends the app
// The drivers' question when the platform asks whether the app may end (AppKit's
// applicationShouldTerminate:, Win32's WM_QUERYENDSESSION): UX_QUIT_NOW, _CANCEL or _LATER; the
// application (which sets the hook) asks its delegate.  No application: now.
callback gUXQuitHook i32(i32 reason);
i32 uxAskQuit(i32 reason)
    {
    if (gUXQuitHook)
        {
        return gUXQuitHook(reason);
        }
    return (i32)UX_QUIT_NOW;
    }
// The app's icon clicked while it runs (the Dock's, on macOS): a driver calls uxAppReopened, and the
// application (UXApplication.reopened, which sets the hook) tells the app.
callback gUXReopenHook void(bool visible);
void uxAppReopened(i32 visible)
    {
    if (gUXReopenHook)
        {
        gUXReopenHook(visible != (i32)0);
        }
    }
// A status item clicked (UXStatusItem): the driver calls ux_status_clicked with the item's id and the
// button (0 primary, 1 secondary), and the status items (which set the hook) handle it.
callback gUXStatusClickHook void(i32 id, i32 button);
void ux_status_clicked(i32 id, i32 button)
    {
    if (gUXStatusClickHook)
        {
        gUXStatusClickHook(id, button);
        }
    }
// A status item's menu for a host that draws the menu itself (the Linux tray's DBusMenu): the driver
// asks for the list again with uxStatusMenuAsk (the host is about to show it or reads its layout), and
// reports a pick with uxStatusMenuPicked (its index in the list last given to statusItemMenuTree).  The
// status items set the hooks.
callback gUXStatusMenuAskHook void(i32 id);
void uxStatusMenuAsk(i32 id)
    {
    if (gUXStatusMenuAskHook)
        {
        gUXStatusMenuAskHook(id);
        }
    }
callback gUXStatusMenuPickHook void(i32 id, i32 index);
void uxStatusMenuPicked(i32 id, i32 index)
    {
    if (gUXStatusMenuPickHook)
        {
        gUXStatusMenuPickHook(id, index);
        }
    }
// Whether a primary click on a status item shows its menu itself (the Linux tray's ItemIsMenu: a menu
// and no onClick): the driver asks uxStatusItemIsMenu(id); 1 when so.
callback gUXStatusIsMenuHook i32(i32 id);
i32 uxStatusItemIsMenu(i32 id)
    {
    if (gUXStatusIsMenuHook)
        {
        return gUXStatusIsMenuHook(id);
        }
    return (i32)0;
    }
// The appearance as last asked (cheap enough for a drawRect): the driver is asked the first time, and
// again on each change (UXApplication.appearanceChanged).  false with no driver, or one with no dark.
bool gUXDarkKnown;
bool gUXDark;
i32 gUXAppearanceMode; // the app's own choice (UXApplication.setAppearance): 0 the system's, 1 light, 2 dark
bool uxAskDarkAppearance(void)
    {
    if (gUXAppearanceMode == (i32)1 || gUXAppearanceMode == (i32)2)
        {
        return gUXAppearanceMode == (i32)2;
        }
    if (gDriver == (UXViewDriver*)0)
        {
        return false;
        }
    callback f bool(void) = &gDriver.appearanceIsDark;
    if (f)
        {
        return f();
        }
    return false;
    }
bool uxIsDarkAppearance(void)
    {
    if (!gUXDarkKnown && gDriver != (UXViewDriver*)0)
        {
        gUXDark = uxAskDarkAppearance();
        gUXDarkKnown = true;
        }
    return gUXDark;
    }
// The reduce-motion setting changed: a driver calls uxReducedMotionChanged from its platform's own
// signal, and UXAccessibility (which sets the hook) asks again and tells the app.
callback gUXMotionHook void(void);
void uxReducedMotionChanged(void)
    {
    if (gUXMotionHook)
        {
        gUXMotionHook();
        }
    }
// The reduce-motion setting as last asked (UXAccessibility.prefersReducedMotion): the driver is asked
// the first time and again on each change.  gUXMotionOverride is the app's or a test's own answer
// (UXAccessibility.setReducedMotionOverride): 0 the system's, 1 motion allowed, 2 reduced.
bool gUXMotionKnown;
bool gUXMotion;
i32 gUXMotionOverride;
bool uxAskReducedMotion(void)
    {
    if (gUXMotionOverride == (i32)1 || gUXMotionOverride == (i32)2)
        {
        return gUXMotionOverride == (i32)2;
        }
    if (gDriver == (UXViewDriver*)0)
        {
        return false;
        }
    callback f bool(void) = &gDriver.reducedMotion;
    if (f)
        {
        return f();
        }
    return false;
    }
// Added to every point trackDragStep reports, for the drag in progress: the scroll offset of the
// natively scrolled document the press landed in (UXWindow.dispatchMouse), so a drag is measured in
// the same coordinates as its press.  0 outside a drag, and for a press on anything unscrolled.
// True while UXWindow hands a press from the platform to a view's mouseDown, and until a trackMouse
// in it has followed that press: a press the app makes up (a test calling mouseDown) has no drag
// behind it, so trackMouse returns at once for it.
bool gUXPressLive;
i32 gUXDragDX;
i32 gUXDragDY;

// A pointer path a test scripts for the next press it makes (UXWindow.scriptDragTo, scriptDragHold,
// scriptDragRelease, then dispatchMouse).  While one is set, the modal drivers' trackDragStep and
// trackDragStepWithin take their steps from here instead of the platform's pointer, so the press is
// followed as a person's would be (trackMouse, a row drag, beginDrag and dragFromPress, a slider, a split
// divider).  UXWindow.dispatchMouse clears it when the press is done, so a path that was not used up can
// never steer a later, real drag.  With no path set every step is the platform's, as before.
#define UX_SCRIPT_STEPS 256
#define UX_SCRIPT_MOVE 1
#define UX_SCRIPT_HOLD 2
#define UX_SCRIPT_RELEASE 3
u8 gUXScriptKind[UX_SCRIPT_STEPS];
i32 gUXScriptX[UX_SCRIPT_STEPS];
i32 gUXScriptY[UX_SCRIPT_STEPS];
i32 gUXScriptCount;
i32 gUXScriptHead;
u16 gUXScriptMods;

void uxScriptAdd(u8 kind, i32 x, i32 y)
    {
    if (gUXScriptCount < (i32)UX_SCRIPT_STEPS)
        {
        gUXScriptKind[gUXScriptCount] = kind;
        gUXScriptX[gUXScriptCount] = x;
        gUXScriptY[gUXScriptCount] = y;
        gUXScriptCount = gUXScriptCount + (i32)1;
        }
    }
void uxScriptClear(void)
    {
    gUXScriptCount = (i32)0;
    gUXScriptHead = (i32)0;
    gUXScriptMods = (u16)0;
    }
bool uxScriptSet(void)
    {
    return gUXScriptCount > (i32)0;
    }
// One step of a scripted path, for a driver's trackDragStep (within 0) or trackDragStepWithin (within > 0):
// -1 when no path is set (the driver steps the platform's pointer); else 1 for a move (x, y filled in, in
// the press's terms as the drivers give them), 2 when the press is held still past `within` (a hold step;
// a plain step passes over it), 0 for the release, and 0 again once the path is used up.
i32 uxScriptedDragStep(i32* x, i32* y, i32 within)
    {
    if (!uxScriptSet())
        {
        return (i32)-1;
        }
    while (gUXScriptHead < gUXScriptCount)
        {
        u8 k = gUXScriptKind[gUXScriptHead];
        i32 sx = gUXScriptX[gUXScriptHead];
        i32 sy = gUXScriptY[gUXScriptHead];
        gUXScriptHead = gUXScriptHead + (i32)1;
        if (k == (u8)UX_SCRIPT_HOLD)
            {
            if (within > (i32)0)
                {
                return (i32)2; // the press stayed where it was for as long as was asked
                }
            continue;
            }
        x[0] = sx + gUXDragDX;
        y[0] = sy + gUXDragDY;
        gUXModifiers = gUXScriptMods;
        return k == (u8)UX_SCRIPT_RELEASE ? (i32)0 : (i32)1;
        }
    return (i32)0; // used up: let go where it last was
    }
