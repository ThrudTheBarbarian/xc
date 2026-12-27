// UXViewTree.xc — the OBJECT[] array the AES actually walks, and the parallel
// array of UXViews that gives each object its behaviour.
//
// This is the heart of the design.  The hierarchy is NOT a private xtc structure
// that we later hand to GEM — it IS a real AES OBJECT tree.  So objc_draw walks
// it, objc_find hit-tests it, objc_offset positions it, and the theme draws every
// standard widget in it, all for free.
//
// The AES speaks in indices; we speak in objects.  views[i] backs tree[i], both
// ways, O(1) — no map, no lookup, no reflection.
//
//     ob_next / ob_head / ob_tail are i32 indices RELATIVE to the tree root, so
//     addSubview / removeFromSuperview are pure relinking of a flat array.  That
//     is exactly what the classic AES objc_add / objc_delete / objc_order do.

#import "Array.xc"
#import "UXGem.xc"
#import "UXGeometry.xc"
#import "UXLibc.xc"
#import "UXViewDriver.xc"

class UXViewTree
    {
    // The realization tree is the DRIVER's (§6); we hold only an opaque handle and never
    // allocate or relink it ourselves.  views[i] backs object i — the reverse map plus the
    // strong refs that keep the views alive, O(1) both ways.
    pointer structHandle;
    Array* views;
    // Per node, 1 when its view gave itself to the driver as the node's peer (setPeerOf): a native
    // widget, or the platform's own code, may call it through that raw pointer at any time, so when it
    // is taken out (unbind) the driver must first take that widget down (structNodeGone); 2 once it
    // has, until the view is put back (rebind gives the driver the peer again).  A driver that cannot
    // leaves it 1, and the table keeps the view.  peeredCap bytes.
    u8* peered;
    u32 peeredCap;
    bool keepAll; // set if peered could not grow: unbind then keeps every view
    // Places whose view was let go and then freed (UXView.dealloc), ready to be used again: a window
    // that shows one document after another would otherwise grow by every view of each, and a phone
    // makes native controls only for a window's first places.  A freed place cools for one display pass
    // first (cooling), so an event already on its way for the old view finds no view rather than the
    // new one; then append() takes it (spare) if the driver can make it a fresh node (structReuse).
    u32* cooling;
    u32 coolCount;
    u32 coolCap;
    u32* spare;
    u32 spareCount;
    u32 spareCap;

    // The union of every rect marked dirty since the last repaint, in ABSOLUTE
    // coordinates.  It lives HERE, not on UXWindow, so a view can mark itself dirty
    // without knowing what a window is — UXView already holds its tree, and an
    // UXView -> UXWindow import would be a cycle.
    UXRect dirty;
    bool hasDirty;

    // The window this tree belongs to, set by UXWindow when it takes the tree.  It is here
    // rather than on UXView because a view must not know what a window is (the import would
    // be a cycle), and the two things that need it — realize(), and therefore the GL surface
    // a GL view asks for — are tree-level operations.  0 = not in a window yet.
    i32 winHandle;
    // Where the current press went down, in window coordinates (UXWindow.dispatchMouse sets it).  A
    // view that picks up a drag the press did not start with -- a scroll view panning when the press
    // landed on one of its rows -- measures the drag from here, not from the drag's first event.
    i32 pressX;
    i32 pressY;

    void init(void)
        {
        pressX = (i32)0;
        pressY = (i32)0;
        dirty = UXGeom.zero();
        hasDirty = false;
        structHandle = gDriver.structNew();
        views = new Array();
        winHandle = (i32)0;
        peered = (u8*)0;
        peeredCap = (u32)0;
        keepAll = false;
        cooling = (u32*)0;
        coolCount = (u32)0;
        coolCap = (u32)0;
        spare = (u32*)0;
        spareCount = (u32)0;
        spareCap = (u32)0;
        }

    void dealloc(void)
        {
        gDriver.structFree(structHandle);
        if (peered != (u8*)0)
            {
            free((pointer)peered);
            peered = (u8*)0;
            }
        if (cooling != (u32*)0)
            {
            free((pointer)cooling);
            }
        if (spare != (u32*)0)
            {
            free((pointer)spare);
            }
        }

    // Reconcile the backend's NATIVE objects with this tree: an AppKit driver creates and
    // positions real controls here, and a backend with GL creates a GL view's SURFACE here.
    // The window calls it on every paint (inside display/displayAll); a view that needs its
    // surface BEFORE the first paint — a GL view making its context — asks for it here.
    // A tree with no window yet has no backend objects to reconcile, so that is a no-op.
    void realize(void)
        {
        self.passed();
        if (winHandle != (i32)0)
            {
            gDriver.realizeTree(winHandle, self.objects());
            }
        }

    // A display pass: the places freed before it have cooled (see cooling), and may be used again.
    // The window calls it on every pass, before the backend reconciles its native widgets.
    void passed(void)
        {
        while (coolCount > (u32)0)
            {
            coolCount = coolCount - (u32)1;
            spare = UXViewTree.push(spare, &spareCount, &spareCap, cooling[coolCount]);
            }
        }

    // The window's display pass, bound by the window that owns this tree (a view must not know what a
    // window is, so the tree holds the window's pass rather than the window).  Null until then.
    callback displayPass void(void);
    // Run the pending display pass now, as the run loop would: native controls take what their views
    // changed (a pop-up's new items), then the changed area is drawn.  Anything that reads the screen
    // back -- a snapshot -- calls it first, so the picture shows what the screen is about to show
    // rather than what it showed before the change.
    void flush(void)
        {
        if (displayPass && winHandle != (i32)0)
            {
            displayPass();
            }
        }

    // Adopt a structure somebody else owns — a tree straight out of a .rsc.  The raw handle
    // is opaque here; only the backend (and the GEM-specific rsc loader) knows its shape.
    void adopt(pointer t, u32 n)
        {
        gDriver.structAdopt(structHandle, t, (i32)n);
        views = new Array();
        }

    // Bind a view to an object that already exists (the adopt path).
    void bind(u32 i, Object* view)
        {
        views.add(view);
        }

    // The raw backend structure, opaque — for the draw seam and hit-test, which hand it
    // straight back to the driver.  The neutral layer never dereferences it.
    pointer objects(void)
        {
        return gDriver.structObjects(structHandle);
        }
    u32 length(void)
        {
        return (u32)gDriver.structLength(structHandle);
        }

    // ---- damage -------------------------------------------------------------
    void markDirty(UXRect abs)
        {
        if (UXGeom.isEmpty(abs))
            {
            return;
            }
        dirty = hasDirty ? UXGeom.unite(dirty, abs) : abs;
        hasDirty = true;
        }
    bool isDirty(void)
        {
        return hasDirty;
        }
    UXRect takeDirty(void)
        {
        UXRect d = dirty;
        dirty = UXGeom.zero();
        hasDirty = false;
        return d;
        }

    // Append a view of the given neutral kind; the driver owns the slot.  Returns the index.
    u32 append(i32 kind, UXRect f, Object* view)
        {
        callback reuse i32(pointer h, i32 n, i32 k, i32 x, i32 y, i32 w, i32 ht) = &gDriver.structReuse;
        while (spareCount > (u32)0 && reuse)
            {
            spareCount = spareCount - (u32)1;
            u32 at = spare[spareCount];
            if (at < views.count() && views.get(at) == (Object*)0
                && reuse(structHandle, (i32)at, kind, (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h) == (i32)1)
                {
                views.set(at, view);
                if (at < peeredCap)
                    {
                    peered[at] = (u8)0;
                    }
                return at;
                }
            // a place the driver keeps as it is (a GL view's surface) stays out of use
            }
        i32 i = gDriver.structAppend(structHandle, kind,
                                     (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
        views.add(view);
        return (u32)i;
        }

    // A view taken out of the window for good (removeFromSuperview, not a move) is let go: its node
    // stays (its place is used again only once the view is freed, see recycle), but the table no longer keeps the view alive, so it and what it
    // holds -- a picture's pixels above all -- are freed when nothing else holds it.  A view that is a
    // node's peer goes only once the driver has taken its native widget down and forgotten the raw
    // pointer it held (structNodeGone); a driver that cannot keeps it.  viewAt answers 0 for that node
    // until the view is put back (rebind), which every caller already allows for.
    void unbind(u32 i)
        {
        if (i >= views.count() || keepAll)
            {
            return;
            }
        if (i < peeredCap && peered[i] == (u8)1)
            {
            callback gone i32(pointer h, i32 n) = &gDriver.structNodeGone;
            i32 done = (i32)0;
            if (gone)
                {
                done = gone(structHandle, (i32)i);
                }
            if (done != (i32)1)
                {
                return;
                }
            peered[i] = (u8)2;
            }
        views.set(i, (Object*)0);
        }
    // The view at place i is freed (UXView.dealloc, its node already unlinked from its parent and its
    // children): the place cools for a display pass and is then used again.  Only a place the table
    // had let go; a driver with no structReuse never gets one back.
    void recycle(u32 i)
        {
        callback reuse i32(pointer h, i32 n, i32 k, i32 x, i32 y, i32 w, i32 ht) = &gDriver.structReuse;
        if (!reuse || keepAll || i >= views.count() || views.get(i) != (Object*)0)
            {
            return;
            }
        if (i < peeredCap && peered[i] == (u8)1)
            {
            return; // the driver still holds its view's address: never given back
            }
        cooling = UXViewTree.push(cooling, &coolCount, &coolCap, i);
        }
    // One more u32 on a grown list (cap doubles); a list that cannot grow drops the value: that place
    // is only not used again.
    static u32* push(u32* list, u32* count, u32* cap, u32 v)
        {
        if (*count >= *cap)
            {
            u32 nc = *cap == (u32)0 ? (u32)64 : *cap * (u32)2;
            u32* grown = (u32*)realloc((pointer)list, nc * (u32)4);
            if (grown == (u32*)0)
                {
                return list;
                }
            list = grown;
            *cap = nc;
            }
        list[*count] = v;
        *count = *count + (u32)1;
        return list;
        }
    void rebind(u32 i, Object* view)
        {
        if (i < views.count())
            {
            views.set(i, view);
            if (i < peeredCap && peered[i] == (u8)2)
                {
                self.setPeerOf(i, (pointer)view); // its native widget was taken down: the driver makes it again
                }
            }
        }

    Object* viewAt(u32 i)
        {
        if (i >= self.length())
            {
            return (Object*)0;
            }
        return views.get(i);
        }

    // ---- structure (the driver's; §6) ---------------------------------------
    void addChild(u32 parent, u32 child)
        {
        gDriver.structAddChild(structHandle, (i32)parent, (i32)child);
        }
    void removeChild(u32 parent, u32 child)
        {
        gDriver.structRemoveChild(structHandle, (i32)parent, (i32)child);
        }
    void finalise(void)
        {
        gDriver.structFinalise(structHandle);
        }

    // ---- per-object geometry + state (delegated to the driver) --------------
    UXRect frameOf(u32 i)
        {
        i32 x = (i32)0;
        i32 y = (i32)0;
        i32 w = (i32)0;
        i32 h = (i32)0;
        gDriver.structFrame(structHandle, (i32)i, &x, &y, &w, &h);
        return UXGeom.make((i32)x, (i32)y, (i32)w, (i32)h);
        }
    void setFrameOf(u32 i, UXRect f)
        {
        gDriver.structSetFrame(structHandle, (i32)i, (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
        }
    bool hiddenOf(u32 i)
        {
        return gDriver.structIsHidden(structHandle, (i32)i) != (i32)0;
        }
    void setHiddenOf(u32 i, bool on)
        {
        gDriver.structSetHidden(structHandle, (i32)i, on ? (i32)1 : (i32)0);
        }
    bool enabledOf(u32 i)
        {
        return gDriver.structIsEnabled(structHandle, (i32)i) != (i32)0;
        }
    void setEnabledOf(u32 i, bool on)
        {
        gDriver.structSetEnabled(structHandle, (i32)i, on ? (i32)1 : (i32)0);
        }
    bool selectedOf(u32 i)
        {
        return gDriver.structIsSelected(structHandle, (i32)i) != (i32)0;
        }
    void setSelectedOf(u32 i, bool on)
        {
        gDriver.structSetSelected(structHandle, (i32)i, on ? (i32)1 : (i32)0);
        }
    void setClipsOf(u32 i, bool on)
        {
        gDriver.structSetClips(structHandle, (i32)i, on ? (i32)1 : (i32)0);
        }
    // A clipping node's subtree clip, rounded and inset (see UXViewDriver.structSetClipShape).
    void setClipShapeOf(u32 i, i32 radius, i32 inset)
        {
        gDriver.structSetClipShape(structHandle, (i32)i, radius, inset);
        }

    // ---- control realization (delegated to the driver) ----------------------
    void setSpecOf(u32 i, pointer spec)
        {
        gDriver.structSetSpec(structHandle, (i32)i, spec);
        }
    void setPeerOf(u32 i, pointer peer)
        {
        if (peer != (pointer)0 && i >= peeredCap)
            {
            u32 cap = peeredCap == (u32)0 ? (u32)64 : peeredCap;
            while (cap <= i)
                {
                cap = cap * (u32)2;
                }
            u8* grown = (u8*)realloc((pointer)peered, cap);
            if (grown == (u8*)0)
                {
                keepAll = true; // no room to remember it: let no view go
                gDriver.structSetPeer(structHandle, (i32)i, peer);
                return;
                }
            for (u32 k = peeredCap; k < cap; k = k + (u32)1)
                {
                grown[k] = (u8)0;
                }
            peered = grown;
            peeredCap = cap;
            }
        if (i < peeredCap)
            {
            peered[i] = peer != (pointer)0 ? (u8)1 : (u8)0;
            }
        gDriver.structSetPeer(structHandle, (i32)i, peer);
        }
    void setAutoresizeOf(u32 i, i32 mask)
        {
        gDriver.structSetAutoresize(structHandle, (i32)i, mask);
        }
    void setSelectableOf(u32 i, bool on)
        {
        gDriver.structSetSelectable(structHandle, (i32)i, on ? (i32)1 : (i32)0);
        }
    void setEditableOf(u32 i, bool on)
        {
        gDriver.structSetEditable(structHandle, (i32)i, on ? (i32)1 : (i32)0);
        }

    // GEM's edit engine operates the field in place; index the object, carry the caret.
    i32 editText(u32 i, i32 key, i32* caret, i32 mode)
        {
        return gDriver.editText(gDriver.structObjects(structHandle), (i32)i, key, caret, mode);
        }

    // Absolute frame of an object — the driver walks the parent links and reports the rect.
    UXRect absoluteFrame(u32 i)
        {
        i32 ax = (i32)0;
        i32 ay = (i32)0;
        i32 aw = (i32)0;
        i32 ah = (i32)0;
        gDriver.structAbsFrame(structHandle, (i32)i, &ax, &ay, &aw, &ah);
        return UXGeom.make((i32)ax, (i32)ay, (i32)aw, (i32)ah);
        }

    // Hit-test.  Deepest object containing the point, or -1 — a driver structural query.
    i32 hitTest(i32 px, i32 py)
        {
        return gDriver.treeHitTest(self.objects(), (i32)0, (i32)px, (i32)py);
        }
    }
