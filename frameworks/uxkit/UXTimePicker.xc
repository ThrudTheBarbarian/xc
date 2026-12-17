// UXTimePicker.xc — a time entry control (NSDatePicker's time mode in shape).
//
// Holds an hour, minute and (optionally shown) second, and steps them with wrapping: 23 + 1 hour is
// 0, 59 + 1 minute is 0.  Like UXDatePicker it is drawn and interactive on every backend: a click
// picks the field under it, the arrows at the right (or Up/Down when it has the keyboard) step that
// field, Left/Right move between fields, and each user change fires the UXControl action.
#import "UXView.xc"
#import "UXControl.xc"
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXEvent.xc"
#import "UXDate.xc"

// The field face is one 8-pixel cell per character, 6 pixels in from the left: HH:MM[:SS].
#define UX_TP_CELL 8
#define UX_TP_PAD 6

class UXTimePicker : UXControl
    {
    i32 hourVal;
    i32 minuteVal;
    i32 secondVal;
    bool showSeconds;
    // The field the arrows and Up/Down step: 0 hour, 1 minute, 2 second.
    i32 field;
    void init(void)
        {
        super.init();
        hourVal = (i32)0;
        minuteVal = (i32)0;
        secondVal = (i32)0;
        showSeconds = false;
        field = (i32)1;
        }
    UXKind kind(void)
        {
        return UXKindView;
        }

    // Normalise into 0..range-1, so a negative step wraps as well as a forward one.
    static i32 wrap(i32 v, i32 range)
        {
        i32 r = v % range;
        if (r < (i32)0)
            {
            r = r + range;
            }
        return r;
        }

    void setTime(i32 h, i32 m)
        {
        hourVal = UXTimePicker.wrap(h, (i32)24);
        minuteVal = UXTimePicker.wrap(m, (i32)60);
        secondVal = (i32)0;
        self.setNeedsDisplay();
        }
    void setSeconds(i32 s)
        {
        secondVal = UXTimePicker.wrap(s, (i32)60);
        self.setNeedsDisplay();
        }
    // Take the time of day from an UXDate (the date part is ignored).
    void setDate(UXDate* d)
        {
        if (d == (UXDate*)0)
            {
            return;
            }
        hourVal = UXTimePicker.wrap(d.hour, (i32)24);
        minuteVal = UXTimePicker.wrap(d.minute, (i32)60);
        secondVal = UXTimePicker.wrap(d.second, (i32)60);
        self.setNeedsDisplay();
        }
    i32 hour(void)
        {
        return hourVal;
        }
    i32 minute(void)
        {
        return minuteVal;
        }
    i32 second(void)
        {
        return secondVal;
        }

    // Show HH:MM:SS instead of HH:MM.
    void setShowsSeconds(bool on)
        {
        showSeconds = on;
        if (!on && field > (i32)1)
            {
            field = (i32)1;
            }
        self.setNeedsDisplay();
        }
    bool showsSeconds(void)
        {
        return showSeconds;
        }

    // Choose the field later steps apply to (0 hour, 1 minute, 2 second).
    void setField(i32 f)
        {
        if (f < (i32)0 || f > (showSeconds ? (i32)2 : (i32)1))
            {
            return;
            }
        field = f;
        self.setNeedsDisplay();
        }
    i32 selectedField(void)
        {
        return field;
        }

    void stepHour(i32 delta)
        {
        hourVal = UXTimePicker.wrap(hourVal + delta, (i32)24);
        self.setNeedsDisplay();
        }
    void stepMinute(i32 delta)
        {
        minuteVal = UXTimePicker.wrap(minuteVal + delta, (i32)60);
        self.setNeedsDisplay();
        }
    void stepSecond(i32 delta)
        {
        secondVal = UXTimePicker.wrap(secondVal + delta, (i32)60);
        self.setNeedsDisplay();
        }

    // Step the chosen field and tell the action, for a user change only.
    void applyStep(i32 delta)
        {
        if (delta == (i32)0)
            {
            return;
            }
        if (field == (i32)0)
            {
            self.stepHour(delta);
            }
        else if (field == (i32)1)
            {
            self.stepMinute(delta);
            }
        else
            {
            self.stepSecond(delta);
            }
        self.fire();
        }

    // ---- layout and hit-testing (pure, so the tests can drive them) ----------
    static i32 fieldStart(i32 f)
        {
        if (f == (i32)0)
            {
            return (i32)UX_TP_PAD;
            }
        if (f == (i32)1)
            {
            return (i32)UX_TP_PAD + (i32)(3 * UX_TP_CELL);
            }
        return (i32)UX_TP_PAD + (i32)(6 * UX_TP_CELL);
        }
    static i32 fieldAtX(i32 lx, bool secs)
        {
        if (lx < (i32)UX_TP_PAD + (i32)(2 * UX_TP_CELL) + (i32)4)
            {
            return (i32)0;
            }
        if (!secs)
            {
            return (i32)1;
            }
        if (lx < (i32)UX_TP_PAD + (i32)(5 * UX_TP_CELL) + (i32)4)
            {
            return (i32)1;
            }
        return (i32)2;
        }
    // The arrows' direction at a local point: 1 up, -1 down, 0 not on the arrow strip.
    static i32 arrowAt(i32 lx, i32 ly, i32 w, i32 h)
        {
        if (lx < w - (i32)20)
            {
            return (i32)0;
            }
        return ly < h / (i32)2 ? (i32)1 : (i32)-1;
        }

    void mouseDown(UXEvent* e)
        {
        if (!self.isEnabled())
            {
            return;
            }
        UXRect abs = self.absoluteFrame();
        self.pressLocal((i32)e.x - (i32)abs.x, (i32)e.y - (i32)abs.y, (i32)abs.w, (i32)abs.h);
        }
    // A press at a local point: on an arrow it steps the chosen field, on the face it chooses one.
    void pressLocal(i32 lx, i32 ly, i32 w, i32 h)
        {
        if (!self.isEnabled())
            {
            return;
            }
        i32 dir = UXTimePicker.arrowAt(lx, ly, w, h);
        if (dir != (i32)0)
            {
            self.applyStep(dir);
            return;
            }
        i32 f = UXTimePicker.fieldAtX(lx, showSeconds);
        if (f != field)
            {
            field = f;
            self.setNeedsDisplay();
            }
        }

    bool acceptsFirstResponder(void)
        {
        return self.isEnabled();
        }
    // Up/Down step the chosen field; Left/Right choose another.  Other keys go up the chain (Tab).
    bool handleKey(u16 key)
        {
        if (!self.isEnabled())
            {
            return false;
            }
        u16 sc = key & (u16)UX_KEY_SCAN;
        i32 last = showSeconds ? (i32)2 : (i32)1;
        if (sc == (u16)UX_KEY_UP)
            {
            self.applyStep((i32)1);
            return true;
            }
        if (sc == (u16)UX_KEY_DOWN)
            {
            self.applyStep((i32)-1);
            return true;
            }
        if (sc == (u16)UX_KEY_LEFT)
            {
            if (field > (i32)0)
                {
                field = field - (i32)1;
                self.setNeedsDisplay();
                }
            return true;
            }
        if (sc == (u16)UX_KEY_RIGHT)
            {
            if (field < last)
                {
                field = field + (i32)1;
                self.setNeedsDisplay();
                }
            return true;
            }
        return false;
        }
    void keyDown(UXEvent* e)
        {
        if (self.handleKey(e.key))
            {
            return;
            }
        super.keyDown(e);
        }

    static void twoDigits(u8* out, i32 v)
        {
        out[0] = (u8)((u8)48 + (u8)(v / (i32)10));
        out[1] = (u8)((u8)48 + (u8)(v % (i32)10));
        }
    // HH:MM, or HH:MM:SS when seconds are shown, into a caller-lifetime buffer (9 bytes is enough).
    void formatInto(u8* out)
        {
        UXTimePicker.twoDigits(&out[0], hourVal);
        out[2] = (u8)58;
        UXTimePicker.twoDigits(&out[3], minuteVal);
        if (showSeconds)
            {
            out[5] = (u8)58;
            UXTimePicker.twoDigits(&out[6], secondVal);
            out[8] = (u8)0;
            }
        else
            {
            out[5] = (u8)0;
            }
        }

    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        // a bordered field face with the time — the up/down affordance at
        // the right edge marks it as steppable
        g.fillRect(UXGeom.make((i16)0, (i16)0, b.w, b.h), (i32)0);
        g.fillRect(UXGeom.make((i16)0, (i16)0, b.w, (i16)1), (i32)9);
        g.fillRect(UXGeom.make((i16)0, (i16)(b.h - (i16)1), b.w, (i16)1), (i32)9);
        g.fillRect(UXGeom.make((i16)0, (i16)0, (i16)1, b.h), (i32)9);
        g.fillRect(UXGeom.make((i16)(b.w - (i16)1), (i16)0, (i16)1, b.h), (i32)9);
        // the chosen field's box, behind its digits
        i32 hs = UXTimePicker.fieldStart(field);
        i32 hw = (i32)(2 * UX_TP_CELL);
        g.fillRectRGB(UXGeom.make((i16)(hs - (i32)1), (i16)2, (i16)(hw + (i32)2), (i16)(b.h - (i16)4)),
                      (i32)198, (i32)220, (i32)248);
        i16 ty = (i16)((b.h - (i16)12) / (i16)2);
        u8 hs2[3];
        UXTimePicker.twoDigits(&hs2[0], hourVal);
        u8 ms[3];
        UXTimePicker.twoDigits(&ms[0], minuteVal);
        g.drawText(&hs2[0], (i16)UX_TP_PAD, ty, (i32)1, (i32)0);
        g.drawText((u8*)":", (i16)(UX_TP_PAD + (i32)(2 * UX_TP_CELL)), ty, (i32)1, (i32)0);
        g.drawText(&ms[0], (i16)(UX_TP_PAD + (i32)(3 * UX_TP_CELL)), ty, (i32)1, (i32)0);
        if (showSeconds)
            {
            u8 ss[3];
            UXTimePicker.twoDigits(&ss[0], secondVal);
            g.drawText((u8*)":", (i16)(UX_TP_PAD + (i32)(5 * UX_TP_CELL)), ty, (i32)1, (i32)0);
            g.drawText(&ss[0], (i16)(UX_TP_PAD + (i32)(6 * UX_TP_CELL)), ty, (i32)1, (i32)0);
            }
        i16 ax = (i16)(b.w - (i16)16);
        g.fillTriangle((i16)(ax + (i16)6), (i16)(b.h / (i16)2 - (i16)7),
                       ax, (i16)(b.h / (i16)2 - (i16)2), (i16)(ax + (i16)12), (i16)(b.h / (i16)2 - (i16)2), (i32)1);
        g.fillTriangle((i16)(ax + (i16)6), (i16)(b.h / (i16)2 + (i16)7),
                       ax, (i16)(b.h / (i16)2 + (i16)2), (i16)(ax + (i16)12), (i16)(b.h / (i16)2 + (i16)2), (i32)1);
        }
    }
