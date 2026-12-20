// UXFoldView.xc — a collapsible container whose open/close is an animated fold: a header row
// (chevron, title, optional preview) over a clipped content view, with a smoothly changing height and
// a callback for the parent to lay out again every tick.
//
//     UXFoldView* fold = new UXFoldView();
//     fold.setTitle((u8*)"Source spreadsheet");
//     fold.setContentHeight((i32)180);
//     fold.content.addSubview(sheet, UXGeom.make((i16)0, (i16)0, (i16)320, (i16)180));
//     fold.onLayout = &self.onFoldHeight;   // reflow the views below, and the scroll document height
//     fold.setAction(&self.onFoldChanged);  // fires after a user toggle
//     parent.addSubview(fold, UXGeom.make((i16)0, (i16)0, (i16)320, (i16)208));
//
// The view clips its content to its frame and changes its own height while it opens or closes.  It
// reports its current height through preferredHeightFor(w), so a UXStack or a JSON form laying it out
// by rules follows it on a relayout (call stack.relayout() or UXRscInstance.relayout() from
// onLayout).  When UXAccessibility.prefersReducedMotion() is true, or setAnimated(false), it jumps
// to the end state instead of animating.  A screen reader reads the header as a button whose value is
// "expanded" or "collapsed"; the content is hidden from it while closed.
#import "UXControl.xc"
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXEvent.xc"
#import "UXAnimation.xc"
#import "UXWindow.xc" // UXAccessibility.prefersReducedMotion
#import "MonotonicClock.xc"
#import "RunLoop.xc"  // after(): the frame ticks (wasm32 shadows it with the host timer)

class UXFoldView : UXControl
    {
    UXView* content;          // the body, laid out below the header at its full height and clipped
    bool expanded;            // the state it is in (or heading to)
    i32 headerHeight;         // the header strip's height
    i32 contentHeight;        // the body's height when open
    i32 bodyH;                // the body's visible height now (animates between 0 and contentHeight)
    bool animated;            // a user toggle animates when motion is allowed
    i32 durationMs;
    i32 easing;
    u8* previewText;
    u8* ownPreview;
    UXAnimation* anim;        // the running height interpolation, or 0
    bool animScheduled;       // a RunLoop tick is pending
    callback onLayout void(void); // the parent lays out again on every height change

    void init(void)
        {
        super.init();
        content = new UXView();
        expanded = true;
        headerHeight = (i32)28;
        contentHeight = (i32)0;
        bodyH = (i32)0;
        animated = true;
        durationMs = (i32)180;
        easing = (i32)UX_EASE_IN_OUT;
        previewText = (u8*)0;
        ownPreview = (u8*)0;
        anim = (UXAnimation*)0;
        animScheduled = false;
        onLayout = (callback void(void))0;
        // a header control: screen readers say expanded or collapsed as its value
        self.setAccessibilityRole((i32)UX_ROLE_BUTTON);
        self.setAccessibilityValue((u8*)"expanded");
        }
    void dealloc(void)
        {
        UXStr.drop(ownPreview);
        }

    // drawn on every backend: the header and the clip are the same everywhere
    UXKind kind(void)
        {
        return UXKindView;
        }

    // ---- the content ---------------------------------------------------------------------------
    // Replace the body.  The default is a plain view; add its subviews to it, or give a view of your own.
    void setContent(UXView* v)
        {
        if (content != (UXView*)0 && content.superview == self)
            {
            content.removeFromSuperview();
            }
        content = v != (UXView*)0 ? v : new UXView();
        if (owner != (UXViewTree*)0)
            {
            self.addSubview(content, UXGeom.make((i16)0, (i16)headerHeight, self.frame().w, (i16)contentHeight));
            }
        self.syncFrames();
        }
    // The body's height when open.  While closed the view's height is the header alone; while opening
    // or closing bodyH shows the visible part.
    void setContentHeight(i32 h)
        {
        contentHeight = h < (i32)0 ? (i32)0 : h;
        if (!self.isAnimating())
            {
            bodyH = expanded ? contentHeight : (i32)0;
            if (content != (UXView*)0)
                {
                content.setHidden(!expanded);
                }
            }
        self.syncFrames();
        }
    i32 openHeight(void)
        {
        return contentHeight;
        }
    void setHeaderHeight(i32 h)
        {
        headerHeight = h < (i32)12 ? (i32)12 : h;
        self.syncFrames();
        }
    i32 headerSize(void)
        {
        return headerHeight;
        }
    // Words shown in the header after the title (a summary, or the first line of the content).
    void setPreview(u8* s)
        {
        u8* old = ownPreview;
        ownPreview = s != (u8*)0 && s[0] != (u8)0 ? UXStr.keep(s) : (u8*)0;
        previewText = ownPreview;
        UXStr.drop(old);
        self.setNeedsDisplay();
        }
    u8* preview(void)
        {
        return previewText;
        }

    // ---- state and animation ------------------------------------------------------------------
    void setAnimated(bool on)
        {
        animated = on;
        }
    bool isAnimated(void)
        {
        return animated;
        }
    void setDuration(i32 ms)
        {
        durationMs = ms < (i32)0 ? (i32)0 : ms;
        }
    i32 animationDuration(void)
        {
        return durationMs;
        }
    void setEasing(i32 mode)
        {
        easing = mode;
        }
    bool isExpanded(void)
        {
        return expanded;
        }
    bool isAnimating(void)
        {
        return anim != (UXAnimation*)0;
        }
    // Open or close at once, without animating (and without firing the action).
    void setExpanded(bool on)
        {
        anim = (UXAnimation*)0;
        expanded = on;
        bodyH = on ? contentHeight : (i32)0;
        if (content != (UXView*)0)
            {
            content.setHidden(!on);
            }
        self.setAccessibilityValue(on ? (u8*)"expanded" : (u8*)"collapsed");
        self.syncFrames();
        }
    // Start an animation from the current visible body height to `on`'s height, using `nowMs` as the
    // clock origin.  Tests call this with synthetic time, then tickAt; the user's toggle calls it with
    // the host clock and schedules RunLoop ticks.
    void animateTo(bool on, i32 nowMs)
        {
        if (contentHeight <= (i32)0 && on)
            {
            self.inferContentHeight();
            }
        i32 target = on ? contentHeight : (i32)0;
        i32 from = bodyH;
        expanded = on;
        self.setAccessibilityValue(on ? (u8*)"expanded" : (u8*)"collapsed");
        if (content != (UXView*)0 && on)
            {
            content.setHidden(false);
            }
        if (!animated || durationMs <= (i32)0 || from == target || UXAccessibility.prefersReducedMotion())
            {
            self.setExpanded(on);
            return;
            }
        anim = UXAnimation.make(from, target, nowMs, durationMs, easing);
        self.syncFrames();
        }
    // Advance the running animation to `nowMs`: update the visible height, lay out, and stop at the
    // end (hiding the content when closed).  Safe to call with no animation running.
    void tickAt(i32 nowMs)
        {
        if (anim == (UXAnimation*)0)
            {
            return;
            }
        bool on = expanded;
        i32 v = anim.valueAt(nowMs);
        bodyH = v < (i32)0 ? (i32)0 : (v > contentHeight ? contentHeight : v);
        if (anim.isFinished(nowMs))
            {
            anim = (UXAnimation*)0;
            bodyH = on ? contentHeight : (i32)0;
            if (content != (UXView*)0 && !on)
                {
                content.setHidden(true);
                }
            }
        self.syncFrames();
        }
    static i32 clockMs(void)
        {
        if (gDriver != (UXViewDriver*)0)
            {
            return gDriver.nowMs();
            }
        return (i32)(MonotonicClock.monotonicNanos() / (i64)1000000);
        }
    void scheduleTick(void)
        {
        if (animScheduled)
            {
            return;
            }
        animScheduled = true;
        UXFoldView* me = self;
        RunLoop.main().after((u32)16, block void(void) { me.scheduledTick(); });
        }
    void scheduledTick(void)
        {
        animScheduled = false;
        if (anim == (UXAnimation*)0)
            {
            return;
            }
        self.tickAt(UXFoldView.clockMs());
        if (anim != (UXAnimation*)0)
            {
            self.scheduleTick();
            }
        }
    // The user's toggle: animate (unless motion is reduced or animations are off), then fire.
    void toggle(void)
        {
        if (!self.isEnabled())
            {
            return;
            }
        bool to = !expanded;
        if (animated && durationMs > (i32)0 && !UXAccessibility.prefersReducedMotion())
            {
            self.animateTo(to, UXFoldView.clockMs());
            if (anim != (UXAnimation*)0)
                {
                self.scheduleTick();
                }
            }
        else
            {
            self.setExpanded(to);
            }
        self.fire();
        }

    // ---- geometry ------------------------------------------------------------------------------
    // The body's height when no setContentHeight was given: what the content asks at its width, its
    // frame, or the height the caller gave the fold itself.
    void inferContentHeight(void)
        {
        if (contentHeight > (i32)0 || content == (UXView*)0)
            {
            return;
            }
        i32 w = owner != (UXViewTree*)0 ? (i32)self.frame().w : (i32)0;
        i32 h = content.preferredHeightFor(w);
        if (h <= (i32)0)
            {
            h = (i32)content.frame().h;
            }
        if (h <= (i32)0 && owner != (UXViewTree*)0)
            {
            h = (i32)self.frame().h - headerHeight;
            }
        if (h > (i32)0)
            {
            contentHeight = h;
            }
        }
    // The height this view wants at a width: the header plus the visible body.
    i32 preferredHeightFor(i32 w)
        {
        if (contentHeight <= (i32)0 && content != (UXView*)0)
            {
            i32 h = content.preferredHeightFor(w);
            if (h > (i32)0)
                {
                contentHeight = h;
                }
            }
        return headerHeight + bodyH;
        }
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        owner.setClipsOf(index, true);
        if (content != (UXView*)0 && content.superview != self)
            {
            self.addSubview(content, UXGeom.make((i16)0, (i16)headerHeight, frame.w, (i16)contentHeight));
            }
        self.inferContentHeight();
        self.setExpanded(expanded);
        }
    void sizeChanged(void)
        {
        self.syncFrames();
        }
    // Put the fold's frame, the content's frame and the clip where the current body height says.
    void syncFrames(void)
        {
        if (owner == (UXViewTree*)0)
            {
            if (onLayout)
                {
                onLayout();
                }
            return;
            }
        UXRect f = self.frame();
        i16 wantH = (i16)(headerHeight + bodyH);
        if (f.h != wantH)
            {
            owner.setFrameOf(index, UXGeom.make(f.x, f.y, f.w, wantH));
            }
        if (content != (UXView*)0)
            {
            i32 ch = contentHeight > (i32)0 ? contentHeight : bodyH;
            UXRect cf = content.frame();
            if ((i32)cf.x != (i32)0 || (i32)cf.y != headerHeight || cf.w != f.w || (i32)cf.h != ch)
                {
                content.setFrame(UXGeom.make((i16)0, (i16)headerHeight, f.w, (i16)ch));
                }
            }
        if (onLayout)
            {
            onLayout();
            }
        self.setNeedsDisplay();
        }

    // ---- input ---------------------------------------------------------------------------------
    void mouseDown(UXEvent* e)
        {
        if (!self.isEnabled())
            {
            return;
            }
        UXRect abs = self.absoluteFrame();
        i32 ly = (i32)e.y - (i32)abs.y;
        if (ly < headerHeight)
            {
            self.toggle();
            }
        }
    bool acceptsFirstResponder(void)
        {
        return self.isEnabled();
        }
    void keyDown(UXEvent* e)
        {
        if (self.isEnabled())
            {
            u16 sc = e.key & (u16)UX_KEY_SCAN;
            u16 ac = e.key & (u16)UX_KEY_ASCII;
            if (ac == (u16)32 || ac == (u16)13 || ac == (u16)10)
                {
                self.toggle();
                return;
                }
            if ((sc == (u16)UX_KEY_RIGHT || sc == (u16)UX_KEY_DOWN) && !expanded)
                {
                self.toggle();
                return;
                }
            if ((sc == (u16)UX_KEY_LEFT || sc == (u16)UX_KEY_UP) && expanded)
                {
                self.toggle();
                return;
                }
            }
        super.keyDown(e);
        }

    // ---- drawing -------------------------------------------------------------------------------
    // The chevron, the title, and the optional preview in the header; a hairline under it while open.
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        i32 ink = self.isEnabled() ? (i32)1 : (i32)8;
        i16 cy = (i16)(headerHeight / (i32)2);
        if (expanded)
            {
            g.fillTriangle((i16)2, (i16)((i32)cy - (i32)3), (i16)12, (i16)((i32)cy - (i32)3), (i16)7, (i16)((i32)cy + (i32)3), ink);
            }
        else
            {
            g.fillTriangle((i16)4, (i16)((i32)cy - (i32)5), (i16)10, cy, (i16)4, (i16)((i32)cy + (i32)5), ink);
            }
        i16 ty = (i16)(((i32)headerHeight - (i32)12) / (i32)2);
        g.drawText(title, (i16)18, ty, ink, (i32)0);
        if (previewText != (u8*)0 && previewText[0] != (u8)0)
            {
            i32 tw = title != (u8*)0 && gDriver != (UXViewDriver*)0 ? gDriver.textWidth(title, (i32)13) : (i32)0;
            i16 px = (i16)(18 + tw + 12);
            if ((i32)px + (i32)24 < (i32)b.w)
                {
                g.drawText(previewText, px, ty, (i32)8, (i32)0);
                }
            }
        if (expanded && bodyH > (i32)0)
            {
            g.fillRect(UXGeom.make((i16)0, (i16)(headerHeight - (i32)1), b.w, (i16)1), (i32)9);
            }
        }
    }
