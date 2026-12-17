// test_datepicker.xc — UXDatePicker year/month/day stepping with correct rollover + clamping.
#import <Stdio.xc>
#import "UXDatePicker.xc"
#import "UXDate.xc"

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

class Watcher : Object
    {
    i32 fired;
    void init(void)
        {
        fired = (i32)0;
        }
    void onDate(UXControl* sender)
        {
        fired = fired + (i32)1;
        }
    }

void main(void)
    {
    gFails = (i32)0;
    UXDatePicker* dp = new UXDatePicker();

    // day rollover across a month boundary
    dp.setDate(UXDate.make((i32)2026, (i32)1, (i32)31));
    dp.stepDay((i32)1);
    check("Jan 31 + 1 day -> Feb", dp.month(), (i32)2);
    check("...day 1", dp.day(), (i32)1);
    dp.stepDay((i32)-1);
    check("back to Jan", dp.month(), (i32)1);
    check("...day 31", dp.day(), (i32)31);

    // month step with day clamping: Jan 31 + 1 month -> Feb 28 (2026 not leap)
    dp.setDate(UXDate.make((i32)2026, (i32)1, (i32)31));
    dp.stepMonth((i32)1);
    check("Jan 31 +1 month -> Feb", dp.month(), (i32)2);
    check("...clamped to 28", dp.day(), (i32)28);

    // month step into a leap February keeps 29 available
    dp.setDate(UXDate.make((i32)2024, (i32)1, (i32)31));
    dp.stepMonth((i32)1);
    check("2024 Jan 31 +1 month -> Feb 29 (leap)", dp.day(), (i32)29);

    // month rollover across the year
    dp.setDate(UXDate.make((i32)2026, (i32)11, (i32)15));
    dp.stepMonth((i32)3);
    check("Nov +3 -> Feb", dp.month(), (i32)2);
    check("...year advanced", dp.year(), (i32)2027);
    dp.stepMonth((i32)-4);
    check("Feb -4 -> Oct", dp.month(), (i32)10);
    check("...year back", dp.year(), (i32)2026);

    // year step with Feb-29 clamping
    dp.setDate(UXDate.make((i32)2024, (i32)2, (i32)29));
    dp.stepYear((i32)1);
    check("2024-02-29 +1yr -> 2025", dp.year(), (i32)2025);
    check("...Feb 29 clamps to 28", dp.day(), (i32)28);
    dp.setDate(UXDate.make((i32)2024, (i32)2, (i32)29));
    dp.stepYear((i32)4);
    check("2024-02-29 +4yr -> 2028 (leap)", dp.year(), (i32)2028);
    check("...29 stays", dp.day(), (i32)29);

    // plain year step keeps the day
    dp.setDate(UXDate.make((i32)2026, (i32)6, (i32)15));
    dp.stepYear((i32)-10);
    check("year -10", dp.year(), (i32)2016);
    check("...month unchanged", dp.month(), (i32)6);
    check("...day unchanged", dp.day(), (i32)15);

    // the field face's layout: YYYY-MM-DD in 8px cells from x=6
    check("fieldAtX(0) is year", UXDatePicker.fieldAtX((i32)0), (i32)0);
    check("fieldAtX(41) is year", UXDatePicker.fieldAtX((i32)41), (i32)0);
    check("fieldAtX(42) is month", UXDatePicker.fieldAtX((i32)42), (i32)1);
    check("fieldAtX(65) is month", UXDatePicker.fieldAtX((i32)65), (i32)1);
    check("fieldAtX(66) is day", UXDatePicker.fieldAtX((i32)66), (i32)2);
    check("fieldAtX(85) is day", UXDatePicker.fieldAtX((i32)85), (i32)2);
    check("arrowAt left is no arrow", UXDatePicker.arrowAt((i32)99, (i32)5, (i32)120, (i32)24), (i32)0);
    check("arrowAt top is up", UXDatePicker.arrowAt((i32)110, (i32)5, (i32)120, (i32)24), (i32)1);
    check("arrowAt bottom is down", UXDatePicker.arrowAt((i32)110, (i32)20, (i32)120, (i32)24), (i32)-1);

    // interaction: a click on a field chooses it (no change, no action); the arrows step it and fire
    Watcher* w = new Watcher();
    dp.setAction(&w.onDate);
    dp.setDate(UXDate.make((i32)2026, (i32)1, (i32)31));
    check("day is the initial field", dp.selectedField(), (i32)2);
    dp.pressLocal((i32)10, (i32)10, (i32)120, (i32)24);
    check("click on the year chooses it", dp.selectedField(), (i32)0);
    check("choosing a field does not fire", w.fired, (i32)0);
    check("...nor change the date", dp.year(), (i32)2026);
    dp.pressLocal((i32)110, (i32)5, (i32)120, (i32)24);
    check("up on year", dp.year(), (i32)2027);
    check("...fires once", w.fired, (i32)1);
    dp.pressLocal((i32)50, (i32)10, (i32)120, (i32)24);
    check("click on the month chooses it", dp.selectedField(), (i32)1);
    dp.pressLocal((i32)110, (i32)20, (i32)120, (i32)24);
    check("down on month (Jan -> Dec)", dp.month(), (i32)12);
    check("...year back to 2026", dp.year(), (i32)2026);
    dp.pressLocal((i32)80, (i32)10, (i32)120, (i32)24);
    check("click on the day chooses it", dp.selectedField(), (i32)2);
    dp.pressLocal((i32)110, (i32)5, (i32)120, (i32)24);
    check("up on day rolls to Jan 1", dp.day(), (i32)1);
    check("...fires each change", w.fired, (i32)3);
    dp.stepDay((i32)1);
    check("programmatic stepDay does not fire", w.fired, (i32)3);

    // keyboard: Up/Down step the chosen field, Left/Right move between fields
    UXEvent* e = new UXEvent();
    dp.setDate(UXDate.make((i32)2026, (i32)1, (i32)31));
    dp.setField((i32)2);
    e.key = (u16)UX_KEY_UP;
    dp.keyDown(e);
    check("Up steps day to Feb 1", dp.month(), (i32)2);
    check("...day 1", dp.day(), (i32)1);
    check("...fires", w.fired, (i32)4);
    e.key = (u16)UX_KEY_LEFT;
    dp.keyDown(e);
    check("Left chooses month", dp.selectedField(), (i32)1);
    e.key = (u16)UX_KEY_LEFT;
    dp.keyDown(e);
    check("Left chooses year", dp.selectedField(), (i32)0);
    e.key = (u16)UX_KEY_LEFT;
    dp.keyDown(e);
    check("Left stays on year", dp.selectedField(), (i32)0);
    e.key = (u16)UX_KEY_RIGHT;
    dp.keyDown(e);
    check("Right chooses month", dp.selectedField(), (i32)1);
    dp.setDate(UXDate.make((i32)2026, (i32)3, (i32)31));
    e.key = (u16)UX_KEY_DOWN;
    dp.keyDown(e);
    check("Down steps month Mar -> Feb", dp.month(), (i32)2);
    check("...day clamped to 28", dp.day(), (i32)28);
    check("accepts the keyboard", dp.acceptsFirstResponder() ? (i32)1 : (i32)0, (i32)1);

    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: UXDatePicker — day/month/year stepping, rollover, day + leap clamping.\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", (i16)gFails);
        }
    }
