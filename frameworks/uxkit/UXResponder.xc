// UXResponder.xc — the responder chain.
//
// AppKit walks the chain by asking `respondsToSelector:`.  xtc has no reflection,
// no selectors and no message forwarding — and it does not need them.  Instead the
// base class's handlers FORWARD to the next responder, and a subclass consumes an
// event simply by overriding and not calling super.
//
// That is better defined than AppKit's version: the chain is explicit and the
// compiler checks it, rather than it being probed at run time.
//
//     view -> superview -> ... -> contentView -> window -> application
//
// NOTE on `self.`: every call to a method that a subclass may override is written
// `self.method()`, never bare `method()`.  A bare self-call is currently
// devirtualised by xtc (see spikes/XTC-BUGS.md, bug B) and would silently run the
// BASE implementation — which for a responder chain means events vanishing.  The
// discipline stays correct once the compiler fix lands.

#import "UXEvent.xc"

// The Edit menu's commands go to the responder that has the keyboard and up the chain from it: its
// role names ("copy", "cut", "paste", "selectAll", "delete", "undo", "redo").
bool uxIsEditRole(u8* r)
    {
    if (r == (u8*)0 || r[0] == (u8)0)
        {
        return false;
        }
    u8* names[7];
    names[0] = (u8*)"copy";
    names[1] = (u8*)"cut";
    names[2] = (u8*)"paste";
    names[3] = (u8*)"selectAll";
    names[4] = (u8*)"delete";
    names[5] = (u8*)"undo";
    names[6] = (u8*)"redo";
    for (i32 k = (i32)0; k < (i32)7; k = k + (i32)1)
        {
        u8* n = names[k];
        i32 i = (i32)0;
        while (n[i] != (u8)0 && r[i] == n[i])
            {
            i = i + (i32)1;
            }
        if (n[i] == (u8)0 && r[i] == (u8)0)
            {
            return true;
            }
        }
    return false;
    }
// Set by UXApplication: an Edit role offered to the key window's responder chain (perform, or only ask
// whether it would be taken), and told when what has the keyboard changes (the Edit items revalidate).
callback gUXEditRoleFn bool(u8* role, bool perform);
// Set by UXApplication: a window role ("minimize", "zoom", "front", "hide", "hideOthers", "showAll",
// "fullscreen", "toggleToolbar") carried
// out on the app's windows, for a menu item with no action of its own on a backend that does not do it
// natively.  Returns whether the role was carried out (false: "hideOthers", which only macOS has).
callback gUXWindowRoleFn bool(u8* role);
bool uxIsWindowRole(u8* r)
    {
    if (r == (u8*)0 || r[0] == (u8)0)
        {
        return false;
        }
    u8* names[8];
    names[0] = (u8*)"minimize";
    names[1] = (u8*)"zoom";
    names[2] = (u8*)"front";
    names[3] = (u8*)"hide";
    names[4] = (u8*)"hideOthers";
    names[5] = (u8*)"showAll";
    names[6] = (u8*)"fullscreen";    // Enter / Exit Full Screen
    names[7] = (u8*)"toggleToolbar"; // Hide / Show Toolbar
    for (i32 k = (i32)0; k < (i32)8; k = k + (i32)1)
        {
        u8* n = names[k];
        i32 i = (i32)0;
        while (n[i] != (u8)0 && r[i] == n[i])
            {
            i = i + (i32)1;
            }
        if (n[i] == (u8)0 && r[i] == (u8)0)
            {
            return true;
            }
        }
    return false;
    }
callback gUXEditStateFn void(void);


class UXResponder
    {
    weak : UXResponder* nextResponder; // weak: a responder never owns the next one

    void init(void)
        {
        nextResponder = (UXResponder*)0;
        }

    void setNextResponder(UXResponder* r)
        {
        nextResponder = r;
        }

    // ---- default handlers: "not mine — pass it on" -------------------------
    // Override to consume.  Call super to consume AND keep passing it up.

    void mouseDown(UXEvent* e)
        {
        if (nextResponder != (UXResponder*)0)
            {
            nextResponder.mouseDown(e);
            }
        }
    void mouseUp(UXEvent* e)
        {
        if (nextResponder != (UXResponder*)0)
            {
            nextResponder.mouseUp(e);
            }
        }
    void mouseDragged(UXEvent* e)
        {
        if (nextResponder != (UXResponder*)0)
            {
            nextResponder.mouseDragged(e);
            }
        }
    // The wheel climbs to the first responder that scrolls — a row/cell passes it up to its table.
    void scrollWheel(UXEvent* e)
        {
        if (nextResponder != (UXResponder*)0)
            {
            nextResponder.scrollWheel(e);
            }
        }
    // A long press: how long a press followed with trackMouse must stay still before mouseHeld; 0
    // (the default) asks for none.
    i32 holdDelay(void)
        {
        return (i32)0;
        }
    // The press followed with trackMouse stayed within a few pixels of where it went down for
    // holdDelay() ms, button still held.  Once a press; the drag goes on after it.
    void mouseHeld(UXEvent* e)
        {
        }
    // A pinch (e.a = the change in scale, in thousandths).  Like the wheel, it goes to the view
    // under the pointer and climbs from there.
    void magnify(UXEvent* e)
        {
        if (nextResponder != (UXResponder*)0)
            {
            nextResponder.magnify(e);
            }
        }
    // The pointer moved with no button down.  Like scrollWheel, it acts on what the pointer is
    // OVER (the toolkit hit-tests it), so it climbs from that view up — hover highlighting.
    void mouseMoved(UXEvent* e)
        {
        if (nextResponder != (UXResponder*)0)
            {
            nextResponder.mouseMoved(e);
            }
        }
    // The pointer has left this view: the last move was over it, this one is over another.  A
    // view that lit something on mouseMoved puts it out here.  Unlike mouseMoved it does not climb:
    // each view hears of its own leaving.
    void mouseExited(UXEvent* e)
        {
        }
    // The secondary (right) button.  Like mouseDown, but its own handler: a view opens a context
    // menu here and selects on mouseDown, and the two must not be confused.
    void rightMouseDown(UXEvent* e)
        {
        if (nextResponder != (UXResponder*)0)
            {
            nextResponder.rightMouseDown(e);
            }
        }
    // The middle button (or any past the second), like rightMouseDown: a view that orbits or pans on
    // it overrides this.  Calling trackMouse(e) from here follows the drag, as from mouseDown.
    void otherMouseDown(UXEvent* e)
        {
        if (nextResponder != (UXResponder*)0)
            {
            nextResponder.otherMouseDown(e);
            }
        }
    // ---- the Edit menu -------------------------------------------------------
    // An Edit menu command ("copy", "cut", "paste", "selectAll", "delete", "undo", "redo") while this
    // responder has the keyboard, or is on the chain above the one that has: true when it carried it
    // out.  The command goes to the first responder, then up the chain (the superviews, the window, the
    // application) until one takes it.  A native text field or text view carries its own out.
    bool performEditRole(u8* role)
        {
        return false;
        }
    // Whether this responder would take the command now (the menu item is enabled when one on the
    // chain says yes): Copy with something selected, Paste with something to paste.
    bool validateEditRole(u8* role)
        {
        return false;
        }
    // Tells the menus that what this responder would take has changed (a selection made or cleared,
    // something copied): the Edit items revalidate.  Changing what has the keyboard does this already.
    void editStateChanged(void)
        {
        if (gUXEditStateFn)
            {
            gUXEditStateFn();
            }
        }
    // The chain from r up, asked in turn: the first that takes (or would take) the role.
    static bool editRoleFrom(UXResponder* r, u8* role, bool perform)
        {
        UXResponder* at = r;
        i32 guard = (i32)0;
        while (at != (UXResponder*)0 && guard < (i32)4096)
            {
            if (perform ? at.performEditRole(role) : at.validateEditRole(role))
                {
                return true;
                }
            at = at.nextResponder;
            guard = guard + (i32)1;
            }
        return false;
        }

    // ---- first responder ---------------------------------------------------
    // Can I take the keyboard?  A view says yes by overriding this (UXTextField does).
    bool acceptsFirstResponder(void)
        {
        return false;
        }
    // Having the keyboard, do I take Tab myself (a spreadsheet moving to the next cell), rather than
    // the window moving on to the next control?  Control-Tab still moves on.
    bool takesTabKey(void)
        {
        return false;
        }

    // Told that I now have / no longer have the keyboard.  Returning false REFUSES —
    // which is how a text field with invalid contents can decline to give up focus.
    bool becomeFirstResponder(void)
        {
        return true;
        }
    bool resignFirstResponder(void)
        {
        return true;
        }

    // Asked by the window before keyDown, when this is its first responder: true takes the key (keyDown is
    // not called).  A view whose delegate may take keys first (UXTableView's tableKey) answers here, so the
    // delegate comes before a subclass's keyDown.  Nothing by default.
    bool keyPreview(UXEvent* e)
        {
        return false;
        }
    void keyDown(UXEvent* e)
        {
        if (nextResponder != (UXResponder*)0)
            {
            nextResponder.keyDown(e);
            }
        }
    // A key released, to the first responder as keyDown is.
    void keyUp(UXEvent* e)
        {
        if (nextResponder != (UXResponder*)0)
            {
            nextResponder.keyUp(e);
            }
        }
    }
