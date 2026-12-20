// UXDateTimePicker.xc — a day, and perhaps a time, chosen from lists: the year, month and day (the
// day list follows the month's length and leap years), then an hour and a minute.  Pop-up buttons,
// so every platform shows its own picker list and nothing is typed in a format.  The behaviour and
// API are the ones e3mail built for its date/time picker, now one copy in the toolkit.
//
//     UXDateTimePicker* p = UXDateTimePicker.make(true);
//     p.setValues(2026, 12, 18, 10, 30);
//     p.setOnChange(&self.picked);
//
// `make(false)` is the day-only variant.  The day clamps to the month's length whenever the year or
// month changes (Jan 31 -> Feb 28/29); `setTimeEnabled` greys the hour and minute out (an all-day
// choice) without forgetting them.  The getters answer the values picked now.
#import "UXView.xc"
#import "UXControl.xc"
#import "UXPopUpButton.xc"
#import "UXGeometry.xc"
#import "UXDate.xc"

#define UX_DTP_H 26

class UXDateTimePicker : UXView
    {
    UXPopUpButton* yearMenu;
    UXPopUpButton* monthMenu;
    UXPopUpButton* dayMenu;
    UXPopUpButton* hourMenu;
    UXPopUpButton* minuteMenu;
    UXLabel* colon;
    bool withTime;
    i32 y;
    i32 m;
    i32 d;
    i32 hh;
    i32 mm;
    callback onChange void(void);
    bool building;

    // The month's length in a year; a leap February has 29 days.
    static i32 daysIn(i32 yy, i32 mo)
        {
        return UXDate.daysInMonth(yy, mo);
        }

    static UXDateTimePicker* make(bool withTime)
        {
        UXDateTimePicker* p = new UXDateTimePicker();
        p.withTime = withTime;
        p.yearMenu = new UXPopUpButton();
        p.monthMenu = new UXPopUpButton();
        p.dayMenu = new UXPopUpButton();
        p.yearMenu.setAction(&p.changed);
        p.monthMenu.setAction(&p.changed);
        p.dayMenu.setAction(&p.changed);
        p.addSubview(p.yearMenu, UXGeom.make((i16)0, (i16)0, (i16)86, (i16)UX_DTP_H));
        p.addSubview(p.monthMenu, UXGeom.make((i16)92, (i16)0, (i16)110, (i16)UX_DTP_H));
        p.addSubview(p.dayMenu, UXGeom.make((i16)208, (i16)0, (i16)60, (i16)UX_DTP_H));
        if (withTime)
            {
            p.hourMenu = new UXPopUpButton();
            p.minuteMenu = new UXPopUpButton();
            p.hourMenu.setAction(&p.changed);
            p.minuteMenu.setAction(&p.changed);
            p.colon = new UXLabel();
            p.colon.setText((u8*)":");
            p.addSubview(p.hourMenu, UXGeom.make((i16)0, (i16)(UX_DTP_H + 6), (i16)70, (i16)UX_DTP_H));
            p.addSubview(p.colon, UXGeom.make((i16)70, (i16)(UX_DTP_H + 6), (i16)14, (i16)UX_DTP_H));
            p.addSubview(p.minuteMenu, UXGeom.make((i16)84, (i16)(UX_DTP_H + 6), (i16)70, (i16)UX_DTP_H));
            for (i32 v = (i32)0; v < (i32)24; v = v + (i32)1)
                {
                p.hourMenu.addItem(String.withFormat("%02d", v).cString(), v);
                }
            for (i32 v = (i32)0; v < (i32)60; v = v + (i32)1)
                {
                p.minuteMenu.addItem(String.withFormat("%02d", v).cString(), v);
                }
            }
        UXDate* now = UXDate.currentDateLocal();
        i32 ny = now != (UXDate*)0 ? now.year : (i32)2026;
        i32 nm = now != (UXDate*)0 ? now.month : (i32)1;
        i32 nd = now != (UXDate*)0 ? now.day : (i32)1;
        p.setValues(ny, nm, nd, (i32)10, (i32)0);
        return p;
        }

    void _buildYears(void)
        {
        yearMenu.removeAllItems();
        UXDate* now = UXDate.currentDateLocal();
        i32 ny = now != (UXDate*)0 ? now.year : y;
        i32 lo = ny - (i32)5;
        i32 hi = ny + (i32)10;
        if (y < lo) { lo = y; }
        if (y > hi) { hi = y; }
        for (i32 v = lo; v <= hi; v = v + (i32)1)
            {
            yearMenu.addItem(String.withFormat("%d", v).cString(), v);
            }
        yearMenu.selectByTag(y);
        }

    void _buildMonths(void)
        {
        monthMenu.removeAllItems();
        string names[12] = { "January", "February", "March", "April", "May", "June", "July", "August",
                             "September", "October", "November", "December" };
        for (i32 v = (i32)1; v <= (i32)12; v = v + (i32)1)
            {
            monthMenu.addItem(names[v - (i32)1], v);
            }
        monthMenu.selectByTag(m);
        }

    void _buildDays(void)
        {
        dayMenu.removeAllItems();
        i32 dim = UXDateTimePicker.daysIn(y, m);
        if (d > dim)
            {
            d = dim;
            }
        for (i32 v = (i32)1; v <= dim; v = v + (i32)1)
            {
            dayMenu.addItem(String.withFormat("%d", v).cString(), v);
            }
        dayMenu.selectByTag(d);
        }

    // The day and time picked.  Out-of-range values are clamped (the day to the month's last;
    // the year to 1900..2999).
    void setValues(i32 yy, i32 mo, i32 dd, i32 h, i32 mi)
        {
        if (yy < (i32)1900) { yy = (i32)1900; }
        if (yy > (i32)2999) { yy = (i32)2999; }
        if (mo < (i32)1) { mo = (i32)1; }
        if (mo > (i32)12) { mo = (i32)12; }
        i32 dim = UXDateTimePicker.daysIn(yy, mo);
        if (dd < (i32)1) { dd = (i32)1; }
        if (dd > dim) { dd = dim; }
        if (h < (i32)0) { h = (i32)0; }
        if (h > (i32)23) { h = (i32)23; }
        if (mi < (i32)0) { mi = (i32)0; }
        if (mi > (i32)59) { mi = (i32)59; }
        y = yy;
        m = mo;
        d = dd;
        hh = h;
        mm = mi;
        building = true;
        self._buildYears();
        self._buildMonths();
        self._buildDays();
        if (withTime && hourMenu != (UXPopUpButton*)0)
            {
            hourMenu.selectByTag(hh);
            minuteMenu.selectByTag(mm);
            }
        building = false;
        }
    void setDate(UXDate* date)
        {
        if (date == (UXDate*)0)
            {
            return;
            }
        self.setValues(date.year, date.month, date.day, date.hour, date.minute);
        }

    i32 year(void) { return y; }
    i32 month(void) { return m; }
    i32 day(void) { return d; }
    i32 hour(void) { return hh; }
    i32 minute(void) { return mm; }

    // Enable or grey the hour and minute (an all-day choice); the values stay.
    void setTimeEnabled(bool on)
        {
        if (withTime && hourMenu != (UXPopUpButton*)0)
            {
            hourMenu.setEnabled(on);
            minuteMenu.setEnabled(on);
            }
        }
    bool isTimeEnabled(void)
        {
        return withTime && hourMenu != (UXPopUpButton*)0 ? hourMenu.isEnabled() : false;
        }

    void setOnChange(callback c void(void))
        {
        onChange = c;
        }

    // A list chose: the day list is rebuilt when the month or year changes (and the day clamped).
    void changed(UXControl* c)
        {
        if (building)
            {
            return;
            }
        building = true;
        i32 ny = yearMenu.selectedTag() >= (i32)0 ? yearMenu.selectedTag() : y;
        i32 nm = monthMenu.selectedTag() >= (i32)1 ? monthMenu.selectedTag() : m;
        bool relist = ny != y || nm != m;
        y = ny;
        m = nm;
        if (relist)
            {
            self._buildDays();
            }
        i32 nd = dayMenu.selectedTag() >= (i32)1 ? dayMenu.selectedTag() : d;
        i32 dim = UXDateTimePicker.daysIn(y, m);
        if (nd > dim)
            {
            nd = dim;
            }
        d = nd;
        if (withTime && hourMenu != (UXPopUpButton*)0)
            {
            i32 nh = hourMenu.selectedTag();
            i32 nmi = minuteMenu.selectedTag();
            if (nh >= (i32)0) { hh = nh; }
            if (nmi >= (i32)0) { mm = nmi; }
            }
        building = false;
        if (onChange)
            {
            onChange();
            }
        }
    }
