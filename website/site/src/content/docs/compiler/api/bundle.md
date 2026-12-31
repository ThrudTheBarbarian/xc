---
title: Bundle
description: "Where a program's own files live: name one directory and resolve resources inside it, so a launcher, an icon and a test harness all find the same files. A complete method reference."
---

`Bundle` names the one directory a program's resources live in — a shader, a
font, a template, a dictionary, a set of fixtures — and resolves a resource name
inside it. "The directory I was started from" is not an answer to that question:
a launcher, a desktop icon and a test harness each start a program somewhere
else.

```c
#import "Bundle.xc"
```

## Overview

[`Bundle.main()`](#main) is the directory of the **running executable**
(`argv[0]`), which is where an installed program's resources sit. When the
layout is different, `$XCC_BUNDLE_ROOT` overrides it, and
[`Bundle.withRoot`](#withroot) names any directory outright — which is what a
test wants.

```c
Bundle* b = Bundle.main();
String* t = b.textForResource(String.withCString("greeting"), String.withCString("txt"));
if (t == 0) { /* there is no such resource */ }
```

[`resourcePath`](#resourcepath) is `<root>/Resources` when such a directory
exists and `<root>` otherwise, so the same source works for an app that has a
`Resources` folder and for one that keeps everything flat.

A missing resource is **`0`, not an empty string**, so "there is no such
resource" and "the resource is empty" stay different answers.

A resource too large to ship, or one that changes apart from the program (a
spelling dictionary, a dataset), can be [fetched once and
kept](#fetched-resources) instead.

:::note[Availability]
`Bundle` is a `generic/lib/` class and is cross-platform: **arm64**, **arm9**,
**m68k**, **x86_64** and **win64** read resources; **wasm32** reads them through
its loader. On **xt6502** there is no filesystem and no `argv`, so a bundle can
be named — [`root`](#root), [`directoryOf`](#directoryof) and the path builders
all work — but [`textForResource`](#textforresource) and its siblings always
answer `0`. [Fetched resources](#fetched-resources) are on the targets that can
fetch: arm64 (macOS, iOS, Android), x86_64, win64 and wasm32.
:::

## Fetched resources

```c
Bundle* b = Bundle.main();
b.dataForResourceWithSourceUrl(String.withCString("words"), String.withCString("txt"),
    String.withCString("https://example.org/words.txt"),
    block void(u32 status, Data* data) {
        if (status == (u32)200) { /* data holds the bytes */ }
    });
```

[`dataForResourceWithSourceUrl`](#dataforresourcewithsourceurl) looks in three
places:
1. The installed resource, as [`dataForResource`](#dataforresource) reads it.
2. The program's cache.
3. The URL, fetched once: the bytes are kept in the cache, so the next run
   finds them there, without the network.

The fetch is [`Url.fetch`](/compiler/api/url/), so it works wherever that does:
- the browser's own fetch on wasm32;
- [`Http.install()`](/compiler/api/http/) in a native program (https needs the
  TLS library);
- an app's platform delegate, as UXKit's apps have.

The bytes can be anything: text or binary.

Pass the SHA-256 the resource must have, and a fetched copy is checked before
it is used or kept. One that does not match answers
[`statusMismatch()`](#statusmismatch) and is not kept. A cached copy is
checked each time it is read, so a damaged one is fetched again. The installed
resource is the program's own and is not checked.

| status | data | meaning |
|---|---|---|
| `200` | the bytes | installed, cached, or fetched |
| another HTTP status | `0` | the fetch answered with it (`404`: not there) |
| `0` | `0` | no transport for the URL, or the fetch failed |
| `600`, [`statusMismatch()`](#statusmismatch) | `0` | the bytes do not match the SHA-256 asked for |

**When the block runs.** Natively, an installed or cached resource is answered
before the method returns, on the calling thread. A fetch is answered where
`Url.fetch` answers: with `Http`, on the fetch's own thread, unless
[`Http.deliverOn`](/compiler/api/http/) names a run loop. On wasm32 even the
cache is asked asynchronously, so the block runs after the method returns.

**One fetch for many requests.** A second request for a resource already being
fetched waits for that fetch, and both blocks get its answer. Each copy is
written under a temporary name and then moved into place, so a reader (another
thread, another process) sees the old copy or the new one, never part of one.

**Where the cache is.**

| platform | directory |
|---|---|
| any, when set | `$XCC_CACHE_DIR` (for tests and scripts) |
| macOS, iOS | `~/Library/Caches/<id>` (on iOS the app's own home) |
| Linux | `$XDG_CACHE_HOME/<id>`, else `~/.cache/<id>` |
| Windows | `%LOCALAPPDATA%\<id>\Cache` |
| Android | the app's cache directory; a plain executable uses `$TMPDIR/<id>` |
| wasm32 in a browser | IndexedDB: database `xcc-cache`, store `resources`, key `<id>/<entry>` |
| wasm32 under Node | as on Linux |

`<id>` is [`identifier()`](#identifier). A cache entry is
`<name>-<h>.<ext>`, where `<h>` is the first 16 hex digits of the URL's SHA-256,
so a resource fetched from a new URL is a new entry. A copy that cannot be kept
(no cache directory, a full disk) is still answered with `200`, and a warning
is logged.


## Signed bundles

A **plugin** is a bundle another program loads: a library with its resources,
laid out the same way on every platform and signed by its publisher.
`xcc --bundle` builds one:

```sh
xcc --bundle spice -A arm64  -o spice.dylib spice.xc --resources art/
xcc --bundle spice -A x86_64 -o spice.so    spice.xc      # adds linux-x86_64
```

```
spice/
    bundle.json        the manifest: name, version, platforms, every file's SHA-256,
                       the publisher's public key, the protocols it provides and requires
    bundle.sig         the Ed25519 signature over bundle.json
    Exec/macos-arm64/spice.dylib
    Exec/linux-x86_64/spice.so
    Shared/macos-arm64/spice.dylib   the build that shares the host's libRuntime (below)
    Resources/...
```

Each run adds or replaces its target's entry and signs the manifest again.
The publisher key is made on first use in `~/.xcc/bundle-key` (or the file
`--bundle-key` names) and its fingerprint is printed: keep it, because an update
must be signed by the same key. `--bundle-name`, `--bundle-version`,
`--publisher` and `--publisher-domain` fill in the rest of the manifest,
`--property k=v` and `--setting k=v` add the developer's own
[properties](/compiler/api/plugin/#properties), and `--rotate-from <old key>`
hands the bundle over to a [new key](/compiler/api/plugin/#trust); what
the bundle provides and requires comes from the protocols with
[static members](/compiler/language/inheritance/#static-members-an-interface-between-programs)
it declares.

**The publisher key.** By default it is a private file, `~/.xcc/bundle-key`,
readable by you alone (0600), made the first time a bundle is signed;
`--bundle-key <file>` names another. `--bundle-key keychain` keeps it instead
in the operating system's store: the login keychain on macOS, DPAPI on
Windows, the Secret Service on a Linux desktop. That is an opt-in, and it
never prompts: where the store would have to ask (a locked keychain, a machine
reached only over ssh, a Linux server with no keyring) the build stops and
says to use a key file.

**Built in one place, signed in another.** The machine that builds a plugin
need not hold the key:

```sh
# on the build machine (a rack server, CI)
xcc --bundle spice --no-sign -A x86_64 -o spice.so spice.xc
# copy spice/ to the machine with the key, then
xcc --sign-bundle spice
```

`--no-sign` lays the bundle out with its manifest and no signature, which
nothing loads. `--sign-bundle` first checks every file against the manifest,
so a bundle changed on its way is refused, then signs it; `--publisher`,
`--publisher-domain` and `--rotate-from` apply as they do to `--bundle`.

A plugin may load only the system's libraries, or ones shipped inside the
bundle: a library it links that the system does not provide (an xc library
built with `--emit-lib`, say) is refused unless named with `--bundle-lib
<file>`, which puts it beside the code in `Exec/<os>-<arch>/`, listed and
signed like the rest. The loader loads those first, from the verified copy, so
the system never goes looking for them elsewhere.

**Sharing the host's state.** On arm64 macOS, x86-64 and arm64 Linux, Android and win64 a bundle holds two builds of
the plugin. The plain one, in `Exec/<os>-<arch>/`, carries its own copy of
everything it uses, its runtime included, so any host loads it. The other, in
`Shared/<os>-<arch>/`, takes the libRuntime of the xcc that built it and shares
the standard library's state with the host: one class table, so an object made
in the host passes a cast in the plugin and the other way round. The manifest
records which libRuntime that build was made against (`"shared"`). A host
whose libRuntime is that one loads the shared build; any other host, older or
newer, loads the plain one. A plugin is never refused for its runtime, and
never runs against state it was not built for. `--bundle-plain` lays out the
plain build alone, for a smaller bundle when sharing is not needed. `--bundle`
compiles the plugin twice unless it is given. A by-protocol (`protocol/1`)
bundle is always the plain build alone ([Plugin](/compiler/api/plugin/#by-protocol-plugins)).

With `-A wasm32` the entry is `Exec/wasm32/<name>.wasm`, a module with its
own memory that a web page loads. [Plugin](/compiler/api/plugin/) loads a
bundle's code into a running program, on every target.

`BundleSign.verify(dir)` (`#import "BundleSign.xc"`) checks a bundle before
anything in it is used, and says what is wrong: a signature that does not
verify, a manifest with a key given twice, a path outside the bundle, a link,
a file the manifest does not list, or one that has changed since it was
signed.

## Topics

**Construction** · [withRoot](#withroot) · [main](#main) · [mainFrom](#mainfrom) · [directoryOf](#directoryof)

**Paths** · [root](#root) · [resourcePath](#resourcepath) · [pathFor](#pathfor) · [pathForResource](#pathforresource)

**Contents** · [resourceExists](#resourceexists) · [textForResource](#textforresource) · [dataForResource](#dataforresource)

**Fetched resources** · [dataForResourceWithSourceUrl](#dataforresourcewithsourceurl) · [statusMismatch](#statusmismatch) · [identifier](#identifier) · [setIdentifier](#setidentifier) · [cacheDirectory](#cachedirectory)

---

## Construction

### withRoot
```c
static Bundle* withRoot(String* root)
```
A bundle whose resources live under `root`. A null or empty `root` becomes `.`,
so the path builders always produce something usable.

### main
```c
static Bundle* main(void)
```
The bundle of the **running program**: `$XCC_BUNDLE_ROOT` when that is set and
non-empty, otherwise the directory part of `argv[0]`, otherwise `.`.

### mainFrom
```c
static Bundle* mainFrom(String* envName)
```
The same, reading `envName` instead of `$XCC_BUNDLE_ROOT` — for a program with
several bundles, or one that already has a variable of its own. A null or empty
`envName` is [`main`](#main).

### directoryOf
```c
static String* directoryOf(String* path)
```
The directory part of `path`: everything before the last `/` or `\`. A path with
no separator yields `.`; a leading separator yields `/`. Public because the same
question comes up outside a bundle.

[↑ Topics](#topics)

## Paths

### root
```c
String* root(void)
```
The directory the bundle was built with.

### resourcePath
```c
String* resourcePath(void)
```
`<root>/Resources` when that directory exists, `<root>` otherwise. Every
resource lookup goes through here, which is what makes the flat and the
`Resources` layouts interchangeable.

### pathFor
```c
String* pathFor(String* relative)
```
A path inside the resources, whether or not the file is there. An empty
`relative` is [`resourcePath`](#resourcepath) itself.

### pathForResource
```c
String* pathForResource(String* name, String* ext)
String* pathForResource(String* name, String* ext, String* subdir)
```
`<resourcePath>/<subdir>/<name>.<ext>`. An empty `ext` drops the dot, so an
extensionless resource is nameable; an empty `subdir` is the resources
themselves. The path is built whether or not the file is there, so a caller can
name where a resource **would** be.

[↑ Topics](#topics)

## Contents

### resourceExists
```c
bool resourceExists(String* name, String* ext)
```
`true` when the resource is there.

### textForResource
```c
String* textForResource(String* name, String* ext)
```
The resource's bytes as a [`String`](/compiler/api/string/), or **`0`** when it
is missing.

### dataForResource
```c
Data* dataForResource(String* name, String* ext)
```
The resource's bytes as [`Data`](/compiler/api/data/), or **`0`** when it is
missing.

[↑ Topics](#topics)

## Fetched resources (methods)

### dataForResourceWithSourceUrl
```c
void dataForResourceWithSourceUrl(String* name, String* ext, String* sourceUrl,
                                  block void(u32 status, Data* data))
void dataForResourceWithSourceUrl(String* name, String* ext, String* sourceUrl,
                                  String* sha256, block void(u32 status, Data* data))
```
The resource `name.ext`: installed, else cached, else fetched from `sourceUrl`
and kept (see [Fetched resources](#fetched-resources)). `sha256` is 64 hex
digits, either case; null or empty checks nothing.

### statusMismatch
```c
static u32 statusMismatch(void)
```
`600`: the status of a fetched resource whose bytes do not match the SHA-256
asked for. It is outside the range of HTTP statuses.

### identifier
```c
String* identifier(void)
```
The name the program's cache is kept under: the executable's name without its
extension, unless [`setIdentifier`](#setidentifier) named another.

### setIdentifier
```c
void setIdentifier(String* ident)
```
Keeps the cache under `ident` instead (an app's reverse-DNS id, say).

### cacheDirectory
```c
String* cacheDirectory(void)
```
The directory this program's fetched resources are kept in, made if it is not
there. `0` when there is none. Not on wasm32, whose cache is the loader's.

[↑ Topics](#topics)

## See also

- [Settings](/compiler/api/settings/): where a program's *values* are kept, as
  opposed to where its *files* live.
- [String](/compiler/api/string/): the type a resource path and a text resource
  come back as.
- [Url](/compiler/api/url/) and [Http](/compiler/api/http/): how a resource is
  fetched.
