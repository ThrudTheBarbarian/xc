---
title: UXDateTimePicker
description: "A day, and optionally a time, chosen from lists: year, month, day, hour and minute, with the day list following the month and leap years."
---

`UXDateTimePicker` chooses a day, and optionally a time, from pop-up lists: the
year, month and day (the day list follows the month's length and leap years),
then the hour and minute. Every platform shows its own picker list and nothing
is typed in a format. `make(false)` is the day-only variant.

The day clamps to the month's length when the year or month changes: 29
February stepped to a non-leap year becomes 28 February, and 31 April becomes
30 April. `setTimeEnabled` greys the hour and minute (an all-day choice)
without forgetting their values. Every user choice calls `onChange`.

```c
#import "UXDateTimePicker.xc"

UXDateTimePicker* p = UXDateTimePicker.make(true);
p.setValues(2026, 12, 18, 10, 30);
p.setOnChange(&self.picked);
content.addSubview(p, UXGeom.make((i16)16, (i16)40, (i16)268, (i16)58));
```

## Methods

### `static UXDateTimePicker* make(bool withTime)`

A picker at today 10:00, with or without the hour and minute lists.

### `setValues(i32 yy, i32 mo, i32 dd, i32 h, i32 mi)`

Sets the day and time, clamping out-of-range values (year 1900..2999, month
1..12, day to the month's last, hour 0..23, minute 0..59). Rebuilds the lists.

### `setDate(UXDate* d)`

Sets the fields from an [`UXDate`](/compiler/api/uxkit/uxdate/).

### `year()` / `month()` / `day()` / `hour()` / `minute()`

The values picked now.

### `setTimeEnabled(bool on)` / `isTimeEnabled()`

Enables or greys the hour and minute lists; the values stay.

### `setOnChange(callback c void(void))`

Called after each user choice, once its clamping and list updates are done.

### `static i32 daysIn(i32 y, i32 m)`

The month's length in that year, leap Februaries included.
