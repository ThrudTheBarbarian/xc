// test_timepicker.xc — UXTimePicker: wrapping steps, field layout, arrows, clicks and keys.
#import <Stdio.xc>
#import "UXTimePicker.xc"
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

class Watch : Object
    {
    i32 fired;
    void init(void)
        {
        fired = (i32)0;
        }
    void onChange(UXControl* sender)
        {
        fired = fired + (i32)1;
        }
    }

void main(void)
    {
    gFails = (i32)0;
    UXTimePicker* tp = new UXTimePicker();
    check("default hour 0", tp.hour(), (i32)0);
    check("default minute 0", tp.minute(), (i32)0);
    check("seconds hidden by default", tp.showsSeconds() ? (i32)1 : (i32)0, (i32)0);

    // setTime wraps into the fields' ranges
    tp.setTime((i32)25, (i32)75);
    check("25h wraps to 1", tp.hour(), (i32)1);
    check("75m wraps to 15", tp.minute(), (i32)15);
    tp.setTime((i32)-1, (i32)-1);
    check("-1h wraps to 23", tp.hour(), (i32)23);
    check("-1m wraps to 59", tp.minute(), (i32)59);

    // stepping wraps within its field
    tp.setTime((i32)23, (i32)59);
    tp.stepHour((i32)1);
    check("23 + 1 hour -> 0", tp.hour(), (i32)0);
    tp.stepHour((i32)-1);
    check("0 - 1 hour -> 23", tp.hour(), (i32)23);
    tp.stepMinute((i32)1);
    check("59 + 1 minute -> 0", tp.minute(), (i32)0);
    tp.stepMinute((i32)-1);
    check("0 - 1 minute -> 59", tp.minute(), (i32)59);
    tp.setSeconds((i32)59);
    tp.stepSecond((i32)1);
    check("59 + 1 second -> 0", tp.second(), (i32)0);
    tp.stepSecond((i32)-1);
    check("0 - 1 second -> 59", tp.second(), (i32)59);

    // a date supplies all three fields
    tp.setDate(UXDate.makeTime((i32)2026, (i32)7, (i32)4, (i32)8, (i32)5, (i32)9));
    check("hour from date", tp.hour(), (i32)8);
    check("minute from date", tp.minute(), (i32)5);
    check("second from date", tp.second(), (i32)9);

    // HH:MM and HH:MM:SS text
    u8 buf[12];
    tp.formatInto(&buf[0]);
    check("HH:MM text tens", (i32)buf[0], (i32)'0');
    check("HH:MM text ones", (i32)buf[1], (i32)'0' + (i32)8);
    check("HH:MM text colon", (i32)buf[2], (i32)':');
    check("HH:MM text ends after minute", (i32)buf[5], (i32)0);
    tp.setShowsSeconds(true);
    tp.formatInto(&buf[0]);
    check("HH:MM:SS text second colon", (i32)buf[5], (i32)':');
    check("HH:MM:SS text seconds", (i32)buf[7], (i32)'0' + (i32)9);
    check("HH:MM:SS text ends", (i32)buf[8], (i32)0);

    // layout: HH:MM in 8px cells from x=6
    check("hour is field 0", UXTimePicker.fieldAtX((i32)0, false), (i32)0);
    check("boundary 25 is hour", UXTimePicker.fieldAtX((i32)25, false), (i32)0);
    check("boundary 26 is minute", UXTimePicker.fieldAtX((i32)26, false), (i32)1);
    check("with seconds, 49 is minute", UXTimePicker.fieldAtX((i32)49, true), (i32)1);
    check("with seconds, 50 is second", UXTimePicker.fieldAtX((i32)50, true), (i32)2);
    check("arrowAt left is no arrow", UXTimePicker.arrowAt((i32)99, (i32)5, (i32)120, (i32)24), (i32)0);
    check("arrowAt top is up", UXTimePicker.arrowAt((i32)110, (i32)5, (i32)120, (i32)24), (i32)1);
    check("arrowAt bottom is down", UXTimePicker.arrowAt((i32)110, (i32)20, (i32)120, (i32)24), (i32)-1);

    // interaction: clicks choose a field, arrows step it and fire the action
    Watch* w = new Watch();
    tp.setAction(&w.onChange);
    tp.setShowsSeconds(false);
    tp.setTime((i32)10, (i32)59);
    check("minute is the initial field", tp.selectedField(), (i32)1);
    tp.pressLocal((i32)10, (i32)10, (i32)120, (i32)24);
    check("click on the hour chooses it", tp.selectedField(), (i32)0);
    check("choosing a field does not fire", w.fired, (i32)0);
    tp.pressLocal((i32)110, (i32)5, (i32)120, (i32)24);
    check("up on hour", tp.hour(), (i32)11);
    check("...fires once", w.fired, (i32)1);
    tp.pressLocal((i32)40, (i32)10, (i32)120, (i32)24);
    check("click on the minute chooses it", tp.selectedField(), (i32)1);
    tp.pressLocal((i32)110, (i32)5, (i32)120, (i32)24);
    check("up on minute wraps 59 -> 0", tp.minute(), (i32)0);
    check("...hour unchanged", tp.hour(), (i32)11);
    check("...fires", w.fired, (i32)2);
    tp.stepHour((i32)1);
    check("programmatic stepHour does not fire", w.fired, (i32)2);

    // keyboard: Up/Down step the chosen field, Left/Right move between fields (seconds when shown)
    UXEvent* e = new UXEvent();
    tp.setShowsSeconds(true);
    tp.setTime((i32)23, (i32)59);
    tp.setSeconds((i32)59);
    tp.setField((i32)2);
    check("seconds field is selectable when shown", tp.selectedField(), (i32)2);
    e.key = (u16)UX_KEY_UP;
    tp.keyDown(e);
    check("Up wraps seconds 59 -> 0", tp.second(), (i32)0);
    check("...fires", w.fired, (i32)3);
    e.key = (u16)UX_KEY_LEFT;
    tp.keyDown(e);
    check("Left chooses minute", tp.selectedField(), (i32)1);
    e.key = (u16)UX_KEY_UP;
    tp.keyDown(e);
    check("Up wraps minute 59 -> 0", tp.minute(), (i32)0);
    e.key = (u16)UX_KEY_LEFT;
    tp.keyDown(e);
    check("Left chooses hour", tp.selectedField(), (i32)0);
    e.key = (u16)UX_KEY_DOWN;
    tp.keyDown(e);
    check("Down wraps hour 23 -> 22", tp.hour(), (i32)22);
    tp.setField((i32)2);
    tp.setShowsSeconds(false);
    check("hiding seconds returns to minute", tp.selectedField(), (i32)1);
    check("accepts the keyboard", tp.acceptsFirstResponder() ? (i32)1 : (i32)0, (i32)1);

    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: UXTimePicker — wrapping steps, fields, clicks, keys.\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", (i16)gFails);
        }
    }
