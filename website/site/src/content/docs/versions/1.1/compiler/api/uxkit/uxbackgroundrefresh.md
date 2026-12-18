---
title: UXBackgroundRefresh
description: "Work the system lets the app do now and then in the background: fetching new mail every so often, so the inbox is current when the user opens it."
slug: versions/1.1/compiler/api/uxkit/uxbackgroundrefresh
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXBackgroundRefresh` asks the system to run some work now and then while the
app is in the background. A mail client fetches new mail every so often, so the
inbox is current when the user opens it, and so a
[notification](/versions/1.1/compiler/api/uxkit/uxnotifier/) can say what arrived. The
system decides when the work runs, from the interval asked for, the battery,
the network and how the user uses the app. Keep the work short, and say when it
is done.

```c
#import "UXBackgroundRefresh.xc"
```

```c
void fetch(UXBackgroundRefresh* r)
    {
    i32 fresh = mailbox.fetchNew();      // short: the system may stop the app if it runs on
    if (fresh > 0)
        UXNotifier.post(...);
    r.done(fresh > 0);
    }
...
UXBackgroundRefresh.start((u8*)"com.example.mail.fetch", 15 * 60, &self.fetch);
```

| Backend | The scheduler |
|---|---|
| macOS | `NSBackgroundActivityScheduler`: about every interval, give or take half of it |
| iOS | `BGTaskScheduler`: iOS chooses when, no sooner than the interval; the simulator has no background tasks, so `start` returns `0` there |
| Others | not yet: `start` returns `0` |

On iOS the app's `Info.plist` must name the identifier, and list `fetch` as a
background mode. With `xcc --emit-app`, put the two keys in a fragment and
merge it into the generated `Info.plist`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>BGTaskSchedulerPermittedIdentifiers</key>
  <array><string>com.example.mail.fetch</string></array>
  <key>UIBackgroundModes</key>
  <array><string>fetch</string></array>
</dict></plist>
```

```sh
xcc -A ios app.xc --emit-app --bundle-id com.example.mail --plist-merge fetch.plist -o Mail
```

Call `start` while the app launches: iOS only runs a task registered then.

### start

```c
static UXBackgroundRefresh* start(u8* ident, i32 seconds, callback run void(UXBackgroundRefresh* r))
```

Asks for `run` to be called about every `seconds`, at the system's choice of
moment, under the identifier `ident` (reverse-DNS, for example
`com.example.mail.fetch`). Returns the refresh, which keeps itself alive, or
`0` where the platform has none. Starting the same identifier again replaces the
earlier one.

### done / isRunning / stop

```c
void done(bool newData)
bool isRunning(void)
void stop(void)
```

`done` ends a run. `newData` says whether it found anything; iOS learns from it
how often the app is worth running. `isRunning` is true from the call to `run`
until `done`. `stop` asks for no more runs.
