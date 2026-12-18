---
title: Date
description: "The wall clock and moments in time: i64 seconds and nanoseconds since 1970 UTC, civil dates in UTC, arithmetic and order, RFC 3339 and RFC 5322 formatting and parsing. A complete method reference."
slug: versions/1.1/compiler/api/date
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`Date` is a moment in time: whole seconds and nanoseconds since
1970-01-01 00:00:00 UTC, the seconds an `i64`. Neither 2038 nor any year a
program will meet is a limit.

```c
#import "Date.xc"

Date* now = Date.now();
Stdio.printf("%s\n", now.rfc3339().cString());          // 2026-12-08T15:04:05Z
Date* d = Date.parseRFC5322(String.withCString("Tue, 8 Dec 2026 15:04:05 +0100"));
i64 ago = now.secondsSince(d);
i32 y = 0; i32 m = 0; i32 day = 0;
d.utcDate(&y, &m, &day);                                  // 2026, 12, 8
```

Civil dates are the proleptic Gregorian calendar in UTC, exact for any day
count. To measure how long something took, use
[`MonotonicClock`](/versions/1.1/compiler/api/monotonicclock/): the wall clock can be set
back.

| Target | Source of `now()` |
|---|---|
| Linux, Android, macOS, iOS | `clock_gettime(CLOCK_REALTIME)` |
| Windows | `GetSystemTimePreciseAsFileTime` |
| wasm32 | the page's clock (`performance.timeOrigin + performance.now()`), through the loader |

`Date` conforms to `Comparable`, `Hashable` and `Copying`, so dates sort, can
be `Map` keys, and copy.

:::note[Availability]
**arm64** (macOS, iOS, Linux, Android), **x86_64**, **win64** and **wasm32**.
Importing it on **xt6502**, **m68k** or **XTOS** is a compile-time error.
:::

## Topics

**Making one** · [now](#now) · [withEpoch](#withepoch) · [withEpochMillis](#withepochmillis) · [fromUTC](#fromutc)

**Reading it** · [epochSeconds](#epochseconds) · [utcDate](#utcdate) · [utcTime](#utctime) · [utcWeekday](#utcweekday)

**Arithmetic and order** · [addingSeconds](#addingseconds) · [secondsSince](#secondssince) · [isBefore](#isbefore)

**Text** · [rfc3339](#rfc3339) · [parseRFC3339](#parserfc3339) · [rfc5322](#rfc5322) · [parseRFC5322](#parserfc5322)

---

## Making one

### now
```c
static Date* now(void)
```
Now, on the wall clock.

### withEpoch
```c
static Date* withEpoch(i64 sec, i32 nsec)
```
The moment `sec` seconds and `nsec` nanoseconds after 1970-01-01 UTC
(negative before it). Nanoseconds outside 0–999 999 999 carry into the
seconds.

### withEpochMillis
```c
static Date* withEpochMillis(i64 ms)
```
The same from milliseconds (a JavaScript time, an Android `currentTimeMillis`).

### fromUTC
```c
static Date* fromUTC(i32 year, i32 month, i32 day, i32 hour, i32 minute, i32 second)
```
A civil date and time of day in UTC. Out-of-range parts carry: month 13 is
January of the next year, 29 February in a common year is 1 March.

[↑ Topics](#topics)

## Reading it

### epochSeconds
```c
i64 epochSeconds(void)
i32 nanoseconds(void)
i64 epochMillis(void)
```
Seconds since the epoch, the nanoseconds within the second (0–999 999 999),
and the whole as milliseconds.

### utcDate
```c
void utcDate(i32* year, i32* month, i32* day)
```
The civil date in UTC.

### utcTime
```c
void utcTime(i32* hour, i32* minute, i32* second)
```
The time of day in UTC. Before the epoch the seconds floor, so one second
before it is 23:59:59 on 1969-12-31.

### utcWeekday
```c
i32 utcWeekday(void)
```
The day of the week in UTC, 0 Sunday to 6 Saturday.

[↑ Topics](#topics)

## Arithmetic and order

### addingSeconds
```c
Date* addingSeconds(i64 s)
Date* addingNanos(i64 ns)
```
A new date that much later (or earlier, for a negative amount).

### secondsSince
```c
i64 secondsSince(Date* other)
i64 nanosSince(Date* other)
```
Whole seconds from `other` to this, rounded toward zero (negative when this
is earlier), and the exact nanoseconds.

### isBefore
```c
bool isBefore(Date* other)
bool equals(Object* other)
i8 compare(Object* other)
u32 hash(void)
Date* copy(void)
```
Order and equality to the nanosecond.

[↑ Topics](#topics)

## Text

### rfc3339
```c
String* rfc3339(void)
String* rfc3339At(i32 offsetMinutes)
```
RFC 3339, the internet's ISO 8601: `2026-12-08T15:04:05Z`, or at an offset
from UTC in minutes, `2026-12-08T16:04:05+01:00`. A fraction is written when
there is one, to the millisecond, microsecond or nanosecond as it needs.

### parseRFC3339
```c
static Date* parseRFC3339(String* text)
```
The moment an RFC 3339 date-time names, or `null`. A `t` or a space for the
`T` and a `z` for the `Z` are taken; a leap second 60 reads as the next
second. A missing zone, an impossible date or trailing text is refused.

### rfc5322
```c
String* rfc5322(void)
String* rfc5322At(i32 offsetMinutes)
```
The mail header form: `Tue, 08 Dec 2026 15:04:05 +0000`.

### parseRFC5322
```c
static Date* parseRFC5322(String* text)
```
The moment an RFC 5322 date names, or `null`, read as dates are found in
mail: the weekday optional, one- or two-digit days, seconds optional, comments
in parentheses and folded lines skipped, two-digit years (50–99 as 19xx,
00–49 as 20xx) and three-digit ones, and the obsolete zones (`UT`, `GMT`, `Z`,
`EST`, `EDT`, `CST`, `CDT`, `MST`, `MDT`, `PST`, `PDT`; other letters as
`-0000`, an unknown zone, read as UTC).

[↑ Topics](#topics)
