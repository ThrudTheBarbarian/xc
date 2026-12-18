---
title: NetworkMonitor
description: "Told when network connectivity changes: Wi-Fi to cellular, offline to online, a wake from sleep onto another network. A NotificationCenter notification on the main run loop with the new path. A complete reference for NetworkMonitor and NetworkPath."
slug: versions/1.1/compiler/api/networkmonitor
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`NetworkMonitor` tells a program when its network changes: offline to online,
Wi-Fi to cellular, a wake from sleep onto another network. A mail client
reconnects at once when the path changes instead of waiting for a TCP timeout.

Each change is posted on the main [`RunLoop`](/versions/1.1/compiler/api/runloop/) as a
[`NotificationCenter`](/versions/1.1/compiler/api/notificationcenter/) notification named
`NETWORK_PATH_DID_CHANGE` (`"NetworkPathDidChange"`), with the new
`NetworkPath` under `"path"` in its `userInfo`.

```c
#import "NetworkMonitor.xc"

class Mailer : Object
    {
    void pathChanged(Notification* n)
        {
        NetworkPath* p = (NetworkPath* ?)n.userInfo.get((Hashable*)String.withCString("path"));
        if (p.satisfied)
            {
            // reconnect now
            }
        }
    }

Mailer* m = new Mailer();
NotificationCenter.shared().addObserver((Object*)m, &m.pathChanged,
                                        String.withCString(NETWORK_PATH_DID_CHANGE), (Object*)0);
NetworkMonitor.start();   // the first path follows at once
RunLoop.main().run();
```

A notification is posted when any of the path's fields change, and also when
the default route moves to another interface while it stays satisfied. After
`start()`, the first path is always posted, so the program learns where it
stands without a separate query.

## Where the path comes from

| Target | Source | `satisfied` | `interfaces` | `expensive` | `constrained` |
|---|---|---|---|---|---|
| macOS, iOS | Network.framework's path monitor | the path is satisfied | the interface types the path uses | the system marks the path expensive (cellular, a personal hotspot) | Low Data Mode |
| Linux | route netlink, watched on the main run loop | a default route exists on an interface that is up | Wi-Fi from the interface's wireless entry; `wwan`, `rmnet`, `usb` and `ppp` interfaces as cellular; other interfaces as wired | always false | always false |
| Windows | `NotifyIpInterfaceChange`, then `GetAdaptersAddresses` | an adapter is up with a gateway | the adapter's interface type | always false | always false |
| wasm32 | the `online` and `offline` events (on the page, or the worker the program runs in) and `navigator.connection`'s `change` | `navigator.onLine`, or true where there is none (as under Node) | `navigator.connection.type`: `wifi`, `cellular`, `ethernet`; anything else, or no type, is `NET_OTHER` | a cellular connection | the user's Data Saver (`saveData`) |
| Android | UXKit's driver: `ConnectivityManager`'s default network | the network has the internet capability | the network's transports: Wi-Fi, cellular, Ethernet; anything else is `NET_OTHER` | the network is metered | Data Saver on a metered network |

On Android the source is UXKit's driver, which has the JVM. A program built
with UXKit gets it when the driver boots. The app must ask for
`ACCESS_NETWORK_STATE` (`xcc --emit-apk --uses-permission ACCESS_NETWORK_STATE`);
without it, `start()` reports nothing. A program without UXKit can give its
own source with [`setSource`](#setsource).

:::note[Availability]
**arm64** (macOS, iOS, Linux, Android), **x86_64**, **win64** and **wasm32**.
On **xt6502**, **m68k** and **XTOS** there is no network stack to watch:
`start()` reports nothing and `current()` stays unknown.
:::

## Topics

**Watching** · [start](#start) · [stop](#stop) · [isRunning](#isrunning) · [current](#current)

**Sources** · [setSource](#setsource) · [report](#report)

**The path** · [NetworkPath](#networkpath) · [interface bits](#interface-bits)

---

## Watching

### start
```c
static void start(void)
```
Starts watching. The first path is posted at once, on the main run loop.
Starting a monitor that is already running does nothing.

### stop
```c
static void stop(void)
```
Stops watching. Nothing more is posted until the next `start()`.

### isRunning
```c
static bool isRunning(void)
```
Whether the monitor is watching.

### current
```c
static NetworkPath* current(void)
```
The last path seen. Before the first one it is unknown: `known` is false,
and `satisfied` is true, so a program that never starts the monitor does not
decide it is offline.

## Sources

### setSource
```c
static void setSource(callback source void(bool on))
```
Gives the monitor a source where the platform has none of its own, such as
Android, where UXKit's driver registers itself. The monitor calls the source
with `true` from `start()` and `false` from `stop()`. If the monitor is
already running, the source is switched on at once. The source reports each
path with [`report`](#report), the first one as soon as it can.

### report
```c
static void report(bool satisfied, bool expensive, bool constrained, u32 interfaces, bool first)
```
A source's report of the path. It may be called from any thread. The path is
posted on the main run loop when it differs from the last one, and always when
`first` is true. `interfaces` holds [interface bits](#interface-bits).

## The path

### NetworkPath
```c
class NetworkPath : Object
    {
    bool satisfied;   // a usable route exists
    bool expensive;   // the system marks it expensive: cellular, a hotspot, metered
    bool constrained; // the user asked to save data: Low Data Mode, Data Saver
    u32 interfaces;   // NET_* bits of the interfaces carrying it; 0 when not satisfied
    bool known;       // false before the first path is reported
    }
```
Where the network is. The table [above](#where-the-path-comes-from) gives what
each field means on each target.

### Interface bits
```c
#define NET_WIFI     1
#define NET_CELLULAR 2
#define NET_WIRED    4
#define NET_OTHER    8
```
The kinds of interface in `NetworkPath.interfaces`. A path can use more than
one.
