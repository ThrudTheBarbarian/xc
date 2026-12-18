---
title: UXTimePicker
description: "A time-of-day entry control: hour, minute and optional second fields, stepped with wrapping."
slug: versions/1.1/compiler/api/uxkit/uxtimepicker
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXTimePicker` holds a time of day and steps its hour, minute and (when shown)
second fields. Stepping wraps within the field: 23 + 1 hour is 0, 59 + 1 minute
is 0.

It is drawn and interactive on every backend. A click picks the field under it,
the arrows at the right step the chosen field, and Left/Right move between
fields. With the keyboard focus, Up and Down step the chosen field. Each user
change fires the [`UXControl`](/versions/1.1/compiler/api/uxkit/uxcontrol/) action.

```c
#use <UXKit>
```

## Overview

```c
UXTimePicker* at = new UXTimePicker();
at.setTime(9, 30);          // 09:30
at.stepMinute(1);           // 09:31
at.setShowsSeconds(true);   // 09:31:00
at.setAction(&self.onTime);
```

## Conforms to

- Inherits [`UXControl`](/versions/1.1/compiler/api/uxkit/uxcontrol/): enablement, the
  action and the realization seam.

## Topics

**The time** · [setTime](#settime) · [setDate](#setdate) · [setSeconds](#setseconds) · [hour](#hour--minute--second) · [minute](#hour--minute--second) · [second](#hour--minute--second)
**Stepping** · [stepHour](#stephour) · [stepMinute](#stepminute) · [stepSecond](#stepsecond)
**Fields** · [setShowsSeconds](#setshowsseconds--showsseconds) · [showsSeconds](#setshowsseconds--showsseconds) · [setField](#setfield--selectedfield) · [selectedField](#setfield--selectedfield)

### setTime

```c
void setTime(i32 h, i32 m)
```

Sets the hour and minute, wrapping them into 0..23 and 0..59, and clears the
seconds.

### setDate

```c
void setDate(UXDate* d)
```

Takes the hour, minute and second from an [`UXDate`](/versions/1.1/compiler/api/uxkit/uxdate/).
The date part is ignored.

### setSeconds

```c
void setSeconds(i32 s)
```

Sets the second, wrapping it into 0..59.

### hour / minute / second

```c
i32 hour(void)
i32 minute(void)
i32 second(void)
```

The held fields.

### stepHour

```c
void stepHour(i32 delta)
```

Steps the hour with wrapping (23 + 1 is 0).

### stepMinute

```c
void stepMinute(i32 delta)
```

Steps the minute with wrapping (59 + 1 is 0); the hour is unchanged.

### stepSecond

```c
void stepSecond(i32 delta)
```

Steps the second with wrapping (59 + 1 is 0).

### setShowsSeconds / showsSeconds

```c
void setShowsSeconds(bool on)
bool showsSeconds(void)
```

Whether the seconds field is shown. The default is `false`, showing `HH:MM`.
Hiding the field returns the selection to the minute when the second was
selected.

### setField / selectedField

```c
void setField(i32 f)
i32 selectedField(void)
```

The field the arrows and Up/Down step: `0` hour, `1` minute, `2` second
(selectable only when seconds are shown). The default is the minute.
