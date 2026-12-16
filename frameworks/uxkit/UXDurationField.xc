// UXDurationField.xc — a length of time as one control: a count and a unit ("6 months", "30 days").
//
//     UXDurationField* d = new UXDurationField();
//     d.setUnits(UX_DUR_UNIT_BIT(UX_DUR_DAYS) | UX_DUR_UNIT_BIT(UX_DUR_MONTHS));
//     d.setValue((i32)6, (i32)UX_DUR_MONTHS);
//     d.setAction(&self.silenceChanged);
//     content.addSubview(d, UXGeom.make((i16)20, (i16)20, (i16)200, (i16)28));
//     ...
//     UXDate* when = d.after(UXDate.currentDate());   // 6 months on, by the calendar
//
// A digits-only text field for the count and a popup for the unit, whose names follow the count
// ("1 day", "2 days").  The app chooses the units offered and, per unit, the range the count may take;
// a count typed out of range is held to it when editing ends.  The action fires on every change of
// value.  Minutes, hours, days and weeks are fixed lengths; months and years are calendar units, so
// after() applies them by the calendar (31 January plus one month is 28 or 29 February), and
// seconds() and days() give them as 30 and 365 days.  It reads to assistive technology as "6 months".
#import "UXView.xc"
#import "UXControl.xc" // UXTextField
#import "UXPopUpButton.xc"
#import "UXString.xc"
#import "UXDate.xc"

#define UX_DUR_MINUTES 1
#define UX_DUR_HOURS 2
#define UX_DUR_DAYS 3
#define UX_DUR_WEEKS 4
#define UX_DUR_MONTHS 5
#define UX_DUR_YEARS 6
#define UX_DUR_UNIT_BIT(u) ((u32)1 << (u32)(u))
#define UX_DUR_ALL_UNITS ((u32)$7E)
#define UX_DUR_FIELD_W 56
#define UX_DUR_GAP 6

class UXDurationField : UXControl
    {
    UXTextField* field;
    UXPopUpButton* popup;
    i32 count;
    i32 unit;
    u32 units;      // UX_DUR_UNIT_BIT of each unit offered
    i32 minOf[7];   // per unit, the least count
    i32 maxOf[7];   // per unit, the most
    u8 said[48];    // what it reads as: "6 months"
    bool built;
    void init(void)
        {
        super.init();
        field = new UXTextField();
        popup = new UXPopUpButton();
        count = (i32)1;
        unit = (i32)UX_DUR_DAYS;
        units = (u32)UX_DUR_ALL_UNITS;
        for (i32 u = (i32)0; u < (i32)7; u = u + (i32)1)
            {
            minOf[u] = (i32)1;
            maxOf[u] = (i32)999;
            }
        said[0] = (u8)0;
        built = false;
        field.setOnChange(&self.countTyped);
        field.setOnEndEditing(&self.countDone);
        popup.setAction(&self.unitChosen);
        }
    // a container of native controls, not a button of its own
    UXKind kind(void)
        {
        return UXKindView;
        }
    // Given the keyboard, the field types in its number.
    UXView* keyFocusTarget(void)
        {
        return (UXView*)field;
        }
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        self.addSubview(field, UXGeom.make((i16)0, (i16)0, (i16)UX_DUR_FIELD_W, frame.h));
        self.addSubview(popup, UXGeom.make((i16)(UX_DUR_FIELD_W + UX_DUR_GAP), (i16)0, (i16)((i32)frame.w - (i32)UX_DUR_FIELD_W - (i32)UX_DUR_GAP), frame.h));
        built = true;
        self.showValue();
        }
    void setFrame(UXRect f)
        {
        super.setFrame(f);
        if (built)
            {
            field.setFrame(UXGeom.make((i16)0, (i16)0, (i16)UX_DUR_FIELD_W, f.h));
            popup.setFrame(UXGeom.make((i16)(UX_DUR_FIELD_W + UX_DUR_GAP), (i16)0, (i16)((i32)f.w - (i32)UX_DUR_FIELD_W - (i32)UX_DUR_GAP), f.h));
            }
        }

    // ---- the value ----------------------------------------------------------------------------
    // A count and a unit (UX_DUR_*); the count is held to the unit's range, and a unit not offered is
    // offered from now on.  Does not fire the action: that is for the user's changes.
    void setValue(i32 c, i32 u)
        {
        if (u < (i32)UX_DUR_MINUTES || u > (i32)UX_DUR_YEARS)
            {
            return;
            }
        units = units | UX_DUR_UNIT_BIT(u);
        unit = u;
        count = self.held(c, u);
        self.showValue();
        }
    i32 countValue(void)
        {
        return count;
        }
    i32 unitValue(void)
        {
        return unit;
        }
    // The units offered, as UX_DUR_UNIT_BIT(u) | ...; 0 is all of them.  If the current unit is no
    // longer offered, the value moves to the first one that is.
    void setUnits(u32 mask)
        {
        units = (mask & (u32)UX_DUR_ALL_UNITS) != (u32)0 ? (mask & (u32)UX_DUR_ALL_UNITS) : (u32)UX_DUR_ALL_UNITS;
        if ((units & UX_DUR_UNIT_BIT(unit)) == (u32)0)
            {
            for (i32 u = (i32)UX_DUR_MINUTES; u <= (i32)UX_DUR_YEARS; u = u + (i32)1)
                {
                if ((units & UX_DUR_UNIT_BIT(u)) != (u32)0)
                    {
                    unit = u;
                    break;
                    }
                }
            }
        count = self.held(count, unit);
        self.showValue();
        }
    u32 offeredUnits(void)
        {
        return units;
        }
    // The range of counts for one unit, or for every unit with u = 0.
    void setRange(i32 u, i32 least, i32 most)
        {
        if (most < least)
            {
            return;
            }
        for (i32 k = (i32)UX_DUR_MINUTES; k <= (i32)UX_DUR_YEARS; k = k + (i32)1)
            {
            if (u == (i32)0 || u == k)
                {
                minOf[k] = least;
                maxOf[k] = most;
                }
            }
        count = self.held(count, unit);
        self.showValue();
        }
    i32 minimumFor(i32 u)
        {
        return u >= (i32)UX_DUR_MINUTES && u <= (i32)UX_DUR_YEARS ? minOf[u] : (i32)0;
        }
    i32 maximumFor(i32 u)
        {
        return u >= (i32)UX_DUR_MINUTES && u <= (i32)UX_DUR_YEARS ? maxOf[u] : (i32)0;
        }

    // ---- what the value means -------------------------------------------------------------------
    // Months and years: lengths that depend on where they start.
    static bool isCalendarUnit(i32 u)
        {
        return u == (i32)UX_DUR_MONTHS || u == (i32)UX_DUR_YEARS;
        }
    bool isCalendar(void)
        {
        return UXDurationField.isCalendarUnit(unit);
        }
    // The length in seconds; a month as 30 days and a year as 365 for the calendar units.
    static i64 secondsOf(i32 c, i32 u)
        {
        i64 n = (i64)c;
        if (u == (i32)UX_DUR_MINUTES)
            {
            return n * (i64)60;
            }
        if (u == (i32)UX_DUR_HOURS)
            {
            return n * (i64)3600;
            }
        if (u == (i32)UX_DUR_DAYS)
            {
            return n * (i64)86400;
            }
        if (u == (i32)UX_DUR_WEEKS)
            {
            return n * (i64)604800;
            }
        if (u == (i32)UX_DUR_MONTHS)
            {
            return n * (i64)2592000;
            }
        return n * (i64)31536000;
        }
    i64 seconds(void)
        {
        return UXDurationField.secondsOf(count, unit);
        }
    // Whole days (a part day rounds down); a month as 30 and a year as 365.
    i64 days(void)
        {
        return self.seconds() / (i64)86400;
        }
    // The date this long after from, months and years by the calendar, in from's zone.
    UXDate* after(UXDate* from)
        {
        if (from == (UXDate*)0)
            {
            return (UXDate*)0;
            }
        if (unit == (i32)UX_DUR_MONTHS)
            {
            return from.addingMonths(count);
            }
        if (unit == (i32)UX_DUR_YEARS)
            {
            return from.addingYears(count);
            }
        if (unit == (i32)UX_DUR_WEEKS)
            {
            return from.addingWeeks(count);
            }
        if (unit == (i32)UX_DUR_DAYS)
            {
            return from.addingDays(count);
            }
        if (unit == (i32)UX_DUR_HOURS)
            {
            return from.addingHours(count);
            }
        return from.addingMinutes(count);
        }
    // A unit's name for a count: "day" for 1, "days" otherwise.
    static u8* unitName(i32 u, i32 c)
        {
        bool one = c == (i32)1;
        if (u == (i32)UX_DUR_MINUTES)
            {
            return one ? (u8*)"minute" : (u8*)"minutes";
            }
        if (u == (i32)UX_DUR_HOURS)
            {
            return one ? (u8*)"hour" : (u8*)"hours";
            }
        if (u == (i32)UX_DUR_DAYS)
            {
            return one ? (u8*)"day" : (u8*)"days";
            }
        if (u == (i32)UX_DUR_WEEKS)
            {
            return one ? (u8*)"week" : (u8*)"weeks";
            }
        if (u == (i32)UX_DUR_MONTHS)
            {
            return one ? (u8*)"month" : (u8*)"months";
            }
        return one ? (u8*)"year" : (u8*)"years";
        }
    // A unit from its name, singular or plural ("day", "days"); 0 if none.
    static i32 unitNamed(u8* s)
        {
        if (s == (u8*)0)
            {
            return (i32)0;
            }
        for (i32 u = (i32)UX_DUR_MINUTES; u <= (i32)UX_DUR_YEARS; u = u + (i32)1)
            {
            if (UXPopUpButton.streq(s, UXDurationField.unitName(u, (i32)1)) || UXPopUpButton.streq(s, UXDurationField.unitName(u, (i32)2)))
                {
                return u;
                }
            }
        return (i32)0;
        }
    // The units named in a list, "days|months" (singular or plural; unknown names are skipped), as
    // UX_DUR_UNIT_BIT bits; 0 when none is known.
    static u32 unitsFromList(u8* list)
        {
        if (list == (u8*)0)
            {
            return (u32)0;
            }
        u32 m = (u32)0;
        u8 word[16];
        i32 k = (i32)0;
        i32 i = (i32)0;
        while (true)
            {
            u8 c = list[i];
            if (c == (u8)'|' || c == (u8)',' || c == (u8)' ' || c == (u8)0)
                {
                word[k] = (u8)0;
                i32 u = UXDurationField.unitNamed(&word[0]);
                if (u != (i32)0)
                    {
                    m = m | UX_DUR_UNIT_BIT(u);
                    }
                k = (i32)0;
                if (c == (u8)0)
                    {
                    break;
                    }
                }
            else if (k < (i32)15)
                {
                word[k] = c >= (u8)'A' && c <= (u8)'Z' ? c + (u8)32 : c;
                k = k + (i32)1;
                }
            i = i + (i32)1;
            }
        return m;
        }
    // "6 months": what the control reads as.
    u8* description(void)
        {
        return &said[0];
        }

    // ---- inside ----------------------------------------------------------------------------------
    i32 held(i32 c, i32 u)
        {
        i32 lo = minOf[u];
        i32 hi = maxOf[u];
        return c < lo ? lo : (c > hi ? hi : c);
        }
    // the field, the popup (its names for this count, the unit selected) and the words read out
    void showValue(void)
        {
        u8 num[16];
        i32 n = count < (i32)0 ? (i32)0 : count;
        i32 k = (i32)0;
        u8 rev[16];
        if (n == (i32)0)
            {
            rev[0] = (u8)'0';
            k = (i32)1;
            }
        while (n > (i32)0 && k < (i32)15)
            {
            rev[k] = (u8)((i32)'0' + n % (i32)10);
            k = k + (i32)1;
            n = n / (i32)10;
            }
        for (i32 i = (i32)0; i < k; i = i + (i32)1)
            {
            num[i] = rev[k - (i32)1 - i];
            }
        num[k] = (u8)0;
        u8* name = UXDurationField.unitName(unit, count);
        i32 j = (i32)0;
        for (i32 i = (i32)0; num[i] != (u8)0 && j < (i32)46; i = i + (i32)1)
            {
            said[j] = num[i];
            j = j + (i32)1;
            }
        said[j] = (u8)' ';
        j = j + (i32)1;
        for (i32 i = (i32)0; name[i] != (u8)0 && j < (i32)47; i = i + (i32)1)
            {
            said[j] = name[i];
            j = j + (i32)1;
            }
        said[j] = (u8)0;
        self.setAccessibilityValue(&said[0]);
        if (!built)
            {
            return;
            }
        if (!UXPopUpButton.streq(field.text(), &num[0]))
            {
            field.setText(&num[0]);
            }
        popup.removeAllItems();
        for (i32 u = (i32)UX_DUR_MINUTES; u <= (i32)UX_DUR_YEARS; u = u + (i32)1)
            {
            if ((units & UX_DUR_UNIT_BIT(u)) != (u32)0)
                {
                popup.addItem(UXDurationField.unitName(u, count), u);
                }
            }
        popup.selectByTag(unit);
        popup.setNeedsDisplay();
        self.setNeedsDisplay();
        }
    // the digits typed, as a count; -1 when there are none
    static i32 parseCount(u8* s)
        {
        if (s == (u8*)0)
            {
            return (i32)-1;
            }
        i32 v = (i32)0;
        bool any = false;
        for (i32 i = (i32)0; s[i] != (u8)0; i = i + (i32)1)
            {
            if (s[i] >= (u8)'0' && s[i] <= (u8)'9')
                {
                if (v < (i32)100000000)
                    {
                    v = v * (i32)10 + (i32)(s[i] - (u8)'0');
                    }
                any = true;
                }
            }
        return any ? v : (i32)-1;
        }
    // each keystroke: a count in range takes effect at once (the names follow it); one out of range
    // waits for the end of editing
    void countTyped(UXTextField* f)
        {
        i32 c = UXDurationField.parseCount(f.text());
        if (c < (i32)0 || c != self.held(c, unit) || c == count)
            {
            return;
            }
        count = c;
        self.showValue();
        self.fire();
        }
    void countDone(UXTextField* f)
        {
        i32 c = UXDurationField.parseCount(f.text());
        i32 h = c < (i32)0 ? count : self.held(c, unit);
        bool changed = h != count;
        count = h;
        self.showValue();
        if (changed)
            {
            self.fire();
            }
        }
    void unitChosen(UXControl* sender)
        {
        i32 u = popup.selectedTag();
        if (u < (i32)UX_DUR_MINUTES || u > (i32)UX_DUR_YEARS || u == unit)
            {
            return;
            }
        unit = u;
        count = self.held(count, unit);
        self.showValue();
        self.fire();
        }
    }
