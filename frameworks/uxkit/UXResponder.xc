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
