//xtc-na: xt6502 m68k xtos arm9 — no wall clock on those targets
// foundation_date.xc — Date: the wall clock as i64 seconds and nanoseconds since
// 1970, civil dates in UTC (both ways, before 1970 and after 2038), weekdays,
// arithmetic and order, RFC 3339 and RFC 5322 out and in (offsets, fractions,
// obsolete zones, comments, two-digit years), and the refusals.
#import "Foundation.xc"
#import "Date.xc"
#import "Stdio.xc"

i32 gFails;
void check(u8* what, bool ok)
    {
    if (ok)
        Stdio.printf("  ok   %s\n", what);
    else
        {
        Stdio.printf("  FAIL %s\n", what);
        gFails = gFails + (i32)1;
        }
    }
String* S(u8* c)
    {
    return String.withCString(c);
    }
bool is(String* s, u8* want)
    {
    bool ok = s != 0 && s.equals(String.withCString(want));
    if (!ok)
        Stdio.printf("    (got '%s', wanted '%s')\n", s != 0 ? s.cString() : (u8*)"(null)", want);
    return ok;
    }
bool ymd(Date* d, i32 y, i32 m, i32 day)
    {
    i32 a = (i32)0;
    i32 b = (i32)0;
    i32 c = (i32)0;
    d.utcDate(&a, &b, &c);
    return a == y && b == m && c == day;
    }

void main(void)
    {
    // the clock
    Date* now = Date.now();
    i32 y = (i32)0;
    i32 m = (i32)0;
    i32 d = (i32)0;
    now.utcDate(&y, &m, &d);
    check("now() is in a plausible year", y >= (i32)2025 && y < (i32)2200);
    Date* later = Date.now();
    check("the clock does not run backwards between two readings", !later.isBefore(now) || now.secondsSince(later) < (i64)2);

    // civil dates
    Date* epoch = Date.withEpoch((i64)0, (i32)0);
    check("the epoch is 1970-01-01, a Thursday", ymd(epoch, (i32)1970, (i32)1, (i32)1) && epoch.utcWeekday() == (i32)4);
    Date* t2038 = Date.withEpoch((i64)2147483648, (i32)0);
    check("2^31 seconds is 2038-01-19 (no overflow past it)", ymd(t2038, (i32)2038, (i32)1, (i32)19));
    Date* far = Date.fromUTC((i32)9999, (i32)12, (i32)31, (i32)23, (i32)59, (i32)59);
    check("9999-12-31T23:59:59 round-trips", far.epochSeconds() == (i64)253402300799 && ymd(far, (i32)9999, (i32)12, (i32)31));
    Date* before = Date.fromUTC((i32)1969, (i32)12, (i32)31, (i32)23, (i32)59, (i32)59);
    check("one second before the epoch", before.epochSeconds() == (i64)-1 && ymd(before, (i32)1969, (i32)12, (i32)31));
    i32 h = (i32)0;
    i32 mi = (i32)0;
    i32 s = (i32)0;
    before.utcTime(&h, &mi, &s);
    check("...is 23:59:59 (negative seconds floor, not truncate)", h == (i32)23 && mi == (i32)59 && s == (i32)59);
    check("a leap day", ymd(Date.fromUTC((i32)2024, (i32)2, (i32)29, (i32)0, (i32)0, (i32)0), (i32)2024, (i32)2, (i32)29));
    check("1900 was not a leap year (Feb 29 carries to Mar 1)", ymd(Date.fromUTC((i32)1900, (i32)2, (i32)29, (i32)0, (i32)0, (i32)0), (i32)1900, (i32)3, (i32)1));
    check("2000 was", ymd(Date.fromUTC((i32)2000, (i32)2, (i32)29, (i32)0, (i32)0, (i32)0), (i32)2000, (i32)2, (i32)29));
    check("month 13 carries into the next year", ymd(Date.fromUTC((i32)2026, (i32)13, (i32)1, (i32)0, (i32)0, (i32)0), (i32)2027, (i32)1, (i32)1));
    check("2026-12-08 is a Tuesday", Date.fromUTC((i32)2026, (i32)12, (i32)8, (i32)0, (i32)0, (i32)0).utcWeekday() == (i32)2);

    // arithmetic and order
    Date* a = Date.withEpoch((i64)100, (i32)900000000);
    Date* b = Date.withEpoch((i64)102, (i32)100000000);
    check("whole seconds between, rounded toward zero", b.secondsSince(a) == (i64)1 && a.secondsSince(b) == (i64)-1);
    check("nanoseconds between", b.nanosSince(a) == (i64)1200000000);
    check("order", a.isBefore(b) && a.compare((Object*)b) == (i8)-1 && b.compare((Object*)a) == (i8)1 && a.compare((Object*)a.copy()) == (i8)0);
    check("equal and the same hash", a.equals((Object*)Date.withEpoch((i64)100, (i32)900000000)) && a.hash() == Date.withEpoch((i64)100, (i32)900000000).hash());
    check("nanoseconds carry", Date.withEpoch((i64)5, (i32)-1).epochSeconds() == (i64)4 && Date.withEpoch((i64)5, (i32)-1).nanoseconds() == (i32)999999999);
    check("adding nanoseconds", a.addingNanos((i64)200000000).epochSeconds() == (i64)101 && a.addingNanos((i64)200000000).nanoseconds() == (i32)100000000);
    check("milliseconds", Date.withEpochMillis((i64)-1).epochSeconds() == (i64)-1 && Date.withEpochMillis((i64)-1).nanoseconds() == (i32)999000000 &&
                              Date.withEpochMillis((i64)1500).epochMillis() == (i64)1500);

    // RFC 3339
    Date* t = Date.fromUTC((i32)2026, (i32)12, (i32)8, (i32)15, (i32)4, (i32)5);
    check("RFC 3339", is(t.rfc3339(), (u8*)"2026-12-08T15:04:05Z"));
    check("...with milliseconds", is(t.addingNanos((i64)250000000).rfc3339(), (u8*)"2026-12-08T15:04:05.250Z"));
    check("...with nanoseconds", is(t.addingNanos((i64)7).rfc3339(), (u8*)"2026-12-08T15:04:05.000000007Z"));
    check("...at an offset", is(t.rfc3339At((i32)60), (u8*)"2026-12-08T16:04:05+01:00") && is(t.rfc3339At((i32)-330), (u8*)"2026-12-08T09:34:05-05:30"));
    check("...an early year in four digits", is(Date.fromUTC((i32)42, (i32)1, (i32)1, (i32)0, (i32)0, (i32)0).rfc3339(), (u8*)"0042-01-01T00:00:00Z"));
    Date* p1 = Date.parseRFC3339(S("2026-12-08T16:04:05+01:00"));
    check("parsing RFC 3339 with an offset", p1 != 0 && p1.equals((Object*)t));
    Date* p2 = Date.parseRFC3339(S("2026-12-08t15:04:05.123456z"));
    check("...lower-case t and z, and a fraction", p2 != 0 && p2.epochSeconds() == t.epochSeconds() && p2.nanoseconds() == (i32)123456000);
    Date* p3 = Date.parseRFC3339(S("2016-12-31T23:59:60Z"));
    check("...a leap second reads as the next second", p3 != 0 && ymd(p3, (i32)2017, (i32)1, (i32)1));
    check("...what is written reads back", Date.parseRFC3339(t.addingNanos((i64)7).rfc3339At((i32)-420)).equals((Object*)t.addingNanos((i64)7)));
    check("...refused: no zone, a bad month, Feb 30, trailing text",
          Date.parseRFC3339(S("2026-12-08T15:04:05")) == 0 && Date.parseRFC3339(S("2026-13-08T15:04:05Z")) == 0 &&
              Date.parseRFC3339(S("2026-02-30T15:04:05Z")) == 0 && Date.parseRFC3339(S("2026-12-08T15:04:05Zx")) == 0);

    // RFC 5322
    check("RFC 5322", is(t.rfc5322(), (u8*)"Tue, 08 Dec 2026 15:04:05 +0000"));
    check("...at an offset", is(t.rfc5322At((i32)-480), (u8*)"Tue, 08 Dec 2026 07:04:05 -0800"));
    Date* q1 = Date.parseRFC5322(S("Tue, 8 Dec 2026 16:04:05 +0100"));
    check("parsing RFC 5322", q1 != 0 && q1.equals((Object*)t));
    Date* q2 = Date.parseRFC5322(S("  8 Dec 2026 10:04 (lunch) EST"));
    check("...no weekday, no seconds, a comment, an obsolete zone", q2 != 0 && q2.epochSeconds() == t.epochSeconds() - (i64)5);
    Date* q3 = Date.parseRFC5322(S("Thu, 01 Jan 70 00:00:00 GMT"));
    check("...a two-digit year (70 is 1970) and GMT", q3 != 0 && q3.epochSeconds() == (i64)0);
    Date* q4 = Date.parseRFC5322(S("Mon, 1 Jan 26 00:00:00 -0000"));
    check("...26 is 2026", q4 != 0 && ymd(q4, (i32)2026, (i32)1, (i32)1));
    Date* q5 = Date.parseRFC5322(S("Wed,\r\n 09 Dec 2026 01:02:03 PDT"));
    check("...a folded line and PDT", q5 != 0 && q5.equals((Object*)Date.fromUTC((i32)2026, (i32)12, (i32)9, (i32)8, (i32)2, (i32)3)));
    check("...what is written reads back", Date.parseRFC5322(t.rfc5322At((i32)330)).equals((Object*)t));
    check("...refused: no zone, a bad month name, day 32",
          Date.parseRFC5322(S("Tue, 8 Dec 2026 15:04:05")) == 0 && Date.parseRFC5322(S("Tue, 8 Dex 2026 15:04:05 +0000")) == 0 &&
              Date.parseRFC5322(S("32 Dec 2026 15:04:05 +0000")) == 0);

    if (gFails == (i32)0)
        Stdio.printf("PASS: Date\n");
    else
        Stdio.printf("FAIL: %d\n", gFails);
    }
