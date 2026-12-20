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

// Bundle.xc — where a program's own files live (the NSBundle-shaped hole).
// =================================================================
//
// A program that ships a shader, a font, a template, a dictionary or a set of
// fixtures needs to find them at run time, and "the directory I was started
// from" is not the answer: a launcher, a desktop icon and a test harness each
// start it somewhere else. Bundle names the one directory the program's
// resources live in, and resolves a resource name inside it.
//
//   Bundle* b = Bundle.main();
//   String* t = b.textForResource(String.withCString("greeting"), String.withCString("txt"));
//   if (t == 0) { ... }                     // missing — NOT empty
//
// Bundle.main() is the directory of the RUNNING EXECUTABLE (argv[0]), with
// $XCC_BUNDLE_ROOT overriding it when set — the escape hatch for a layout
// where the resources are not beside the binary. Bundle.withRoot() names any
// directory, which is what a test wants.
//
// resourcePath() is <root>/Resources when such a directory exists and <root>
// otherwise, so the same source works for an app that has a Resources folder
// and for one that keeps everything flat.
//
// Not ambient: `#import "Bundle.xc"` names it, as it does Files.
//
// A resource the program does not ship can be fetched once and kept (#1764):
//
//   b.dataForResourceWithSourceUrl(String.withCString("words"), String.withCString("txt"),
//       String.withCString("https://example.org/words.txt"),
//       block void(u32 status, Data* data) { ... });
//
// answers from the installed resource when there is one, else from this
// program's cache, else fetches the URL (through Url.fetch: the browser's
// fetch on wasm32, Http.install() or an app's platform delegate natively),
// keeps it in the cache and answers with that. A form with an expected
// SHA-256 checks the bytes before they are used or kept. See
// dataForResourceWithSourceUrl and cacheDirectory below.

#import "String.xc"
#import "Data.xc"
#import "Platform.xc"

#if ARCH_6502
// A 6502 has no filesystem and no argv: the root is the working directory (or
// whatever $XCC_BUNDLE_ROOT would be, which is always unset there) and no
// resource can be found. Files.xc is not imported, so nothing here can reach
// the link as an undefined `_xt_file_*`.
#else
#import "Files.xc"
#import "Process.xc"
#endif

// The fetch-and-cache (#1764): on the hosted targets, where Url.fetch has a
// transport and there is somewhere to keep a file.
#if ARCH_arm64 || ARCH_x86_64 || OS_windows || ARCH_wasm32
#define BUNDLE_FETCH 1
#import "Url.xc"
#import "Sha256.xc"
#import "Directory.xc"
#endif
#if BUNDLE_FETCH && !ARCH_wasm32
i32 _xt_atomic_cas_i32(pointer slot, i32 expected, i32 desired);
void _xt_thread_yield(void);
#if OS_windows
u32 GetCurrentProcessId(void);
#else
i32 getpid(void);
#endif
#endif
#if ARCH_wasm32
// The cache on wasm32 is the loader's (#1764): IndexedDB in a browser, files
// under the cache directory in Node. _b_cache_get answers through
// _xt_bundle_cache_done (below the class) with the token it was given.
#package browser
extern void _b_cache_get(u32 token, u8* key, u32 kn);
extern void _b_cache_put(u8* key, u32 kn, u8* p, u32 n);
#endif
#if BUNDLE_FETCH
// A fetch in flight for one cache entry, and the blocks waiting for it: a
// second request for the same entry joins the first rather than fetching
// again. Natively the list is guarded by a spin lock (a fetch completes on
// the transport's thread); wasm32 has the one thread.
class BundleWaiter
    {
    block cb void(u32, Data*);
    BundleWaiter* next;
    }
class BundleFetch
    {
    String* key;
    BundleWaiter* waiters;
    BundleFetch* next;
    u32 token;          // wasm32: the cache lookup's
    String* url;
    String* want;
    }
BundleFetch* _bundle_fetches = (BundleFetch*)0;
i32 _bundle_lock = (i32)0;
u32 _bundle_tmp_seq = (u32)0;
#define BUNDLE_STATUS_MISMATCH 600
#endif

// The running image's own path, from the OS where it says (argv[0] is only
// what the caller typed: plain `myapp` from PATH names no directory).
#if OS_windows
u32 GetModuleFileNameA(pointer module, u8* buf, u32 size);
#elif OS_darwin
i32 _NSGetExecutablePath(u8* buf, u32* size);
#elif ARCH_x86_64 || OS_linux || OS_android
i64 readlink(u8* path, u8* buf, u64 size);
#endif

class Bundle
    {
    String* _root;
    String* _ident;

    void init(void)
        {
        _root = String.withCString(".");
        }

    // ── construction ─────────────────────────────────────────────────────

    static Bundle* withRoot(String* root)
        {
        Bundle* b = new Bundle();
        b._root = (root == 0 || root.byteLength() == (u32)0)
                  ? String.withCString(".")
                  : String.withString(root);
        return b;
        }

    // The running executable's directory, or $XCC_BUNDLE_ROOT when that is
    // set and non-empty.
    static Bundle* main(void)
        {
        String* over = Platform.env(String.withCString("XCC_BUNDLE_ROOT"));
        if (over != 0 && over.byteLength() > (u32)0)
            return Bundle.withRoot(over);
#if ARCH_6502
        return Bundle.withRoot(String.withCString("."));
#else
        String* exe = Bundle.executablePath();
        if (exe == 0 || exe.byteLength() == (u32)0)
            return Bundle.withRoot(String.withCString("."));
        String* dir = Bundle.directoryOf(exe);
        return Bundle.withRoot(dir);
#endif
        }

    // The same answer, but reading a named variable — a program with several
    // bundles, or one with a variable of its own, does not have to share the
    // default's name.
    static Bundle* mainFrom(String* envName)
        {
        if (envName == 0 || envName.byteLength() == (u32)0)
            return Bundle.main();
        String* over = Platform.env(envName);
        if (over != 0 && over.byteLength() > (u32)0)
            return Bundle.withRoot(over);
        return Bundle.main();
        }

    // Where the running executable is. The OS says on Windows
    // (GetModuleFileNameA), on Apple platforms (_NSGetExecutablePath) and on
    // Linux and Android (/proc/self/exe, bundles-and-plugins.md §6 step 1).
    // Elsewhere argv[0] is the answer when it names a directory, and when it
    // does not (`myapp`, started from PATH) the PATH is searched as the shell
    // did. It used to be argv[0] alone, so a program started from PATH looked
    // for its resources in whatever directory it was started from.
    since("0.66") static String* executablePath(void)
        {
#if ARCH_6502
        return (String*)0;
#else
#if OS_windows
        u8 wbuf[1024];
        u32 wn = GetModuleFileNameA((pointer)0, &wbuf[0], (u32)1024);
        if (wn > (u32)0 && wn < (u32)1024)
            return String.withBytes(&wbuf[0], wn);
#elif OS_darwin
        u8 mbuf[1024];
        u32 msize = (u32)1024;
        if (_NSGetExecutablePath(&mbuf[0], &msize) == (i32)0)
            return String.withCString(&mbuf[0]);
#elif ARCH_x86_64 || OS_linux || OS_android
        // Linux and Android: the kernel's own answer, exact whatever argv[0]
        // says (a symlink, a relative start, an exec by a launcher).
        u8 lbuf[1024];
        i64 ln = readlink((u8*)"/proc/self/exe", &lbuf[0], (u64)1023);
        if (ln > (i64)0)
            return String.withBytes(&lbuf[0], (u32)ln);
#endif
        String* a0 = Process.argument((u32)0);
        if (a0 == 0 || a0.byteLength() == (u32)0)
            return (String*)0;
        for (u32 i = (u32)0; i < a0.byteLength(); i = i + (u32)1)
            if (a0.byteAt(i) == (u8)'/' || a0.byteAt(i) == (u8)'\\')
                return a0;
        String* path = Platform.env(String.withCString("PATH"));
        if (path == 0)
            return a0;
#if OS_windows
        u8 sep = (u8)';';
#else
        u8 sep = (u8)':';
#endif
        Array* dirs = path.splitOnByte(sep);
        for (u32 i = (u32)0; i < dirs.count(); i = i + (u32)1)
            {
            String* d = (String*)dirs.get(i);
            if (d.byteLength() == (u32)0)
                continue;
            String* cand = d.appendingPathComponent(a0);
            if (Files.exists(cand))
                return cand;
            }
        return a0;
#endif
        }

    // ── paths ────────────────────────────────────────────────────────────

    static String* directoryOf(String* path)
        {
        if (path == 0)
            return (String*)0;
        u32 n = path.byteLength();
        i32 slash = (i32)-1;
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            {
            u8 c = path.byteAt(i);
            if (c == (u8)'/' || c == (u8)'\\')
                slash = (i32)i;
            }
        if (slash < (i32)0)
            return String.withCString(".");
        if (slash == (i32)0)
            return String.withCString("/");
        return path.substringBytes((u32)0, (u32)slash);
        }

    since("0.64") String* root(void)
        {
        return _root;
        }

    // <root>/Resources when that directory exists, <root> otherwise.
    since("0.64") String* resourcePath(void)
        {
#if ARCH_6502
        return _root;
#else
        String* r = _root.appending(String.withCString("/Resources"));
        return Files.exists(r) ? r : _root;
#endif
        }

    // A path inside the resources, whether or not the file is there.
    since("0.64") String* pathFor(String* relative)
        {
        if (relative == 0 || relative.byteLength() == (u32)0)
            return resourcePath();
        return resourcePath().appending(String.withCString("/")).appending(relative);
        }

    // <resourcePath>/<subdir>/<name>.<ext>. An empty `ext` drops the dot, so
    // an extensionless resource is nameable; an empty `subdir` is the root.
    since("0.64") String* pathForResource(String* name, String* ext, String* subdir)
        {
        String* p = resourcePath();
        if (subdir != 0 && subdir.byteLength() > (u32)0)
            p = p.appending(String.withCString("/")).appending(subdir);
        p = p.appending(String.withCString("/")).appending(name);
        if (ext != 0 && ext.byteLength() > (u32)0)
            p = p.appending(String.withCString(".")).appending(ext);
        return p;
        }

    since("0.64") String* pathForResource(String* name, String* ext)
        {
        return pathForResource(name, ext, (String*)0);
        }

    since("0.64") bool resourceExists(String* name, String* ext)
        {
#if ARCH_6502
        return false;
#else
        return Files.exists(pathForResource(name, ext, (String*)0));
#endif
        }

    // ── contents ─────────────────────────────────────────────────────────

    // The resource's bytes as text, or 0 when it is missing — NOT an empty
    // string, so "there is no such resource" and "the resource is empty" are
    // different answers.
    since("0.64") String* textForResource(String* name, String* ext)
        {
#if ARCH_6502
        return (String*)0;
#else
        return Files.readText(pathForResource(name, ext, (String*)0));
#endif
        }

    since("0.64") Data* dataForResource(String* name, String* ext)
        {
#if ARCH_6502
        return (Data*)0;
#else
        return Files.readData(pathForResource(name, ext, (String*)0));
#endif
        }
#if BUNDLE_FETCH
    // ── fetched resources (#1764) ────────────────────────────────────────

    // The name this program's cache is kept under: the executable's name
    // without its extension, unless setIdentifier named another (an app's
    // reverse-DNS id, say).
    since("1.1.1") String* identifier(void)
        {
        if (_ident != 0 && _ident.byteLength() > (u32)0)
            return _ident;
        String* exe = Bundle.executablePath();
        if (exe == 0 || exe.byteLength() == (u32)0)
            // Not "xcc-…": every object carries this string, and "xcc-" and six
            // letters is the compiler's own scratch-directory name, which a
            // test looks for to prove none leaks (cpp-object-repro.sh).
            return String.withCString("xc-program");
        u8* b = exe.cString();
        u32 n = exe.byteLength();
        u32 from = (u32)0;
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            if (b[i] == (u8)'/' || b[i] == (u8)'\\')
                from = i + (u32)1;
        u32 to = n;
        for (u32 i = n; i > from; i = i - (u32)1)
            if (b[i - (u32)1] == (u8)'.')
                {
                to = i - (u32)1;
                break;
                }
        if (to <= from)
            to = n;
        return String.withBytes(b + from, to - from);
        }

    since("1.1.1") void setIdentifier(String* ident)
        {
        _ident = ident == 0 ? (String*)0 : String.withString(ident);
        }

    // The status a fetched resource answers with when its bytes do not match
    // the SHA-256 it was asked for (outside the range of HTTP statuses).
    since("1.1.1") static u32 statusMismatch(void)
        {
        return (u32)BUNDLE_STATUS_MISMATCH;
        }

#if !ARCH_wasm32
    // Where this program keeps fetched resources, made when it is first
    // used: $XCC_CACHE_DIR when set (on every target: for tests and
    // scripts); else ~/Library/Caches/<id> on macOS and iOS (the iOS home is
    // the app's own), %LOCALAPPDATA%\<id>\Cache on Windows, the app's cache
    // directory on Android (/data/user/0/<package>/cache, the package being
    // the process's name; a plain executable uses $TMPDIR/<id>), and
    // $XDG_CACHE_HOME/<id> or ~/.cache/<id> elsewhere. 0 when there is none.
    since("1.1.1") String* cacheDirectory(void)
        {
        String* d = Platform.env(String.withCString("XCC_CACHE_DIR"));
        if (d.byteLength() == (u32)0)
            d = Bundle._platformCache(identifier());
        if (d == 0 || d.byteLength() == (u32)0)
            return (String*)0;
        Bundle._makeDirs(d);
        return Files.exists(d) ? d : (String*)0;
        }

    static String* _platformCache(String* id)
        {
#if OS_darwin
        String* h = Platform.home();
        if (h.byteLength() == (u32)0)
            return (String*)0;
        return h.appending(String.withCString("/Library/Caches/")).appending(id);
#elif OS_windows
        String* l = Platform.env(String.withCString("LOCALAPPDATA"));
        if (l.byteLength() == (u32)0)
            return (String*)0;
        return l.appending(String.withCString("\\")).appending(id).appending(String.withCString("\\Cache"));
#elif OS_android
        String* cmd = Files.readText(String.withCString("/proc/self/cmdline"));
        if (cmd != 0 && cmd.byteLength() > (u32)0)
            {
            String* pkg = String.withCString(cmd.cString());   // up to the first NUL
            String* c = String.withCString("/data/user/0/").appending(pkg).appending(String.withCString("/cache"));
            if (pkg.byteLength() > (u32)0 && pkg.cString()[0] != (u8)'/' && Files.exists(c))
                return c;
            }
        String* t = Platform.env(String.withCString("TMPDIR"));
        if (t.byteLength() == (u32)0)
            t = String.withCString("/data/local/tmp");
        return t.appending(String.withCString("/")).appending(id);
#else
        String* x = Platform.env(String.withCString("XDG_CACHE_HOME"));
        if (x.byteLength() == (u32)0)
            {
            String* h = Platform.home();
            if (h.byteLength() == (u32)0)
                return (String*)0;
            x = h.appending(String.withCString("/.cache"));
            }
        return x.appending(String.withCString("/")).appending(id);
#endif
        }

    // Every directory down to d.
    static void _makeDirs(String* d)
        {
        u8* b = d.cString();
        u32 n = d.byteLength();
        for (u32 i = (u32)1; i < n; i = i + (u32)1)
            if (b[i] == (u8)'/' || b[i] == (u8)'\\')
                {
                String* part = String.withBytes(b, i);
                if (!(i == (u32)2 && b[1] == (u8)':'))
                    Files.createDirectory(part);
                }
        Files.createDirectory(d);
        }
#endif

    // The cache entry's name: <name>-<16 hex digits of the URL's SHA-256>.<ext>.
    static String* _entryName(String* name, String* ext, String* sourceUrl)
        {
        String* h = Sha256.hex(sourceUrl.cString(), sourceUrl.byteLength());
        String* e = name.appending(String.withCString("-")).appending(String.withBytes(h.cString(), (u32)16));
        if (ext != 0 && ext.byteLength() > (u32)0)
            e = e.appending(String.withCString(".")).appending(ext);
        return e;
        }

    // Whether data's SHA-256 is want (64 hex digits, either case); no want
    // matches anything.
    static bool _matches(Data* data, String* want)
        {
        if (want == 0 || want.byteLength() == (u32)0)
            return true;
        String* got = Sha256.hex(data.bytes(), data.length());
        if (want.byteLength() != got.byteLength())
            return false;
        u8* a = want.cString();
        u8* g = got.cString();
        for (u32 i = (u32)0; i < got.byteLength(); i = i + (u32)1)
            {
            u8 c = a[i];
            if (c >= (u8)'A' && c <= (u8)'F')
                c = c + (u8)32;
            if (c != g[i])
                return false;
            }
        return true;
        }

    static void _lock(void)
        {
#if !ARCH_wasm32
        while (_xt_atomic_cas_i32((pointer)&_bundle_lock, (i32)0, (i32)1) == (i32)0)
            _xt_thread_yield();
#endif
        }

    static void _unlock(void)
        {
#if !ARCH_wasm32
        _bundle_lock = (i32)0;
#endif
        }

    // The resource called name.ext: the installed one, else the cached copy,
    // else sourceUrl fetched and kept. The block gets 200 and the bytes; or
    // the fetch's HTTP status, or 0 (no transport, or it failed), and null.
    // An installed or cached resource is answered before this returns, on the
    // calling thread; a fetch where Url.fetch answers for its transport. A
    // second request for an entry being fetched joins that fetch. A copy that
    // cannot be kept is still answered (200), with a warning.
    since("1.1.1") void dataForResourceWithSourceUrl(String* name, String* ext, String* sourceUrl,
                                                  block cb void(u32, Data*))
        {
        dataForResourceWithSourceUrl(name, ext, sourceUrl, (String*)0, cb);
        }

    // The same, with the SHA-256 the bytes must have (64 hex digits, either
    // case): a fetched copy that does not match answers statusMismatch() and
    // is not kept, and a cached copy that does not match is fetched again.
    // The installed resource is the program's own and is not checked.
    since("1.1.1") void dataForResourceWithSourceUrl(String* name, String* ext, String* sourceUrl,
                                                  String* sha256, block cb void(u32, Data*))
        {
        Data* local = dataForResource(name, ext);
        if (local != 0)
            {
            cb((u32)200, local);
            return;
            }
        if (sourceUrl == 0 || sourceUrl.byteLength() == (u32)0)
            {
            cb((u32)404, (Data*)0);
            return;
            }
        String* entry = Bundle._entryName(name, ext, sourceUrl);
        String* key = identifier().appending(String.withCString("/")).appending(entry);
#if !ARCH_wasm32
        String* dir = cacheDirectory();
        String* path = dir == 0 ? (String*)0 : dir.appending(String.withCString("/")).appending(entry);
        if (path != 0)
            {
            Data* kept = Files.readData(path);
            if (kept != 0 && Bundle._matches(kept, sha256))
                {
                cb((u32)200, kept);
                return;
                }
            }
#else
        String* path = (String*)0;
#endif
        // Join a fetch already in flight for this entry, or start one.
        BundleWaiter* w = new BundleWaiter();
        w.cb = cb;
        Bundle._lock();
        BundleFetch* f = _bundle_fetches;
        while (f != 0 && !f.key.equals(key))
            f = f.next;
        bool first = f == 0;
        if (first)
            {
            f = new BundleFetch();
            f.key = key;
            f.next = _bundle_fetches;
            _bundle_fetches = f;
            }
        w.next = f.waiters;
        f.waiters = w;
        Bundle._unlock();
        if (!first)
            return;
#if ARCH_wasm32
        Bundle._webStart(key, sourceUrl, sha256);
#else
        String* want = sha256;
        Url.withString(sourceUrl).fetch(block void(u32 status, String* body) {
            Bundle._fetched(key, path, want, status, body);
            });
#endif
        }

#if ARCH_wasm32
    // wasm32: look in the loader's cache first; _webLooked goes on from there.
    static void _webStart(String* key, String* url, String* want)
        {
        _bundle_tmp_seq = _bundle_tmp_seq + (u32)1;
        BundleFetch* f = _bundle_fetches;
        while (f != 0 && !f.key.equals(key))
            f = f.next;
        if (f == 0)
            return;
        f.token = _bundle_tmp_seq;
        f.url = url;
        f.want = want;
        _b_cache_get(f.token, key.cString(), key.byteLength());
        }

    // The cache lookup for token answered: a copy that matches is the
    // answer; else the URL is fetched.
    static void _webLooked(u32 token, Data* kept)
        {
        BundleFetch* f = _bundle_fetches;
        while (f != 0 && f.token != token)
            f = f.next;
        if (f == 0)
            return;
        if (kept != 0 && Bundle._matches(kept, f.want))
            {
            Bundle._answer(f.key, (u32)200, kept);
            return;
            }
        String* key = f.key;
        String* want = f.want;
        Url.withString(f.url).fetch(block void(u32 status, String* body) {
            Bundle._fetched(key, (String*)0, want, status, body);
            });
        }
#endif

    // A fetch for the entry key ended: check it, keep it, and answer every
    // block waiting for it.
    static void _fetched(String* key, String* path, String* want, u32 status, String* body)
        {
        Data* data = (Data*)0;
        u32 st = status;
        if (status == (u32)200 && body != 0)
            {
            data = Data.withBytes(body.cString(), body.byteLength());
            if (!Bundle._matches(data, want))
                {
                Log.warning(String.withFormat("Bundle: %s: the fetched bytes do not match the SHA-256 asked for; not kept",
                                              key.cString()));
                data = (Data*)0;
                st = (u32)BUNDLE_STATUS_MISMATCH;
                }
#if ARCH_wasm32
            else
                _b_cache_put(key.cString(), key.byteLength(), data.bytes(), data.length());
#else
            else if (path == 0 || !Bundle._keep(path, data))
                Log.warning(String.withFormat("Bundle: %s: fetched, but could not be kept in the cache", key.cString()));
#endif
            }
        else if (status == (u32)200)
            st = (u32)0;
        Bundle._answer(key, st, data);
        }

    static void _answer(String* key, u32 status, Data* data)
        {
        Bundle._lock();
        BundleFetch* prev = (BundleFetch*)0;
        BundleFetch* f = _bundle_fetches;
        while (f != 0 && !f.key.equals(key))
            {
            prev = f;
            f = f.next;
            }
        if (f != 0)
            {
            if (prev == 0)
                _bundle_fetches = f.next;
            else
                prev.next = f.next;
            }
        Bundle._unlock();
        if (f == 0)
            return;
        for (BundleWaiter* w = f.waiters; w != 0; w = w.next)
            w.cb(status, data);
        }

#if !ARCH_wasm32
    // Write data beside path under a name of its own, then move it over path:
    // a reader sees the old entry or the new one, never part of one.
    static bool _keep(String* path, Data* data)
        {
        Bundle._lock();
        _bundle_tmp_seq = _bundle_tmp_seq + (u32)1;
        u32 seq = _bundle_tmp_seq;
        Bundle._unlock();
#if OS_windows
        u32 pid = GetCurrentProcessId();
#else
        u32 pid = (u32)getpid();
#endif
        String* tmp = path.appending(String.withFormat(".tmp-%u-%u", pid, seq));
        if (!Files.writeData(tmp, data))
            {
            Directory.remove(tmp);
            return false;
            }
        if (!Directory.move(tmp, path))
            {
            Directory.remove(tmp);
            return false;
            }
        return true;
        }
#endif
#endif
    }

#if ARCH_wasm32
// The loader's answer to _b_cache_get: found, and the bytes at p (from
// _xt_browser_alloc, the program's to free), or not found (p 0).
extern void _xt_bundle_cache_done(u32 token, u32 found, u8* p, u32 n)
    {
    Data* d = (Data*)0;
    if (found != (u32)0)
        d = Data.withBytes(p, n);
    if (p != 0)
        delete p;
    Bundle._webLooked(token, d);
    }
#endif
