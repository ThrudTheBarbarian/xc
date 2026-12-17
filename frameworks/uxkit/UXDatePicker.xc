// UXDatePicker.xc — a date entry control (NSDatePicker in shape).
//
// Holds an UXDate and steps its year / month / day fields, using UXDate's exact civil-calendar maths so
// day rollover (Jan 31 + 1 day -> Feb 1), month rollover (+ day clamping: Jan 31 + 1 month -> Feb
// 28/29) and leap years are all correct.  The stepping model is pure and testable; drawing the fields
// + wiring steppers ride the UXControl seam.
//
// It is interactive on every backend: a click picks the field under it (year, month or day), the
// arrows at the right (or Up/Down when it has the keyboard) step that field, Left/Right move between
// fields, and each user change fires the UXControl action.
#import "UXView.xc"
#import "UXControl.xc"
#import "UXGraphics.xc"
#import "UXGeometry.xc"
#import "UXEvent.xc"
#import "UXDate.xc"

// The field face is one 8-pixel cell per character, 6 pixels in from the left: YYYY-MM-DD.
#define UX_DP_CELL 8
#define UX_DP_PAD 6

class UXDatePicker : UXControl
    {
    UXDate* dateVal;
    // The field the arrows and Up/Down step: 0 year, 1 month, 2 day.
    i32 field;
    void init(void)
        {
        super.init();
        dateVal = UXDate.make((i32)2000, (i32)1, (i32)1);
        field = (i32)2;
        }
    UXKind kind(void)
        {
        return UXKindView;
        }

    void setDate(UXDate* d)
        {
        dateVal = d;
        self.setNeedsDisplay();
        }
    UXDate* date(void)
        {
        return dateVal;
        }
    i32 year(void)
        {
        return dateVal.year;
        }
    i32 month(void)
        {
        return dateVal.month;
        }
    i32 day(void)
        {
        return dateVal.day;
        }

    // Choose the field later steps apply to (0 year, 1 month, 2 day).
    void setField(i32 f)
        {
        if (f < (i32)0 || f > (i32)2)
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

    static i32 daysInMonth(i32 y, i32 m)
        {
        if (m == (i32)2)
            {
            return UXDate.isLeapYear(y) ? (i32)29 : (i32)28;
            }
        if (m == (i32)4 || m == (i32)6 || m == (i32)9 || m == (i32)11)
            {
            return (i32)30;
            }
        return (i32)31;
        }

    // Day stepping goes through the day-number so it rolls across months/years exactly.
    void stepDay(i32 delta)
        {
        dateVal = dateVal.addingDays(delta);
        self.setNeedsDisplay();
        }

    void stepMonth(i32 delta)
        {
        i32 m = dateVal.month + delta;
        i32 y = dateVal.year;
        while (m > (i32)12)
            {
            m = m - (i32)12;
            y = y + (i32)1;
            }
        while (m < (i32)1)
            {
            m = m + (i32)12;
            y = y - (i32)1;
            }
        i32 d = dateVal.day;
        i32 dim = UXDatePicker.daysInMonth(y, m);
        // clamp (e.g. Jan 31 -> Feb 28/29)
        if (d > dim)
            {
            d = dim;
            }
        dateVal = UXDate.makeTime(y, m, d, dateVal.hour, dateVal.minute, dateVal.second);
        self.setNeedsDisplay();
        }
    void stepYear(i32 delta)
        {
        i32 y = dateVal.year + delta;
        i32 m = dateVal.month;
        i32 d = dateVal.day;
        i32 dim = UXDatePicker.daysInMonth(y, m);
        // Feb 29 in a non-leap year -> Feb 28
        if (d > dim)
            {
            d = dim;
            }
        dateVal = UXDate.makeTime(y, m, d, dateVal.hour, dateVal.minute, dateVal.second);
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
            self.stepYear(delta);
            }
        else if (field == (i32)1)
            {
            self.stepMonth(delta);
            }
        else
            {
            self.stepDay(delta);
            }
        self.fire();
        }

    // ---- layout and hit-testing (pure, so the tests can drive them) ----------
    // Where field f starts, and how many character cells wide it is.
    static i32 fieldStart(i32 f)
        {
        if (f == (i32)0)
            {
            return (i32)UX_DP_PAD;
            }
        if (f == (i32)1)
            {
            return (i32)UX_DP_PAD + (i32)(5 * UX_DP_CELL);
            }
        return (i32)UX_DP_PAD + (i32)(8 * UX_DP_CELL);
        }
    static i32 fieldChars(i32 f)
        {
        return f == (i32)0 ? (i32)4 : (i32)2;
        }
    // The field under local x: the hyphen gaps split at their middle.
    static i32 fieldAtX(i32 lx)
        {
        if (lx < (i32)UX_DP_PAD + (i32)(4 * UX_DP_CELL) + (i32)4)
            {
            return (i32)0;
            }
        if (lx < (i32)UX_DP_PAD + (i32)(7 * UX_DP_CELL) + (i32)4)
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
        i32 dir = UXDatePicker.arrowAt(lx, ly, w, h);
        if (dir != (i32)0)
            {
            self.applyStep(dir);
            return;
            }
        i32 f = UXDatePicker.fieldAtX(lx);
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
            if (field < (i32)2)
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
        out[2] = (u8)0;
        }
    static void fourDigits(u8* out, i32 v)
        {
        out[0] = (u8)((u8)48 + (u8)(v / (i32)1000));
        out[1] = (u8)((u8)48 + (u8)((v / (i32)100) % (i32)10));
        out[2] = (u8)((u8)48 + (u8)((v / (i32)10) % (i32)10));
        out[3] = (u8)((u8)48 + (u8)(v % (i32)10));
        out[4] = (u8)0;
        }

    // yyyy-MM-dd into a caller-lifetime buffer — the field face's text.
    void formatInto(u8* out)
        {
        UXDatePicker.fourDigits(out, dateVal.year);
        out[4] = (u8)45;
        UXDatePicker.twoDigits(&out[5], dateVal.month);
        out[7] = (u8)45;
        UXDatePicker.twoDigits(&out[8], dateVal.day);
        out[10] = (u8)0;
        }

    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        // a bordered field face with the ISO date — the up/down affordance at
        // the right edge marks it as steppable
        g.fillRect(UXGeom.make((i16)0, (i16)0, b.w, b.h), (i32)0);
        g.fillRect(UXGeom.make((i16)0, (i16)0, b.w, (i16)1), (i32)9);
        g.fillRect(UXGeom.make((i16)0, (i16)(b.h - (i16)1), b.w, (i16)1), (i32)9);
        g.fillRect(UXGeom.make((i16)0, (i16)0, (i16)1, b.h), (i32)9);
        g.fillRect(UXGeom.make((i16)(b.w - (i16)1), (i16)0, (i16)1, b.h), (i32)9);
        // the chosen field's box, behind its digits
        i32 hs = UXDatePicker.fieldStart(field);
        i32 hw = UXDatePicker.fieldChars(field) * (i32)UX_DP_CELL;
        g.fillRectRGB(UXGeom.make((i16)(hs - (i32)1), (i16)2, (i16)(hw + (i32)2), (i16)(b.h - (i16)4)),
                      (i32)198, (i32)220, (i32)248);
        i16 ty = (i16)((b.h - (i16)12) / (i16)2);
        u8 ys[5];
        UXDatePicker.fourDigits(&ys[0], dateVal.year);
        u8 ms[3];
        UXDatePicker.twoDigits(&ms[0], dateVal.month);
        u8 ds[3];
        UXDatePicker.twoDigits(&ds[0], dateVal.day);
        g.drawText(&ys[0], (i16)UX_DP_PAD, ty, (i32)1, (i32)0);
        g.drawText((u8*)"-", (i16)(UX_DP_PAD + (i32)(4 * UX_DP_CELL)), ty, (i32)1, (i32)0);
        g.drawText(&ms[0], (i16)(UX_DP_PAD + (i32)(5 * UX_DP_CELL)), ty, (i32)1, (i32)0);
        g.drawText((u8*)"-", (i16)(UX_DP_PAD + (i32)(7 * UX_DP_CELL)), ty, (i32)1, (i32)0);
        g.drawText(&ds[0], (i16)(UX_DP_PAD + (i32)(8 * UX_DP_CELL)), ty, (i32)1, (i32)0);
        i16 ax = (i16)(b.w - (i16)16);
        g.fillTriangle((i16)(ax + (i16)6), (i16)(b.h / (i16)2 - (i16)7),
                       ax, (i16)(b.h / (i16)2 - (i16)2), (i16)(ax + (i16)12), (i16)(b.h / (i16)2 - (i16)2), (i32)1);
        g.fillTriangle((i16)(ax + (i16)6), (i16)(b.h / (i16)2 + (i16)7),
                       ax, (i16)(b.h / (i16)2 + (i16)2), (i16)(ax + (i16)12), (i16)(b.h / (i16)2 + (i16)2), (i32)1);
        }
    }
