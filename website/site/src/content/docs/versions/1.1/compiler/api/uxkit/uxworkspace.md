---
title: UXWorkspace
description: "Hand a local file to the system's own app for its type: an invitation to the calendar, an attachment to its viewer."
slug: versions/1.1/compiler/api/uxkit/uxworkspace
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXWorkspace` hands a file that is already on disk to the system's own app for
its type. A mail client uses it for "Add to Calendar": it writes the invitation
as an `.ics` file and gives it to the calendar. "Open" on an attachment works
the same way. Only local files are opened: never an address, and nothing is
fetched.

```c
#import "UXWorkspace.xc"

if (!UXWorkspace.openFile(path, "text/calendar"))
    {
    // nothing here takes the file: offer Save instead
    }
```

## Methods

### `static bool openFile(u8* path, u8* mimeType)`

Opens `path` with the system's app for `mimeType`. With a null `mimeType` the
type comes from the file's extension (see `mimeFor`). Answers true when an app
was started or offered, and false when nothing handles the file, or there is no
such file. On false, offer the user Save (a [`UXSavePanel`](/versions/1.1/compiler/api/uxkit/uxsavepanel/))
instead, so the file still goes somewhere useful.

The answer comes back at once on every platform, so there is no block form.

### `static u8* mimeFor(u8* path)`

The MIME type for a file name's extension, ignoring case: `text/calendar` for
`.ics`, `application/pdf` for `.pdf`, and so on for common mail attachments.
`application/octet-stream` when the extension is not known, or there is none.

### `static bool exists(u8* path)`

Whether `path` names a file that can be read.

## What each platform does

| Platform | What happens |
|---|---|
| macOS | The default app for the file's type opens it. False when no app is registered for the type. |
| iOS | iOS has no default app, so the "Open in" menu offers the apps that take the file, and the user picks one. False when no app takes it. |
| Android | A view intent goes to the app the user chose for the type, and the file is shared with it read-only. False when no app takes the type. Sharing the file needs UXKit's file provider (`org.compile_xc.uxkit.UXFileProvider`, authority `<package>.uxfiles`) declared in the APK's manifest: pass `manifest-fragment.xml`, installed beside the Android library, with `--manifest-fragment`. Without it the answer is false and the app offers Save. |
| Linux (GTK) | The desktop's default app for the type opens it. |
| Windows | The shell's "open" verb. False when no app is registered for the type. |
| Web | A page has no apps of its own, so the browser downloads the file under its own name and type, and the user opens it from there. |
| GEM | Not supported: false. |

On Android, only files in the app's own files, cache or external-files folders
can be shared. The installed Android library carries the fragment:

```sh
a="$(xcc --print-3p-dir)/uxkit/android"
xcc -A android --emit-apk app.xc -o app.apk --with-lib "$a/libUXKit-1-1.so" \
    --with-lib "$a/libUXAndroid.so" --with-dex "$a/classes.dex" \
    --manifest-fragment "$a/manifest-fragment.xml"
```
