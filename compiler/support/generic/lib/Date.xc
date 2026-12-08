// xcc runtime library.
//
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
//
// This file is part of the xcc runtime library: the code that is combined
// with a program when xcc compiles it. It is free software; you can
// redistribute it and/or modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation, either version 3 of
// the License, or (at your option) any later version.
//
// Under Section 7 of GPL version 3, you are granted additional permissions
// described in the GCC Runtime Library Exception, version 3.1, as published
// by the Free Software Foundation -- see COPYING.RUNTIME in this directory's
// parent.
//
// The effect of that exception is the point: a program compiled by xcc
// contains parts of this file, and the exception is what leaves that program
// under whatever licence its author chooses, including a proprietary one.
//
// This file is distributed in the hope that it will be useful, but WITHOUT
// ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
// FITNESS FOR A PARTICULAR PURPOSE.

// Date.xc — the wall clock, and moments in time: seconds and nanoseconds since
// 1970-01-01 00:00:00 UTC, as an i64, so no year near 2038 (or 292 billion
// years either way) is a limit.
//
//     Date* now = Date.now();
//     Stdio.printf("%s\n", now.rfc3339().cString());     // 2026-12-08T15:04:05Z
//     Date* d = Date.parseRFC5322(String.withCString("Tue, 8 Dec 2026 15:04:05 +0100"));
//     i64 ago = now.secondsSince(d);
//     i32 y = 0; i32 m = 0; i32 day = 0;
//     d.utcDate(&y, &m, &day);                            // 2026, 12, 8
//
// Civil dates are the proleptic Gregorian calendar in UTC (the conversions are
// exact for any i64 day count: Howard Hinnant's days-from-civil algorithms).
// For measuring how long something took, MonotonicClock: the wall clock can be
// set back.
//
// Sources: clock_gettime(CLOCK_REALTIME) on Linux, Android, macOS and iOS;
// GetSystemTimePreciseAsFileTime on Windows; the page's clock
// (performance.timeOrigin + performance.now()) on wasm32, through the loader's
// clock_gettime.

#if ARCH_6502 || ARCH_m68k || OS_xtos
#error "Date: no wall clock on this target (arm64, x86_64, win64, android or wasm32)"
#endif

#import "Foundation.xc"

#if OS_windows
struct _DateFileTime { u32 low; u32 high; }
void GetSystemTimePreciseAsFileTime(pointer ft);
#else
struct _DateTimespec { i64 sec; i64 nsec; }
i32 clock_gettime(i32 clock, pointer ts);
#endif

class Date <Comparable, Hashable, Copying>
    {
    i64 _sec;  // seconds since 1970-01-01 00:00:00 UTC (negative before)
    i32 _nsec; // 0 .. 999 999 999

    // ── Making one ───────────────────────────────────────────────────────

    // Now, on the wall clock.
    static Date* now(void)
        {
#if OS_windows
        _DateFileTime ft;
        GetSystemTimePreciseAsFileTime((pointer)&ft);
        // 100 ns ticks since 1601-01-01; 11 644 473 600 s from then to 1970
        i64 ticks = (i64)(((u64)ft.high << (u64)32) | (u64)ft.low);
        i64 s = ticks / (i64)10000000 - (i64)11644473600;
        return Date.withEpoch(s, (i32)((ticks % (i64)10000000) * (i64)100));
#else
        _DateTimespec ts;
        clock_gettime((i32)0, (pointer)&ts); // CLOCK_REALTIME everywhere it exists
        return Date.withEpoch(ts.sec, (i32)ts.nsec);
#endif
        }

    // A moment `sec` seconds (and `nsec` nanoseconds) after 1970-01-01 UTC; the
    // nanoseconds may be out of range either way and carry into the seconds.
    static Date* withEpoch(i64 sec, i32 nsec)
        {
        Date* d = new Date();
        i64 s = sec + (i64)nsec / (i64)1000000000;
        i64 n = (i64)nsec % (i64)1000000000;
        if (n < (i64)0)
            {
            n = n + (i64)1000000000;
            s = s - (i64)1;
            }
        d._sec = s;
        d._nsec = (i32)n;
        return d;
        }

    static Date* withEpochMillis(i64 ms)
        {
        i64 s = Date._floorDiv(ms, (i64)1000);
        return Date.withEpoch(s, (i32)((ms - s * (i64)1000) * (i64)1000000));
        }

    // A civil date and time of day, in UTC.  Out-of-range parts carry (month 13
    // is January of the next year, second 60 the next minute).
    static Date* fromUTC(i32 year, i32 month, i32 day, i32 hour, i32 minute, i32 second)
        {
        i64 y = (i64)year + Date._floorDiv((i64)(month - (i32)1), (i64)12);
        i64 m = (i64)(month - (i32)1) - Date._floorDiv((i64)(month - (i32)1), (i64)12) * (i64)12 + (i64)1;
        i64 days = Date._daysFromCivil(y, m, (i64)1) + (i64)(day - (i32)1);
        return Date.withEpoch(days * (i64)86400 + (i64)hour * (i64)3600 + (i64)minute * (i64)60 + (i64)second, (i32)0);
        }

    // ── Reading it ───────────────────────────────────────────────────────

    i64 epochSeconds(void)
        {
        return _sec;
        }
    i32 nanoseconds(void)
        {
        return _nsec;
        }
    i64 epochMillis(void)
        {
        return _sec * (i64)1000 + (i64)(_nsec / (i32)1000000);
        }

    // The civil date in UTC.
    void utcDate(i32* year, i32* month, i32* day)
        {
        i64 y = (i64)0;
        i64 m = (i64)0;
        i64 d = (i64)0;
        Date._civilFromDays(Date._floorDiv(_sec, (i64)86400), &y, &m, &d);
        *year = (i32)y;
        *month = (i32)m;
        *day = (i32)d;
        }
    // The time of day in UTC.
    void utcTime(i32* hour, i32* minute, i32* second)
        {
        i64 s = _sec - Date._floorDiv(_sec, (i64)86400) * (i64)86400;
        *hour = (i32)(s / (i64)3600);
        *minute = (i32)((s / (i64)60) % (i64)60);
        *second = (i32)(s % (i64)60);
        }
    // The day of the week in UTC: 0 Sunday .. 6 Saturday.
    i32 utcWeekday(void)
        {
        i64 days = Date._floorDiv(_sec, (i64)86400);
        // 1970-01-01 was a Thursday (4)
        i64 w = (days + (i64)4) % (i64)7;
        return (i32)(w < (i64)0 ? w + (i64)7 : w);
        }

    // ── Arithmetic and order ─────────────────────────────────────────────

    Date* addingSeconds(i64 s)
        {
        return Date.withEpoch(_sec + s, _nsec);
        }
    Date* addingNanos(i64 ns)
        {
        i64 s = Date._floorDiv(ns, (i64)1000000000);
        return Date.withEpoch(_sec + s, _nsec + (i32)(ns - s * (i64)1000000000));
        }
    // Whole seconds from `other` to this (negative when this is earlier).
    i64 secondsSince(Date* other)
        {
        i64 s = _sec - other._sec;
        if (s > (i64)0 && _nsec < other._nsec)
            {
            s = s - (i64)1;
            }
        else if (s < (i64)0 && _nsec > other._nsec)
            {
            s = s + (i64)1;
            }
        return s;
        }
    i64 nanosSince(Date* other)
        {
        return (_sec - other._sec) * (i64)1000000000 + (i64)(_nsec - other._nsec);
        }
    bool isBefore(Date* other)
        {
        return _sec < other._sec || (_sec == other._sec && _nsec < other._nsec);
        }
    bool equals(Object* other)
        {
        Date* d = (Date* ?)other;
        return d != (Date*)0 && d._sec == _sec && d._nsec == _nsec;
        }
    i8 compare(Object* other)
        {
        Date* d = (Date* ?)other;
        if (d == (Date*)0 || self.isBefore(d))
            {
            return (i8)-1;
            }
        return d.isBefore(self) ? (i8)1 : (i8)0;
        }
    u32 hash(void)
        {
        u64 h = (u64)_sec * (u64)1000000007 + (u64)_nsec;
        return (u32)(h ^ (h >> (u64)32));
        }
    Date* copy(void)
        {
        return Date.withEpoch(_sec, _nsec);
        }

    // ── RFC 3339 (ISO 8601's internet profile) ───────────────────────────

    // 2026-12-08T15:04:05Z; with the fraction when there is one (to the
    // millisecond, then microsecond, then nanosecond, as it needs).
    String* rfc3339(void)
        {
        return self.rfc3339At((i32)0);
        }
    // At an offset from UTC, in minutes: 2026-12-08T16:04:05+01:00.
    String* rfc3339At(i32 offsetMinutes)
        {
        Date* local = self.addingSeconds((i64)offsetMinutes * (i64)60);
        i32 y = (i32)0;
        i32 mo = (i32)0;
        i32 d = (i32)0;
        i32 h = (i32)0;
        i32 mi = (i32)0;
        i32 s = (i32)0;
        local.utcDate(&y, &mo, &d);
        local.utcTime(&h, &mi, &s);
        String* out = String.withCString("");
        Date._year(out, y);
        out.appendByte((u8)'-');
        Date._two(out, mo);
        out.appendByte((u8)'-');
        Date._two(out, d);
        out.appendByte((u8)'T');
        Date._two(out, h);
        out.appendByte((u8)':');
        Date._two(out, mi);
        out.appendByte((u8)':');
        Date._two(out, s);
        if (_nsec != (i32)0)
            {
            i32 digits = _nsec % (i32)1000000 == (i32)0 ? (i32)3 : (_nsec % (i32)1000 == (i32)0 ? (i32)6 : (i32)9);
            out.appendByte((u8)'.');
            i32 v = _nsec;
            i32 div = (i32)100000000;
            for (i32 k = (i32)0; k < digits; k = k + (i32)1)
                {
                out.appendByte((u8)((i32)'0' + (v / div) % (i32)10));
                div = div / (i32)10;
                }
            }
        if (offsetMinutes == (i32)0)
            {
            out.appendByte((u8)'Z');
            }
        else
            {
            i32 a = offsetMinutes < (i32)0 ? (i32)0 - offsetMinutes : offsetMinutes;
            out.appendByte(offsetMinutes < (i32)0 ? (u8)'-' : (u8)'+');
            Date._two(out, a / (i32)60);
            out.appendByte((u8)':');
            Date._two(out, a % (i32)60);
            }
        return out;
        }

    // The moment an RFC 3339 date-time names (a 't' or space for the 'T' and a
    // 'z' for the 'Z' are taken too), or null.  Leap second 60 reads as the next
    // second.
    static Date* parseRFC3339(String* text)
        {
        if (text == 0)
            return (Date*)0;
        u8* p = text.cString();
        u32 n = text.byteLength();
        i32 v[6];
        u32 at = (u32)0;
        // YYYY-MM-DD
        if (!Date._digits(p, n, &at, (u32)4, &v[0]) || !Date._lit(p, n, &at, (u8)'-') || !Date._digits(p, n, &at, (u32)2, &v[1]) ||
            !Date._lit(p, n, &at, (u8)'-') || !Date._digits(p, n, &at, (u32)2, &v[2]))
            return (Date*)0;
        if (at >= n || !(p[at] == (u8)'T' || p[at] == (u8)'t' || p[at] == (u8)' '))
            return (Date*)0;
        at = at + (u32)1;
        if (!Date._digits(p, n, &at, (u32)2, &v[3]) || !Date._lit(p, n, &at, (u8)':') || !Date._digits(p, n, &at, (u32)2, &v[4]) ||
            !Date._lit(p, n, &at, (u8)':') || !Date._digits(p, n, &at, (u32)2, &v[5]))
            return (Date*)0;
        if (v[1] < (i32)1 || v[1] > (i32)12 || v[2] < (i32)1 || v[2] > Date._daysIn((i64)v[0], (i64)v[1]) || v[3] > (i32)23 ||
            v[4] > (i32)59 || v[5] > (i32)60)
            return (Date*)0;
        i32 nsec = (i32)0;
        if (at < n && p[at] == (u8)'.')
            {
            at = at + (u32)1;
            i32 scale = (i32)100000000;
            u32 start = at;
            while (at < n && p[at] >= (u8)'0' && p[at] <= (u8)'9')
                {
                nsec = nsec + (i32)(p[at] - (u8)'0') * scale;
                scale = scale / (i32)10;
                at = at + (u32)1;
                }
            if (at == start)
                return (Date*)0;
            }
        if (at >= n)
            return (Date*)0;
        i32 offset = (i32)0;
        if (p[at] == (u8)'Z' || p[at] == (u8)'z')
            {
            at = at + (u32)1;
            }
        else if (p[at] == (u8)'+' || p[at] == (u8)'-')
            {
            bool neg = p[at] == (u8)'-';
            at = at + (u32)1;
            i32 oh = (i32)0;
            i32 om = (i32)0;
            if (!Date._digits(p, n, &at, (u32)2, &oh) || !Date._lit(p, n, &at, (u8)':') || !Date._digits(p, n, &at, (u32)2, &om) ||
                oh > (i32)23 || om > (i32)59)
                return (Date*)0;
            offset = oh * (i32)60 + om;
            if (neg)
                offset = (i32)0 - offset;
            }
        else
            return (Date*)0;
        if (at != n)
            return (Date*)0;
        Date* d = Date.fromUTC(v[0], v[1], v[2], v[3], v[4], v[5]).addingSeconds((i64)0 - (i64)offset * (i64)60);
        return Date.withEpoch(d._sec, nsec);
        }

    // ── RFC 5322 (mail) ──────────────────────────────────────────────────

    // Tue, 08 Dec 2026 15:04:05 +0000
    String* rfc5322(void)
        {
        return self.rfc5322At((i32)0);
        }
    String* rfc5322At(i32 offsetMinutes)
        {
        Date* local = self.addingSeconds((i64)offsetMinutes * (i64)60);
        i32 y = (i32)0;
        i32 mo = (i32)0;
        i32 d = (i32)0;
        i32 h = (i32)0;
        i32 mi = (i32)0;
        i32 s = (i32)0;
        local.utcDate(&y, &mo, &d);
        local.utcTime(&h, &mi, &s);
        String* out = String.withCString("");
        u8* days = (u8*)"SunMonTueWedThuFriSat";
        u8* months = (u8*)"JanFebMarAprMayJunJulAugSepOctNovDec";
        i32 w = local.utcWeekday();
        out.appendBytes(&days[w * (i32)3], (u32)3);
        out.appendCString(", ");
        Date._two(out, d);
        out.appendByte((u8)' ');
        out.appendBytes(&months[(mo - (i32)1) * (i32)3], (u32)3);
        out.appendByte((u8)' ');
        Date._year(out, y);
        out.appendByte((u8)' ');
        Date._two(out, h);
        out.appendByte((u8)':');
        Date._two(out, mi);
        out.appendByte((u8)':');
        Date._two(out, s);
        out.appendByte((u8)' ');
        i32 a = offsetMinutes < (i32)0 ? (i32)0 - offsetMinutes : offsetMinutes;
        out.appendByte(offsetMinutes < (i32)0 ? (u8)'-' : (u8)'+');
        Date._two(out, a / (i32)60);
        Date._two(out, a % (i32)60);
        return out;
        }

    // The moment an RFC 5322 date names, or null.  Read as mail is found: the
    // weekday optional (and not checked), one- or two-digit days, seconds
    // optional, comments in parentheses and runs of space skipped, two-digit
    // years (50-99 as 19xx, 00-49 as 20xx) and three-digit ones (+1900), and the
    // obsolete zones (UT, GMT, Z, EST, EDT, CST, CDT, MST, MDT, PST, PDT; any
    // other letters as -0000, an unknown zone, which is UTC).
    static Date* parseRFC5322(String* text)
        {
        if (text == 0)
            return (Date*)0;
        u8* p = text.cString();
        u32 n = text.byteLength();
        u32 at = (u32)0;
        Date._cfws(p, n, &at);
        // an optional weekday and its comma
        if (at + (u32)3 <= n && Date._alpha(p[at]))
            {
            while (at < n && Date._alpha(p[at]))
                at = at + (u32)1;
            Date._cfws(p, n, &at);
            if (!Date._lit(p, n, &at, (u8)','))
                return (Date*)0;
            Date._cfws(p, n, &at);
            }
        i32 day = (i32)0;
        if (!Date._number(p, n, &at, (u32)1, (u32)2, &day))
            return (Date*)0;
        Date._cfws(p, n, &at);
        i32 month = Date._month(p, n, &at);
        if (month == (i32)0)
            return (Date*)0;
        Date._cfws(p, n, &at);
        u32 ystart = at;
        i32 year = (i32)0;
        if (!Date._number(p, n, &at, (u32)2, (u32)9, &year))
            return (Date*)0;
        u32 ylen = at - ystart;
        if (ylen == (u32)2)
            year = year + (year < (i32)50 ? (i32)2000 : (i32)1900);
        else if (ylen == (u32)3)
            year = year + (i32)1900;
        Date._cfws(p, n, &at);
        i32 hour = (i32)0;
        i32 minute = (i32)0;
        i32 second = (i32)0;
        if (!Date._number(p, n, &at, (u32)2, (u32)2, &hour))
            return (Date*)0;
        Date._cfws(p, n, &at);
        if (!Date._lit(p, n, &at, (u8)':'))
            return (Date*)0;
        Date._cfws(p, n, &at);
        if (!Date._number(p, n, &at, (u32)2, (u32)2, &minute))
            return (Date*)0;
        Date._cfws(p, n, &at);
        if (at < n && p[at] == (u8)':')
            {
            at = at + (u32)1;
            Date._cfws(p, n, &at);
            if (!Date._number(p, n, &at, (u32)2, (u32)2, &second))
                return (Date*)0;
            Date._cfws(p, n, &at);
            }
        if (day < (i32)1 || day > Date._daysIn((i64)year, (i64)month) || hour > (i32)23 || minute > (i32)59 || second > (i32)60)
            return (Date*)0;
        i32 offset = (i32)0;
        if (at < n && (p[at] == (u8)'+' || p[at] == (u8)'-'))
            {
            bool neg = p[at] == (u8)'-';
            at = at + (u32)1;
            i32 hhmm = (i32)0;
            if (!Date._number(p, n, &at, (u32)4, (u32)4, &hhmm) || hhmm % (i32)100 > (i32)59)
                return (Date*)0;
            offset = (hhmm / (i32)100) * (i32)60 + hhmm % (i32)100;
            if (neg)
                offset = (i32)0 - offset;
            }
        else if (at < n && Date._alpha(p[at]))
            {
            u32 zs = at;
            while (at < n && Date._alpha(p[at]))
                at = at + (u32)1;
            offset = Date._zone(&p[zs], at - zs);
            }
        else
            return (Date*)0;
        Date._cfws(p, n, &at);
        if (at != n)
            return (Date*)0;
        return Date.fromUTC(year, month, day, hour, minute, second).addingSeconds((i64)0 - (i64)offset * (i64)60);
        }

    // ── Inside ───────────────────────────────────────────────────────────

    static i64 _floorDiv(i64 a, i64 b)
        {
        i64 q = a / b;
        if ((a % b != (i64)0) && ((a < (i64)0) != (b < (i64)0)))
            q = q - (i64)1;
        return q;
        }
    // Days from 1970-01-01 to y-m-d (Hinnant).
    static i64 _daysFromCivil(i64 y, i64 m, i64 d)
        {
        if (m <= (i64)2)
            y = y - (i64)1;
        i64 era = (y >= (i64)0 ? y : y - (i64)399) / (i64)400;
        i64 yoe = y - era * (i64)400;
        i64 mp = m > (i64)2 ? m - (i64)3 : m + (i64)9;
        i64 doy = ((i64)153 * mp + (i64)2) / (i64)5 + d - (i64)1;
        i64 doe = yoe * (i64)365 + yoe / (i64)4 - yoe / (i64)100 + doy;
        return era * (i64)146097 + doe - (i64)719468;
        }
    static void _civilFromDays(i64 z, i64* y, i64* m, i64* d)
        {
        z = z + (i64)719468;
        i64 era = (z >= (i64)0 ? z : z - (i64)146096) / (i64)146097;
        i64 doe = z - era * (i64)146097;
        i64 yoe = (doe - doe / (i64)1460 + doe / (i64)36524 - doe / (i64)146096) / (i64)365;
        i64 doy = doe - ((i64)365 * yoe + yoe / (i64)4 - yoe / (i64)100);
        i64 mp = ((i64)5 * doy + (i64)2) / (i64)153;
        *d = doy - ((i64)153 * mp + (i64)2) / (i64)5 + (i64)1;
        *m = mp < (i64)10 ? mp + (i64)3 : mp - (i64)9;
        *y = yoe + era * (i64)400 + (*m <= (i64)2 ? (i64)1 : (i64)0);
        }
    static i32 _daysIn(i64 y, i64 m)
        {
        if (m == (i64)2)
            {
            bool leap = (y % (i64)4 == (i64)0 && y % (i64)100 != (i64)0) || y % (i64)400 == (i64)0;
            return leap ? (i32)29 : (i32)28;
            }
        return (m == (i64)4 || m == (i64)6 || m == (i64)9 || m == (i64)11) ? (i32)30 : (i32)31;
        }
    static void _two(String* out, i32 v)
        {
        out.appendByte((u8)((i32)'0' + (v / (i32)10) % (i32)10));
        out.appendByte((u8)((i32)'0' + v % (i32)10));
        }
    // A year in at least four digits ("0042"), with a minus before year 0.
    static void _year(String* out, i32 y)
        {
        i32 a = y;
        if (y < (i32)0)
            {
            out.appendByte((u8)'-');
            a = (i32)0 - y;
            }
        String* digits = String.withI64((i64)a);
        for (u32 k = digits.byteLength(); k < (u32)4; k = k + (u32)1)
            out.appendByte((u8)'0');
        out.append(digits);
        }
    static bool _lit(u8* p, u32 n, u32* at, u8 c)
        {
        if (*at < n && p[*at] == c)
            {
            *at = *at + (u32)1;
            return true;
            }
        return false;
        }
    static bool _digits(u8* p, u32 n, u32* at, u32 count, i32* out)
        {
        return Date._number(p, n, at, count, count, out);
        }
    static bool _number(u8* p, u32 n, u32* at, u32 least, u32 most, i32* out)
        {
        u32 k = (u32)0;
        i32 v = (i32)0;
        while (k < most && *at + k < n && p[*at + k] >= (u8)'0' && p[*at + k] <= (u8)'9')
            {
            v = v * (i32)10 + (i32)(p[*at + k] - (u8)'0');
            k = k + (u32)1;
            }
        if (k < least)
            return false;
        *at = *at + k;
        *out = v;
        return true;
        }
    static bool _alpha(u8 c)
        {
        return (c >= (u8)'A' && c <= (u8)'Z') || (c >= (u8)'a' && c <= (u8)'z');
        }
    static u8 _lower(u8 c)
        {
        return (c >= (u8)'A' && c <= (u8)'Z') ? c + (u8)32 : c;
        }
    // Space, tabs, line folds and (nested) comments.
    static void _cfws(u8* p, u32 n, u32* at)
        {
        while (*at < n)
            {
            u8 c = p[*at];
            if (c == (u8)' ' || c == (u8)'\t' || c == (u8)'\r' || c == (u8)'\n')
                {
                *at = *at + (u32)1;
                continue;
                }
            if (c == (u8)'(')
                {
                i32 depth = (i32)0;
                while (*at < n)
                    {
                    u8 d = p[*at];
                    *at = *at + (u32)1;
                    if (d == (u8)'\\' && *at < n)
                        *at = *at + (u32)1;
                    else if (d == (u8)'(')
                        depth = depth + (i32)1;
                    else if (d == (u8)')')
                        {
                        depth = depth - (i32)1;
                        if (depth == (i32)0)
                            break;
                        }
                    }
                continue;
                }
            return;
            }
        }
    static i32 _month(u8* p, u32 n, u32* at)
        {
        if (*at + (u32)3 > n)
            return (i32)0;
        u8* months = (u8*)"janfebmaraprmayjunjulaugsepoctnovdec";
        for (i32 m = (i32)0; m < (i32)12; m = m + (i32)1)
            {
            if (Date._lower(p[*at]) == months[m * (i32)3] && Date._lower(p[*at + (u32)1]) == months[m * (i32)3 + (i32)1] &&
                Date._lower(p[*at + (u32)2]) == months[m * (i32)3 + (i32)2])
                {
                *at = *at + (u32)3;
                return m + (i32)1;
                }
            }
        return (i32)0;
        }
    // An obsolete zone's offset in minutes (RFC 5322 §4.3).
    static i32 _zone(u8* z, u32 len)
        {
        u8 a = len > (u32)0 ? Date._lower(z[0]) : (u8)0;
        u8 b = len > (u32)1 ? Date._lower(z[1]) : (u8)0;
        u8 c = len > (u32)2 ? Date._lower(z[2]) : (u8)0;
        if (len == (u32)3 && c == (u8)'t' && (b == (u8)'s' || b == (u8)'d'))
            {
            i32 dst = b == (u8)'d' ? (i32)60 : (i32)0;
            if (a == (u8)'e')
                return (i32)-300 + dst;
            if (a == (u8)'c')
                return (i32)-360 + dst;
            if (a == (u8)'m')
                return (i32)-420 + dst;
            if (a == (u8)'p')
                return (i32)-480 + dst;
            }
        return (i32)0; // UT, GMT, Z, and any other: unknown, so UTC
        }
    }
