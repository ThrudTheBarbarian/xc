// test_datetimepicker.xc — UXDateTimePicker: the pop-up-list day and optional time, day list
// following month length and leap years, clamping, time enable/disable, change callback.
#import <Stdio.xc>
#import "UXDateTimePicker.xc"

i32 gFails;
void check(u8* what, i32 got, i32 want)
    {
    if (got == want)
        {
        Stdio.printf("  ok   %s = %d\n", what, (i16)got);
        }
    else
        {
        Stdio.printf("  FAIL %s = %d (want %d)\n", what, (i16)got, (i16)want);
        gFails = gFails + (i32)1;
        }
    }
void checkTrue(u8* what, bool ok)
    {
    check(what, ok ? (i32)1 : (i32)0, (i32)1);
    }

class Watch : Object
    {
    i32 changes;
    void init(void) { changes = (i32)0; }
    void changed(void) { changes = changes + (i32)1; }
    }

void main(void)
    {
    gFails = (i32)0;
    check("days in Feb 2024", UXDateTimePicker.daysIn((i32)2024, (i32)2), (i32)29);
    check("days in Feb 2025", UXDateTimePicker.daysIn((i32)2025, (i32)2), (i32)28);
    check("days in Apr", UXDateTimePicker.daysIn((i32)2026, (i32)4), (i32)30);
    check("days in Dec", UXDateTimePicker.daysIn((i32)2026, (i32)12), (i32)31);

    UXDateTimePicker* p = UXDateTimePicker.make(false);
    p.setValues((i32)2024, (i32)2, (i32)29, (i32)8, (i32)30);
    check("year", p.year(), (i32)2024);
    check("month", p.month(), (i32)2);
    check("day", p.day(), (i32)29);
    check("day list has 29", p.dayMenu.count(), (i32)29);
    check("year list around today", p.yearMenu.selectedTag(), (i32)2024);
    check("month list named", p.monthMenu.selectedTag(), (i32)2);

    // changing the year to a non-leap one clamps the day and rebuilds the day list
    p.yearMenu.selectByTag((i32)2025);
    p.changed((UXControl*)p.yearMenu);
    check("2025: year", p.year(), (i32)2025);
    check("2025: day clamped to 28", p.day(), (i32)28);
    check("2025: day list has 28", p.dayMenu.count(), (i32)28);
    // month 1 to month 4 changes the day count to 30
    p.monthMenu.selectByTag((i32)4);
    p.changed((UXControl*)p.monthMenu);
    check("Apr: day list has 30", p.dayMenu.count(), (i32)30);

    // setValues clamps everything
    p.setValues((i32)1800, (i32)13, (i32)99, (i32)25, (i32)70);
    check("year clamps low", p.year(), (i32)1900);
    check("month clamps high", p.month(), (i32)12);
    check("day clamps to Dec's 31", p.day(), (i32)31);
    check("hour clamps", p.hour(), (i32)23);
    check("minute clamps", p.minute(), (i32)59);

    UXDateTimePicker* t = UXDateTimePicker.make(true);
    Watch* w = new Watch();
    t.setOnChange(&w.changed);
    t.setValues((i32)2026, (i32)12, (i32)18, (i32)10, (i32)30);
    check("time hour", t.hour(), (i32)10);
    check("time minute", t.minute(), (i32)30);
    check("hour list 24", t.hourMenu.count(), (i32)24);
    check("minute list 60", t.minuteMenu.count(), (i32)60);
    checkTrue("time enabled", t.isTimeEnabled());
    t.setTimeEnabled(false);
    checkTrue("time greyed", !t.isTimeEnabled());
    checkTrue("hour and minute disabled", !t.hourMenu.isEnabled() && !t.minuteMenu.isEnabled());
    t.setTimeEnabled(true);
    checkTrue("time re-enabled", t.isTimeEnabled());

    // a user choice fires onChange once; changing the month rebuilds days and clamps
    t.monthMenu.selectByTag((i32)2);
    t.changed((UXControl*)t.monthMenu);
    check("change callback fired", w.changes, (i32)1);
    check("Feb: day clamped to 18", t.day(), (i32)18);
    t.hourMenu.selectByTag((i32)14);
    t.changed((UXControl*)t.hourMenu);
    check("hour picked", t.hour(), (i32)14);
    check("callback fired again", w.changes, (i32)2);

    // a date sets all the fields
    UXDate* dd = UXDate.makeTime((i32)2027, (i32)6, (i32)15, (i32)9, (i32)45, (i32)0);
    t.setDate(dd);
    check("setDate month", t.month(), (i32)6);
    check("setDate day", t.day(), (i32)15);
    check("setDate hour", t.hour(), (i32)9);
    check("setDate minute", t.minute(), (i32)45);

    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: UXDateTimePicker — lists, day list by month, clamping, time, callback.\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", (i16)gFails);
        }
    }
