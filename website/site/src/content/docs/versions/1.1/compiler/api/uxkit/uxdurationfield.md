---
title: UXDurationField
description: "A length of time as one control: a count and a unit, such as 6 months or 30 days, with the units and ranges the app chooses."
slug: versions/1.1/compiler/api/uxkit/uxdurationfield
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXDurationField` is a length of time as one control: a digits-only field for
the count and a popup for the unit, such as "6 months" or "30 days". The popup's
names follow the count ("1 day", "2 days"). The app chooses which units are
offered and the range of counts for each unit.

```c
#use <UXKit>
```

## Overview

```c
UXDurationField* d = new UXDurationField();
d.setUnits(UX_DUR_UNIT_BIT(UX_DUR_DAYS) | UX_DUR_UNIT_BIT(UX_DUR_MONTHS));
d.setRange(UX_DUR_MONTHS, 1, 24);
d.setValue(6, UX_DUR_MONTHS);
d.setAction(&self.waitChanged);
content.addSubview(d, UXGeom.make(20, 20, 200, 28));

// later:
UXDate* until = d.after(UXDate.currentDate());
```

The action fires on each change the user makes: a count typed (at once while it
is in range; held to the range when editing ends), or a unit chosen. It does not
fire for [`setValue`](#setvalue). The control reads to assistive technology as
its [`description`](#description), "6 months".

## Units

| Constant | Unit | Length |
|---|---|---|
| `UX_DUR_MINUTES` | minutes | 60 seconds |
| `UX_DUR_HOURS` | hours | 3600 seconds |
| `UX_DUR_DAYS` | days | 86400 seconds |
| `UX_DUR_WEEKS` | weeks | 7 days |
| `UX_DUR_MONTHS` | months | calendar unit; 30 days as a length |
| `UX_DUR_YEARS` | years | calendar unit; 365 days as a length |

A set of units is written `UX_DUR_UNIT_BIT(u) | …`; `UX_DUR_ALL_UNITS` is all
six. Months and years depend on where they start, so [`after`](#after) applies
them by the calendar: one month after 31 January is the last day of February.

## In a form

A UI document or a JSON form can hold a `UXDurationField`:

| Attribute | Meaning |
|---|---|
| `units` | The units offered, by name: `"days|months"`. All six when absent. |
| `value` | The count. |
| `unit` | The unit, by name: `"months"`. |
| `min`, `max` | The range of the count, for every unit (1 to 999 when absent). |

```json
{ "id": "wait", "class": "UXDurationField", "units": "days|months",
  "value": 6, "unit": "months", "min": 1, "max": 36, "width": 200, "height": 28 }
```

## Conforms to

- Inherits [`UXControl`](/versions/1.1/compiler/api/uxkit/uxcontrol/) for its action. Its
  parts are a [`UXTextField`](/versions/1.1/compiler/api/uxkit/uxtextfield/) and a
  [`UXPopUpButton`](/versions/1.1/compiler/api/uxkit/uxpopupbutton/), each native where the
  platform has one.

## Topics

**Value** · [setValue](#setvalue) · [countValue](#countvalue) · [unitValue](#unitvalue)
**Units and ranges** · [setUnits](#setunits) · [offeredUnits](#offeredunits) · [setRange](#setrange) · [minimumFor](#minimumfor) · [maximumFor](#maximumfor)
**Meaning** · [seconds](#seconds) · [days](#days) · [after](#after) · [isCalendar](#iscalendar) · [description](#description)
**Names** · [unitName](#unitname) · [unitNamed](#unitnamed) · [unitsFromList](#unitsfromlist)

### setValue

```c
void setValue(i32 count, i32 unit)
```

The count and the unit (`UX_DUR_*`). The count is held to the unit's range, and
a unit not offered is offered from then on. The action does not fire.

### countValue

```c
i32 countValue(void)
```

The count.

### unitValue

```c
i32 unitValue(void)
```

The unit, a `UX_DUR_*` constant.

### setUnits

```c
void setUnits(u32 mask)
```

The units offered, as `UX_DUR_UNIT_BIT` bits; 0 offers all of them. If the
current unit is no longer offered, the value moves to the shortest unit that is.

### offeredUnits

```c
u32 offeredUnits(void)
```

The units offered, as `UX_DUR_UNIT_BIT` bits.

### setRange

```c
void setRange(i32 unit, i32 least, i32 most)
```

The range of counts for one unit, or for every unit when `unit` is 0. The
current count is held to it.

### minimumFor

```c
i32 minimumFor(i32 unit)
```

The least count for a unit.

### maximumFor

```c
i32 maximumFor(i32 unit)
```

The most count for a unit.

### seconds

```c
i64 seconds(void)
```

The length in seconds, a month as 30 days and a year as 365. For a calendar
unit, prefer [`after`](#after).

### days

```c
i64 days(void)
```

The length in whole days, a month as 30 and a year as 365.

### after

```c
UXDate* after(UXDate* from)
```

The date this long after `from`, in `from`'s zone, with months and years applied
by the calendar.

### isCalendar

```c
bool isCalendar(void)
```

Whether the unit is months or years.

### description

```c
u8* description(void)
```

The value in words, "6 months". This is also its accessibility value.

### unitName

```c
static u8* unitName(i32 unit, i32 count)
```

A unit's name for a count: "day" for 1, "days" otherwise.

### unitNamed

```c
static i32 unitNamed(u8* s)
```

A unit from its name, singular or plural; 0 if it is not one.

### unitsFromList

```c
static u32 unitsFromList(u8* list)
```

The units named in a list such as `"days|months"`, as `UX_DUR_UNIT_BIT` bits.
Names are matched in any case, and unknown names are skipped.
