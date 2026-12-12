// UXStatusLine.xc — a status line: a message, an optional determinate progress bar, and an optional
// Cancel button, side by side across one line (a mail app's "Re-encrypting 120 of 480 messages…").
//
//     UXStatusLine* st = new UXStatusLine();
//     content.addSubview(st, UXGeom.make((i16)0, (i16)572, (i16)800, (i16)28));
//     st.setCancellable(&self.stopReencrypt);
//     // on a worker thread, as each message is done:
//     st.postProgress((i64)done, (i64)total, (u8*)"Re-encrypting messages");
//     // ... and when it has finished:
//     st.postDone((u8*)"480 messages re-encrypted");
//
// The bar is a UXProgressBar over the line's own Progress: determinate when the total is above 0,
// the moving indeterminate pip when it is 0.  setProgress and setText are for the main thread;
// postProgress, postText and postDone may be called from any thread (they copy the text and post to
// the main RunLoop), which is how a long job on another thread reports.  The message is always
// copied.
#import "UXView.xc"
#import "UXControl.xc" // UXLabel, UXButton
#import "UXProgressBar.xc"
#import "UXString.xc"
#import "RunLoop.xc"
#import "Progress.xc"

#define UX_STATUS_GAP 8
#define UX_STATUS_BAR_H 16
#define UX_STATUS_CANCEL_W 76
#define UX_STATUS_CANCEL_H 28

class UXStatusLine : UXView
    {
    UXLabel* label;
    UXProgressBar* bar;
    UXButton* cancelButton;
    Progress* progress;
    bool showsBar;
    i32 barWidth;
    callback cancelled void(UXStatusLine* line);
    void init(void)
        {
        super.init();
        label = new UXLabel();
        label.setText((u8*)"");
        progress = new Progress();
        bar = new UXProgressBar();
        bar.setProgress(progress);
        cancelButton = new UXButton();
        cancelButton.setTitle((u8*)"Cancel");
        cancelButton.setAction(&self.cancelPressed);
        showsBar = false;
        barWidth = (i32)160;
        }

    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        self.addSubview(label, UXGeom.make((i16)0, (i16)0, frame.w, frame.h));
        self.addSubview(bar, UXGeom.make((i16)0, (i16)0, (i16)barWidth, (i16)UX_STATUS_BAR_H));
        self.addSubview(cancelButton, UXGeom.make((i16)0, (i16)0, (i16)UX_STATUS_CANCEL_W, (i16)UX_STATUS_CANCEL_H));
        self.relayout();
        }
    void setFrame(UXRect f)
        {
        super.setFrame(f);
        self.relayout();
        }

    // ---- the app's side, on the main thread ----------------------------------------------------
    // The message (copied).
    void setText(u8* s)
        {
        label.setText(s != (u8*)0 ? s : (u8*)"");
        }
    u8* text(void)
        {
        return label.title;
        }
    // done of total: a determinate bar; a total of 0: the indeterminate bar.  Shows the bar.
    void setProgress(i64 done, i64 total)
        {
        progress.setTotalUnitCount(total > (i64)0 ? total : (i64)0);
        progress.setCompletedUnitCount(done < (i64)0 ? (i64)0 : (total > (i64)0 && done > total ? total : done));
        showsBar = true;
        bar.setNeedsDisplay();
        self.relayout();
        }
    // Takes the bar away (the message stays).
    void hideProgress(void)
        {
        showsBar = false;
        self.relayout();
        }
    bool showsProgress(void)
        {
        return showsBar;
        }
    // The fraction done, per mille (0 while indeterminate).
    i32 fractionPerMille(void)
        {
        return progress.isIndeterminate() ? (i32)0 : (i32)progress.fractionPerMille();
        }
    bool isIndeterminate(void)
        {
        return progress.isIndeterminate();
        }
    // The bar's width; the message takes the rest of the line.
    void setBarWidth(i32 w)
        {
        barWidth = w > (i32)0 ? w : (i32)160;
        self.relayout();
        }
    // A Cancel button at the end of the line, calling c when pressed; 0 takes it away.
    void setCancellable(callback c void(UXStatusLine* line))
        {
        cancelled = c;
        self.relayout();
        }
    bool isCancellable(void)
        {
        return cancelled != (callback void(UXStatusLine* line))0;
        }
    // The finished state: the message, no bar, no Cancel.
    void finish(u8* s)
        {
        self.setText(s);
        showsBar = false;
        cancelled = (callback void(UXStatusLine* line))0;
        self.relayout();
        }

    // ---- from any thread: copied, then applied on the main RunLoop ----------------------------
    void postProgress(i64 done, i64 total, u8* s)
        {
        u8* copy = s != (u8*)0 ? UXStr.dup(s) : (u8*)0;
        UXStatusLine* me = self;
        RunLoop.main().post(block void(void) {
            if (copy != (u8*)0)
                {
                me.setText(copy);
                free((pointer)copy);
                }
            me.setProgress(done, total);
            });
        }
    void postText(u8* s)
        {
        u8* copy = UXStr.dup(s != (u8*)0 ? s : (u8*)"");
        UXStatusLine* me = self;
        RunLoop.main().post(block void(void) {
            me.setText(copy);
            free((pointer)copy);
            });
        }
    void postDone(u8* s)
        {
        u8* copy = UXStr.dup(s != (u8*)0 ? s : (u8*)"");
        UXStatusLine* me = self;
        RunLoop.main().post(block void(void) {
            me.finish(copy);
            free((pointer)copy);
            });
        }

    // ---- inside ----------------------------------------------------------------------------------
    void cancelPressed(UXControl* sender)
        {
        if (cancelled)
            {
            cancelled(self);
            }
        }
    // [message ........][gap][bar][gap][Cancel], each centred down the line.
    void relayout(void)
        {
        if (owner == (UXViewTree*)0)
            {
            return;
            }
        UXRect b = self.bounds();
        i32 w = (i32)b.w;
        i32 h = (i32)b.h;
        i32 right = w;
        bool canCancel = self.isCancellable();
        cancelButton.setHidden(!canCancel);
        if (canCancel)
            {
            i32 ch = h < (i32)UX_STATUS_CANCEL_H ? h : (i32)UX_STATUS_CANCEL_H;
            right = right - (i32)UX_STATUS_CANCEL_W;
            cancelButton.setFrame(UXGeom.make((i16)right, (i16)((h - ch) / (i32)2), (i16)UX_STATUS_CANCEL_W, (i16)ch));
            right = right - (i32)UX_STATUS_GAP;
            }
        bar.setHidden(!showsBar);
        if (showsBar)
            {
            i32 bw = barWidth < right ? barWidth : right;
            right = right - bw;
            i32 bh = h < (i32)UX_STATUS_BAR_H ? h : (i32)UX_STATUS_BAR_H;
            bar.setFrame(UXGeom.make((i16)right, (i16)((h - bh) / (i32)2), (i16)bw, (i16)bh));
            right = right - (i32)UX_STATUS_GAP;
            }
        label.setFrame(UXGeom.make((i16)0, (i16)0, (i16)(right > (i32)0 ? right : (i32)0), (i16)h));
        self.setNeedsDisplay();
        }
    }
