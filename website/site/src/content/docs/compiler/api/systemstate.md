---
title: SystemState
description: "The machine's state: idle time since the last user input, mains or battery and how much is left, thermal pressure, and the GPUs par can use with their memory. A NotificationCenter notification on the main run loop when any of it changes. A complete reference for SystemState, PowerState, ThermalState and GPUInfo."
---

`SystemState` reads the machine's state: how long the user has been idle,
where the power comes from and how much battery is left, thermal pressure,
and the GPUs [`par`](/compiler/language/par/) can use. A program that does
background work only when the machine is free asks for it; a UI that opens a
cover after idle time observes the notification.

```c
#import "SystemState.xc"

i64 s = SystemState.idleSeconds();          // seconds since the last user input; -1 unknown
PowerState* p = SystemState.power();        // a fresh reading each call
i32 t = SystemState.thermal();              // a ThermalState value
Array* g = SystemState.gpus();              // GPUInfo: each GPU par can use

// Change notification on the main RunLoop:
class Cover : Object
    {
    void stateChanged(Notification* n)
        {
        if (SystemState.idleSeconds() == (i64)0)
            {
            // the user is back
            }
        }
    }
Cover* c = new Cover();
NotificationCenter.shared().addObserver((Object*)c, &c.stateChanged,
                                        String.withCString(SYSTEM_STATE_DID_CHANGE), (Object*)0);
SystemState.start();   // samples every 2 s; posts once at start
RunLoop.main().run();
```

Every call works from any thread, with no window server and no display:
a worker or daemon calls `idleSeconds()`, `power()`, `thermal()` and `gpus()`
on demand. `start()` and `stop()` are for a process running a
[`RunLoop`](/compiler/api/runloop/), which delivers the notification on its
main loop.

Where the platform cannot say, the API says so: `-1` for idle time,
`known` false, `ThermalState.unknown()`, an empty GPU list. It never guesses.

## What each platform reports

| | Idle seconds | Power source and battery | Thermal pressure |
|---|---|---|---|
| macOS | `CGEventSourceSecondsSinceLastEventType`: the combined session's input, in a GUI session. From a daemon with no window server, the IOKit HID system's `HIDIdleTime` (no extra rights); else -1 | IOKit's `IOPowerSources`: mains or battery, percent, charging, time left. Works without a GUI session; a desktop is mains, no battery | `NSProcessInfo.thermalState`: nominal, fair, serious, critical; `NSProcessInfoThermalStateDidChangeNotification` is the native signal |
| Windows | `GetLastInputInfo` and `GetTickCount`: the calling session's input (the tick's 49.7-day wrap is handled). A session-0 service cannot see the user's input and gets -1 | `GetSystemPowerStatus`: AC or battery, charging, percent, time left; works in any session | No public API reports thermal pressure: unknown |
| Linux | With the session bus (`DBUS_SESSION_BUS_ADDRESS`, which a systemd user service has; no display needed): `org.gnome.Mutter.IdleMonitor.GetIdletime` (GNOME), then the freedesktop Screen Saver service's `GetSessionIdleTime` (KDE Plasma, Xfce, Cinnamon, MATE). Else with `DISPLAY`: the XScreenSaver extension's idle time. Headless with neither: -1 | `/sys/class/power_supply`: mains (`online`), batteries (`capacity`, `status`, energy or charge for the time left); several batteries summed by capacity. No supplies at all: mains, no battery | Thermal zones (`/sys/class/thermal/thermal_zone*`) against their trip points: at the critical trip critical; at or above the highest passive or active trip serious; within 10 °C below that trip fair; below it nominal. No zones or no trip points: unknown |
| wasm32, iOS, Android, xtos, 6502, m68k | -1 | unknown | unknown |

Details worth knowing:

- **Linux idle over D-Bus.** The client is built into this file over
  [`Socket`](/compiler/api/socket/): EXTERNAL authentication with the caller's
  uid, then the method call. The abstract-bus addresses (`unix:abstract=`) are
  skipped; a desktop or a systemd user service has the path form. Mutter's
  `GetIdletime` answers in milliseconds (converted to seconds);
  `GetSessionIdleTime` answers in seconds. On Plasma Wayland the Screen Saver
  service may answer `NotSupported`, and the X server (XWayland) has no
  screen-saver extension; such a session reports -1 unless the session bus has
  an idle service. Compositors with neither (wlroots-based ones, for example)
  report -1.
- **Linux thermal** uses the kernel's trip points, not an absolute
  temperature: a zone with only a critical trip can say critical or nominal;
  a zone with only active trips (fan steps, as on some ARM boards) treats the
  highest as the serious threshold. Zones with a reading but no trip points
  are skipped. `/proc/pressure/thermal` is not used: the mapping from its
  stall percentages to the four levels would be a guess.
- **Linux power** sums several batteries by capacity (`energy_full` or
  `charge_full`), charging when any battery reports `Charging`, and time left
  from `energy_now`/`power_now` (or `charge_now`/`current_now`): to empty
  when discharging, to full when charging.
- **The Windows session-0 case** is reported as unknown rather than solved: a
  worker that needs real idle time on Windows runs as a per-user logon task,
  which gets the interactive session.
- **macOS** reads go through `dlopen`/`dlsym` (CoreGraphics, IOKit,
  CoreFoundation and the Objective-C runtime for `NSProcessInfo`), as
  `NetworkMonitor.xc` does for Network.framework, so a program that does not
  call `SystemState` links to nothing new.

## GPUs

`SystemState.gpus()` is `Par.gpuInfo`: the GPUs in [`par`](/compiler/language/par/)'s
own worker set — every GPU the box has (each CUDA card, Vulkan for a card
CUDA does not reach, Metal) and remote par workers — so the names are the
ones `Par.ranOn` gives: `cuda:<name>`, `vulkan:<name>…`, `metal:<name>`,
`remote:<name>`. The memory each runtime reports is the same it uses for
tiling:

| Runtime | `totalBytes` | `freeBytes` |
|---|---|---|
| CUDA | the card's total, `cuMemGetInfo_v2` on par's context | free on that context |
| Vulkan | the device-local heaps' total | `VK_EXT_memory_budget`'s budget less usage; 0 (unknown) without the extension |
| Metal | `recommendedMaxWorkingSetSize` | that less `currentAllocatedSize`. On Apple silicon this is a budget of unified memory, not physical VRAM |
| remote | what the worker's daemon reported | the same |

`SystemState.gpus()` (and `Par.gpuInfo(out)`) makes the worker set ready
first: the first call opens every GPU, which costs a few hundred
milliseconds, as the first `par` block does. A program forced to the CPU
(`XC_PAR_WORKERS=cpu`, `--par-devices=cpu`) has an empty list, as does a
target without GPU runtimes (wasm32, xt6502, m68k, xtos, iOS); WebGPU reports
no memory, so wasm32 has no entries either. Android has Vulkan through par,
so its list is par's Vulkan workers.

:::note[Availability]
**arm64** (macOS, Linux, Android), **x86_64**, **win64**, **wasm32**,
**arm9**, **m68k** and **xt6502**: the API exists on every target. Targets
with no support compile and return the unknown answers (-1, `known` false,
`ThermalState.unknown()`, an empty array).
:::

## Topics

**The state** · [idleSeconds](#idleseconds) · [power](#power) · [thermal](#thermal) · [gpus](#gpus)

**Watching** · [start](#start) · [stop](#stop) · [isRunning](#isrunning) · [setSource](#setsource) · [report](#report)

**Values** · [PowerState](#powerstate) · [ThermalState](#thermalstate) · [GPUInfo](#gpuinfo) · [the notification](#system_state_did_change)

---

## The state

### idleSeconds

```c
static i64 idleSeconds(void)
```

Seconds since the last user input: keyboard, mouse, touch. `-1` when the
platform cannot say (no display and no session bus, a service in session 0,
an unsupported target). Whole seconds. Any thread.

### power

```c
static PowerState* power(void)
```

A fresh [PowerState](#powerstate) each call. Any thread.

### thermal

```c
static i32 thermal(void)
```

The thermal pressure, one of [ThermalState](#thermalstate)'s values;
`ThermalState.unknown()` when the platform cannot say. Any thread.

### gpus

```c
static Array* gpus(void)
```

The GPUs `par` can use, a [GPUInfo](#gpuinfo) each, in the worker set's
order. The first call opens par's GPU set (see [GPUs](#gpus)). Any thread.

---

## Watching

### start

```c
static void start(void)
```

Starts watching. Samples every 2 seconds, and at once when the platform has a
native signal (macOS's thermal-state notification), and posts
`SYSTEM_STATE_DID_CHANGE` once at start, on the main run loop. Call from the
thread that runs the loop. Starting a started monitor does nothing.
`start()` does not open the GPUs itself: the GPU list is watched once
[`gpus()`](#gpus) has started par's worker set.

### stop

```c
static void stop(void)
```

Stops watching: cancels the timer, removes the native signal's observer, and
switches a [source](#setsource) off.

### isRunning

```c
static bool isRunning(void)
```

Whether the monitor is running.

### setSource

```c
static void setSource(callback source void(bool on))
```

Where the platform has no source of its own (Android, or a test), a toolkit
or the program gives one: `on` true to start reporting, false to stop. It
reports each change with [`report`](#report), the first at once. Registered
while the monitor runs, it is switched on now. While a source is on,
`idleSeconds()`, `power()` and `thermal()` answer from its last report.
`gpus()` is always par's.

### report

```c
static void report(i64 idleSeconds, bool powerKnown, bool onMains, bool hasBattery, bool charging,
                   i32 percent, i64 secondsLeft, i32 thermal, bool first)
```

A source's report, from any thread: posted on the main loop as
`SYSTEM_STATE_DID_CHANGE` when the state differs from the last sample (or
always for `first`). `idleSeconds`, `percent` and `secondsLeft` are `-1` when
unknown; `thermal` is a `ThermalState` value.

## SYSTEM_STATE_DID_CHANGE

`"SystemStateDidChange"`, defined in `SystemState.xc`. Posted on the main
run loop, with no `userInfo`, when the power, the thermal state or the GPU
list changes, or the idle time falls (the user was active). Idle time
*growing* is not a change: a machine nobody touches does not post once a
sample. After `start()` the first sample is always posted.

```c
#define SYSTEM_STATE_DID_CHANGE "SystemStateDidChange"
```

## PowerState

The reading [`power()`](#power) returns. A fresh object each call; the fields
are set when it is made.

```c
class PowerState : Object
    {
    bool known;        // false: the platform cannot say here
    bool onMains;      // true: mains power; false: on battery
    bool hasBattery;   // false on a desktop with no battery
    bool charging;
    i32 percent;       // 0..100, -1 unknown
    i64 secondsLeft;   // until empty, or full when charging; -1 unknown
    }
```

## ThermalState

The thermal pressure levels, as `i32` values in ascending severity, and
their names.

```c
class ThermalState
    {
    static i32 unknown(void)  { return (i32)-1; }
    static i32 nominal(void)  { return (i32)0; }
    static i32 fair(void)     { return (i32)1; }
    static i32 serious(void)  { return (i32)2; }
    static i32 critical(void) { return (i32)3; }

    static String* name(i32 state)   // "unknown", "nominal", "fair", "serious" or "critical"
    }
```

## GPUInfo

One GPU [`gpus()`](#gpus) returns. A plain record, defined in `Par.xc` (where
`Par.gpuInfo` makes them); read its fields.

```c
class GPUInfo : Object
    {
    String* name;      // as Par.ranOn names it: "cuda:<name>", "vulkan:<name>…", "metal:<name>", "remote:<name>"
    u64 totalBytes;    // the device's memory as its driver reports it; 0 unknown
    u64 freeBytes;     // free now (see GPUs); 0 unknown
    bool remote;       // a par worker on another machine (name starts "remote:")
    }
```
