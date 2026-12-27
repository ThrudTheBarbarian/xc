// UXView.xc — a view IS a GEM object.
//
// The view does not own a rectangle and a list of children; it owns an INDEX into
// an UXViewTree, and the OBJECT at that index is the truth.  Geometry, hierarchy,
// visibility and state all live in the OBJECT, because that is what the AES reads.
//
// A plain container is a G_IBOX (invisible).  A view that draws is a G_USERDEF,
// and the AES calls back into drawRect through objc_set_userdraw.  Standard
// controls are their real GEM types (G_BUTTON, G_FIELD, ...) and GEM draws them —
// they cost us nothing.

#import "Array.xc"
#import "UXGem.xc"
#import "UXGeometry.xc"
#import "UXResponder.xc"
#import "UXViewTree.xc"
#import "UXGraphics.xc"
#import "UXImage.xc"   // UXGLView.snapshot
#import "UXString.xc"  // UXStr.dup: the accessibility strings are the view's own copies
#import "UXDragSession.xc" // the drop-target methods (dropUpdated, dropPerform)

// A view in tree t (at index) was hidden or disabled: the application tells the window that owns t, which
// moves its keyboard on if the keyboard was in that view or under it (UXWindow.keyViewGone).  A hook,
// because a view must not know what a window is (that import would be a cycle).
callback gUXKeyViewGoneFn void(UXViewTree* t, u32 index);
// The keyboard on from the view in tree t at index to the next view that takes it (back, to the one before),
// as Tab moves it: for a native view that has the platform's keyboard (a text view's Tab), which the
// window may not know has it (UXWindow.moveFocusFrom).
callback gUXMoveFocusFromFn void(UXViewTree* t, u32 index, bool forward);

// ---- accessibility: what a screen reader is told about a view --------------------------------
// A role says what a view is.  UX_ROLE_AUTO (0): what its kind says (a native button is a button,
// and a drawn view with a label reads as text).
#define UX_ROLE_AUTO 0
#define UX_ROLE_BUTTON 1
#define UX_ROLE_TEXT 2
#define UX_ROLE_IMAGE 3
#define UX_ROLE_HEADING 4
#define UX_ROLE_ALERT 5   // a warning the user must not miss: read out when it appears or changes
#define UX_ROLE_GROUP 6
#define UX_ROLE_CUSTOM 7  // a drawn control of the app's own: its roleDescription says what it is

// One thing a screen reader can land on: a view, or a part of a drawn view (a token, a cell).
// Frames are in window coordinates, top-down.  node is the view's tree node, or -1 for a part.
class UXAccItem
    {
    i32 node;
    i32 x;
    i32 y;
    i32 w;
    i32 h;
    i32 role;
    u8* label;
    u8* hint;
    u8* value;
    u8* roleDescription; // UX_ROLE_CUSTOM's words ("token"), else 0
    u8* text;            // the view's accessibilityText: a drawn element's words when it has no label
    i32 kind;            // the view's UXKind (a part: 0), for a backend that names roles from it
    bool hidden;         // a view left out (setAccessibilityHidden, or a label that names a field): a
                         // native control's node is hidden from the platform's tree, nothing else is made
    bool ownsLabel;      // label was made for the item (a part's words): it goes with the item
    // A part whose words were built for it: the item frees them.
    static UXAccItem* withWords(i32 role, u8* words, i32 x, i32 y, i32 w, i32 h)
        {
        UXAccItem* it = UXAccItem.make(role, words, x, y, w, h);
        it.ownsLabel = true;
        return it;
        }
    void dealloc(void)
        {
        if (ownsLabel && label != (u8*)0)
            {
            free((pointer)label);
            }
        }
    static UXAccItem* make(i32 role, u8* label, i32 x, i32 y, i32 w, i32 h)
        {
        UXAccItem* it = new UXAccItem();
        it.node = (i32)-1;
        it.role = role;
        it.label = label;
        it.x = x;
        it.y = y;
        it.w = w;
        it.h = h;
        return it;
        }
    }

// Raised by setNeedsDisplay, lowered by the run loop after it repaints.
bool gNeedsDisplay;

// UXView.trackMouse's work, installed by UXApplication (which can reach the driver and repaint):
// the view and the press, as pointers.  0 until an application exists.
typedef void uxTrackMouse_t(pointer view, pointer press);
uxTrackMouse_t* gUXTrackMouse;
// UXView.beginDrag's work, installed by UXApplication: the view, the drag's source, the operations it
// allows, the point it starts from (window content), and whether to wait for the press to move past
// UX_DRAG_THRESHOLD first.  Answers whether a drag ran.  0 until an application exists.
typedef i32 uxBeginDrag_t(pointer view, pointer source, i32 ops, pointer image, i32 x, i32 y, i32 wait);
uxBeginDrag_t* gUXBeginDrag;

// A tooltip region: words shown when the pointer rests over a rectangle.  A view gives its own in its
// own coordinates (toolTipRegions); the window turns them into window coordinates, clipped to what
// is visible, before handing the list to the backend (UXViewDriver.toolTipsSync).  node is the view's
// slot in its tree, so a backend can give a native control its own tooltip instead of a region.
class UXToolTipRegion
    {
    i32 node;
    i32 x;
    i32 y;
    i32 w;
    i32 h;
    u8* text; // not owned: the view keeps it
    static UXToolTipRegion* make(i32 x, i32 y, i32 w, i32 h, u8* text)
        {
        UXToolTipRegion* r = new UXToolTipRegion();
        r.node = (i32)-1;
        r.x = x;
        r.y = y;
        r.w = w;
        r.h = h;
        r.text = text;
        return r;
        }
    }
bool gUXToolTipsUsed; // some view has asked for a tooltip: windows collect them after each display pass

class UXView : UXResponder
    {
    weak : UXViewTree* owner; // the tree we live in (it holds us, so weak)
    u32 index;                // our slot in that tree (32 bits: a received page can make more than 65,535 views)
    weak : UXView* superview;
    Array* subviews;    // strong: a view owns its children
    i32 autoresizeMask; // springs & struts (UX_ANCHOR_* | UX_FLEX_*); 0 = pinned top-left
    callback onResized void(void); // called after the springs pass gives the view a new size (a JSON
                                   // form's root: its rules lay it out again); 0 = none
    bool ownSurface;    // paints in its own native surface where the backend can make one
    u8* accLabel;       // accessibility: what it is called (setAccessibilityLabel), 0 = the platform's own
    u8* accHint;        // ...what using it does
    u8* accValue;       // ...its value, read after the label
    u8* accRoleDesc;    // ...UX_ROLE_CUSTOM's description
    i32 accRole;        // UX_ROLE_*
    bool accHidden;     // left out of the accessibility tree (decoration)
    bool accLive;       // read out when it appears or its words change (UX_ROLE_ALERT is live too)
    u8* accSpoken;      // the words last read out for it, so a change is told once
    weak : UXView* accTitledBy; // the label that names it (UXView.setAccessibilityTitledBy), read as its label
    u8* tip;            // its tooltip (setToolTip), 0 = none
    i8 wantEnabled;     // setEnabled before the view had a tree: -1 not set, else 0/1, applied on attach
    i8 wantHidden;      // ...setHidden likewise
    UXRect wantFrame;   // the frame it was given while its parent had no tree, used when it is attached
    bool pendingAttach; // in a parent's subviews, waiting for that parent to be attached
    bool detached;      // taken out of its superview (removeFromSuperview): its tree slot stays, unused
    bool moving;        // being moved to another superview: not taken out of the window meanwhile

    void init(void)
        {
        super.init();
        owner = (UXViewTree*)0;
        index = (u32)0;
        superview = (UXView*)0;
        subviews = new Array();
        autoresizeMask = (i32)0;
        onResized = (callback void())0;
        ownSurface = false;
        wantEnabled = (i8)-1;
        wantHidden = (i8)-1;
        tip = (u8*)0;
        }

    // Ask this view to paint in its OWN SURFACE: its subtree is drawn as a layer that starts empty
    // (a clearRect in it erases only its own ink, never what is under it) and lands OVER a GL map.
    // On AppKit it is a transparency layer in the window's one 2-D pass; a backend without one
    // declines and draws the view inline, exactly as if this were never called.  So the call is
    // safe on every backend.
    //
    // Set it BEFORE the view is added to a parent: the choice becomes the view's KIND, and a
    // node's kind is fixed when it is appended.  A surface view tracks its frame the way a
    // custom-drawn view does, so it wants springs and struts like one.
    void setOwnSurface(bool on)
        {
        ownSurface = on;
        if (owner != (UXViewTree*)0)
            {
            owner.setPeerOf(index, (pointer)self); // the backend keys the surface on the view
            }
        }
    bool paintsInOwnSurface(void)
        {
        return ownSurface;
        }

    // The neutral kind this view realizes as.  Override in a subclass:
    //   UXButton -> UXKindButton, UXTextField -> UXKindField, a container -> UXKindBox.
    // The base is UXKindView: a custom-drawn view whose drawRect paints it — or UXKindSurface
    // when the view has asked to paint in its own surface.
    UXKind kind(void)
        {
        return ownSurface ? UXKindSurface : UXKindView;
        }

    // True while this view OWNS A GL CONTEXT and is therefore rendered by GL rather than
    // by drawRect.  False here, and true only on UXGLView after a context was made.
    //
    // The question is deliberately "does it own a context" and not "is it a GL view": a
    // backend with no GL (glKind() NONE) must still get a picture, and the way it gets one
    // is drawRect.  So a UXGLView on GEM draws its software fallback like any other view,
    // and the same view on a backend with a context skips drawRect entirely.  ux_userdraw
    // is where that is decided, so the two renderers can never both run.
    bool ownsGL(void)
        {
        return false;
        }

    // Attach to a tree, creating the backing object.  Called by the tree/window, not by
    // app code.
    void attachTo(UXViewTree* t, UXRect frame)
        {
        owner = t;
        index = t.append((i32)self.kind(), frame, self);
        self.applyWantedState();
        self.attachPendingSubviews();
        if (ownSurface)
            {
            // The backend keys the native surface on the view, so a surface view registers its
            // peer here the way a control does when it sets an action — and it must, because set
            // before the view was attached the peer was set on the previous (absent) tree.
            t.setPeerOf(index, (pointer)self);
            }
        }

    // Attach to an OBJECT that ALREADY exists — the .rsc path.  The resource
    // supplied the type, the frame, the flags and the state; we supply behaviour.
    void adoptObject(UXViewTree* t, u32 i)
        {
        owner = t;
        index = i;
        t.bind(i, self);
        self.applyWantedState(); // only what the app set before: the resource's state stands otherwise
        self.attachPendingSubviews();
        }
    // Subviews added while this view had no tree, attached under it now that it has one (each brings
    // its own pending subviews with it), so a whole subtree can be built before it is put in a window.
    void attachPendingSubviews(void)
        {
        for (u32 i = (u32)0; i < subviews.count(); i = i + (u32)1)
            {
            UXView* v = (UXView*)subviews.get(i);
            if (v.pendingAttach)
                {
                v.pendingAttach = false;
                if (v.owner == owner)
                    {
                    v.bindSubtree(true);
                    owner.setFrameOf(v.index, v.wantFrame); // moved here from elsewhere in this tree: its node comes along
                    }
                else
                    {
                    v.attachTo(owner, v.wantFrame);
                    }
                owner.addChild(index, v.index);
                }
            }
        }
    // What setEnabled and setHidden asked for before the view had a tree, now that it has one.
    void applyWantedState(void)
        {
        if (wantEnabled >= (i8)0)
            {
            owner.setEnabledOf(index, wantEnabled != (i8)0);
            }
        if (wantHidden >= (i8)0)
            {
            owner.setHiddenOf(index, wantHidden != (i8)0);
            }
        wantEnabled = (i8)-1;
        wantHidden = (i8)-1;
        wantFrame = UXGeom.make((i32)0, (i32)0, (i32)0, (i32)0);
        pendingAttach = false;
        }

    // ---- geometry: the OBJECT is the truth ---------------------------------

    // A view with no tree has no frame.  `owner` is weak: it is nil before attachTo(),
    // and it BECOMES nil if the tree is released out from under us — so this is a guard
    // against a live hazard, not just against misuse.  (Without it, bounds() on an
    // unattached view is a null-receiver call: PC=0, PREFETCH-ABORT.)
    UXRect frame(void)
        {
        if (owner == (UXViewTree*)0)
            {
            return wantFrame; // not in a tree: the frame it was given (zero if none), used when attached
            }
        return owner.frameOf(index);
        }

    void setFrame(UXRect f)
        {
        if (owner == (UXViewTree*)0)
            {
            wantFrame = f;
            return;
            }
        UXRect old = owner.frameOf(index);
        owner.setFrameOf(index, f);
        self.setNeedsDisplay();
        if (old.w != f.w || old.h != f.h)
            {
            self.sizeChanged();
            }
        }

    // Called after my size changed while I am in a tree, however it changed: the app's setFrame, a
    // form's layout rules, or the springs pass of a window resize.  A view that lays its own parts out
    // from its size (a search field's border and typing field, a tab view's strip) overrides this to
    // lay them out again; without it they kept the size they were attached at.  A plain view does
    // nothing.
    void sizeChanged(void)
        {
        }

    // Bounds are the frame at the origin — drawRect works in bounds coordinates.
    UXRect bounds(void)
        {
        UXRect f = self.frame();
        return UXGeom.make((i32)0, (i32)0, f.w, f.h);
        }

    UXRect absoluteFrame(void)
        {
        if (owner == (UXViewTree*)0)
            {
            return UXGeom.make((i32)0, (i32)0, (i32)0, (i32)0);
            }
        return owner.absoluteFrame(index);
        }

    // ---- a scrolled document, for the window's hit test (UXScrollView overrides) ----
    // Where a NATIVE container owns a view's scroll offset, its document does not move in the tree, so
    // the window hit-tests the document again at the point plus that offset.  These say how far it
    // is scrolled (0: not, or the toolkit moves the document itself), the document's node, and whether
    // a point (window content) is over its viewport.  A plain view scrolls nothing.
    i32 hitScrollOffset(void)
        {
        return (i32)0;
        }
    i32 hitScrollDoc(void)
        {
        return (i32)-1;
        }
    bool hitScrollContains(i32 x, i32 y)
        {
        return UXGeom.contains(self.absoluteFrame(), x, y);
        }

    // ---- hierarchy ----------------------------------------------------------

    // The frame is passed in: a view has no tree — and so no frame — until it is
    // attached to one.
    //
    // A view that already has a node in this tree (it was moved: taken out of one view and added to
    // another) keeps that node, so the views inside it, linked under it, come with it.  Attaching it
    // again would give it a fresh, empty node and leave its own subviews behind under the old one,
    // where nothing draws them.  A view still in another view is moved, not linked twice.
    // A view with no tree yet takes subviews too: they are kept with their frames and attached under
    // it when it is attached, so a subtree can be built before it is put in a window.
    void addSubview(UXView* v, UXRect f)
        {
        if (v.superview != (UXView*)0)
            {
            v.moving = true;
            v.removeFromSuperview();
            v.moving = false;
            }
        v.detached = false;
        if (owner == (UXViewTree*)0)
            {
            v.wantFrame = f;
            v.pendingAttach = true;
            v.superview = self;
            v.setNextResponder(self);
            subviews.add(v);
            return;
            }
        if (v.owner == owner && owner != (UXViewTree*)0)
            {
            v.bindSubtree(true); // taken out before: the table holds it (and its subviews) again
            owner.addChild(index, v.index);
            owner.setFrameOf(v.index, f);
            owner.setHiddenOf(v.index, owner.hiddenOf(v.index)); // its native controls back on screen
            v.superview = self;
            v.setNextResponder(self);
            subviews.add(v);
            self.setNeedsDisplay();
            return;
            }
        v.attachTo(owner, f);
        owner.addChild(index, v.index);
        v.superview = self;
        v.setNextResponder(self); // the responder chain follows the views
        subviews.add(v);
        self.setNeedsDisplay();
        }

    // Detach from the tree AND from the parent's subview list.  Both halves
    // matter: addSubview does `subviews.add(v)`, so a removal that only
    // unhooked the tree left the parent holding a strong reference to a view
    // that is no longer in it — a leak, and worse, every walk over `subviews`
    // (drawing, the autoresize pass) then visits a view whose tree slot is
    // gone.
    void removeFromSuperview(void)
        {
        if (superview == (UXView*)0)
            {
            return;
            }
        UXView* p = superview;
        if (p.owner != (UXViewTree*)0 && !pendingAttach)
            {
            p.owner.removeChild(p.index, index);
            }
        pendingAttach = false;
        for (u32 i = (u32)0; i < p.subviews.count(); i = i + (u32)1)
            {
            if ((UXView* ?)p.subviews.get(i) == self)
                {
                p.subviews.removeAt(i);
                break;
                }
            }
        p.setNeedsDisplay();
        superview = (UXView*)0;
        detached = true;
        if (owner != (UXViewTree*)0 && !moving && gUXKeyViewGoneFn)
            {
            gUXKeyViewGoneFn(owner, index); // the keyboard does not stay in a view taken out of the window
            }
        if (!moving)
            {
            self.bindSubtree(false); // last: it may free this view
            }
        }
    // Freed: its place in the tree is given back to be used again (UXViewTree.recycle).  Its node is
    // already out of its parent's (removeFromSuperview, or the parent's own dealloc, which runs first),
    // and its subviews' nodes are taken out of it here, since a subview the app still holds keeps its
    // own place and must not stay under whatever comes to live in this one.  A tree being freed has
    // already cleared `owner` (weak), so a window's teardown gives nothing back.
    void dealloc(void)
        {
        if (owner == (UXViewTree*)0)
            {
            return;
            }
        for (u32 i = (u32)0; i < subviews.count(); i = i + (u32)1)
            {
            UXView* c = (UXView* ?)subviews.get(i);
            if (c != (UXView*)0 && !c.pendingAttach && c.owner == owner)
                {
                owner.removeChild(index, c.index);
                }
            }
        owner.recycle(index);
        }
    // The tree's table holds this view and the views inside it (on), or lets them go (off: taken out of
    // the window, see UXViewTree.unbind).  A view taken out and kept by the app is held by the app; put
    // back in the same tree, it is held by the table again.  Subviews first, this view last, since
    // letting it go may free it.
    void bindSubtree(bool on)
        {
        if (owner == (UXViewTree*)0)
            {
            return;
            }
        for (u32 i = (u32)0; i < subviews.count(); i = i + (u32)1)
            {
            UXView* c = (UXView* ?)subviews.get(i);
            if (c != (UXView*)0 && !c.pendingAttach && c.owner == owner)
                {
                c.bindSubtree(on);
                }
            }
        if (on)
            {
            owner.rebind(index, self);
            }
        else
            {
            owner.unbind(index);
            }
        }

    // Empty this view.  Removing children one at a time by index is the trap
    // here — the indices shift underneath — so each child is asked to detach
    // itself, which keeps the tree and the array in step by construction.  The
    // count guard is a backstop: a child whose superview is not us would
    // otherwise spin forever.
    void removeAllSubviews(void)
        {
        while (subviews.count() > (u16)0)
            {
            u16 before = subviews.count();
            ((UXView* ?)subviews.get((u32)0)).removeFromSuperview();
            if (subviews.count() >= before)
                {
                subviews.removeAt((u32)0);
                }
            }
        self.setNeedsDisplay();
        }

    // ---- visibility / state, straight through to the OBJECT ------------------

    // ---- rendering offscreen ----------------------------------------------------------------------
    // The view drawn at w x h into an image, with its drawn subviews, independent of any window: the
    // same whether it is shown, hidden, scrolled out of sight, covered, or in no window at all.  Each
    // view's own drawRect draws, through the backend's graphics aimed at a bitmap, so the picture is
    // what the window shows minus what the platform draws itself: a native control or text view
    // draws only what its drawRect draws (UXKit's stand-in where it has one, else nothing).  The
    // view is laid at w x h for the picture (its own frame; its subviews keep theirs) and put back.
    // Where the backend has no offscreen drawing, the window's own pixels when the view is shown at
    // that size, else nil.
    UXImage* renderAt(i32 w, i32 h)
        {
        if (w <= (i32)0 || h <= (i32)0 || gDriver == (UXViewDriver*)0)
            {
            return (UXImage*)0;
            }
        callback begin bool(i32 bw, i32 bh) = &gDriver.offscreenBegin;
        callback end bool(u32* out) = &gDriver.offscreenEnd;
        if (!begin) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return self.windowPicture(w, h);
            }
        if (!end)
            {
            return self.windowPicture(w, h);
            }
        bool attached = owner != (UXViewTree*)0;
        UXViewTree* own = (UXViewTree*)0;
        UXRect was = UXGeom.make((i32)0, (i32)0, (i32)0, (i32)0);
        if (!attached)
            {
            own = new UXViewTree(); // a tree of its own for the picture: a view in none has no frame
            self.attachTo(own, UXGeom.make((i32)0, (i32)0, (i32)w, (i32)h));
            }
        else
            {
            was = self.frame();
            if ((i32)was.w != w || (i32)was.h != h)
                {
                owner.setFrameOf(index, UXGeom.make(was.x, was.y, (i32)w, (i32)h));
                }
            }
        UXImage* im = (UXImage*)0;
        if (UXImage.sizeOK(w, h) && begin(w, h))
            {
            self.renderInto((i32)0, (i32)0, (i32)0, (i32)0, w, h);
            im = UXImage.make(w, h);
            if (!end(im.px)) // sizeOK above: make has its memory or the process has none
                {
                im = (UXImage*)0;
                }
            }
        if (!attached)
            {
            owner = (UXViewTree*)0;
            index = (u32)0;
            }
        else if ((i32)was.w != w || (i32)was.h != h)
            {
            owner.setFrameOf(index, was);
            }
        if (im == (UXImage*)0)
            {
            return self.windowPicture(w, h); // no offscreen bitmap here after all: the window's pixels
            }
        return im;
        }
    // This view at (ox, oy) in the bitmap, clipped to (cx, cy, cw, ch), then its shown subviews.
    void renderInto(i32 ox, i32 oy, i32 cx, i32 cy, i32 cw, i32 ch)
        {
        callback bind UXGraphics*(i32 x, i32 y, i32 w, i32 h, i32 kx, i32 ky, i32 kw, i32 kh) = &gDriver.offscreenBind;
        if (!bind)
            {
            return;
            }
        UXRect f = self.frame();
        i32 vw = (i32)f.w;
        i32 vh = (i32)f.h;
        // the clip: the view's own rect, within its parent's
        i32 x0 = ox > cx ? ox : cx;
        i32 y0 = oy > cy ? oy : cy;
        i32 x1 = ox + vw < cx + cw ? ox + vw : cx + cw;
        i32 y1 = oy + vh < cy + ch ? oy + vh : cy + ch;
        if (x1 <= x0 || y1 <= y0)
            {
            return;
            }
        UXGraphics* g = bind(ox, oy, vw, vh, x0, y0, x1 - x0, y1 - y0);
        if (g != (UXGraphics*)0)
            {
            self.drawRect(g, UXGeom.make((i32)0, (i32)0, (i32)vw, (i32)vh));
            }
        for (u32 i = (u32)0; i < subviews.count(); i = i + (u32)1)
            {
            UXView* s = (UXView* ?)subviews.get(i);
            if (s == (UXView*)0 || s.isHidden())
                {
                continue;
                }
            UXRect sf = s.frame();
            s.renderInto(ox + (i32)sf.x, oy + (i32)sf.y, x0, y0, x1 - x0, y1 - y0);
            }
        }
    // The window's pixels for the view, when it is shown at w x h: the fallback with no offscreen drawing.
    UXImage* windowPicture(i32 w, i32 h)
        {
        if (owner == (UXViewTree*)0 || owner.winHandle == (i32)0 || self.isHidden())
            {
            return (UXImage*)0;
            }
        UXRect r = self.absoluteFrame();
        if ((i32)r.w != w || (i32)r.h != h)
            {
            return (UXImage*)0;
            }
        UXImage* im = UXImage.make(w, h);
        if (im == (UXImage*)0)
            {
            return (UXImage*)0;
            }
        owner.flush(); // the pending display pass first: the picture shows what the screen will
        if (gDriver.windowSnapshot(owner.winHandle, (i32)r.x, (i32)r.y, w, h, im.px) == (i32)0)
            {
            return (UXImage*)0;
            }
        return im;
        }

    // Shown unless set otherwise; like setEnabled, kept until the view is attached when it has no tree.
    bool isHidden(void)
        {
        if (owner == (UXViewTree*)0)
            {
            return wantHidden == (i8)1;
            }
        return owner.hiddenOf(index);
        }
    void setHidden(bool h)
        {
        if (owner == (UXViewTree*)0)
            {
            wantHidden = h ? (i8)1 : (i8)0;
            return;
            }
        bool was = owner.hiddenOf(index);
        owner.setHiddenOf(index, h);
        self.setNeedsDisplay();
        if (was != h && superview != (UXView*)0)
            {
            superview.subviewDidChangeHidden(self);
            }
        if (h && !was && gUXKeyViewGoneFn)
            {
            gUXKeyViewGoneFn(owner, index); // the keyboard does not stay in a view no one can see
            }
        }
    // One of this view's subviews was hidden or shown.  A container that lays its subviews out (a
    // stack, where a hidden view takes no room) lays them out again.
    void subviewDidChangeHidden(UXView* v)
        {
        }
    // The window's keyboard (its first responder) moved, and this view holds the old responder, the
    // new one (now, 0 for none), or both: it is one of them or above one.  Each such view hears it
    // once per move, from UXWindow.makeFirstResponder or a platform's own focus moving into a native
    // field.  A container that tracks which of its children the user is in (a document's parts)
    // finds now's place under it here; a click into a child takes the keyboard without the
    // container's knowing otherwise.
    void keyboardMovedWithin(UXResponder* now)
        {
        }

    // ---- accessibility ---------------------------------------------------------------------------
    // What a screen reader says for the view.  A native control already has its own (a button's
    // title); these add to it or replace it.  A drawn view is read only when it has a label, a role or
    // parts (accessibilityItems).  The strings are copied.
    void setAccessibilityLabel(u8* s)
        {
        accLabel = UXView.accCopy(accLabel, s);
        }
    void setAccessibilityHint(u8* s)
        {
        accHint = UXView.accCopy(accHint, s);
        }
    void setAccessibilityValue(u8* s)
        {
        accValue = UXView.accCopy(accValue, s);
        }
    void setAccessibilityRole(i32 role)
        {
        accRole = role;
        }
    // UX_ROLE_CUSTOM with the words for it ("security badge")
    void setAccessibilityRoleDescription(u8* s)
        {
        accRoleDesc = UXView.accCopy(accRoleDesc, s);
        accRole = (i32)UX_ROLE_CUSTOM;
        }
    void setAccessibilityHidden(bool h)
        {
        accHidden = h;
        }
    // A live region: its label and value are read out when it appears and whenever they change.
    void setAccessibilityLive(bool on)
        {
        accLive = on;
        }
    bool isAccessibilityLive(void)
        {
        return accLive || accRole == (i32)UX_ROLE_ALERT;
        }
    u8* accessibilityLabel(void)
        {
        return accLabel;
        }
    // The words it reads as: its label (a control's title when it has none, UXControl)
    u8* accessibilityText(void)
        {
        return accLabel;
        }
    // Named by `label` (a UXLabel before a field): read with the label's words, and the label is no
    // longer read as a separate element, so the name is not said twice.  The field's own accessibility
    // label, if it has one, wins.
    void setAccessibilityTitledBy(UXView* label)
        {
        accTitledBy = label;
        if (label != (UXView*)0)
            {
            label.accHidden = true;
            }
        }
    // true where the backend shows the view's children itself (a native table's rows): the window
    // does not walk them, and the backend exposes them its own way.
    bool accessibilityOwnsChildren(void)
        {
        return false;
        }
    // The height this view wants at width w, when that depends on the width (a token field's lines of
    // chips, a banner's wrapped words); 0 when it does not (a form then keeps its natural height).
    i32 preferredHeightFor(i32 w)
        {
        return (i32)0;
        }
    // The parts of a drawn view a screen reader can land on one at a time, in window coordinates
    // (a token field's chips, a drawn table's cells).  None by default.
    void accessibilityItems(Array* out)
        {
        }
    static u8* accCopy(u8* old, u8* s)
        {
        if (old != (u8*)0)
            {
            free((pointer)old);
            }
        return s != (u8*)0 ? UXStr.dup(s) : (u8*)0;
        }

    // ---- tooltips -----------------------------------------------------------------------------------
    // Words shown when the pointer rests over the view, in the platform's own tooltip: a native control
    // gets its own (NSView, a Win32 tooltip tool, GTK's tooltip-text, a web element's title, Android's
    // tooltip text); a drawn view gets a tooltip region of the window's drawing surface, which the
    // platform shows after its usual delay.  nil clears it.  Set before the view is in a tree, it is
    // kept and shown once the view is attached.  iOS shows none.
    void setToolTip(u8* text)
        {
        tip = UXView.accCopy(tip, text != (u8*)0 && text[0] != (u8)0 ? text : (u8*)0);
        if (tip != (u8*)0)
            {
            gUXToolTipsUsed = true;
            }
        self.toolTipsChanged();
        }
    u8* toolTip(void)
        {
        return tip;
        }
    // The tooltips this view shows, in its own coordinates: one over the whole view by default, when it
    // has one.  A view with parts that each say something (a bar's items) adds a region per part.
    void toolTipRegions(Array* out)
        {
        if (tip != (u8*)0)
            {
            UXRect b = self.bounds();
            out.add(UXToolTipRegion.make((i32)0, (i32)0, (i32)b.w, (i32)b.h, tip));
            }
        }
    // A view whose regions changed (its tip, or its parts moved) says so here: the window collects
    // them again on its next display pass.
    void toolTipsChanged(void)
        {
        if (owner != (UXViewTree*)0)
            {
            self.setNeedsDisplay();
            }
        }

    // ---- a drop target ------------------------------------------------------------------------------
    // A drag (a row of one of the app's tables, files from the Finder or Explorer) is over this view at
    // (x, y), in its own coordinates: the operation it would do with it (UX_DRAG_COPY, UX_DRAG_MOVE,
    // UX_DRAG_LINK), or UX_DRAG_NONE to let the view under it, and then the application, have it.  It is
    // asked again as the pointer moves, so a view can show where the drop would land.  The session says
    // what the drag offers (s.offers, s.types); its data is fetched only on the drop.
    i32 dropUpdated(UXDragSession* s, i32 x, i32 y)
        {
        return (i32)UX_DRAG_NONE;
        }
    // The drag left this view (or was dropped elsewhere, or let go): take down any marker it showed.
    void dropExited(UXDragSession* s)
        {
        }
    // The drag was let go over this view, which said it would take it: s.pasteboardForDrop() has the
    // data, every type the drag offers.  Whether the view took it.
    bool dropPerform(UXDragSession* s, i32 x, i32 y)
        {
        return false;
        }

    // Enabled unless set otherwise.  Before the view is in a tree the state is kept and applied when it
    // is attached, so a control can be set up disabled before it is added.
    bool isEnabled(void)
        {
        if (owner == (UXViewTree*)0)
            {
            return wantEnabled != (i8)0;
            }
        return owner.enabledOf(index);
        }
    void setEnabled(bool e)
        {
        if (owner == (UXViewTree*)0)
            {
            wantEnabled = e ? (i8)1 : (i8)0;
            return;
            }
        bool was = owner.enabledOf(index);
        owner.setEnabledOf(index, e);
        self.setNeedsDisplay();
        if (!e && was && gUXKeyViewGoneFn)
            {
            gUXKeyViewGoneFn(owner, index);
            }
        }

    // Where the keyboard goes when this view is given it: itself.  A composite control whose editing
    // part is a child (a token field's or a search field's text field, a duration field's number)
    // answers that child, so makeFirstResponder on the composite lands in the part that types.
    UXView* keyFocusTarget(void)
        {
        return self;
        }
    // Where the keyboard goes when this view is pressed at (x, y), in its own coordinates: where
    // keyFocusTarget says.  A composite's drawn part answers its editing child for a press on its own
    // area (a token field's space past its tokens, a search field's magnifier) and itself where the
    // press acts on what is drawn there (a token), so a press anywhere in the control that is not on
    // something of its own puts the keyboard where the user types, as the platforms do.
    UXView* keyFocusTargetAt(i32 x, i32 y)
        {
        return self.keyFocusTarget();
        }

    // Whether the keys here go to a native control of the view's own (a native text view), which takes
    // the platform's focus itself, rather than to the window for the toolkit to deliver.
    bool keyboardIsNative(void)
        {
        return false;
        }

    // Whether the view is in its window's interface: in a tree, and neither it nor any view above it was
    // removed from its superview.  A removed view keeps its slot in the tree's table, unused.
    bool isInWindow(void)
        {
        if (owner == (UXViewTree*)0)
            {
            return false;
            }
        i32 guard = (i32)0;
        for (UXView* a = self; a != (UXView*)0 && guard < (i32)65536; a = a.superview)
            {
            if (a.detached)
                {
                return false;
                }
            guard = guard + (i32)1;
            }
        return true;
        }

    // Whether the keyboard can come here now.  The view takes it (acceptsFirstResponder), is enabled,
    // is in its window (isInWindow), and neither it nor any view above it is hidden.  Tab and Shift-Tab stop
    // only at such views, so a hidden row of a form, or a field in a hidden pane, is passed over, and
    // a disabled field is too.  A view with no size still counts: a hidden one is hidden, and a view
    // can be laid out after it takes the keyboard.
    bool canBecomeKeyView(void)
        {
        if (!self.isInWindow() || !self.acceptsFirstResponder() || !self.isEnabled())
            {
            return false;
            }
        for (UXView* a = self; a != (UXView*)0; a = a.superview)
            {
            if (a.isHidden())
                {
                return false;
                }
            }
        return true;
        }

    // Springs & struts: which edges this view stays glued to, and which dimensions it may stretch,
    // as its window resizes (UX_ANCHOR_* | UX_FLEX_*).  A native-resize backend (AppKit) tracks the
    // frame LIVE during a drag; a backend without native autoresizing gets the SAME behaviour from
    // resizeSubviews below.  Stored here (for the neutral layout) AND handed to the driver (for the
    // native one).  Set after attach.
    void setAutoresizeMask(i32 mask)
        {
        autoresizeMask = mask;
        if (owner != (UXViewTree*)0)
            {
            owner.setAutoresizeOf(index, mask);
            }
        }

    // One axis of the springs & struts solve, as two value-returning halves (xtc dislikes `&` on a
    // local passed to a static method).  A child at `pos`/`size` in a parent that went from `oldP` to
    // `newP`: flexible springs share the delta (proportional when both the leading margin and the size
    // flex); an all-fixed child stays pinned to the leading edge and the trailing margin absorbs it.
    static i32 springPos(i32 pos, i32 size, i32 oldP, i32 newP, bool leadFlex, bool sizeFlex)
        {
        i32 delta = newP - oldP;
        if (leadFlex && sizeFlex)
            {
            i32 total = pos + size;
            if (total <= (i32)0)
                {
                total = (i32)1;
                }
            return pos + delta * pos / total;
            }
        if (leadFlex)
            {
            return pos + delta;
            }
        return pos; // fixed leading margin
        }
    static i32 springSize(i32 pos, i32 size, i32 oldP, i32 newP, bool leadFlex, bool sizeFlex)
        {
        i32 delta = newP - oldP;
        i32 nSize = size;
        if (leadFlex && sizeFlex)
            {
            i32 total = pos + size;
            if (total <= (i32)0)
                {
                total = (i32)1;
                }
            nSize = size + (delta - delta * pos / total);
            }
        else if (sizeFlex)
            {
            nSize = size + delta;
            }
        if (nSize < (i32)0)
            {
            nSize = (i32)0;
            }
        return nSize;
        }

    // Reposition my subviews for a change in MY content size, per each child's mask, and recurse so a
    // nested layout follows.  A backend without native autoresizing calls this on resize (UXWindow);
    // a native one does it itself and skips this.  Reads the mask flags exactly as the AppKit driver
    // maps them, so both backends lay a masked view out the same way.
    void resizeSubviews(i32 oldW, i32 oldH, i32 newW, i32 newH)
        {
        UXRect f = UXGeom.zero(); // pinned at function scope (xtc requires it for a struct local)
        for (Object* o in subviews)
            {
            UXView* c = (UXView* ?)o;
            if (c != (UXView*)0)
                {
                i32 m = c.autoresizeMask;
                f = c.frame();
                bool hLead = (m & (i32)UX_ANCHOR_RIGHT) != (i32)0 && (m & (i32)UX_ANCHOR_LEFT) == (i32)0;
                bool hSize = (m & (i32)UX_FLEX_WIDTH) != (i32)0 || ((m & (i32)UX_ANCHOR_LEFT) != (i32)0 && (m & (i32)UX_ANCHOR_RIGHT) != (i32)0);
                bool vLead = (m & (i32)UX_ANCHOR_BOTTOM) != (i32)0 && (m & (i32)UX_ANCHOR_TOP) == (i32)0;
                bool vSize = (m & (i32)UX_FLEX_HEIGHT) != (i32)0 || ((m & (i32)UX_ANCHOR_TOP) != (i32)0 && (m & (i32)UX_ANCHOR_BOTTOM) != (i32)0);
                i32 nx = UXView.springPos((i32)f.x, (i32)f.w, oldW, newW, hLead, hSize);
                i32 nw = UXView.springSize((i32)f.x, (i32)f.w, oldW, newW, hLead, hSize);
                i32 ny = UXView.springPos((i32)f.y, (i32)f.h, oldH, newH, vLead, vSize);
                i32 nh = UXView.springSize((i32)f.y, (i32)f.h, oldH, newH, vLead, vSize);
                i32 cOldW = (i32)f.w;
                i32 cOldH = (i32)f.h;
                // Where the driver autoresizes NATIVELY (AppKit: real NSView masks), leave its
                // controls alone — but a CUSTOM-DRAWN view has no NSView to track, so its frame is
                // ours to update or it never changes size at all.  That is not cosmetic: drawRect
                // works in bounds(), so a view that lays its own content out (wrapped text) was
                // still using the width it was born with.  A GL view is the same: its surface is the
                // driver's, not an NSView AppKit resizes, so a stretching map kept its old size and its
                // old drawable.  A scroll view is the same again: the driver places its native
                // container from the toolkit's frame at every pass, and what it holds is laid out from
                // that frame, so a scroll view left at its old size put its container back there and
                // an app fitting a document to its width read the old one.  Recurse either way — a
                // native control can hold custom views.
                if (!gDriver.driverAutoresizes() || c.kind() == UXKindView || c.kind() == UXKindSurface ||
                    c.kind() == UXKindGLView || c.kind() == UXKindScroll)
                    {
                    c.setFrame(UXGeom.make((i32)nx, (i32)ny, (i32)nw, (i32)nh));
                    }
                c.resizeSubviews(cOldW, cOldH, nw, nh);
                // a view that lays itself out by rules (a JSON form's root) does so for its new size,
                // after the springs, so the rules have the last word
                if (c.onResized && (nw != cOldW || nh != cOldH) && (i32)c.frame().w == nw && (i32)c.frame().h == nh)
                    {
                    c.onResized();
                    }
                }
            }
        }

    // ---- drawing -------------------------------------------------------------

    // Override this.  It is called BY THE AES, during objc_draw's own traversal,
    // inside the AES's clip — see objc_set_userdraw.  `dirty` is the part of the view
    // this paint will show, in the view's own coordinates: the whole view, or less
    // where the backend knows its clip (Win32's scroll containers).  Draw at least that;
    // a view of many items can skip the ones outside it.
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        }

    // Mark dirty.  Draws NOTHING: it records a RECT on the tree, and the run loop
    // repaints once per iteration.
    //
    // The rect matters.  A global "something changed" flag repaints the WHOLE WINDOW,
    // which is invisible for a button and exactly backwards for a text editor: one
    // character typed would redraw every view and damage the entire window.  A table
    // scrolling a single row would repaint the world.
    //
    // The rect goes on the TREE, not on a window: UXView already holds its tree, and
    // an UXView -> UXWindow import would be a cycle.  gNeedsDisplay survives as the
    // cheap "is ANY window dirty?" test the run loop checks first.
    void setNeedsDisplay(void)
        {
        self.setNeedsDisplayInRect(self.absoluteFrame());
        }

    // Redraw only part of me — what a text view does when one line changes.
    // `abs` is in ABSOLUTE (screen) coordinates, as absoluteFrame() returns.
    void setNeedsDisplayInRect(UXRect abs)
        {
        if (owner != (UXViewTree*)0)
            {
            owner.markDirty(abs);
            }
        gNeedsDisplay = true;
        }

    // Follow a press to its release, called from mouseDown: the view's mouseDragged gets each move and
    // its mouseUp the release, in the press's coordinates, with a repaint after each move.  On the
    // desktops the drag is followed here, before trackMouse returns; on the touch backends the same
    // calls arrive afterwards as events, so trackMouse returns at once.  Call it before anything that
    // takes the release itself (a modal alert, say).  It returns at once for a press that did not come
    // from the platform (a test calling mouseDown itself), and for a second call in the same press.
    void trackMouse(UXEvent* press)
        {
        if (gUXTrackMouse != (uxTrackMouse_t*)0)
            {
            gUXTrackMouse((pointer)self, (pointer)press);
            }
        }

    // ---- dragging out of a view ----------------------------------------------
    // Whether a press that went down at (x0, y0) and is now at (x, y) has moved far enough to be a drag
    // rather than a click (UX_DRAG_THRESHOLD), for a view that follows the press itself.
    static bool dragThresholdPassed(i32 x0, i32 y0, i32 x, i32 y)
        {
        i32 dx = x - x0;
        i32 dy = y - y0;
        return dx * dx + dy * dy > (i32)(UX_DRAG_THRESHOLD * UX_DRAG_THRESHOLD);
        }
    // Start a drag out of this view, from mouseDragged once the press has moved past the threshold: what
    // it offers comes from src (its types now, each type's data only when it is dropped), allowedOps
    // says what the drop may do (UX_DRAG_COPY | UX_DRAG_MOVE ...), image is what follows the pointer
    // where the platform shows one (0: none), and (x, y) is the point in the window's content.  The
    // drag is followed to its release, as a table's row is: each step goes to the view under the pointer
    // in the app's windows (UXView.dropUpdated, a document's caret line) and the release to the one that
    // takes it (dropPerform), then src.dragEnded.  Custom types reach the app's own views; another app
    // gets the drag's text (UX_DRAG_TYPE_TEXT), where the platform passes one.  Answers whether a drag ran
    // (not on a backend that follows presses as events, or for a press the app made up).
    bool beginDrag(UXDragSource* src, i32 allowedOps, UXImage* image, i32 x, i32 y)
        {
        if (gUXBeginDrag == (uxBeginDrag_t*)0 || src == (UXDragSource*)0)
            {
            return false;
            }
        return gUXBeginDrag((pointer)self, (pointer)src, allowedOps, (pointer)image, x, y, (i32)0) != (i32)0;
        }
    // The same from mouseDown: waits for the press to move past the threshold first, and answers false
    // (a click) if it is let go before that.
    bool dragFromPress(UXDragSource* src, i32 allowedOps, UXImage* image, UXEvent* press)
        {
        if (gUXBeginDrag == (uxBeginDrag_t*)0 || src == (UXDragSource*)0 || press == (UXEvent*)0)
            {
            return false;
            }
        return gUXBeginDrag((pointer)self, (pointer)src, allowedOps, (pointer)image, (i32)press.x, (i32)press.y, (i32)1) != (i32)0;
        }

    // ---- hit-testing ---------------------------------------------------------
    // Deliberately NOT implemented here: objc_find already does it, correctly,
    // depth-first, honouring OF_HIDETREE.  See UXViewTree.hitTest.
    }

    // An INPUT SHIELD: a transparent view that takes every press in its area and
    // hands it to the toolkit, instead of letting the native controls underneath
    // have it.
    //
    // WHY THIS HAS TO BE A NATIVE THING.  On most backends a plain UXView is DRAWN,
    // not realized: there is one native view per WINDOW and every control is a flat
    // child of it.  So putting a view "on top" in the toolkit's own tree intercepts
    // nothing — the platform hit-tests its own hierarchy first, routes the click to
    // the NSButton (or HWND, or GtkWidget) under the pointer, and the toolkit never
    // hears about it.  Ordering in the shadow tree only decides who wins AFTER the
    // press has already reached the toolkit.
    //
    // A design surface needs the inversion: real widgets, realized and drawn by the
    // real backend so what the designer sees is what will run, but a click that
    // SELECTS one rather than pressing it.  The shield is where that inversion
    // lives, and keeping it in one named view means the rest of a toolkit client
    // never has to think about it.
    //
    // The press arrives at the shield's own mouseDown in window coordinates, like
    // any other; it is the ordinary responder path from there on.
    class UXShieldView : UXView
    {
    void init(void)
        {
        super.init();
        }
    UXKind kind(void)
        {
        return UXKindShield;
        }

    // It takes presses but never the keyboard: the keyboard belongs to whatever
    // the surrounding editor is typing into.
    bool acceptsFirstResponder(void)
        {
        return false;
        }
    }

// A view that OWNS A GL CONTEXT.  An app subclasses this for the map, the charts, anything
// it draws itself with GL, and the toolkit then treats it as one more view in the tree: a
// frame, springs and struts, siblings, z-order, and mouse events, which the TOOLKIT routes
// (a GL view is not a native view, so nothing is stolen from the toolkit's own hit-test).
//
// What it is NOT is a GL windowing toolkit.  There is no loop here, no frame callback and no
// swap of its own: presentGL is called from the app's own turn and the driver paces it.  A
// GL view with its own requestAnimationFrame would be a second clock against the window's,
// and two clocks in one window tear.  The rule the seam rests on is that the driver owns the
// ORDER of the two surfaces and the PACING of the frame.
//
// One order matters and it is the surface before the context: the backend makes the SURFACE
// when it realizes the tree (an NSOpenGLView child, a GtkGLArea child), and makeGL binds the
// context to it.  So makeGL after the window is open — and it forces a realize itself, so a
// caller that gets there first is not left with a half-made view.
class UXGLView : UXView
    {
    pointer glCtx; // the backend's opaque context; 0 = none.  Never dereferenced here.

    void init(void)
        {
        super.init();
        glCtx = (pointer)0;
        }

    UXKind kind(void)
        {
        return UXKindGLView;
        }
    bool ownsGL(void)
        {
        return glCtx != (pointer)0;
        }
    // The drawable's size in PIXELS, the size the renderer draws at: the bounds times the backing
    // scale (or the driver's clamped framebuffer).  false before the view has a GL surface, or where
    // the backend gives no GL (then the view is drawn by drawRect, at its bounds).
    bool drawableSize(i32* pw, i32* ph)
        {
        pw[0] = (i32)0;
        ph[0] = (i32)0;
        return gDriver != (UXViewDriver*)0 && gDriver.glDrawableSize((pointer)self, pw, ph) != (i32)0;
        }
    // The view's last GL frame alone, without the 2-D views over it, at the drawable's size; null
    // where it cannot be read (no surface yet, or a backend that does not offer it).  For the whole
    // window as it shows, UXWindow.snapshot.
    UXImage* snapshot(void)
        {
        i32 pw = (i32)0;
        i32 ph = (i32)0;
        if (!self.drawableSize(&pw, &ph) || pw <= (i32)0 || ph <= (i32)0)
            {
            return (UXImage*)0;
            }
        UXImage* im = UXImage.make(pw, ph);
        if (im == (UXImage*)0)
            {
            return (UXImage*)0;
            }
        if (gDriver.glReadFrame((pointer)self, im.px, pw, ph) == (i32)0)
            {
            return (UXImage*)0;
            }
        return im;
        }

    // What the RENDERER is handed.  Opaque: GL.xc passes it back to the driver and never
    // reads through it, which is what keeps the platform's drawable, resize and swap the
    // driver's business rather than the renderer's.
    pointer glContext(void)
        {
        return glCtx;
        }
    // Which GL this backend offers — the answer a renderer needs before it can load a single
    // entry point.  UX_GL_NONE means the view will be drawn by drawRect instead.
    i32 glKind(void)
        {
        return gDriver.glKind();
        }

    // Bind a context to this view.  False where the backend has no GL, or where the surface
    // could not be made — and in BOTH cases the view is still a view: drawRect paints it.
    // Idempotent, so a caller that is not sure whether it already ran can just call it.
    bool makeGL(void)
        {
        if (glCtx != (pointer)0)
            {
            return true;
            }
        if (gDriver.glKind() == (i32)UX_GL_NONE)
            {
            return false;
            }
        if (owner != (UXViewTree*)0)
            {
            // The backend keys its surface on the neutral view and is handed nothing else, so
            // the view has to be reachable FROM the tree before the tree is realized.  This is
            // the same registration a control makes when it sets an action; a plain view has
            // never needed one, which is why it is here and not in attachTo.
            owner.setPeerOf(index, (pointer)self);
            owner.realize(); // the surface is the backend's, made during realization
            }
        glCtx = gDriver.makeGLContext((pointer)self);
        return glCtx != (pointer)0;
        }

    // The frame is finished.  Once per turn, after it is drawn -- and after any 2D over this view
    // has been damaged, so both land in one present.
    void presentGL(void)
        {
        if (glCtx != (pointer)0)
            {
            gDriver.presentGL((pointer)self);
            }
        }

    // Release the context.  Idempotent, because a GL client that double-frees on window
    // close is the classic crash.
    void destroyGL(void)
        {
        if (glCtx == (pointer)0)
            {
            return;
            }
        gDriver.destroyGLContext((pointer)self);
        glCtx = (pointer)0;
        }

    // The context dies with the view — this is the contract the driver seam states, not a
    // tidiness rule: it is where GL clients leak and crash on window close.
    void removeFromSuperview(void)
        {
        self.destroyGL();
        super.removeFromSuperview();
        }
    void dealloc(void)
        {
        self.destroyGL();
        }
    }

// ---- drawing a subtree into a native sub-surface ------------------------------------------------
// A native sub-surface (an AppKit scroll view's document view, or a plain view that paints in its
// own surface) is a SECOND drawing surface at its own 0,0.  To fill it, the driver's tree walk is
// pointed at the node whose subtree is the picture and the draw offset is set to that node's
// absolute position, so every view in the subtree lands at surface-local coordinates.  Both the
// scroll document and the self-surface go through here; they differ only in which node they name.
// The part of a view at `abs` that the walk in progress will show, in the view's own coordinates:
// the whole view unless the backend reports a narrower clip (drawClip).  drawRect's `dirty`.
UXRect ux_view_dirty(UXRect abs)
    {
    UXRect all = UXGeom.make((i32)0, (i32)0, abs.w, abs.h);
    callback f bool(i32* x, i32* y, i32* w, i32* h) = &gDriver.drawClip;
    if (!f)
        {
        return all;
        }
    i32 cx = (i32)0;
    i32 cy = (i32)0;
    i32 cw = (i32)0;
    i32 ch = (i32)0;
    if (!f(&cx, &cy, &cw, &ch))
        {
        return all;
        }
    UXRect clip = UXGeom.make((i32)(cx - (i32)abs.x), (i32)(cy - (i32)abs.y), (i32)cw, (i32)ch);
    return UXGeom.intersection(all, clip);
    }
i32 ux_surface_userdraw(pointer tree, i32 obj, pointer ud)
    {
    UXViewTree* vt = (UXViewTree*)ud;
    UXView* v = (UXView* ?)vt.viewAt((u32)obj);
    if (v == (UXView*)0)
        {
        return (i32)0;
        }
    UXRect abs = vt.absoluteFrame((u32)obj);
    UXGraphics* g = gDriver.beginViewDraw((i32)abs.x, (i32)abs.y, (i32)abs.w, (i32)abs.h);
    v.drawRect(g, ux_view_dirty(abs));
    gDriver.endViewDraw();
    return (i32)0;
    }
// Draw `node`'s subtree into a surface `w`x`h` whose 0,0 is the node's top-left.
void ux_draw_node_surface(UXViewTree* vt, i32 node, i32 w, i32 h)
    {
    if (vt == (UXViewTree*)0 || node < (i32)0)
        {
        return;
        }
    UXRect abs = vt.absoluteFrame((u32)node);
    gDriver.setDrawOffset((i32)abs.x, (i32)abs.y);
    gDriver.treeSetUserDraw((pointer)&ux_surface_userdraw, (pointer)vt);
    gDriver.treeDraw((pointer)vt.objects(), node, (i32)0, (i32)0, w, h);
    gDriver.setDrawOffset((i32)0, (i32)0);
    }
// The shim's callback for a self-surface view: it is handed the VIEW, and draws that view's subtree.
void ux_view_surface_draw(UXView* v, i32 w, i32 h)
    {
    if (v == (UXView*)0)
        {
        return;
        }
    ux_draw_node_surface(v.owner, (i32)v.index, w, h);
    }
